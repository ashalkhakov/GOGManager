// GMMainWindowController: the window over a server (MainWindow.xib), laid
// out as the HIG has a library window: a source list of places (the views
// Updates, Missing, Downloaded, All Games and Old Installers, with their
// counts; the server's Downloads and Activity), the place's page beside
// it, a toolbar (Sync, Scan Folder, what the server is doing, Search),
// and a bottom bar (the GOG account, the installers folder).
//
// The library's page lists the view's games (or those installed here),
// where each is installed, and a game's sets and files (or its old
// installers); the Downloads page the queue; the Activity page the
// server's syncs and scans, and the chosen one's report. The menus Go,
// Library and Downloads, and each list's context menu, act on the same.
// Installing, upgrading and uninstalling are the installer's (GMInstaller),
// shown in a sheet (GMInstallSheetController).
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <Cocoa/Cocoa.h>
#import "GMConnection.h"
#import "GMIconCache.h"
#import "GMInstaller.h"
#import "GMInstallSheetController.h"

NS_ASSUME_NONNULL_BEGIN

// The places: the views (GMViewKind, 0 to 4), then these.
typedef NS_ENUM(NSInteger, GMPlace) {
    GMPlaceDownloads = 5,
    GMPlaceActivity = 6,
    GMPlaceInstalled = 7,  // the library's page: the games installed here
    GMPlaceCount = 8,
};

// Its tables' and outlines' data source and delegate (MainWindow.xib), not
// declared as such: GNUstep's protocols make every method required.
@interface GMMainWindowController : NSWindowController

- (instancetype)initWithConnection:(GMConnection *)connection installer:(GMInstaller *)installer;
@property (nonatomic, readonly, strong) GMConnection *connection;
@property (nonatomic, readonly, strong) GMInstaller *installer;

@property (nonatomic, weak) IBOutlet NSOutlineView *sidebar;
@property (nonatomic, weak) IBOutlet NSSplitView *mainSplit;
@property (nonatomic, weak) IBOutlet NSView *libraryPage;
@property (nonatomic, weak) IBOutlet NSView *downloadsPage;
@property (nonatomic, weak) IBOutlet NSView *activityPage;
// The toolbar's
@property (nonatomic, weak) IBOutlet NSButton *syncButton;
@property (nonatomic, weak) IBOutlet NSButton *scanButton;
@property (nonatomic, weak) IBOutlet NSProgressIndicator *progress;
@property (nonatomic, weak) IBOutlet NSTextField *statusField;
@property (nonatomic, weak) IBOutlet NSSearchField *searchField;
// The bottom bar's
@property (nonatomic, weak) IBOutlet NSTextField *accountField;
@property (nonatomic, weak) IBOutlet NSButton *gogButton;
// The library's page
@property (nonatomic, weak) IBOutlet NSTableView *gamesTable;
@property (nonatomic, weak) IBOutlet NSOutlineView *filesOutline;
@property (nonatomic, weak) IBOutlet NSButton *primaryButton;
@property (nonatomic, weak) IBOutlet NSButton *downloadButton;
@property (nonatomic, weak) IBOutlet NSButton *ignoreButton;
@property (nonatomic, weak) IBOutlet NSButton *verifyButton;
@property (nonatomic, weak) IBOutlet NSButton *recycleButton;
@property (nonatomic, weak) IBOutlet NSButton *installButton;  // Install…, Upgrade… or Reinstall…
@property (nonatomic, weak) IBOutlet NSButton *playButton;
// The Downloads page
@property (nonatomic, weak) IBOutlet NSTableView *queueTable;
@property (nonatomic, weak) IBOutlet NSButton *pauseButton;
@property (nonatomic, weak) IBOutlet NSButton *retryButton;
@property (nonatomic, weak) IBOutlet NSButton *removeButton;
@property (nonatomic, weak) IBOutlet NSButton *clearButton;
@property (nonatomic, weak) IBOutlet NSButton *pauseAllButton;
// The Activity page
@property (nonatomic, weak) IBOutlet NSTableView *activitiesTable;
@property (nonatomic, strong) IBOutlet NSTextView *reportView;  // strong: a text view is not weakly referenced on macOS

// The place shown, and showing one (a Go item's tag; the self-test's).
@property (nonatomic, readonly) NSInteger place;
- (void)selectPlace:(NSInteger)place;
- (IBAction)showPlace:(nullable id)sender;
- (IBAction)toggleSidebar:(nullable id)sender;

- (IBAction)search:(nullable id)sender;
- (IBAction)sync:(nullable id)sender;
- (IBAction)syncAgain:(nullable id)sender;     // ignoring what is known
- (IBAction)scan:(nullable id)sender;
- (IBAction)signInToGOG:(nullable id)sender;
- (IBAction)signOutOfGOG:(nullable id)sender;  // asks first
- (IBAction)primaryAction:(nullable id)sender; // Update All, Download All Missing
- (IBAction)updateAll:(nullable id)sender;
- (IBAction)downloadMissing:(nullable id)sender;
- (IBAction)downloadSelected:(nullable id)sender;
- (IBAction)ignore:(nullable id)sender;        // or stop ignoring
- (IBAction)verify:(nullable id)sender;
- (IBAction)recycle:(nullable id)sender;       // asks first
- (IBAction)reorganize:(nullable id)sender;    // installers into game folders; asks first
- (IBAction)pauseAll:(nullable id)sender;      // or resume all
- (IBAction)pauseItem:(nullable id)sender;     // or resume it
- (IBAction)retryItem:(nullable id)sender;
- (IBAction)removeItem:(nullable id)sender;    // asks first when it has begun
- (IBAction)clearDone:(nullable id)sender;
- (IBAction)delete:(nullable id)sender;        // Edit > Delete: the chosen download removed
// The chosen game installed here: played, its program chosen (an item's
// represented GMProgram), its folder shown; installed (with its DLC, or
// the set chosen in the files list), upgraded or reinstalled, uninstalled
- (IBAction)play:(nullable id)sender;
- (IBAction)playProgram:(nullable id)sender;
- (IBAction)makeDefaultProgram:(nullable id)sender;
- (IBAction)showInstallFolder:(nullable id)sender;
- (IBAction)installOrUpgrade:(nullable id)sender;
- (IBAction)installGame:(nullable id)sender;
- (IBAction)upgradeGame:(nullable id)sender;
- (IBAction)uninstallGame:(nullable id)sender;
- (IBAction)upgradeAll:(nullable id)sender;     // each installed game with an upgrade ready, in turn; asks first

// The games the shown view lists (the self-test reads them), the view
// (the last one shown, on a server's page), the queue paused as a whole.
@property (nonatomic, readonly, copy) NSArray *shownGames;
// The games' icons (the self-test's).
@property (nonatomic, readonly, strong) GMIconCache *icons;
@property (nonatomic, readonly) NSInteger selectedView;
@property (nonatomic, readonly) BOOL allPaused;
// The install sheet (the self-test's).
@property (nonatomic, readonly, strong) GMInstallSheetController *installSheet;

@end

NS_ASSUME_NONNULL_END
