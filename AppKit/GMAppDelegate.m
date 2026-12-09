// This is free and unencumbered software released into the public domain.

#import "GMAppDelegate.h"
#import "GMMainWindowController.h"
#import "GMPreferencesController.h"
#import "GMGOGSignInController.h"
#import "GMIconTitleCell.h"
#import "GMModel.h"
#import "GMView.h"
#import "GMFinalize.h"
#import "GMSession.h"
#import "GMUpdater.h"
#include <string.h>
#include <unistd.h>
#import "GMInstallSheetController.h"
#import <ODataSync/ODataSignIn.h>

/* The self-test's sign-ins, kept in memory: never the user's Keychain. */
@interface GMMemorySecrets : NSObject <ODataSecretStoring>
@end

@implementation GMMemorySecrets {
    NSMutableDictionary *_secrets;
}
- (NSDictionary *)secretsForAccount:(NSString *)account
{
    return _secrets[account];
}
- (BOOL)setSecrets:(NSDictionary *)secrets forAccount:(NSString *)account
{
    if (!_secrets) _secrets = [NSMutableDictionary dictionary];
    _secrets[account] = secrets;
    return YES;
}
@end

@implementation GMAppDelegate {
    GMMainWindowController *_main;
    GMPreferencesController *_preferences;
    NSURL *_signInPage;
    NSString *_selfTest;  // the server to test against, or nil
    NSString *_selfTestFolder;
    GMUpdater *_updater;
}

/* Selectors by name: GNUstep's runtime gives a XIB's actions other
   pointers than @selector()'s. */
static BOOL GMSameAction(SEL a, SEL b)
{
    return a && b && strcmp(sel_getName(a), sel_getName(b)) == 0;
}

enum { GMCheckForUpdatesTag = 1001 };

/* Updates, set up before the app finishes launching (as Sparkle asks), not
   started in a self-test, which reaches no network; Check for Updates…
   gone where there is no updater (Linux). */
- (void)applicationWillFinishLaunching:(NSNotification *)note
{
    BOOL selfTest = [[NSProcessInfo processInfo].arguments containsObject:@"--self-test"];
    _updater = [[GMUpdater alloc] initStarting:!selfTest];
    if (!_updater.available) {
        NSMenu *menu = [[NSApp mainMenu] itemAtIndex:0].submenu;
        NSInteger index = [menu indexOfItemWithTag:GMCheckForUpdatesTag];
        if (index >= 0) [menu removeItemAtIndex:index];
    }
}

- (IBAction)checkForUpdates:(id)sender
{
    [_updater checkForUpdates:sender];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
    if (GMSameAction(item.action, @selector(checkForUpdates:))) return _updater.canCheckForUpdates;
    return YES;
}

- (void)applicationDidFinishLaunching:(NSNotification *)note
{
    _connection = [[GMConnection alloc] init];
    NSArray *args = [NSProcessInfo processInfo].arguments;
    NSUInteger at = [args indexOfObject:@"--self-test"];
    if (at != NSNotFound && at + 1 < args.count) {
        _selfTest = args[at + 1];
        _connection.secrets = [[GMMemorySecrets alloc] init];
        _connection.remembersServer = NO;
        // Its installs, machine and choices in a folder of its own: never the user's
        _selfTestFolder = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"gm-selftest-%d", getpid()]];
        [GMInstalls setFolder:[_selfTestFolder stringByAppendingPathComponent:@"data"]];
        _installer = [[GMInstaller alloc] initWithConnection:_connection];
        [self selfTest];
        return;
    }
    _installer = [[GMInstaller alloc] initWithConnection:_connection];
    NSString *server = [[NSUserDefaults standardUserDefaults] stringForKey:@"ServerURL"];
    if (server.length) {
        [self connectTo:server];
    } else {
        [self showConnectPanel:nil];
    }
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app
{
    return NO;
}

/* The Dock's icon clicked with no window open: the main window again. */
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible
{
    if (!visible) [self showMainWindow:nil];
    return YES;
}

- (IBAction)showHelp:(id)sender
{
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"https://github.com/ashalkhakov/GOGManager#readme"]];
}

// Connecting

