// GMLibraryFolder: the installers folder and what may change in it.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMEntity.h"

NS_ASSUME_NONNULL_BEGIN

@interface GMLibraryFolder : GMEntity
// The store's one, nil before the server first started over it.
+ (nullable instancetype)inContext:(NSManagedObjectContext *)context;
// The store's one at root, made if there is none yet. Another root:
// changes allowed on the old one don't carry over.
+ (instancetype)at:(NSString *)root inContext:(NSManagedObjectContext *)context;
// How many games a view lists (GMViewKind).
- (int)countOfView:(NSInteger)view;
@end

NS_ASSUME_NONNULL_END

#import "GMLibraryFolder+CoreDataProperties.h"
