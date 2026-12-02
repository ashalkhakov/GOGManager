// GMActivity: A sync, scan, verify or download run, and what it said. Its
// stored properties are generated from the model
// (GMActivity+CoreDataProperties.h); its rules are here.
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
@end

NS_ASSUME_NONNULL_END

#import "GMActivity+CoreDataProperties.h"
