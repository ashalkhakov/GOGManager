// GMActivity: a sync, scan, verify or download run, and what it said.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMEntity.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(int16_t, GMActivityState) {
    GMActivityRunning,
    GMActivityDone,
    GMActivityFailed,
};

@interface GMActivity : GMEntity
+ (NSArray<GMActivity *> *)newestFirstIn:(NSManagedObjectContext *)context;
+ (NSArray<GMActivity *> *)runningIn:(NSManagedObjectContext *)context;
@end

NS_ASSUME_NONNULL_END

#import "GMActivity+CoreDataProperties.h"
