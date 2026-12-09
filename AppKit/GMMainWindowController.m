// This is free and unencumbered software released into the public domain.

#import "GMMainWindowController.h"
#import "GMGOGSignInController.h"
#import "GMIconCache.h"
#import "GMIconTitleCell.h"
#import "GMModel.h"
#import "GMView.h"
#import "GMFinalize.h"
#import "GMEngine.h"
#import "GMBase.h"

/* Compared by name: GNUstep's runtime gives a XIB's selector another
   pointer than @selector()'s. */
static BOOL GMSameSelector(SEL a, SEL b)
{
    return a && b && strcmp(sel_getName(a), sel_getName(b)) == 0;
}

/* A row of the sidebar: a heading (place -1) or a place. */
@interface GMSidebarRow : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic) NSInteger place;
@property (nonatomic, copy) NSArray<GMSidebarRow *> *children;
@end

@implementation GMSidebarRow
+ (instancetype)rowTitled:(NSString *)title place:(NSInteger)place children:(NSArray *)children
{
    GMSidebarRow *r = [[self alloc] init];
    r.title = title;
    r.place = place;
    r.children = children ?: @[];
    return r;
}
@end

/* The names the app shows: as a sentence's, capitalized. */
static NSString *GMDisplayState(GMItemState s)
{
    NSString *name = GMItemStateName(s);
    return name.length ? [[name substringToIndex:1].uppercaseString stringByAppendingString:[name substringFromIndex:1]] : name;
}

static NSString *GMDisplayOS(NSString *os)
{
    if ([os isEqual:@"windows"]) return @"Windows";
    if ([os isEqual:@"mac"] || [os isEqual:@"osx"]) return @"macOS";
    if ([os isEqual:@"linux"]) return @"Linux";
    return os ?: @"";
}

static NSString *GMPlaceTitle(NSInteger place)
{
    static NSString *titles[] = { @"Updates", @"Missing", @"Downloaded", @"All Games", @"Old Installers", @"Downloads", @"Activity", @"Installed" };
    return place >= 0 && place < GMPlaceCount ? titles[place] : @"";
}

/* The places the library's page shows. */
static BOOL GMLibraryPlace(NSInteger place)
{
    return (place >= 0 && place < GMViewCount) || place == GMPlaceInstalled;
}

/* What an alert says the server could not do, by the operation refused. */
static NSString *GMRefusedMessage(NSString *operation)
{
    static NSDictionary *messages;
    if (!messages) {
        messages = @{
            @"Sync": @"The library couldn’t be synced.",
            @"Scan": @"The installers folder couldn’t be scanned.",
            @"Download": @"The downloads couldn’t be queued.",
            @"DownloadSets": @"The downloads couldn’t be queued.",
            @"Verify": @"The files couldn’t be verified.",
            @"Ignore": @"The game couldn’t be ignored.",
            @"Recycle": @"The old installers couldn’t be moved to the bin.",
            @"SignOut": @"The server couldn’t sign out of GOG.",
            @"Reorganize": @"The library couldn’t be reorganized.",
            @"Install": @"The install couldn’t be planned.",
            @"Play": @"The game couldn’t be started.",
        };
    }
    return messages[operation] ?: @"The download queue couldn’t be changed.";
}

@implementation GMMainWindowController {
    NSArray<GMSidebarRow *> *_groups;
    NSArray<GMGame *> *_allGames;  // as last read (a job): shown filtered
    NSArray<GMGame *> *_games;     // the view's, after the search
    NSArray *_rows;            // the outline's top rows: sets, or old files
    NSDictionary<NSManagedObjectID *, NSArray<GMGameFile *> *> *_members;  // a set's parts, in order, by its ID
    NSArray<NSManagedObjectID *> *_filesOf;  // the games _rows are of
    NSInteger _filesView;                    // and the view
    BOOL _loadingGames, _gamesAgain, _loadingFiles, _filesAgain;
    NSDate *_gamesReadAt;
    NSString *_gamesSign;      // what the games were read after: see -refreshed:
    NSArray<GMQueueItem *> *_items;
    NSArray<GMActivity *> *_activities;
    GMLibraryFolder *_folder;
    GMAccount *_account;
    GMGOGSignInController *_gogSignIn;
    NSInteger _lastView;
    CGFloat _sidebarWidth;
    BOOL _choosing;            // the sidebar's selection set by code
    BOOL _asking;              // Status() asked, not answered yet
    BOOL _iconsDue;            // an icon came: the games table redrawn soon
    NSMutableDictionary<NSString *, NSMenuItem *> *_programItems;  // the XIB's program items, by action
}

- (instancetype)initWithConnection:(GMConnection *)connection installer:(GMInstaller *)installer
{
    if ((self = [super initWithWindowNibName:@"MainWindow"])) {
        _connection = connection;
        _installer = installer;
        _installSheet = [[GMInstallSheetController alloc] initWithInstaller:installer];
        _programItems = [NSMutableDictionary dictionary];
        _allGames = @[];
        _games = @[];
        _rows = @[];
        _members = @{};
        _filesOf = @[];
        _items = @[];
        _activities = @[];
        _lastView = GMViewUpdates;
        _icons = [[GMIconCache alloc] initWithFolder:[GMIconCache defaultFolder]];
        __weak GMMainWindowController *weak = self;
        _icons.loaded = ^(int64_t gogID) {
            [weak iconCame];
        };
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshed:) name:GMConnectionDidRefreshNotification object:connection];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(installsChanged:) name:GMInstallerDidChangeNotification object:installer];
    }
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)windowDidLoad
{
    [super windowDidLoad];
#ifndef GNUSTEP
    // The bottom bar drawn as the window's (the HIG's bottom bar)
    [self.window setAutorecalculatesContentBorderThickness:NO forEdge:NSMinYEdge];
    [self.window setContentBorderThickness:NSMinY(_mainSplit.frame) forEdge:NSMinYEdge];
#endif
    NSMutableArray *views = [NSMutableArray array];
    for (NSNumber *v in @[ @(GMViewUpdates), @(GMViewMissing), @(GMViewDownloaded), @(GMViewAll), @(GMPlaceInstalled), @(GMViewOld) ])
        [views addObject:[GMSidebarRow rowTitled:GMPlaceTitle(v.integerValue) place:v.integerValue children:nil]];
    _groups = @[
        [GMSidebarRow rowTitled:@"Library" place:-1 children:views],
        [GMSidebarRow rowTitled:@"Server" place:-1 children:@[ [GMSidebarRow rowTitled:GMPlaceTitle(GMPlaceDownloads) place:GMPlaceDownloads children:nil],
                                                              [GMSidebarRow rowTitled:GMPlaceTitle(GMPlaceActivity) place:GMPlaceActivity children:nil] ]],
    ];
    [_sidebar reloadData];
    for (GMSidebarRow *g in _groups) [_sidebar expandItem:g];
    _reportView.textContainerInset = NSMakeSize(6, 6);
    _reportView.font = [NSFont userFixedPitchFontOfSize:[NSFont smallSystemFontSize]];
    _place = -1;
    [self selectPlace:GMViewUpdates];
    [_installer refresh];
}

/* Back to the window: what is installed here may have changed meanwhile. */
- (void)windowDidBecomeMain:(NSNotification *)note
{
    [_installer refresh];
}

- (void)installsChanged:(NSNotification *)note
{
    [self reload];
}

- (NSInteger)selectedView
{
    if (_place == GMPlaceInstalled) return GMViewAll;
    return _place >= 0 && _place < GMViewCount ? _place : _lastView;
}

- (NSArray *)shownGames
{
    return _games;
}

