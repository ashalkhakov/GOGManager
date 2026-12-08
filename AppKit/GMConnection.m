// This is free and unencumbered software released into the public domain.

#import "GMConnection.h"
#import <ODataIncrementalStore/ODataIncrementalStore.h>
#import <ODataSync/ODataSignIn.h>
#import "GMStore.h"

NSString *const GMConnectionDidRefreshNotification = @"GMConnectionDidRefresh";

@interface GMConnection () <ODataSignInDelegate>
@end

/* A job: its reading, off the main thread, and what then. */
@interface GMJob : NSObject
@property (nonatomic, copy) GMReader reader;
@property (nonatomic, copy) void (^done)(id, NSString *);
@end

@implementation GMJob
@end

@implementation GMConnection {
    NSPersistentStoreCoordinator *_coordinator;
    NSTimer *_timer;
    void (^_deviceCode)(NSString *, NSURL *);
    void (^_signedIn)(NSString *);
    dispatch_queue_t _work;
    NSMutableArray<GMJob *> *_jobs;
    BOOL _working;       // a job is out, or its done not yet run
    BOOL _refreshing;    // a refresh queued or out
    NSUInteger _epoch;   // a connection's: a job of an earlier one is dropped
    NSDictionary<NSString *, NSArray *> *_latest;
}

- (instancetype)init
{
    if ((self = [super init])) _remembersServer = YES;
    return self;
}

static NSArray<NSString *> *GMSmallSets(void)
{
    return @[ @"Library", @"Account", @"Settings", @"QueueItem", @"Activity", @"Install" ];
}

+ (void)initialize
{
    if (self == [GMConnection class]) [ODataIncrementalStore registerStore];
}

static NSURL *GMServiceRoot(NSURL *server)
{
    NSString *s = server.absoluteString;
    if ([s hasSuffix:@"/odata/"]) return server;
    if ([s hasSuffix:@"/odata"]) return [NSURL URLWithString:[s stringByAppendingString:@"/"]];
    return [NSURL URLWithString:[s hasSuffix:@"/"] ? [s stringByAppendingString:@"odata/"] : [s stringByAppendingString:@"/odata/"]];
}

// The identity provider's client the app signs in as (Keycloak: a public
// client of this id, the device flow on), as LogBook's is "logbook".
NSString *const GMSignInClientID = @"gogmanager";

- (void)connectTo:(NSURL *)server deviceCode:(void (^)(NSString *, NSURL *))deviceCode done:(void (^)(NSString *))done
{
    [self disconnect];
    _serverURL = [server copy];
    _deviceCode = [deviceCode copy];
    NSURL *root = GMServiceRoot(server);
    id<ODataSecretStoring> secrets = _secrets ?: [[ODataSecretStore alloc] initWithServiceName:@"GOGManager sign-in"];
    _signIn = [[ODataSignIn alloc] initWithServiceRoot:root secrets:secrets];
    _signIn.clientID = GMSignInClientID;
    _signIn.delegate = self;
    __weak GMConnection *weak = self;
    // Learnt first: how the server asks to be signed in to
    _signedIn = ^(NSString *problem) {
        GMConnection *me = weak;
        if (problem) {
            done(problem);
        } else if (me->_signIn.kind == ODataSignInNone || me->_signIn.signedIn) {
            done([me openStore:root]);
        } else {
            // Then the device flow, which finishes in -signInDidFinish:
            me->_signedIn = ^(NSString *problem2) {
                done(problem2 ?: [weak openStore:root]);
            };
            [me->_signIn begin];
        }
    };
    [_signIn learn];
}

- (void)finish:(NSString *)problem
{
    void (^then)(NSString *) = _signedIn;
    _signedIn = nil;
    if (then) then(problem);
}

// ODataSignIn's delegate, on the main thread

- (void)signInDidLearn:(ODataSignIn *)signIn
{
    [self finish:nil];
}

- (void)signIn:(ODataSignIn *)signIn showCode:(NSString *)code page:(NSURL *)page completePage:(NSURL *)completePage
{
    if (_deviceCode) _deviceCode(code, completePage ?: page);
}

- (void)signInDidFinish:(ODataSignIn *)signIn
{
    [self finish:nil];
}

