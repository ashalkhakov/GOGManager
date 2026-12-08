// GMInstallTask: a GMInstallPlan run. First the checks a plan can't make
// itself (the queue, the folder, what runs from it); then each set's
// parts from a source, checked against GOG's MD5s; then, once asked to,
// one step at a time, each judged by the registrations it leaves (made,
// or for an uninstall, gone), the rest skipped after one that didn't
// succeed. Its methods wait: call them off the main thread.
//
// A source gives a set's parts in one folder: the library's own (the
// command line, beside its library), or copies fetched from the server
// (the desktop app). A runner runs a step: GMStepRunner, or the tests'
// stand-in.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMInstallPlan.h"

NS_ASSUME_NONNULL_BEGIN

@protocol GMInstallSource <NSObject>
// A folder holding the set's parts, each whole and GOG's, and its first
// part's path in program; nil with why not. into: where copies go (made
// when needed, in the task's work folder). verify: whether to check GOG's
// MD5s still (asked as it goes); unchecked: how many parts weren't.
// progress: bytes so far of total, for this set. stop: polled.
- (nullable NSString *)partsOf:(GMFileSet *)set
                          into:(NSString *)folder
                       program:(NSString *_Nullable *_Nonnull)program
                        verify:(BOOL (^)(void))verify
                     unchecked:(NSInteger *)unchecked
                      progress:(nullable void (^)(int64_t done, int64_t total))progress
                          stop:(nullable BOOL (^)(void))stop
                       problem:(NSString *_Nullable *_Nonnull)problem;
// Done with the parts: copies made for the run removed.
- (void)finish;
@end

// The library's folder as the parts' source: they are used in place, their
// MD5s checked unless a verification vouches for them.
@interface GMFolderSource : NSObject <GMInstallSource>
- (instancetype)initWithLibrary:(NSString *)root;
@end

// A gogmanager-server as the parts' source: each fetched from its
// /files/<id> (GMServer.m) into a folder of the run's, its MD5 checked as
// it comes. authorize: the sign-in's headers put on a request; refresh,
// after one was refused (401), NO when there is nothing fresh to try.
@interface GMServerSource : NSObject <GMInstallSource>
- (instancetype)initWithServer:(NSURL *)server authorize:(BOOL (^)(NSMutableURLRequest *request, BOOL refresh))authorize;
@end

@class GMInstallTask;

@protocol GMStepRunning <NSObject>
// Run a step whose program, arguments and folder are set: YES with its
// exit code, or detached when stop said so first; NO with the problem.
// An unpacking leaves what it made in made, for the record.
- (BOOL)run:(GMInstallStep *)step
       task:(GMInstallTask *)task
   exitCode:(int64_t *)code
   detached:(BOOL *)detached
       made:(GMInstalled *_Nullable *_Nonnull)made
    problem:(NSString *_Nullable *_Nonnull)problem;
@end

// Each method as this machine does it (GMInstallPlan.h).
@interface GMStepRunner : NSObject <GMStepRunning>
@end

typedef NS_ENUM(int16_t, GMTaskStage) {
    GMTaskChecking,
    GMTaskFetching,  // each set's parts, verified
    GMTaskReady,     // the plan, waiting for run or cancel
    GMTaskRunning,   // one step at a time
    GMTaskDone,
};

@interface GMInstallTask : NSObject
- (instancetype)initWithPlan:(GMInstallPlan *)plan request:(GMInstallRequest *)request installs:(GMInstalls *)installs source:(id<GMInstallSource>)source;
@property (nonatomic, readonly, strong) GMInstallPlan *plan;
@property (nonatomic, readonly, strong) GMInstallRequest *request;
// The registrations as last read.
@property (nonatomic, readonly, strong) GMInstalls *installs;
@property (nonatomic, strong) id<GMStepRunning> runner;
// How the registrations are read again (default: this machine's).
@property (nonatomic, copy) GMInstalls * (^readInstalls)(void);
// Where unpacked installs are recorded (default GMInstalls' recordFile).
@property (nonatomic, copy) NSURL *recordFile;
// Where each step's log goes, and fetched parts (a folder made for the run:
// on Linux under the user's cache folder, where a Flatpak's Lutris can
// read the installers handed to it).
@property (nonatomic, copy) NSString *logsFolder;
@property (nonatomic, copy) NSString *workFolder;
// The queue has unfinished downloads of the game.
@property (nonatomic) BOOL busy;
// Told after each change, on the task's thread.
@property (nonatomic, copy, nullable) void (^changed)(GMInstallTask *task);

@property (nonatomic, readonly) GMTaskStage stage;
@property (nonatomic, readonly) int64_t fetched, toFetch;  // bytes
@property (nonatomic, readonly) NSInteger current;  // the step running, or next
@property (nonatomic, readonly) NSInteger done, failed;
@property (nonatomic, readonly, copy, nullable) NSString *failure;  // why it ended before the plan ran

// The checks a plan can't make itself (the queue, the folder, what runs
// from it): NO, with plan.refusal, when it mustn't run.
- (BOOL)check;
// The checks, then each set's parts: NO when the plan is refused
// (plan.refusal) or the task ended (failure). verify NO uses the parts
// unchecked.
- (BOOL)prepareVerifying:(BOOL)verify;
// The rest of the parts used unchecked, from now on. Any thread.
- (void)skipVerifying;
@property (nonatomic, readonly) BOOL verifySkipped;
// A DLC's step left out or put back, while the plan waits.
- (void)include:(NSInteger)step on:(BOOL)on;
// The steps, one at a time.
- (void)run;
// Before the plan runs nothing changes; while it runs, the installer in
// hand finishes (GOGManager never stops one), the rest don't. Any thread.
- (void)cancel;
@property (nonatomic, readonly) BOOL cancelled;
@end

NS_ASSUME_NONNULL_END
