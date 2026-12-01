// GMSort: a folder kept by hand (or by another downloader) reorganized
// into GOGManager's layout, once, on request: each game's files in a
// folder of its slug, as GOG Galaxy keeps them, which is what the scan
// reads and the downloads write. Planned first; carried out only when
// asked again (Run).
//
// Each of the top's other folders (not a game's slug folder) is taken
// for one game, and moved into that game's folder, contents and all: the
// game its files GOG lists are, or, none listed, the one whose title (or
// slug) its name spells, letters and digits only (fallout-4-game-of-the-
// year-edition: Fallout 4: Game of the Year Edition). Then:
//   - a file whose name GOG lists for one game alone goes to that game;
//   - anything else in the folder (an older version, a file in another
//     language, an extra other games list too, a folder of yours) goes
//     with the folder, to its game;
// and a file loose at the top goes only by the first rule. What stays,
// saying why: a folder that is no one game's, with what's in it; a name
// the game's folder already has; a name more than one game lists, loose;
// a link, a partial download, a hidden file. A folder the moves leave
// empty is removed.
//
// Each move is GMSafeFS's sort (never over a file, logged in
// actions.log), only while changes are allowed. The folder is scanned
// before, and again after.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMStore.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(int16_t, GMSortStatus) {
    GMSortListed,      // its name is one game's: moved
    GMSortWithFolder,  // in a folder that is one game's: moved with it
    GMSortShared,      // more than one game lists the name: stays
    GMSortUnknown,     // no game lists it, nor its folder: stays
    GMSortTaken,       // the game's folder has a file of that name: stays
    GMSortSkipped,     // a link, a partial download, a hidden file, a folder no one game's: stays
};

FOUNDATION_EXPORT NSString *GMSortStatusName(GMSortStatus s);

@interface GMSortFile : NSObject
@property (nonatomic, copy) NSString *path;              // from the root: <file> or <folder>/<file>
@property (nonatomic, copy, nullable) NSString *folder;  // the game's folder (its slug) it goes to
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic) int64_t size;
@property (nonatomic) GMSortStatus status;
@property (nonatomic) BOOL done;                         // once run: moved
@property (nonatomic, copy, nullable) NSString *error;
@property (nonatomic, readonly) BOOL moves;              // listed, or with its folder
@end

@interface GMSort : NSObject

- (instancetype)initWithStore:(GMStore *)store dataFolder:(NSString *)dataFolder;

@property (nonatomic, copy, nullable) void (^log)(NSString *line);

// Every file it would move or leave, planned; with run, the moves made.
// nil and why when it can't be: no folder, or (run) changes not allowed.
- (nullable NSArray<GMSortFile *> *)sortRun:(BOOL)run error:(NSString *_Nullable *_Nullable)error;

@end

NS_ASSUME_NONNULL_END