- (void)signIn:(ODataSignIn *)signIn didFail:(NSError *)error
{
    [self finish:error.localizedDescription ?: @"signing in failed"];
}

/* The server's store, opened: nil, or why not. */
- (NSString *)openStore:(NSURL *)root
{
    NSURL *modelURL = [[NSBundle mainBundle] URLForResource:@"GOGManager" withExtension:@"momd"] ?: [GMStore defaultModelURL];
    NSManagedObjectModel *model = modelURL ? [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL] : nil;
    if (!model) return @"the app has no model (GOGManager.momd)";
    _coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    NSMutableDictionary *options = [NSMutableDictionary dictionary];
    if (_signIn.kind != ODataSignInNone) options[ODataIncrementalStoreCredentialProviderOption] = _signIn;
    NSError *error = nil;
    if (![_coordinator addPersistentStoreWithType:[ODataIncrementalStore storeType] configuration:nil URL:root options:options error:&error]) {
        _coordinator = nil;
        return error.localizedDescription ?: @"the server's store does not open";
    }
    _context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    _context.persistentStoreCoordinator = _coordinator;
    _context.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy;
    _connected = YES;
    _problem = nil;
    _epoch++;
    _jobs = [NSMutableArray array];
    _latest = @{};
    if (!_work) _work = dispatch_queue_create("GOGManager.server", DISPATCH_QUEUE_SERIAL);
    if (_remembersServer) [[NSUserDefaults standardUserDefaults] setObject:_serverURL.absoluteString forKey:@"ServerURL"];
    _timer = [NSTimer scheduledTimerWithTimeInterval:2 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [self refresh];
    return nil;
}

- (void)disconnect
{
    [_timer invalidate];
    _timer = nil;
    _context = nil;
    _coordinator = nil;
    _connected = NO;
    _epoch++;
    [_jobs removeAllObjects];
    _working = _refreshing = NO;
    _latest = @{};
}

- (void)tick:(NSTimer *)timer
{
    [self refresh];
}

- (void)refresh
{
    if (!_context || _refreshing) return;
    _refreshing = YES;
    [self read:^id(NSManagedObjectContext *c) {
        NSMutableDictionary *sets = [NSMutableDictionary dictionary];
        for (NSString *entity in GMSmallSets()) sets[entity] = [GMConnection all:entity where:nil in:c];
        return sets;
    }
          done:^(id sets, NSString *problem) {
              self->_refreshing = NO;
              if ([sets isKindOfClass:[NSDictionary class]]) self->_latest = sets;
              self->_problem = problem;
              [[NSNotificationCenter defaultCenter] postNotificationName:GMConnectionDidRefreshNotification object:self];
          }];
}

- (NSArray *)latest:(NSString *)entity
{
    return _latest[entity] ?: @[];
}

- (id)latestOne:(NSString *)entity
{
    return [self latest:entity].firstObject;
}

+ (NSArray *)all:(NSString *)entity where:(NSPredicate *)predicate in:(NSManagedObjectContext *)context
{
    NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:entity];
    r.predicate = predicate;
    NSError *error = nil;
    NSArray *found = [context executeFetchRequest:r error:&error];
    if (!found) [NSException raise:@"GMReadFailed" format:@"%@", error.localizedDescription ?: @"reading the server failed"];
    return found;
}

- (NSArray *)all:(NSString *)entity
{
    return [self all:entity where:nil];
}

- (NSArray *)all:(NSString *)entity where:(NSPredicate *)predicate
{
    if (!_context) return @[];
    NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:entity];
    r.predicate = predicate;
    NSError *error = nil;
    NSArray *found = [_context executeFetchRequest:r error:&error];
    if (!found) _problem = error.localizedDescription;
    return found ?: @[];
}

// Jobs

/* A job's result with its objects as their IDs, to leave its context. */
static id GMAsIDs(id value)
{
    if ([value isKindOfClass:[NSManagedObject class]]) return ((NSManagedObject *)value).objectID;
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *a = [NSMutableArray arrayWithCapacity:[value count]];
        for (id v in value) [a addObject:GMAsIDs(v)];
        return a;
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *d = [NSMutableDictionary dictionaryWithCapacity:[value count]];
        for (id k in (NSDictionary *)value)
            d[[k isKindOfClass:[NSManagedObject class]] ? ((NSManagedObject *)k).objectID : k] = GMAsIDs(((NSDictionary *)value)[k]);
        return d;
    }
    return value;
}

