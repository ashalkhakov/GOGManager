// GMInstall: a game or DLC installed on one of the machines the desktop
// app runs on, as that machine last reported it (ReportInstalls), so that
// every machine sees what is installed where.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMEntity.h"

NS_ASSUME_NONNULL_BEGIN

@class GMInstalled;

@interface GMInstall : GMEntity
// The names of the machines, but one, whose reports have a game there.
+ (NSArray<NSString *> *)machineNamesHaving:(int64_t)gogID among:(NSArray<GMInstall *> *)installs except:(nullable NSString *)machine;
// A machine's reports replaced by what it has installed now: each a
// GMInstalled's record (GMInstalled.h) with "present", whether its folder is
// there (default YES). NO when one isn't a record.
+ (BOOL)replaceForMachine:(NSString *)machine
                     name:(NSString *)name
                       os:(NSString *)os
                  records:(NSArray<NSDictionary *> *)records
                       in:(NSManagedObjectContext *)context;
@end

NS_ASSUME_NONNULL_END

#import "GMInstall+CoreDataProperties.h"