- (void)loadConnectPanel
{
    if (!_connectPanel) [[NSBundle mainBundle] loadNibNamed:@"ConnectPanel" owner:self topLevelObjects:NULL];
}

- (IBAction)showConnectPanel:(id)sender
{
    [self loadConnectPanel];
    _serverField.stringValue = _connection.serverURL.absoluteString ?: [[NSUserDefaults standardUserDefaults] stringForKey:@"ServerURL"] ?: @"http://localhost:8080/";
    _codeField.stringValue = @"";
    _openPageButton.hidden = YES;
    [_connectPanel center];
    [_connectPanel makeKeyAndOrderFront:nil];
}

- (IBAction)connect:(id)sender
{
    [self connectTo:_serverField.stringValue];
}

- (IBAction)cancelConnect:(id)sender
{
    [_connection disconnect];
    [_connectPanel orderOut:nil];
}

- (IBAction)openSignInPage:(id)sender
{
    if (_signInPage) [[NSWorkspace sharedWorkspace] openURL:_signInPage];
}

- (void)connectTo:(NSString *)address
{
    NSURL *url = [NSURL URLWithString:GMTrim(address ?: @"")];
    if (!url.scheme) {
        [self showConnectPanel:nil];
        _connectStatusField.stringValue = @"That isn’t a server’s address. Type one like http://host:8080/.";
        return;
    }
    [self loadConnectPanel];
    _connectStatusField.stringValue = [NSString stringWithFormat:@"Connecting to %@…", url.absoluteString];
    _connectButton.enabled = NO;
    [_connection connectTo:url
        deviceCode:^(NSString *code, NSURL *page) {
            // OpenID Connect: the user signs in on that page, with that code
            self->_signInPage = page;
            self->_codeField.stringValue = code;
            self->_openPageButton.hidden = NO;
            self->_connectStatusField.stringValue = [NSString stringWithFormat:@"The server asks you to sign in. Sign in at %@ with this code:", page.host];
            [self->_connectPanel makeKeyAndOrderFront:nil];
            [[NSWorkspace sharedWorkspace] openURL:page];
        }
        done:^(NSString *problem) {
            self->_connectButton.enabled = YES;
            if (problem) {
                [self showConnectPanel:nil];
                self->_connectStatusField.stringValue = problem;
                return;
            }
            [self->_connectPanel orderOut:nil];
            [self showMainWindow:nil];
        }];
}

- (IBAction)showMainWindow:(id)sender
{
    if (!_connection.connected) {
        [self showConnectPanel:nil];
        return;
    }
    if (!_main || _main.connection != _connection) _main = [[GMMainWindowController alloc] initWithConnection:_connection installer:_installer];
    [_main showWindow:nil];
}

- (IBAction)showPreferences:(id)sender
{
    if (!_connection.connected) {
        [self showConnectPanel:nil];
        return;
    }
    if (!_preferences) _preferences = [[GMPreferencesController alloc] initWithConnection:_connection installer:_installer];
    [_preferences showWindow:nil];
}

// The self-test: every window and menu loaded and connected, then the app
// driven against a server (Tests/app-check.sh)

static int GMFailures;

static void GMExpect(BOOL ok, NSString *what)
{
    if (ok) return;
    GMFailures++;
    fprintf(stderr, "self-test: %s\n", what.UTF8String);
}

/* The run loop turned until cond holds, or seconds pass. */
- (BOOL)until:(BOOL (^)(void))cond seconds:(NSTimeInterval)seconds
{
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!cond() && [end timeIntervalSinceNow] > 0) {
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    }
    return cond();
}

- (void)expectOutlets:(id)owner names:(NSArray<NSString *> *)names of:(NSString *)nib
{
    for (NSString *n in names) GMExpect([owner valueForKey:n] != nil, [NSString stringWithFormat:@"%@: %@ not connected", nib, n]);
}

/* A dialog's keys as loaded: Return presses its default button (macOS'
   nibs make it the window's default button cell, its key then empty),
   Escape its Cancel. */
