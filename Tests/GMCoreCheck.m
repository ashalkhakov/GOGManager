// gm-core-check: the core checked, piece by piece, then a sync and a scan
// against the fake GOG (Tests/fake-gog.py, at GM_FAKE_GOG).
//
//   gm-core-check <GOGManager.momd>
//
// Prints each failure and exits 1 if there was any.
//
// This is free and unencumbered software released into the public domain.

#import "GMBase.h"
#import "GMChecksum.h"
#import "GMFolder.h"
#import "GMMD5.h"
#import "GMSession.h"
#import "GMSync.h"
#import "GMScan.h"
#import "GMStore.h"
#import "GMView.h"
#import "GMLanguages.h"
#import "GMQueue.h"
#import "GMRecycle.h"
#import "GMSort.h"

static int failures;

#define CHECK(cond, ...)                                                                                     \
    do {                                                                                                     \
        if (!(cond)) {                                                                                       \
            failures++;                                                                                      \
            fprintf(stderr, "%s:%d: %s: %s\n", __FILE__, __LINE__, #cond, [[NSString stringWithFormat:@"" __VA_ARGS__] UTF8String]); \
        }                                                                                                    \
    } while (0)

static void checkBase(void)
{
    CHECK(GMSafeName(@"setup_game_1.0.exe"));
    CHECK(GMSafeName(@"café.pdf"));
    for (NSString *bad in @[ @"", @".", @"..", @"a/b", @"a\\b", @"a:b", @"name.", @"name ", @"CON", @"con.txt", @"COM1", @"lpt9.log",
                             @"PROGRA~1", @"a\tb", @"q?" ]) {
        CHECK(!GMSafeName(bad), @"%@", bad);
    }
    CHECK(!GMSafeName([@"" stringByPaddingToLength:256 withString:@"a" startingAtIndex:0]));
    CHECK(GMOldDate(@"2024-05-01"));
    CHECK(GMOldDate(@"2024-05-01-2"));
    CHECK(!GMOldDate(@"2024-05-01-1"));
    CHECK(!GMOldDate(@"2024-5-01"));
    CHECK([GMFold(@"Setup_ÄB.EXE") isEqual:@"setup_Äb.exe"]);
    GMContentRange r = GMParseContentRange(@"bytes 0-99/23728");
    CHECK(r.ok && r.begin == 0 && r.end == 99 && r.total == 23728);
    CHECK(!GMParseContentRange(@"bytes 5-4/10").ok);
    CHECK(!GMParseContentRange(@"bytes 0-10/10").ok);
    CHECK(GMParseHTTPDate(@"Sun, 06 Nov 1994 08:49:37 GMT") == 784111777000LL);
    CHECK(GMRetryAfter(@"120", 0) == 120000);
    CHECK(GMRetryAfter(@"Sun, 06 Nov 1994 08:49:37 GMT", 784111770000LL) == 7000);
    CHECK([GMLoginCode(@"https://embed.gog.com/on_login_success?origin=client&code=ab%2Bc") isEqual:@"ab+c"]);
    CHECK(GMLoginCode(@"https://evil.example/on_login_success?code=x") == nil);
    CHECK([GMQueryParam(@"https://x/y?a=1&b=2#c", @"b") isEqual:@"2"]);
    CHECK([GMURLBasename(@"https://cdn/x/setup%20a.exe?sig=1") isEqual:@"setup%20a.exe"]);
    CHECK([GMURLSlug(@"/downloads/ashen_reach/en1installer0") isEqual:@"ashen_reach"]);
    CHECK(GMGOGHost(@"https://embed.gog.com/x") && !GMGOGHost(@"https://embed.gog.com.evil/x") && !GMGOGHost(@"https://cdn.gog.com/x"));
    CHECK([GMHumanBytes(512) isEqual:@"512 B"] && [GMHumanBytes(1500000) isEqual:@"1.5 MB"]);
    CHECK(GMLikeness(GMSquash(@"Heroes_3 HD"), GMSquash(@"heroes3hd")) == 100);
}

static void checkMD5(void)
{
    CHECK([[GMMD5 hexOfData:[NSData data]] isEqual:@"d41d8cd98f00b204e9800998ecf8427e"]);
    CHECK([[GMMD5 hexOfData:[@"The quick brown fox jumps over the lazy dog" dataUsingEncoding:NSUTF8StringEncoding]]
              isEqual:@"9e107d9d372bb6826bd81d3542a419d6"]);
    GMMD5 *m = [[GMMD5 alloc] init];
    for (int i = 0; i < 1000; i++) [m update:"0123456789" length:10];
    NSMutableData *all = [NSMutableData data];
    for (int i = 0; i < 1000; i++) [all appendBytes:"0123456789" length:10];
    CHECK([[m hexDigest] isEqual:[GMMD5 hexOfData:all]]);
}

static void checkChecksum(void)
{
    NSString *ok = @"<file name=\"a.exe\" available=\"1\" notavailablemsg=\"\" md5=\"0123456789abcdef0123456789abcdef\" chunks=\"2\" "
                   @"timestamp=\"2024-01-01 00:00:00\" total_size=\"10485770\">\n"
                   @"<chunk id=\"0\" from=\"0\" to=\"10485759\" method=\"md5\">0123456789abcdef0123456789abcdef</chunk>\n"
                   @"<chunk id=\"1\" from=\"10485760\" to=\"10485769\" method=\"md5\">fedcba9876543210fedcba9876543210</chunk>\n</file>";
    GMChecksum *c = [GMChecksum checksumWithXML:[ok dataUsingEncoding:NSUTF8StringEncoding]];
    CHECK(c.valid && !c.error && c.size == 10485770 && c.chunks.count == 2 && [c.name isEqual:@"a.exe"], @"%@", c.error);
    NSString *gap = [ok stringByReplacingOccurrencesOfString:@"from=\"10485760\"" withString:@"from=\"10485761\""];
    CHECK(![GMChecksum checksumWithXML:[gap dataUsingEncoding:NSUTF8StringEncoding]].valid);
    NSString *cut = [ok substringToIndex:ok.length - 10];
    CHECK(![GMChecksum checksumWithXML:[cut dataUsingEncoding:NSUTF8StringEncoding]].valid);
    NSString *gone = [ok stringByReplacingOccurrencesOfString:@"available=\"1\"" withString:@"available=\"0\""];
    GMChecksum *g = [GMChecksum checksumWithXML:[gone dataUsingEncoding:NSUTF8StringEncoding]];
    CHECK(g.valid && !g.offered && g.error);
}

static void checkState(void)
{
    uint8_t states[3] = { GMChunkDone, GMChunkStarted, GMChunkTodo };
    NSData *enc = GMStateEncode([NSData dataWithBytes:states length:3]);
    const uint8_t want[] = { 2, 3, 0, 0, 0, 2, 1, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0 };
    CHECK([enc isEqual:[NSData dataWithBytes:want length:sizeof want]]);
    BOOL plain = NO;
    NSData *dec = GMStateDecode(enc, &plain);
    CHECK(dec.length == 3 && plain && ((const uint8_t *)dec.bytes)[0] == GMChunkDone && ((const uint8_t *)dec.bytes)[1] == GMChunkTodo);
    CHECK(!GMStateDecode([NSData dataWithBytes:want length:sizeof want - 1], NULL));
    GMPartial p = GMPartialOf(enc, 100);
    CHECK(p.valid && p.chunks == 3 && p.done == 1);
}

/* A folder of its own in TMPDIR; an installers folder (lib, sparse) in
   GM_CHECK_LIBRARY_DIR if given (an SMB share, say), the store staying in
   TMPDIR. */
static NSString *GMTemp(NSString *name)
{
    NSString *in = NSTemporaryDirectory();
    NSString *libs = [NSProcessInfo processInfo].environment[@"GM_CHECK_LIBRARY_DIR"];
    if (libs.length && ([name isEqual:@"lib"] || [name isEqual:@"sparse"])) in = libs;
    NSString *dir = [in stringByAppendingPathComponent:
                                                [NSString stringWithFormat:@"gm-check-%@-%@", name, [NSProcessInfo processInfo].globallyUniqueString]];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    return dir;
}

static NSData *GMFakeContent(int seed, NSUInteger size)
{
    uint8_t block[4096];
    for (int i = 0; i < 4096; i++) block[i] = (uint8_t)((seed * 7 + i * 31) & 0xff);
    NSMutableData *d = [NSMutableData dataWithCapacity:size];
    while (d.length + 4096 <= size) [d appendBytes:block length:4096];
    [d appendBytes:block length:size - d.length];
    return d;
}

/* A file written whole is not sparse, wherever it is (TMPDIR on an SMB
   share: its blocks fall short of its size); one sized past its data is,
   where the file system makes holes. */
static void checkSparse(void)
{
    NSString *dir = GMTemp(@"sparse");
    NSString *whole = [dir stringByAppendingPathComponent:@"whole.bin"], *holed = [dir stringByAppendingPathComponent:@"holed.bin"];
    NSMutableData *d = [NSMutableData dataWithLength:20000000];
    uint8_t *b = d.mutableBytes;
    uint32_t x = 2463534242u;
    for (NSUInteger i = 0; i < d.length; i++) {  // incompressible
        x ^= x << 13, x ^= x >> 17, x ^= x << 5;
        b[i] = (uint8_t)x;
    }
    [d writeToFile:whole atomically:NO];
    CHECK(GMStat(whole) && !GMStat(whole).sparse, @"a file written whole taken as sparse");
    [[d subdataWithRange:NSMakeRange(0, 1000000)] writeToFile:holed atomically:NO];
    NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:holed];
    [h truncateFileAtOffset:30000000];
    [h closeFile];
    GMEntry *e = GMStat(holed);
    if (!e.sparse) printf("gm-core-check: (no holes made here: the sparse case unchecked)\n");
    [[NSFileManager defaultManager] removeItemAtPath:dir error:NULL];
}

