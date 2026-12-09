// GMEntity: what every entity's class shares (not an entity itself): its
// OData key, a UUID, given as it is inserted.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <CoreData/CoreData.h>

NS_ASSUME_NONNULL_BEGIN

// The model's classes, named by each other's generated properties
@class GMGame, GMInstall, GMProduct, GMGameFile, GMFileSet, GMChecksumRecord, GMOwnedProduct, GMLibraryFolder, GMAlias, GMStrayFolder, GMOldFile,
    GMSettings, GMAccount, GMIgnore, GMQueueItem, GMDownload, GMActivity;

@interface GMEntity : NSManagedObject
@end

// Objects by their position (a listing's order).
FOUNDATION_EXPORT NSArray *GMByPosition(id<NSFastEnumeration> items);

NS_ASSUME_NONNULL_END