- (void)expectReturn:(NSButton *)ok escape:(NSButton *)cancel in:(NSWindow *)window of:(NSString *)nib
{
    BOOL returns = [ok.keyEquivalent isEqual:@"\r"] || (window.defaultButtonCell && window.defaultButtonCell == ok.cell);
    GMExpect(returns, [NSString stringWithFormat:@"%@: %@ does not answer Return", nib, ok.title]);
    GMExpect([cancel.keyEquivalent isEqual:@"\e"], [NSString stringWithFormat:@"%@: %@ does not answer Escape", nib, cancel.title]);
}

/* Every item of the menu (and its submenus) whose action nothing would
   answer: its target's, else the main window's chain and the app's. */
- (void)expectAnswered:(NSMenu *)menu by:(NSArray *)chain of:(NSString *)where
{
    // The text system's, answered by a text field being edited
    NSArray *text = @[ @"undo:", @"redo:", @"cut:", @"copy:", @"paste:", @"selectAll:", @"toggleFullScreen:" ];
    for (NSMenuItem *item in menu.itemArray) {
        if (item.submenu) {
            [self expectAnswered:item.submenu by:chain of:where];
            continue;
        }
        SEL a = item.action;
        if (!a || item.isSeparatorItem) continue;
        NSString *name = NSStringFromSelector(a);
        BOOL answered = [text containsObject:name];
        if (item.target) {
            answered = [item.target respondsToSelector:a];
        } else {
            for (id r in chain) answered = answered || [r respondsToSelector:a];
        }
        GMExpect(answered, [NSString stringWithFormat:@"%@: %@ (%@) is answered by nothing", where, item.title, name]);
    }
}

