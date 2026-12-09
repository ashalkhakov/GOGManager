// GMCoreTests: the core checked, piece by piece (GMCoreTests), a store
// made with the model's first version migrated (GMMigrationTests), then a
// sync, a scan and the downloads against the fake GOG (GMLibraryTests:
// Tests/fake-gog.py, at GM_FAKE_GOG, one test, each step on what the one
// before it left).
//
//   GM_MOMD=<GOGManager.momd> Tests/with-fake-gog.sh xctest GMCoreTests.bundle
//
// This is free and unencumbered software released into the public domain.

#import <XCTest/XCTest.h>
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

/* The model the tests open: GM_MOMD (make check sets it). */
static NSString *GMMomd(void)
{
    return [NSProcessInfo processInfo].environment[@"GM_MOMD"];
}

@interface GMCoreTests : XCTestCase
@end

@implementation GMCoreTests

- (void)testBase
{
    XCTAssertTrue(GMSafeName(@"setup_game_1.0.exe"));
    XCTAssertTrue(GMSafeName(@"café.pdf"));
    for (NSString *bad in @[ @"", @".", @"..", @"a/b", @"a\\b", @"a:b", @"name.", @"name ", @"CON", @"con.txt", @"COM1", @"lpt9.log",
                             @"PROGRA~1", @"a\tb", @"q?" ]) {
        XCTAssertTrue(!GMSafeName(bad), @"%@", bad);
    }
    XCTAssertTrue(!GMSafeName([@"" stringByPaddingToLength:256 withString:@"a" startingAtIndex:0]));
    XCTAssertTrue(GMOldDate(@"2024-05-01"));
    XCTAssertTrue(GMOldDate(@"2024-05-01-2"));
    XCTAssertTrue(!GMOldDate(@"2024-05-01-1"));
    XCTAssertTrue(!GMOldDate(@"2024-5-01"));
    XCTAssertTrue([GMFold(@"Setup_ÄB.EXE") isEqual:@"setup_Äb.exe"]);
    GMContentRange r = GMParseContentRange(@"bytes 0-99/23728");
    XCTAssertTrue(r.ok && r.begin == 0 && r.end == 99 && r.total == 23728);
    XCTAssertTrue(!GMParseContentRange(@"bytes 5-4/10").ok);
    XCTAssertTrue(!GMParseContentRange(@"bytes 0-10/10").ok);
    XCTAssertTrue(GMParseHTTPDate(@"Sun, 06 Nov 1994 08:49:37 GMT") == 784111777000LL);
    XCTAssertTrue(GMRetryAfter(@"120", 0) == 120000);
    XCTAssertTrue(GMRetryAfter(@"99999999999999999", 0) == GMDay, @"a huge Retry-After, bounded before it is multiplied");
    XCTAssertTrue(GMRetryAfter(@"Sun, 06 Nov 1994 08:49:37 GMT", 784111770000LL) == 7000);
    XCTAssertTrue([GMLoginCode(@"https://embed.gog.com/on_login_success?origin=client&code=ab%2Bc") isEqual:@"ab+c"]);
    XCTAssertTrue(GMLoginCode(@"https://evil.example/on_login_success?code=x") == nil);
    XCTAssertTrue([GMQueryParam(@"https://x/y?a=1&b=2#c", @"b") isEqual:@"2"]);
    XCTAssertTrue([GMURLBasename(@"https://cdn/x/setup%20a.exe?sig=1") isEqual:@"setup%20a.exe"]);
    XCTAssertTrue([GMURLSlug(@"/downloads/ashen_reach/en1installer0") isEqual:@"ashen_reach"]);
    XCTAssertTrue(GMGOGHost(@"https://embed.gog.com/x") && !GMGOGHost(@"https://embed.gog.com.evil/x") && !GMGOGHost(@"https://cdn.gog.com/x"));
    XCTAssertTrue([GMHumanBytes(512) isEqual:@"512 B"] && [GMHumanBytes(1500000) isEqual:@"1.5 MB"]);
    XCTAssertTrue(GMLikeness(GMSquash(@"Heroes_3 HD"), GMSquash(@"heroes3hd")) == 100);
}

- (void)testMD5
{
    XCTAssertTrue([[GMMD5 hexOfData:[NSData data]] isEqual:@"d41d8cd98f00b204e9800998ecf8427e"]);
    XCTAssertTrue([[GMMD5 hexOfData:[@"The quick brown fox jumps over the lazy dog" dataUsingEncoding:NSUTF8StringEncoding]]
              isEqual:@"9e107d9d372bb6826bd81d3542a419d6"]);
    GMMD5 *m = [[GMMD5 alloc] init];
    for (int i = 0; i < 1000; i++) [m update:"0123456789" length:10];
    NSMutableData *all = [NSMutableData data];
    for (int i = 0; i < 1000; i++) [all appendBytes:"0123456789" length:10];
    XCTAssertTrue([[m hexDigest] isEqual:[GMMD5 hexOfData:all]]);
}

