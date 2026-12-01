// GMScan: the installers folder compared with the library, reading only.
// The results go into the store: each file's state in the folder (on
// GMGameFile's local* and partial*), each game's folder, the
// installer-looking files GOG no longer lists (OldFile), and the folders
// matching no game, with the game their files suggest (StrayFolder).
//
// A game's folder is named after its slug (in any letter case, as Windows
// and macOS compare names), or one of its aliases, folders the user
// confirmed as its: the slug folder is the write target if it exists,
// else the first alias; the others are scanned, never written to. A file
// is looked for in the write target, then as a Galaxy partial in its
// !Temp, then in the game's other folders.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMLibrary.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(int16_t, GMFileStatus) {
    GMFileUnknown,   // unresolved, or of unknown size: can't tell
    GMFileOK,        // present with the expected size
    GMFileMissing,
    GMFileSize,      // present with another size
    GMFilePartial,   // a partial download exists in !Temp
};

typedef NS_ENUM(int16_t, GMOldPlace) {
    GMOldUnlisted,   // installer-looking, and no game lists it
    GMOldArchived,   // in old/<date>/, where a reissued set was moved
    GMOldElsewhere,  // installer-looking, another game lists it: never old
};

@interface GMScan : NSObject

// Compare library.root with the library; NO if the root can't be listed
// (then every file is Unknown).
+ (BOOL)scanFolder:(GMLibraryFolder *)folder library:(GMLibrary *)library;

// A file's path relative to the root: in the folder it was found in,
// else where it would be placed.
+ (NSString *)relativePathOf:(GMGameFile *)file;

// Games without a folder whose slug or title is most like a folder's
// name, best first: at most max, each at least 50 alike.
+ (NSArray<GMGame *> *)suggestionsForFolder:(NSString *)folder library:(GMLibrary *)library max:(NSUInteger)max;

@end

NS_ASSUME_NONNULL_END
