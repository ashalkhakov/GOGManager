// gogmanager-server: GOGManager's server. It keeps a folder of GOG offline
// installers up to date (Core/GMEngine.h: the library synced with GOG, the
// folder scanned, the downloads queued and placed), and serves all of it
// as OData (ODataKit: HTTPServerKit, ODataService) to the desktop app,
// which reads the library, the views and the queue from it, changes the
// settings, and calls its operations (GMServerOperations below).
//
//   gogmanager-server -Library /library -Data /data -Port 8080
//   gogmanager-server -StoreURL Temporary -Port 0
//
// Settings (and GM_ variables: GM_PORT, GM_LIBRARY):
//
//   Library      the installers folder (Galaxy's layout: a folder per game)
//   Writable     YES: changes in it allowed from the start (default NO:
//                read-only until the app allows them, AllowChanges)
//   Data         where the GOG token, the actions' log and a SQLite store
//                are kept (default: the store's folder, or here)
//   Model        the compiled model (default: GOGManager.momd beside the
//                server, or in the app's Resources)
//   StoreType    SQLite (the default); PostgreSQL or MySQL (MariaDB too):
//                FreeCoreData's SQL stores, loaded as lib<type> when not
//                linked
//   StoreURL     a SQLite file (default GOGManager.sqlite in Data;
//                Temporary: one removed when the server stops), or the
//                database's URL (postgresql://user:password@host/gog)
//   ServiceRoot  the public URL the service is reached at (default
//                http://<host>:<Port>/odata/)
//   Port, Localhost, AccessLog, and every other HTTPServerKit setting
//                (HSApplication.h); sign-in too: JWTIssuer and JWTAudience
//                (Keycloak's realm and client), TrustedUserHeader for a
//                proxy that signs users in
//   AllowAnonymous  NO: a request that names no one is refused, once a
//                sign-in is set (default YES, for trying it out)
//
// Besides the OData service, GET /files/<id> sends a game file (a
// GameFile's id) from the library, whole at the size GOG lists, or a 404;
// with the service's sign-in (AllowAnonymous NO: a principal).
//
// The GOG token never leaves the Data folder: the store (and so the API)
// has only who is signed in, and until when.
//
// This is free and unencumbered software released into the public domain.

#import <ODataService/ODataServer.h>
#import <ODataKit/ODataError.h>
#import "GMEngine.h"
#import "GMChecksum.h"
#include <dlfcn.h>
#include <stdlib.h>

@interface GMServerConfiguration : HSConfiguration
@end

@implementation GMServerConfiguration
+ (NSString *)environmentPrefix { return @"GM_"; }
+ (NSArray<NSString *> *)knownSettings {
    return [[super knownSettings] arrayByAddingObjectsFromArray:@[ @"Library", @"Writable", @"Data", @"Model", @"StoreType", @"StoreURL", @"ServiceRoot",
                                                                   @"AllowAnonymous" ]];
}
@end

