// This is free and unencumbered software released into the public domain.

#import "GMInstaller.h"
#import "GMModel.h"
#import <ODataIncrementalStore/ODataIncrementalStore.h>
#import <ODataSync/ODataSignIn.h>

NSString *const GMInstallerDidChangeNotification = @"GMInstallerDidChange";

/* What a task reads of its plan's sets as it fetches and records them,
   read in the job that made it: nothing then asks the server. */
static void GMReadAhead(GMInstallPlan *plan)
{
    (void)plan.game.title;
    (void)plan.game.slug;
    for (GMProduct *p in plan.game.orderedProducts) (void)p.title;
    for (GMInstallStep *st in plan.steps) {
        (void)st.set.bytes;
        for (GMGameFile *f in st.set.orderedMembers) {
            (void)f.id;
            (void)f.filename;
            (void)f.bytes;
            (void)f.md5;
            (void)f.verifiedAsGOGs;
            (void)f.product.title;
        }
    }
}

@implementation GMInstaller {
    dispatch_queue_t _work;        // the task's checks, fetching and steps
    NSManagedObjectContext *_taskContext;  // the job's that made the task, kept with it
    NSArray *_reported;            // the records last reported, and to which store
    __weak NSManagedObjectContext *_reportedTo;
    NSSet<NSNumber *> *_upgrades;
    BOOL _reading, _readAgain;
}

- (instancetype)initWithConnection:(GMConnection *)connection
{
    if ((self = [super init])) {
        _connection = connection;
        _machine = [GMMachine thisMachine];
        _work = dispatch_queue_create("GOGManager.install", DISPATCH_QUEUE_SERIAL);
        _upgrades = [NSSet set];
    }
    return self;
}

- (NSString *)installFolder
{
    NSString *f = [[NSUserDefaults standardUserDefaults] stringForKey:@"InstallFolder"];
    return f.length ? f : [GMInstallRequest defaultRootFor:GMThisOS()];
}

- (void)setInstallFolder:(NSString *)folder
{
    [[NSUserDefaults standardUserDefaults] setObject:folder.length ? folder : nil forKey:@"InstallFolder"];
}

- (BOOL)handToLutris
{
    return [GMThisOS() isEqual:@"linux"] && [[NSUserDefaults standardUserDefaults] boolForKey:@"HandToLutris"];
}

- (void)setHandToLutris:(BOOL)on
{
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:@"HandToLutris"];
}

// What is installed

- (void)refresh
{
    if (_reading) {
        _readAgain = YES;
        return;
    }
    _reading = YES;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        GMInstalls *ins = [GMInstalls onThisMachine];
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_reading = NO;
            if (ins.ok) {
                self->_installs = ins;
                [self report];
                [self findUpgrades];
                [[NSNotificationCenter defaultCenter] postNotificationName:GMInstallerDidChangeNotification object:self];
            }
            if (self->_readAgain) {
                self->_readAgain = NO;
                [self refresh];
            }
        });
    });
}

/* The installs reported to the server, when they changed since. */
- (void)report
{
    if (!_connection.connected) return;
    NSMutableArray *records = [NSMutableArray array];
    for (GMInstalled *in in _installs.list) {
        NSMutableDictionary *r = [in.record mutableCopy];
        r[@"present"] = @(in.present);
        [records addObject:r];
    }
    if ([records isEqual:_reported] && _connection.context == _reportedTo) return;
    _reported = records;
    _reportedTo = _connection.context;
    [_connection call:@"ReportInstalls"
           parameters:@{ @"Machine": _machine.machineID, @"Name": _machine.name, @"Os": _machine.os, @"Installs": records }
                 done:^(id result, NSString *problem) {
                     if (problem) self->_reported = nil;  // tried again at the next refresh
                 }];
}

/* The installed games whose upgrades are ready, read in a job: their
   sets and files are the server's. */
- (void)findUpgrades
{
    NSMutableArray *ids = [NSMutableArray array];
    NSMutableDictionary *byID = [NSMutableDictionary dictionary];
    for (GMInstalled *in in _installs.list) {
        if (in.baseID || !in.present || in.origin != GMInstallOffline) continue;
        [ids addObject:@(in.gogID)];
        byID[@(in.gogID)] = in;
    }
    if (!ids.count || !_connection.connected) {
        _upgrades = [NSSet set];
        return;
    }
    NSString *os = GMThisOS();
    [_connection read:^id(NSManagedObjectContext *c) {
        NSMutableArray *ready = [NSMutableArray array];
        for (GMGame *g in [GMConnection all:@"Game" where:[NSPredicate predicateWithFormat:@"gogID IN %@", ids] in:c])
            if ([GMInstallPlan upgradeReadyFor:g over:byID[@(g.gogID)] os:os]) [ready addObject:@(g.gogID)];
        return ready;
    }
                 done:^(id ready, NSString *problem) {
                     if (![ready isKindOfClass:[NSArray class]]) return;
                     NSSet *now = [NSSet setWithArray:ready];
                     if ([now isEqual:self->_upgrades]) return;
                     self->_upgrades = now;
                     [[NSNotificationCenter defaultCenter] postNotificationName:GMInstallerDidChangeNotification object:self];
                 }];
}

