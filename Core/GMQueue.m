// This is free and unencumbered software released into the public domain.

#import "GMBase.h"
#import "GMQueue.h"
#import "GMLibrary.h"
#import "GMScan.h"
#import "GMSync.h"
#import "GMView.h"

enum : int64_t {
    GMNetFails = 5,                  // network failures in a row before a hold
    GMNetProbe = 2 * GMMinute,       // between probes while held
    GMGalaxyPoll = 10 * 1000,        // between looks while Galaxy holds an item
    GMXferMax = 6,
};

typedef NS_ENUM(NSInteger, GMJobKind) {
    GMJobFetch, GMJobReadBack, GMJobDiscard, GMJobCheck, GMJobAdopt, GMJobFinalize, GMJobReconcile, GMJobVerify,
};

@implementation GMAddSum

- (NSString *)summary
{
    NSMutableArray *parts = [NSMutableArray array];
    if (_items) [parts addObject:[NSString stringWithFormat:@"%ld queued (%ld file%@, %@)", (long)_items, (long)_files, _files == 1 ? @"" : @"s", GMHumanBytes(_bytes)]];
    if (_checks) [parts addObject:[NSString stringWithFormat:@"%ld present to check first", (long)_checks]];
    if (_queued) [parts addObject:[NSString stringWithFormat:@"%ld already queued", (long)_queued]];
    if (_resumed) [parts addObject:[NSString stringWithFormat:@"%ld resumed", (long)_resumed]];
    if (_blocked) [parts addObject:[NSString stringWithFormat:@"%ld blocked", (long)_blocked]];
    if (_galaxy) [parts addObject:[NSString stringWithFormat:@"%ld left to Galaxy", (long)_galaxy]];
    if (_unresolved) [parts addObject:[NSString stringWithFormat:@"%ld not resolved yet (sync first)", (long)_unresolved]];
    if (_guessed) [parts addObject:[NSString stringWithFormat:@"%ld wait for a folder to be confirmed as its game's", (long)_guessed]];
    if (_outside) [parts addObject:[NSString stringWithFormat:@"%ld outside the folders changes are allowed in", (long)_outside]];
    if (_removing) [parts addObject:[NSString stringWithFormat:@"%ld still being removed", (long)_removing]];
    if (_notGalaxy) [parts addObject:[NSString stringWithFormat:@"%ld have no partial of Galaxy's", (long)_notGalaxy]];
    return parts.count ? [parts componentsJoinedByString:@"; "] : @"nothing to download";
}

@end

/* A running job, by the object it works on. */
@interface GMRunning : NSObject
@property (nonatomic) GMJobKind kind;
@property (nonatomic, strong) GMCancel *cancel;
@end

@implementation GMRunning
@end

/* The queue indexed once for a batch of sets being added (it grows as
   they are): the items of each game's set, and the unfinished items of
   each folder, case-folded, each in item order. Looking through the whole
   queue for every set made a large batch quadratic. */
@interface GMQueueIndex : NSObject
- (instancetype)initWithItems:(NSArray<GMQueueItem *> *)items;
- (NSArray<GMQueueItem *> *)itemsOfGame:(int64_t)gameID set:(NSString *)key;
- (NSArray<GMQueueItem *> *)unfinishedIn:(NSString *)folder;
- (void)add:(GMQueueItem *)it;
@end

@implementation GMQueueIndex {
    NSMutableDictionary<NSString *, NSMutableArray<GMQueueItem *> *> *_bySet, *_byFolder;
}

- (instancetype)initWithItems:(NSArray<GMQueueItem *> *)items
{
    if ((self = [super init])) {
        _bySet = [NSMutableDictionary dictionary];
        _byFolder = [NSMutableDictionary dictionary];
        for (GMQueueItem *it in items) [self add:it];
    }
    return self;
}

static NSString *GMSetIndexKey(int64_t gameID, NSString *key)
{
    return [NSString stringWithFormat:@"%lld|%@", (long long)gameID, key ?: @""];
}

- (NSArray<GMQueueItem *> *)itemsOfGame:(int64_t)gameID set:(NSString *)key
{
    return _bySet[GMSetIndexKey(gameID, key)] ?: @[];
}

- (NSArray<GMQueueItem *> *)unfinishedIn:(NSString *)folder
{
    return _byFolder[GMFold(folder ?: @"")] ?: @[];
}

- (void)add:(GMQueueItem *)it
{
    NSString *k = GMSetIndexKey(it.gameID, it.setKey);
    if (!_bySet[k]) _bySet[k] = [NSMutableArray array];
    [_bySet[k] addObject:it];
    if (it.state == GMItemDone) return;
    NSString *f = GMFold(it.folder ?: @"");
    if (!_byFolder[f]) _byFolder[f] = [NSMutableArray array];
    [_byFolder[f] addObject:it];
}

@end

@implementation GMQueue {
    GMStore *_store;
    GMGOG *_gog;
    NSString *_dataFolder;
    dispatch_queue_t _q;
    dispatch_source_t _timer;
    NSManagedObjectContext *_ctx;
    GMSafeFS *_fs;
    NSString *_fsKey;
    NSMutableDictionary<NSManagedObjectID *, GMRunning *> *_jobs;  // on _q
    NSMutableDictionary<NSManagedObjectID *, NSArray<NSNumber *> *> *_progress;  // any thread, synchronized
    int64_t _netFails;
    GMMillis _netUntil;
    BOOL _paused, _stopping;
}

- (instancetype)initWithStore:(GMStore *)store gog:(GMGOG *)gog dataFolder:(NSString *)dataFolder
{
    if ((self = [super init])) {
        _store = store;
        _gog = gog;
        _dataFolder = [dataFolder copy];
        _q = dispatch_queue_create("gogmanager.queue", DISPATCH_QUEUE_SERIAL);
        _ctx = [store newContext];
        _jobs = [NSMutableDictionary dictionary];
        _progress = [NSMutableDictionary dictionary];
    }
    return self;
}

- (BOOL)paused
{
    return _paused;
}

// The store, from the coordinator's queue

- (void)store:(void (^)(void))block
{
    [_ctx performBlockAndWait:block];
}

- (void)save
{
    [self store:^{
        NSError *e = nil;
        if (self->_ctx.hasChanges && ![self->_ctx save:&e]) NSLog(@"queue: could not save: %@", e.localizedDescription);
    }];
}

- (NSArray<GMQueueItem *> *)items
{
    NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"QueueItem"];
    r.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"itemID" ascending:YES] ];
    return [_ctx executeFetchRequest:r error:NULL] ?: @[];
}

/* QueueItem.shares: item ids, comma-separated. */
static NSString *GMJoinShares(NSArray<NSNumber *> *ids)
{
    return ids.count ? [ids componentsJoinedByString:@","] : nil;
}