// The operations, unbound: POST <root>/<Name> with a JSON body of the
// parameters (ODataKit's naming: the selector's first keyword up to "With"
// names the operation, the rest its parameters).
//
//   SignIn(Address)                  the address GOG landed on, or its code
//   SignOut()
//   Sync(Force, Names)               started; its Activity says how it goes
//   Scan()
//   Download(View, Games)            View "updates" or "missing", Games gog
//                                    ids (empty: all the view lists): what
//                                    was queued, in words
//   DownloadSets(Sets, AnyFile, Adopt)  FileSets by id
//   Verify(Files)                    GameFiles by id, hashed in place
//   PauseAll(Paused), PauseItem(Item, Paused), RemoveItem(Item),
//   RetryItem(Item), ClearDone()     the queue, items by itemID
//   AllowChanges(Allow)              the installers folder writable (its
//                                    identity recorded) or not
//   ConfirmFolder(Folder, Game), ForgetFolder(Folder)
//   Ignore(Key, Ignored)             g:<id>, <id>:<set key>, <id>:<file>
//   Recycle(Paths, Delete, OnlyCopy, Run)  old installers into the bin
//   Reorganize(Run)                  the folder's installers moved into
//                                    their games' folders (GMSort.h)
//   ReportInstalls(Machine, Name, Os, Installs)  a machine's installs (its
//                                    id, name, OS; GMInstalled records) in
//                                    place of what it reported before
//
// A refusal is a 400 with the reason as its message.
@protocol GMServerActions <ODataActions>
- (NSString *)signInWithAddress:(NSString *)address reply:(ODataReply *)reply;
- (void)signOut:(ODataReply *)reply;
- (void)syncWithForce:(BOOL)force names:(BOOL)names reply:(ODataReply *)reply;
- (void)scan:(ODataReply *)reply;
- (NSString *)downloadWithView:(NSString *)view games:(NSArray *)games reply:(ODataReply *)reply;
- (NSString *)downloadSetsWithSets:(NSArray *)sets anyFile:(BOOL)anyFile adopt:(BOOL)adopt reply:(ODataReply *)reply;
- (void)verifyWithFiles:(NSArray *)files reply:(ODataReply *)reply;
- (void)pauseAllWithPaused:(BOOL)paused reply:(ODataReply *)reply;
- (void)pauseItemWithItem:(int64_t)item paused:(BOOL)paused reply:(ODataReply *)reply;
- (void)removeItemWithItem:(int64_t)item reply:(ODataReply *)reply;
- (void)retryItemWithItem:(int64_t)item reply:(ODataReply *)reply;
- (int32_t)clearDone:(ODataReply *)reply;
- (void)allowChangesWithAllow:(BOOL)allow reply:(ODataReply *)reply;
- (void)confirmFolderWithFolder:(NSString *)folder game:(int64_t)game reply:(ODataReply *)reply;
- (void)forgetFolderWithFolder:(NSString *)folder reply:(ODataReply *)reply;
- (void)ignoreWithKey:(NSString *)key ignored:(BOOL)ignored reply:(ODataReply *)reply;
// Old installers (paths from the library's root) recycled, or deleted
// for good (Delete), after checking their games with GOG; OnlyCopy
// consents to an only copy; without Run, only what would happen. Each
// file: {Path, Title, Size, Status, Note, Done, Error}.
- (NSArray *)recycleWithPaths:(NSArray *)paths delete:(BOOL)del onlyCopy:(BOOL)onlyCopy run:(BOOL)run reply:(ODataReply *)reply;
// The folder reorganized into game folders (GMSort.h); without Run,
// only the plan. Each file: {Path, Folder, Title, Size, Status, Moves,
// Done, Error}.
- (NSArray *)reorganizeWithRun:(BOOL)run reply:(ODataReply *)reply;
- (void)reportInstallsWithMachine:(NSString *)machine name:(NSString *)name os:(NSString *)os installs:(NSArray *)installs reply:(ODataReply *)reply;
@end

@protocol GMServerFunctions <ODataFunctions>
// Whether the queue is paused, a sync or scan runs, who is signed in.
- (NSDictionary *)status:(ODataReply *)reply;
// The address to sign in to GOG at, in a browser.
- (NSString *)signInAddress:(ODataReply *)reply;
@end

@interface GMServerOperations : NSObject <GMServerActions, GMServerFunctions>
@property (nonatomic, strong) GMEngine *engine;
@end

static NSError *GMRefusal(NSString *why)
{
    return ODataServiceError(400, why);
}

@implementation GMServerOperations

+ (NSDictionary *)ODataOperationTypes
{
    return @{ @"downloadWithView:games:reply:.games": @"Collection(Edm.Int64)",
              @"downloadSetsWithSets:anyFile:adopt:reply:.sets": @"Collection(Edm.String)",
              @"verifyWithFiles:reply:.files": @"Collection(Edm.String)",
              @"recycleWithPaths:delete:onlyCopy:run:reply:.paths": @"Collection(Edm.String)",
              @"recycleWithPaths:delete:onlyCopy:run:reply:": @"Collection(Edm.Untyped)",
              @"reorganizeWithRun:reply:": @"Collection(Edm.Untyped)",
              @"reportInstallsWithMachine:name:os:installs:reply:.installs": @"Collection(Edm.Untyped)" };
}

- (NSString *)signInWithAddress:(NSString *)address reply:(ODataReply *)reply
{
    NSString *why = [_engine signInWithAddress:address];
    if (why) {
        [reply failWithError:GMRefusal(why)];
        return nil;
    }
    return _engine.session.token.userID ?: @"";
}

- (void)signOut:(ODataReply *)reply
{
    [_engine signOut];
}

- (void)syncWithForce:(BOOL)force names:(BOOL)names reply:(ODataReply *)reply
{
    if (!_engine.session.token) {
        [reply failWithError:GMRefusal(@"not signed in to GOG")];
    } else if (![_engine syncForce:force names:names]) {
        [reply failWithError:GMRefusal(@"a sync or scan is running")];
    }
}

- (void)scan:(ODataReply *)reply
{
    if (![_engine scan]) [reply failWithError:GMRefusal(@"a sync or scan is running")];
}