/* The small sets read again (GMConnection, every two seconds): shown; the
   games read again when the server's work has moved on (an activity or a
   download begun or ended, the folder's counts), at most every 15 seconds
   while it works. */
- (void)refreshed:(NSNotification *)note
{
    _folder = [_connection latestOne:@"Library"];
    _account = [_connection latestOne:@"Account"];
    NSMutableString *sign = [NSMutableString stringWithFormat:@"%d %d %d %d %d %@|", _folder.countUpdates, _folder.countMissing, _folder.countDownloaded,
                                                              _folder.countAll, _folder.countOld, _folder.scannedAt];
    BOOL working = NO;
    for (GMActivity *a in [_connection latest:@"Activity"]) {
        [sign appendFormat:@"%@:%d ", a.id, a.state];
        working |= a.state == GMActivityRunning;
    }
    for (GMQueueItem *it in [_connection latest:@"QueueItem"]) {
        [sign appendFormat:@"%lld:%d ", (long long)it.itemID, it.state];
        working |= it.state == GMItemActive;
    }
    BOOL changed = ![sign isEqual:_gamesSign];
    if (!_gamesReadAt || (changed && (!working || -_gamesReadAt.timeIntervalSinceNow >= 15))) {
        _gamesSign = sign;
        [self readGames];
    }
    [self reload];
    [self askStatus];
}

/* After an operation: the small sets, then the games, read again. */
- (void)readGamesSoon
{
    _gamesReadAt = nil;
    [_connection refresh];
}

/* The games read again (a job), then shown. */
- (void)readGames
{
    if (!_connection.connected) return;
    if (_loadingGames) {
        _gamesAgain = YES;
        return;
    }
    _loadingGames = YES;
    _gamesReadAt = [NSDate date];
    [_connection read:^id(NSManagedObjectContext *c) {
        return [GMConnection all:@"Game" where:nil in:c];
    }
                 done:^(id games, NSString *problem) {
                     self->_loadingGames = NO;
                     if ([games isKindOfClass:[NSArray class]]) {
                         self->_allGames = games;
                         [self reload];
                         [self readFiles];
                     }
                     if (self->_gamesAgain) {
                         self->_gamesAgain = NO;
                         [self readGames];
                     }
                 }];
}

/* Whether the queue is paused as a whole: the server's Status(). */
- (void)askStatus
{
    if (_asking) return;
    _asking = YES;
    [_connection call:@"Status"
           parameters:nil
                 done:^(id result, NSString *problem) {
                     self->_asking = NO;
                     if (![result isKindOfClass:[NSDictionary class]]) return;
                     BOOL paused = [result[@"Paused"] boolValue];
                     if (paused != self->_allPaused) {
                         self->_allPaused = paused;
                         [self updateButtons];
                     }
                 }];
}

// Places

- (GMSidebarRow *)rowOfPlace:(NSInteger)place
{
    for (GMSidebarRow *g in _groups) {
        for (GMSidebarRow *r in g.children) {
            if (r.place == place) return r;
        }
    }
    return nil;
}

/* The place's row chosen in the sidebar, if it is not. */
- (void)showPlaceChosen
{
    NSInteger row = [_sidebar rowForItem:[self rowOfPlace:_place]];
    if (row < 0 || row == _sidebar.selectedRow) return;
    _choosing = YES;
    [_sidebar selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    _choosing = NO;
}

- (void)selectPlace:(NSInteger)place
{
    if (place < 0 || place >= GMPlaceCount) return;
    BOOL viewChanged = GMLibraryPlace(place) && place != _place;
    _place = place;
    if (place < GMViewCount) _lastView = place;
    [self showPlaceChosen];
    _libraryPage.hidden = !GMLibraryPlace(place);
    _downloadsPage.hidden = place != GMPlaceDownloads;
    _activityPage.hidden = place != GMPlaceActivity;
    if (viewChanged) [_gamesTable deselectAll:nil];
    [self reload];
}

- (IBAction)showPlace:(id)sender
{
    [self selectPlace:[sender tag]];
}

- (BOOL)sidebarShown
{
    return NSWidth([_mainSplit.subviews[0] frame]) > 0 && ![_mainSplit isSubviewCollapsed:_mainSplit.subviews[0]];
}

- (IBAction)toggleSidebar:(id)sender
{
    if ([self sidebarShown]) {
        _sidebarWidth = NSWidth([_mainSplit.subviews[0] frame]);
        [_mainSplit setPosition:0 ofDividerAtIndex:0];
    } else {
        [_mainSplit setPosition:(_sidebarWidth > 0 ? _sidebarWidth : 200) ofDividerAtIndex:0];
    }
}

// The split views: the sidebar keeps its width as the window resizes, and
// collapses

- (BOOL)splitView:(NSSplitView *)split canCollapseSubview:(NSView *)subview
{
    return split == _mainSplit && subview == split.subviews.firstObject;
}

- (BOOL)splitView:(NSSplitView *)split shouldAdjustSizeOfSubview:(NSView *)subview
{
    return !(split == _mainSplit && subview == split.subviews.firstObject);
}

- (CGFloat)splitView:(NSSplitView *)split constrainMaxCoordinate:(CGFloat)max ofSubviewAt:(NSInteger)index
{
    return split == _mainSplit ? MIN(max, 360) : max;
}

// Reading again

/* Everything shown read again from the connection, the selections kept. */
- (void)reload
{
    if (!self.isWindowLoaded) return;
    GMConnection *c = _connection;
    _folder = [c latestOne:@"Library"];
    _account = [c latestOne:@"Account"];
    // The counts drawn again; not reloaded, which deselects on GNUstep
    [_sidebar setNeedsDisplay:YES];
    [self showPlaceChosen];

    NSString *q = GMTrim(_searchField.stringValue ?: @"");

    // The games the view lists (or those installed here), after the search
    NSInteger view = self.selectedView;
    GMInstaller *installer = _installer;
    NSArray *games = _place == GMPlaceInstalled
                         ? [GMView games:_allGames search:q passing:^BOOL(GMGame *g) { return [installer installedGame:g.gogID] != nil; }]
                         : [GMView gamesInView:view search:q among:_allGames];
    NSIndexSet *selected = _gamesTable.selectedRowIndexes;
    NSMutableSet *selectedIDs = [NSMutableSet set];
    for (NSUInteger i = selected.firstIndex; i != NSNotFound; i = [selected indexGreaterThanIndex:i]) {
        if (i < _games.count) [selectedIDs addObject:@(_games[i].gogID)];
    }
    _games = games;
    [_gamesTable reloadData];
    NSMutableIndexSet *again = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < _games.count; i++) {
        if ([selectedIDs containsObject:@(_games[i].gogID)]) [again addIndex:i];
    }
    [_gamesTable selectRowIndexes:again byExtendingSelection:NO];
    if (![[self selectedGameIDs] isEqual:_filesOf] || view != _filesView) [self readFiles];

    // The queue, after the search
    NSMutableArray<GMQueueItem *> *items = [NSMutableArray array];
    for (GMQueueItem *it in [c latest:@"QueueItem"]) {
        if (q.length && [it.title rangeOfString:q options:NSCaseInsensitiveSearch].location == NSNotFound) continue;
        [items addObject:it];
    }
    GMSortStable(items, ^NSComparisonResult(GMQueueItem *a, GMQueueItem *b) {
        return a.itemID < b.itemID ? NSOrderedAscending : a.itemID > b.itemID ? NSOrderedDescending : NSOrderedSame;
    });
    int64_t queueSelected = [self selectedItem] ? [self selectedItem].itemID : -1;
    _items = items;
    [_queueTable reloadData];
    for (NSUInteger i = 0; i < _items.count; i++) {
        if (_items[i].itemID == queueSelected) [_queueTable selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO];
    }

    // The activities, newest first, the chosen one's report
    NSMutableArray *acts = [[c latest:@"Activity"] mutableCopy];
    GMSortStable(acts, ^NSComparisonResult(GMActivity *a, GMActivity *b) {
        return [b.startedAt ?: [NSDate distantPast] compare:a.startedAt ?: [NSDate distantPast]];
    });
    // The newest followed, unless an older one was chosen
    NSInteger actRow = _activitiesTable.selectedRow;
    NSString *actSelected = actRow > 0 && actRow < (NSInteger)_activities.count ? _activities[actRow].id : nil;
    _activities = acts;
    [_activitiesTable reloadData];
    NSUInteger actAgain = 0;
    for (NSUInteger i = 0; i < _activities.count; i++) {
        if (actSelected && [_activities[i].id isEqual:actSelected]) actAgain = i;
    }
    if (_activities.count) [_activitiesTable selectRowIndexes:[NSIndexSet indexSetWithIndex:actAgain] byExtendingSelection:NO];
    [self showReport];

    [self showStatus];
    [self updateButtons];
}

