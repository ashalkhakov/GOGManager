// GMGameFile: one downloadable file: an installer part, a patch or an
// extra.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMEntity.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(int16_t, GMCategory) {
    GMCategoryNone,
    GMCategoryOK,
    GMCategoryUnverified,
    GMCategoryReissue,
    GMCategoryNewVersion,
    GMCategoryNew,
    GMCategoryGalaxy,
    GMCategoryUnresolved,
    GMCategorySuspect,
    GMCategoryPartial,
    GMCategoryIgnored,
    GMCategoryListed,
    GMCategoryElsewhere,
    GMCategoryCount,
};

typedef NS_ENUM(int16_t, GMFileStatus) {
    GMFileUnknown,   // unresolved, or of unknown size: can't tell
    GMFileOK,        // present with the expected size
    GMFileMissing,
    GMFileSize,      // present with another size
    GMFilePartial,   // a partial download exists in !Temp
};

typedef NS_ENUM(int16_t, GMKind) {
    GMKindInstaller,
    GMKindPatch,
    GMKindExtra,
};

// A verification's MD5 against GOG's.
typedef NS_ENUM(int16_t, GMVerdict) {
    GMVerdictNoMD5,     // GOG lists none
    GMVerdictMatches,
    GMVerdictDiffers,   // or not verified
};

// Its name, for logs and the command line.
FOUNDATION_EXPORT NSString *GMCategoryName(GMCategory c);
// An update to a file in place: reissued, a new version, unverified, or
// a partial download to finish.
FOUNDATION_EXPORT BOOL GMCategoryUpdating(GMCategory c);

@interface GMGameFile : GMEntity
// Resolved for what GOG lists now: a name, maybe more, not gone.
@property (nonatomic, readonly) BOOL resolved;
// What resolving found is still about this version and stated size.
@property (nonatomic, readonly) BOOL recordCurrent;
@property (nonatomic, readonly, nullable) GMGame *game;
@property (nonatomic, readonly) BOOL isDLC;
// In the game's folder, whole or not (a partial too).
@property (nonatomic, readonly) BOOL present;
// A verification vouches for the local copy: its MD5 GOG's, at the local
// size and time.
@property (nonatomic, readonly) BOOL verifiedAsGOGs;
// Its key in Ignore: the game, and its name folded.
@property (nonatomic, readonly) NSString *ignoreKey;
@property (nonatomic, readonly) GMVerdict verdict;
@end

NS_ASSUME_NONNULL_END

#import "GMGameFile+CoreDataProperties.h"