- (GMInstalled *)installedGame:(int64_t)gogID
{
    GMInstalled *in = [_installs installedWithID:gogID];
    return in && in.present && !in.baseID ? in : nil;
}

- (BOOL)upgradeReady:(int64_t)gogID
{
    return [_upgrades containsObject:@(gogID)];
}

- (NSArray<NSNumber *> *)upgradesReady
{
    return _upgrades.allObjects;
}

- (NSString *)whereInstalled:(int64_t)gogID
{
    NSMutableArray *where = [NSMutableArray array];
    if ([self installedGame:gogID]) [where addObject:@"Here"];
    [where addObjectsFromArray:[GMInstall machineNamesHaving:gogID among:[_connection latest:@"Install"] except:_machine.machineID]];
    return [where componentsJoinedByString:@", "];
}

// Installing

- (id<GMInstallSource>)source
{
    ODataSignIn *signIn = _connection.signIn;
    ODataConfiguration *conf = signIn && signIn.kind != ODataSignInNone ? [signIn configuration] : nil;
    NSURL *root = signIn.serviceRoot;
    NSURL *server = root ? [NSURL URLWithString:@"../" relativeToURL:root].absoluteURL : _connection.serverURL;
    return [[GMServerSource alloc] initWithServer:server
                                        authorize:^BOOL(NSMutableURLRequest *request, BOOL refresh) {
                                            if (!conf) return !refresh;
                                            if (refresh && ![conf refreshCredentials]) return NO;
                                            [conf applyToRequest:request];
                                            return YES;
                                        }];
}

- (BOOL)busy
{
    return _task != nil;
}

- (void)prepare:(GMPlanMode)mode game:(NSManagedObjectID *)gameID set:(NSManagedObjectID *)setID done:(void (^)(GMInstallTask *, NSString *))done
{
    if (_task) {
        done(nil, @"another install is under way");
        return;
    }
    NSString *root = self.installFolder;
    BOOL lutris = self.handToLutris;
    id<GMInstallSource> source = [self source];
    [_connection read:^id(NSManagedObjectContext *c) {
        GMGame *g = (GMGame *)[c existingObjectWithID:gameID error:NULL];
        if (!g) return [NSError errorWithDomain:@"GOGManager" code:1 userInfo:@{ NSLocalizedDescriptionKey: @"the game is gone from the server" }];
        GMInstallRequest *q = [[GMInstallRequest alloc] init];
        q.mode = mode;
        q.game = g;
        q.set = setID ? (GMFileSet *)[c existingObjectWithID:setID error:NULL] : nil;
        q.languages = [GMSettings inContext:c].languageList;
        q.root = root;
        q.lutris = lutris;
        q.keep = @[ [GMInstalls folder] ];
        GMInstalls *ins = [GMInstalls onThisMachine];
        GMInstallPlan *plan = [GMInstallPlan planFor:q installs:ins];
        GMInstallTask *t = [[GMInstallTask alloc] initWithPlan:plan request:q installs:ins source:source];
        t.busy = [GMQueueItem anyUnfinishedOfGame:g.gogID in:c];
        GMReadAhead(plan);
        return @[ t, c ];
    }
                 done:^(id r, NSString *problem) {
                     if (problem || ![r isKindOfClass:[NSArray class]]) {
                         done(nil, problem ?: @"the plan couldn't be made");
                         return;
                     }
                     self->_task = r[0];
                     self->_taskContext = r[1];
                     done(r[0], nil);
                 }];
}

- (void)fetch:(GMInstallTask *)task verify:(BOOL)verify done:(void (^)(BOOL))done
{
    NSManagedObjectContext *c = _taskContext;
    dispatch_async(_work, ^{
        __block BOOL ready = NO;
        [c performBlockAndWait:^{
            ready = [task prepareVerifying:verify];
        }];
        dispatch_async(dispatch_get_main_queue(), ^{
            done(ready);
        });
    });
}

- (void)run:(GMInstallTask *)task done:(void (^)(void))done
{
    NSManagedObjectContext *c = _taskContext;
    dispatch_async(_work, ^{
        [c performBlockAndWait:^{
            [task run];
        }];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self refresh];
            done();
        });
    });
}

- (void)finish:(GMInstallTask *)task
{
    if (task != _task) return;
    [task cancel];
    NSManagedObjectContext *c = _taskContext;
    // After what the queue holds: the context goes once the task is done with it
    dispatch_async(_work, ^{
        [c performBlockAndWait:^{
        }];
    });
    _task = nil;
    _taskContext = nil;
    [self refresh];
}

// Playing

- (GMProgram *)defaultProgramOf:(GMInstalled *)installed
{
    return [installed programFor:[GMInstalls choiceFor:installed.gogID]];
}

- (NSString *)play:(GMInstalled *)installed program:(GMProgram *)program remember:(BOOL)remember
{
    GMProgram *p = program ?: [self defaultProgramOf:installed];
    if (!p) return [NSString stringWithFormat:@"no program of %@ is known", installed.name];
    if (remember && ![GMInstalls remember:p.choice for:installed.gogID]) return @"the default program couldn't be saved";
    return [p launch];
}

@end