/* The toolbar's: what the server is doing, else how things stand. The
   bottom bar's: who it is signed in to GOG as, and the folder. */
- (void)showStatus
{
    GMActivity *latest = _activities.firstObject;
    GMSettings *settings = [_connection latestOne:@"Settings"];
    NSString *queue = [GMQueueItem statusOf:[_connection latest:@"QueueItem"] allPaused:_allPaused];
    NSString *status;
    BOOL busy = NO;
    if (latest.state == GMActivityRunning) {
        busy = YES;
        NSString *doing = [latest.kind isEqual:@"scan"] ? @"Scanning the folder" : @"Syncing";
        status = latest.total > 0 ? [NSString stringWithFormat:@"%@: %@ %lld of %lld", doing, latest.stage ?: @"", (long long)latest.done, (long long)latest.total]
                                  : latest.stage.length ? [NSString stringWithFormat:@"%@: %@", doing, latest.stage] : [doing stringByAppendingString:@"…"];
    } else if (queue) {
        busy = !_allPaused;
        status = queue;
    } else if (!_account.signedIn) {
        status = @"Not signed in to GOG";
    } else if (latest.state == GMActivityFailed) {
        status = [NSString stringWithFormat:@"The last %@ failed. See Activity.", [latest.kind isEqual:@"scan"] ? @"scan" : @"sync"];
    } else if (settings.lastSyncAt) {
        status = [@"Synced " stringByAppendingString:[NSDateFormatter localizedStringFromDate:settings.lastSyncAt
                                                                                    dateStyle:NSDateFormatterMediumStyle
                                                                                    timeStyle:NSDateFormatterShortStyle]];
    } else {
        status = @"Not synced yet";
    }
    _statusField.stringValue = status;
    if (busy) [_progress startAnimation:nil];
    else [_progress stopAnimation:nil];

    NSString *who = _account.signedIn ? [NSString stringWithFormat:@"Signed in to GOG (user %@)", _account.userID ?: @"?"]
                                      : _account.problem.length ? _account.problem : @"Not signed in to GOG";
    NSString *folder = _folder.root.length ? [NSString stringWithFormat:@"  ·  %@%@", _folder.root, _folder.writable ? @"" : @" (read-only)"] : @"";
    _accountField.stringValue = [NSString stringWithFormat:@"%@  ·  %@%@", _connection.serverURL.host ?: @"", who, folder];
    // The server refusing to be read (a sign-in it doesn't take): why, not
    // a window that never fills
    if (_connection.problem.length) {
        _statusField.stringValue = [@"The server can't be read: " stringByAppendingString:_connection.problem];
        _accountField.stringValue = [NSString stringWithFormat:@"%@  ·  %@", _connection.serverURL.host ?: @"", _connection.problem];
    }
    _gogButton.title = _account.signedIn ? @"Sign Out of GOG…" : @"Sign In to GOG…";
    _gogButton.action = _account.signedIn ? @selector(signOutOfGOG:) : @selector(signInToGOG:);
    _syncButton.enabled = _account.signedIn;
}

- (void)showReport
{
    NSInteger row = _activitiesTable.selectedRow;
    NSString *report = row >= 0 && row < (NSInteger)_activities.count ? _activities[row].report ?: @"" : @"";
    if (![_reportView.string isEqual:report]) {
        _reportView.string = report;
        [_reportView scrollRangeToVisible:NSMakeRange(report.length, 0)];
    }
}

- (NSArray<NSManagedObjectID *> *)selectedGameIDs
{
    NSMutableArray *ids = [NSMutableArray array];
    for (GMGame *g in [self selectedGames]) [ids addObject:g.objectID];
    return ids;
}

/* The selected games' files read (a job: their sets and parts, or old
   installers, are relationships the server is asked for), then shown. */
- (void)readFiles
{
    if (_loadingFiles) {
        _filesAgain = YES;
        return;
    }
    NSArray *ids = [self selectedGameIDs];
    NSInteger view = self.selectedView;
    if (!ids.count) {
        _filesOf = ids;
        _filesView = view;
        [self showFiles:@[] members:@{}];
        return;
    }
    _loadingFiles = YES;
    [_connection read:^id(NSManagedObjectContext *c) {
        NSMutableArray *rows = [NSMutableArray array];
        NSMutableDictionary *members = [NSMutableDictionary dictionary];
        for (NSManagedObjectID *gid in ids) {
            GMGame *g = (GMGame *)[c existingObjectWithID:gid error:NULL];
            if (!g) continue;
            if (view == GMViewOld) {
                for (GMOldFile *o in g.oldFiles) {
                    if (o.verdict != GMOldNotOld) [rows addObject:o];
                }
                continue;
            }
            NSMutableArray *sets = [g.sets.allObjects mutableCopy];
            GMSortStable(sets, ^NSComparisonResult(GMFileSet *a, GMFileSet *b) {
                return a.position < b.position ? NSOrderedAscending : a.position > b.position ? NSOrderedDescending : NSOrderedSame;
            });
            for (GMFileSet *set in sets) {
                NSArray *parts = set.orderedMembers;
                for (GMGameFile *f in parts) {
                    if (f.wanted || view == GMViewAll) {
                        [rows addObject:set];
                        members[set.objectID] = parts;
                        break;
                    }
                }
            }
        }
        return @{ @"rows": rows, @"members": members };
    }
                 done:^(id r, NSString *problem) {
                     self->_loadingFiles = NO;
                     self->_filesOf = ids;
                     self->_filesView = view;
                     if (r) [self showFiles:r[@"rows"] members:r[@"members"]];
                     if (self->_filesAgain || ![[self selectedGameIDs] isEqual:ids] || self.selectedView != view) {
                         self->_filesAgain = NO;
                         [self readFiles];
                     }
                 }];
}

- (void)showFiles:(NSArray *)rows members:(NSDictionary *)members
{
    _rows = rows;
    _members = members;
    [_filesOutline reloadData];
    for (id row in _rows) [_filesOutline expandItem:row];  // each: GNUstep expands nothing from nil
    [self updateButtons];
}

- (NSArray<GMGameFile *> *)partsOf:(GMFileSet *)set
{
    return _members[set.objectID] ?: @[];
}

// What can be done, as chosen

- (NSArray<GMGame *> *)selectedGames
{
    NSMutableArray *games = [NSMutableArray array];
    NSIndexSet *sel = _gamesTable.selectedRowIndexes;
    for (NSUInteger i = sel.firstIndex; i != NSNotFound; i = [sel indexGreaterThanIndex:i]) {
        if (i < _games.count) [games addObject:_games[i]];
    }
    return games;
}

