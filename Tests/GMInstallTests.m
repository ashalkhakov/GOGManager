// This is free and unencumbered software released into the public domain.

#import <XCTest/XCTest.h>
#include <sys/stat.h>
#import "GMModel.h"
#import "GMStore.h"
#import "GMLanguages.h"
#import "GMInstallPlan.h"
#import "GMInstallTask.h"
#import "GMProcess.h"
#import "GMLutris.h"
#import "GMMD5.h"

static NSString *GMInstallTemp(NSString *name)
{
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"gmi-%@-%08x", name, arc4random()]];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    return GMInstallPath(dir);
}

static void GMWrite(NSString *path, NSString *text)
{
    [[NSFileManager defaultManager] createDirectoryAtPath:[path stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:NULL];
    [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

// A fake library of games, products, sets and files in a store of its own.
@interface GMFakeLibrary : NSObject
@property (nonatomic, strong) GMStore *store;
@property (nonatomic, strong) NSManagedObjectContext *context;
@property (nonatomic, copy) NSString *root;  // the library's folder
@end

@implementation GMFakeLibrary

+ (instancetype)library
{
    NSString *momd = [NSProcessInfo processInfo].environment[@"GM_MOMD"];
    if (!momd.length) return nil;
    GMFakeLibrary *l = [[self alloc] init];
    NSString *data = GMInstallTemp(@"store");
    l.root = GMInstallTemp(@"lib");
    l.store = [GMStore storeAtURL:[NSURL fileURLWithPath:[data stringByAppendingPathComponent:@"GOGManager.sqlite"]]
                            model:[NSURL fileURLWithPath:momd]
                            error:NULL];
    l.context = [l.store newContext];
    return l;
}

- (id)insert:(NSString *)entity
{
    return [NSEntityDescription insertNewObjectForEntityForName:entity inManagedObjectContext:_context];
}

- (GMGame *)gameWithID:(int64_t)gid title:(NSString *)title slug:(NSString *)slug
{
    GMGame *g = [self insert:@"Game"];
    g.gogID = gid;
    g.title = title;
    g.slug = slug;
    g.folderName = slug;
    GMProduct *p = [self insert:@"Product"];
    p.title = title;
    p.game = g;
    p.position = 0;
    return g;
}

- (GMProduct *)dlcOf:(GMGame *)g title:(NSString *)title
{
    GMProduct *p = [self insert:@"Product"];
    p.title = title;
    p.isDLC = YES;
    p.game = g;
    p.position = (int32_t)g.products.count;
    return p;
}

// A set of one or more parts, each written into the library when present.
- (GMFileSet *)setOf:(GMProduct *)p os:(NSString *)os language:(NSString *)lang version:(NSString *)ver files:(NSArray<NSString *> *)names content:(NSArray<NSData *> *)contents
{
    GMGame *g = p.game;
    GMFileSet *s = [self insert:@"FileSet"];
    s.game = g;
    s.kind = GMKindInstaller;
    s.os = os;
    s.key = [NSString stringWithFormat:@"%@-%@-%@-%@", p.title, os, lang, ver];
    s.position = (int32_t)g.sets.count;
    for (NSUInteger i = 0; i < names.count; i++) {
        GMGameFile *f = [self insert:@"GameFile"];
        f.product = p;
        f.set = s;
        f.os = os;
        f.language = lang;
        f.version = ver;
        f.kind = GMKindInstaller;
        f.part = (int16_t)i;
        f.filename = names[i];
        f.name = p.title;
        f.resolvedAt = [NSDate date];
        f.resolvedVersion = ver;
        NSData *d = i < contents.count ? contents[i] : nil;
        if (d) {
            NSString *path = [NSString stringWithFormat:@"%@/%@/%@", _root, g.folderName, names[i]];
            [[NSFileManager defaultManager] createDirectoryAtPath:[path stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:NULL];
            [d writeToFile:path atomically:YES];
            f.bytes = (int64_t)d.length;
            f.md5 = [GMMD5 hexOfData:d];
            f.localStatus = GMFileOK;
            f.localSize = f.bytes;
        } else {
            f.bytes = 1000;
            f.md5 = @"0123456789abcdef0123456789abcdef";
            f.localStatus = GMFileMissing;
        }
    }
    return s;
}

@end

// Runs Windows' steps as GOG's setups would register, in the stand-in
// registry; an older setup stops at its license page when silent.
@interface GMStandInRunner : NSObject <GMStepRunning>
@property (nonatomic, strong) GMRegistry *registry;
@property (nonatomic) BOOL olderSetup;
@property (nonatomic) NSInteger runs;
@end

@implementation GMStandInRunner

- (BOOL)run:(GMInstallStep *)st task:(GMInstallTask *)t exitCode:(int64_t *)code detached:(BOOL *)detached made:(GMInstalled **)made problem:(NSString **)problem
{
    _runs++;
    *detached = NO;
    *made = nil;
    *code = 0;
    if (st.method == GMMethodUninstaller) {
        NSString *sk = [NSString stringWithFormat:@"%lld", (long long)st.regID];
        [_registry setKey:[@"SOFTWARE\\GOG.com\\Games\\" stringByAppendingString:sk] values:nil];
        [_registry setKey:[NSString stringWithFormat:@"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\%@_is1", sk] values:nil];
        return YES;
    }
    if (_olderSetup && !st.window) {
        GMWrite(st.log, @"Log opened.\nFailed to proceed to next wizard page; aborting.\n");
        *code = 1;
        return YES;
    }
    int64_t gid = t.plan.game.gogID;
    int64_t rid = st.regID ?: st.kind == GMStepGame ? gid : gid + 10000 + (int64_t)[t.plan.steps indexOfObject:st];
    NSString *sk = [NSString stringWithFormat:@"%lld", (long long)rid];
    [[NSFileManager defaultManager] createDirectoryAtPath:st.dir withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *un = [NSString stringWithFormat:@"%@/unins%03ld.exe", st.dir, (long)(st.kind == GMStepGame ? 0 : [t.plan.steps indexOfObject:st])];
    GMWrite(un, @"MZ");
    NSMutableDictionary *v = [@{ @"gameName": st.kind == GMStepGame ? t.plan.game.title : st.title, @"path": GMShownPath(st.dir), @"ver": st.version ?: @"1.0",
                                 @"installer_language": st.inno ?: @"english", @"INSTALLDATE": [NSString stringWithFormat:@"run %ld", (long)_runs],
                                 @"uninstallCommand": GMShownPath(un) } mutableCopy];
    if (st.kind == GMStepDLC) v[@"dependsOn"] = [NSString stringWithFormat:@"%lld", (long long)gid];
    [_registry setKey:[@"SOFTWARE\\GOG.com\\Games\\" stringByAppendingString:sk] values:v];
    [_registry setKey:[NSString stringWithFormat:@"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\%@_is1", sk]
               values:@{ @"UninstallString": [NSString stringWithFormat:@"\"%@\"", GMShownPath(un)], @"EstimatedSize": @(2048) }];
    return YES;
}

@end

@interface GMInstallTests : XCTestCase
@end

@implementation GMInstallTests

- (void)testNamesArgumentsAndLanguages
{
    XCTAssertEqualObjects(GMInstallName(@"Baldur's Gate: Enhanced Edition™", @"bg"), @"Baldur's Gate - Enhanced Edition");
    XCTAssertEqualObjects(GMInstallName(@"Æon Flux — “Übermensch”? Édition.", @"x"), @"AEon Flux - Ubermensch Edition");
    XCTAssertEqualObjects(GMInstallName(@"™", @"the_slug"), @"the_slug");
    XCTAssertEqualObjects(GMSetupArguments(@"C:/GOG Games/X", @"german", @"C:/logs/x-1.log", NO),
                          @"/SP- /SILENT /SUPPRESSMSGBOXES /NORESTART /NOCLOSEAPPLICATIONS /DIR=\"C:\\GOG Games\\X\" /LANG=german /LOG=\"C:\\logs\\x-1.log\"");
    XCTAssertEqualObjects(GMSetupArguments(@"C:/G", nil, @"C:/l.log", YES), @"/SP- /NORESTART /NOCLOSEAPPLICATIONS /DIR=\"C:\\G\" /LOG=\"C:\\l.log\"");
    XCTAssertEqualObjects(GMUninstallerArguments(@"C:/l.log"), @"/SILENT /SUPPRESSMSGBOXES /NORESTART /LOG=\"C:\\l.log\"");
    XCTAssertEqualObjects(GMExitCode(-1073740771), @"0xC000041D");
    XCTAssertEqualObjects(GMExitCode(2), @"2");
    XCTAssertTrue(GMInnoPathOK(@"C:/GOG Games/X"));
    XCTAssertFalse(GMInnoPathOK(@"C:/GOG \"Games\""));
    XCTAssertFalse(GMInnoPathOK(@"C:/GOG Games/"));
    XCTAssertEqualObjects(GMLanguageInno(@"Deutsch"), @"german");
    XCTAssertTrue(GMLanguageMatches(@"Deutsch", @"german", @"de-AT"));
    XCTAssertFalse(GMLanguageMatches(@"español", @"spanish", @"es"));
    XCTAssertTrue(GMLanguageMatches(@"español", @"spanish", @"es-ES"));
    XCTAssertTrue(GMLanguageMatches(@"English", @"english", nil));
    XCTAssertEqualObjects(GMInstallPath(@"C:\\GOG Games\\X\\"), @"C:/GOG Games/X");
    XCTAssertTrue(GMPathUnder(@"C:/GOG Games/X/bin", @"C:/GOG Games/X"));
    XCTAssertFalse(GMPathUnder(@"C:/GOG Games/Xy", @"C:/GOG Games/X"));
}

- (void)testRegistrations
{
    NSString *dir = GMInstallTemp(@"reg");
    NSString *game = [dir stringByAppendingPathComponent:@"Glass Orchard"];
    GMWrite([game stringByAppendingPathComponent:@"unins000.exe"], @"MZ");
    GMWrite([game stringByAppendingPathComponent:@"unins001.exe"], @"MZ");
    GMWrite([game stringByAppendingPathComponent:@"bin/orchard.exe"], @"MZ");
    GMWrite([game stringByAppendingPathComponent:@"settings.exe"], @"MZ");
    GMWrite([game stringByAppendingPathComponent:@"goggame-1005.info"],
            @"\xef\xbb\xbf{\"playTasks\":[{\"type\":\"FileTask\",\"category\":\"tool\",\"name\":\"Settings\",\"path\":\"settings.exe\"},"
            @"{\"type\":\"FileTask\",\"category\":\"game\",\"name\":\"Glass Orchard\",\"path\":\"bin\\\\orchard.exe\",\"arguments\":\"-w\"},"
            @"{\"type\":\"FileTask\",\"name\":\"Escapes\",\"path\":\"..\\\\evil.exe\"},{\"type\":\"URLTask\",\"name\":\"Forum\",\"link\":\"x\"}]}");
    NSString *galaxy = [dir stringByAppendingPathComponent:@"Galaxy/Games/Drowned Choir"];
    [[NSFileManager defaultManager] createDirectoryAtPath:galaxy withIntermediateDirectories:YES attributes:nil error:NULL];
    NSDictionary *keys = @{
        @"SOFTWARE\\GOG.com\\GalaxyClient\\paths": @{ @"client": [dir stringByAppendingPathComponent:@"Galaxy"] },
        @"SOFTWARE\\GOG.com\\Games\\1005": @{ @"GAMENAME": @"Glass Orchard", @"PATH": game, @"VER": @"1.1", @"installer_language": @"german",
                                               @"lang_code": @"de-DE", @"uninstallCommand": [game stringByAppendingPathComponent:@"unins000.exe"],
                                               @"SAVEGAMEFOLDER": [game stringByAppendingPathComponent:@"saves"] },
        @"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\1005_is1": @{ @"UninstallString": [NSString stringWithFormat:@"\"%@\" /x", [game stringByAppendingPathComponent:@"unins000.exe"]], @"EstimatedSize": @(10) },
        @"SOFTWARE\\GOG.com\\Games\\2001": @{ @"gameName": @"Orchard Soundtrack", @"path": game, @"ver": @"1.0", @"dependsOn": @"1005",
                                               @"uninstallCommand": [game stringByAppendingPathComponent:@"unins001.exe"] },
        @"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\2001_is1": @{ @"UninstallString": [NSString stringWithFormat:@"\"%@\"", [game stringByAppendingPathComponent:@"unins001.exe"]] },
        @"SOFTWARE\\GOG.com\\Games\\1004": @{ @"gameName": @"Drowned Choir", @"path": galaxy, @"ver": @"2" },
        @"SOFTWARE\\GOG.com\\Games\\1003": @{ @"gameName": @"Gone", @"path": [dir stringByAppendingPathComponent:@"nowhere"] },
    };
    NSString *file = [dir stringByAppendingPathComponent:@"registry.json"];
    [[NSJSONSerialization dataWithJSONObject:keys options:0 error:NULL] writeToFile:file atomically:YES];
    GMInstalls *ins = [GMInstalls fromRegistry:[GMRegistry standInAt:[NSURL fileURLWithPath:file]]];
    XCTAssertTrue(ins.ok);
    XCTAssertEqual(ins.list.count, 4u);
    XCTAssertEqualObjects(ins.galaxyFolder, [GMInstallPath(dir) stringByAppendingString:@"/Galaxy/Games"]);
    GMInstalled *g = [ins installedWithID:1005];
    XCTAssertEqualObjects(g.name, @"Glass Orchard");
    XCTAssertEqualObjects(g.version, @"1.1");
    XCTAssertEqualObjects(g.language, @"german");
    XCTAssertEqualObjects(g.code, @"de-DE");
    XCTAssertEqual(g.size, 10240);
    XCTAssertEqual(g.uninstallerNumber, 0);
    XCTAssertEqual(g.origin, GMInstallOffline);
    XCTAssertTrue(g.present);
    XCTAssertEqual(g.programs.count, 2u, @"the tool and the game; not the one outside, nor the URL");
    XCTAssertEqualObjects([g programFor:nil].name, @"Glass Orchard", @"no primary: the first game");
    XCTAssertEqualObjects([g programFor:@{ @"name": @"Settings" }].name, @"Settings");
    XCTAssertEqualObjects([g programFor:nil].args, @"-w");
    XCTAssertEqual([ins dlcOf:1005].count, 1u);
    XCTAssertEqual([ins dlcOf:1005].firstObject.uninstallerNumber, 1);
    XCTAssertEqual([ins installedWithID:1004].origin, GMInstallGalaxy);
    XCTAssertFalse([ins installedWithID:1003].present);
    XCTAssertNil([ins installedWithID:1003].uninstaller);
}

- (void)testWindowsPlans
{
    GMFakeLibrary *lib = [GMFakeLibrary library];
    XCTAssertNotNil(lib, @"no model: GM_MOMD");
    if (!lib) return;
    NSString *root = GMInstallTemp(@"games");
    [lib.context performBlockAndWait:^{
        GMGame *g = [lib gameWithID:1005 title:@"Glass Orchard: Part One" slug:@"glass_orchard"];
        GMProduct *dlc = [lib dlcOf:g title:@"Orchard Soundtrack"];
        GMProduct *dlc2 = [lib dlcOf:g title:@"Orchard Maps"];
        NSData *exe = [@"MZ setup" dataUsingEncoding:NSUTF8StringEncoding], *bin = [@"bin" dataUsingEncoding:NSUTF8StringEncoding];
        GMFileSet *de = [lib setOf:g.orderedProducts[0] os:@"windows" language:@"Deutsch" version:@"1.1" files:@[ @"setup_glass_orchard_1.1_de.exe", @"setup_glass_orchard_1.1_de-1.bin" ] content:@[ exe, bin ]];
        GMFileSet *en = [lib setOf:g.orderedProducts[0] os:@"windows" language:@"English" version:@"1.1" files:@[ @"setup_glass_orchard_1.1.exe" ] content:@[ exe ]];
        [lib setOf:dlc os:@"windows" language:@"Deutsch" version:@"1.0" files:@[ @"setup_orchard_soundtrack_de.exe" ] content:@[ exe ]];
        [lib setOf:dlc2 os:@"windows" language:@"Deutsch" version:@"1.0" files:@[ @"setup_orchard_maps_de.exe" ] content:@[]];
        [lib setOf:g.orderedProducts[0] os:@"linux" language:@"English" version:@"1.1" files:@[ @"glass_orchard_1_1.sh" ] content:@[ exe ]];

        GMInstallRequest *q = [[GMInstallRequest alloc] init];
        q.os = @"windows";
        q.game = g;
        q.languages = @[ @"Deutsch" ];
        q.root = root;
        q.keep = @[ lib.root ];
        GMInstalls *none = [GMInstalls fromRecord:[NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"none.json"]]];
        GMInstallPlan *p = [GMInstallPlan planFor:q installs:none];
        XCTAssertNil(p.refusal);
        XCTAssertEqualObjects(p.target, [root stringByAppendingString:@"/Glass Orchard - Part One"]);
        XCTAssertEqual(p.steps.count, 2u, @"the game and its downloaded DLC in German");
        XCTAssertEqual(p.steps[0].set, de);
        XCTAssertEqualObjects(p.steps[0].inno, @"german");
        XCTAssertEqual(p.steps[0].parts, 2);
        XCTAssertEqual(p.steps[1].kind, GMStepDLC);
        XCTAssertEqual(p.steps[1].method, GMMethodInno);
        XCTAssertTrue([p.notes containsObject:@"1 DLC isn't downloaded, and won't be installed."], @"%@", p.notes);

        q.languages = @[ @"français" ];
        XCTAssertEqual([GMInstallPlan planFor:q installs:none].steps[0].set, en, @"no French: English");

        q.root = [lib.root stringByAppendingString:@"/games"];
        XCTAssertEqualObjects([GMInstallPlan planFor:q installs:none].refusal, ([NSString stringWithFormat:@"the install folder can't hold %@, or be in it", GMShownPath(lib.root)]));
        q.root = root;

        q.set = [g.orderedSets lastObject];
        XCTAssertEqualObjects([GMInstallPlan planFor:q installs:none].refusal, @"it's an installer for Linux");
        q.set = nil;

        // Installed: German 1.0, with its soundtrack
        NSString *dir = [root stringByAppendingString:@"/Glass Orchard - Part One"];
        GMWrite([dir stringByAppendingPathComponent:@"unins000.exe"], @"MZ");
        GMWrite([dir stringByAppendingPathComponent:@"unins001.exe"], @"MZ");
        NSDictionary *keys = @{
            @"SOFTWARE\\GOG.com\\Games\\1005": @{ @"gameName": @"Glass Orchard", @"path": dir, @"ver": @"1.0", @"installer_language": @"german", @"lang_code": @"de-DE",
                                                   @"uninstallCommand": [dir stringByAppendingPathComponent:@"unins000.exe"], @"SAVEGAMEFOLDER": [dir stringByAppendingPathComponent:@"saves"] },
            @"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\1005_is1": @{ @"UninstallString": [NSString stringWithFormat:@"\"%@\"", [dir stringByAppendingPathComponent:@"unins000.exe"]] },
            @"SOFTWARE\\GOG.com\\Games\\3001": @{ @"gameName": @"Orchard Soundtrack", @"path": dir, @"ver": @"0.9", @"dependsOn": @"1005",
                                                   @"uninstallCommand": [dir stringByAppendingPathComponent:@"unins001.exe"] },
            @"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\3001_is1": @{ @"UninstallString": [NSString stringWithFormat:@"\"%@\"", [dir stringByAppendingPathComponent:@"unins001.exe"]] },
        };
        NSString *file = [root stringByAppendingPathComponent:@"registry.json"];
        [[NSJSONSerialization dataWithJSONObject:keys options:0 error:NULL] writeToFile:file atomically:YES];
        GMInstalls *ins = [GMInstalls fromRegistry:[GMRegistry standInAt:[NSURL fileURLWithPath:file]]];
        q.languages = @[ @"Deutsch" ];
        XCTAssertEqualObjects([GMInstallPlan planFor:q installs:ins].refusal, ([NSString stringWithFormat:@"it's already installed in %@", GMShownPath(dir)]));

        BOOL upgrade = NO;
        XCTAssertEqual([GMInstallPlan upgradeSetOf:g over:[ins installedWithID:1005] os:@"windows" upgrade:&upgrade], de);
        XCTAssertTrue(upgrade);
        q.mode = GMPlanUpgrade;
        GMInstallPlan *up = [GMInstallPlan planFor:q installs:ins];
        XCTAssertNil(up.refusal);
        XCTAssertEqual(up.mode, GMPlanUpgrade);
        XCTAssertEqual(up.steps.count, 2u, @"the game, and the soundtrack at another version");
        XCTAssertEqual(up.steps[0].regID, 1005);
        XCTAssertEqual(up.steps[1].regID, 3001);

        q.mode = GMPlanUninstall;
        GMInstallPlan *un = [GMInstallPlan planFor:q installs:ins];
        XCTAssertNil(un.refusal);
        XCTAssertEqual(un.steps.count, 2u);
        XCTAssertEqual(un.steps[0].regID, 3001, @"the DLC first");
        XCTAssertEqual(un.steps[1].method, GMMethodUninstaller);
        XCTAssertTrue([un.warning containsString:@"answer Yes to keep them"]);
        q.keep = @[ lib.root, [dir stringByAppendingString:@"/library"] ];
        XCTAssertNotNil([GMInstallPlan planFor:q installs:ins].refusal, @"it holds the library");
    }];
}

- (void)testPlatformPlans
{
    GMFakeLibrary *lib = [GMFakeLibrary library];
    if (!lib) return;
    [lib.context performBlockAndWait:^{
        NSData *d = [@"x" dataUsingEncoding:NSUTF8StringEncoding];
        GMGame *g = [lib gameWithID:7 title:@"Seven" slug:@"seven"];
        [lib setOf:g.orderedProducts[0] os:@"windows" language:@"English" version:@"1" files:@[ @"setup_seven.exe" ] content:@[ d ]];
        GMGame *m = [lib gameWithID:8 title:@"Eight" slug:@"eight"];
        [lib setOf:m.orderedProducts[0] os:@"mac" language:@"English" version:@"1" files:@[ @"eight.pkg" ] content:@[ d ]];
        [lib setOf:m.orderedProducts[0] os:@"linux" language:@"English" version:@"1" files:@[ @"eight.sh" ] content:@[ d ]];
        GMInstalls *none = [GMInstalls fromRecord:[NSURL fileURLWithPath:[GMInstallTemp(@"rec") stringByAppendingPathComponent:@"r.json"]]];

        GMInstallRequest *q = [[GMInstallRequest alloc] init];
        q.os = @"linux";
        q.game = g;
        q.root = GMInstallTemp(@"lg");
        XCTAssertEqualObjects([GMInstallPlan planFor:q installs:none].refusal, @"GOG lists only Windows installers for it: turn on Lutris in Preferences to hand those to it");
        q.lutris = YES;
        GMInstallPlan *p = [GMInstallPlan planFor:q installs:none];
        XCTAssertNil(p.refusal);
        XCTAssertEqual(p.steps[0].method, GMMethodLutris);
        q.game = m;
        XCTAssertEqual([GMInstallPlan planFor:q installs:none].steps[0].method, GMMethodShell, @"a Linux installer before Lutris");
        q.os = @"mac";
        XCTAssertEqual([GMInstallPlan planFor:q installs:none].steps[0].method, GMMethodPackage);
        q.game = g;
        XCTAssertEqualObjects([GMInstallPlan planFor:q installs:none].refusal, @"GOG lists no macOS installer for it");
    }];
}

- (void)testWindowsTask
{
    GMFakeLibrary *lib = [GMFakeLibrary library];
    if (!lib) return;
    NSString *root = GMInstallTemp(@"wt");
    NSString *file = [root stringByAppendingPathComponent:@"registry.json"];
    [lib.context performBlockAndWait:^{
        GMGame *g = [lib gameWithID:1005 title:@"Glass Orchard" slug:@"glass_orchard"];
        GMProduct *dlc = [lib dlcOf:g title:@"Orchard Soundtrack"];
        NSData *exe = [@"MZ setup" dataUsingEncoding:NSUTF8StringEncoding];
        [lib setOf:g.orderedProducts[0] os:@"windows" language:@"English" version:@"1.1" files:@[ @"setup_glass_orchard_1.1.exe" ] content:@[ exe ]];
        [lib setOf:dlc os:@"windows" language:@"English" version:@"1.0" files:@[ @"setup_orchard_soundtrack.exe" ] content:@[ exe ]];
        GMRegistry *reg = [GMRegistry standInAt:[NSURL fileURLWithPath:file]];
        GMStandInRunner *runner = [[GMStandInRunner alloc] init];
        runner.registry = reg;
        runner.olderSetup = YES;

        GMInstallRequest *q = [[GMInstallRequest alloc] init];
        q.os = @"windows";
        q.game = g;
        q.root = [root stringByAppendingString:@"/games"];
        q.keep = @[ lib.root ];
        GMInstalls *(^read)(void) = ^GMInstalls * { return [GMInstalls fromRegistry:[GMRegistry standInAt:[NSURL fileURLWithPath:file]]]; };
        GMInstallPlan *p = [GMInstallPlan planFor:q installs:read()];
        GMInstallTask *t = [[GMInstallTask alloc] initWithPlan:p request:q installs:read() source:[[GMFolderSource alloc] initWithLibrary:lib.root]];
        t.runner = runner;
        t.readInstalls = read;
        t.logsFolder = [root stringByAppendingString:@"/logs"];
        XCTAssertTrue([t prepareVerifying:YES], @"%@ %@", p.refusal, t.failure);
        XCTAssertEqualObjects(p.steps[0].program, ([NSString stringWithFormat:@"%@/glass_orchard/setup_glass_orchard_1.1.exe", lib.root]));
        [t run];
        XCTAssertEqual(t.done, 2);
        XCTAssertEqual(t.failed, 0);
        XCTAssertTrue(p.steps[0].window, @"the older setup went again with its window");
        XCTAssertEqual(runner.runs, 4);
        GMInstalls *after = read();
        XCTAssertNotNil([after installedWithID:1005]);
        XCTAssertEqual([after dlcOf:1005].count, 1u);

        q.mode = GMPlanUninstall;
        GMInstallPlan *un = [GMInstallPlan planFor:q installs:after];
        XCTAssertNil(un.refusal);
        GMInstallTask *u = [[GMInstallTask alloc] initWithPlan:un request:q installs:after source:[[GMFolderSource alloc] initWithLibrary:lib.root]];
        u.runner = runner;
        u.readInstalls = read;
        u.logsFolder = t.logsFolder;
        XCTAssertTrue([u prepareVerifying:YES], @"%@", un.refusal);
        [u run];
        XCTAssertEqual(u.done, 2);
        XCTAssertEqual(read().list.count, 0u);
        XCTAssertEqualObjects(un.left, un.target, @"the uninstaller leaves the folder");
    }];
}

- (void)testLutrisGOGInstaller
{
    NSDictionary *steam = @{ @"version": @"Steam", @"runner": @"steam", @"game_slug": @"aitd", @"script": @{ @"game": @{ @"appid": @1 } } };
    NSDictionary *forLinux = @{ @"version": @"GOG", @"runner": @"linux", @"game_slug": @"aitd", @"script": @{ @"files": @[ @{ @"goginstaller": @"N/A:Please select the GOG.com Linux installer" } ] } };
    NSDictionary *gog = @{ @"version": @"GOG", @"runner": @"dosbox", @"game_slug": @"alone-in-the-dark-1", @"slug": @"alone-in-the-dark-1-gog",
                           @"script": @{ @"files": @[ @{ @"gogsetup": @"N/A:Please select the GOG installer" }, @{ @"script": @"https://example.org/clean.sh" } ],
                                         @"installer": @[ @{ @"extract": @{ @"file": @"gogsetup" } } ] } };
    NSArray *files = @[ @"/home/a/.cache/GOGManager/w/setup_aitd.exe" ];
    NSDictionary *chosen = [GMLutris GOGInstaller:@[ steam, forLinux, gog ] files:files];
    XCTAssertEqualObjects(chosen[@"slug"], @"alone-in-the-dark-1-gog");
    XCTAssertEqualObjects(chosen[@"script"][@"files"], (@[ @{ @"gogsetup": @{ @"url": @"N/A:Please select the GOG installer", @"filename": @"setup_aitd.exe" } }, @{ @"script": @"https://example.org/clean.sh" } ]));
    XCTAssertEqualObjects(chosen[@"script"][@"installer"], gog[@"script"][@"installer"]);
    XCTAssertEqualObjects([GMLutris gameSlugOf:chosen], @"alone-in-the-dark-1");
    XCTAssertEqualObjects(chosen[@"version"], @"Local installer files", @"no GOG in it, or Lutris fetches from its GOG service");
    XCTAssertNil([GMLutris GOGInstaller:@[ gog ] files:[files arrayByAddingObject:@"/home/a/w/setup_aitd-1.bin"]], @"a part left over");
    NSArray *notForUs = @[ steam, forLinux ];
    XCTAssertNil([GMLutris GOGInstaller:notForUs files:files]);
    NSDictionary *parts = @{ @"version": @"GOG version", @"game_slug": @"g", @"script": @{ @"files": @[ @{ @"exe": @"N/A:Select the setup" }, @{ @"bin": @{ @"url": @"N/A:Select the .bin", @"filename": @"setup-1.bin" } } ] } };
    NSArray *two = @[ @"/w/setup.exe", @"/w/setup-1.bin" ];
    NSDictionary *filled = [GMLutris GOGInstaller:@[ parts ] files:two];
    XCTAssertEqualObjects(filled[@"script"][@"files"], (@[ @{ @"exe": @{ @"url": @"N/A:Select the setup", @"filename": @"setup.exe" } }, @{ @"bin": @{ @"url": @"N/A:Select the .bin", @"filename": @"setup-1.bin" } } ]));
}

- (void)testLutrisGameList
{
    NSString *out = @"2026-12-09 06:12:34,605: ['glxinfo', '-B'] command failed: returned non-zero exit status 255.\n"
                    @"[\n  {\n    \"id\": 1,\n    \"slug\": \"alone-in-the-dark-1\",\n    \"tags\": [\n      \"a\"\n    ],\n"
                    @"2026-12-09 06:12:34,700: Startup [x]\n"
                    @"    \"directory\": \"/home/a/Games/alone-in-the-dark-1\"\n  }\n]\n"
                    @"2026-12-09 06:12:36,428: Shutting down Lutris\n";
    XCTAssertEqualObjects([GMLutris directoryOfGame:@"alone-in-the-dark-1" inList:out], @"/home/a/Games/alone-in-the-dark-1");
    XCTAssertNil([GMLutris directoryOfGame:@"turok" inList:out]);
    XCTAssertNil([GMLutris directoryOfGame:@"turok" inList:@"warning [x]\n[]\n"]);
}

- (void)testLutrisWineScript
{
    GMFakeLibrary *lib = [GMFakeLibrary library];
    if (!lib) return;
    [lib.context performBlockAndWait:^{
        GMGame *g = [lib gameWithID:1207658700 title:@"KKND Xtreme" slug:@"kknd_xtreme"];
        GMInstallStep *st = [[GMInstallStep alloc] init];
        st.program = @"/home/a/.cache/GOGManager/w/setup_kknd_xtreme_(28043).exe";
        NSString *y = [GMLutris wineScriptFor:g steps:@[ st ]];
        XCTAssertTrue([y containsString:@"\n      executable: '/home/a/.cache/GOGManager/w/setup_kknd_xtreme_(28043).exe'\n"], @"%@", y);
        XCTAssertTrue([y containsString:@"\n      args: '/SP- /SILENT /SUPPRESSMSGBOXES /NORESTART /NOCLOSEAPPLICATIONS /DIR=\"C:\\GOG Games\\KKND Xtreme\"'\n"], @"%@", y);
        XCTAssertTrue([y containsString:@"\n      content: \"@echo off\\r\\ncd /d \\\"C:\\\\GOG Games\\\\KKND Xtreme\\\"\\r\\nfor %%f in (\\\"Launch *.lnk\\\") do (start \\\"\\\" \\\"%%f\\\" & goto :eof)\\r\\n\"\n"], @"%@", y);
    }];
}

- (void)testLutrisCache
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *home = GMInstallTemp(@"lutris-home");
    NSDictionary *env = @{ @"HOME": home };
    XCTAssertEqualObjects([GMLutris installerCacheIn:env], [home stringByAppendingPathComponent:@".cache/lutris/installer"]);
    NSString *config = [home stringByAppendingPathComponent:@".local/share/lutris"];
    [fm createDirectoryAtPath:config withIntermediateDirectories:YES attributes:nil error:NULL];
    [@"[lutris]\ncache_dir = /var/lutris\n" writeToFile:[config stringByAppendingPathComponent:@"lutris.conf"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    XCTAssertEqualObjects([GMLutris installerCacheIn:env], @"/var/lutris/installer");
    [@"[services]\npga_cache_path = ~/x\n[lutris]\npga_cache_path = ~/Games/cache\n" writeToFile:[config stringByAppendingPathComponent:@"lutris.conf"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    XCTAssertEqualObjects([GMLutris installerCacheIn:env], [home stringByAppendingPathComponent:@".cache/lutris/installer"], @"a custom cache whose parent is missing");
    [fm createDirectoryAtPath:[home stringByAppendingPathComponent:@"Games"] withIntermediateDirectories:YES attributes:nil error:NULL];
    XCTAssertEqualObjects([GMLutris installerCacheIn:env], [home stringByAppendingPathComponent:@"Games/cache"]);
    [fm createDirectoryAtPath:[home stringByAppendingPathComponent:@".config/lutris"] withIntermediateDirectories:YES attributes:nil error:NULL];
    XCTAssertEqualObjects([GMLutris installerCacheIn:env], [home stringByAppendingPathComponent:@".cache/lutris/installer"], @"~/.config/lutris, when there, is Lutris's config");

#ifndef _WIN32
    NSString *fetched = GMInstallTemp(@"lutris-fetched");
    NSArray *files = @[ [fetched stringByAppendingPathComponent:@"setup.exe"], [fetched stringByAppendingPathComponent:@"setup-1.bin"] ];
    for (NSString *f in files) GMWrite(f, f.lastPathComponent);
    NSDictionary *parts = @{ @"version": @"GOG", @"game_slug": @"g", @"script": @{ @"files": @[ @{ @"gog-setup": @"N/A:Select the setup" }, @{ @"bin": @{ @"url": @"N/A:Select the .bin" } }, @{ @"patch": @"https://example.org/p.zip" } ] } };
    NSDictionary *filled = [GMLutris GOGInstaller:@[ parts ] files:files];
    NSString *cache = GMInstallTemp(@"lutris-cache");
    NSString *problem = nil;
    for (int round = 0; round < 2; round++) XCTAssertTrue([GMLutris linkFiles:files forInstaller:filled cache:cache problem:&problem], @"%@", problem);
    for (NSString *at in @[ @"g/gog_setup/setup.exe", @"g/bin/setup-1.bin" ]) {
        NSString *link = [cache stringByAppendingPathComponent:at];
        XCTAssertEqualObjects([fm attributesOfItemAtPath:link error:NULL][NSFileType], NSFileTypeSymbolicLink, @"%@", at);
        XCTAssertEqualObjects([NSString stringWithContentsOfFile:link encoding:NSUTF8StringEncoding error:NULL], at.lastPathComponent);
    }
    XCTAssertFalse([fm fileExistsAtPath:[cache stringByAppendingPathComponent:@"g/patch"]]);
#endif
}

- (void)testHostEnvironment
{
    NSDictionary *plain = @{ @"PATH": @"/usr/bin", @"LD_LIBRARY_PATH": @"/opt/lib", @"HOME": @"/home/a" };
    XCTAssertEqualObjects([GMProcess hostEnvironmentFrom:plain], plain);
    NSDictionary *image = @{
        @"PATH": @"/tmp/.mount_x/usr/bin:/usr/bin",
        @"LD_LIBRARY_PATH": @"/tmp/.mount_x/usr/lib",
        @"APPIMAGE_HOST_PATH": @"/usr/bin",
        @"APPIMAGE_HOST_LD_LIBRARY_PATH": @"",
        @"GNUSTEP_SYSTEM_ROOT": @"/tmp/.mount_x/usr/System",
        @"GNUSTEP_CONFIG_FILE": @"/tmp/GNUstep-x.conf",
        @"FONTCONFIG_FILE": @"/tmp/fonts-x.conf",
        @"HOME": @"/home/a",
    };
    XCTAssertEqualObjects([GMProcess hostEnvironmentFrom:image], (@{ @"PATH": @"/usr/bin", @"HOME": @"/home/a" }));
    NSMutableDictionary *withLibraries = [image mutableCopy];
    withLibraries[@"APPIMAGE_HOST_LD_LIBRARY_PATH"] = @"/opt/lib";
    XCTAssertEqualObjects([GMProcess hostEnvironmentFrom:withLibraries][@"LD_LIBRARY_PATH"], @"/opt/lib");
}

- (void)testServerSource
{
    GMFakeLibrary *lib = [GMFakeLibrary library];
    if (!lib) return;
    NSString *served = GMInstallTemp(@"srv");
    NSString *filesDir = [served stringByAppendingPathComponent:@"files"];
    [[NSFileManager defaultManager] createDirectoryAtPath:filesDir withIntermediateDirectories:YES attributes:nil error:NULL];
    NSTask *http = [[NSTask alloc] init];
    http.launchPath = [GMProcess toolNamed:@"python3"];
    if (!http.launchPath) {
        XCTFail(@"python3 isn't installed");
        return;
    }
    NSString *script = [GMInstallTemp(@"srv-script") stringByAppendingPathComponent:@"serve.py"];
    [@"import functools, http.server, sys\n"
     @"h = functools.partial(http.server.SimpleHTTPRequestHandler, directory=sys.argv[1])\n"
     @"s = http.server.HTTPServer(('127.0.0.1', 0), h)\n"
     @"open(sys.argv[2], 'w').write(str(s.server_port))\n"
     @"s.serve_forever()\n" writeToFile:script atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    NSString *portFile = [script stringByAppendingPathExtension:@"port"];
    http.arguments = @[ script, served, portFile ];
    NSString *errors = [script stringByAppendingPathExtension:@"log"];
    [[NSFileManager defaultManager] createFileAtPath:errors contents:nil attributes:nil];
    http.standardOutput = [NSFileHandle fileHandleWithNullDevice];
    http.standardError = [NSFileHandle fileHandleForWritingAtPath:errors];
    [http launch];
    @try {
        [self checkServerSource:lib server:http port:portFile errors:errors files:filesDir];
    } @finally {
        [http terminate];
        [http waitUntilExit];
    }
}

- (void)checkServerSource:(GMFakeLibrary *)lib server:(NSTask *)http port:(NSString *)portFile errors:(NSString *)errors files:(NSString *)filesDir
{
    NSString *line = nil;
    for (int i = 0; i < 100 && http.isRunning && line.intValue <= 0; i++) {
        [NSThread sleepForTimeInterval:0.1];
        line = [NSString stringWithContentsOfFile:portFile encoding:NSUTF8StringEncoding error:NULL];
    }
    if (line.intValue <= 0) {
        XCTFail(@"the test server didn't start (%@): %@", http.isRunning ? @"running" : [NSString stringWithFormat:@"exit %d", http.terminationStatus],
                [NSString stringWithContentsOfFile:errors encoding:NSUTF8StringEncoding error:NULL]);
        return;
    }
    NSURL *server = [NSURL URLWithString:[NSString stringWithFormat:@"http://127.0.0.1:%d/", line.intValue]];
    NSString *work = GMInstallTemp(@"fetch");
    [lib.context performBlockAndWait:^{
        GMGame *g = [lib gameWithID:1006 title:@"Tin Lantern" slug:@"tin_lantern"];
        NSData *a = [@"first part" dataUsingEncoding:NSUTF8StringEncoding], *b = [@"second part" dataUsingEncoding:NSUTF8StringEncoding];
        GMFileSet *set = [lib setOf:g.orderedProducts[0] os:@"windows" language:@"English" version:@"2.0"
                              files:@[ @"setup_tin_lantern_2.0.exe", @"setup_tin_lantern_2.0-1.bin" ] content:@[ a, b ]];
        for (GMGameFile *f in set.orderedMembers)
            [[NSFileManager defaultManager] copyItemAtPath:[NSString stringWithFormat:@"%@/tin_lantern/%@", lib.root, f.filename]
                                                    toPath:[filesDir stringByAppendingPathComponent:f.id] error:NULL];
        __block NSInteger asked = 0;
        GMServerSource *source = [[GMServerSource alloc] initWithServer:server authorize:^BOOL(NSMutableURLRequest *req, BOOL refresh) {
            asked++;
            return YES;
        }];
        NSString *program = nil, *problem = nil;
        NSInteger unchecked = -1;
        __block int64_t last = 0;
        NSString *into = [work stringByAppendingPathComponent:@"one"];
        NSString *folder = [source partsOf:set into:into program:&program verify:^BOOL { return YES; } unchecked:&unchecked
                                  progress:^(int64_t done, int64_t total) { last = done; } stop:nil problem:&problem];
        XCTAssertEqualObjects(folder, into, @"%@", problem);
        XCTAssertEqualObjects(program, [into stringByAppendingPathComponent:@"setup_tin_lantern_2.0.exe"]);
        XCTAssertEqualObjects([NSData dataWithContentsOfFile:[into stringByAppendingPathComponent:@"setup_tin_lantern_2.0-1.bin"]], b);
        XCTAssertEqual(unchecked, 0);
        XCTAssertEqual(last, set.bytes);
        XCTAssertEqual(asked, 2);

        set.orderedMembers[1].md5 = @"0123456789abcdef0123456789abcdef";
        program = nil;
        problem = nil;
        XCTAssertNil([source partsOf:set into:[work stringByAppendingPathComponent:@"two"] program:&program verify:^BOOL { return YES; } unchecked:&unchecked progress:nil stop:nil problem:&problem]);
        XCTAssertTrue([problem containsString:@"doesn't match GOG's MD5"], @"%@", problem);
        XCTAssertNil(program);
        XCTAssertNotNil([source partsOf:set into:[work stringByAppendingPathComponent:@"three"] program:&program verify:^BOOL { return NO; } unchecked:&unchecked progress:nil stop:nil problem:&problem]);
        XCTAssertEqual(unchecked, 2);

        [[NSFileManager defaultManager] removeItemAtPath:[filesDir stringByAppendingPathComponent:set.orderedMembers[0].id] error:NULL];
        program = nil;
        XCTAssertNil([source partsOf:set into:[work stringByAppendingPathComponent:@"four"] program:&program verify:^BOOL { return YES; } unchecked:&unchecked progress:nil stop:nil problem:&problem]);
        XCTAssertTrue([problem containsString:@"isn't in the server's library"], @"%@", problem);

        GMServerSource *signedOut = [[GMServerSource alloc] initWithServer:server authorize:^BOOL(NSMutableURLRequest *req, BOOL refresh) { return NO; }];
        program = nil;
        XCTAssertNil([signedOut partsOf:set into:[work stringByAppendingPathComponent:@"five"] program:&program verify:^BOOL { return YES; } unchecked:&unchecked progress:nil stop:nil problem:&problem]);
        XCTAssertTrue([problem containsString:@"sign in again"], @"%@", problem);
    }];
}

// A GOG Linux installer as it is built: a script with a zip behind it.
static NSData *GMFakeShellInstaller(NSString *dir)
{
    NSString *zip = [dir stringByAppendingPathComponent:@"payload.zip"];
    NSString *py = [NSString stringWithFormat:@"import zipfile\nz = zipfile.ZipFile(%@, 'w')\n"
                                              @"z.writestr('scripts/mojosetup.lua', 'x')\n"
                                              @"i = zipfile.ZipInfo('data/noarch/start.sh'); i.external_attr = 0o755 << 16; z.writestr(i, '#!/bin/sh\\n')\n"
                                              @"z.writestr('data/noarch/game/data.bin', 'game data')\n"
                                              @"z.writestr('data/noarch/gameinfo', 'Glass Orchard\\n1.1\\n')\nz.close()\n",
                                              [NSString stringWithFormat:@"'%@'", zip]];
    NSString *out = nil;
    [GMProcess tool:[GMProcess toolNamed:@"python3"] ?: @"/usr/bin/python3" arguments:@[ @"-c", py ] output:&out];
    NSMutableData *d = [[@"#!/bin/sh\n# This script was generated using Makeself\nexit 0\n" dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    NSData *z = [NSData dataWithContentsOfFile:zip];
    if (!z) return nil;
    [d appendData:z];
    return d;
}

- (void)testUnpackedTask
{
    GMFakeLibrary *lib = [GMFakeLibrary library];
    if (!lib) return;
    if (![GMProcess toolNamed:@"unzip"]) {
        XCTFail(@"unzip isn't installed");
        return;
    }
    NSString *root = GMInstallTemp(@"ut");
    NSData *sh = GMFakeShellInstaller(root);
    XCTAssertNotNil(sh, @"the fake installer couldn't be made (python3)");
    if (!sh) return;
    NSURL *record = [NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"installs.json"]];
    [lib.context performBlockAndWait:^{
        GMGame *g = [lib gameWithID:1005 title:@"Glass Orchard" slug:@"glass_orchard"];
        [lib setOf:g.orderedProducts[0] os:@"linux" language:@"English" version:@"1.1" files:@[ @"glass_orchard_1_1.sh" ] content:@[ sh ]];
        GMInstallRequest *q = [[GMInstallRequest alloc] init];
        q.os = @"linux";
        q.game = g;
        q.root = [root stringByAppendingString:@"/GOG Games"];
        q.keep = @[ lib.root ];
        GMInstalls *(^read)(void) = ^GMInstalls * { return [GMInstalls fromRecord:record]; };
        GMInstallPlan *p = [GMInstallPlan planFor:q installs:read()];
        XCTAssertNil(p.refusal);
        GMInstallTask *t = [[GMInstallTask alloc] initWithPlan:p request:q installs:read() source:[[GMFolderSource alloc] initWithLibrary:lib.root]];
        t.readInstalls = read;
        t.recordFile = record;
        t.logsFolder = [root stringByAppendingString:@"/logs"];
        XCTAssertTrue([t prepareVerifying:YES], @"%@", p.refusal);
        [t run];
        XCTAssertEqual(t.done, 1, @"%@", p.steps[0].note);
        NSString *dir = [root stringByAppendingString:@"/GOG Games/Glass Orchard"];
        XCTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:[dir stringByAppendingPathComponent:@"game/data.bin"]]);
        GMInstalled *in = [read() installedWithID:1005];
        XCTAssertEqual(in.origin, GMInstallUnpacked);
        XCTAssertEqualObjects(in.version, @"1.1");
#ifndef _WIN32
        XCTAssertEqualObjects([in programFor:nil].path, [dir stringByAppendingPathComponent:@"start.sh"]);
#endif

        q.mode = GMPlanReinstall;
        GMInstallPlan *re = [GMInstallPlan planFor:q installs:read()];
        XCTAssertNil(re.refusal);
        XCTAssertEqual(re.mode, GMPlanReinstall);

        q.mode = GMPlanUninstall;
        GMInstallPlan *un = [GMInstallPlan planFor:q installs:read()];
        XCTAssertNil(un.refusal);
        XCTAssertEqual(un.steps[0].method, GMMethodRemove);
        GMInstallTask *u = [[GMInstallTask alloc] initWithPlan:un request:q installs:read() source:[[GMFolderSource alloc] initWithLibrary:lib.root]];
        u.readInstalls = read;
        u.recordFile = record;
        u.logsFolder = t.logsFolder;
        XCTAssertTrue([u prepareVerifying:YES], @"%@", un.refusal);
        [u run];
        XCTAssertEqual(u.done, 1, @"%@", un.steps[0].note);
        XCTAssertFalse([[NSFileManager defaultManager] fileExistsAtPath:dir]);
        XCTAssertEqual(read().list.count, 0u);
    }];
}

#ifdef __APPLE__
- (void)testPackageTask
{
    GMFakeLibrary *lib = [GMFakeLibrary library];
    if (!lib) return;
    NSString *root = GMInstallTemp(@"pk");
    NSString *payload = [root stringByAppendingPathComponent:@"payload"];
    GMWrite([payload stringByAppendingPathComponent:@"Eight.app/Contents/MacOS/Eight"], @"#!/bin/sh\n");
    NSString *pkg = [root stringByAppendingPathComponent:@"eight.pkg"];
    NSString *out = nil;
    NSArray *args = @[ @"--root", payload, @"--install-location", @"/Applications", @"--identifier", @"com.gog.eight", @"--version", @"1", pkg ];
    int built = [GMProcess tool:@"/usr/bin/pkgbuild" arguments:args output:&out];
    XCTAssertEqual(built, 0, @"%@", out);
    NSURL *record = [NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"installs.json"]];
    [lib.context performBlockAndWait:^{
        GMGame *g = [lib gameWithID:8 title:@"Eight" slug:@"eight"];
        [lib setOf:g.orderedProducts[0] os:@"mac" language:@"English" version:@"1" files:@[ @"eight.pkg" ] content:@[ [NSData dataWithContentsOfFile:pkg] ]];
        GMInstallRequest *q = [[GMInstallRequest alloc] init];
        q.os = @"mac";
        q.game = g;
        q.root = [root stringByAppendingString:@"/Apps"];
        GMInstalls *(^read)(void) = ^GMInstalls * { return [GMInstalls fromRecord:record]; };
        GMInstallPlan *p = [GMInstallPlan planFor:q installs:read()];
        GMInstallTask *t = [[GMInstallTask alloc] initWithPlan:p request:q installs:read() source:[[GMFolderSource alloc] initWithLibrary:lib.root]];
        t.readInstalls = read;
        t.recordFile = record;
        t.logsFolder = [root stringByAppendingString:@"/logs"];
        XCTAssertTrue([t prepareVerifying:YES], @"%@", p.refusal);
        [t run];
        XCTAssertEqual(t.done, 1, @"%@", p.steps[0].note);
        GMInstalled *in = [read() installedWithID:8];
        XCTAssertEqualObjects([in programFor:nil].path, [root stringByAppendingString:@"/Apps/Eight/Eight.app"]);
    }];
}

/* GOG's own package: no payload, the game in the scripts' payload, its
   postinstall naming where it goes (an app bundle, or the game's folder),
   a support script run with --install-path. */
- (void)testGOGPackageTask
{
    [self checkGOGPackage:@"Nine.app" game:9 title:@"Nine" payload:@[ @"Contents/MacOS/Nine", @"Extras/Manual.pdf" ] into:@"Nine/Nine.app" program:@"Nine/Nine.app"];
    [self checkGOGPackage:@"Ten" game:10 title:@"Ten" payload:@[ @"Ten EX.app/Contents/MacOS/Ten", @"game.kpf" ] into:@"Ten" program:@"Ten/Ten EX.app"];
}

- (void)checkGOGPackage:(NSString *)bundle game:(int64_t)gid title:(NSString *)title payload:(NSArray<NSString *> *)payload into:(NSString *)into program:(NSString *)program
{
    GMFakeLibrary *lib = [GMFakeLibrary library];
    if (!lib) return;
    NSString *root = GMInstallTemp(@"gp");
    NSString *scripts = [root stringByAppendingPathComponent:@"scripts"];
    for (NSString *f in payload) GMWrite([[scripts stringByAppendingPathComponent:@"payload"] stringByAppendingPathComponent:f], f);
    GMWrite([scripts stringByAppendingPathComponent:@"postinstall"],
            [NSString stringWithFormat:@"#!/bin/bash\n# www.gog.com\ngog_bundle_name=\"%@\"\ngog_installer_type=\"game\"\nexit 1\n", bundle]);
    GMWrite([scripts stringByAppendingPathComponent:@"support/fix.sh"], @"echo \"$1\" > \"${1#--install-path=}/fixed\"\n");
    chmod([scripts stringByAppendingPathComponent:@"postinstall"].fileSystemRepresentation, 0755);
    NSString *pkg = [root stringByAppendingPathComponent:@"game.pkg"];
    NSString *out = nil;
    NSArray *args = @[ @"--nopayload", @"--scripts", scripts, @"--install-location", @"/Applications", @"--identifier", @"com.gog.pkg-installer", @"--version", @"0", pkg ];
    int built = [GMProcess tool:@"/usr/bin/pkgbuild" arguments:args output:&out];
    XCTAssertEqual(built, 0, @"%@", out);
    NSURL *record = [NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"installs.json"]];
    [lib.context performBlockAndWait:^{
        GMGame *g = [lib gameWithID:gid title:title slug:title.lowercaseString];
        [lib setOf:g.orderedProducts[0] os:@"mac" language:@"English" version:@"1" files:@[ @"game.pkg" ] content:@[ [NSData dataWithContentsOfFile:pkg] ]];
        GMInstallRequest *q = [[GMInstallRequest alloc] init];
        q.os = @"mac";
        q.game = g;
        q.root = [root stringByAppendingString:@"/Apps"];
        GMInstalls *(^read)(void) = ^GMInstalls * { return [GMInstalls fromRecord:record]; };
        GMInstallPlan *p = [GMInstallPlan planFor:q installs:read()];
        GMInstallTask *t = [[GMInstallTask alloc] initWithPlan:p request:q installs:read() source:[[GMFolderSource alloc] initWithLibrary:lib.root]];
        t.readInstalls = read;
        t.recordFile = record;
        t.logsFolder = [root stringByAppendingString:@"/logs"];
        XCTAssertTrue([t prepareVerifying:YES], @"%@", p.refusal);
        [t run];
        XCTAssertEqual(t.done, 1, @"%@: %@", bundle, p.steps[0].note);
        NSString *dest = [[root stringByAppendingString:@"/Apps"] stringByAppendingPathComponent:into];
        NSFileManager *fm = [NSFileManager defaultManager];
        for (NSString *f in payload) XCTAssertTrue([fm fileExistsAtPath:[dest stringByAppendingPathComponent:f]], @"%@: %@", bundle, f);
        NSString *fixed = [NSString stringWithContentsOfFile:[dest stringByAppendingPathComponent:@"fixed"] encoding:NSUTF8StringEncoding error:NULL];
        XCTAssertEqualObjects(GMTrim(fixed ?: @""), [@"--install-path=" stringByAppendingString:dest]);
        GMInstalled *in = [read() installedWithID:gid];
        XCTAssertEqualObjects([in programFor:nil].path, [[root stringByAppendingString:@"/Apps"] stringByAppendingPathComponent:program]);
    }];
}
#endif

@end
