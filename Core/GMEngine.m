// This is free and unencumbered software released into the public domain.

#import "GMEngine.h"
#import "GMScan.h"
#import "GMView.h"

enum : NSUInteger { GMLogMax = 64 * 1024 };  // characters of an activity's report kept

@implementation GMEngine {
    NSManagedObjectContext *_ctx;
    GMGOG *_gog;
    dispatch_queue_t _work;     // syncs and scans, one at a time
    dispatch_queue_t _viewQ;    // the view, worked out again
    dispatch_source_t _timer;
    BOOL _viewDue, _viewRunning;
    GMMillis _scanAt;           // when the folder scan asked for is due (on _viewQ), 0 if none
    uint64_t _scanGen;
    GMMillis _lastScanMS;       // how long the last such scan took
    NSString *_root;
    BOOL _observing;
}

- (instancetype)initWithStore:(GMStore *)store dataFolder:(NSString *)dataFolder libraryRoot:(NSString *)libraryRoot
{
    if ((self = [super init])) {
        _store = store;
        _dataFolder = [dataFolder copy];
        _root = [libraryRoot copy];
        _session = [[GMSession alloc] initWithFolder:dataFolder];
        _gog = [[GMGOG alloc] initWithSession:_session];
        _queue = [[GMQueue alloc] initWithStore:store gog:_gog dataFolder:dataFolder];
        _ctx = [store newContext];
        _queueRuns = YES;
        _work = dispatch_queue_create("gogmanager.work", DISPATCH_QUEUE_SERIAL);
        _viewQ = dispatch_queue_create("gogmanager.view", DISPATCH_QUEUE_SERIAL);
        __weak GMEngine *weak = self;
        _queue.changed = ^(BOOL finished) {
            if (finished) [weak rescanAfterPlacing];
        };
        _session.changed = ^(GMToken *token, NSString *problem) {
            [weak account:token problem:problem];
        };
    }
    return self;
}

- (void)store:(void (^)(void))block
{
    [_ctx performBlockAndWait:block];
}

/* A context of its own, for a scan or the view: what the queue and
   the service saved is all there, with nothing older merged late. */
- (void)fresh:(void (^)(NSManagedObjectContext *c))block
{
    NSManagedObjectContext *c = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
    c.persistentStoreCoordinator = _store.coordinator;
    c.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy;
    [c performBlockAndWait:^{
        @autoreleasepool {
            block(c);
        }
    }];
}

- (void)say:(NSString *)line
{
    if (_log) _log(line);
}

- (void)account:(GMToken *)token problem:(NSString *)problem
{
    [self store:^{
        GMAccount *a = [GMAccount inContext:self->_ctx];
        a.signedIn = token != nil;
        a.userID = token.userID;
        a.expiresAt = token ? [NSDate dateWithTimeIntervalSince1970:token.expires / 1000.0] : nil;
        a.problem = problem;
        [self->_ctx save:NULL];
    }];
}

- (void)start
{
    [self store:^{
        // The installers folder the server was given, as the store's
        GMLibraryFolder *f = [self->_ctx executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Library"] error:NULL].firstObject;
        if (!f) f = [NSEntityDescription insertNewObjectForEntityForName:@"Library" inManagedObjectContext:self->_ctx];
        if (self->_root.length && ![f.root isEqual:self->_root]) {
            f.root = self->_root;
            // Another folder: changes allowed on the old one don't carry over
            f.writable = NO;
            f.rootVolume = f.rootIndex = -1;
        }
        [GMSettings inContext:self->_ctx];
        // An activity a crash left running
        NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"Activity"];
        r.predicate = [NSPredicate predicateWithFormat:@"state == %@", @(GMActivityRunning)];
        for (GMActivity *a in [self->_ctx executeFetchRequest:r error:NULL]) {
            a.state = GMActivityFailed;
            a.finishedAt = [NSDate date];
            a.report = [a.report stringByAppendingString:@"stopped: the server stopped\n"];
        }
        [self->_ctx save:NULL];
    }];
    [self account:_session.token problem:nil];
    if (_queueRuns) [_queue start];
    // What clients change themselves: the view follows
    __weak GMEngine *weak = self;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(saved:) name:NSManagedObjectContextDidSaveNotification object:nil];
    _observing = YES;
    // The periodic sync, checked each minute
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _viewQ);
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), 60 * NSEC_PER_SEC, NSEC_PER_SEC);
    dispatch_source_set_event_handler(_timer, ^{
        [weak periodic];
    });
    dispatch_resume(_timer);
    [self scan];
}