- (NSString *)downloadWithView:(NSString *)view games:(NSArray *)games reply:(ODataReply *)reply
{
    GMViewKind kind = [view caseInsensitiveCompare:@"updates"] == NSOrderedSame ? GMViewUpdates
                    : [view caseInsensitiveCompare:@"missing"] == NSOrderedSame ? GMViewMissing
                                                                                : (GMViewKind)-1;
    if (kind < 0) {
        [reply failWithError:GMRefusal(@"View is updates or missing")];
        return nil;
    }
    NSMutableArray *ids = [NSMutableArray array];
    for (id g in games ?: @[]) {
        if ([g respondsToSelector:@selector(longLongValue)]) [ids addObject:@([g longLongValue])];
    }
    return [_engine downloadView:kind games:ids].summary;
}

- (NSString *)downloadSetsWithSets:(NSArray *)sets anyFile:(BOOL)anyFile adopt:(BOOL)adopt reply:(ODataReply *)reply
{
    return [_engine downloadSets:sets ?: @[] anyFile:anyFile adopt:adopt].summary;
}

- (void)verifyWithFiles:(NSArray *)files reply:(ODataReply *)reply
{
    [_engine verifyFiles:files ?: @[]];
}

- (void)pauseAllWithPaused:(BOOL)paused reply:(ODataReply *)reply
{
    [_engine.queue pauseAll:paused];
}

- (void)pauseItemWithItem:(int64_t)item paused:(BOOL)paused reply:(ODataReply *)reply
{
    if (![_engine.queue pauseItem:item on:paused]) [reply failWithError:GMRefusal(@"no such unfinished item")];
}

- (void)removeItemWithItem:(int64_t)item reply:(ODataReply *)reply
{
    NSString *why = [_engine.queue removeItem:item];
    if (why) [reply failWithError:GMRefusal(why)];
}

- (void)retryItemWithItem:(int64_t)item reply:(ODataReply *)reply
{
    if (![_engine.queue retryItem:item]) [reply failWithError:GMRefusal(@"not a failed, blocked or held item")];
}

- (int32_t)clearDone:(ODataReply *)reply
{
    return (int32_t)[_engine.queue clearDone];
}

- (void)allowChangesWithAllow:(BOOL)allow reply:(ODataReply *)reply
{
    NSString *why = [_engine allowChanges:allow];
    if (why) [reply failWithError:GMRefusal(why)];
}

- (void)confirmFolderWithFolder:(NSString *)folder game:(int64_t)game reply:(ODataReply *)reply
{
    NSString *why = [_engine confirmFolder:folder game:game];
    if (why) [reply failWithError:GMRefusal(why)];
}

- (void)forgetFolderWithFolder:(NSString *)folder reply:(ODataReply *)reply
{
    NSString *why = [_engine forgetFolder:folder];
    if (why) [reply failWithError:GMRefusal(why)];
}

- (void)ignoreWithKey:(NSString *)key ignored:(BOOL)ignored reply:(ODataReply *)reply
{
    if (!key.length) {
        [reply failWithError:GMRefusal(@"no key")];
        return;
    }
    [_engine ignore:key on:ignored];
}

- (NSArray *)recycleWithPaths:(NSArray *)paths delete:(BOOL)del onlyCopy:(BOOL)onlyCopy run:(BOOL)run reply:(ODataReply *)reply
{
    NSString *why = nil;
    NSArray<GMRecycleFile *> *plan = [_engine recyclePaths:paths ?: @[] delete:del onlyCopy:onlyCopy run:run error:&why];
    if (!plan) {
        [reply failWithError:GMRefusal(why ?: @"could not recycle")];
        return nil;
    }
    NSMutableArray *r = [NSMutableArray array];
    for (GMRecycleFile *f in plan) {
        [r addObject:@{ @"Path": f.path, @"Title": f.title ?: @"", @"Size": @(f.size), @"Status": GMRecycleStatusName(f.status),
                        @"Note": f.note ?: @"", @"Done": @(f.done), @"Error": f.error ?: @"" }];
    }
    return r;
}

- (NSArray *)reorganizeWithRun:(BOOL)run reply:(ODataReply *)reply
{
    NSString *why = nil;
    NSArray<GMSortFile *> *plan = [_engine reorganizeRun:run error:&why];
    if (!plan) {
        [reply failWithError:GMRefusal(why ?: @"could not reorganize the folder")];
        return nil;
    }
    NSMutableArray *r = [NSMutableArray array];
    for (GMSortFile *f in plan) {
        [r addObject:@{ @"Path": f.path, @"Folder": f.folder ?: @"", @"Title": f.title ?: @"", @"Size": @(f.size),
                        @"Status": GMSortStatusName(f.status), @"Moves": @(f.moves), @"Done": @(f.done), @"Error": f.error ?: @"" }];
    }
    return r;
}

