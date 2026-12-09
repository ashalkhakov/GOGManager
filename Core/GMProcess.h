// GMProcess: the programs an install runs, and the ones running from a
// folder. On Windows a setup is held in a job object with all it starts
// (its elevated copy, GOG's script interpreter, Galaxy's notice): the job
// emptying is the sound "done", and GOGManager never ends one; a stop
// only stops the watching.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface GMProcess : NSObject
// Run program with its arguments, a command line's (Windows takes them as
// one string; elsewhere they are split as a shell would, without
// expanding anything), in dir, and wait for it and everything it starts.
// YES with its exit code, or detached when stop said so first; NO with
// the problem if it couldn't start.
+ (BOOL)run:(NSString *)program
    arguments:(NSString *)arguments
           in:(NSString *)dir
     exitCode:(int64_t *)code
     detached:(BOOL *)detached
         stop:(nullable BOOL (^)(void))stop
      problem:(NSString *_Nullable *_Nullable)problem;
// A tool run with its arguments, waited for: its exit status (-1 if it
// couldn't start), its output and errors together in output.
+ (int)tool:(NSString *)path arguments:(NSArray<NSString *> *)arguments output:(NSString *_Nullable *_Nullable)output;
// The tool's path on the host's PATH, or nil.
+ (nullable NSString *)toolNamed:(NSString *)name;
// The environment the programs GOGManager starts get: its own, but in an
// AppImage the host's library path and PATH, without the image's GNUstep
// and fontconfig settings, so that the host's programs load the host's
// libraries.
+ (NSDictionary<NSString *, NSString *> *)hostEnvironment;
+ (NSDictionary<NSString *, NSString *> *)hostEnvironmentFrom:(NSDictionary<NSString *, NSString *> *)environment;
// A command line split: spaces part arguments, double quotes hold them
// together.
+ (NSArray<NSString *> *)argumentsOf:(NSString *)commandLine;
// The programs running from dir or below it; ok NO when they couldn't be
// listed.
+ (NSArray<NSString *> *)programsRunningUnder:(NSString *)dir ok:(BOOL *)ok;
// Whether a program is an Inno Setup installer: its loader's offset table
// (Inno 5.1.5 and later) early in the file.
+ (BOOL)isInnoSetup:(NSString *)path;
@end

NS_ASSUME_NONNULL_END