- (void)stop
{
    if (_timer) dispatch_source_cancel(_timer);
    _timer = nil;
    if (_observing) [[NSNotificationCenter defaultCenter] removeObserver:self name:NSManagedObjectContextDidSaveNotification object:nil];
    _observing = NO;
    if (_queueRuns) [_queue stop];
    dispatch_sync(_work, ^{
    });
}

/* A save that changed what the view depends on, by anyone but the view. */
- (void)saved:(NSNotification *)note
{
    NSManagedObjectContext *c = note.object;
    if (c.persistentStoreCoordinator != _store.coordinator || c == _ctx) return;
    NSMutableSet *all = [NSMutableSet set];
    for (NSString *k in @[ NSInsertedObjectsKey, NSUpdatedObjectsKey, NSDeletedObjectsKey ]) [all unionSet:note.userInfo[k] ?: [NSSet set]];
    for (NSManagedObject *o in all) {
        NSString *e = o.entity.name;
        if ([e isEqual:@"Settings"] || [e isEqual:@"Ignore"]) {
            [self viewChanged];
            return;
        }
        if ([e isEqual:@"Alias"]) {
            [self rescanSoon];
            return;
        }
    }
}

- (void)periodic
{
    __block int32_t every = 0;
    __block NSDate *last = nil;
    [self store:^{
        GMSettings *s = [GMSettings inContext:self->_ctx];
        every = s.syncEvery;
        last = s.lastSyncAt;
    }];
    if (every <= 0 || !_session.token || self.busy) return;
    if (last && -last.timeIntervalSinceNow < every * 60.0) return;
    [self syncForce:NO names:NO];
}

// Activities

- (NSManagedObjectID *)begin:(NSString *)kind
{
    __block NSManagedObjectID *aid = nil;
    [self store:^{
        GMActivity *a = [NSEntityDescription insertNewObjectForEntityForName:@"Activity" inManagedObjectContext:self->_ctx];
        a.kind = kind;
        a.state = GMActivityRunning;
        a.startedAt = [NSDate date];
        a.report = @"";
        // The last 50 kept
        NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"Activity"];
        r.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"startedAt" ascending:NO] ];
        NSArray *all = [self->_ctx executeFetchRequest:r error:NULL];
        for (NSUInteger i = 50; i < all.count; i++) [self->_ctx deleteObject:all[i]];
        [self->_ctx save:NULL];
        aid = a.objectID;
    }];
    return aid;
}

- (void)activity:(NSManagedObjectID *)aid line:(NSString *)line
{
    [self say:line];
    [self store:^{
        GMActivity *a = (GMActivity *)[self->_ctx existingObjectWithID:aid error:NULL];
        NSString *report = [a.report stringByAppendingFormat:@"%@\n", line];
        a.report = report.length > GMLogMax ? [report substringFromIndex:report.length - GMLogMax] : report;
        [self->_ctx save:NULL];
    }];
}

- (void)activity:(NSManagedObjectID *)aid stage:(NSString *)stage done:(NSInteger)done of:(NSInteger)total
{
    static GMMillis last;
    GMMillis now = GMNow();
    if (done && done < total && now - last < 500) return;  // twice a second is plenty
    last = now;
    [self store:^{
        GMActivity *a = (GMActivity *)[self->_ctx existingObjectWithID:aid error:NULL];
        a.stage = stage;
        a.done = done;
        a.total = total;
        [self->_ctx save:NULL];
    }];
}

- (void)end:(NSManagedObjectID *)aid ok:(BOOL)ok
{
    [self store:^{
        GMActivity *a = (GMActivity *)[self->_ctx existingObjectWithID:aid error:NULL];
        a.state = ok ? GMActivityDone : GMActivityFailed;
        a.finishedAt = [NSDate date];
        [self->_ctx save:NULL];
    }];
}

// Sign-in

- (NSString *)signInWithAddress:(NSString *)address
{
    return [_session signInWithCode:address cancel:nil];
}

- (void)signOut
{
    [_session signOut];
}

// Syncs and scans

static int GMBusy;

- (BOOL)busy
{
    @synchronized([GMEngine class]) {
        return GMBusy > 0;
    }
}

- (BOOL)claim
{
    @synchronized([GMEngine class]) {
        if (GMBusy) return NO;
        GMBusy++;
        return YES;
    }
}

- (void)unclaim
{
    @synchronized([GMEngine class]) {
        GMBusy--;
    }
}

