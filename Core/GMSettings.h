// GMSettings: What the views show, and how the server works: one of it.
// Its stored properties are generated from the model
// (GMSettings+CoreDataProperties.h); its rules are here.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMEntity.h"

NS_ASSUME_NONNULL_BEGIN

@interface GMSettings : GMEntity
// The store's one Settings, made if there is none yet.
+ (instancetype)inContext:(NSManagedObjectContext *)context;
@end

NS_ASSUME_NONNULL_END

#import "GMSettings+CoreDataProperties.h"