/* The IDs as the main context's objects, each read again from what the
   store kept for it (refreshed, its fault fired: no request). Keys stay
   IDs. */
- (id)objectsOf:(id)value seen:(NSMutableSet *)seen
{
    if ([value isKindOfClass:[NSManagedObjectID class]]) {
        NSManagedObject *o = [_context objectWithID:value];
        if (![seen containsObject:value]) {
            [seen addObject:value];
            @try {
                if (!o.hasChanges) [_context refreshObject:o mergeChanges:NO];
                NSString *any = o.entity.attributesByName.allKeys.firstObject;
                if (any) [o valueForKey:any];
            } @catch (NSException *e) {
                // Gone from the server since: shown as it was
            }
        }
        return o;
    }
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *a = [NSMutableArray arrayWithCapacity:[value count]];
        for (id v in value) [a addObject:[self objectsOf:v seen:seen]];
        return a;
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *d = [NSMutableDictionary dictionaryWithCapacity:[value count]];
        for (id k in (NSDictionary *)value) d[k] = [self objectsOf:((NSDictionary *)value)[k] seen:seen];
        return d;
    }
    return value;
}

- (void)read:(GMReader)reader done:(void (^)(id, NSString *))done
{
    if (!_coordinator) {
        if (done) done(nil, @"not connected to a server");
        return;
    }
    GMJob *job = [[GMJob alloc] init];
    job.reader = reader;
    job.done = done;
    [_jobs addObject:job];
    [self next];
}

/* The next job: its reading off the main thread, then its done here, the
   one after only then (so the main thread's faults never wait for one). */
- (void)next
{
    if (_working || !_jobs.count) return;
    _working = YES;
    GMJob *job = _jobs.firstObject;
    [_jobs removeObjectAtIndex:0];
    NSPersistentStoreCoordinator *coordinator = _coordinator;
    NSUInteger epoch = _epoch;
    dispatch_async(_work, ^{
        NSManagedObjectContext *c = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
        c.persistentStoreCoordinator = coordinator;
        __block id result = nil;
        __block NSString *problem = nil;
        [c performBlockAndWait:^{
            @try {
                id r = job.reader(c);
                if ([r isKindOfClass:[NSError class]]) problem = ((NSError *)r).localizedDescription ?: @"failed";
                else result = GMAsIDs(r);
            } @catch (NSException *e) {
                problem = e.reason ?: @"reading the server failed";
            }
        }];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (epoch != self->_epoch) return;  // disconnected since: _working already cleared
            id objects = problem ? nil : [self objectsOf:result seen:[NSMutableSet set]];
            @try {
                if (job.done) job.done(objects, problem);
            } @finally {
                self->_working = NO;
                [self next];
            }
        });
    });
}

- (void)call:(NSString *)name parameters:(NSDictionary *)parameters done:(void (^)(id, NSString *))done
{
    NSDictionary *given = parameters ?: @{};
    [self read:^id(NSManagedObjectContext *c) {
        ODataOperationCall *call = [ODataOperationCall callOfOperation:name inContext:c];
        call.parameters = given;
        NSError *error = nil;
        id result = [call invoke:&error];
        if (error) return error;
        return result ?: [NSNull null];
    }
          done:^(id result, NSString *problem) {
              if (done) done(problem ? nil : result ?: [NSNull null], problem);
          }];
}

- (void)change:(NSManagedObject *)object values:(NSDictionary *)values done:(void (^)(NSString *))done
{
    NSManagedObjectID *objectID = object.objectID;
    [self read:^id(NSManagedObjectContext *c) {
        NSError *error = nil;
        NSManagedObject *o = [c existingObjectWithID:objectID error:&error];
        if (!o) return error ?: [NSError errorWithDomain:@"GOGManager" code:1 userInfo:@{ NSLocalizedDescriptionKey: @"it is gone from the server" }];
        [o setValuesForKeysWithDictionary:values];
        if (![c save:&error]) return error;
        return o;
    }
          done:^(id o, NSString *problem) {
              if (done) done(problem);
          }];
}

@end