- (BOOL)syncForce:(BOOL)force names:(BOOL)names
{
    if (![self claim]) return NO;
    NSManagedObjectID *aid = [self begin:@"sync"];
    dispatch_async(_work, ^{
        NSManagedObjectContext *c = [self->_store newContext];
        GMSync *sync = [[GMSync alloc] initWithGOG:self->_gog context:c];
        sync.force = force;
        sync.names = names;
        sync.log = ^(NSString *line) {
            [self activity:aid line:line];
        };
        sync.progress = ^(NSString *stage, NSInteger done, NSInteger total) {
            [self activity:aid stage:stage done:done of:total];
        };
        NSInteger failed = [sync run];
        [self scanNow:aid];
        [self end:aid ok:failed == 0];
        [self unclaim];
        // Then, if asked, everything the views would update or add
        __block BOOL after = NO;
        [self store:^{
            after = [GMSettings inContext:self->_ctx].downloadAfterSync;
        }];
        if (after && failed >= 0) {
            [self downloadView:GMViewUpdates games:@[]];
            [self downloadView:GMViewMissing games:@[]];
        }
    });
    return YES;
}

- (BOOL)scan
{
    if (![self claim]) return NO;
    NSManagedObjectID *aid = [self begin:@"scan"];
    dispatch_async(_work, ^{
        BOOL ok = [self scanNow:aid];
        [self end:aid ok:ok];
        [self unclaim];
    });
    return YES;
}

/* The folder scanned and the view worked out, on the work queue. */
- (BOOL)scanNow:(NSManagedObjectID *)aid
{
    __block BOOL ok = NO;
    __block NSString *said = nil;
    [self activity:aid stage:@"scan" done:0 of:1];
    [self fresh:^(NSManagedObjectContext *c) {
        GMLibraryFolder *f = [c executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Library"] error:NULL].firstObject;
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:c];
        if (!f.root.length) {
            said = @"no installers folder";
            return;
        }
        ok = [GMScan scanFolder:f library:lib];
        [GMView computeForFolder:f library:lib settings:[GMSettings inContext:c]];
        NSError *e = nil;
        if (![c save:&e]) said = [@"could not save the scan: " stringByAppendingString:GMSaveFailure(e)];
        else said = ok ? [NSString stringWithFormat:@"%@: %d to update, %d missing, %d downloaded, %d old", f.root, f.countUpdates, f.countMissing,
                                                    f.countDownloaded, f.countOld]
                       : [NSString stringWithFormat:@"%@ could not be read", f.root];
        // Files outside game folders: the scan reads game folders only
        NSUInteger loose = 0;
        NSArray<GMEntry *> *top = ok ? GMList(f.root) : @[];
        for (GMEntry *e in top) loose += !e.isDirectory && !e.isLink && ![e.name hasPrefix:@"."];
        NSUInteger strays = f.strays.count;
        GMFileID allowed = { (uint64_t)f.rootVolume, (uint64_t)f.rootIndex, f.rootVolume >= 0 && f.rootIndex >= 0 };
        if (ok && f.writable && allowed.ok && !GMSameFileID(GMFileIDOf(f.root), allowed)) {
            said = [said stringByAppendingString:@"\nthe folder is not the one changes were allowed on (another was mounted there): nothing in it "
                                                 @"will be changed until you allow changes again (Preferences: off, then on)"];
        }
        if (ok && !top.count) {
            said = [said stringByAppendingFormat:@"\n%@ is empty: if your installers are on a share, it isn't mounted there (or was mounted "
                                                 @"after the server started: restart it)",
                                                 f.root];
        }
        if (loose || strays) {
            said = [said stringByAppendingFormat:@"\n%lu file%@ loose at the top and %lu folder%@ named after no game: Library → Reorganize "
                                                 @"Library… moves their installers into game folders",
                                                 (unsigned long)loose, loose == 1 ? @" is" : @"s are", (unsigned long)strays, strays == 1 ? @" is" : @"s are"];
        }
    }];
    [self activity:aid line:said];
    return ok;
}

- (void)rescanSoon
{
    [self rescanIn:500];
}

/* A placed download's folder scan: soon once the queue is done; while it
   still works, after four times the last scan's time (5 to 60 s), so a
   long queue doesn't scan the whole folder for each item it places. */
- (void)rescanAfterPlacing
{
    [self rescanIn:_queue.working ? MIN(MAX(4 * _lastScanMS, 5000), GMMinute) : 500];
}