static GMFileStatus GMStatusOf(NSManagedObjectContext *ctx, NSString *filename)
{
    NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"GameFile"];
    r.predicate = [NSPredicate predicateWithFormat:@"filename == %@", filename];
    GMGameFile *f = [ctx executeFetchRequest:r error:NULL].firstObject;
    return f ? (GMFileStatus)f.localStatus : (GMFileStatus)-1;
}

/* Rescan and recompute the view, as the server does after a download. */
static void rescan(NSManagedObjectContext *ctx)
{
    [ctx performBlockAndWait:^{
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:ctx];
        GMLibraryFolder *folder = [ctx executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Library"] error:NULL].firstObject;
        [GMScan scanFolder:folder library:lib];
        [GMView computeForFolder:folder library:lib settings:GMSettingsIn(ctx)];
        [ctx save:NULL];
    }];
}

static NSArray<NSManagedObjectID *> *setsIn(NSManagedObjectContext *ctx, GMViewKind view, int64_t only)
{
    __block NSMutableArray *ids = [NSMutableArray array];
    [ctx performBlockAndWait:^{
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:ctx];
        for (GMGame *g in [GMView gamesInView:view search:nil library:lib]) {
            if (only && g.gogID != only) continue;
            for (GMFileSet *s in g.orderedSets) {
                if (view == GMViewUpdates ? GMCategoryUpdating(s.category) || s.category == GMCategoryGalaxy : s.category == GMCategoryNew) {
                    [ids addObject:s.objectID];
                }
            }
        }
    }];
    return ids;
}