- (void)reportInstallsWithMachine:(NSString *)machine name:(NSString *)name os:(NSString *)os installs:(NSArray *)installs reply:(ODataReply *)reply
{
    NSString *why = [_engine reportInstalls:installs ?: @[] machine:machine name:name os:os];
    if (why) [reply failWithError:GMRefusal(why)];
}

- (NSDictionary *)status:(ODataReply *)reply
{
    GMToken *t = _engine.session.token;
    return @{ @"Busy": @(_engine.busy), @"Paused": @(_engine.queue.paused), @"SignedIn": @(t != nil), @"UserID": t.userID ?: @"",
              @"Requests": @(_engine.session.requests) };
}

- (NSString *)signInAddress:(ODataReply *)reply
{
    return GMAuthURL;
}

@end

@interface GMFileHandler : NSObject <HSHandler>
@property (nonatomic, strong) GMEngine *engine;
@end

@implementation GMFileHandler

- (void)handleRequest:(HSRequest *)request reply:(HSReply *)reply
{
    NSString *path = [_engine pathOfFile:request.pathParameters[@"id"] ?: @""];
    if (!path || ![[NSFileManager defaultManager] isReadableFileAtPath:path]) {
        [reply failWithError:HSError(404, @"no such file in the library")];
        return;
    }
    [reply finishWithResponse:[HSResponse responseWithFile:[NSURL fileURLWithPath:path] contentType:@"application/octet-stream" status:200]];
}

@end

@interface GMServer : HSApplication
@property (nonatomic, strong) ODataService *service;
@property (nonatomic, strong) GMEngine *engine;
@end

@implementation GMServer

+ (Class)configurationClass { return [GMServerConfiguration class]; }

static NSString *GMTemporaryStore;

static void GMRemoveTemporaryStore(void) {
    for (NSString *suffix in @[ @"", @"-wal", @"-shm" ])
        [[NSFileManager defaultManager] removeItemAtPath:[GMTemporaryStore stringByAppendingString:suffix] error:NULL];
}

#ifndef GM_STORE_LIBRARY_FORMAT
#if defined(__APPLE__)
#define GM_STORE_LIBRARY_FORMAT @"lib%@.dylib"
#else
#define GM_STORE_LIBRARY_FORMAT @"lib%@.so"
#endif
#endif

/* A store type by its short name; one nothing registered, its library
   loaded by name (libCDPostgreSQLStore), which registers it as it loads. */
static NSString *GMStoreType(NSString *name) {
    NSDictionary *known = @{ @"SQLite": NSSQLiteStoreType, @"PostgreSQL": @"CDPostgreSQLStore", @"MySQL": @"CDMySQLStore",
                             @"MariaDB": @"CDMySQLStore" };
    NSString *type = known[name ?: @"SQLite"] ?: name;
    if (![NSPersistentStoreCoordinator registeredStoreTypes][type] &&
        [type rangeOfCharacterFromSet:[[NSCharacterSet alphanumericCharacterSet] invertedSet]].location == NSNotFound) {
        NSString *library = [NSString stringWithFormat:GM_STORE_LIBRARY_FORMAT, type];
        /* By its UTF-8 name: -fileSystemRepresentation is UTF-16 on Windows. */
        dlopen(library.UTF8String, RTLD_NOW | RTLD_GLOBAL);
    }
    return type;
}

static NSURL *GMURL(id value) {
    if (![value isKindOfClass:[NSString class]] || ![value length]) return nil;
    NSURL *url = [NSURL URLWithString:value];
    return url.scheme ? url : [NSURL fileURLWithPath:value];
}

static NSError *GMServerError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:@{ NSLocalizedDescriptionKey: message }];
}

