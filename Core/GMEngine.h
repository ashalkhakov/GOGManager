// GMEngine: what the server (and the command line) runs over one store
// and one installers folder: the GOG session, syncs and scans (one at a
// time, each an Activity in the store, its stage, progress and report
// there for the app to watch), the download queue, and the view, worked
// out again whenever what it depends on changes: a sync or scan, a set
// placed, the settings, the user's ignores and confirmed folders.
//
// The token is a file in the data folder (GMSession), never in the store.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMQueue.h"
#import "GMSync.h"
#import "GMView.h"
#import "GMRecycle.h"
#import "GMSort.h"

NS_ASSUME_NONNULL_BEGIN

@interface GMEngine : NSObject

// libraryRoot: the installers folder (made the store's Library); nil
// keeps the one the store has.
- (instancetype)initWithStore:(GMStore *)store dataFolder:(NSString *)dataFolder libraryRoot:(nullable NSString *)libraryRoot;

@property (nonatomic, readonly, strong) GMStore *store;
@property (nonatomic, readonly, strong) GMSession *session;
@property (nonatomic, readonly, strong) GMQueue *queue;
@property (nonatomic, readonly, copy) NSString *dataFolder;

// Whether start starts the download queue too (default YES; the command
// line's commands that download nothing leave it be).
@property (nonatomic) BOOL queueRuns;
// The queue started, the periodic sync (Settings.syncEvery minutes) on,
// and the folder scanned once.
- (void)start;
- (void)stop;

// Sign in with the address of the page GOG lands on (or its code): nil,
// or why not. The account in the store follows.
- (nullable NSString *)signInWithAddress:(NSString *)address;
- (void)signOut;

// Started in the background, one at a time: NO if one is running.
- (BOOL)syncForce:(BOOL)force names:(BOOL)names;
- (BOOL)scan;
@property (atomic, readonly) BOOL busy;

// What a view's action takes (Update all, Download all missing) from
// these games (gog ids; empty: all the view lists), queued.
- (GMAddSum *)downloadView:(GMViewKind)view games:(NSArray<NSNumber *> *)games;
// Sets by their ids (FileSet.id).
- (GMAddSum *)downloadSets:(NSArray<NSString *> *)setIDs anyFile:(BOOL)anyFile adopt:(BOOL)adopt;
// Files by their ids (GameFile.id), hashed in place.
- (void)verifyFiles:(NSArray<NSString *> *)fileIDs;

// Changes allowed in the installers folder (its identity recorded now),
// or not: nil, or why not.
- (nullable NSString *)allowChanges:(BOOL)allow;
// A folder of the library confirmed as a game's (or no longer).
- (nullable NSString *)confirmFolder:(NSString *)folder game:(int64_t)gogID;
- (nullable NSString *)forgetFolder:(NSString *)folder;
// Old installers recycled (or deleted, del), their games checked with
// GOG first (GMRecycle.h); without run, only planned. nil and why when it
// can't be done now (a sync or scan runs, the library can't be checked).
- (nullable NSArray<GMRecycleFile *> *)recyclePaths:(NSArray<NSString *> *)paths
                                             delete:(BOOL)del
                                           onlyCopy:(BOOL)onlyCopy
                                                run:(BOOL)run
                                              error:(NSString *_Nullable *_Nullable)error;
// The folder reorganized into game folders, as GOGManager keeps it
// (GMSort.h); without run, only planned. nil and why when it can't be
// done now (a sync or scan runs, changes are not allowed).
- (nullable NSArray<GMSortFile *> *)reorganizeRun:(BOOL)run error:(NSString *_Nullable *_Nullable)error;
// A user's mark: g:<id>, <id>:<set key>, <id>:<folded file name>.
- (void)ignore:(NSString *)key on:(BOOL)on;
// A machine's installs (GMInstalled records) in place of what it reported
// before: nil, or why not.
- (nullable NSString *)reportInstalls:(NSArray<NSDictionary *> *)records machine:(NSString *)machine name:(NSString *)name os:(NSString *)os;
// A file's path in the library, whole at the size GOG lists (a game file's
// id), or nil.
- (nullable NSString *)pathOfFile:(NSString *)fileID;

// The view worked out again, soon (several asks make one).
- (void)viewChanged;
// Wait until no sync, scan or download runs or is due (the tests).
- (BOOL)waitIdle:(NSTimeInterval)timeout;

// Each line every activity reports, as it goes (the command line's
// output; the server's log).
@property (nonatomic, copy, nullable) void (^log)(NSString *line);

@end

NS_ASSUME_NONNULL_END