static NSSet<NSNumber *> *GMSplitShares(NSString *shares)
{
    NSMutableSet *ids = [NSMutableSet set];
    for (NSString *s in [shares ?: @"" componentsSeparatedByString:@","]) {
        long long n = s.longLongValue;
        if (n > 0) [ids addObject:@(n)];
    }
    return ids;
}

static NSArray<GMDownload *> *GMMembers(GMQueueItem *it)
{
    return [it.members.allObjects sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"member" ascending:YES] ]];
}

- (GMLibraryFolder *)folder
{
    NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"Library"];
    return [_ctx executeFetchRequest:r error:NULL].firstObject;
}

/* The installers folder's guarded changes, made anew when what may
   change there changed. */
- (GMSafeFS *)fs
{
    GMLibraryFolder *f = [self folder];
    if (!f.root.length) return nil;
    NSString *key = [NSString stringWithFormat:@"%@|%d|%lld|%lld|%d|%@", f.root, f.writable, (long long)f.rootVolume, (long long)f.rootIndex, f.limited, f.allow ?: @""];
    if (![key isEqual:_fsKey]) {
        NSMutableArray *allow = nil;
        if (f.limited) {
            allow = [NSMutableArray array];
            for (NSString *a in [f.allow ?: @"" componentsSeparatedByString:@"\n"]) {
                if (a.length) [allow addObject:a];
            }
        }
        GMFileID rid = { (uint64_t)f.rootVolume, (uint64_t)f.rootIndex, f.rootVolume >= 0 && f.rootIndex >= 0 };
        _fs = [[GMSafeFS alloc] initWithRoot:f.root rootID:rid writable:f.writable allow:allow dataFolder:_dataFolder];
        _fsKey = key;
        // The game folders its unfinished items may make (decided when they
        // were queued), and the folders they made, removable once empty
        for (GMQueueItem *it in [self items]) {
            if (it.state != GMItemDone) [_fs allowNewFolder:it.folder];
            for (GMDownload *d in it.members) {
                for (NSString *dir in [GMRecord recordWithJSON:d.record].dirs) [_fs rememberCreated:dir];
            }
        }
    }
    return _fs;
}

- (GMJobItem *)jobItemOf:(GMQueueItem *)it
{
    GMJobItem *j = [[GMJobItem alloc] init];
    j.itemID = it.itemID;
    j.gameID = it.gameID;
    j.folder = it.folder;
    j.slug = it.slug;
    j.planned = it.planned;
    j.plan = it.plan;
    NSMutableArray *ms = [NSMutableArray array];
    for (GMDownload *d in GMMembers(it)) {
        GMJobMember *m = [[GMJobMember alloc] init];
        m.state = d.state;
        m.check = d.check;
        m.adopt = d.adopt;
        m.note = d.note;
        m.kept = d.kept;
        m.record = [GMRecord recordWithJSON:d.record] ?: [[GMRecord alloc] init];
        [ms addObject:m];
    }
    j.members = ms;
    return j;
}

/* Identities in the folder's !Temp the queue owns, for Galaxy's gate. */
- (NSSet *)ownedIn:(NSString *)folder starting:(GMDownload *)starting
{
    NSMutableSet *owned = [NSMutableSet set];
    for (GMQueueItem *it in [self items]) {
        if (!GMEqualFold(it.folder, folder)) continue;
        for (GMDownload *d in it.members) {
            GMRecord *r = [GMRecord recordWithJSON:d.record];
            if (r.adopted || d.adopt) continue;  // Galaxy's too: they keep the folder held
            if (_jobs[d.objectID] || d == starting) [owned addObject:[@"n:" stringByAppendingString:GMFold([NSString stringWithFormat:@"%@/%@", it.slug, r.file])]];
            if (r.part.ok) [owned addObject:GMFileIDString(r.part)];
            if (r.statefile.ok) [owned addObject:GMFileIDString(r.statefile)];
            if (r.staged.ok) [owned addObject:GMFileIDString(r.staged)];
        }
    }
    return owned;
}

- (GMChecksum *)checksumOf:(NSString *)md5
{
    if (!GMIsHex32(md5)) return nil;
    __block NSString *xml = nil;
    [self store:^{
        NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"Checksum"];
        r.predicate = [NSPredicate predicateWithFormat:@"md5 ==[c] %@", md5];
        xml = ((GMChecksumRecord *)[self->_ctx executeFetchRequest:r error:NULL].firstObject).xml;
    }];
    GMChecksum *c = [GMChecksum checksumWithXML:[xml dataUsingEncoding:NSUTF8StringEncoding]];
    return c.valid && GMEqualFold(c.md5, md5) ? c : nil;
}

- (void)keepXML:(NSData *)xml md5:(NSString *)md5
{
    [self store:^{
        NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"Checksum"];
        r.predicate = [NSPredicate predicateWithFormat:@"md5 == %@", md5];
        if ([self->_ctx countForFetchRequest:r error:NULL] > 0) return;
        GMChecksumRecord *c = [NSEntityDescription insertNewObjectForEntityForName:@"Checksum" inManagedObjectContext:self->_ctx];
        c.md5 = md5;
        c.xml = [[NSString alloc] initWithData:xml encoding:NSUTF8StringEncoding] ?: @"";
        [self->_ctx save:NULL];
    }];
}

/* A member's record, saved durably: from a job's thread. */
- (BOOL)saveRecord:(GMRecord *)record of:(NSManagedObjectID *)member
{
    NSString *json = record.JSON;
    __block BOOL ok = NO;
    [self store:^{
        GMDownload *d = (GMDownload *)[self->_ctx existingObjectWithID:member error:NULL];
        if (!d) return;
        d.record = json;
        NSError *e = nil;
        ok = [self->_ctx save:&e];
    }];
    return ok;
}

// Starting

- (void)start
{
    dispatch_sync(_q, ^{
        [self store:^{
            // Left active by an unclean exit: reconciled with the disk first
            for (GMQueueItem *it in [self items]) {
                if (it.state == GMItemActive || it.state == GMItemStaged || it.state == GMItemFinalizing || it.state == GMItemChecking) {
                    it.reconcile = YES;
                }
                for (GMDownload *d in it.members) {
                    d.bytesDone = 0;
                    d.rate = 0;
                }
            }
            [self->_ctx save:NULL];
        }];
        self->_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self->_q);
        dispatch_source_set_timer(self->_timer, dispatch_time(DISPATCH_TIME_NOW, 0), NSEC_PER_SEC, NSEC_PER_SEC / 10);
        dispatch_source_set_event_handler(self->_timer, ^{
            [self pump];
        });
        dispatch_resume(self->_timer);
    });
}

