// GMRegistry: the keys GOG's installers write in Windows' registry
// (HKEY_LOCAL_MACHINE, the 32-bit view), or a stand-in for them: a JSON
// object whose members are keys, full paths, each an object of values,
// for the tests, so they never meet real registrations.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface GMRegistryKey : NSObject
// Found: it exists. Missing: it doesn't (not a failure to read it).
@property (nonatomic, readonly) BOOL found, missing;
@property (nonatomic, readonly, copy) NSArray<NSString *> *subkeys;
// A string value by its name in any case, trimmed, or nil.
- (nullable NSString *)text:(NSString *)name;
// A number value by its name in any case, or -1.
- (int64_t)number:(NSString *)name;
@end

@interface GMRegistry : NSObject
// Windows' own; nil elsewhere.
+ (nullable instancetype)system;
// The stand-in in a JSON file: a missing file is an empty registry, one
// that doesn't parse nil.
+ (nullable instancetype)standInAt:(NSURL *)file;
- (GMRegistryKey *)keyAt:(NSString *)path;
// The stand-in's keys as they are now: written back by setKey:values:.
@property (nonatomic, readonly, nullable) NSURL *standInFile;
- (BOOL)setKey:(NSString *)path values:(nullable NSDictionary<NSString *, id> *)values;
@end

NS_ASSUME_NONNULL_END