- (BOOL)selectionAllIgnored
{
    NSArray *games = [self selectedGames];
    for (GMGame *g in games) {
        if (!g.ignored) return NO;
    }
    return games.count > 0;
}

- (GMQueueItem *)selectedItem
{
    NSInteger row = _queueTable.selectedRow;
    return row >= 0 && row < (NSInteger)_items.count ? _items[row] : nil;
}

- (BOOL)anyDone
{
    for (GMQueueItem *it in _items) {
        if (it.finished) return YES;
    }
    return NO;
}

- (BOOL)canDownloadSelected
{
    return _place < GMViewCount && self.selectedView != GMViewOld && _gamesTable.numberOfSelectedRows > 0;
}

- (BOOL)canRecycle
{
    return _place == GMViewOld && (_filesOutline.numberOfSelectedRows > 0 || _rows.count > 0);
}

- (void)updateButtons
{
    NSInteger view = self.selectedView;
    BOOL old = view == GMViewOld;
    BOOL games = _gamesTable.numberOfSelectedRows > 0;
    _primaryButton.hidden = view != GMViewUpdates && view != GMViewMissing;
    _primaryButton.title = view == GMViewUpdates ? @"Update All" : @"Download All Missing";
    _primaryButton.enabled = _account.signedIn && (view == GMViewUpdates ? _folder.countUpdates : _folder.countMissing) > 0;
    _downloadButton.hidden = old;
    _downloadButton.enabled = [self canDownloadSelected];
    _verifyButton.hidden = old;
    _verifyButton.enabled = games;
    _recycleButton.hidden = !old;
    _recycleButton.enabled = [self canRecycle];
    GMInstalled *in = [self chosenInstall];
    _installButton.hidden = old;
    _installButton.title = !in ? @"Install…" : [_installer upgradeReady:in.gogID] ? @"Upgrade…" : @"Reinstall…";
    _installButton.enabled = in ? [self canUpgrade] : [self canInstall:nil];
    _playButton.hidden = old;
    _playButton.enabled = [self chosenProgram] != nil;
    if (_place == GMPlaceInstalled) {
        _primaryButton.hidden = NO;
        _primaryButton.title = @"Upgrade All…";
        _primaryButton.enabled = !_installer.busy && _installer.upgradesReady.count > 0;
    }
    _ignoreButton.title = [self selectionAllIgnored] ? @"Stop Ignoring" : @"Ignore";
    _ignoreButton.enabled = games;

    GMQueueItem *it = [self selectedItem];
    _pauseButton.title = it.state == GMItemPaused ? @"Resume" : @"Pause";
    _pauseButton.enabled = it && !it.finished;
    _retryButton.enabled = it.retryable;
    _removeButton.enabled = it != nil;
    _clearButton.enabled = [self anyDone];
    _pauseAllButton.title = _allPaused ? @"Resume All" : @"Pause All";
}

// The tables

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table
{
    if (table == _gamesTable) return (NSInteger)_games.count;
    if (table == _activitiesTable) return (NSInteger)_activities.count;
    return (NSInteger)_items.count;
}

- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    NSString *key = column.identifier;
    if (table == _gamesTable) {
        GMGame *g = _games[row];
        if ([key isEqual:@"title"]) return g.hidden ? [g.title stringByAppendingString:@" (hidden on GOG)"] : g.title;
        if ([key isEqual:@"status"]) return GMCategoryName(g.category);
        if ([key isEqual:@"fetch"]) return g.fetchBytes ? GMHumanBytes(g.fetchBytes) : @"";
        if ([key isEqual:@"installed"]) {
            NSString *where = [_installer whereInstalled:g.gogID];
            return [_installer upgradeReady:g.gogID] ? [where stringByReplacingOccurrencesOfString:@"Here" withString:@"Here (upgrade)"] : where;
        }
        return @"";
    }
    if (table == _activitiesTable) {
        GMActivity *a = _activities[row];
        if ([key isEqual:@"startedAt"]) {
            return a.startedAt ? [NSDateFormatter localizedStringFromDate:a.startedAt dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterMediumStyle] : @"";
        }
        if ([key isEqual:@"kind"]) return [a.kind isEqual:@"scan"] ? @"Scan" : [a.kind isEqual:@"sync"] ? @"Sync" : a.kind;
        if ([key isEqual:@"state"]) return a.state == GMActivityRunning ? @"Running" : a.state == GMActivityFailed ? @"Failed" : @"Done";
        if ([key isEqual:@"stage"]) {
            if (a.state != GMActivityRunning) return @"";
            return a.total > 0 ? [NSString stringWithFormat:@"%@ %lld of %lld", a.stage ?: @"", (long long)a.done, (long long)a.total] : a.stage ?: @"";
        }
        return @"";
    }
    GMQueueItem *it = _items[row];
    if ([key isEqual:@"title"]) return it.title;
    if ([key isEqual:@"set"]) return GMShownSetKey(it.setKey);
    if ([key isEqual:@"state"]) return GMDisplayState(it.state);
    if ([key isEqual:@"progress"]) {
        if (!it.bytesTotal) return @"";
        NSString *p = [NSString stringWithFormat:@"%@ of %@", GMHumanBytes(it.bytesDone), GMHumanBytes(it.bytesTotal)];
        return it.rate && it.state == GMItemActive ? [p stringByAppendingFormat:@" (%@/s)", GMHumanBytes(it.rate)] : p;
    }
    if ([key isEqual:@"why"]) return it.why ?: @"";
    return @"";
}

/* The games' icons beside their titles, fetched as rows are drawn. */
- (void)tableView:(NSTableView *)table willDisplayCell:(id)cell forTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    if (table != _gamesTable || ![cell isKindOfClass:[GMIconTitleCell class]] || row < 0 || row >= (NSInteger)_games.count) return;
    GMGame *g = _games[row];
    [(GMIconTitleCell *)cell setIcon:[_icons iconOfGame:g.gogID url:g.iconURL]];
}

/* Icons come in bursts: one redraw for those of the next moment. */
- (void)iconCame
{
    if (_iconsDue) return;
    _iconsDue = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), dispatch_get_main_queue(), ^{
        self->_iconsDue = NO;
        [self->_gamesTable setNeedsDisplay:YES];
    });
}

- (void)tableViewSelectionDidChange:(NSNotification *)note
{
    if (note.object == _gamesTable) [self readFiles];
    if (note.object == _activitiesTable) [self showReport];
    [self updateButtons];
}

// The outlines: the sidebar, and the files of the selected games (sets,
// their parts; or old installers)

- (NSInteger)outlineView:(NSOutlineView *)outline numberOfChildrenOfItem:(id)item
{
    if (outline == _sidebar) return (NSInteger)(item ? ((GMSidebarRow *)item).children : _groups).count;
    if (!item) return (NSInteger)_rows.count;
    if ([item isKindOfClass:[GMFileSet class]]) return (NSInteger)[self partsOf:item].count;
    return 0;
}

- (id)outlineView:(NSOutlineView *)outline child:(NSInteger)index ofItem:(id)item
{
    if (outline == _sidebar) return (item ? ((GMSidebarRow *)item).children : _groups)[(NSUInteger)index];
    if (!item) return _rows[index];
    return [self partsOf:item][(NSUInteger)index];
}

- (BOOL)outlineView:(NSOutlineView *)outline isItemExpandable:(id)item
{
    if (outline == _sidebar) return ((GMSidebarRow *)item).children.count > 0;
    return [item isKindOfClass:[GMFileSet class]] && [self partsOf:item].count > 1;
}