- (void)stop
{
    dispatch_sync(_q, ^{
        self->_stopping = YES;
        if (self->_timer) dispatch_source_cancel(self->_timer);
        self->_timer = nil;
        for (GMRunning *r in self->_jobs.allValues) [r.cancel stop];
    });
    for (int i = 0; i < 600; i++) {
        __block NSUInteger n = 0;
        dispatch_sync(_q, ^{
            n = self->_jobs.count;
        });
        if (!n) break;
        [NSThread sleepForTimeInterval:0.05];
    }
}

/* A job on its own thread; its outcome applied on the coordinator's. */
- (void)run:(GMJobKind)kind on:(NSManagedObjectID *)target cancel:(GMCancel *)cancel work:(void (^)(GMCancel *cancel))work apply:(void (^)(void))apply
{
    GMRunning *r = [[GMRunning alloc] init];
    r.kind = kind;
    r.cancel = cancel;
    _jobs[target] = r;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            work(r.cancel);
        }
        dispatch_async(self->_q, ^{
            [self->_jobs removeObjectForKey:target];
            @synchronized(self->_progress) {
                [self->_progress removeObjectForKey:target];
            }
            __block BOOL working = self->_jobs.count > 0;
            [self store:^{
                apply();
                [self->_ctx save:NULL];
                for (GMQueueItem *it in working ? @[] : [self items]) {
                    GMItemState s = it.state;
                    working |= !it.paused && (s == GMItemQueued || s == GMItemChecking || s == GMItemActive || s == GMItemStaged || s == GMItemFinalizing);
                }
            }];
            self->_working = working && !self->_paused;
            if (self.changed) self.changed(kind == GMJobFinalize);
            [self pump];
        });
    });
}

- (BOOL)memberJobs:(GMQueueItem *)it
{
    for (GMDownload *d in it.members) {
        if (_jobs[d.objectID]) return YES;
    }
    return NO;
}

- (BOOL)shared:(GMQueueItem *)it
{
    for (GMQueueItem *o in [self items]) {
        if (o != it && o.state != GMItemDone && GMEqualFold(o.folder, it.folder)) return YES;
    }
    return NO;
}

- (GMTransfer *)transferOf:(GMDownload *)d item:(GMQueueItem *)it cancel:(GMCancel *)cancel
{
    GMRecord *rec = [GMRecord recordWithJSON:d.record] ?: [[GMRecord alloc] init];
    GMTransfer *t = [[GMTransfer alloc] initWithRecord:rec gog:_gog fs:[self fs] folder:it.folder slug:it.slug owned:[self ownedIn:it.folder starting:d] cancel:cancel];
    NSManagedObjectID *member = d.objectID;
    __weak GMQueue *weak = self;
    t.save = ^BOOL(GMRecord *r) {
        return [weak saveRecord:r of:member];
    };
    t.keepXML = ^(NSData *xml, NSString *md5) {
        [weak keepXML:xml md5:md5];
    };
    t.checksumOf = ^GMChecksum *(NSString *md5) {
        return [weak checksumOf:md5];
    };
    t.progress = ^(int64_t done, int64_t total) {
        GMQueue *me = weak;
        if (!me) return;
        @synchronized(me->_progress) {
            me->_progress[member] = @[ @(done), @(total), @(GMNow()) ];
        }
    };
    t.rate = _rate;
    return t;
}

- (void)startMember:(GMDownload *)d of:(GMQueueItem *)it kind:(GMJobKind)kind
{
    // Built here, on the coordinator's queue: the job only runs it
    NSManagedObjectID *itemID = it.objectID, *memberID = d.objectID;
    GMCancel *cancel = [[GMCancel alloc] init];
    GMTransfer *t = [self transferOf:d item:it cancel:cancel];
    __block GMOutcome out = GMOutFailed;
    [self run:kind
           on:memberID
       cancel:cancel
         work:^(GMCancel *c) {
             out = kind == GMJobFetch ? [t fetch] : kind == GMJobReadBack ? [t readBack] : [t discardKeepingDirs:NO];
         }
        apply:^{
            GMQueueItem *item = (GMQueueItem *)[self->_ctx existingObjectWithID:itemID error:NULL];
            GMDownload *m = (GMDownload *)[self->_ctx existingObjectWithID:memberID error:NULL];
            if (!item || !m) return;
            m.record = t.record.JSON;
            m.bytesDone = 0;
            m.rate = 0;
            BOOL stopped = cancel.stopped;
            if (kind == GMJobFetch) {
                if (out != GMOutDownloaded) m.kept = t.done;
                [self fetched:item member:m outcome:out transfer:t stopped:stopped];
            } else if (kind == GMJobReadBack) {
                [self readBack:item member:m outcome:out transfer:t stopped:stopped];
            } else {
                [self discarded:item member:m outcome:out transfer:t stopped:stopped];
            }
        }];
}

// Applying outcomes

- (void)block:(GMQueueItem *)it why:(NSString *)why
{
    it.state = GMItemBlocked;
    it.why = why.length ? why : @"needs you";
}

- (void)hold:(GMQueueItem *)it until:(GMMillis)until why:(NSString *)why
{
    if (it.state != GMItemHeld) it.unheld = it.state;
    it.state = GMItemHeld;
    it.heldUntil = [NSDate dateWithTimeIntervalSince1970:until / 1000.0];
    it.why = why;
}

- (void)fail:(GMDownload *)m why:(NSString *)why
{
    m.state = GMMemberFailed;
    m.note = why.length ? why : @"failed";
}

/* After a network hold begins, the members it failed may try again. */
- (void)netReset
{
    for (GMQueueItem *it in [self items]) {
        BOOL any = NO;
        for (GMDownload *m in it.members) {
            if (m.netFailed && m.state == GMMemberFailed) {
                m.state = GMMemberTodo;
                m.netFailed = NO;
                m.note = nil;
                GMRecord *r = [GMRecord recordWithJSON:m.record];
                r.tries = 0;
                m.record = r.JSON;
                any = YES;
            }
        }
        if (any && it.state == GMItemFailed) {
            it.state = GMItemQueued;
            it.why = nil;
        }
    }
}