/* The folder scanned again in ms, or sooner if one is already due sooner. */
- (void)rescanIn:(GMMillis)ms
{
    dispatch_async(_viewQ, ^{
        GMMillis due = GMNow() + ms;
        if (self->_scanAt && self->_scanAt <= due) return;
        self->_scanAt = due;
        self->_viewDue = YES;
        uint64_t gen = ++self->_scanGen;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)ms * NSEC_PER_MSEC), self->_viewQ, ^{
            if (gen != self->_scanGen) return;  // one due sooner took its place
            self->_scanAt = 0;
            dispatch_async(self->_work, ^{
                GMMillis began = GMNow();
                [self fresh:^(NSManagedObjectContext *c) {
                    GMLibraryFolder *f = [c executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Library"] error:NULL].firstObject;
                    GMLibrary *lib = [[GMLibrary alloc] initWithContext:c];
                    if (!f.root.length) return;
                    [GMScan scanFolder:f library:lib];
                    [GMView computeForFolder:f library:lib settings:[GMSettings inContext:c]];
                    [c save:NULL];
                }];
                self->_lastScanMS = GMNow() - began;
            });
            self->_viewDue = NO;  // queued on _work, which waitIdle waits for
        });
    });
}

- (void)viewChanged
{
    dispatch_async(_viewQ, ^{
        if (self->_viewDue) return;
        self->_viewDue = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), self->_work, ^{
            self->_viewDue = NO;
            [self fresh:^(NSManagedObjectContext *c) {
                GMLibraryFolder *f = [c executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Library"] error:NULL].firstObject;
                if (!f) return;
                [GMView computeForFolder:f library:[[GMLibrary alloc] initWithContext:c] settings:[GMSettings inContext:c]];
                [c save:NULL];
            }];
        });
    });
}

// Downloads

- (GMAddSum *)downloadView:(GMViewKind)view games:(NSArray<NSNumber *> *)games
{
    NSMutableArray *sets = [NSMutableArray array];
    [self store:^{
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:self->_ctx];
        NSSet *only = games.count ? [NSSet setWithArray:games] : nil;
        for (GMGame *g in [GMView gamesInView:view search:nil library:lib]) {
            if (only && ![only containsObject:@(g.gogID)]) continue;
            for (GMFileSet *s in g.orderedSets) {
                BOOL want = view == GMViewUpdates ? GMCategoryUpdating(s.category) : view == GMViewMissing ? s.category == GMCategoryNew : NO;
                if (want) [sets addObject:s.objectID];
            }
        }
    }];
    return [_queue addSets:sets anyFile:NO adopt:NO];
}

- (NSArray<NSManagedObjectID *> *)objectsOf:(NSString *)entity ids:(NSArray<NSString *> *)ids
{
    __block NSArray *found = @[];
    [self store:^{
        NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:entity];
        r.predicate = [NSPredicate predicateWithFormat:@"id IN %@", ids];
        found = [[self->_ctx executeFetchRequest:r error:NULL] valueForKey:@"objectID"] ?: @[];
    }];
    return found;
}

- (GMAddSum *)downloadSets:(NSArray<NSString *> *)setIDs anyFile:(BOOL)anyFile adopt:(BOOL)adopt
{
    return [_queue addSets:[self objectsOf:@"FileSet" ids:setIDs] anyFile:anyFile adopt:adopt];
}

- (void)verifyFiles:(NSArray<NSString *> *)fileIDs
{
    for (NSManagedObjectID *f in [self objectsOf:@"GameFile" ids:fileIDs]) [_queue verifyFile:f];
}

// The folder