- (void)selfTest
{
    // The menus: in the HIG's order, the app's own, each action answered
    NSMenu *menu = NSApp.mainMenu;
    GMExpect(menu.numberOfItems >= 5, @"MainMenu.xib: the main menu is not loaded");
    NSString *name = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleName"] ?: @"GOGManager";
    GMExpect([[menu itemAtIndex:0].submenu itemWithTitle:[@"Quit " stringByAppendingString:name]] != nil, @"MainMenu.xib: no Quit GOGManager");
    NSMutableArray *titles = [NSMutableArray array];
    NSArray *order = @[ @"File", @"Edit", @"View", @"Go", @"Library", @"Downloads", @"Window", @"Help" ];
    for (NSMenuItem *item in menu.itemArray) {
        if ([order containsObject:item.title]) [titles addObject:item.title];  // GNUstep's own (Info, Quit) aside
    }
    GMExpect([titles isEqual:order],
             [NSString stringWithFormat:@"MainMenu.xib: the menus are %@", [titles componentsJoinedByString:@", "]]);

    // The windows, each outlet connected
    [self loadConnectPanel];
    [self expectOutlets:self names:@[ @"connectPanel", @"serverField", @"connectStatusField", @"codeField", @"connectButton", @"cancelConnectButton",
                                      @"openPageButton" ] of:@"ConnectPanel.xib"];
    [self expectReturn:_connectButton escape:_cancelConnectButton in:_connectPanel of:@"ConnectPanel.xib"];
    GMMainWindowController *main = [[GMMainWindowController alloc] initWithConnection:_connection installer:_installer];
    GMExpect(main.window != nil, @"MainWindow.xib does not load");
    [self expectOutlets:main
                  names:@[ @"sidebar", @"mainSplit", @"libraryPage", @"downloadsPage", @"activityPage", @"syncButton", @"scanButton", @"progress",
                           @"statusField", @"searchField", @"accountField", @"gogButton", @"gamesTable", @"filesOutline", @"primaryButton",
                           @"downloadButton", @"ignoreButton", @"verifyButton", @"recycleButton", @"installButton", @"playButton", @"queueTable",
                           @"pauseButton", @"retryButton",
                           @"removeButton", @"clearButton", @"pauseAllButton", @"activitiesTable", @"reportView" ]
                     of:@"MainWindow.xib"];
    GMExpect(main.gamesTable.dataSource == (id)main && main.queueTable.dataSource == (id)main && main.filesOutline.dataSource == (id)main &&
                 main.sidebar.dataSource == (id)main && main.activitiesTable.dataSource == (id)main,
             @"MainWindow.xib: the tables' data sources are not its controller");
    GMExpect(main.mainSplit.delegate == (id)main, @"MainWindow.xib: the split view's delegate is not its controller");
    NSTableColumn *gameColumn = [main.gamesTable tableColumnWithIdentifier:@"title"];
    GMExpect([gameColumn.dataCell isKindOfClass:[GMIconTitleCell class]] && main.gamesTable.rowHeight >= 24,
             @"MainWindow.xib: the games' Game column draws no icons");
    GMExpect(main.window.toolbar.items.count >= 5, [NSString stringWithFormat:@"MainWindow.xib: the toolbar has %lu items", (unsigned long)main.window.toolbar.items.count]);
    for (NSTableView *t in @[ main.gamesTable, main.filesOutline, main.queueTable ]) {
        GMExpect(t.menu.numberOfItems > 0, [NSString stringWithFormat:@"MainWindow.xib: %@ has no context menu", t.identifier]);
        NSMutableArray *items = [t.menu.itemArray mutableCopy];
        while (items.count) {
            NSMenuItem *item = items.lastObject;
            [items removeLastObject];
            if (item.submenu) {
                GMExpect(item.submenu.delegate == (id)main, [NSString stringWithFormat:@"MainWindow.xib: %@'s %@ is not filled by the controller", t.identifier, item.title]);
                [items addObjectsFromArray:item.submenu.itemArray];
                continue;
            }
            GMExpect(item.isSeparatorItem || (item.target == (id)main && [main respondsToSelector:item.action]),
                     [NSString stringWithFormat:@"MainWindow.xib: %@'s %@ is not the controller's", t.identifier, item.title]);
        }
    }
    [self expectAnswered:menu by:@[ main, main.window, NSApp, self ] of:@"MainMenu.xib"];
    GMPreferencesController *prefs = [[GMPreferencesController alloc] initWithConnection:_connection installer:_installer];
    GMExpect(prefs.window != nil, @"Preferences.xib does not load");
    [self expectOutlets:prefs
                  names:@[ @"languagesField", @"parallelPopUp", @"syncEveryPopUp", @"allowChangesBox", @"folderField", @"statusField", @"installFolderField",
                           @"lutrisBox" ]
                     of:@"Preferences.xib"];
    GMExpect(prefs.checkboxes.count == 15, [NSString stringWithFormat:@"Preferences.xib: %lu of 15 settings' checkboxes", (unsigned long)prefs.checkboxes.count]);
    GMExpect(prefs.parallelPopUp.numberOfItems == 6 && prefs.syncEveryPopUp.numberOfItems >= 5, @"Preferences.xib: the pop-up menus' items are missing");
    GMGOGSignInController *gog = [[GMGOGSignInController alloc] initWithConnection:_connection];
    GMExpect(gog.window != nil, @"GOGSignIn.xib does not load");
    [self expectOutlets:gog names:@[ @"addressField", @"statusField", @"signInButton", @"cancelButton" ] of:@"GOGSignIn.xib"];
    [self expectReturn:gog.signInButton escape:gog.cancelButton in:gog.window of:@"GOGSignIn.xib"];
    GMInstallSheetController *sheet = main.installSheet;
    GMExpect(sheet.window != nil, @"InstallSheet.xib does not load");
    [self expectOutlets:sheet
                  names:@[ @"headField", @"whereField", @"stepsTable", @"notesField", @"statusField", @"progressBar", @"goButton", @"cancelButton",
                           @"skipVerifyButton", @"showLogButton", @"showFolderButton" ]
                     of:@"InstallSheet.xib"];
    [self expectReturn:sheet.goButton escape:sheet.cancelButton in:sheet.window of:@"InstallSheet.xib"];
    GMExpect(sheet.stepsTable.dataSource == (id)sheet && [[sheet.stepsTable tableColumnWithIdentifier:@"on"].dataCell isKindOfClass:[NSButtonCell class]],
             @"InstallSheet.xib: the steps' table is not its controller's, or has no checkboxes");

    // Against the server: connected, signed in to GOG, synced, downloads
    __block NSString *problem = @"";
    [_connection connectTo:[NSURL URLWithString:_selfTest] deviceCode:nil done:^(NSString *p) {
        problem = p;
    }];
    GMExpect([self until:^BOOL { return problem != nil && ![problem isEqual:@""]; } seconds:30] || _connection.connected,
             [@"connecting: " stringByAppendingString:problem ?: @"timed out"]);
    if (!_connection.connected) [self finishSelfTest];
    _main = main;
    [main showWindow:nil];

    // The places: each Go item shows its page, chosen in the sidebar
    NSMenu *go = [menu itemWithTitle:@"Go"].submenu;
    for (NSMenuItem *item in go.itemArray) {
        if (item.isSeparatorItem) continue;
        [main showPlace:item];
        NSView *page = item.tag < GMViewCount || item.tag == GMPlaceInstalled ? main.libraryPage
                       : item.tag == GMPlaceDownloads                     ? main.downloadsPage
                                                                          : main.activityPage;
        GMExpect(main.place == item.tag && !page.isHidden && main.sidebar.selectedRow >= 0,
                 [NSString stringWithFormat:@"Go > %@ (tag %ld) does not show its page: place %ld, page %s, sidebar row %ld", item.title, (long)item.tag,
                                            (long)main.place, page.isHidden ? "hidden" : "shown", (long)main.sidebar.selectedRow]);
    }
    [main toggleSidebar:nil];
    GMExpect(NSWidth([main.mainSplit.subviews[0] frame]) < 1, @"View > Hide Sidebar does not hide it");
    [main toggleSidebar:nil];
    GMExpect(NSWidth([main.mainSplit.subviews[0] frame]) > 100, @"View > Show Sidebar does not show it");

    [gog beginSheetForWindow:main.window];
    gog.addressField.stringValue = @"https://embed.gog.com/on_login_success?origin=client&code=fake-login-code";
    [gog signIn:nil];
    GMExpect([self until:^BOOL { return ((GMAccount *)[self->_connection all:@"Account"].firstObject).signedIn; } seconds:30],
             [NSString stringWithFormat:@"not signed in to GOG (window: %@)", main.statusField.stringValue]);
    [self until:^BOOL { return [main.syncButton isEnabled]; } seconds:10];
    [main sync:nil];
    GMExpect([self until:^BOOL {
                 GMLibraryFolder *f = [self->_connection all:@"Library"].firstObject;
                 return f.countMissing == 4;
             } seconds:120],
             @"the sync did not show four games missing");
    [main selectPlace:GMViewMissing];
    // The games come as a job: the window shows them when they do
    GMExpect([self until:^BOOL { return main.shownGames.count == 4; } seconds:30], [NSString stringWithFormat:@"the Missing view lists %lu games", (unsigned long)main.shownGames.count]);
    // Their icons, from GOG's image servers (the fake's), as the rows are drawn
    [main.gamesTable display];
    GMExpect([self until:^BOOL {
                 [main.gamesTable display];
                 return main.icons.loadedCount >= 4;
             } seconds:30],
             [NSString stringWithFormat:@"%lu icons loaded of the Missing view's 4", (unsigned long)main.icons.loadedCount]);
    GMExpect(!main.primaryButton.isHidden && [main.primaryButton.title isEqual:@"Download All Missing"], @"Missing has no Download All Missing");
    __block BOOL allowed = NO;
    [_connection call:@"AllowChanges" parameters:@{ @"Allow": @YES } done:^(id r, NSString *p) {
        allowed = !p;
    }];
    GMExpect([self until:^BOOL { return allowed; } seconds:30], @"changes not allowed");
    [main primaryAction:nil];
    GMExpect([self until:^BOOL {
                 GMLibraryFolder *f = [self->_connection all:@"Library"].firstObject;
                 NSArray *items = [self->_connection all:@"QueueItem"];
                 for (GMQueueItem *it in items) {
                     if (!it.finished) return NO;
                 }
                 return items.count && f.countMissing == 0;
             } seconds:180],
             @"the downloads did not finish");

    [self expectInstalls:main];

    // The Downloads page lists them; Pause All, as the server has it
    [main selectPlace:GMPlaceDownloads];
    GMExpect([self until:^BOOL { return main.queueTable.numberOfRows == (NSInteger)[self->_connection all:@"QueueItem"].count; } seconds:30],
             @"Downloads does not list the queue");
    [main pauseAll:nil];
    GMExpect([self until:^BOOL { return main.allPaused; } seconds:30] && [main.pauseAllButton.title isEqual:@"Resume All"], @"Pause All does not pause");
    __block NSNumber *paused = nil;
    [_connection call:@"Status" parameters:nil done:^(id r, NSString *p) {
        paused = [r isKindOfClass:[NSDictionary class]] ? r[@"Paused"] : @NO;
    }];
    GMExpect([self until:^BOOL { return paused != nil; } seconds:30] && paused.boolValue, @"the server's Status() is not paused");
    [main pauseAll:nil];
    GMExpect([self until:^BOOL { return !main.allPaused; } seconds:30], @"Resume All does not resume");

    // The Activity page: the sync, and its report
    [main selectPlace:GMPlaceActivity];
    GMExpect([self until:^BOOL { return main.activitiesTable.numberOfRows >= 1 && main.reportView.string.length > 0; } seconds:30],
             @"Activity shows no sync and no report");
    [self finishSelfTest];
}