- (void)fetched:(GMQueueItem *)it member:(GMDownload *)m outcome:(GMOutcome)out transfer:(GMTransfer *)t stopped:(BOOL)stopped
{
    if (stopped && out == GMOutFailed) return;  // paused, removed or quitting: as it was
    switch (out) {
    case GMOutDownloaded:
        m.state = GMMemberDownloaded;
        m.note = nil;
        _netFails = 0;
        break;
    case GMOutReissued:
        m.state = GMMemberTodo;
        m.kept = 0;
        m.discard = YES;
        m.note = @"GOG changed this file: fetching the new one";
        _netFails = 0;  // GOG answered: the network is there
        break;
    case GMOutGone:
        [self fail:m why:t.error];
        _netFails = 0;
        break;
    case GMOutHeld:
        [self hold:it until:t.record.heldUntil why:t.error];
        _netFails = 0;
        break;
    case GMOutBlocked: [self block:it why:t.error]; break;
    case GMOutGalaxy: [self hold:it until:GMNow() + GMGalaxyPoll why:t.error]; break;
    case GMOutPresent: it.reconcile = YES; break;
    case GMOutSpace: [self block:it why:t.error ?: @"not enough free space"]; break;
    default:
        if (t.netFailed) {
            _netFails++;
            m.netFailed = YES;
        }
        [self fail:m why:t.error];
        if (_netFails >= GMNetFails) {
            _netUntil = GMNow() + GMNetProbe;
            [self netReset];
        }
    }
}

- (void)readBack:(GMQueueItem *)it member:(GMDownload *)m outcome:(GMOutcome)out transfer:(GMTransfer *)t stopped:(BOOL)stopped
{
    if (stopped && out == GMOutFailed) return;
    switch (out) {
    case GMOutStaged:
        m.state = GMMemberStaged;
        m.note = nil;
        break;
    case GMOutBadChunks:
        m.state = GMMemberTodo;
        m.note = [NSString stringWithFormat:@"%ld chunk%@ failed the read-back check: fetched again", (long)t.badChunks, t.badChunks == 1 ? @"" : @"s"];
        break;
    case GMOutBlocked: [self block:it why:t.error]; break;
    case GMOutGalaxy: [self hold:it until:GMNow() + GMGalaxyPoll why:t.error]; break;
    case GMOutPresent: it.reconcile = YES; break;
    default: [self fail:m why:t.error];
    }
}

- (void)discarded:(GMQueueItem *)it member:(GMDownload *)m outcome:(GMOutcome)out transfer:(GMTransfer *)t stopped:(BOOL)stopped
{
    m.discard = NO;
    if (out == GMOutDiscarded) {
        m.kept = 0;
        // A finished part whose files went is to fetch again
        if (m.state == GMMemberDownloaded || m.state == GMMemberStaged) m.state = GMMemberTodo;
        return;
    }
    if (stopped) {
        m.discard = YES;
        return;
    }
    if (out == GMOutGalaxy) {
        m.discard = YES;
        [self hold:it until:GMNow() + GMGalaxyPoll why:t.error];
        return;
    }
    // Never fetched over what was to go: it waits on the user, and a retry
    // discards first. A removal that failed is called off.
    m.discard = YES;
    it.removing = NO;
    [self block:it why:[@"could not remove its partial: " stringByAppendingString:t.error ?: @"failed"]];
}

/* The job's members back into the item's. */
- (void)take:(GMJobItem *)j into:(GMQueueItem *)it only:(BOOL (^)(GMJobMember *was, GMDownload *m))only
{
    NSArray<GMDownload *> *members = GMMembers(it);
    for (NSUInteger k = 0; k < members.count && k < j.members.count; k++) {
        GMDownload *m = members[k];
        GMJobMember *g = j.members[k];
        if (only && !only(g, m)) continue;
        m.state = g.state;
        m.check = g.check;
        m.adopt = g.adopt;
        m.note = g.note;
        m.kept = g.kept;
        m.record = g.record.JSON;
    }
}

- (void)startItem:(GMQueueItem *)it kind:(GMJobKind)kind
{
    NSManagedObjectID *itemID = it.objectID;
    GMJobItem *j = [self jobItemOf:it];
    NSArray<NSManagedObjectID *> *memberIDs = [GMMembers(it) valueForKey:@"objectID"];
    // What was to check or adopt, before the job clears it
    NSArray<NSNumber *> *checking = [j.members valueForKey:@"check"], *adopting = [j.members valueForKey:@"adopt"];
    BOOL rmdirs = ![self shared:it];
    GMCancel *cancel = [[GMCancel alloc] init];
    GMFinalize *f = [[GMFinalize alloc] initWithGOG:_gog fs:[self fs] owned:[self ownedIn:it.folder starting:nil] cancel:cancel];
    __weak GMQueue *weak = self;
    f.checksumOf = ^GMChecksum *(NSString *md5) {
        return [weak checksumOf:md5];
    };
    f.keepXML = ^(NSData *xml, NSString *md5) {
        [weak keepXML:xml md5:md5];
    };
    f.saveRecord = ^BOOL(GMRecord *r) {
        NSUInteger k = (NSUInteger)r.member;
        return k < memberIDs.count && [weak saveRecord:r of:memberIDs[k]];
    };
    f.savePlan = ^BOOL(NSString *plan) {
        GMQueue *me = weak;
        __block BOOL ok = NO;
        [me store:^{
            GMQueueItem *item = (GMQueueItem *)[me->_ctx existingObjectWithID:itemID error:NULL];
            item.plan = plan;
            item.planned = YES;
            ok = [me->_ctx save:NULL];
        }];
        return ok;
    };
    __block GMItemOutcome out = GMItemOutFailed;
    __block BOOL stopped = NO;
    [self run:kind
           on:itemID
       cancel:cancel
         work:^(GMCancel *c) {
             out = kind == GMJobCheck ? [f check:j] : kind == GMJobAdopt ? [f adopt:j look:NO] : kind == GMJobFinalize ? [f finalize:j removeFolders:rmdirs] : [f reconcile:j];
             stopped = c.stopped;
         }
        apply:^{
            GMQueueItem *item = (GMQueueItem *)[self->_ctx existingObjectWithID:itemID error:NULL];
            if (!item) return;
            if (kind == GMJobCheck) {
                if (stopped) return;
                if (out != GMItemOutChecked) {
                    item.state = GMItemFailed;
                    item.why = f.error ?: @"the check failed";
                    return;
                }
                [self take:j into:item only:^BOOL(GMJobMember *g, GMDownload *m) {
                    return [checking[[GMMembers(item) indexOfObject:m]] boolValue];
                }];
                item.state = GMItemQueued;
            } else if (kind == GMJobAdopt) {
                if (stopped) return;
                if (out == GMItemOutGalaxy) {
                    [self hold:item until:GMNow() + GMGalaxyPoll why:f.error];
                } else if (out != GMItemOutAdopted) {
                    [self block:item why:f.error ?: @"could not take over Galaxy's partial"];
                } else {
                    [self take:j into:item only:^BOOL(GMJobMember *g, GMDownload *m) {
                        return [adopting[[GMMembers(item) indexOfObject:m]] boolValue];
                    }];
                    item.state = GMItemQueued;
                }
            } else if (kind == GMJobFinalize) {
                [self finalized:item job:j outcome:out finalize:f];
            } else {
                // Stopped, or held: the reconcile runs again (its flag stays)
                if (stopped) return;
                if (out == GMItemOutGalaxy || out == GMItemOutHeld) {
                    [self hold:item until:GMNow() + (out == GMItemOutGalaxy ? GMGalaxyPoll : GMNetProbe) why:f.error];
                    return;
                }
                item.reconcile = NO;
                if (out == GMItemOutReconciled) {
                    [self take:j into:item only:nil];
                    item.planned |= j.planned;
                }
                if (item.state == GMItemActive || item.state == GMItemStaged || item.state == GMItemFinalizing || item.state == GMItemChecking) {
                    item.state = item.planned ? GMItemStaged : GMItemQueued;
                }
            }
        }];
}