- (NSString *)countOfPlace:(NSInteger)place
{
    NSInteger n = 0;
    if (place == GMPlaceDownloads) {
        for (GMQueueItem *it in [_connection latest:@"QueueItem"]) n += !it.finished;
    } else if (place == GMPlaceInstalled) {
        for (GMGame *g in _allGames) n += [_installer installedGame:g.gogID] != nil;
    } else if (place < GMViewCount) {
        n = [_folder countOfView:place];
    }
    return n ? [NSString stringWithFormat:@"%ld", (long)n] : @"";
}

- (id)outlineView:(NSOutlineView *)outline objectValueForTableColumn:(NSTableColumn *)column byItem:(id)item
{
    NSString *key = column.identifier;
    if (outline == _sidebar) {
        GMSidebarRow *row = item;
        if ([key isEqual:@"count"]) return row.place >= 0 ? [self countOfPlace:row.place] : @"";
#ifdef GNUSTEP
        /* GNUstep draws no source list's headings: in capitals, they stand out. */
        return row.place < 0 ? row.title.uppercaseString : row.title;
#else
        return row.title;
#endif
    }
    if ([item isKindOfClass:[GMFileSet class]]) {
        GMFileSet *s = item;
        NSArray<GMGameFile *> *parts = [self partsOf:s];
        if (parts.count == 1) return [self outlineView:outline objectValueForTableColumn:column byItem:parts.firstObject];
        if ([key isEqual:@"name"]) return [NSString stringWithFormat:@"%@ (%lu parts)", GMShownSetKey(s.key), (unsigned long)parts.count];
        if ([key isEqual:@"category"]) return GMCategoryName(s.category);
        if ([key isEqual:@"os"]) return GMDisplayOS(s.os);
        if ([key isEqual:@"size"]) {
            int64_t n = 0;
            for (GMGameFile *f in parts) n += MAX(f.bytes, 0);
            return GMHumanBytes(n);
        }
        return @"";
    }
    if ([item isKindOfClass:[GMOldFile class]]) {
        GMOldFile *o = item;
        if ([key isEqual:@"name"]) return o.sub.length ? [NSString stringWithFormat:@"%@/%@", o.sub, o.name] : o.name;
        if ([key isEqual:@"category"]) return GMOldVerdictName(o.verdict);
        if ([key isEqual:@"size"]) return GMHumanBytes(o.size);
        return @"";
    }
    GMGameFile *f = item;
    if ([key isEqual:@"name"]) return f.filename ?: f.name;
    if ([key isEqual:@"category"]) return f.wanted ? GMCategoryName(f.category) : @"Filtered out";
    if ([key isEqual:@"os"]) return GMDisplayOS(f.os);
    if ([key isEqual:@"language"]) return f.language;
    if ([key isEqual:@"size"]) return f.bytes >= 0 ? GMHumanBytes(f.bytes) : f.statedSize ?: @"";
    return @"";
}

- (BOOL)outlineView:(NSOutlineView *)outline isGroupItem:(id)item
{
    return outline == _sidebar && ((GMSidebarRow *)item).place < 0;
}

- (BOOL)outlineView:(NSOutlineView *)outline shouldSelectItem:(id)item
{
    return outline != _sidebar || ((GMSidebarRow *)item).place >= 0;
}

/* The sidebar's counts small and grey; on GNUstep, which draws no source
   list, its headings too (macOS' source list draws its own). */
