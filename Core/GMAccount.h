// GMAccount: who the server is signed in to GOG as: the token itself stays
// in the server's data folder, never here.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMEntity.h"

NS_ASSUME_NONNULL_BEGIN

@interface GMAccount : GMEntity
// The store's one Account, made if there is none yet.
+ (instancetype)inContext:(NSManagedObjectContext *)context;
@end

NS_ASSUME_NONNULL_END

#import "GMAccount+CoreDataProperties.h"