- (void)finalized:(GMQueueItem *)it job:(GMJobItem *)j outcome:(GMItemOutcome)out finalize:(GMFinalize *)f
{
    it.planned = j.planned;
    it.plan = j.plan;
    switch (out) {
    case GMItemOutGalaxy: [self hold:it until:GMNow() + GMGalaxyPoll why:f.error]; break;
    case GMItemOutHeld: [self hold:it until:GMNow() + GMNetProbe why:f.error]; break;
    case GMItemOutDone: {
        // Blocked while placing (an item it left files to was removed):
        // placed, and still blocked, so it is added again
        if (it.state != GMItemBlocked) {
            it.state = GMItemDone;
            it.why = nil;
        }
        [self take:j into:it only:nil];
        // What came is verified: its MD5 recorded for the view
        for (NSDictionary *v in f.verified) {
            NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"GameFile"];
            r.predicate = [NSPredicate predicateWithFormat:@"manualURL == %@", v[@"file"]];
            for (GMGameFile *gf in [_ctx executeFetchRequest:r error:NULL]) {
                gf.verifiedMD5 = v[@"md5"];
                gf.verifiedSize = [v[@"size"] longLongValue];
                gf.verifiedModified = [NSDate dateWithTimeIntervalSince1970:[v[@"mtime"] longLongValue] / 1000.0];
                gf.verifiedAt = [NSDate date];
            }
        }
        break;
    }
    case GMItemOutRecheck: {
        NSArray<GMDownload *> *members = GMMembers(it);
        for (NSUInteger k = 0; k < members.count && k < j.members.count; k++) {
            GMDownload *m = members[k];
            GMJobMember *g = j.members[k];
            if (!g.changed) continue;
            GMRecord *r = [GMRecord recordWithJSON:m.record];
            if (r.adopted) {
                [self block:it why:@"GOG changed this file since Galaxy began it: its partial is kept for Galaxy"];
                continue;
            }
            m.discard = m.state == GMMemberStaged;
            m.state = GMMemberTodo;
            r.bytes = g.record.bytes;
            r.md5 = g.record.md5;
            m.record = r.JSON;
            m.note = @"GOG changed this file: fetching the new one";
        }
        if (it.state != GMItemBlocked) it.state = GMItemQueued;
        break;
    }
    case GMItemOutBlocked: [self block:it why:f.error]; break;
    default:
        it.state = GMItemFailed;
        it.why = f.error ?: @"placing it failed";
    }
}

// The pump

/* What an item's state is now, from its members, when nothing else
   (blocked, failed, held, paused, done) decides it. */
- (void)settle:(GMQueueItem *)it
{
    if (it.state == GMItemDone || it.state == GMItemBlocked || it.state == GMItemHeld) return;
    GMRunning *job = _jobs[it.objectID];
    if (_paused || it.paused) {
        if (!job && ![self memberJobs:it]) it.state = GMItemPaused;
        return;
    }
    NSInteger nfail = 0, nready = 0;
    for (GMDownload *m in it.members) {
        nfail += m.state == GMMemberFailed;
        nready += m.state == GMMemberStaged || m.state == GMMemberKeep || m.state == GMMemberPlaced;
    }
    if (job) {
        it.state = job.kind == GMJobCheck || job.kind == GMJobAdopt ? GMItemChecking : job.kind == GMJobFinalize ? GMItemFinalizing : it.state;
    } else if ([self memberJobs:it]) {
        it.state = GMItemActive;
    } else if (nfail) {
        it.state = GMItemFailed;
        if (!it.why.length) {
            it.why = [NSString stringWithFormat:@"%ld of %lu %@ failed", (long)nfail, (unsigned long)it.members.count, it.members.count == 1 ? @"file" : @"parts"];
        }
    } else if (nready == (NSInteger)it.members.count) {
        it.state = GMItemStaged;
    } else if (it.state != GMItemChecking && it.state != GMItemFailed) {
        it.state = GMItemQueued;
    }
}

- (NSInteger)fetching
{
    NSInteger n = 0;
    for (GMRunning *r in _jobs.allValues) n += r.kind == GMJobFetch;
    return n;
}

- (void)removeStep:(GMQueueItem *)it
{
    if (_jobs[it.objectID] || [self memberJobs:it]) return;
    if (it.reconcile) {
        [self startItem:it kind:GMJobReconcile];
        return;
    }
    if (it.planned && it.state != GMItemBlocked && it.state != GMItemFailed) {
        it.removing = NO;  // the disk says its placing began: it finishes
        it.why = @"its placing had begun, so it finishes instead";
        return;
    }
    BOOL left = NO;
    for (GMDownload *m in GMMembers(it)) {
        GMRecord *r = [GMRecord recordWithJSON:m.record];
        BOOL own = m.state != GMMemberKeep && m.state != GMMemberPlaced && (r.part.ok || r.statefile.ok || r.staged.ok);
        if (own && r.adopted) {
            // Galaxy's: left for it to finish, with a valid .state
            r.part = r.statefile = r.staged = (GMFileID){ 0, 0, NO };
            r.dirs = r.dirIDs = @[];
            m.record = r.JSON;
        } else if (own) {
            left = YES;
            m.discard = YES;
            [self startMember:m of:it kind:GMJobDiscard];
        }
    }
    if (!left) [_ctx deleteObject:it];
}

/* The folders an item's fetches made, still those very folders, removed
   if empty. */