- (NSString *)allowChanges:(BOOL)allow
{
    __block NSString *why = nil;
    [self store:^{
        GMLibraryFolder *f = [self->_ctx executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Library"] error:NULL].firstObject;
        if (!f.root.length) {
            why = @"no installers folder";
            return;
        }
        if (allow) {
            GMEntry *e = GMStat(f.root);
            if (!e.isDirectory || e.isLink) {
                why = [f.root stringByAppendingString:@" is not a folder"];
                return;
            }
            GMFileID rid = GMFileIDOf(f.root);
            GMSafeFS *probe = [[GMSafeFS alloc] initWithRoot:f.root rootID:rid writable:YES allow:nil dataFolder:self->_dataFolder];
            if (!probe.writable) {
                why = [NSString stringWithFormat:@"won't change %@, since %@", f.root, probe.readOnlyReason];
                return;
            }
            f.rootVolume = (int64_t)rid.volume;
            f.rootIndex = (int64_t)rid.index;
        }
        f.writable = allow;
        [self->_ctx save:NULL];
    }];
    return why;
}

- (NSString *)confirmFolder:(NSString *)folder game:(int64_t)gogID
{
    __block NSString *why = nil;
    [self store:^{
        GMLibraryFolder *f = [self->_ctx executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Library"] error:NULL].firstObject;
        GMGame *g = [[[GMLibrary alloc] initWithContext:self->_ctx] gameWithID:gogID];
        if (!f || !g) {
            why = @"no such game";
            return;
        }
        if (!GMSafeName(folder) || !GMStat([f.root stringByAppendingPathComponent:folder]).isDirectory) {
            why = [folder stringByAppendingString:@" is not a folder of the library"];
            return;
        }
        for (GMAlias *a in f.aliases) {
            if (GMEqualFold(a.folder, folder)) [self->_ctx deleteObject:a];
        }
        GMAlias *a = [NSEntityDescription insertNewObjectForEntityForName:@"Alias" inManagedObjectContext:self->_ctx];
        a.folder = folder;
        a.game = g;
        a.library = f;
        [self->_ctx save:NULL];
    }];
    if (!why) [self rescanSoon];
    return why;
}

- (NSString *)forgetFolder:(NSString *)folder
{
    __block BOOL found = NO;
    [self store:^{
        GMLibraryFolder *f = [self->_ctx executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Library"] error:NULL].firstObject;
        for (GMAlias *a in [f.aliases copy]) {
            if (GMEqualFold(a.folder, folder)) {
                [self->_ctx deleteObject:a];
                found = YES;
            }
        }
        [self->_ctx save:NULL];
    }];
    if (found) [self rescanSoon];
    return found ? nil : @"not a confirmed folder";
}

- (NSArray<GMRecycleFile *> *)recyclePaths:(NSArray<NSString *> *)paths delete:(BOOL)del onlyCopy:(BOOL)onlyCopy run:(BOOL)run error:(NSString **)error
{
    if (![self claim]) {
        if (error) *error = @"a sync or scan is running";
        return nil;
    }
    NSManagedObjectID *aid = [self begin:del ? @"delete" : @"recycle"];
    GMRecycle *r = [[GMRecycle alloc] initWithStore:_store gog:_gog dataFolder:_dataFolder];
    r.log = ^(NSString *line) {
        [self activity:aid line:line];
    };
    NSString *why = nil;
    NSArray *plan = [r recyclePaths:paths delete:del onlyCopy:onlyCopy run:run error:&why];
    if (why) [self activity:aid line:why];
    [self end:aid ok:plan != nil];
    [self unclaim];
    if (error) *error = why;
    return plan;
}

- (NSArray<GMSortFile *> *)reorganizeRun:(BOOL)run error:(NSString **)error
{
    if (![self claim]) {
        if (error) *error = @"a sync or scan is running";
        return nil;
    }
    NSManagedObjectID *aid = [self begin:@"reorganize"];
    GMSort *sort = [[GMSort alloc] initWithStore:_store dataFolder:_dataFolder];
    sort.log = ^(NSString *line) {
        [self activity:aid line:line];
    };
    NSString *why = nil;
    NSArray *plan = [sort sortRun:run error:&why];
    if (why) [self activity:aid line:why];
    [self end:aid ok:plan != nil];
    [self unclaim];
    if (run && plan) [self viewChanged];
    if (error) *error = why;
    return plan;
}

- (void)ignore:(NSString *)key on:(BOOL)on
{
    [self store:^{
        NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"Ignore"];
        r.predicate = [NSPredicate predicateWithFormat:@"key == %@", key];
        NSArray *have = [self->_ctx executeFetchRequest:r error:NULL];
        if (on && !have.count) {
            GMIgnore *i = [NSEntityDescription insertNewObjectForEntityForName:@"Ignore" inManagedObjectContext:self->_ctx];
            i.key = key;
        } else if (!on) {
            for (GMIgnore *i in have) [self->_ctx deleteObject:i];
        }
        [self->_ctx save:NULL];
    }];
    [self viewChanged];
}

- (BOOL)waitIdle:(NSTimeInterval)timeout
{
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (self.busy || _viewDue) {
        if ([until timeIntervalSinceNow] < 0) return NO;
        [NSThread sleepForTimeInterval:0.1];
    }
    if (_queueRuns && ![_queue waitIdle:[until timeIntervalSinceNow]]) return NO;
    // A rescan a finished download asked for
    for (int i = 0; i < 20 && _viewDue; i++) [NSThread sleepForTimeInterval:0.1];
    dispatch_sync(_work, ^{
    });
    return YES;
}

@end
