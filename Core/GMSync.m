// This is free and unencumbered software released into the public domain.

#import "GMBase.h"
#import "GMSync.h"

enum : int64_t {
    GMMaxAge = GMDay,  // before a game's details are fetched again
    GMMaxPages = 1000, // listing pages, at most (magog's bound)
};
enum : NSUInteger {
    GMIconBatch = 50,  // products per request
    GMRefresh = 30,    // a sync refreshes one in this many records
};

static id GMSingleton(NSManagedObjectContext *context, NSString *entity)
{
    NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:entity];
    id found = [context executeFetchRequest:r error:NULL].firstObject;
    return found ?: [NSEntityDescription insertNewObjectForEntityForName:entity inManagedObjectContext:context];
}

GMSettings *GMSettingsIn(NSManagedObjectContext *context)
{
    return GMSingleton(context, @"Settings");
}

GMAccount *GMAccountIn(NSManagedObjectContext *context)
{
    return GMSingleton(context, @"Account");
}

@implementation GMFilter

- (instancetype)init
{
    if ((self = [super init])) {
        _oses = @[];
        _langs = @[];
    }
    return self;
}

+ (instancetype)filterOfSettings:(GMSettings *)s
{
    GMFilter *f = [[self alloc] init];
    if (!s) return f;
    NSMutableArray *oses = [NSMutableArray array];
    if (s.osWindows) [oses addObject:@"windows"];
    if (s.osMac) [oses addObject:@"mac"];
    if (s.osLinux) [oses addObject:@"linux"];
    f.oses = oses.count == 3 ? @[] : oses;
    f.noOSes = !oses.count;
    NSMutableArray *langs = [NSMutableArray array];
    for (NSString *l in [s.languages componentsSeparatedByString:@","]) {
        if (GMTrim(l).length) [langs addObject:GMTrim(l)];
    }
    f.langs = langs;
    f.noExtras = !s.extras;
    return f;
}

static BOOL GMMember(NSArray<NSString *> *set, NSString *s)
{
    for (NSString *m in set) {
        if (GMEqualFold(m, s)) return YES;
    }
    return NO;
}

- (BOOL)wants:(GMGameFile *)d fallback:(NSString *)fallback
{
    if (d.kind == GMKindExtra) return !_noExtras;
    if (_noOSes || (_oses.count && !GMMember(_oses, d.os))) return NO;
    if (!_langs.count || !d.language.length) return YES;
    return fallback ? GMEqualFold(d.language, fallback) : GMMember(_langs, d.language);
}

@end

/* One file to resolve: plain values, off the store. */
@interface GMResolveJob : NSObject
@property (nonatomic, strong) NSManagedObjectID *file;
@property (nonatomic, copy) NSString *url;
@property (nonatomic) int64_t gameID;
@property (nonatomic) BOOL extra, nameOnly, keep, hadRecord;
@property (nonatomic) int64_t previousBytes;
@property (nonatomic, copy, nullable) NSString *previousName;
@property (nonatomic, strong, nullable) GMResolved *result;
@end

@implementation GMResolveJob
@end

@implementation GMSync {
    GMGOG *_gog;
    NSManagedObjectContext *_context;
}

- (instancetype)initWithGOG:(GMGOG *)gog context:(NSManagedObjectContext *)context
{
    if ((self = [super init])) {
        _gog = gog;
        _context = context;
        _parallel = 8;
    }
    return self;
}

- (void)say:(NSString *)line
{
    if (_log) _log(line);
}

- (void)stage:(NSString *)stage done:(NSInteger)done of:(NSInteger)total
{
    if (_progress) _progress(stage, done, total);
}

/* Each block run, _parallel at a time; back when all are done. */
- (void)parallel:(NSUInteger)count run:(void (^)(NSUInteger i))block
{
    if (!count) return;
    dispatch_queue_t q = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    dispatch_semaphore_t slots = dispatch_semaphore_create((long)MAX(_parallel, 1));
    dispatch_group_t group = dispatch_group_create();
    for (NSUInteger i = 0; i < count; i++) {
        dispatch_semaphore_wait(slots, DISPATCH_TIME_FOREVER);
        dispatch_group_async(group, q, ^{
            @autoreleasepool {
                block(i);
            }
            dispatch_semaphore_signal(slots);
        });
    }
    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
}