- (void)outlineView:(NSOutlineView *)outline willDisplayCell:(id)cell forTableColumn:(NSTableColumn *)column item:(id)item
{
    if (outline != _sidebar || ![cell isKindOfClass:[NSTextFieldCell class]]) return;
    BOOL group = ((GMSidebarRow *)item).place < 0;
    if ([column.identifier isEqual:@"count"]) {
        [cell setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
        [cell setTextColor:[NSColor disabledControlTextColor]];
        return;
    }
#ifdef GNUSTEP
    [cell setFont:group ? [NSFont boldSystemFontOfSize:[NSFont smallSystemFontSize]] : [NSFont systemFontOfSize:[NSFont systemFontSize]]];
    [cell setTextColor:group ? [NSColor disabledControlTextColor] : [NSColor controlTextColor]];
#else
    (void)group;
#endif
}

- (void)outlineViewSelectionDidChange:(NSNotification *)note
{
    if (note.object == _sidebar) {
        if (_choosing) return;
        NSInteger row = _sidebar.selectedRow;
        GMSidebarRow *r = row >= 0 ? [_sidebar itemAtRow:row] : nil;
        if (!r) return;  // none chosen (as reloading leaves it on GNUstep): the place stays
        if (r.place >= 0 && r.place != _place) [self selectPlace:r.place];
        return;
    }
    [self updateButtons];
}

// The context menus: the row clicked chosen, when it is not among those
// chosen, so the menu acts on what it shows (as Finder's)

- (void)menuNeedsUpdate:(NSMenu *)menu
{
    for (NSTableView *table in @[ _gamesTable, _filesOutline, _queueTable ]) {
        if (table.menu != menu) continue;
        NSInteger row = table.clickedRow;
        if (row >= 0 && ![table isRowSelected:row]) [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    }
    NSString *action = [self programsActionOf:menu];
    if (action) [self fillPrograms:menu action:action];
}

/* The action of a submenu of programs (the XIB's has one item, a model
   copied for each program), or nil. */
- (NSString *)programsActionOf:(NSMenu *)menu
{
    NSMenuItem *first = menu.itemArray.firstObject;
    if (!first.action) return nil;
    NSString *name = NSStringFromSelector(first.action);
    return [name isEqual:@"playProgram:"] || [name isEqual:@"makeDefaultProgram:"] ? name : nil;
}

- (void)fillPrograms:(NSMenu *)menu action:(NSString *)action
{
    NSMenuItem *model = _programItems[action];
    if (!model) model = _programItems[action] = [menu.itemArray.firstObject copy];
    [menu removeAllItems];
    GMInstalled *in = [self chosenInstall];
    for (GMProgram *p in in.programs) {
        NSMenuItem *item = [model copy];
        item.title = p.name.length ? p.name : p.path.lastPathComponent;
        item.representedObject = p.choice;
        [menu addItem:item];
    }
    if (!menu.numberOfItems) [menu addItem:[model copy]];
}

// Actions

- (void)refused:(NSString *)operation problem:(NSString *)problem
{
    if (!problem) return;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = GMRefusedMessage(operation);
    alert.informativeText = problem;
    [alert beginSheetModalForWindow:self.window completionHandler:nil];
}

- (void)call:(NSString *)name parameters:(NSDictionary *)parameters
{
    [_connection call:name
           parameters:parameters
                 done:^(id result, NSString *problem) {
                     [self refused:name problem:problem];
                     [self readGamesSoon];
                 }];
}

- (IBAction)search:(id)sender
{
    [self reload];
}

/* Edit > Find: the search field, in the toolbar. */
- (IBAction)performFindPanelAction:(id)sender
{
    if (!self.window.toolbar.isVisible) self.window.toolbar.visible = YES;
    [self.window makeFirstResponder:_searchField];
}

- (IBAction)sync:(id)sender
{
    [self call:@"Sync" parameters:@{ @"Force": @NO, @"Names": @NO }];
}

- (IBAction)syncAgain:(id)sender
{
    [self call:@"Sync" parameters:@{ @"Force": @YES, @"Names": @YES }];
}

- (IBAction)scan:(id)sender
{
    [self call:@"Scan" parameters:nil];
}

- (IBAction)signInToGOG:(id)sender
{
    if (!_gogSignIn) _gogSignIn = [[GMGOGSignInController alloc] initWithConnection:_connection];
    [_gogSignIn beginSheetForWindow:self.window];
}

- (IBAction)signOutOfGOG:(id)sender
{
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Sign the server out of GOG?";
    alert.informativeText = @"It can’t sync or download until it is signed in to GOG again.";
    [alert addButtonWithTitle:@"Sign Out"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:self.window
                  completionHandler:^(NSModalResponse r) {
                      if (r == NSAlertFirstButtonReturn) [self call:@"SignOut" parameters:nil];
                  }];
}

- (IBAction)primaryAction:(id)sender
{
    if (_place == GMPlaceInstalled) {
        [self upgradeAll:sender];
        return;
    }
    [self download:@[] views:@[ self.selectedView == GMViewUpdates ? @"updates" : @"missing" ] answers:@[]];
}

- (IBAction)updateAll:(id)sender
{
    [self download:@[] views:@[ @"updates" ] answers:@[]];
}

- (IBAction)downloadMissing:(id)sender
{
    [self download:@[] views:@[ @"missing" ] answers:@[]];
}

/* The games' downloads queued by the server, one view after another; when
   none of them had anything to queue, the user is told so. */
- (void)download:(NSArray *)games views:(NSArray<NSString *> *)views answers:(NSArray<NSString *> *)answers
{
    if (!views.count) {
        [self readGamesSoon];
        if ([[NSSet setWithArray:answers] isEqual:[NSSet setWithObject:@"nothing to download"]]) {
            NSAlert *alert = [[NSAlert alloc] init];
            alert.messageText = @"Nothing to download";
            alert.informativeText = games.count ? @"The selected games have no missing installers and no updates."
                                                : @"No game in this view has anything to download.";
            [alert beginSheetModalForWindow:self.window completionHandler:nil];
        }
        return;
    }
    [_connection call:@"Download"
           parameters:@{ @"View": views[0], @"Games": games }
                 done:^(id result, NSString *problem) {
                     if (problem) {
                         [self refused:@"Download" problem:problem];
                         [self readGamesSoon];
                         return;
                     }
                     [self download:games
                              views:[views subarrayWithRange:NSMakeRange(1, views.count - 1)]
                            answers:[answers arrayByAddingObject:[result isKindOfClass:[NSString class]] ? result : @""]];
                 }];
}

- (IBAction)downloadSelected:(id)sender
{
    // The sets chosen in the files list, else what the view would take
    NSMutableArray *sets = [NSMutableArray array];
    NSIndexSet *sel = _filesOutline.selectedRowIndexes;
    for (NSUInteger i = sel.firstIndex; i != NSNotFound; i = [sel indexGreaterThanIndex:i]) {
        id item = [_filesOutline itemAtRow:(NSInteger)i];
        GMFileSet *s = [item isKindOfClass:[GMFileSet class]] ? item : [item isKindOfClass:[GMGameFile class]] ? ((GMGameFile *)item).set : nil;
        if (s.id && ![sets containsObject:s.id]) [sets addObject:s.id];
    }
    if (sets.count) {
        [self call:@"DownloadSets" parameters:@{ @"Sets": sets, @"AnyFile": @YES, @"Adopt": @NO }];
        return;
    }
    NSMutableArray *ids = [NSMutableArray array];
    for (GMGame *g in [self selectedGames]) [ids addObject:@(g.gogID)];
    // A game's updates and missing installers, except in the view of one
    NSInteger view = self.selectedView;
    [self download:ids
             views:view == GMViewUpdates ? @[ @"updates" ] : view == GMViewMissing ? @[ @"missing" ] : @[ @"updates", @"missing" ]
           answers:@[]];
}

- (IBAction)ignore:(id)sender
{
    BOOL ignored = ![self selectionAllIgnored];
    for (GMGame *g in [self selectedGames]) {
        [self call:@"Ignore" parameters:@{ @"Key": [NSString stringWithFormat:@"g:%lld", (long long)g.gogID], @"Ignored": @(ignored) }];
    }
}

- (IBAction)verify:(id)sender
{
    // The games' files present, read first (a job)
    NSArray *ids = [self selectedGameIDs];
    [_connection read:^id(NSManagedObjectContext *c) {
        NSMutableArray *files = [NSMutableArray array];
        for (NSManagedObjectID *gid in ids) {
            GMGame *g = (GMGame *)[c existingObjectWithID:gid error:NULL];
            for (GMGameFile *f in g.wholeFiles)
                if (f.id) [files addObject:f.id];
        }
        return files;
    }
                 done:^(id files, NSString *problem) {
                     if (problem) {
                         [self refused:@"Verify" problem:problem];
                         return;
                     }
                     [self call:@"Verify" parameters:@{ @"Files": files }];
                 }];
}

/* The old installers chosen (else all of the selected games'): checked
   with GOG by the server first, then recycled once the user agrees. */
- (IBAction)recycle:(id)sender
{
    NSMutableArray *paths = [NSMutableArray array];
    NSIndexSet *sel = _filesOutline.selectedRowIndexes;
    NSArray *chosen = sel.count ? @[] : _rows;
    for (NSUInteger i = sel.firstIndex; i != NSNotFound; i = [sel indexGreaterThanIndex:i]) chosen = [chosen arrayByAddingObject:[_filesOutline itemAtRow:(NSInteger)i]];
    for (id item in chosen)
        if ([item isKindOfClass:[GMOldFile class]]) [paths addObject:((GMOldFile *)item).path];
    if (!paths.count) return;
    _statusField.stringValue = @"Checking these games with GOG first…";
    [_progress startAnimation:nil];
    [_connection call:@"Recycle"
           parameters:@{ @"Paths": paths, @"Delete": @NO, @"OnlyCopy": @NO, @"Run": @NO }
                 done:^(id plan, NSString *problem) {
                     [self showStatus];
                     if (problem) {
                         [self refused:@"Recycle" problem:problem];
                         return;
                     }
                     [self confirmRecycling:plan paths:paths];
                 }];
}

/* The folder reorganized into game folders: the server's plan shown, then
   the moves made once the user agrees. */
- (IBAction)reorganize:(id)sender
{
    _statusField.stringValue = @"Looking for installers outside game folders…";
    [_progress startAnimation:nil];
    [_connection call:@"Reorganize"
           parameters:@{ @"Run": @NO }
                 done:^(id plan, NSString *problem) {
                     [self showStatus];
                     if (problem) {
                         [self refused:@"Reorganize" problem:problem];
                         return;
                     }
                     [self confirmSorting:[plan isKindOfClass:[NSArray class]] ? plan : @[]];
                 }];
}

- (void)confirmSorting:(NSArray<NSDictionary *> *)plan
{
    NSMutableSet *folders = [NSMutableSet set];
    NSMutableArray *stay = [NSMutableArray array];
    NSInteger go = 0;
    for (NSDictionary *f in plan) {
        if ([f[@"Moves"] boolValue]) {
            go++;
            [folders addObject:f[@"Folder"] ?: @""];
        } else {
            [stay addObject:[NSString stringWithFormat:@"– %@ (%@)", f[@"Path"], f[@"Status"]]];
        }
    }
    NSAlert *alert = [[NSAlert alloc] init];
    if (go) {
        alert.messageText = [NSString stringWithFormat:@"Move %ld file%@ into %lu game folder%@?", (long)go, go == 1 ? @"" : @"s",
                                                       (unsigned long)folders.count, folders.count == 1 ? @"" : @"s"];
    } else {
        alert.messageText = plan.count ? @"None of these files can be moved." : @"Every installer is in its game’s folder already.";
    }
    NSMutableString *info = [NSMutableString string];
    if (go) [info appendString:@"Each goes into its game’s folder, named as GOG names the game, under the same name. Folders left empty are removed. Nothing is replaced or deleted, and every move is logged.\n"];
    if (!_folder.writable && go) [info appendString:@"\nFirst allow changes in Preferences: the folder is read-only.\n"];
    if (stay.count) {
        [info appendFormat:@"\n%lu stay where they are:\n", (unsigned long)stay.count];
        NSUInteger shown = MIN(stay.count, (NSUInteger)12);
        [info appendString:[[stay subarrayWithRange:NSMakeRange(0, shown)] componentsJoinedByString:@"\n"]];
        if (stay.count > shown) [info appendFormat:@"\n…and %lu more (see Activity)", (unsigned long)(stay.count - shown)];
    }
    alert.informativeText = info;
    BOOL can = go && _folder.writable;
    if (can) [alert addButtonWithTitle:@"Move"];
    [alert addButtonWithTitle:can ? @"Cancel" : @"OK"];
    [alert beginSheetModalForWindow:self.window
                  completionHandler:^(NSModalResponse r) {
                      if (!can || r != NSAlertFirstButtonReturn) return;
                      [self call:@"Reorganize" parameters:@{ @"Run": @YES }];
                  }];
}

- (void)confirmRecycling:(NSArray *)plan paths:(NSArray *)paths
{
    NSMutableArray *lines = [NSMutableArray array];
    NSInteger go = 0;
    for (NSDictionary *f in [plan isKindOfClass:[NSArray class]] ? plan : @[]) {
        BOOL yes = [f[@"Status"] isEqual:@"recycle"];
        go += yes;
        [lines addObject:[NSString stringWithFormat:@"%@ %@%@", yes ? @"•" : @"–", f[@"Path"],
                                                    yes ? @"" : [NSString stringWithFormat:@" (%@)", f[@"Status"]]]];
    }
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = go ? [NSString stringWithFormat:@"Move %ld old installer%@ to the bin?", (long)go, go == 1 ? @"" : @"s"]
                           : @"None of these can be moved to the bin.";
    alert.informativeText = [lines componentsJoinedByString:@"\n"];
    if (go) [alert addButtonWithTitle:@"Move to Bin"];
    [alert addButtonWithTitle:go ? @"Cancel" : @"OK"];
    [alert beginSheetModalForWindow:self.window
                  completionHandler:^(NSModalResponse r) {
                      if (!go || r != NSAlertFirstButtonReturn) return;
                      [self call:@"Recycle" parameters:@{ @"Paths": paths, @"Delete": @NO, @"OnlyCopy": @NO, @"Run": @YES }];
                  }];
}

- (IBAction)pauseAll:(id)sender
{
    BOOL paused = !_allPaused;
    [_connection call:@"PauseAll"
           parameters:@{ @"Paused": @(paused) }
                 done:^(id result, NSString *problem) {
                     [self refused:@"PauseAll" problem:problem];
                     if (!problem) self->_allPaused = paused;
                     [self updateButtons];
                     [self showStatus];
                 }];
}

- (IBAction)pauseItem:(id)sender
{
    GMQueueItem *it = [self selectedItem];
    if (it && !it.finished) [self call:@"PauseItem" parameters:@{ @"Item": @(it.itemID), @"Paused": @(it.state != GMItemPaused) }];
}

- (IBAction)retryItem:(id)sender
{
    GMQueueItem *it = [self selectedItem];
    if (it.retryable) [self call:@"RetryItem" parameters:@{ @"Item": @(it.itemID) }];
}

/* A download that has begun loses what it fetched: asked first. */
- (IBAction)removeItem:(id)sender
{
    GMQueueItem *it = [self selectedItem];
    if (!it) return;
    int64_t itemID = it.itemID;
    if (!it || it.finished || it.bytesDone <= 0) {
        [self call:@"RemoveItem" parameters:@{ @"Item": @(itemID) }];
        return;
    }
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = [NSString stringWithFormat:@"Remove the download of “%@”?", it.title ?: @""];
    alert.informativeText = [NSString stringWithFormat:@"The %@ downloaded so far are deleted.", GMHumanBytes(it.bytesDone)];
    [alert addButtonWithTitle:@"Remove"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:self.window
                  completionHandler:^(NSModalResponse r) {
                      if (r == NSAlertFirstButtonReturn) [self call:@"RemoveItem" parameters:@{ @"Item": @(itemID) }];
                  }];
}

- (IBAction)delete:(id)sender
{
    if (_place == GMPlaceDownloads) [self removeItem:sender];
}

- (IBAction)clearDone:(id)sender
{
    [self call:@"ClearDone" parameters:nil];
}

// Installs: the installer's, shown in the install sheet

/* The one game chosen, or nil. */
- (GMGame *)chosenGame
{
    NSArray *games = [self selectedGames];
    return games.count == 1 && GMLibraryPlace(_place) && _place != GMViewOld ? games[0] : nil;
}

/* The chosen game as installed here, or nil. */
- (GMInstalled *)chosenInstall
{
    GMGame *g = [self chosenGame];
    return g ? [_installer installedGame:g.gogID] : nil;
}

- (GMProgram *)chosenProgram
{
    GMInstalled *in = [self chosenInstall];
    return in ? [_installer defaultProgramOf:in] : nil;
}

/* The set chosen in the files list, when the files list's menu asks. */
- (GMFileSet *)chosenSetFor:(id)sender
{
    if (![sender isKindOfClass:[NSMenuItem class]] || [sender menu] != _filesOutline.menu) return nil;
    id item = _filesOutline.selectedRow >= 0 ? [_filesOutline itemAtRow:_filesOutline.selectedRow] : nil;
    return [item isKindOfClass:[GMFileSet class]] ? item : [item isKindOfClass:[GMGameFile class]] ? ((GMGameFile *)item).set : nil;
}

- (BOOL)canInstall:(id)sender
{
    GMGame *g = [self chosenGame];
    if (!g || _installer.busy || !_installer.installs) return NO;
    return [self chosenSetFor:sender] != nil || ![_installer installedGame:g.gogID];
}

- (BOOL)canUpgrade
{
    GMInstalled *in = [self chosenInstall];
    return in && !_installer.busy && in.origin == GMInstallOffline;
}

- (BOOL)canUninstall
{
    GMInstalled *in = [self chosenInstall];
    return in && !_installer.busy && in.origin != GMInstallGalaxy;
}

- (void)play:(GMProgram *)program remember:(BOOL)remember
{
    GMInstalled *in = [self chosenInstall];
    if (!in) return;
    [self refused:@"Play" problem:[_installer play:in program:program remember:remember]];
}

- (IBAction)play:(id)sender
{
    [self play:nil remember:NO];
}

- (GMProgram *)programOf:(id)sender
{
    NSDictionary *choice = [sender isKindOfClass:[NSMenuItem class]] ? [sender representedObject] : nil;
    return choice ? [[self chosenInstall] programFor:choice] : nil;
}

- (IBAction)playProgram:(id)sender
{
    GMProgram *p = [self programOf:sender];
    if (p) [self play:p remember:NO];
}

- (IBAction)makeDefaultProgram:(id)sender
{
    GMInstalled *in = [self chosenInstall];
    GMProgram *p = [self programOf:sender];
    if (in && p && ![GMInstalls remember:p.choice for:in.gogID]) [self refused:@"Play" problem:@"the default program couldn’t be saved"];
}

- (IBAction)showInstallFolder:(id)sender
{
    GMInstalled *in = [self chosenInstall];
    if (in.path.length) [[NSWorkspace sharedWorkspace] selectFile:in.path inFileViewerRootedAtPath:@""];
}

/* A task planned by the installer, then shown in the sheet. */
- (void)begin:(GMPlanMode)mode game:(GMGame *)g set:(GMFileSet *)set count:(NSString *)count done:(void (^)(BOOL ran, BOOL succeeded))done
{
    [_installer prepare:mode
                   game:g.objectID
                    set:set.objectID
                   done:^(GMInstallTask *task, NSString *problem) {
                       if (!task) {
                           [self refused:@"Install" problem:problem];
                           if (done) done(NO, NO);
                           return;
                       }
                       [self->_installSheet beginSheetForWindow:self.window
                                                           task:task
                                                          count:count
                                                           done:^(BOOL ran, BOOL succeeded) {
                                                               [self updateButtons];
                                                               if (done) done(ran, succeeded);
                                                           }];
                   }];
    [self updateButtons];
}

- (IBAction)installOrUpgrade:(id)sender
{
    if ([self chosenInstall]) [self upgradeGame:sender];
    else [self installGame:sender];
}

- (IBAction)installGame:(id)sender
{
    GMGame *g = [self chosenGame];
    if (g && [self canInstall:sender]) [self begin:GMPlanInstall game:g set:[self chosenSetFor:sender] count:nil done:nil];
}

- (IBAction)upgradeGame:(id)sender
{
    GMGame *g = [self chosenGame];
    if (g && [self canUpgrade]) [self begin:GMPlanUpgrade game:g set:nil count:nil done:nil];
}

- (IBAction)uninstallGame:(id)sender
{
    GMGame *g = [self chosenGame];
    if (g && [self canUninstall]) [self begin:GMPlanUninstall game:g set:nil count:nil done:nil];
}

/* Each installed game with an upgrade ready, once the user agrees: one
   after another, unasked; one that can't is passed over, and the first
   that doesn't succeed stops the rest. */
- (IBAction)upgradeAll:(id)sender
{
    NSMutableArray<GMGame *> *games = [NSMutableArray array];
    for (GMGame *g in _allGames)
        if ([_installer upgradeReady:g.gogID]) [games addObject:g];
    if (!games.count || _installer.busy) return;
    NSMutableArray *lines = [NSMutableArray array];
    for (GMGame *g in games) [lines addObject:[NSString stringWithFormat:@"• %@ (%@)", g.title, [_installer installedGame:g.gogID].version]];
    [lines addObject:@""];
    [lines addObject:@"Each installs GOG’s installer over its install, in its folder, with its installed DLC: saved games and settings stay. "
                     @"Each goes ahead without asking; one that can’t is skipped, and the first that doesn’t succeed stops the rest."];
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = [NSString stringWithFormat:@"Upgrade %lu game%@, one after another?", (unsigned long)games.count, games.count == 1 ? @"" : @"s"];
    alert.informativeText = [lines componentsJoinedByString:@"\n"];
    [alert addButtonWithTitle:@"Upgrade"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:self.window
                  completionHandler:^(NSModalResponse r) {
                      if (r == NSAlertFirstButtonReturn) [self upgrade:games at:0];
                  }];
}

- (void)upgrade:(NSArray<GMGame *> *)games at:(NSUInteger)i
{
    if (i >= games.count) return;
    NSString *count = [NSString stringWithFormat:@"%lu of %lu", (unsigned long)i + 1, (unsigned long)games.count];
    [self begin:GMPlanUpgrade
           game:games[i]
            set:nil
          count:count
           done:^(BOOL ran, BOOL succeeded) {
               if (ran && !succeeded) return;
               dispatch_async(dispatch_get_main_queue(), ^{
                   [self upgrade:games at:i + 1];
               });
           }];
}

/* Each item as what it would do now: enabled, and titled for it. */
- (BOOL)validateMenuItem:(NSMenuItem *)item
{
    SEL a = item.action;
    GMQueueItem *it = [self selectedItem];
    if (GMSameSelector(a, @selector(showPlace:))) {
        item.state = item.tag == _place ? NSControlStateValueOn : NSControlStateValueOff;
        return YES;
    }
    if (GMSameSelector(a, @selector(toggleSidebar:))) {
        item.title = [self sidebarShown] ? @"Hide Sidebar" : @"Show Sidebar";
        return YES;
    }
    if (GMSameSelector(a, @selector(sync:)) || GMSameSelector(a, @selector(syncAgain:))) return _account.signedIn;
    if (GMSameSelector(a, @selector(signInToGOG:))) return !_account.signedIn;
    if (GMSameSelector(a, @selector(signOutOfGOG:))) return _account.signedIn;
    if (GMSameSelector(a, @selector(updateAll:))) return _account.signedIn && _folder.countUpdates > 0;
    if (GMSameSelector(a, @selector(downloadMissing:))) return _account.signedIn && _folder.countMissing > 0;
    if (GMSameSelector(a, @selector(downloadSelected:))) return [self canDownloadSelected];
    if (GMSameSelector(a, @selector(play:))) return [self chosenProgram] != nil;
    if (GMSameSelector(a, @selector(playProgram:)) || GMSameSelector(a, @selector(makeDefaultProgram:))) {
        GMInstalled *in = [self chosenInstall];
        if (GMSameSelector(a, @selector(makeDefaultProgram:)))
            item.state = in && [item.representedObject isEqual:[_installer defaultProgramOf:in].choice] ? NSControlStateValueOn : NSControlStateValueOff;
        return in != nil && item.representedObject != nil;
    }
    if (GMSameSelector(a, @selector(showInstallFolder:))) return [self chosenInstall] != nil;
    if (GMSameSelector(a, @selector(installGame:))) return [self canInstall:item];
    if (GMSameSelector(a, @selector(upgradeGame:))) {
        GMInstalled *in = [self chosenInstall];
        item.title = in && ![_installer upgradeReady:in.gogID] ? @"Reinstall…" : @"Upgrade…";
        return [self canUpgrade];
    }
    if (GMSameSelector(a, @selector(uninstallGame:))) return [self canUninstall];
    if (GMSameSelector(a, @selector(upgradeAll:))) return !_installer.busy && _installer.upgradesReady.count > 0;
    if (GMSameSelector(a, @selector(verify:))) return _place < GMViewCount && _place != GMViewOld && _gamesTable.numberOfSelectedRows > 0;
    if (GMSameSelector(a, @selector(recycle:))) return [self canRecycle];
    if (GMSameSelector(a, @selector(reorganize:))) return _folder.listed;
    if (GMSameSelector(a, @selector(ignore:))) {
        BOOL many = _gamesTable.numberOfSelectedRows > 1;
        item.title = [self selectionAllIgnored] ? (many ? @"Stop Ignoring Games" : @"Stop Ignoring Game") : (many ? @"Ignore Games" : @"Ignore Game");
        return _place < GMViewCount && _gamesTable.numberOfSelectedRows > 0;
    }
    if (GMSameSelector(a, @selector(pauseItem:))) {
        item.title = it.state == GMItemPaused ? @"Resume Download" : @"Pause Download";
        return it && !it.finished;
    }
    if (GMSameSelector(a, @selector(retryItem:))) return it.retryable;
    if (GMSameSelector(a, @selector(removeItem:))) return it != nil;
    if (GMSameSelector(a, @selector(delete:))) return _place == GMPlaceDownloads && it != nil;
    if (GMSameSelector(a, @selector(pauseAll:))) {
        item.title = _allPaused ? @"Resume All Downloads" : @"Pause All Downloads";
        return YES;
    }
    if (GMSameSelector(a, @selector(clearDone:))) return [self anyDone];
    return YES;
}

@end
