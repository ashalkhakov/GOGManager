// This is free and unencumbered software released into the public domain.

#import "GMInstalls.h"
#import "GMBase.h"

@interface GMInstalls ()
@property (nonatomic) BOOL ok;
@property (nonatomic, copy) NSArray<GMInstalled *> *list;
@property (nonatomic, copy, nullable) NSString *galaxyFolder;
@end

static BOOL GMIsDir(NSString *path)
{
    BOOL d = NO;
    return path && [[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&d] && d;
}

static BOOL GMIsFile(NSString *path)
{
    BOOL d = NO;
    return path && [[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&d] && !d;
}

// Whether a path from a .info file stays inside the game's folder:
// relative, with no drive, stream, or ".." on the way.
static BOOL GMRelativeInside(NSString *p)
{
    if (!p.length || [p hasPrefix:@"/"] || [p hasPrefix:@"\\"]) return NO;
    for (NSUInteger i = 0; i < p.length; i++) {
        unichar c = [p characterAtIndex:i];
        if (c == ':' || c < 0x20) return NO;
    }
    for (NSString *part in [[p stringByReplacingOccurrencesOfString:@"\\" withString:@"/"] componentsSeparatedByString:@"/"])
        if ([GMTrim(part) isEqual:@".."]) return NO;
    return YES;
}

static NSString *GMJoin(NSString *dir, NSString *rel)
{
    return [[NSString stringWithFormat:@"%@/%@", dir, rel] stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
}

// The uninstaller's number if path is unins###.exe directly in dir, else -1.
static int GMUninstallerNumber(NSString *path, NSString *dir)
{
    if (!path || path.length != dir.length + 1 + 12 || !GMPathUnder(path, dir)) return -1;
    NSString *f = [path substringFromIndex:dir.length + 1];
    if (!GMEqualFold([f substringToIndex:5], @"unins") || !GMEqualFold([f substringFromIndex:8], @".exe")) return -1;
    int n = 0;
    for (NSUInteger i = 5; i < 8; i++) {
        unichar c = [f characterAtIndex:i];
        if (c < '0' || c > '9') return -1;
        n = n * 10 + (c - '0');
    }
    return n;
}

// The program of a command line: quoted, or up to a space.
static NSString *GMCommandProgram(NSString *cmd)
{
    cmd = GMTrim(cmd ?: @"");
    if ([cmd hasPrefix:@"\""]) return [[cmd substringFromIndex:1] componentsSeparatedByString:@"\""][0];
    return [cmd componentsSeparatedByString:@" "][0];
}

// The .exe programs of a goggame-<id>.info's playTasks, each inside dir
// and there.
static NSArray<GMProgram *> *GMInfoPrograms(NSString *dir, int64_t gogID)
{
    NSString *file = [NSString stringWithFormat:@"%@/goggame-%lld.info", dir, (long long)gogID];
    NSData *data = [NSData dataWithContentsOfFile:file];
    if (data.length >= 3 && !memcmp(data.bytes, "\xef\xbb\xbf", 3)) data = [data subdataWithRange:NSMakeRange(3, data.length - 3)];
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    NSArray *tasks = [json isKindOfClass:[NSDictionary class]] ? json[@"playTasks"] : nil;
    NSMutableArray<GMProgram *> *r = [NSMutableArray array];
    BOOL anyPrimary = NO;
    for (NSDictionary *t in [tasks isKindOfClass:[NSArray class]] ? tasks : @[]) {
        if (![t isKindOfClass:[NSDictionary class]]) continue;
        NSString *type = t[@"type"], *rel = t[@"path"], *wd = t[@"workingDir"], *name = GMTrim([t[@"name"] description] ?: @"");
        id cat = t[@"category"];
        if (![type isEqual:@"FileTask"] || ![rel isKindOfClass:[NSString class]] || !GMRelativeInside(rel) || !GMHasSuffixFold(rel, @".exe") ||
            (cat && ![cat isEqual:@"game"] && ![cat isEqual:@"tool"]) || ([wd isKindOfClass:[NSString class]] && wd.length && !GMRelativeInside(wd)) ||
            ![t[@"name"] isKindOfClass:[NSString class]] || !name.length)
            continue;
        NSString *full = GMJoin(dir, rel);
        if (!GMIsFile(full)) continue;
        GMProgram *p = [[GMProgram alloc] init];
        p.name = name;
        p.path = full;
        p.dir = [wd isKindOfClass:[NSString class]] && wd.length ? GMJoin(dir, wd) : dir;
        p.args = [t[@"arguments"] isKindOfClass:[NSString class]] ? t[@"arguments"] : @"";
        p.primary = [t[@"isPrimary"] boolValue] && !anyPrimary;
        p.tool = [cat isEqual:@"tool"];
        anyPrimary |= p.primary;
        [r addObject:p];
    }
    for (GMProgram *p in r) {
        if (anyPrimary) break;
        if (!p.tool) p.primary = anyPrimary = YES;
    }
    return r;
}

// Without a .info, the one program the registration names, if it is
// inside the game's folder.
static NSArray<GMProgram *> *GMRegistryPrograms(GMRegistryKey *k, GMInstalled *in)
{
    NSString *exe = GMInstallPath([k text:@"exe"]), *wd = GMInstallPath([k text:@"workingDir"]);
    if (!exe || !GMPathUnder(exe, in.path) || exe.length == in.path.length || !GMHasSuffixFold(exe, @".exe") || !GMIsFile(exe)) return @[];
    GMProgram *p = [[GMProgram alloc] init];
    p.name = in.name.length ? in.name : @"Game";
    p.path = exe;
    p.dir = wd && GMPathUnder(wd, in.path) ? wd : in.path;
    p.args = [k text:@"launchParam"] ?: @"";
    p.primary = YES;
    return @[ p ];
}

// Whether the folder holds Galaxy's file list: sections counting files,
// files_counter first in each.
static BOOL GMGalaxyList(NSString *dir)
{
    NSFileHandle *h = [NSFileHandle fileHandleForReadingAtPath:[dir stringByAppendingPathComponent:@"goggame-galaxyFileList.ini"]];
    NSData *head = [h readDataOfLength:1 << 12];
    [h closeFile];
    NSString *s = head ? [[NSString alloc] initWithData:head encoding:NSISOLatin1StringEncoding] : nil;
    for (NSString *line in [s componentsSeparatedByString:@"\n"])
        if ([GMTrim(line) hasPrefix:@"files_counter="]) return YES;
    return NO;
}

@implementation GMInstalls

static NSString *GMInstallsFolder;

+ (NSString *)folder
{
    @synchronized(self) {
        if (GMInstallsFolder) return GMInstallsFolder;
    }
#if defined(__APPLE__)
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/GOGManager"];
#elif defined(_WIN32)
    NSString *local = [NSProcessInfo processInfo].environment[@"LOCALAPPDATA"];
    return [local.length ? local : NSHomeDirectory() stringByAppendingPathComponent:@"GOGManager"];
#else
    NSString *xdg = [NSProcessInfo processInfo].environment[@"XDG_DATA_HOME"];
    return xdg.length ? [xdg stringByAppendingPathComponent:@"gogmanager"] : [NSHomeDirectory() stringByAppendingPathComponent:@".local/share/gogmanager"];
#endif
}

+ (void)setFolder:(NSString *)folder
{
    @synchronized(self) {
        GMInstallsFolder = [folder copy];
    }
}

+ (NSURL *)recordFile
{
    return [NSURL fileURLWithPath:[[self folder] stringByAppendingPathComponent:@"installs.json"]];
}

+ (instancetype)onThisMachine
{
    GMRegistry *reg = [GMRegistry system];
    return reg ? [self fromRegistry:reg] : [self fromRecord:[self recordFile]];
}

- (void)sortList:(NSMutableArray<GMInstalled *> *)list
{
    [list sortUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"gogID" ascending:YES] ]];
    _list = list;
}

+ (instancetype)fromRegistry:(GMRegistry *)reg
{
    GMInstalls *r = [[self alloc] init];
    NSString *client = GMInstallPath([[reg keyAt:@"SOFTWARE\\GOG.com\\GalaxyClient\\paths"] text:@"client"]);
    if (client) r.galaxyFolder = [client hasSuffix:@"/"] ? [client stringByAppendingString:@"Games"] : [client stringByAppendingString:@"/Games"];
    GMRegistryKey *games = [reg keyAt:@"SOFTWARE\\GOG.com\\Games"];
    r.ok = games.found || games.missing;
    NSMutableArray *list = [NSMutableArray array];
    for (NSString *sk in games.subkeys) {
        int64_t gid = 0;
        if (!GMParseInt(sk, &gid) || gid <= 0) continue;
        GMRegistryKey *k = [reg keyAt:[@"SOFTWARE\\GOG.com\\Games\\" stringByAppendingString:sk]];
        if (!k.found) continue;
        GMInstalled *in = [[GMInstalled alloc] init];
        in.gogID = gid;
        int64_t base = 0;
        in.baseID = GMParseInt([k text:@"dependsOn"], &base) && base > 0 && base != gid ? base : 0;
        in.name = [k text:@"gameName"] ?: @"";
        in.path = GMInstallPath([k text:@"path"]);
        in.version = [k text:@"ver"] ?: @"";
        in.language = [k text:@"installer_language"] ?: [k text:@"language"] ?: @"";
        in.code = [k text:@"lang_code"];
        in.date = [k text:@"INSTALLDATE"];
        in.saves = GMInstallPath([k text:@"SAVEGAMEFOLDER"]);
        in.present = GMIsDir(in.path);

        // The uninstaller: the registration's and Inno's must agree
        GMRegistryKey *un = [reg keyAt:[NSString stringWithFormat:@"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\%@_is1", sk]];
        NSString *mine = GMInstallPath([k text:@"uninstallCommand"]);
        NSString *inno = GMInstallPath(GMCommandProgram([un text:@"UninstallString"]));
        NSString *exe = mine ?: inno;
        int n = in.path ? GMUninstallerNumber(exe, in.path) : -1;
        if (n >= 0 && (!inno || GMEqualFold(inno, exe)) && un.found && GMIsFile(exe)) {
            in.uninstaller = exe;
            in.uninstallerNumber = n;
        }
        int64_t kb = [un number:@"EstimatedSize"];
        in.size = kb >= 0 ? kb * 1024 : -1;
        if (!in.version.length) in.version = [un text:@"DisplayVersion"] ?: @"";

        BOOL marker = in.present && GMGalaxyList(in.path);
        in.origin = marker || (r.galaxyFolder && GMPathUnder(in.path, r.galaxyFolder)) ? GMInstallGalaxy : GMInstallOffline;
        if (in.present) {
            in.programs = GMInfoPrograms(in.path, gid);
            if (!in.programs.count && !in.baseID) in.programs = GMRegistryPrograms(k, in);
        }
        [list addObject:in];
    }
    [r sortList:list];
    return r;
}

static NSArray *GMRecordEntries(NSURL *file, BOOL *ok)
{
    NSData *data = [NSData dataWithContentsOfURL:file];
    if (!data) {
        *ok = ![[NSFileManager defaultManager] fileExistsAtPath:file.path];
        return @[];
    }
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    NSArray *list = [json isKindOfClass:[NSDictionary class]] ? json[@"installs"] : nil;
    *ok = [list isKindOfClass:[NSArray class]];
    return *ok ? list : @[];
}

+ (instancetype)fromRecord:(NSURL *)file
{
    GMInstalls *r = [[self alloc] init];
    BOOL ok = NO;
    NSMutableArray *list = [NSMutableArray array];
    for (NSDictionary *d in GMRecordEntries(file, &ok)) {
        GMInstalled *in = [GMInstalled installedFromRecord:d];
        if (in) [list addObject:in];
    }
    r.ok = ok;
    [r sortList:list];
    return r;
}

static BOOL GMWriteRecord(NSURL *file, NSArray *entries)
{
    [[NSFileManager defaultManager] createDirectoryAtURL:[file URLByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:NULL];
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{ @"installs": entries } options:NSJSONWritingPrettyPrinted error:NULL];
    return [data writeToURL:file atomically:YES];
}

+ (BOOL)record:(GMInstalled *)installed inFile:(NSURL *)file
{
    BOOL ok = NO;
    NSMutableArray *keep = [NSMutableArray array];
    for (NSDictionary *d in GMRecordEntries(file, &ok))
        if (![d isKindOfClass:[NSDictionary class]] || [d[@"id"] longLongValue] != installed.gogID) [keep addObject:d];
    if (!ok) return NO;
    [keep addObject:installed.record];
    return GMWriteRecord(file, keep);
}

+ (BOOL)forget:(int64_t)gogID inFile:(NSURL *)file
{
    BOOL ok = NO;
    NSMutableArray *keep = [NSMutableArray array];
    for (NSDictionary *d in GMRecordEntries(file, &ok))
        if (![d isKindOfClass:[NSDictionary class]] || [d[@"id"] longLongValue] != gogID) [keep addObject:d];
    return ok && GMWriteRecord(file, keep);
}

- (GMInstalled *)installedWithID:(int64_t)gogID
{
    for (GMInstalled *in in _list)
        if (in.gogID == gogID) return in;
    return nil;
}

- (NSArray<GMInstalled *> *)dlcOf:(int64_t)gogID
{
    NSMutableArray *r = [NSMutableArray array];
    for (GMInstalled *in in _list)
        if (in.baseID == gogID) [r addObject:in];
    return r;
}

+ (NSURL *)choicesFile
{
    return [NSURL fileURLWithPath:[[self folder] stringByAppendingPathComponent:@"programs.json"]];
}

+ (NSDictionary *)choiceFor:(int64_t)gogID
{
    return [self choiceFor:gogID inFile:[self choicesFile]];
}

+ (BOOL)remember:(NSDictionary *)choice for:(int64_t)gogID
{
    return [self remember:choice for:gogID inFile:[self choicesFile]];
}

+ (NSDictionary *)choiceFor:(int64_t)gogID inFile:(NSURL *)file
{
    NSData *data = [NSData dataWithContentsOfURL:file];
    NSDictionary *all = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    NSDictionary *c = [all isKindOfClass:[NSDictionary class]] ? all[[NSString stringWithFormat:@"%lld", (long long)gogID]] : nil;
    return [c isKindOfClass:[NSDictionary class]] ? c : nil;
}

+ (BOOL)remember:(NSDictionary *)choice for:(int64_t)gogID inFile:(NSURL *)file
{
    NSData *data = [NSData dataWithContentsOfURL:file];
    id all = data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:NULL] : nil;
    NSMutableDictionary *choices = [all isKindOfClass:[NSMutableDictionary class]] ? all : [NSMutableDictionary dictionary];
    choices[[NSString stringWithFormat:@"%lld", (long long)gogID]] = choice;
    [[NSFileManager defaultManager] createDirectoryAtURL:[file URLByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:NULL];
    NSData *out = [NSJSONSerialization dataWithJSONObject:choices options:NSJSONWritingPrettyPrinted error:NULL];
    return out && [out writeToURL:file atomically:YES];
}

@end
