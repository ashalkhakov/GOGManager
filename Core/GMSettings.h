// GMSettings: what the views show, and how the server works: one of it.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMEntity.h"

NS_ASSUME_NONNULL_BEGIN

@interface GMSettings : GMEntity
// The store's one Settings, made if there is none yet.
+ (instancetype)inContext:(NSManagedObjectContext *)context;
// The languages wanted, preferred first (GOG's names).
@property (nonatomic, readonly) NSArray<NSString *> *languageList;
@end

NS_ASSUME_NONNULL_END

#import "GMSettings+CoreDataProperties.h"