- (void)store:(void (^)(void))block
{
    [_context performBlockAndWait:^{
        @autoreleasepool {
            block();
        }
    }];
}

- (BOOL)save
{
    __block BOOL ok = YES;
    [self store:^{
        NSError *e = nil;
        if (self->_context.hasChanges && ![self->_context save:&e]) {
            ok = NO;
            [self say:[@"could not save the library: " stringByAppendingString:GMSaveFailure(e)]];
        }
    }];
    return ok;
}

- (NSInteger)run
{
    GMMillis now = GMNow();
    NSDate *nowDate = [NSDate date];
    __block GMFilter *filter = _filter;
    __block BOOL names = _names;
    __block NSDate *iconsFetchedAt = nil;
    [self store:^{
        GMSettings *s = GMSettingsIn(self->_context);
        if (!filter) filter = [GMFilter filterOfSettings:s];
        names |= s.nameEveryFile;
        iconsFetchedAt = s.iconsFetchedAt;
    }];

    // 1. The listing and the owned products
    [self stage:@"listing" done:0 of:1];
    __block GMAnswer *owned = nil;
    NSMutableDictionary<NSNumber *, GMAnswer *> *pages = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSDate *> *sentAt = [NSMutableDictionary dictionary];
    [self parallel:2 run:^(NSUInteger i) {
        if (i == 0) {
            owned = [self->_gog getJSON:GMOwnedURL cancel:self->_cancel];
        } else {
            GMAnswer *a = [self->_gog getJSON:GMListingURL(1) cancel:self->_cancel];
            @synchronized(pages) {
                pages[@1] = a;
                sentAt[@1] = [NSDate date];
            }
        }
    }];
    if (pages[@1].error) {
        [self say:pages[@1].error];
        return -1;
    }
    // A page of the listing names how many there are: one that doesn't, or
    // says fewer than itself while it lists games, is not a listing (an
    // error page, a cut-off body), and the end of the listing is unknown,
    // so none of it counts. An empty account's says 0 and lists nothing.
    NSDictionary *first = [pages[@1].JSON isKindOfClass:[NSDictionary class]] ? pages[@1].JSON : nil;
    id total = first[@"totalPages"], firstList = first[@"products"];
    int64_t npages = [total isKindOfClass:[NSNumber class]] ? [total longLongValue] : 0;
    if (![firstList isKindOfClass:[NSArray class]] || (npages < 1 && [firstList count])) {
        [self say:[GMListingURL(1) stringByAppendingString:@": not a listing"]];
        return -1;
    }
    npages = MIN(MAX(npages, 1), GMMaxPages);  // GOG's own bound, against a page that says otherwise
    [self stage:@"listing" done:1 of:npages];
    [self parallel:(NSUInteger)npages - 1 run:^(NSUInteger i) {
        GMAnswer *a = [self->_gog getJSON:GMListingURL((int64_t)i + 2) cancel:self->_cancel];
        @synchronized(pages) {
            pages[@(i + 2)] = a;
            sentAt[@(i + 2)] = [NSDate date];
        }
    }];
    NSMutableArray *pageList = [NSMutableArray array], *pageTimes = [NSMutableArray array];
    for (int64_t p = 1; p <= npages; p++) {
        if (pages[@(p)].error) {
            [self say:pages[@(p)].error];
            return -1;
        }
        [pageList addObject:pages[@(p)].JSON];
        [pageTimes addObject:sentAt[@(p)]];
    }

    // 2. Into the store, the marks saved before anything else is fetched
    __block NSError *listingError = nil;
    __block NSArray<NSNumber *> *gameIDs = nil;
    __block NSMutableSet<NSNumber *> *marked = [NSMutableSet set];
    __block NSMutableArray<NSNumber *> *news = [NSMutableArray array];
    BOOL ownedOK = owned && !owned.error && [owned.JSON isKindOfClass:[NSDictionary class]] &&
                   [owned.JSON[@"owned"] isKindOfClass:[NSArray class]];
    if (owned.error) [self say:owned.error];
    [self store:^{
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:self->_context];
        if (![lib takeListing:pageList sentAt:pageTimes error:&listingError]) return;
        NSMutableArray *ids = [NSMutableArray array];
        NSMutableSet *listed = [NSMutableSet set];
        for (GMGame *g in lib.games) {
            [ids addObject:@(g.gogID)];
            [listed addObject:@(g.gogID)];
            if (g.marked) [marked addObject:@(g.gogID)];
        }
        gameIDs = ids;
        if (ownedOK) {
            NSMutableSet *known = [NSMutableSet set];
            for (GMOwnedProduct *o in [self->_context executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"OwnedProduct"] error:NULL]) {
                if (o.known) [known addObject:@(o.gogID)];
            }
            for (id n in owned.JSON[@"owned"]) {
                if (![n isKindOfClass:[NSNumber class]] || [n longLongValue] <= 0) continue;
                NSNumber *gid = @([n longLongValue]);
                if (![known containsObject:gid] && ![listed containsObject:gid]) [news addObject:gid];
            }
        }
    }];
    if (listingError) {
        [self say:listingError.localizedDescription];
        return -1;
    }
    [self say:[NSString stringWithFormat:@"library: %lu games", (unsigned long)gameIDs.count]];
    if (![self save]) return -1;

    // 3. What each new product requires
    NSMutableDictionary<NSNumber *, NSArray<NSNumber *> *> *requires = [NSMutableDictionary dictionary];
    NSMutableSet<NSNumber *> *settled = [NSMutableSet set];  // its lookup answered
    NSSet *listedIDs = [NSSet setWithArray:gameIDs];
    [self stage:@"new products" done:0 of:news.count];
    [self parallel:news.count run:^(NSUInteger i) {
        GMAnswer *a = [self->_gog getJSON:GMV2GameURL(news[i].longLongValue) cancel:self->_cancel];
        NSMutableArray *games = [NSMutableArray array];
        NSDictionary *links = [a.JSON isKindOfClass:[NSDictionary class]] ? a.JSON[@"_links"] : nil;
        NSArray *reqs = [links isKindOfClass:[NSDictionary class]] ? links[@"requiresGames"] : nil;
        for (id r in [reqs isKindOfClass:[NSArray class]] ? reqs : @[]) {
            NSString *href = [r isKindOfClass:[NSDictionary class]] && [r[@"href"] isKindOfClass:[NSString class]] ? r[@"href"] : @"";
            href = [href componentsSeparatedByString:@"?"][0];
            NSRange games_ = [href rangeOfString:@"/games/" options:NSBackwardsSearch];
            int64_t gid = 0;
            if (games_.location != NSNotFound && GMParseInt([href substringFromIndex:NSMaxRange(games_)], &gid) && gid > 0 &&
                [listedIDs containsObject:@(gid)]) {
                [games addObject:@(gid)];
            }
        }
        // Gone from the catalog (404): no game to find, ever
        BOOL gone = a.error && a.status == 404;
        @synchronized(requires) {
            requires[news[i]] = games;
            if (!a.error || gone) [settled addObject:news[i]];
        }
        if (a.error && !gone) [self say:a.error];
    }];
    NSMutableSet<NSNumber *> *newDLC = [NSMutableSet set];
    for (NSArray *games in requires.allValues) [newDLC addObjectsFromArray:games];

    // 4. Details
    NSMutableArray<NSNumber *> *toFetch = [NSMutableArray array];
    [self store:^{
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:self->_context];
        for (GMGame *g in lib.games) {
            NSNumber *gid = @(g.gogID);
            BOOL old = !g.detailsFetchedAt || now - (GMMillis)(g.detailsFetchedAt.timeIntervalSince1970 * 1000) >= GMMaxAge;
            if (self->_onlyGames) {
                if ([self->_onlyGames containsObject:gid]) [toFetch addObject:gid];
            } else if (self->_force || old || [marked containsObject:gid] || [newDLC containsObject:gid]) {
                [toFetch addObject:gid];
            }
        }
    }];
    NSMutableSet<NSNumber *> *fresh = [NSMutableSet set];
    __block NSInteger detailsDone = 0, failed = 0;
    [self stage:@"details" done:0 of:toFetch.count];
    [self parallel:toFetch.count run:^(NSUInteger i) {
        NSNumber *gid = toFetch[i];
        GMAnswer *a = [self->_gog getJSON:GMDetailsURL(gid.longLongValue) cancel:self->_cancel];
        [self store:^{
            GMLibrary *lib = [[GMLibrary alloc] initWithContext:self->_context];
            GMGame *g = [lib gameWithID:gid.longLongValue];
            if (!a.error && [a.JSON isKindOfClass:[NSDictionary class]]) {
                [lib takeDetails:a.JSON forGame:g fetchedAt:[NSDate date]];
                [fresh addObject:gid];
            } else {
                // What was known of it stands (a stale copy, as magog's)
                g.detailsError = a.error ?: @"not a game's details";
                [self say:g.detailsError];
                if (!g.detailsFetchedAt) failed++;
            }
            [self stage:@"details" done:++detailsDone of:toFetch.count];
        }];
    }];
    [self say:[NSString stringWithFormat:@"details: %ld requests so far", (long)_gog.session.requests]];
    if (![self save]) return -1;

    // 5. Resolve
    NSMutableArray<GMResolveJob *> *jobs = [NSMutableArray array];
    __block NSUInteger wanted = 0, nameJobs = 0;
    [self store:^{
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:self->_context];
        NSMutableArray<GMGameFile *> *candidates = [NSMutableArray array];
        NSArray<GMGame *> *games = lib.games;
        for (GMGame *g in games) {
            BOOL m = [marked containsObject:@(g.gogID)];
            NSArray<GMGameFile *> *files = g.orderedFiles;
            NSString *fallback = GMFallbackLanguage(files, filter.langs);
            for (GMGameFile *f in files) {
                if ([filter wants:f fallback:fallback] && f.resolved && !f.nameOnly && !self->_force && !m) [candidates addObject:f];
            }
        }
        // The oldest thirtieth of the records not refetched anyway
        GMSortStable(candidates, ^NSComparisonResult(GMGameFile *a, GMGameFile *b) {
            return [a.resolvedAt compare:b.resolvedAt];
        });
        NSSet *refresh = [NSSet setWithArray:[candidates subarrayWithRange:NSMakeRange(0, (candidates.count + GMRefresh - 1) / GMRefresh)]];
        for (GMGame *g in games) {
            if (self->_onlyGames && ![self->_onlyGames containsObject:@(g.gogID)]) continue;
            // A game checked whole: every file, as a marked one
            BOOL m = [marked containsObject:@(g.gogID)] || self->_onlyGames;
            NSArray<GMGameFile *> *files = g.orderedFiles;
            NSString *fallback = GMFallbackLanguage(files, filter.langs);
            for (GMGameFile *f in files) {
                GMResolveJob *j = [[GMResolveJob alloc] init];
                j.file = f.objectID;
                j.url = f.manualURL;
                j.gameID = g.gogID;
                j.extra = f.kind == GMKindExtra;
                j.hadRecord = f.resolved && !f.nameOnly;
                j.previousBytes = f.recordCurrent ? f.bytes : -1;
                j.previousName = f.recordCurrent ? f.filename : nil;
                // A marked game's files all, whatever the filter, so its
                // mark can be cleared
                if (self->_onlyGames && ![filter wants:f fallback:fallback]) {
                    // Outside the filter: its name, which the Old view needs
                    j.nameOnly = YES;
                    [jobs addObject:j];
                    nameJobs++;
                    continue;
                }
                if (![filter wants:f fallback:fallback] && !m) {
                    // force tries a refused one again: it may have been passing
                    BOOL goneRecorded = f.recordCurrent && f.gone;
                    if (names && !f.resolved && (!goneRecorded || self->_force)) {
                        j.nameOnly = YES;
                        [jobs addObject:j];
                        nameJobs++;
                    }
                    continue;
                }
                wanted++;
                BOOL force = self->_force || m || [refresh containsObject:f];
                if (f.resolved && !f.nameOnly && !force) continue;  // its record stands
                j.keep = f.resolved && !f.nameOnly && !self->_force;
                [jobs addObject:j];
            }
        }
    }];
    __block NSInteger resolvedDone = (NSInteger)wanted - (NSInteger)(jobs.count - nameJobs);
    [self stage:@"files" done:resolvedDone of:wanted];
    [self parallel:jobs.count run:^(NSUInteger i) {
        GMResolveJob *j = jobs[i];
        j.result = [self->_gog resolve:j.url extra:j.extra nameOnly:j.nameOnly previousBytes:j.previousBytes
                          previousName:j.previousName cancel:self->_cancel];
        [self store:^{
            GMGameFile *f = (GMGameFile *)[self->_context existingObjectWithID:j.file error:NULL];
            GMResolved *r = j.result;
            if (f && (r.ok || r.gone)) {
                f.resolvedAt = [NSDate date];
                f.resolvedVersion = f.version;
                f.resolvedSize = f.statedSize;
                f.gone = r.gone;
                f.nameOnly = r.nameOnly;
                f.filename = r.filename;
                f.bytes = r.bytes;
                f.md5 = r.md5;
                f.chunkCount = r.chunks;
                f.built = r.built;
                f.resolveError = r.gone ? r.error : nil;
                if (r.xml && r.md5) [self keepXML:r.xml md5:r.md5];
            } else if (f && r.keepName && !j.hadRecord) {
                // The CDN named it, then failed: the name alone
                f.resolvedAt = [NSDate date];
                f.resolvedVersion = f.version;
                f.resolvedSize = f.statedSize;
                f.gone = NO;
                f.nameOnly = YES;
                f.filename = r.filename;
                f.bytes = -1;
                f.md5 = nil;
                f.chunkCount = 0;
                f.resolveError = r.error;
            } else if (f) {
                f.resolveError = r.error;
            }
            if (!j.nameOnly) [self stage:@"files" done:++resolvedDone of:wanted];
        }];
    }];
    NSMutableSet<NSNumber *> *bad = [NSMutableSet set];
    NSUInteger gone = 0, nameFail = 0;
    for (GMResolveJob *j in jobs) {
        if (j.result.ok) continue;
        if (j.result.gone) {
            gone++;
            continue;
        }
        [bad addObject:@(j.gameID)];
        if (j.nameOnly) {
            nameFail++;
            continue;
        }
        [self say:[NSString stringWithFormat:@"%@: %@%@", j.url, j.result.error ?: @"could not be checked", j.keep ? @" (kept the record)" : @""]];
        failed += !j.keep;
    }
    if (nameFail) [self say:[NSString stringWithFormat:@"%lu download%@ could not be named", (unsigned long)nameFail, nameFail == 1 ? @"" : @"s"]];
    if (gone) [self say:[NSString stringWithFormat:@"GOG has no file for %lu download%@ it lists", (unsigned long)gone, gone == 1 ? @"" : @"s"]];
    if (_onlyGames) {
        NSMutableSet *checked = [NSMutableSet set];
        NSMutableDictionary *why = [NSMutableDictionary dictionary];
        for (NSNumber *gid in _onlyGames) {
            if ([fresh containsObject:gid] && ![bad containsObject:gid]) {
                [checked addObject:gid];
            } else {
                why[gid] = [bad containsObject:gid] ? @"some of its files could not be checked" : @"its details could not be fetched";
            }
        }
        _checkedGames = checked;
        _uncheckedWhy = why;
    }

    // 7. Marks and owned products settled; sets by the names now known
    [self store:^{
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:self->_context];
        for (GMGame *g in lib.games) {
            NSNumber *gid = @(g.gogID);
            if ([marked containsObject:gid] && [fresh containsObject:gid] && ![bad containsObject:gid]) g.markClearedAt = nowDate;
        }
        if (ownedOK) {
            NSMutableDictionary<NSNumber *, GMOwnedProduct *> *rows = [NSMutableDictionary dictionary];
            for (GMOwnedProduct *o in [self->_context executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"OwnedProduct"] error:NULL]) {
                rows[@(o.gogID)] = o;
            }
            for (id n in owned.JSON[@"owned"]) {
                if (![n isKindOfClass:[NSNumber class]] || [n longLongValue] <= 0) continue;
                NSNumber *gid = @([n longLongValue]);
                BOOL known = YES;
                if ([news containsObject:gid]) {
                    known = [settled containsObject:gid];
                    for (NSNumber *game in requires[gid]) known &= [fresh containsObject:game] && ![bad containsObject:game];
                }
                GMOwnedProduct *o = rows[gid];
                if (!o) {
                    o = [NSEntityDescription insertNewObjectForEntityForName:@"OwnedProduct" inManagedObjectContext:self->_context];
                    o.gogID = gid.longLongValue;
                }
                o.known |= known;
            }
        }
        [lib groupAllSets];
    }];
    if (![self save]) return -1;

    if (_onlyGames) return failed;
    // 6. Icons
    BOOL allIcons = _force || !iconsFetchedAt || now - (GMMillis)(iconsFetchedAt.timeIntervalSince1970 * 1000) >= GMMaxAge;
    NSMutableArray<NSNumber *> *iconIDs = [NSMutableArray array];
    [self store:^{
        for (GMGame *g in [[GMLibrary alloc] initWithContext:self->_context].games) {
            if (allIcons || !g.iconURL.length) [iconIDs addObject:@(g.gogID)];
        }
    }];
    NSUInteger batches = (iconIDs.count + GMIconBatch - 1) / GMIconBatch;
    NSMutableDictionary<NSNumber *, NSString *> *icons = [NSMutableDictionary dictionary];
    __block BOOL iconsFailed = NO;
    [self parallel:batches run:^(NSUInteger i) {
        NSRange r = NSMakeRange(i * GMIconBatch, MIN(GMIconBatch, iconIDs.count - i * GMIconBatch));
        NSString *error = nil;
        NSDictionary *got = [self->_gog iconsOf:[iconIDs subarrayWithRange:r] error:&error cancel:self->_cancel];
        @synchronized(icons) {
            [icons addEntriesFromDictionary:got];
            iconsFailed |= error != nil;
        }
        if (error) [self say:error];
    }];
    [self store:^{
        for (GMGame *g in [[GMLibrary alloc] initWithContext:self->_context].games) {
            if (icons[@(g.gogID)]) g.iconURL = icons[@(g.gogID)];
        }
        GMSettings *s = GMSettingsIn(self->_context);
        if (allIcons && batches && !iconsFailed) s.iconsFetchedAt = nowDate;
        s.lastSyncAt = nowDate;
    }];
    if (![self save]) return -1;
    [self say:[NSString stringWithFormat:@"done, %ld requests, %ld failed", (long)_gog.session.requests, (long)failed]];
    return failed;
}

/* A checksum XML, kept by its file's MD5, never replaced. */
- (void)keepXML:(NSData *)xml md5:(NSString *)md5
{
    NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"Checksum"];
    r.predicate = [NSPredicate predicateWithFormat:@"md5 == %@", md5];
    if ([_context countForFetchRequest:r error:NULL] > 0) return;
    GMChecksumRecord *c = [NSEntityDescription insertNewObjectForEntityForName:@"Checksum" inManagedObjectContext:_context];
    c.md5 = md5;
    c.xml = [[NSString alloc] initWithData:xml encoding:NSUTF8StringEncoding] ?: @"";
}

@end
