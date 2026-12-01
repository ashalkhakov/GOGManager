// GMRecycle: old installers recycled or deleted, on request. Only files
// the Old view lists qualify: Superseded, Only copy (with its own
// consent), and the sets a reissue archived into old/<date>/. Before
// anything is decided, their games are checked with GOG again (details
// and every file's name), and the folder scanned, so a verdict that
// changed drops its file; a game that can't be checked leaves its files
// out, saying why. A sparse file is never touched, nor one whose verdict
// waits for every file to be named (Old?). Recycling moves a file into
// the bin of its volume (macOS' Trash, the freedesktop.org trash on
// Linux, the Recycle Bin on Windows); deleting removes it for good, and
// is asked for apart (the app confirms it twice).
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMQueue.h"
#import "GMSync.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(int16_t, GMRecycleStatus) {
    GMRecycleYes,        // goes into the bin
    GMRecycleDelete,     // deleted for good
    GMRecycleNoBin,      // the volume has no bin: delete only
    GMRecycleSuspect,    // sparse: never
    GMRecycleConsent,    // the only copy, not confirmed as such: never
    GMRecycleMaybe,      // Old? until every file is named: never
    GMRecycleUnchecked,  // its game could not be checked with GOG: never
    GMRecycleNotOld,     // not an old installer (any more): never
};

FOUNDATION_EXPORT NSString *GMRecycleStatusName(GMRecycleStatus s);

@interface GMRecycleFile : NSObject
@property (nonatomic, copy) NSString *path;    // from the library's root
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic) int64_t size;
@property (nonatomic) GMRecycleStatus status;
@property (nonatomic, copy, nullable) NSString *note;
@property (nonatomic) BOOL done;               // once run: recycled or deleted
@property (nonatomic, copy, nullable) NSString *error;
@end

@interface GMRecycle : NSObject

// gog: nil only to list the old paths.
- (instancetype)initWithStore:(GMStore *)store gog:(nullable GMGOG *)gog dataFolder:(NSString *)dataFolder;

@property (nonatomic, copy, nullable) void (^log)(NSString *line);

// The files (paths from the library's root, or under it) checked and
// planned: delete, for good; onlyCopy, consent to an only copy. With run,
// carried out. NO, and why, when the library can't be checked at all.
- (nullable NSArray<GMRecycleFile *> *)recyclePaths:(NSArray<NSString *> *)paths
                                             delete:(BOOL)del
                                           onlyCopy:(BOOL)onlyCopy
                                                run:(BOOL)run
                                              error:(NSString *_Nullable *_Nullable)error;

// The paths of every old installer the Old view lists (to offer them).
- (NSArray<NSString *> *)oldPaths;

@end

NS_ASSUME_NONNULL_END