static NSString *queueStates(NSManagedObjectContext *ctx)
{
    __block NSMutableArray *a = [NSMutableArray array];
    [ctx performBlockAndWait:^{
        for (NSManagedObject *o in ctx.registeredObjects.allObjects) [ctx refreshObject:o mergeChanges:NO];
        for (GMQueueItem *it in [ctx executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"QueueItem"] error:NULL]) {
            NSMutableArray *ms = [NSMutableArray array];
            for (GMDownload *d in it.members) [ms addObject:[NSString stringWithFormat:@"%@=%d%@", d.filename, d.state, d.note ? [@" " stringByAppendingString:d.note] : @""]];
            [a addObject:[NSString stringWithFormat:@"%@ %@ %@ [%@]", it.title, GMItemStateName(it.state), it.why ?: @"", [ms componentsJoinedByString:@", "]]];
        }
    }];
    return [a componentsJoinedByString:@"\n"];
}

/* The fake GOG told something (Tests/fake-gog.py's POST /_control), or
   asked what it counted (GET, what nil): its answer, nil if none. */
static NSDictionary *fakeControl(NSDictionary *what)
{
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[[GMHTTP fakeBase] stringByAppendingString:@"/_control"]]];
    if (what) {
        r.HTTPMethod = @"POST";
        r.HTTPBody = [NSJSONSerialization dataWithJSONObject:what options:0 error:NULL];
        [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    }
    __block NSDictionary *answer = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [[[NSURLSession sharedSession] dataTaskWithRequest:r
                                     completionHandler:^(NSData *d, NSURLResponse *response, NSError *e) {
                                         id j = d && [(NSHTTPURLResponse *)response statusCode] == 200 ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
                                         answer = [j isKindOfClass:[NSDictionary class]] ? j : nil;
                                         dispatch_semaphore_signal(done);
                                     }] resume];
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC));
    return answer;
}