- (void)sweep:(GMQueueItem *)it
{
    NSMutableArray *made = [NSMutableArray array];
    NSMutableDictionary *ids = [NSMutableDictionary dictionary];
    for (GMQueueItem *o in [self items]) {
        if (!GMEqualFold(o.folder, it.folder) || o.state != GMItemDone || o.swept) continue;
        for (GMDownload *d in o.members) {
            GMRecord *r = [GMRecord recordWithJSON:d.record];
            for (NSUInteger k = 0; k < r.dirs.count; k++) {
                NSString *dir = r.dirs[k];
                if ([made containsObject:dir] || GMEqualFold(dir, it.folder)) continue;
                [made addObject:dir];
                ids[dir] = k < r.dirIDs.count ? r.dirIDs[k] : @"";
            }
        }
        o.swept = YES;
    }
    GMSortStable(made, ^NSComparisonResult(NSString *a, NSString *b) {
        return a.length > b.length ? NSOrderedAscending : a.length < b.length ? NSOrderedDescending : NSOrderedSame;
    });
    GMSafeFS *fs = [self fs];
    for (NSString *dir in made) {
        NSString *path = [fs pathOf:dir];
        GMFileID now = GMFileIDOf(path), was = GMFileIDFromString(ids[dir]);
        if (!now.ok || (was.ok && !GMSameFileID(now, was)) || [[NSFileManager defaultManager] contentsOfDirectoryAtPath:path error:NULL].count) continue;
        [fs rememberCreated:dir];
        [fs rmdir:dir];
    }
}

- (void)pump
{
    if (_stopping) return;
    GMMillis now = GMNow();
    [self store:^{
        if (![self fs]) return;
        GMSettings *s = GMSettingsIn(self->_ctx);
        NSInteger limit = MIN(MAX(s.parallel ?: 3, 1), GMXferMax);
        if (self->_netFails >= GMNetFails) limit = now < self->_netUntil ? 0 : 1;  // one probe at a time
        NSInteger fetching = [self fetching];
        for (GMQueueItem *it in [self items]) {
            GMMillis held = (GMMillis)(it.heldUntil.timeIntervalSince1970 * 1000);
            if (it.state == GMItemHeld && now < held) continue;
            if (it.removing) {
                if (it.state == GMItemHeld) it.state = it.unheld;
                [self removeStep:it];
                continue;
            }
            if (self->_jobs[it.objectID] || it.state == GMItemDone || it.state == GMItemFailed || it.state == GMItemBlocked) continue;
            if (it.state == GMItemHeld) {
                it.state = GMItemQueued;
                it.why = nil;
            }
            if (it.reconcile) {
                if (![self memberJobs:it]) [self startItem:it kind:GMJobReconcile];
                continue;
            }
            if (self->_paused || it.paused) {
                [self settle:it];
                continue;
            }
            BOOL check = NO, fail = NO, adopt = NO;
            for (GMDownload *m in it.members) {
                check |= m.check;
                adopt |= m.adopt;
                fail |= m.state == GMMemberFailed;
            }
            if (adopt || check) {
                if (![self memberJobs:it]) [self startItem:it kind:adopt ? GMJobAdopt : GMJobCheck];
                [self settle:it];
                continue;
            }
            for (GMDownload *m in GMMembers(it)) {
                if (fail || self->_jobs[m.objectID]) continue;
                if (m.discard) {
                    [self startMember:m of:it kind:GMJobDiscard];
                } else if (m.state == GMMemberTodo && fetching < limit) {
                    [self startMember:m of:it kind:GMJobFetch];
                    fetching++;
                } else if (m.state == GMMemberDownloaded) {
                    [self startMember:m of:it kind:GMJobReadBack];
                }
            }
            [self settle:it];
            if (it.state == GMItemStaged) {
                [self startItem:it kind:GMJobFinalize];
                [self settle:it];
            }
        }
        // Folders finished items made, once nothing else is at work in
        // their game folder: removed when empty, innermost first
        for (GMQueueItem *it in [self items]) {
            if (it.state != GMItemDone || it.swept || [self shared:it]) continue;
            [self sweep:it];
        }
        // Progress, from the running transfers
        NSDictionary *progress;
        @synchronized(self->_progress) {
            progress = [self->_progress copy];
        }
        for (GMQueueItem *it in [self items]) {
            int64_t done = 0, total = 0, rate = 0;
            for (GMDownload *m in it.members) {
                NSArray *p = progress[m.objectID];
                if (p) {
                    int64_t was = m.bytesDone;
                    int64_t d = [p[0] longLongValue];
                    m.rate = d > was && was ? (m.rate * 3 + (d - was)) / 4 : m.rate;  // per second, smoothed
                    m.bytesDone = d;
                    m.bytesTotal = [p[1] longLongValue];
                }
                GMRecord *r = nil;
                int64_t bytes = m.bytesTotal >= 0 ? m.bytesTotal : (r = [GMRecord recordWithJSON:m.record]).bytes;
                BOOL ready = m.state == GMMemberStaged || m.state == GMMemberKeep || m.state == GMMemberPlaced || m.state == GMMemberDownloaded;
                done += ready ? MAX(bytes, 0) : p ? m.bytesDone : m.kept;
                total += MAX(bytes, 0);
                rate += p ? m.rate : 0;
            }
            if (it.bytesDone != done) it.bytesDone = done;
            if (it.bytesTotal != total) it.bytesTotal = total;
            if (it.rate != rate) it.rate = rate;
        }
        if (self->_ctx.hasChanges) [self->_ctx save:NULL];
    }];
}

// Adding

- (GMAddSum *)addSets:(NSArray<NSManagedObjectID *> *)sets anyFile:(BOOL)anyFile adopt:(BOOL)adopt
{
    GMAddSum *sum = [[GMAddSum alloc] init];
    dispatch_sync(_q, ^{
        [self store:^{
            GMSafeFS *fs = [self fs];
            int64_t next = 1;
            NSArray<GMQueueItem *> *items = [self items];
            for (GMQueueItem *it in items) next = MAX(next, it.itemID + 1);
            GMQueueIndex *index = [[GMQueueIndex alloc] initWithItems:items];
            GMSettings *settings = GMSettingsIn(self->_ctx);
            next = MAX(next, settings.nextItemID);
            for (NSManagedObjectID *sid in sets) {
                GMFileSet *set = (GMFileSet *)[self->_ctx existingObjectWithID:sid error:NULL];
                if (!set) continue;
                [self addSet:set anyFile:anyFile adopt:adopt fs:fs index:index next:&next sum:sum];
            }
            settings.nextItemID = next;
            [self->_ctx save:NULL];
        }];
        [self pump];
    });
    return sum;
}

- (GMCategory)categoryOf:(GMGameFile *)f
{
    if (f.wanted) return f.category;
    // Outside the filter: from its scan alone
    if (!f.resolved || f.nameOnly || f.localStatus == GMFileUnknown) return GMCategoryUnresolved;
    if (f.localSparse) return GMCategorySuspect;
    switch ((GMFileStatus)f.localStatus) {
    case GMFileOK: return GMCategoryOK;
    case GMFileSize: return f.localListedElsewhere ? GMCategoryListed : f.localElsewhere ? GMCategoryElsewhere : GMCategoryReissue;
    case GMFilePartial: return GMCategoryGalaxy;
    case GMFileMissing: return GMCategoryNew;
    default: return GMCategoryUnresolved;
    }
}

