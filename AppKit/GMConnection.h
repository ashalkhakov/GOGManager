// GMConnection: the desktop app's end of a gogmanager-server: the server's
// store as Core Data (ODataIncrementalStore over the same model), signed
// in as the server's $metadata asks (ODataSignIn: nobody, a password, or
// OpenID Connect's device flow).
//
// The main thread never waits for the server. Everything that talks to it
// (reads, operations, saves) is a job, done one at a time off the main
// thread in a context of its own; the objects a job brings back are then
// the main context's, filled on the main thread from the rows the store
// kept (no request), while no other job holds the coordinator. A library
// is thousands of rows: a window reading them on the main thread every
// two seconds froze. The small sets (the folder, the account, the
// settings, the queue, the activities, the machines' installs) are read
// again every two seconds; the games and files when the windows ask.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <Cocoa/Cocoa.h>
#import <CoreData/CoreData.h>

NS_ASSUME_NONNULL_BEGIN

@class ODataSignIn;
@protocol ODataSecretStoring;

// The identity provider client the app signs in to a server as.
FOUNDATION_EXPORT NSString *const GMSignInClientID;  // @"gogmanager"

// Posted on the main thread after each refresh (latest read again).
FOUNDATION_EXPORT NSString *const GMConnectionDidRefreshNotification;

// A job's reading, in its own context off the main thread: what it returns
// (managed objects, arrays and dictionaries of them, and plain values)
// comes back on the main thread with each object the main context's; an
// NSError returned is the job's problem.
typedef id _Nullable (^GMReader)(NSManagedObjectContext *context);

@interface GMConnection : NSObject

// The server's address as the user gave it (http://host:8080/), its
// service root (…/odata/).
@property (nonatomic, readonly, copy, nullable) NSURL *serverURL;
@property (nonatomic, readonly, strong, nullable) ODataSignIn *signIn;
@property (nonatomic, readonly, strong, nullable) NSManagedObjectContext *context;  // the main queue's
@property (nonatomic, readonly) BOOL connected;
@property (nonatomic, readonly, copy, nullable) NSString *problem;
// Where a sign-in to the server is kept: the Keychain (on GNUstep a file
// only the user reads) unless set (the self-test keeps it in memory).
@property (nonatomic, strong, nullable) id<ODataSecretStoring> secrets;
// Whether a server connected to is kept as the next start's (the
// defaults' ServerURL): YES but in the self-test.
@property (nonatomic) BOOL remembersServer;

// Connect, signing in first when the server asks: done on the main thread
// with nil, or why not. deviceCode: told the code and page of OpenID's
// device flow, to show the user.
- (void)connectTo:(NSURL *)server
       deviceCode:(nullable void (^)(NSString *code, NSURL *page))deviceCode
             done:(void (^)(NSString *_Nullable problem))done;
- (void)disconnect;

// An unbound operation of the server (GMServer.m), as a job: done on the
// main thread with its result (NSNull for none), or why not.
- (void)call:(NSString *)name parameters:(nullable NSDictionary *)parameters done:(nullable void (^)(id _Nullable result, NSString *_Nullable problem))done;

// A job reading the server (above): done on the main thread.
- (void)read:(GMReader)reader done:(void (^)(id _Nullable result, NSString *_Nullable problem))done;

// An object's attributes changed and saved, as a job: done on the main
// thread with nil, or why not.
- (void)change:(NSManagedObject *)object values:(NSDictionary<NSString *, id> *)values done:(nullable void (^)(NSString *_Nullable problem))done;

// The small sets read again, as a job (and every two seconds while
// connected); posts GMConnectionDidRefreshNotification when done.
- (void)refresh;

// The small sets as last read: Library, Account, Settings, QueueItem,
// Activity, Install, in the main context.
- (NSArray *)latest:(NSString *)entity;
- (nullable id)latestOne:(NSString *)entity;

// Every object of an entity in a job's context.
+ (NSArray *)all:(NSString *)entity where:(nullable NSPredicate *)predicate in:(NSManagedObjectContext *)context;

// Every object of an entity read now, in the main context, waiting on the
// main thread: for the self-test only.
- (NSArray *)all:(NSString *)entity;
- (NSArray *)all:(NSString *)entity where:(nullable NSPredicate *)predicate;

@end

NS_ASSUME_NONNULL_END