/* The installers fetched from the server as the app is signed in to it;
   and (where installs are recorded, not registered) one recorded here,
   listed as installed, reported, and uninstalled through the sheet. */
- (void)expectInstalls:(GMMainWindowController *)main
{
    __block id fetched = nil;
    id<GMInstallSource> source = [_installer source];
    NSString *into = [_selfTestFolder stringByAppendingPathComponent:@"fetched"];
    [_connection read:^id(NSManagedObjectContext *c) {
        GMGame *g = [GMConnection all:@"Game" where:[NSPredicate predicateWithFormat:@"gogID == 1003"] in:c].firstObject;
        GMFileSet *set = nil;
        for (GMFileSet *s in g.orderedSets)
            if (!set && [s isGameInstallerFor:@"windows"]) set = s;
        NSString *program = nil, *problem = nil;
        NSInteger unchecked = 0;
        NSString *folder = [source partsOf:set into:into program:&program verify:^BOOL { return YES; } unchecked:&unchecked progress:nil stop:nil problem:&problem];
        if (!folder) return [NSError errorWithDomain:@"GOGManager" code:1 userInfo:@{ NSLocalizedDescriptionKey: problem ?: @"no set" }];
        return @[ program, @(set.bytes) ];
    }
                 done:^(id r, NSString *p) {
                     fetched = r ?: p ?: @"nothing";
                 }];
    GMExpect([self until:^BOOL { return fetched != nil; } seconds:60], @"fetching an installer from the server timed out");
    GMExpect([fetched isKindOfClass:[NSArray class]] &&
                 [[[NSFileManager defaultManager] attributesOfItemAtPath:fetched[0] error:NULL] fileSize] == [fetched[1] unsignedLongLongValue],
             [NSString stringWithFormat:@"Kestrel Run's installer not fetched from the server: %@", fetched]);

#ifndef _WIN32
    NSString *game = [_selfTestFolder stringByAppendingPathComponent:@"games/Kestrel Run"];
    [[NSFileManager defaultManager] createDirectoryAtPath:game withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *start = [game stringByAppendingPathComponent:@"start.sh"];
    [@"#!/bin/sh\n" writeToFile:start atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    NSDictionary *record = @{ @"id": @1003, @"name": @"Kestrel Run", @"path": game, @"version": @"1.0", @"language": @"English", @"origin": @"unpacked",
                              @"programs": @[ @{ @"name": @"Kestrel Run", @"path": start, @"primary": @YES } ] };
    GMExpect([GMInstalls record:[GMInstalled installedFromRecord:record] inFile:[GMInstalls recordFile]], @"the install couldn't be recorded");
    [_installer refresh];
    [main selectPlace:GMPlaceInstalled];
    GMExpect([self until:^BOOL { return main.shownGames.count == 1; } seconds:30] && [((GMGame *)main.shownGames.firstObject).title isEqual:@"Kestrel Run"],
             [NSString stringWithFormat:@"Installed lists %lu games, not Kestrel Run", (unsigned long)main.shownGames.count]);
    GMExpect([[_installer whereInstalled:1003] isEqual:@"Here"], [@"Kestrel Run is installed at: " stringByAppendingString:[_installer whereInstalled:1003]]);
    NSString *me = _installer.machine.machineID;
    GMExpect([self until:^BOOL {
                 NSArray *on = [self->_connection all:@"Install" where:[NSPredicate predicateWithFormat:@"machine == %@ AND gogID == 1003", me]];
                 return on.count == 1;
             } seconds:30],
             @"the server has not this machine's install of Kestrel Run");

    [main.gamesTable selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    [main uninstallGame:nil];
    GMInstallSheetController *sheet = main.installSheet;
    GMExpect([self until:^BOOL { return sheet.task.stage == GMTaskReady && (!sheet.goButton.isHidden || sheet.task.plan.refusal); } seconds:30] &&
                 !sheet.task.plan.refusal,
             [NSString stringWithFormat:@"Uninstall's plan not ready: %@", sheet.task.plan.refusal ?: sheet.headField.stringValue]);
    NSString *shot = [NSProcessInfo processInfo].environment[@"GM_SCREENSHOT"];
    if (shot.length) [self picture:[shot.stringByDeletingPathExtension stringByAppendingString:@"-uninstall.png"] of:sheet.window];
    [sheet go:nil];
    GMExpect([self until:^BOOL { return sheet.task.stage == GMTaskDone; } seconds:30], @"the uninstall did not finish");
    GMExpect(![[NSFileManager defaultManager] fileExistsAtPath:game] && sheet.task.plan.steps.firstObject.status == GMStepDone,
             [NSString stringWithFormat:@"Kestrel Run not uninstalled: %@", sheet.notesField.stringValue]);
    GMExpect([self until:^BOOL { return [sheet.cancelButton.title isEqual:@"Close"]; } seconds:10], @"the finished sheet has no Close");
    [sheet cancel:nil];
    GMExpect([self until:^BOOL {
                 return [self->_connection all:@"Install" where:[NSPredicate predicateWithFormat:@"machine == %@", me]].count == 0;
             } seconds:30],
             @"the server still has this machine's install after the uninstall");
#endif
}

/* The main window as drawn, its toolbar too, into a PNG; or a window. */
- (void)picture:(NSString *)path
{
    [_main.connection refresh];
    [self until:^BOOL { return NO; } seconds:1];
    [self picture:path of:_main.window];
}

- (void)picture:(NSString *)path of:(NSWindow *)window
{
    NSView *view = window.contentView;  // id on GNUstep
#ifndef GNUSTEP
    view = view.superview ?: view;  // the toolbar too (GNUstep's frame view draws nothing offscreen)
#endif
    NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
#ifdef __APPLE__
    NSBitmapImageFileType png = NSBitmapImageFileTypePNG;
#else
    NSBitmapImageFileType png = NSPNGFileType;
#endif
    [[rep representationUsingType:png properties:@{}] writeToFile:path atomically:YES];
}

- (void)finishSelfTest
{
    // Pictures of the window, when asked (GM_SCREENSHOT=library.png): the
    // library (All Games, a game chosen), and beside it library-downloads.png
    // and library-activity.png
    NSString *shot = [NSProcessInfo processInfo].environment[@"GM_SCREENSHOT"];
    if (shot.length && _main.window) {
#ifdef __APPLE__
        NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];  // not the user's dark mode
#endif
        [_main.window makeKeyAndOrderFront:nil];
        @try {
            [_main selectPlace:GMViewAll];
            [_main.gamesTable selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
            [self picture:shot];
            NSString *base = shot.stringByDeletingPathExtension;
            [_main selectPlace:GMPlaceDownloads];
            [self picture:[base stringByAppendingString:@"-downloads.png"]];
            [_main selectPlace:GMPlaceActivity];
            [self picture:[base stringByAppendingString:@"-activity.png"]];
        } @catch (NSException *e) {
            GMExpect(NO, [@"the pictures: " stringByAppendingString:e.reason ?: e.name]);  // not left running
        }
    }
    if (_selfTestFolder) [[NSFileManager defaultManager] removeItemAtPath:_selfTestFolder error:NULL];
    fprintf(stderr, "self-test: %s\n", GMFailures ? "failed" : "all passed");
    exit(GMFailures ? 1 : 0);
}

@end