- (void)addSet:(GMFileSet *)set anyFile:(BOOL)anyFile adopt:(BOOL)adopt fs:(GMSafeFS *)fs index:(GMQueueIndex *)index next:(int64_t *)next sum:(GMAddSum *)sum
{
    GMGame *g = set.game;
    NSArray<GMGameFile *> *members = set.orderedMembers;
    BOOL reissue = NO, galaxy = NO;
    for (GMGameFile *f in members) {
        if (!anyFile && !f.wanted) continue;
        GMCategory c = [self categoryOf:f];
        if (c == GMCategoryGalaxy && !adopt) {
            sum.galaxy++;
            return;
        }
        if (c == GMCategoryUnresolved || c == GMCategorySuspect) {
            sum.unresolved++;
            return;
        }
        reissue |= c == GMCategoryReissue;
        galaxy |= c == GMCategoryGalaxy;
    }
    if (adopt && !galaxy) {
        sum.notGalaxy++;
        return;
    }
    // No new folder while a stray folder may be the game's
    if (!g.folderExists && g.folderGuessed) {
        sum.guessed++;
        return;
    }
    // Its folder as it is named on disk (a case-sensitive file system has
    // only that one), else a new one named after its slug
    NSString *folder = g.folderExists && g.folderName.length ? g.folderName : g.slug;
    NSMutableArray<NSDictionary *> *plan = [NSMutableArray array];
    BOOL fetch = NO;
    for (GMGameFile *f in members) {
        if (!anyFile && !f.wanted) continue;
        GMCategory c = [self categoryOf:f];
        if (c == GMCategoryOK && reissue) c = GMCategoryUnverified;
        if (!GMCategoryFetchable(c) && c != GMCategoryUnverified && c != GMCategoryGalaxy) continue;
        [plan addObject:@{ @"file": f, @"check": @(c == GMCategoryUnverified), @"adopt": @(c == GMCategoryGalaxy) }];
        fetch |= c != GMCategoryUnverified;
    }
    if (!fetch) return;
    if (fs && ![fs allowsFolder:folder]) {
        sum.outside++;  // every step would be refused
        return;
    }
    // The same set already queued
    for (GMQueueItem *it in [index itemsOfGame:g.gogID set:set.key]) {
        if (it.state == GMItemDone) {
            // Placed exactly these files already, and they are still there:
            // the view is older than that. Once they are recycled or changed
            // (or this is another folder) the set may be queued again.
            NSString *root = fs.root ?: [self folder].root;
            BOOL same = root.length > 0;
            for (NSDictionary *p in plan) {
                GMGameFile *f = p[@"file"];
                BOOL found = NO;
                for (GMDownload *d in it.members) {
                    GMRecord *r = [GMRecord recordWithJSON:d.record];
                    if (!GMEqualFold(r.file, f.filename) || r.bytes != f.bytes || !GMEqualFold(r.md5 ?: @"", f.md5 ?: @"")) continue;
                    GMEntry *e = GMStat([[root stringByAppendingPathComponent:it.folder] stringByAppendingPathComponent:r.file]);
                    found = e && !e.isDirectory && !e.isLink && e.size == r.bytes;
                    break;
                }
                same &= found;
            }
            if (same) {
                sum.queued++;
                return;
            }
            continue;
        }
        if (it.removing) {
            sum.removing++;
        } else if (it.paused) {
            it.paused = NO;
            if (it.state == GMItemPaused) it.state = GMItemQueued;
            sum.resumed++;
        } else {
            sum.queued++;
        }
        return;
    }
    // The same name queued in this folder by another item: the same file
    // is fetched once, and another at that name blocks
    // (one being removed blocks too: its copy goes, under the same name).
    // The items left files are recorded, so removing one blocks this.
    NSString *blocked = nil;
    NSMutableArray *keep = [NSMutableArray array];
    NSMutableOrderedSet<NSNumber *> *shares = [NSMutableOrderedSet orderedSet];
    for (NSDictionary *p in plan) {
        GMGameFile *f = p[@"file"];
        BOOL dup = NO;
        for (GMQueueItem *o in [index unfinishedIn:folder]) {
            for (GMDownload *d in o.members) {
                GMRecord *r = [GMRecord recordWithJSON:d.record];
                if (!GMEqualFold(r.file, f.filename)) continue;
                if (o.removing) {
                    blocked = [f.filename stringByAppendingString:@" is being removed from the queue: add this again after"];
                } else if (r.bytes == f.bytes && GMEqualFold(r.md5 ?: @"", f.md5 ?: @"")) {
                    dup = YES;
                    [shares addObject:@(o.itemID)];
                } else {
                    blocked = [f.filename stringByAppendingString:@" is queued at another size or checksum"];
                }
            }
        }
        if (!dup) [keep addObject:p];
    }
    BOOL fetchLeft = NO;
    for (NSDictionary *p in keep) fetchLeft |= ![p[@"check"] boolValue];
    if (!fetchLeft) {
        sum.queued++;
        return;
    }

    GMQueueItem *it = [NSEntityDescription insertNewObjectForEntityForName:@"QueueItem" inManagedObjectContext:_ctx];
    it.itemID = (*next)++;
    it.gameID = g.gogID;
    it.title = g.title;
    it.folder = folder;
    it.slug = g.slug;
    it.setKey = set.key;
    it.addedAt = [NSDate date];
    it.shares = GMJoinShares(shares.array);
    NSInteger checks = 0;
    int32_t k = 0;
    for (NSDictionary *p in keep) {
        GMGameFile *f = p[@"file"];
        GMDownload *d = [NSEntityDescription insertNewObjectForEntityForName:@"Download" inManagedObjectContext:_ctx];
        d.item = it;
        d.file = f;
        d.member = k;
        d.filename = f.filename;
        d.check = [p[@"check"] boolValue];
        d.adopt = [p[@"adopt"] boolValue];
        d.bytesTotal = f.bytes;
        GMRecord *r = [[GMRecord alloc] init];
        r.item = it.itemID;
        r.member = k++;
        r.game = g.gogID;
        r.file = f.filename;
        r.url = f.manualURL;
        r.bytes = f.bytes;
        r.md5 = f.md5;
        d.record = r.JSON;
        checks += d.check;
        if (!d.check && !blocked) {
            sum.files++;
            sum.bytes += MAX(f.bytes, 0);
        }
        sum.adopted += d.adopt;
    }
    sum.checks += checks;
    if (blocked) {
        [self block:it why:blocked];
        sum.blocked++;
    } else {
        it.state = checks ? GMItemChecking : GMItemQueued;
    }
    sum.items++;
    [index add:it];
    if (!g.folderExists) [fs allowNewFolder:folder];
}