- (void)testChecksum
{
    NSString *ok = @"<file name=\"a.exe\" available=\"1\" notavailablemsg=\"\" md5=\"0123456789abcdef0123456789abcdef\" chunks=\"2\" "
                   @"timestamp=\"2024-01-01 00:00:00\" total_size=\"10485770\">\n"
                   @"<chunk id=\"0\" from=\"0\" to=\"10485759\" method=\"md5\">0123456789abcdef0123456789abcdef</chunk>\n"
                   @"<chunk id=\"1\" from=\"10485760\" to=\"10485769\" method=\"md5\">fedcba9876543210fedcba9876543210</chunk>\n</file>";
    GMChecksum *c = [GMChecksum checksumWithXML:[ok dataUsingEncoding:NSUTF8StringEncoding]];
    XCTAssertTrue(c.valid && !c.error && c.size == 10485770 && c.chunks.count == 2 && [c.name isEqual:@"a.exe"], @"%@", c.error);
    NSString *gap = [ok stringByReplacingOccurrencesOfString:@"from=\"10485760\"" withString:@"from=\"10485761\""];
    XCTAssertTrue(![GMChecksum checksumWithXML:[gap dataUsingEncoding:NSUTF8StringEncoding]].valid);
    NSString *cut = [ok substringToIndex:ok.length - 10];
    XCTAssertTrue(![GMChecksum checksumWithXML:[cut dataUsingEncoding:NSUTF8StringEncoding]].valid);
    NSString *gone = [ok stringByReplacingOccurrencesOfString:@"available=\"1\"" withString:@"available=\"0\""];
    GMChecksum *g = [GMChecksum checksumWithXML:[gone dataUsingEncoding:NSUTF8StringEncoding]];
    XCTAssertTrue(g.valid && !g.offered && g.error);
}

- (void)testState
{
    uint8_t states[3] = { GMChunkDone, GMChunkStarted, GMChunkTodo };
    NSData *enc = GMStateEncode([NSData dataWithBytes:states length:3]);
    const uint8_t want[] = { 2, 3, 0, 0, 0, 2, 1, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0 };
    XCTAssertTrue([enc isEqual:[NSData dataWithBytes:want length:sizeof want]]);
    BOOL plain = NO;
    NSData *dec = GMStateDecode(enc, &plain);
    XCTAssertTrue(dec.length == 3 && plain && ((const uint8_t *)dec.bytes)[0] == GMChunkDone && ((const uint8_t *)dec.bytes)[1] == GMChunkTodo);
    XCTAssertTrue(!GMStateDecode([NSData dataWithBytes:want length:sizeof want - 1], NULL));
    GMPartial p = GMPartialOf(enc, 100);
    XCTAssertTrue(p.valid && p.chunks == 3 && p.done == 1);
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
- (void)testSparse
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
    XCTAssertTrue(GMStat(whole) && !GMStat(whole).sparse, @"a file written whole taken as sparse");
    [[d subdataWithRange:NSMakeRange(0, 1000000)] writeToFile:holed atomically:NO];
    NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:holed];
    [h truncateFileAtOffset:30000000];
    [h closeFile];
    GMEntry *e = GMStat(holed);
    if (!e.sparse) printf("GMCoreTests: (no holes made here: the sparse case unchecked)\n");
    [[NSFileManager defaultManager] removeItemAtPath:dir error:NULL];
}

@end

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
        [GMView computeForFolder:folder library:lib settings:[GMSettings inContext:ctx]];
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

/* A store made with the first model (before QueueItem.shares) opens with
   the current one, migrated, its queue kept. */
@interface GMMigrationTests : XCTestCase
@end

@implementation GMMigrationTests

- (void)testMigration
{
    NSString *momd = GMMomd();
    XCTAssertTrue(momd.length, @"no model: GM_MOMD");
    if (!momd.length) return;
    NSString *data = GMTemp(@"migrate");
    NSURL *url = [NSURL fileURLWithPath:[data stringByAppendingPathComponent:@"GOGManager.sqlite"]];
    NSError *error = nil;
    @autoreleasepool {
        GMStore *old = [GMStore storeAtURL:url model:[NSURL fileURLWithPath:[momd stringByAppendingPathComponent:@"GOGManager.mom"]] error:&error];
        XCTAssertTrue(old && !((NSEntityDescription *)old.model.entitiesByName[@"QueueItem"]).attributesByName[@"shares"], @"the first model: %@", error);
        if (!old) return;
        NSManagedObjectContext *ctx = [old newContext];
        [ctx performBlockAndWait:^{
            NSManagedObject *it = [NSEntityDescription insertNewObjectForEntityForName:@"QueueItem" inManagedObjectContext:ctx];
            [it setValue:@41 forKey:@"itemID"];
            [it setValue:@"Ashen Reach" forKey:@"title"];
            NSError *e = nil;
            XCTAssertTrue([ctx save:&e], @"%@", e);
        }];
        for (NSPersistentStore *ps in old.coordinator.persistentStores) [old.coordinator removePersistentStore:ps error:NULL];
    }
    GMStore *store = [GMStore storeAtURL:url model:[NSURL fileURLWithPath:momd] error:&error];
    XCTAssertTrue(store && ((NSEntityDescription *)store.model.entitiesByName[@"QueueItem"]).attributesByName[@"shares"], @"migrated: %@", error);
    if (!store) return;
    NSManagedObjectContext *ctx = [store newContext];
    [ctx performBlockAndWait:^{
        NSArray<GMQueueItem *> *items = [ctx executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"QueueItem"] error:NULL];
        XCTAssertTrue(items.count == 1 && items[0].itemID == 41 && [items[0].title isEqual:@"Ashen Reach"] && !items[0].shares, @"%lu items",
              (unsigned long)items.count);
        items.firstObject.shares = @"7";
        NSError *e = nil;
        XCTAssertTrue([ctx save:&e], @"%@", e);
    }];
    for (NSPersistentStore *ps in store.coordinator.persistentStores) [store.coordinator removePersistentStore:ps error:NULL];
}

/* A store made with the second model (before Install) opens with the
   current one, its queue kept, and takes a machine's installs. */