- (BOOL)makeService:(NSError **)error {
    HSConfiguration *c = self.configuration;
    NSURL *modelURL = GMURL([c setting:@"Model"]) ?: [GMStore defaultModelURL];
    NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL];
    if (!model.entities.count) {
        if (error) *error = GMServerError(NSFileReadNoSuchFileError, [NSString stringWithFormat:@"no model at %@ (-Model)", modelURL.path]);
        return NO;
    }
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    NSString *type = GMStoreType([c setting:@"StoreType"]);
    BOOL sqlite = [type isEqual:NSSQLiteStoreType];
    NSString *where = [c setting:@"StoreURL"];
    NSString *data = [c setting:@"Data"];
    NSURL *url = GMURL(where);
    if (sqlite && [where isEqual:@"Temporary"]) {
        GMTemporaryStore = [NSTemporaryDirectory() stringByAppendingPathComponent:
                               [NSString stringWithFormat:@"gogmanager-%@.sqlite", [NSProcessInfo processInfo].globallyUniqueString]];
        url = [NSURL fileURLWithPath:GMTemporaryStore];
        atexit(GMRemoveTemporaryStore);
        if (!data) data = [GMTemporaryStore stringByAppendingString:@"-data"];
    }
    if (!data) data = url.isFileURL ? url.path.stringByDeletingLastPathComponent : [NSFileManager defaultManager].currentDirectoryPath;
    if (!url && sqlite) url = [NSURL fileURLWithPath:[data stringByAppendingPathComponent:@"GOGManager.sqlite"]];
    [[NSFileManager defaultManager] createDirectoryAtPath:data withIntermediateDirectories:YES attributes:nil error:NULL];
    NSMutableDictionary *options = [@{ NSPersistentHistoryTrackingKey: @YES } mutableCopy];
    if (sqlite) {
        options[NSMigratePersistentStoresAutomaticallyOption] = @YES;
        options[NSInferMappingModelAutomaticallyOption] = @YES;
    } else {
        options[@"CDSQLStoreMigrateSchema"] = @YES;
        options[NSIgnorePersistentStoreVersioningOption] = @YES;
    }
    NSError *failure = nil;
    if (![coordinator addPersistentStoreWithType:type configuration:nil URL:url options:options error:&failure]) {
        if (error) *error = GMServerError(NSPersistentStoreOpenError, [NSString stringWithFormat:@"the %@ store at %@ does not open: %@",
                                                                                                type, url ?: @"(none)", failure.localizedDescription]);
        return NO;
    }
    NSURL *root = GMURL([c setting:@"ServiceRoot"])
        ?: [NSURL URLWithString:[NSString stringWithFormat:@"http://%@:%lu/odata/", c.bindToLocalhost ? @"127.0.0.1" : [NSProcessInfo processInfo].hostName,
                                                            (unsigned long)c.port]];
    _service = [[ODataService alloc] initWithPersistentStoreCoordinator:coordinator serviceRoot:root];
    _service.allowsAnonymousRequests = [c flag:@"AllowAnonymous" otherwise:YES];
    /* How to sign in, to an app not signed in yet. */
    _service.allowsAnonymousMetadata = YES;

    NSString *library = [c setting:@"Library"];
    _engine = [[GMEngine alloc] initWithStore:[GMStore storeWithCoordinator:coordinator] dataFolder:data libraryRoot:library.length ? library.stringByStandardizingPath : nil];
    _engine.log = ^(NSString *line) {
        NSLog(@"%@", line);
    };
    GMServerOperations *operations = [[GMServerOperations alloc] init];
    operations.engine = _engine;
    _service.serviceOperations = operations;
    if (_service.operationProblems.count) {
        if (error) *error = GMServerError(NSFeatureUnsupportedError, [_service.operationProblems componentsJoinedByString:@"; "]);
        return NO;
    }
    [_engine start];
    if ([c flag:@"Writable" otherwise:NO]) {
        NSString *why = [_engine allowChanges:YES];
        if (why) NSLog(@"Writable: %@", why);
    }
    NSLog(@"GOGManager: store %@, data %@, library %@", url.isFileURL ? url.path : type, data, library ?: @"(as the store has it)");
    return YES;
}

- (BOOL)prepare:(NSError **)error {
    if (!_service && ![self makeService:error]) return NO;
    return [super prepare:error];
}

- (void)configureModules:(NSMutableArray<id<HSModule>> *)modules {
    [super configureModules:modules];
    [modules addObject:[[ODataServiceModule alloc] initWithService:_service]];
}

- (void)configureRouter:(HSRouter *)router {
    [super configureRouter:router];
    GMFileHandler *files = [[GMFileHandler alloc] init];
    files.engine = _engine;
    HSRoute *route = [HSRoute routeWithMethod:@"GET" path:@"/files/:id" handler:files];
    route.requiresPrincipal = !_service.allowsAnonymousRequests;
    [router insertRoute:route atIndex:0];
}

@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        [GMChecksum prepare];
    }
    return HSMain(argc, argv, [GMServer class]);
}