static void checkDownloads(GMStore *store, GMSession *session, NSManagedObjectContext *ctx, NSString *root, NSString *data)
{
    NSFileManager *fm = [NSFileManager defaultManager];
    GMGOG *gog = [[GMGOG alloc] initWithSession:session];
    // Read-only until allowed: nothing is written
    GMSafeFS *ro = [[GMSafeFS alloc] initWithRoot:root rootID:GMFileIDOf(root) writable:NO allow:nil dataFolder:data];
    CHECK(![ro mkdir:@"Ashen_Reach/old"] && [ro.why isEqual:@"read-only"]);
    GMSafeFS *rw = [[GMSafeFS alloc] initWithRoot:root rootID:GMFileIDOf(root) writable:YES allow:nil dataFolder:data];
    CHECK(![rw mkdir:@"../escape"] && ![rw mkdir:@"new_game"], @"%@", rw.why);
    CHECK([[NSString stringWithContentsOfFile:[data stringByAppendingPathComponent:@"actions.log"] encoding:NSUTF8StringEncoding error:NULL]
              rangeOfString:@"\"refused\""].location != NSNotFound);
    GMSafeFS *inData = [[GMSafeFS alloc] initWithRoot:data rootID:GMFileIDOf(data) writable:YES allow:nil dataFolder:data];
    CHECK(!inData.writable && inData.readOnlyReason);

    [ctx performBlockAndWait:^{
        GMLibraryFolder *folder = [ctx executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Library"] error:NULL].firstObject;
        GMFileID rid = GMFileIDOf(root);
        folder.writable = YES;
        folder.rootVolume = (int64_t)rid.volume;
        folder.rootIndex = (int64_t)rid.index;
        [ctx save:NULL];
    }];

    GMQueue *queue = [[GMQueue alloc] initWithStore:store gog:gog dataFolder:data];
    [queue start];
    GMAddSum *sum = [queue addSets:setsIn(ctx, GMViewUpdates, 1001) anyFile:NO adopt:NO];
    CHECK(sum.items == 1 && sum.checks == 1 && sum.files == 1, @"%@", sum.summary);
    sum = [queue addSets:setsIn(ctx, GMViewMissing, 0) anyFile:NO adopt:NO];
    CHECK(sum.items == 2 && sum.guessed == 2, @"%@", sum.summary);  // Kestrel waits for its folder
    // The stray folder confirmed as Kestrel's: its write target
    [ctx performBlockAndWait:^{
        GMLibraryFolder *folder = [ctx executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Library"] error:NULL].firstObject;
        GMAlias *al = [NSEntityDescription insertNewObjectForEntityForName:@"Alias" inManagedObjectContext:ctx];
        al.folder = @"Kestrel Stuff";
        al.game = [[[GMLibrary alloc] initWithContext:ctx] gameWithID:1003];
        al.library = folder;
        [ctx save:NULL];
    }];
    rescan(ctx);
    sum = [queue addSets:setsIn(ctx, GMViewMissing, 1003) anyFile:NO adopt:NO];
    CHECK(sum.items == 1, @"%@", sum.summary);  // the DLC: the installer is in place (a stray's file, its size another)
    sum = [queue addSets:setsIn(ctx, GMViewUpdates, 1002) anyFile:NO adopt:YES];
    CHECK(sum.items == 1 && sum.adopted == 1, @"%@", sum.summary);
    CHECK([queue waitIdle:120], @"%@", queueStates(ctx));
    NSString *states = queueStates(ctx);
    CHECK([states rangeOfString:@" failed"].location == NSNotFound && [states rangeOfString:@" blocked"].location == NSNotFound, @"%@", states);

    NSString *ashen = [root stringByAppendingPathComponent:@"Ashen_Reach"];
    NSData *bin = [NSData dataWithContentsOfFile:[ashen stringByAppendingPathComponent:@"setup_ashen_reach_1.4.2_(71230)-1.bin"]];
    CHECK([bin isEqual:GMFakeContent(2, 12582912)], @"the reissued part, fetched: %lu bytes", (unsigned long)bin.length);
    NSArray *olds = [fm contentsOfDirectoryAtPath:[ashen stringByAppendingPathComponent:@"old"] error:NULL];
    CHECK(olds.count == 1, @"%@", olds);
    NSString *oldDir = [[ashen stringByAppendingPathComponent:@"old"] stringByAppendingPathComponent:olds.firstObject ?: @"-"];
    NSArray *oldSet = [[fm contentsOfDirectoryAtPath:oldDir error:NULL] sortedArrayUsingSelector:@selector(compare:)];
    CHECK([oldSet isEqual:(@[ @"setup_ashen_reach_1.4.2_(71230)-1.bin", @"setup_ashen_reach_1.4.2_(71230).exe" ])], @"the old set, whole: %@", oldSet);
    CHECK([[NSData dataWithContentsOfFile:[oldDir stringByAppendingPathComponent:@"setup_ashen_reach_1.4.2_(71230)-1.bin"]] length] == 1000);
    CHECK(GMSameFileID(GMFileIDOf([oldDir stringByAppendingPathComponent:@"setup_ashen_reach_1.4.2_(71230).exe"]),
                       GMFileIDOf([ashen stringByAppendingPathComponent:@"setup_ashen_reach_1.4.2_(71230).exe"])), @"the unchanged part, linked");
    CHECK(![fm fileExistsAtPath:[ashen stringByAppendingPathComponent:@"!Temp"]], @"its !Temp, made by it, removed");
    CHECK([[NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:@"Kestrel Stuff/setup_kestrel_run_night_shift_1.0.exe"]]
              isEqual:GMFakeContent(10, 60000)], @"the DLC, in its game's folder");
    CHECK([[NSData dataWithContentsOfFile:[ashen stringByAppendingPathComponent:@"ashen_reach_manual.pdf"]] isEqual:GMFakeContent(6, 240000)]);
    CHECK([[NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:@"the_brass_lantern/setup_the_brass_lantern_2.1.exe"]]
              isEqual:GMFakeContent(8, 320000)], @"Galaxy's partial, taken over and finished");

    rescan(ctx);
    [ctx performBlockAndWait:^{
        GMLibraryFolder *folder = [ctx executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Library"] error:NULL].firstObject;
        // Kestrel's installer in the stray folder is another size: an update
        CHECK(folder.countUpdates == 1 && folder.countMissing == 0, @"%d updates, %d missing", folder.countUpdates, folder.countMissing);
        GMGame *g = [[[GMLibrary alloc] initWithContext:ctx] gameWithID:1001];
        CHECK((g.views >> GMViewDownloaded) & 1);
        NSUInteger replaced = 0;
        for (GMOldFile *o in g.oldFiles) replaced += o.verdict == GMOldReplaced;
        CHECK(replaced == 2, @"%lu replaced", (unsigned long)replaced);
    }];
    CHECK([queue clearDone] == 5);
    [queue stop];

    // The old installer, recycled after its game is checked with GOG
    // again (every file named: a verdict at last): planned, then deleted
    // for good (a check never fills the user's bin)
    GMRecycle *recycle = [[GMRecycle alloc] initWithStore:store gog:gog dataFolder:data];
    NSString *why = nil;
    NSArray<GMRecycleFile *> *plan = [recycle recyclePaths:@[ @"Ashen_Reach/setup_ashen_reach_1.4.1_(70000).exe", @"Ashen_Reach/nope.exe" ]
                                                    delete:YES onlyCopy:NO run:NO error:&why];
    CHECK(plan.count == 2 && plan[0].status == GMRecycleDelete && plan[1].status == GMRecycleNotOld, @"%@ %@ %@", why,
          GMRecycleStatusName(plan.firstObject.status), plan.firstObject.note);
    CHECK([fm fileExistsAtPath:[ashen stringByAppendingPathComponent:@"setup_ashen_reach_1.4.1_(70000).exe"]], @"planned only");
    plan = [recycle recyclePaths:@[ [ashen stringByAppendingPathComponent:@"setup_ashen_reach_1.4.1_(70000).exe"] ] delete:YES onlyCopy:NO run:YES error:&why];
    CHECK(plan.count == 1 && plan[0].done, @"%@ %@", why, plan.firstObject.error);
    CHECK(![fm fileExistsAtPath:[ashen stringByAppendingPathComponent:@"setup_ashen_reach_1.4.1_(70000).exe"]], @"deleted");

    // Stopped midway, then resumed from the .download and .state: the CDN
    // stalls after the first chunk (the fake GOG holds the rest back), the
    // queue is stopped there and started again once the CDN goes on. The
    // resumed download asks only for the rest.
    NSFileManager *f = fm;
    NSString *ashenName = @"setup_ashen_reach_1.4.2_(71230)-1.bin";
    [f removeItemAtPath:[ashen stringByAppendingPathComponent:ashenName] error:NULL];
    rescan(ctx);
    CHECK(fakeControl(@{ @"stall": ashenName, @"after": @(GMChunkSize) }));
    GMQueue *slow = [[GMQueue alloc] initWithStore:store gog:gog dataFolder:data];
    [slow start];
    sum = [slow addSets:setsIn(ctx, GMViewUpdates, 1001) anyFile:NO adopt:NO];
    CHECK(sum.items == 1, @"%@", sum.summary);
    // The first chunk sent, then taken (its bytes counted as done)
    BOOL firstDone = NO;
    for (int i = 0; i < 600 && !firstDone; i++) {
        __block int64_t got = 0;
        if ([fakeControl(nil)[@"stalled"] integerValue] > 0) {
            [ctx performBlockAndWait:^{
                for (GMDownload *d in [ctx executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Download"] error:NULL]) {
                    [ctx refreshObject:d mergeChanges:NO];
                    if ([d.filename isEqual:ashenName]) got = d.bytesDone;
                }
            }];
        }
        firstDone = got >= GMChunkSize;
        if (!firstDone) [NSThread sleepForTimeInterval:0.1];
    }
    CHECK(firstDone, @"the first chunk not taken in 60 s: %@", queueStates(ctx));
    [slow stop];
    CHECK(fakeControl(@{ @"release": ashenName }));
    CHECK([f fileExistsAtPath:[ashen stringByAppendingPathComponent:@"!Temp/ashen_reach/setup_ashen_reach_1.4.2_(71230)-1.bin.download"]], @"%@", queueStates(ctx));
    [session countRequest];
    GMQueue *again = [[GMQueue alloc] initWithStore:store gog:gog dataFolder:data];
    [again start];
    CHECK([again waitIdle:120], @"%@", queueStates(ctx));
    CHECK([[NSData dataWithContentsOfFile:[ashen stringByAppendingPathComponent:@"setup_ashen_reach_1.4.2_(71230)-1.bin"]] isEqual:GMFakeContent(2, 12582912)],
          @"resumed: %@", queueStates(ctx));
    NSNumber *from = fakeControl(nil)[[@"from " stringByAppendingString:ashenName]];
    CHECK(from.longLongValue == GMChunkSize, @"resumed from byte %@, not after the first chunk", from);
    [again stop];
}

static void checkSyncAndScan(NSString *momd)
{
    if (![GMHTTP fakeBase]) {
        fprintf(stderr, "no fake GOG (GM_FAKE_GOG): the sync and scan were not checked\n");
        failures++;
        return;
    }
    NSString *data = GMTemp(@"data");
    NSError *error = nil;
    GMStore *store = [GMStore storeAtURL:[NSURL fileURLWithPath:[data stringByAppendingPathComponent:@"GOGManager.sqlite"]]
                                   model:[NSURL fileURLWithPath:momd] error:&error];
    CHECK(store, @"%@", error);
    if (!store) return;
    GMSession *session = [[GMSession alloc] initWithFolder:data];
    CHECK(!session.token);
    CHECK([session signInWithCode:@"https://embed.gog.com/on_login_success?origin=client&code=wrong" cancel:nil] != nil);
    NSString *signIn = [session signInWithCode:@"https://embed.gog.com/on_login_success?origin=client&code=fake-login-code" cancel:nil];
    CHECK(!signIn, @"%@", signIn);
    CHECK([session.token.userID isEqual:@"42"]);
    CHECK([[NSFileManager defaultManager] fileExistsAtPath:[data stringByAppendingPathComponent:@"token.json"]]);

    NSManagedObjectContext *ctx = [store newContext];
    __block GMSettings *settings = nil;
    [ctx performBlockAndWait:^{
        settings = GMSettingsIn(ctx);
        settings.languages = @"English";
        [ctx save:NULL];
    }];
    GMSync *sync = [[GMSync alloc] initWithGOG:[[GMGOG alloc] initWithSession:session] context:ctx];
    NSMutableArray *log = [NSMutableArray array];
    sync.log = ^(NSString *line) {
        @synchronized(log) {
            [log addObject:line];
        }
    };
    NSInteger failed = [sync run];
    CHECK(failed == 0, @"%ld failed: %@", (long)failed, log);

    [ctx performBlockAndWait:^{
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:ctx];
        NSArray<GMGame *> *games = lib.games;
        CHECK(games.count == 4, @"%lu games", (unsigned long)games.count);
        GMGame *ashen = [lib gameWithID:1001];
        CHECK(ashen.orderedFiles.count == 7, @"%lu files", (unsigned long)ashen.orderedFiles.count);
        // The English Windows installer, two parts, one set
        GMGameFile *exe = nil;
        for (GMGameFile *f in ashen.orderedFiles) {
            if ([f.filename isEqual:@"setup_ashen_reach_1.4.2_(71230).exe"]) exe = f;
        }
        CHECK(exe.resolved && exe.bytes == 1400000 && GMIsHex32(exe.md5) && exe.chunkCount == 1, @"%@ %lld", exe.filename, (long long)exe.bytes);
        CHECK(exe.set.members.count == 2 && [exe.set.key isEqual:@"setup_ashen_reach_1.4.2_(71230)@1.4.2"], @"%@", exe.set.key);
        // Filtered out (German, Linux): not resolved without names
        for (GMGameFile *f in ashen.orderedFiles) {
            if ([f.language isEqual:@"Deutsch"]) CHECK(!f.resolved);
        }
        // An extra, sized by HEAD
        for (GMGameFile *f in ashen.orderedFiles) {
            if (f.kind == GMKindExtra) CHECK(f.resolved && f.bytes > 0 && !f.md5, @"%@", f.name);
        }
        GMGame *kestrel = [lib gameWithID:1003];
        CHECK(kestrel.orderedProducts.count == 2 && kestrel.orderedProducts[1].isDLC);
        CHECK([kestrel.iconURL hasPrefix:@"https://images.gog.test/"], @"%@", kestrel.iconURL);
        GMGameFile *gone = [lib gameWithID:1004].orderedFiles.firstObject;
        CHECK(gone.gone && !gone.resolved, @"%@", gone.resolveError);
        NSFetchRequest *owned = [NSFetchRequest fetchRequestWithEntityName:@"OwnedProduct"];
        owned.predicate = [NSPredicate predicateWithFormat:@"gogID == 2001 AND known == YES"];
        CHECK([ctx countForFetchRequest:owned error:NULL] == 1);
        NSFetchRequest *xml = [NSFetchRequest fetchRequestWithEntityName:@"Checksum"];
        CHECK([ctx countForFetchRequest:xml error:NULL] >= 3);
    }];

    // A second sync asks for little: the details are fresh
    NSInteger before = session.requests;
    failed = [sync run];
    CHECK(failed == 0);
    CHECK(session.requests - before < 12, @"%ld requests", (long)(session.requests - before));

    // The folder
    NSString *root = GMTemp(@"lib");
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *ashenDir = [root stringByAppendingPathComponent:@"Ashen_Reach"];  // another case: the same folder
    [fm createDirectoryAtPath:ashenDir withIntermediateDirectories:YES attributes:nil error:NULL];
    [GMFakeContent(1, 1400000) writeToFile:[ashenDir stringByAppendingPathComponent:@"setup_ashen_reach_1.4.2_(71230).exe"] atomically:NO];
    [GMFakeContent(2, 1000) writeToFile:[ashenDir stringByAppendingPathComponent:@"setup_ashen_reach_1.4.2_(71230)-1.bin"] atomically:NO];
    [GMFakeContent(3, 1000) writeToFile:[ashenDir stringByAppendingPathComponent:@"setup_ashen_reach_1.4.1_(70000).exe"] atomically:NO];
    NSString *stray = [root stringByAppendingPathComponent:@"Kestrel Stuff"];
    [fm createDirectoryAtPath:stray withIntermediateDirectories:YES attributes:nil error:NULL];
    [GMFakeContent(9, 100) writeToFile:[stray stringByAppendingPathComponent:@"setup_kestrel_run_1.0.exe"] atomically:NO];
    NSString *temp = [[root stringByAppendingPathComponent:@"the_brass_lantern/!Temp"] stringByAppendingPathComponent:@"the_brass_lantern"];
    [fm createDirectoryAtPath:temp withIntermediateDirectories:YES attributes:nil error:NULL];
    [GMFakeContent(8, 320000) writeToFile:[temp stringByAppendingPathComponent:@"setup_the_brass_lantern_2.1.exe.download"] atomically:NO];
    uint8_t one[1] = { GMChunkStarted };
    [GMStateEncode([NSData dataWithBytes:one length:1]) writeToFile:[temp stringByAppendingPathComponent:@"setup_the_brass_lantern_2.1.exe.state"]
                                                         atomically:NO];

    [ctx performBlockAndWait:^{
        GMLibraryFolder *folder = [NSEntityDescription insertNewObjectForEntityForName:@"Library" inManagedObjectContext:ctx];
        folder.root = root;
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:ctx];
        CHECK([GMScan scanFolder:folder library:lib]);
        CHECK(GMStatusOf(ctx, @"setup_ashen_reach_1.4.2_(71230).exe") == GMFileOK);
        CHECK(GMStatusOf(ctx, @"setup_ashen_reach_1.4.2_(71230)-1.bin") == GMFileSize);
        CHECK(GMStatusOf(ctx, @"setup_kestrel_run_1.0.exe") == GMFileMissing);
        CHECK(GMStatusOf(ctx, @"setup_the_brass_lantern_2.1.exe") == GMFilePartial);
        GMGame *ashen = [lib gameWithID:1001];
        CHECK([ashen.folderName isEqual:@"Ashen_Reach"]);
        CHECK(ashen.oldFiles.count == 1 && [ashen.oldFiles.anyObject.name isEqual:@"setup_ashen_reach_1.4.1_(70000).exe"] &&
              ashen.oldFiles.anyObject.place == GMOldUnlisted);
        CHECK(folder.strays.count == 1 && folder.strays.anyObject.guessedGameID == 1003, @"%lu strays", (unsigned long)folder.strays.count);
        NSArray *suggested = [GMScan suggestionsForFolder:@"Kestrel Stuff" library:lib max:3];
        CHECK(suggested.count && [suggested[0] gogID] == 1003);

        // The view: English Windows installers, DLC and extras, no patches
        [GMView computeForFolder:folder library:lib settings:settings];
        GMGameFile *exe = nil, *bin = nil, *patch = nil, *manual = nil;
        for (GMGameFile *f in ashen.orderedFiles) {
            if ([f.filename hasSuffix:@").exe"] && [f.language isEqual:@"English"]) exe = f;
            if ([f.filename hasSuffix:@"-1.bin"]) bin = f;
            if (f.kind == GMKindPatch) patch = f;
            if ([f.name isEqual:@"Manual"]) manual = f;
        }
        CHECK(bin.category == GMCategoryReissue, @"%@", GMCategoryName(bin.category));
        CHECK(exe.category == GMCategoryUnverified, @"%@", GMCategoryName(exe.category));
        CHECK(!patch.wanted && manual.wanted && manual.category == GMCategoryNew);
        CHECK((ashen.views >> GMViewUpdates) & 1);
        CHECK(ashen.oldFiles.anyObject.verdict == GMOldMaybe, @"not every name is known: no verdict");
        GMGame *kestrel = [lib gameWithID:1003];
        CHECK((kestrel.views >> GMViewMissing) & 1 && kestrel.newSets == 2, @"%d", kestrel.newSets);
        GMGame *lantern = [lib gameWithID:1002];
        CHECK(lantern.category == GMCategoryGalaxy && ((lantern.views >> GMViewUpdates) & 1));
        CHECK([lib gameWithID:1004].category == GMCategoryUnresolved);
        CHECK(folder.countUpdates == 2 && folder.countMissing == 2 && folder.countAll == 4,
              @"%d %d %d", folder.countUpdates, folder.countMissing, folder.countAll);
        GMActionSum *update = [GMView actionForView:GMViewUpdates games:[GMView gamesInView:GMViewUpdates search:nil library:lib]];
        CHECK(update.sets == 1 && update.files == 1 && update.bytes == 12582912 && update.galaxy == 1,
              @"%ld sets %ld files %lld bytes %ld galaxy", (long)update.sets, (long)update.files, (long long)update.bytes, (long)update.galaxy);
        CHECK([GMView gamesInView:GMViewAll search:@"brass" library:lib].count == 1);
        CHECK([GMExtraLanguages(@"Manual (PL, HU)") isEqual:(@[ @"Polish", @"Hungarian" ])]);
        CHECK([GMExtraLanguages(@"Language Patch - Polish") isEqual:@[ @"Polish" ]]);
        CHECK([GMExtraLanguages(@"Spellbook DE") isEqual:@[ @"German" ]] && !GMExtraLanguages(@"Spellbook de").count);
        CHECK([GMExtraLanguages(@"Making of (original game, English, Linux)") isEqual:@[ @"English" ]]);
        CHECK(GMAudioFormats(@"soundtrack_flac_24bit.zip") == GMAudioFLAC);
        [ctx save:NULL];
    }];

    checkDownloads(store, session, ctx, root, data);
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        if (argc < 2) {
            fprintf(stderr, "usage: gm-core-check <GOGManager.momd>\n");
            return 2;
        }
        checkBase();
        checkMD5();
        checkChecksum();
        checkState();
        checkSparse();
        checkSyncAndScan([NSString stringWithUTF8String:argv[1]]);
        if (failures) {
            fprintf(stderr, "gm-core-check: %d failed\n", failures);
            return 1;
        }
        printf("gm-core-check: all passed\n");
    }
    return 0;
}