- (void)testMigrationFromSecond
{
    NSString *momd = GMMomd();
    XCTAssertTrue(momd.length, @"no model: GM_MOMD");
    if (!momd.length) return;
    NSString *data = GMTemp(@"migrate2");
    NSURL *url = [NSURL fileURLWithPath:[data stringByAppendingPathComponent:@"GOGManager.sqlite"]];
    NSError *error = nil;
    @autoreleasepool {
        GMStore *old = [GMStore storeAtURL:url model:[NSURL fileURLWithPath:[momd stringByAppendingPathComponent:@"GOGManager2.mom"]] error:&error];
        XCTAssertTrue(old && !old.model.entitiesByName[@"Install"], @"the second model: %@", error);
        if (!old) return;
        NSManagedObjectContext *ctx = [old newContext];
        [ctx performBlockAndWait:^{
            NSManagedObject *it = [NSEntityDescription insertNewObjectForEntityForName:@"QueueItem" inManagedObjectContext:ctx];
            [it setValue:@42 forKey:@"itemID"];
            [it setValue:@"Kestrel Run" forKey:@"title"];
            [it setValue:@"7" forKey:@"shares"];
            NSError *e = nil;
            XCTAssertTrue([ctx save:&e], @"%@", e);
        }];
        for (NSPersistentStore *ps in old.coordinator.persistentStores) [old.coordinator removePersistentStore:ps error:NULL];
    }
    GMStore *store = [GMStore storeAtURL:url model:[NSURL fileURLWithPath:momd] error:&error];
    XCTAssertTrue(store && store.model.entitiesByName[@"Install"], @"migrated: %@", error);
    if (!store) return;
    NSManagedObjectContext *ctx = [store newContext];
    [ctx performBlockAndWait:^{
        NSArray<GMQueueItem *> *items = [GMQueueItem allIn:ctx];
        XCTAssertTrue(items.count == 1 && items[0].itemID == 42 && [items[0].shares isEqual:@"7"], @"%lu items", (unsigned long)items.count);
        NSArray *records = @[ @{ @"id": @1207658924, @"name": @"Kestrel Run", @"path": @"C:\\Games\\Kestrel Run" } ];
        XCTAssertTrue([GMInstall replaceForMachine:@"m1" name:@"den" os:@"windows" records:records in:ctx]);
        NSError *e = nil;
        XCTAssertTrue([ctx save:&e], @"%@", e);
        NSArray *names = [GMInstall machineNamesHaving:1207658924 among:[ctx executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Install"] error:NULL] except:nil];
        XCTAssertEqualObjects(names, @[ @"den" ]);
    }];
    for (NSPersistentStore *ps in store.coordinator.persistentStores) [store.coordinator removePersistentStore:ps error:NULL];
}

@end

@interface GMLibraryTests : XCTestCase
@end

@implementation GMLibraryTests

- (void)checkDownloads:(GMStore *)store session:(GMSession *)session context:(NSManagedObjectContext *)ctx root:(NSString *)root data:(NSString *)data
{
    NSFileManager *fm = [NSFileManager defaultManager];
    GMGOG *gog = [[GMGOG alloc] initWithSession:session];
    // Read-only until allowed: nothing is written
    GMSafeFS *ro = [[GMSafeFS alloc] initWithRoot:root rootID:GMFileIDOf(root) writable:NO allow:nil dataFolder:data];
    XCTAssertTrue(![ro mkdir:@"Ashen_Reach/old"] && [ro.why isEqual:@"read-only"]);
    GMSafeFS *rw = [[GMSafeFS alloc] initWithRoot:root rootID:GMFileIDOf(root) writable:YES allow:nil dataFolder:data];
    XCTAssertTrue(![rw mkdir:@"../escape"] && ![rw mkdir:@"new_game"], @"%@", rw.why);
    XCTAssertTrue([[NSString stringWithContentsOfFile:[data stringByAppendingPathComponent:@"actions.log"] encoding:NSUTF8StringEncoding error:NULL]
              rangeOfString:@"\"refused\""].location != NSNotFound);
    GMSafeFS *inData = [[GMSafeFS alloc] initWithRoot:data rootID:GMFileIDOf(data) writable:YES allow:nil dataFolder:data];
    XCTAssertTrue(!inData.writable && inData.readOnlyReason);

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
    XCTAssertTrue(sum.items == 1 && sum.checks == 1 && sum.files == 1, @"%@", sum.summary);
    sum = [queue addSets:setsIn(ctx, GMViewMissing, 0) anyFile:NO adopt:NO];
    XCTAssertTrue(sum.items == 3 && sum.guessed == 2, @"%@", sum.summary);  // Kestrel waits for its folder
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
    XCTAssertTrue(sum.items == 1, @"%@", sum.summary);  // the DLC: the installer is in place (a stray's file, its size another)
    sum = [queue addSets:setsIn(ctx, GMViewUpdates, 1002) anyFile:NO adopt:YES];
    XCTAssertTrue(sum.items == 1 && sum.adopted == 1, @"%@", sum.summary);
    XCTAssertTrue([queue waitIdle:120], @"%@", queueStates(ctx));
    NSString *states = queueStates(ctx);
    XCTAssertTrue([states rangeOfString:@" failed"].location == NSNotFound && [states rangeOfString:@" blocked"].location == NSNotFound, @"%@", states);

    NSString *ashen = [root stringByAppendingPathComponent:@"Ashen_Reach"];
    NSData *bin = [NSData dataWithContentsOfFile:[ashen stringByAppendingPathComponent:@"setup_ashen_reach_1.4.2_(71230)-1.bin"]];
    XCTAssertTrue([bin isEqual:GMFakeContent(2, 12582912)], @"the reissued part, fetched: %lu bytes", (unsigned long)bin.length);
    NSArray *olds = [fm contentsOfDirectoryAtPath:[ashen stringByAppendingPathComponent:@"old"] error:NULL];
    XCTAssertTrue(olds.count == 1, @"%@", olds);
    NSString *oldDir = [[ashen stringByAppendingPathComponent:@"old"] stringByAppendingPathComponent:olds.firstObject ?: @"-"];
    NSArray *oldSet = [[fm contentsOfDirectoryAtPath:oldDir error:NULL] sortedArrayUsingSelector:@selector(compare:)];
    XCTAssertTrue([oldSet isEqual:(@[ @"setup_ashen_reach_1.4.2_(71230)-1.bin", @"setup_ashen_reach_1.4.2_(71230).exe" ])], @"the old set, whole: %@", oldSet);
    XCTAssertTrue([[NSData dataWithContentsOfFile:[oldDir stringByAppendingPathComponent:@"setup_ashen_reach_1.4.2_(71230)-1.bin"]] length] == 1000);
    XCTAssertTrue(GMSameFileID(GMFileIDOf([oldDir stringByAppendingPathComponent:@"setup_ashen_reach_1.4.2_(71230).exe"]),
                       GMFileIDOf([ashen stringByAppendingPathComponent:@"setup_ashen_reach_1.4.2_(71230).exe"])), @"the unchanged part, linked");
    XCTAssertTrue(![fm fileExistsAtPath:[ashen stringByAppendingPathComponent:@"!Temp"]], @"its !Temp, made by it, removed");
    XCTAssertTrue([[NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:@"Kestrel Stuff/setup_kestrel_run_night_shift_1.0.exe"]]
              isEqual:GMFakeContent(10, 60000)], @"the DLC, in its game's folder");
    XCTAssertTrue([[NSData dataWithContentsOfFile:[ashen stringByAppendingPathComponent:@"ashen_reach_manual.pdf"]] isEqual:GMFakeContent(6, 240000)]);
    XCTAssertTrue([[NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:@"the_brass_lantern/setup_the_brass_lantern_2.1.exe"]]
              isEqual:GMFakeContent(8, 320000)], @"Galaxy's partial, taken over and finished");

    rescan(ctx);
    [ctx performBlockAndWait:^{
        GMLibraryFolder *folder = [ctx executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Library"] error:NULL].firstObject;
        // Kestrel's installer in the stray folder is another size: an update
        XCTAssertTrue(folder.countUpdates == 1 && folder.countMissing == 0, @"%d updates, %d missing", folder.countUpdates, folder.countMissing);
        GMGame *g = [[[GMLibrary alloc] initWithContext:ctx] gameWithID:1001];
        XCTAssertTrue((g.views >> GMViewDownloaded) & 1);
        NSUInteger replaced = 0;
        for (GMOldFile *o in g.oldFiles) replaced += o.verdict == GMOldReplaced;
        XCTAssertTrue(replaced == 2, @"%lu replaced", (unsigned long)replaced);
    }];

    // A finished set's file deleted: the set may be queued again, its done
    // item no longer saying it is already there
    NSString *orchard = [root stringByAppendingPathComponent:@"glass_orchard/setup_glass_orchard_1.1_(german).exe"];
    XCTAssertTrue([[NSData dataWithContentsOfFile:orchard] isEqual:GMFakeContent(12, 70000)], @"the fallback language's installer");
    NSString *orchardBin = [root stringByAppendingPathComponent:@"glass_orchard/glass_orchard_1.1_data.bin"];
    XCTAssertTrue([[NSData dataWithContentsOfFile:orchardBin] isEqual:GMFakeContent(14, 50000)], @"its second part");
    [fm removeItemAtPath:orchard error:NULL];
    [fm removeItemAtPath:orchardBin error:NULL];
    rescan(ctx);
    sum = [queue addSets:setsIn(ctx, GMViewMissing, 1005) anyFile:NO adopt:NO];
    XCTAssertTrue(sum.items == 1 && sum.queued == 0, @"queued again once deleted: %@", sum.summary);
    XCTAssertTrue([queue waitIdle:120], @"%@", queueStates(ctx));
    XCTAssertTrue([[NSData dataWithContentsOfFile:orchard] isEqual:GMFakeContent(12, 70000)], @"fetched again: %@", queueStates(ctx));
    XCTAssertTrue([queue clearDone] == 7);

    [queue stop];

    // The old installer, recycled after its game is checked with GOG
    // again (every file named: a verdict at last): planned, then deleted
    // for good (a check never fills the user's bin)
    // Every other game's files named first (Glass Orchard's French one is
    // outside the filter): an old file's verdict needs every name known
    GMSync *naming = [[GMSync alloc] initWithGOG:gog context:ctx];
    naming.names = YES;
    XCTAssertTrue([naming run] == 0);

    // Two sets with the same file (the shared second part of Glass
    // Orchard's German and French installers): fetched once, by the first
    // item, which the second records. The first removed, the second is
    // blocked, not left to finish without that file.
    [fm removeItemAtPath:orchard error:NULL];
    [fm removeItemAtPath:orchardBin error:NULL];
    rescan(ctx);
    // Glass Orchard's every language resolved (the French set is outside
    // the filter: queued as any file)
    GMSync *every = [[GMSync alloc] initWithGOG:gog context:ctx];
    every.filter = [[GMFilter alloc] init];
    every.onlyGames = [NSSet setWithObject:@1005];
    XCTAssertTrue([every run] == 0);
    GMQueue *shared = [[GMQueue alloc] initWithStore:store gog:gog dataFolder:data];
    [shared start];
    [shared pauseAll:YES];
    __block NSManagedObjectID *german = nil, *french = nil;
    [ctx performBlockAndWait:^{
        for (GMFileSet *set in [[[GMLibrary alloc] initWithContext:ctx] gameWithID:1005].orderedSets) {
            NSString *first = set.orderedMembers.firstObject.filename;
            if (set.orderedMembers.count != 2) continue;
            if ([first isEqual:@"setup_glass_orchard_1.1_(german).exe"]) german = set.objectID;
            if ([first isEqual:@"setup_glass_orchard_1.1_(french).exe"]) french = set.objectID;
        }
    }];
    XCTAssertTrue(german && french, @"Glass Orchard's two-part sets");
    sum = [shared addSets:german ? @[ german ] : @[] anyFile:NO adopt:NO];
    XCTAssertTrue(sum.items == 1 && sum.files == 2, @"%@", sum.summary);
    sum = [shared addSets:french ? @[ french ] : @[] anyFile:YES adopt:NO];
    XCTAssertTrue(sum.items == 1 && sum.files == 1, @"the shared part left to the German item: %@", sum.summary);
    __block int64_t germanItem = 0, frenchItem = 0;
    __block NSString *shares = nil;
    [ctx performBlockAndWait:^{
        for (GMQueueItem *it in [ctx executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"QueueItem"] error:NULL]) {
            [ctx refreshObject:it mergeChanges:NO];
            if (it.gameID != 1005 || it.state == GMItemDone) continue;
            if (it.members.count == 2) germanItem = it.itemID;
            if (it.members.count == 1) {
                frenchItem = it.itemID;
                shares = it.shares;
            }
        }
    }];
    NSString *germanID = [NSString stringWithFormat:@"%lld", (long long)germanItem];
    XCTAssertTrue(germanItem && frenchItem && [shares isEqual:germanID], @"shares %@ (German item %@)", shares, germanID);
    XCTAssertTrue(![shared removeItem:germanItem]);
    XCTAssertTrue([shared waitIdle:120], @"%@", queueStates(ctx));
    __block GMItemState frenchState = 0;
    __block NSString *frenchWhy = nil;
    [ctx performBlockAndWait:^{
        for (GMQueueItem *it in [ctx executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"QueueItem"] error:NULL]) {
            [ctx refreshObject:it mergeChanges:NO];
            if (it.itemID != frenchItem) continue;
            frenchState = it.state;
            frenchWhy = it.why;
        }
    }];
    XCTAssertTrue(frenchState == GMItemBlocked && [frenchWhy rangeOfString:@"was fetching some of its files and was removed"].location != NSNotFound,
          @"the French item, its shared part's fetcher removed: %@", queueStates(ctx));
    XCTAssertTrue(![shared removeItem:frenchItem]);
    [shared pauseAll:NO];
    XCTAssertTrue([shared waitIdle:120], @"%@", queueStates(ctx));
    // The German set fetched again, for the checks that follow
    sum = [shared addSets:german ? @[ german ] : @[] anyFile:NO adopt:NO];
    XCTAssertTrue(sum.items == 1, @"%@", sum.summary);
    XCTAssertTrue([shared waitIdle:120], @"%@", queueStates(ctx));
    XCTAssertTrue([[NSData dataWithContentsOfFile:orchardBin] isEqual:GMFakeContent(14, 50000)], @"%@", queueStates(ctx));
    XCTAssertTrue([shared clearDone] == 1, @"%@", queueStates(ctx));
    [shared stop];

    GMRecycle *recycle = [[GMRecycle alloc] initWithStore:store gog:gog dataFolder:data];
    NSString *why = nil;
    NSArray<GMRecycleFile *> *plan = [recycle recyclePaths:@[ @"Ashen_Reach/setup_ashen_reach_1.4.1_(70000).exe", @"Ashen_Reach/nope.exe" ]
                                                    delete:YES onlyCopy:NO run:NO error:&why];
    XCTAssertTrue(plan.count == 2 && plan[0].status == GMRecycleDelete && plan[1].status == GMRecycleNotOld, @"%@ %@ %@", why,
          GMRecycleStatusName(plan.firstObject.status), plan.firstObject.note);
    XCTAssertTrue([fm fileExistsAtPath:[ashen stringByAppendingPathComponent:@"setup_ashen_reach_1.4.1_(70000).exe"]], @"planned only");
    plan = [recycle recyclePaths:@[ [ashen stringByAppendingPathComponent:@"setup_ashen_reach_1.4.1_(70000).exe"] ] delete:YES onlyCopy:NO run:YES error:&why];
    XCTAssertTrue(plan.count == 1 && plan[0].done, @"%@ %@", why, plan.firstObject.error);
    XCTAssertTrue(![fm fileExistsAtPath:[ashen stringByAppendingPathComponent:@"setup_ashen_reach_1.4.1_(70000).exe"]], @"deleted");
    // Its only old files now the set archived in old/<date>/: still in the
    // Old view, and counted
    rescan(ctx);
    [ctx performBlockAndWait:^{
        GMLibraryFolder *folder = [ctx executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Library"] error:NULL].firstObject;
        GMGame *g = [[[GMLibrary alloc] initWithContext:ctx] gameWithID:1001];
        XCTAssertTrue((g.views >> GMViewOld) & 1 && g.oldCount == 2 && folder.countOld == 2, @"Old: %d, %d files, %d counted", (g.views >> GMViewOld) & 1,
              g.oldCount, folder.countOld);
    }];

    // Stopped midway, then resumed from the .download and .state: the CDN
    // stalls after the first chunk (the fake GOG holds the rest back), the
    // queue is stopped there and started again once the CDN goes on. The
    // resumed download asks only for the rest.
    NSFileManager *f = fm;
    NSString *ashenName = @"setup_ashen_reach_1.4.2_(71230)-1.bin";
    [f removeItemAtPath:[ashen stringByAppendingPathComponent:ashenName] error:NULL];
    rescan(ctx);
    XCTAssertTrue(fakeControl(@{ @"stall": ashenName, @"after": @(GMChunkSize) }));
    GMQueue *slow = [[GMQueue alloc] initWithStore:store gog:gog dataFolder:data];
    [slow start];
    sum = [slow addSets:setsIn(ctx, GMViewUpdates, 1001) anyFile:NO adopt:NO];
    XCTAssertTrue(sum.items == 1, @"%@", sum.summary);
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
    XCTAssertTrue(firstDone, @"the first chunk not taken in 60 s: %@", queueStates(ctx));
    [slow stop];
    XCTAssertTrue(fakeControl(@{ @"release": ashenName }));
    XCTAssertTrue([f fileExistsAtPath:[ashen stringByAppendingPathComponent:@"!Temp/ashen_reach/setup_ashen_reach_1.4.2_(71230)-1.bin.download"]], @"%@", queueStates(ctx));
    [session countRequest];
    GMQueue *again = [[GMQueue alloc] initWithStore:store gog:gog dataFolder:data];
    [again start];
    XCTAssertTrue([again waitIdle:120], @"%@", queueStates(ctx));
    XCTAssertTrue([[NSData dataWithContentsOfFile:[ashen stringByAppendingPathComponent:@"setup_ashen_reach_1.4.2_(71230)-1.bin"]] isEqual:GMFakeContent(2, 12582912)],
          @"resumed: %@", queueStates(ctx));
    NSNumber *from = fakeControl(nil)[[@"from " stringByAppendingString:ashenName]];
    XCTAssertTrue(from.longLongValue == GMChunkSize, @"resumed from byte %@, not after the first chunk", from);
    [again stop];

    // Finalize's last look at GOG fails on the network (503): the item is
    // held and tried again, not failed
    GMJobMember *kept = [[GMJobMember alloc] init];
    kept.state = GMMemberKeep;
    kept.record = [[GMRecord alloc] init];
    kept.record.item = 99;
    kept.record.file = @"setup_glass_orchard_1.1_(german).exe";
    kept.record.url = @"/downloads/glass_orchard/de1installer0";
    kept.record.bytes = 70000;
    kept.record.md5 = [GMMD5 hexOfData:GMFakeContent(12, 70000)];
    GMJobItem *job = [[GMJobItem alloc] init];
    job.itemID = 99;
    job.gameID = 1005;
    job.folder = job.slug = @"glass_orchard";
    job.members = @[ kept ];
    XCTAssertTrue(fakeControl(@{ @"fail": @"glass_orchard/de1installer0", @"status": @503, @"times": @1 }));
    GMFinalize *fin = [[GMFinalize alloc] initWithGOG:gog fs:rw owned:[NSSet set] cancel:nil];
    fin.savePlan = ^BOOL(NSString *plan) {
        return YES;
    };
    GMItemOutcome out = [fin finalize:job removeFolders:NO];
    XCTAssertTrue(out == GMItemOutHeld, @"a network failure while rechecking: outcome %ld, %@", (long)out, fin.error);

    // Reconcile finds a staged file whose record was lost, and can't hash
    // it to the end (stopped here; a file another program holds, a read
    // error): the member's record stays, and the item is held
    NSString *tempDir = [root stringByAppendingPathComponent:@"glass_orchard/!Temp/glass_orchard"];
    [fm createDirectoryAtPath:tempDir withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *stagedPath = [tempDir stringByAppendingPathComponent:@"setup_glass_orchard_1.1_(french).exe"];
    [GMFakeContent(13, 70000) writeToFile:stagedPath atomically:NO];
    GMJobMember *lost = [[GMJobMember alloc] init];
    lost.state = GMMemberDownloaded;
    lost.record = [[GMRecord alloc] init];
    lost.record.item = 98;
    lost.record.file = stagedPath.lastPathComponent;
    lost.record.url = @"/downloads/glass_orchard/fr1installer0";
    lost.record.bytes = 70000;
    lost.record.part = GMFileIDOf(stagedPath);  // its part, renamed to its name: staged
    job.itemID = 98;
    job.members = @[ lost ];
    GMCancel *stop = [[GMCancel alloc] init];
    [stop stop];
    GMFinalize *rec = [[GMFinalize alloc] initWithGOG:gog fs:rw owned:[NSSet set] cancel:stop];
    __block NSUInteger saved = 0;
    rec.saveRecord = ^BOOL(GMRecord *r) {
        saved++;
        return YES;
    };
    out = [rec reconcile:job];
    XCTAssertTrue(out == GMItemOutHeld && lost.record.part.ok && lost.state == GMMemberDownloaded && !saved,
          @"a staged file not hashed: outcome %ld, part %d, state %d, %lu saved", (long)out, lost.record.part.ok, lost.state, (unsigned long)saved);
    XCTAssertTrue([fm fileExistsAtPath:stagedPath], @"the staged file kept");
    [fm removeItemAtPath:[root stringByAppendingPathComponent:@"glass_orchard/!Temp"] error:NULL];
}


- (void)testSyncScanAndDownloads
{
    XCTAssertTrue([GMHTTP fakeBase], @"no fake GOG (GM_FAKE_GOG): Tests/with-fake-gog.sh runs it");
    NSString *momd = GMMomd();
    XCTAssertTrue(momd.length, @"no model: GM_MOMD");
    if (![GMHTTP fakeBase] || !momd.length) return;
    NSString *data = GMTemp(@"data");
    NSError *error = nil;
    GMStore *store = [GMStore storeAtURL:[NSURL fileURLWithPath:[data stringByAppendingPathComponent:@"GOGManager.sqlite"]]
                                   model:[NSURL fileURLWithPath:momd] error:&error];
    XCTAssertTrue(store, @"%@", error);
    if (!store) return;
    GMSession *session = [[GMSession alloc] initWithFolder:data];
    XCTAssertTrue(!session.token);
    XCTAssertTrue([session signInWithCode:@"https://embed.gog.com/on_login_success?origin=client&code=wrong" cancel:nil] != nil);
    NSString *signIn = [session signInWithCode:@"https://embed.gog.com/on_login_success?origin=client&code=fake-login-code" cancel:nil];
    XCTAssertTrue(!signIn, @"%@", signIn);
    XCTAssertTrue([session.token.userID isEqual:@"42"]);
    XCTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:[data stringByAppendingPathComponent:@"token.json"]]);

    NSManagedObjectContext *ctx = [store newContext];
    __block GMSettings *settings = nil;
    [ctx performBlockAndWait:^{
        settings = [GMSettings inContext:ctx];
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
    XCTAssertTrue(failed == 0, @"%ld failed: %@", (long)failed, log);

    [ctx performBlockAndWait:^{
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:ctx];
        NSArray<GMGame *> *games = lib.games;
        XCTAssertTrue(games.count == 5, @"%lu games", (unsigned long)games.count);
        GMGame *ashen = [lib gameWithID:1001];
        XCTAssertTrue(ashen.orderedFiles.count == 7, @"%lu files", (unsigned long)ashen.orderedFiles.count);
        // The English Windows installer, two parts, one set
        GMGameFile *exe = nil;
        for (GMGameFile *f in ashen.orderedFiles) {
            if ([f.filename isEqual:@"setup_ashen_reach_1.4.2_(71230).exe"]) exe = f;
        }
        XCTAssertTrue(exe.resolved && exe.bytes == 1400000 && GMIsHex32(exe.md5) && exe.chunkCount == 1, @"%@ %lld", exe.filename, (long long)exe.bytes);
        XCTAssertTrue(exe.set.members.count == 2 && [exe.set.key isEqual:@"setup_ashen_reach_1.4.2_(71230)@1.4.2"], @"%@", exe.set.key);
        // Filtered out (German, Linux): not resolved without names
        for (GMGameFile *f in ashen.orderedFiles) {
            if ([f.language isEqual:@"Deutsch"]) XCTAssertTrue(!f.resolved);
        }
        // An extra, sized by HEAD
        for (GMGameFile *f in ashen.orderedFiles) {
            if (f.kind == GMKindExtra) XCTAssertTrue(f.resolved && f.bytes > 0 && !f.md5, @"%@", f.name);
        }
        GMGame *kestrel = [lib gameWithID:1003];
        XCTAssertTrue(kestrel.orderedProducts.count == 2 && kestrel.orderedProducts[1].isDLC);
        XCTAssertTrue(GMIconURLAllowed(kestrel.iconURL), @"%@", kestrel.iconURL);
        XCTAssertTrue(!GMIconURLAllowed(@"https://images.gog.com/x.png") && !GMIconURLAllowed(@"https://images-123.gog-statics.com/x.png") &&
              !GMIconURLAllowed(@"http://images-1.gog-statics.com/x.png") && !GMIconURLAllowed(@"https://images-1.gog-statics.com/x.jpg") &&
              !GMIconURLAllowed(@"https://images-1.gog-statics.com.evil/x.png") && !GMIconURLAllowed(@"https://images-1.gog-statics.com/a b.png"));
        // Listed only in German and French: the first, German, under the English filter
        for (GMGameFile *f in [lib gameWithID:1005].orderedFiles) {
            if ([f.language isEqual:@"Deutsch"]) XCTAssertTrue(f.resolved && f.bytes == ([f.filename hasSuffix:@".bin"] ? 50000 : 70000), @"the fallback language resolved: %@", f.resolveError);
            else XCTAssertTrue(!f.resolved, @"%@ resolved", f.language);
        }
        // No platform checked: no installers, the extras still
        GMFilter *none = [[GMFilter alloc] init];
        none.noOSes = YES;
        for (GMGameFile *f in ashen.orderedFiles) {
            XCTAssertTrue([none wants:f fallback:nil] == (f.kind == GMKindExtra), @"%@ with no platform checked", f.name);
        }
        GMGameFile *gone = [lib gameWithID:1004].orderedFiles.firstObject;
        XCTAssertTrue(gone.gone && !gone.resolved, @"%@", gone.resolveError);
        NSFetchRequest *owned = [NSFetchRequest fetchRequestWithEntityName:@"OwnedProduct"];
        owned.predicate = [NSPredicate predicateWithFormat:@"gogID == 2001 AND known == YES"];
        XCTAssertTrue([ctx countForFetchRequest:owned error:NULL] == 1);
        NSFetchRequest *xml = [NSFetchRequest fetchRequestWithEntityName:@"Checksum"];
        XCTAssertTrue([ctx countForFetchRequest:xml error:NULL] >= 3);
    }];

    // A second sync asks for little: the details are fresh
    NSInteger before = session.requests;
    failed = [sync run];
    XCTAssertTrue(failed == 0);
    XCTAssertTrue(session.requests - before < 12, @"%ld requests", (long)(session.requests - before));

    // A listing page that isn't one (an error page; one with no totalPages)
    // fails the sync and leaves the library as it was: no game drops out
    for (NSString *bad in @[ @"html", @"untotalled" ]) {
        fakeControl(@{ @"listing": bad });
        failed = [sync run];
        XCTAssertTrue(failed < 0, @"a listing page %@ synced: %ld", bad, (long)failed);
        [ctx performBlockAndWait:^{
            XCTAssertTrue([[GMLibrary alloc] initWithContext:ctx].games.count == 5, @"after a %@ listing page", bad);
        }];
    }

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
        XCTAssertTrue([GMScan scanFolder:folder library:lib]);
        XCTAssertTrue(GMStatusOf(ctx, @"setup_ashen_reach_1.4.2_(71230).exe") == GMFileOK);
        XCTAssertTrue(GMStatusOf(ctx, @"setup_ashen_reach_1.4.2_(71230)-1.bin") == GMFileSize);
        XCTAssertTrue(GMStatusOf(ctx, @"setup_kestrel_run_1.0.exe") == GMFileMissing);
        XCTAssertTrue(GMStatusOf(ctx, @"setup_the_brass_lantern_2.1.exe") == GMFilePartial);
        GMGame *ashen = [lib gameWithID:1001];
        XCTAssertTrue([ashen.folderName isEqual:@"Ashen_Reach"]);
        XCTAssertTrue(ashen.oldFiles.count == 1 && [ashen.oldFiles.anyObject.name isEqual:@"setup_ashen_reach_1.4.1_(70000).exe"] &&
              ashen.oldFiles.anyObject.place == GMOldUnlisted);
        XCTAssertTrue(folder.strays.count == 1 && folder.strays.anyObject.guessedGameID == 1003, @"%lu strays", (unsigned long)folder.strays.count);
        NSArray *suggested = [GMScan suggestionsForFolder:@"Kestrel Stuff" library:lib max:3];
        XCTAssertTrue(suggested.count && [suggested[0] gogID] == 1003);

        // The view: English Windows installers, DLC and extras, no patches
        [GMView computeForFolder:folder library:lib settings:settings];
        GMGameFile *exe = nil, *bin = nil, *patch = nil, *manual = nil;
        for (GMGameFile *f in ashen.orderedFiles) {
            if ([f.filename hasSuffix:@").exe"] && [f.language isEqual:@"English"]) exe = f;
            if ([f.filename hasSuffix:@"-1.bin"]) bin = f;
            if (f.kind == GMKindPatch) patch = f;
            if ([f.name isEqual:@"Manual"]) manual = f;
        }
        XCTAssertTrue(bin.category == GMCategoryReissue, @"%@", GMCategoryName(bin.category));
        XCTAssertTrue(exe.category == GMCategoryUnverified, @"%@", GMCategoryName(exe.category));
        XCTAssertTrue(!patch.wanted && manual.wanted && manual.category == GMCategoryNew);
        XCTAssertTrue((ashen.views >> GMViewUpdates) & 1);
        XCTAssertTrue(ashen.oldFiles.anyObject.verdict == GMOldMaybe, @"not every name is known: no verdict");
        GMGame *kestrel = [lib gameWithID:1003];
        XCTAssertTrue((kestrel.views >> GMViewMissing) & 1 && kestrel.newSets == 2, @"%d", kestrel.newSets);
        GMGame *lantern = [lib gameWithID:1002];
        XCTAssertTrue(lantern.category == GMCategoryGalaxy && ((lantern.views >> GMViewUpdates) & 1));
        XCTAssertTrue([lib gameWithID:1004].category == GMCategoryUnresolved);
        GMGameFile *german = [lib gameWithID:1005].orderedFiles.firstObject;
        XCTAssertTrue(german.wanted && german.category == GMCategoryNew, @"%@", GMCategoryName(german.category));
        XCTAssertTrue(folder.countUpdates == 2 && folder.countMissing == 3 && folder.countAll == 5,
              @"%d %d %d", folder.countUpdates, folder.countMissing, folder.countAll);
        GMActionSum *update = [GMView actionForView:GMViewUpdates games:[GMView gamesInView:GMViewUpdates search:nil library:lib]];
        XCTAssertTrue(update.sets == 1 && update.files == 1 && update.bytes == 12582912 && update.galaxy == 1,
              @"%ld sets %ld files %lld bytes %ld galaxy", (long)update.sets, (long)update.files, (long long)update.bytes, (long)update.galaxy);
        XCTAssertTrue([GMView gamesInView:GMViewAll search:@"brass" library:lib].count == 1);
        XCTAssertTrue([GMExtraLanguages(@"Manual (PL, HU)") isEqual:(@[ @"Polish", @"Hungarian" ])]);
        XCTAssertTrue([GMExtraLanguages(@"Language Patch - Polish") isEqual:@[ @"Polish" ]]);
        XCTAssertTrue([GMExtraLanguages(@"Spellbook DE") isEqual:@[ @"German" ]] && !GMExtraLanguages(@"Spellbook de").count);
        XCTAssertTrue([GMExtraLanguages(@"Making of (original game, English, Linux)") isEqual:@[ @"English" ]]);
        XCTAssertTrue(GMAudioFormats(@"soundtrack_flac_24bit.zip") == GMAudioFLAC);
        [ctx save:NULL];
    }];

    [self checkDownloads:store session:session context:ctx root:root data:data];
}

@end
