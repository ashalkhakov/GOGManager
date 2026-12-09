// GMInstaller: the app's installs on this machine, over a server: what is
// installed here (GMInstalls, read off the main thread) and reported to
// the server (ReportInstalls), so that every machine sees what is
// installed where; which installed games have an upgrade ready; one
// GMInstallTask at a time, prepared in a job of the connection's and run
// off the main thread, its installers fetched from the server
// (GMServerSource, with the connection's sign-in); and Play.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <Foundation/Foundation.h>
#import "GMConnection.h"
#import "GMInstallTask.h"
#import "GMMachine.h"

NS_ASSUME_NONNULL_BEGIN

// Posted on the main thread when the installs or upgrades read change.
FOUNDATION_EXPORT NSString *const GMInstallerDidChangeNotification;

@interface GMInstaller : NSObject

- (instancetype)initWithConnection:(GMConnection *)connection;
@property (nonatomic, readonly, strong) GMConnection *connection;
@property (nonatomic, readonly, strong) GMMachine *machine;

// Where games go (the defaults' InstallFolder, else the system's), and on
// Linux, whether a game with only Windows installers goes to Lutris
// (HandToLutris).
@property (nonatomic, copy) NSString *installFolder;
@property (nonatomic) BOOL handToLutris;

// This machine's installs as last read (nil until then), read again and
// reported to the server, then the upgrades found.
@property (nonatomic, readonly, strong, nullable) GMInstalls *installs;
- (void)refresh;
// A game installed here (not a DLC), present; nil if not.
- (nullable GMInstalled *)installedGame:(int64_t)gogID;
// Its upgrade is downloaded and ready (GMInstallPlan's upgradeReadyFor:).
- (BOOL)upgradeReady:(int64_t)gogID;
@property (nonatomic, readonly, copy) NSArray<NSNumber *> *upgradesReady;
// Where a game is installed: "Here", then the other machines' names.
- (NSString *)whereInstalled:(int64_t)gogID;

// The server as the source of a task's installers.
- (id<GMInstallSource>)source;

// A task's plan, made in a job (the game's sets and files read from the
// server): done on the main thread with the task, or why not. One at a
// time: busy until it is finished.
- (void)prepare:(GMPlanMode)mode
           game:(NSManagedObjectID *)game
            set:(nullable NSManagedObjectID *)set
           done:(void (^)(GMInstallTask *_Nullable task, NSString *_Nullable problem))done;
@property (nonatomic, readonly, strong, nullable) GMInstallTask *task;
@property (nonatomic, readonly) BOOL busy;
// The task's checks and fetching, then (go) its steps, off the main
// thread: done on the main thread. The task's changed block is told on its
// thread.
- (void)fetch:(GMInstallTask *)task verify:(BOOL)verify done:(void (^)(BOOL ready))done;
- (void)run:(GMInstallTask *)task done:(void (^)(void))done;
// Done with: the next may be prepared; the installs read again.
- (void)finish:(GMInstallTask *)task;

// A program of a game installed here started: the remembered one, or the
// one given (remembered when remember); nil, or why not.
- (nullable NSString *)play:(GMInstalled *)installed program:(nullable GMProgram *)program remember:(BOOL)remember;
- (nullable GMProgram *)defaultProgramOf:(GMInstalled *)installed;

@end

NS_ASSUME_NONNULL_END