// The user's controls

- (void)stopJobsOf:(GMQueueItem *)it
{
    [_jobs[it.objectID].cancel stop];
    for (GMDownload *m in it.members) [_jobs[m.objectID].cancel stop];
}

- (GMQueueItem *)itemWithID:(int64_t)itemID
{
    for (GMQueueItem *it in [self items]) {
        if (it.itemID == itemID) return it;
    }
    return nil;
}

- (void)pauseAll:(BOOL)on
{
    dispatch_sync(_q, ^{
        self->_paused = on;
        if (!on) self->_netFails = 0;  // resumed: tried at once, not after the network hold's probe
        if (on) {
            [self store:^{
                for (GMQueueItem *it in [self items]) {
                    // A placing that began finishes
                    if (!self->_jobs[it.objectID] || self->_jobs[it.objectID].kind != GMJobFinalize) [self stopJobsOf:it];
                }
            }];
        }
        [self pump];
    });
}

- (BOOL)pauseItem:(int64_t)itemID on:(BOOL)on
{
    __block BOOL ok = NO;
    dispatch_sync(_q, ^{
        [self store:^{
            GMQueueItem *it = [self itemWithID:itemID];
            if (!it || it.state == GMItemDone) return;
            it.paused = on;
            if (on) {
                [self stopJobsOf:it];
            } else if (it.state == GMItemPaused) {
                it.state = GMItemQueued;
            }
            ok = YES;
            [self->_ctx save:NULL];
        }];
        [self pump];
    });
    return ok;
}

- (NSString *)removeItem:(int64_t)itemID
{
    __block NSString *why = @"no such item";
    dispatch_sync(_q, ^{
        [self store:^{
            GMQueueItem *it = [self itemWithID:itemID];
            if (!it) return;
            why = nil;
            if (it.state == GMItemDone) {
                [self->_ctx deleteObject:it];
            } else {
                it.removing = YES;
                [self stopJobsOf:it];
                [self blockSharersOf:it];
            }
            [self->_ctx save:NULL];
        }];
        [self pump];
    });
    return why;
}

/* Items that left files to it would otherwise finish without them:
   blocked, saying so (a placing that began finishes, and stays blocked). */
- (void)blockSharersOf:(GMQueueItem *)gone
{
    for (GMQueueItem *o in [self items]) {
        if (o == gone || o.removing || o.state == GMItemDone || ![GMSplitShares(o.shares) containsObject:@(gone.itemID)]) continue;
        if (!_jobs[o.objectID] || _jobs[o.objectID].kind != GMJobFinalize) [self stopJobsOf:o];
        [self block:o why:[NSString stringWithFormat:@"item %lld was fetching some of its files and was removed: remove this and add it again",
                                                     (long long)gone.itemID]];
    }
}

- (BOOL)retryItem:(int64_t)itemID
{
    __block BOOL ok = NO;
    dispatch_sync(_q, ^{
        [self store:^{
            GMQueueItem *it = [self itemWithID:itemID];
            if (!it || (it.state != GMItemFailed && it.state != GMItemBlocked && it.state != GMItemHeld)) return;
            for (GMDownload *m in it.members) {
                if (m.state == GMMemberFailed) {
                    m.state = GMMemberTodo;
                    m.note = nil;
                    m.netFailed = NO;
                    GMRecord *r = [GMRecord recordWithJSON:m.record];
                    r.tries = r.rounds = 0;
                    r.heldUntil = 0;
                    m.record = r.JSON;
                }
            }
            it.state = GMItemQueued;
            it.why = nil;
            it.heldUntil = nil;
            ok = YES;
            [self->_ctx save:NULL];
        }];
        self->_netFails = 0;
        [self pump];
    });
    return ok;
}

- (NSInteger)clearDone
{
    __block NSInteger n = 0;
    dispatch_sync(_q, ^{
        [self store:^{
            for (GMQueueItem *it in [self items]) {
                if (it.state == GMItemDone) {
                    [self->_ctx deleteObject:it];
                    n++;
                }
            }
            [self->_ctx save:NULL];
        }];
    });
    return n;
}

- (void)verifyFile:(NSManagedObjectID *)fileID
{
    dispatch_async(_q, ^{
        __block NSString *path = nil, *md5 = nil;
        [self store:^{
            GMGameFile *f = (GMGameFile *)[self->_ctx existingObjectWithID:fileID error:NULL];
            GMSafeFS *fs = [self fs];
            if (!f || !fs || f.localStatus == GMFileMissing || f.localStatus == GMFilePartial || !f.filename) return;
            path = [fs pathOf:[GMScan relativePathOf:f]];
            md5 = f.md5;
        }];
        if (!path) return;
        GMCancel *cancel = [[GMCancel alloc] init];
        GMFinalize *fz = [[GMFinalize alloc] initWithGOG:self->_gog fs:[self fs] owned:[NSSet set] cancel:cancel];
        GMChecksum *xml = [self checksumOf:md5];
        __block GMHashed *h = nil;
        [self run:GMJobVerify
               on:fileID
           cancel:cancel
             work:^(GMCancel *c) {
                 h = [fz hashFile:path checksum:xml stopAtFirstBad:NO];
             }
            apply:^{
                GMGameFile *f = (GMGameFile *)[self->_ctx existingObjectWithID:fileID error:NULL];
                if (!h.ok || !f) return;
                f.verifiedMD5 = h.md5;
                f.verifiedSize = h.size;
                f.verifiedModified = [NSDate dateWithTimeIntervalSince1970:h.mtime / 1000.0];
                f.verifiedAt = [NSDate date];
            }];
    });
}

- (BOOL)waitIdle:(NSTimeInterval)timeout
{
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while ([until timeIntervalSinceNow] > 0) {
        __block BOOL idle = NO;
        dispatch_sync(_q, ^{
            [self pump];
            __block BOOL busy = self->_jobs.count > 0;
            [self store:^{
                for (GMQueueItem *it in [self items]) {
                    GMItemState s = it.state;
                    busy |= it.removing || it.reconcile || s == GMItemQueued || s == GMItemChecking || s == GMItemActive || s == GMItemStaged ||
                            s == GMItemFinalizing;
                }
            }];
            idle = !busy;
        });
        if (idle) return YES;
        [NSThread sleepForTimeInterval:0.1];
    }
    return NO;
}

@end
