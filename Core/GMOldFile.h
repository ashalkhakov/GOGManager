// GMOldFile: An installer-looking file GOG no longer lists, or one
// archived in old/<date>/. Its stored properties are generated from the
// model (GMOldFile+CoreDataProperties.h); its rules are here.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMEntity.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(int16_t, GMOldVerdict) {
    GMOldSuperseded,  // a current installer set for its OS is in place
    GMOldOnlyCopy,    // none is: the only installer for that OS
    GMOldMaybe,       // the library isn't fully named: no verdict
    GMOldReplaced,    // in old/<date>/, where a reissued set was moved
    GMOldNotOld,      // another game lists it (GMOldElsewhere): not shown
};

typedef NS_ENUM(int16_t, GMOldPlace) {
    GMOldUnlisted,   // installer-looking, and no game lists it
    GMOldArchived,   // in old/<date>/, where a reissued set was moved
    GMOldElsewhere,  // installer-looking, another game lists it: never old
};

@interface GMOldFile : GMEntity
// Its path from the root, as it is on disk.
@property (nonatomic, readonly) NSString *path;
@end

NS_ASSUME_NONNULL_END

#import "GMOldFile+CoreDataProperties.h"
