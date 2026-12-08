// This is free and unencumbered software released into the public domain.

#import "GMInstallTask.h"
#import "GMProcess.h"
#import "GMMD5.h"
#import "GMHTTP.h"
#import "GMScan.h"
#import "GMBase.h"
#import "GMLanguages.h"

static BOOL GMIsDirectory(NSString *path)
{
    BOOL d = NO;
    return path && [[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&d] && d;
}

static NSString *GMNowStamp(void)
{
    NSDateFormatter *f = [[NSDateFormatter alloc] init];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    return [f stringFromDate:[NSDate date]];
}

#pragma mark - The library's folder

@implementation GMFolderSource {
    NSString *_root;
}

- (instancetype)initWithLibrary:(NSString *)root
{
    if ((self = [super init])) _root = [root copy];
    return self;
}

- (NSString *)partsOf:(GMFileSet *)set into:(NSString *)into program:(NSString **)program verify:(BOOL (^)(void))verify unchecked:(NSInteger *)unchecked progress:(void (^)(int64_t, int64_t))progress stop:(BOOL (^)(void))stop problem:(NSString **)problem
{
    NSArray<GMGameFile *> *parts = set.orderedMembers;
    NSString *first = [_root stringByAppendingPathComponent:[GMScan relativePathOf:parts.firstObject]];
    int64_t total = set.bytes, done = 0;
    *unchecked = 0;
    for (GMGameFile *f in parts) {
        if (stop && stop()) return nil;
        NSString *path = [_root stringByAppendingPathComponent:[GMScan relativePathOf:f]];
        if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
            *problem = [NSString stringWithFormat:@"%@ isn't in the library", f.filename];
            return nil;
        }
        if (!verify()) {
            (*unchecked)++;
        } else if (!f.verifiedAsGOGs && f.md5.length) {
            int64_t size = [[[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL] fileSize];
            NSString *md5 = [GMMD5 hexOfFile:path from:0 length:size];
            if (!md5) {
                *problem = [NSString stringWithFormat:@"%@ couldn't be read", f.filename];
                return nil;
            }
            if (!GMEqualFold(md5, f.md5)) {
                *problem = [NSString stringWithFormat:@"%@ doesn't match GOG's MD5: download it again", f.filename];
                return nil;
            }
        }
        done += f.bytes > 0 ? f.bytes : 0;
        if (progress) progress(done, total);
    }
    *program = first;
    return [first stringByDeletingLastPathComponent];
}

- (void)finish
{
}

@end

@implementation GMServerSource {
    NSURL *_server;
    BOOL (^_authorize)(NSMutableURLRequest *, BOOL);
}

- (instancetype)initWithServer:(NSURL *)server authorize:(BOOL (^)(NSMutableURLRequest *, BOOL))authorize
{
    if ((self = [super init])) {
        _server = server;
        _authorize = [authorize copy];
    }
    return self;
}

// One part into path, hashed as it comes: nil, or why not.
- (NSString *)fetch:(GMGameFile *)f to:(NSString *)path verify:(BOOL (^)(void))verify checked:(BOOL *)checked progress:(void (^)(int64_t))progress cancel:(GMCancel *)cancel
{
    NSURL *url = [NSURL URLWithString:[@"files/" stringByAppendingString:[f.id stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLPathAllowedCharacterSet]]]
                        relativeToURL:_server];
    for (BOOL refresh = NO;; refresh = YES) {
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
        req.timeoutInterval = 120;
        if (_authorize && !_authorize(req, refresh)) return @"the server's sign-in has run out: sign in again";
        [[NSFileManager defaultManager] createFileAtPath:path contents:nil attributes:nil];
        NSFileHandle *out = [NSFileHandle fileHandleForWritingAtPath:path];
        if (!out) return [NSString stringWithFormat:@"%@ couldn't be written in %@", f.filename, GMShownPath(path.stringByDeletingLastPathComponent)];
        GMMD5 *md5 = [[GMMD5 alloc] init];
        __block BOOL hashing = f.md5.length && verify();
        __block int64_t got = 0;
        __block NSString *writeProblem = nil;
        GMHTTPResponse *r = [GMHTTP requestOfServer:req
                                               sink:^BOOL(GMHTTPResponse *resp, NSData *data) {
                                           if (resp.status != 200) return YES;
                                           @try {
                                               [out writeData:data];
                                           } @catch (NSException *e) {
                                               writeProblem = [NSString stringWithFormat:@"%@ couldn't be written: %@", f.filename, e.reason];
                                               return NO;
                                           }
                                           hashing = hashing && verify();
                                           if (hashing) [md5 updateWithData:data];
                                           got += data.length;
                                           if (progress) progress(got);
                                           return YES;
                                       }
                                     cancel:cancel];
        [out closeFile];
        if (writeProblem) return writeProblem;
        if (r.kind == GMHTTPCancelled) return @"stopped";
        if (r.kind != GMHTTPOK) return [NSString stringWithFormat:@"%@ couldn't be fetched from the server: %@", f.filename, r.error ?: @"no answer"];
        if (r.status == 401 && !refresh) continue;
        if (r.status == 401 || r.status == 403) return @"the server refused the installer: sign in again";
        if (r.status == 404) return [NSString stringWithFormat:@"%@ isn't in the server's library, whole", f.filename];
        if (r.status != 200) return [NSString stringWithFormat:@"%@ couldn't be fetched from the server (HTTP %ld)", f.filename, (long)r.status];
        if (f.bytes > 0 && got != f.bytes) return [NSString stringWithFormat:@"%@ came short from the server", f.filename];
        if (hashing && !GMEqualFold(md5.hexDigest, f.md5)) return [NSString stringWithFormat:@"%@ doesn't match GOG's MD5: download it again", f.filename];
        *checked = hashing;
        return nil;
    }
}

- (NSString *)partsOf:(GMFileSet *)set into:(NSString *)into program:(NSString **)program verify:(BOOL (^)(void))verify unchecked:(NSInteger *)unchecked progress:(void (^)(int64_t, int64_t))progress stop:(BOOL (^)(void))stop problem:(NSString **)problem
{
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm createDirectoryAtPath:into withIntermediateDirectories:YES attributes:nil error:NULL]) {
        *problem = [NSString stringWithFormat:@"%@ couldn't be made", GMShownPath(into)];
        return nil;
    }
    int64_t total = set.bytes;
    NSNumber *free = [fm attributesOfFileSystemForPath:into error:NULL][NSFileSystemFreeSize];
    if (free && total > 0 && free.longLongValue < total) {
        *problem = [NSString stringWithFormat:@"%@ hasn't room for the installer (%lld MB)", GMShownPath(into), (long long)(total / 1000000)];
        return nil;
    }
    GMCancel *cancel = [[GMCancel alloc] init];
    __block BOOL watching = YES;
    if (stop) {
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
            while (watching && !cancel.stopped) {
                if (stop()) [cancel stop];
                [NSThread sleepForTimeInterval:0.25];
            }
        });
    }
    *unchecked = 0;
    int64_t before = 0;
    NSString *why = nil;
    for (GMGameFile *f in set.orderedMembers) {
        NSString *path = [into stringByAppendingPathComponent:f.filename.lastPathComponent];
        if (!*program) *program = path;
        int64_t base = before;
        BOOL checked = NO;
        why = [self fetch:f to:path verify:verify checked:&checked progress:^(int64_t got) { if (progress) progress(base + got, total); } cancel:cancel];
        if (why) break;
        if (!checked && f.md5.length) (*unchecked)++;
        before += f.bytes > 0 ? f.bytes : 0;
    }
    watching = NO;
    if (why) {
        *program = nil;
        *problem = why;
        return nil;
    }
    return into;
}

- (void)finish
{
}

@end

#pragma mark - Running a step

@implementation GMStepRunner

static NSString *GMUnique(NSString *dir, NSString *name)
{
    return [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@", name, [NSUUID UUID].UUIDString]];
}

// Everything in from moved into to, merged: what is there already is
// replaced, folder by folder.
static BOOL GMMerge(NSString *from, NSString *to, NSString **problem)
{
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm createDirectoryAtPath:to withIntermediateDirectories:YES attributes:nil error:NULL]) {
        *problem = [NSString stringWithFormat:@"%@ couldn't be made", GMShownPath(to)];
        return NO;
    }
    for (NSString *name in [fm contentsOfDirectoryAtPath:from error:NULL]) {
        NSString *src = [from stringByAppendingPathComponent:name], *dst = [to stringByAppendingPathComponent:name];
        if (GMIsDirectory(src) && GMIsDirectory(dst)) {
            if (!GMMerge(src, dst, problem)) return NO;
            continue;
        }
        [fm removeItemAtPath:dst error:NULL];
        NSError *e = nil;
        if (![fm moveItemAtPath:src toPath:dst error:&e]) {
            *problem = [NSString stringWithFormat:@"%@ couldn't be put in place: %@", name, e.localizedDescription];
            return NO;
        }
    }
    return YES;
}

static GMInstalled *GMMade(GMInstallStep *st, GMInstallTask *t, GMInstallOrigin origin)
{
    GMGame *g = t.plan.game;
    GMInstalled *in = [[GMInstalled alloc] init];
    GMProduct *p = st.set.product;
    in.gogID = st.regID ? st.regID : st.kind == GMStepGame ? g.gogID : -(g.gogID * 1000 + (p ? p.position : 999));
    in.baseID = st.kind == GMStepDLC ? g.gogID : 0;
    in.name = st.kind == GMStepGame ? g.title : st.title;
    in.path = st.dir;
    in.version = st.version ?: @"";
    in.language = st.language ?: @"";
    in.date = GMNowStamp();
    in.origin = origin;
    in.present = YES;
    return in;
}

static NSArray<GMProgram *> *GMUnpackedPrograms(NSString *dir, NSString *title)
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray *r = [NSMutableArray array];
    for (NSString *name in [[fm contentsOfDirectoryAtPath:dir error:NULL] sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *path = [dir stringByAppendingPathComponent:name];
        BOOL app = [name hasSuffix:@".app"] && GMIsDirectory(path);
        BOOL start = [name isEqual:@"start.sh"] && [fm isExecutableFileAtPath:path];
        if (!app && !start) continue;
        GMProgram *g = [[GMProgram alloc] init];
        g.name = app ? [name stringByDeletingPathExtension] : title;
        g.path = path;
        g.dir = dir;
        g.args = @"";
        g.primary = !r.count;
        [r addObject:g];
    }
    return r;
}

// GOG's Linux installer: a MojoSetup script with a zip behind it, whose
// data/noarch is the game.
- (BOOL)unpackShell:(GMInstallStep *)st task:(GMInstallTask *)t problem:(NSString **)problem
{
    NSString *unzip = [GMProcess toolNamed:@"unzip"];
    if (!unzip) {
        *problem = @"unzip isn't installed";
        return NO;
    }
    NSString *tmp = GMUnique(t.workFolder, @"unpack");
    NSString *out = nil;
    int status = [GMProcess tool:unzip arguments:@[ @"-qq", @"-o", st.program, @"data/noarch/*", @"-d", tmp ] output:&out];
    NSString *noarch = [tmp stringByAppendingPathComponent:@"data/noarch"];
    if ((status != 0 && status != 1) || !GMIsDirectory(noarch)) {
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:NULL];
        *problem = [NSString stringWithFormat:@"it couldn't be unpacked (unzip: %@)", GMTrim(out ?: @"") ?: @(status)];
        return NO;
    }
    BOOL ok = GMMerge(noarch, st.dir, problem);
    [[NSFileManager defaultManager] removeItemAtPath:tmp error:NULL];
    return ok;
}

// A shell script's value of name, set as name="value" on a line of its own.
static NSString *GMScriptValue(NSString *script, NSString *name)
{
    NSString *start = [name stringByAppendingString:@"=\""];
    for (NSString *line in [script componentsSeparatedByString:@"\n"]) {
        NSString *l = GMTrim(line);
        if (![l hasPrefix:start] || ![l hasSuffix:@"\""] || l.length <= start.length) continue;
        return [l substringWithRange:NSMakeRange(start.length, l.length - start.length - 1)];
    }
    return nil;
}

// GOG's own layout: the game in the scripts' payload, which its
// postinstall moves into <folder>/<gog_bundle_name> (a DLC's into the
// game's), then runs support/*.sh with --install-path, in name order. A
// bundle name that is an app's is the app in the game's folder; any other
// is the game's folder itself.
- (BOOL)unpackGOGScripts:(NSString *)scripts into:(NSString *)dir problem:(NSString **)problem
{
    NSString *post = [NSString stringWithContentsOfFile:[scripts stringByAppendingPathComponent:@"postinstall"] encoding:NSUTF8StringEncoding error:NULL];
    NSString *bundle = GMScriptValue(post ?: @"", @"gog_bundle_name");
    if (!bundle.length || !GMSafeName(bundle)) {
        *problem = @"its package names no place to install to";
        return NO;
    }
    NSString *dest = [bundle hasSuffix:@".app"] ? [dir stringByAppendingPathComponent:bundle] : dir;
    if (!GMMerge([scripts stringByAppendingPathComponent:@"payload"], dest, problem)) return NO;
    NSString *support = [scripts stringByAppendingPathComponent:@"support"];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray *found = [NSMutableArray array];
    for (NSString *name in [fm contentsOfDirectoryAtPath:support error:NULL])
        if ([name hasSuffix:@".sh"]) [found addObject:[support stringByAppendingPathComponent:name]];
    [found sortUsingSelector:@selector(compare:)];
    for (NSString *script in found) {
        int64_t code = 0;
        BOOL detached = NO;
        NSString *why = nil;
        NSString *args = [NSString stringWithFormat:@"\"%@\" \"--install-path=%@\"", script, dest];
        if (![GMProcess run:@"/bin/bash" arguments:args in:scripts exitCode:&code detached:&detached stop:nil problem:&why] || code != 0) {
            *problem = [NSString stringWithFormat:@"its script %@ failed (%@)", script.lastPathComponent, why ?: [NSString stringWithFormat:@"exit %lld", (long long)code]];
            return NO;
        }
    }
    return YES;
}

// A macOS installer package's payloads, each copied where it installs:
// /Applications is the game's folder; or GOG's own layout.
- (BOOL)unpackPackage:(GMInstallStep *)st task:(GMInstallTask *)t problem:(NSString **)problem
{
    NSString *tmp = GMUnique(t.workFolder, @"pkg");
    NSString *out = nil;
    if ([GMProcess tool:@"/usr/sbin/pkgutil" arguments:@[ @"--expand-full", st.program, tmp ] output:&out] != 0) {
        *problem = [NSString stringWithFormat:@"it couldn't be unpacked (pkgutil: %@)", GMTrim(out ?: @"")];
        return NO;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray *components = [NSMutableArray array];
    BOOL (^holds)(NSString *) = ^BOOL(NSString *c) {
        return GMIsDirectory([c stringByAppendingPathComponent:@"Payload"]) || GMIsDirectory([c stringByAppendingPathComponent:@"Scripts/payload"]);
    };
    if (holds(tmp)) [components addObject:tmp];
    for (NSString *name in [fm contentsOfDirectoryAtPath:tmp error:NULL]) {
        NSString *c = [tmp stringByAppendingPathComponent:name];
        if ([name hasSuffix:@".pkg"] && holds(c)) [components addObject:c];
    }
    BOOL ok = components.count > 0;
    if (!ok) *problem = @"its package holds nothing to install";
    for (NSString *c in components) {
        if (!GMIsDirectory([c stringByAppendingPathComponent:@"Payload"])) {
            ok = [self unpackGOGScripts:[c stringByAppendingPathComponent:@"Scripts"] into:st.dir problem:problem];
            if (!ok) break;
            continue;
        }
        NSString *info = [NSString stringWithContentsOfFile:[c stringByAppendingPathComponent:@"PackageInfo"] encoding:NSUTF8StringEncoding error:NULL];
        NSRange tag = [info ?: @"" rangeOfString:@"<pkg-info"];
        NSString *where = tag.location != NSNotFound ? GMXMLAttr([info substringFromIndex:tag.location], @"install-location") : nil;
        where = GMInstallPath(where ?: @"/") ?: @"/";
        NSString *dest;
        if ([where isEqual:@"/"]) {
            NSString *apps = [[c stringByAppendingPathComponent:@"Payload"] stringByAppendingPathComponent:@"Applications"];
            if (!GMIsDirectory(apps)) {
                *problem = @"its package installs outside /Applications";
                ok = NO;
                break;
            }
            dest = st.dir;
            ok = GMMerge(apps, dest, problem);
        } else if (GMPathUnder(where, @"/Applications")) {
            dest = [st.dir stringByAppendingString:[where substringFromIndex:@"/Applications".length]];
            ok = GMMerge([c stringByAppendingPathComponent:@"Payload"], dest, problem);
        } else {
            *problem = [NSString stringWithFormat:@"its package installs into %@, outside /Applications", where];
            ok = NO;
        }
        if (!ok) break;
    }
    [fm removeItemAtPath:tmp error:NULL];
    return ok;
}

// An older macOS disk image: its apps copied.
- (BOOL)unpackDiskImage:(GMInstallStep *)st task:(GMInstallTask *)t problem:(NSString **)problem
{
    NSString *mount = GMUnique(t.workFolder, @"dmg");
    NSString *out = nil;
    if ([GMProcess tool:@"/usr/bin/hdiutil" arguments:@[ @"attach", @"-nobrowse", @"-readonly", @"-noverify", @"-mountpoint", mount, st.program ] output:&out] != 0) {
        *problem = [NSString stringWithFormat:@"its disk image couldn't be opened (hdiutil: %@)", GMTrim(out ?: @"")];
        return NO;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL ok = NO;
    [fm createDirectoryAtPath:st.dir withIntermediateDirectories:YES attributes:nil error:NULL];
    for (NSString *name in [fm contentsOfDirectoryAtPath:mount error:NULL]) {
        if (![name hasSuffix:@".app"]) continue;
        NSString *dst = [st.dir stringByAppendingPathComponent:name];
        [fm removeItemAtPath:dst error:NULL];
        NSError *e = nil;
        ok = [fm copyItemAtPath:[mount stringByAppendingPathComponent:name] toPath:dst error:&e];
        if (!ok) {
            *problem = [NSString stringWithFormat:@"%@ couldn't be copied: %@", name, e.localizedDescription];
            break;
        }
    }
    if (!ok && !*problem) *problem = @"its disk image holds no app";
    [GMProcess tool:@"/usr/bin/hdiutil" arguments:@[ @"detach", mount, @"-force" ] output:NULL];
    return ok;
}

// Where tasks make their work folders: on Linux the user's cache folder,
// elsewhere the temporary one.
static NSString *GMWorkRoot(void)
{
#if !defined(__APPLE__) && !defined(_WIN32)
    NSString *cache = [NSProcessInfo processInfo].environment[@"XDG_CACHE_HOME"];
    if (!cache.length) cache = [NSHomeDirectory() stringByAppendingPathComponent:@".cache"];
    return [cache stringByAppendingPathComponent:@"GOGManager"];
#else
    return NSTemporaryDirectory();
#endif
}

// Lutris's name of a game GOGManager hands it.
static NSString *GMLutrisSlug(GMGame *g)
{
    return [NSString stringWithFormat:@"gog-%@-gogmanager", g.slug.length ? g.slug : [NSString stringWithFormat:@"%lld", (long long)g.gogID]];
}

static NSString *GMYAMLQuoted(NSString *s)
{
    return [NSString stringWithFormat:@"'%@'", [s stringByReplacingOccurrencesOfString:@"'" withString:@"''"]];
}

// A Lutris installer: a Wine prefix of its own, each setup run into C:\GOG
// Games\<name>, and a launcher that starts GOG's "Launch" shortcut there.
- (NSString *)lutrisScriptFor:(GMInstallTask *)t steps:(NSArray<GMInstallStep *> *)steps
{
    GMGame *g = t.plan.game;
    NSString *name = GMInstallName(g.title, g.slug);
    NSString *winDir = [NSString stringWithFormat:@"C:\\GOG Games\\%@", name];
    NSMutableString *y = [NSMutableString string];
    [y appendFormat:@"name: %@\ngame_slug: %@\nslug: %@\nversion: GOGManager\nrunner: wine\nscript:\n", GMYAMLQuoted(g.title), GMYAMLQuoted(GMLutrisSlug(g)), GMYAMLQuoted(GMLutrisSlug(g))];
    [y appendString:@"  game:\n    exe: drive_c/gogmanager-play.bat\n    prefix: $GAMEDIR\n  installer:\n"];
    [y appendString:@"  - task:\n      name: create_prefix\n      prefix: $GAMEDIR\n"];
    for (GMInstallStep *st in steps) {
        NSString *args = [NSString stringWithFormat:@"/SP- /SILENT /SUPPRESSMSGBOXES /NORESTART /NOCLOSEAPPLICATIONS /DIR=\"%@\"%@", winDir,
                                                    st.inno.length ? [@" /LANG=" stringByAppendingString:st.inno] : @""];
        [y appendFormat:@"  - task:\n      name: wineexec\n      prefix: $GAMEDIR\n      executable: %@\n      args: %@\n", GMYAMLQuoted(st.program), GMYAMLQuoted(args)];
    }
    NSString *bat = [NSString stringWithFormat:@"@echo off\\r\\ncd /d \"%@\"\\r\\nfor %%%%f in (\"Launch *.lnk\") do (start \"\" \"%%%%f\" & goto :eof)\\r\\n", winDir];
    [y appendFormat:@"  - write_file:\n      file: $GAMEDIR/drive_c/gogmanager-play.bat\n      content: \"%@\"\n", [bat stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""]];
    return y;
}

// Where Lutris installed a game of its slug, or nil.
static NSString *GMLutrisDirectory(NSString *lutris, NSString *slug)
{
    NSString *out = nil;
    if ([GMProcess tool:lutris arguments:@[ @"--list-games", @"--json" ] output:&out] != 0) return nil;
    NSRange start = [out rangeOfString:@"["];
    if (start.location == NSNotFound) return nil;
    id games = [NSJSONSerialization JSONObjectWithData:[[out substringFromIndex:start.location] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    for (NSDictionary *g in [games isKindOfClass:[NSArray class]] ? games : @[])
        if ([g isKindOfClass:[NSDictionary class]] && [g[@"slug"] isEqual:slug] && [g[@"directory"] isKindOfClass:[NSString class]]) return g[@"directory"];
    return nil;
}

- (BOOL)handToLutris:(GMInstallStep *)st task:(GMInstallTask *)t code:(int64_t *)code detached:(BOOL *)detached problem:(NSString **)problem
{
    NSString *lutris = [GMProcess toolNamed:@"lutris"];
    if (!lutris) {
        *problem = @"Lutris isn't installed (no lutris on PATH)";
        return NO;
    }
    NSMutableArray *steps = [NSMutableArray array];
    for (NSInteger i = t.current; i < (NSInteger)t.plan.steps.count; i++) {
        GMInstallStep *s = t.plan.steps[i];
        if (s.method == GMMethodLutris && s.status == GMStepReady) [steps addObject:s];
    }
    NSString *script = [t.workFolder stringByAppendingPathComponent:[GMLutrisSlug(t.plan.game) stringByAppendingString:@".yml"]];
    [[self lutrisScriptFor:t steps:steps] writeToFile:script atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    if (![GMProcess run:lutris arguments:[NSString stringWithFormat:@"-i \"%@\"", script] in:t.workFolder exitCode:code detached:detached stop:^BOOL { return t.cancelled; } problem:problem]) return NO;
    if (*detached) return YES;
    NSString *dir = GMLutrisDirectory(lutris, GMLutrisSlug(t.plan.game));
    NSString *game = dir ? [NSString stringWithFormat:@"%@/drive_c/GOG Games/%@", dir, GMInstallName(t.plan.game.title, t.plan.game.slug)] : nil;
    if (*code) return YES;
    if (!game || !GMIsDirectory(game)) {
        *problem = dir ? [NSString stringWithFormat:@"Lutris finished, but its %@ holds no %@", GMShownPath(dir), [@"drive_c/GOG Games/" stringByAppendingString:GMInstallName(t.plan.game.title, t.plan.game.slug)]]
                       : [NSString stringWithFormat:@"Lutris finished, but lists no game %@", GMLutrisSlug(t.plan.game)];
        return NO;
    }
    for (GMInstallStep *s in steps) s.dir = GMInstallPath(dir) ?: dir;
    *code = 0;
    return YES;
}

- (BOOL)run:(GMInstallStep *)st task:(GMInstallTask *)t exitCode:(int64_t *)code detached:(BOOL *)detached made:(GMInstalled **)made problem:(NSString **)problem
{
    *code = 0;
    *detached = NO;
    *made = nil;
    switch (st.method) {
    case GMMethodInno:
        if (st.kind == GMStepExtra && ![GMProcess isInnoSetup:st.program]) {
            *problem = @"it isn't an Inno Setup installer";
            return NO;
        }
        // fall through
    case GMMethodUninstaller:
        return [GMProcess run:st.program arguments:st.arguments in:t.workFolder exitCode:code detached:detached stop:^BOOL { return t.cancelled; } problem:problem];
    case GMMethodShell:
    case GMMethodPackage:
    case GMMethodDiskImage: {
        BOOL ok = st.method == GMMethodShell ? [self unpackShell:st task:t problem:problem]
                  : st.method == GMMethodPackage ? [self unpackPackage:st task:t problem:problem]
                                                 : [self unpackDiskImage:st task:t problem:problem];
        if (!ok) return NO;
        GMInstalled *in = GMMade(st, t, GMInstallUnpacked);
        if (st.kind == GMStepGame) in.programs = GMUnpackedPrograms(st.dir, t.plan.game.title);
        *made = in;
        return YES;
    }
    case GMMethodLutris: {
        if (st.kind == GMStepGame) {
            if (![self handToLutris:st task:t code:code detached:detached problem:problem]) return NO;
            if (*detached) return YES;
        } else if (t.plan.steps.firstObject.status != GMStepDone) {
            *problem = @"its game wasn't handed to Lutris with it";
            return NO;
        }
        if (*code) return YES;
        GMInstalled *in = GMMade(st, t, GMInstallLutris);
        in.lutrisSlug = GMLutrisSlug(t.plan.game);
        if (st.kind == GMStepGame) {
            GMProgram *p = [[GMProgram alloc] init];
            p.name = t.plan.game.title;
            p.path = [GMProcess toolNamed:@"lutris"] ?: @"lutris";
            p.dir = st.dir;
            p.args = [@"lutris:rungame/" stringByAppendingString:in.lutrisSlug];
            p.primary = YES;
            in.programs = @[ p ];
        }
        *made = in;
        return YES;
    }
    case GMMethodRemove: {
        NSError *e = nil;
        if (![[NSFileManager defaultManager] removeItemAtPath:st.dir error:&e]) {
            *problem = [NSString stringWithFormat:@"its folder couldn't be removed: %@", e.localizedDescription];
            return NO;
        }
        return YES;
    }
    }
    *problem = @"it can't be run here";
    return NO;
}

@end

#pragma mark - The task

@interface GMInstallTask ()
@property (nonatomic) GMTaskStage stage;
@property (nonatomic) int64_t fetched, toFetch;
@property (nonatomic) NSInteger current, done, failed;
@property (nonatomic, copy, nullable) NSString *failure;
@property (nonatomic, strong) GMInstalls *installs;
@end

@implementation GMInstallTask {
    id<GMInstallSource> _source;
    volatile BOOL _cancel, _skip;
}

- (instancetype)initWithPlan:(GMInstallPlan *)plan request:(GMInstallRequest *)request installs:(GMInstalls *)installs source:(id<GMInstallSource>)source
{
    if ((self = [super init])) {
        _plan = plan;
        _request = request;
        _installs = installs;
        _source = source;
        _runner = [[GMStepRunner alloc] init];
        _readInstalls = ^GMInstalls * { return [GMInstalls onThisMachine]; };
        _recordFile = [GMInstalls recordFile];
        _logsFolder = [[GMInstalls folder] stringByAppendingPathComponent:@"logs"];
        _workFolder = [GMWorkRoot() stringByAppendingPathComponent:[@"GOGManager-" stringByAppendingString:[NSUUID UUID].UUIDString]];
    }
    return self;
}

- (BOOL)cancelled
{
    return _cancel;
}

- (void)cancel
{
    _cancel = YES;
}

- (void)skipVerifying
{
    _skip = YES;
}

- (BOOL)verifySkipped
{
    return _skip;
}

- (void)tell
{
    if (_changed) _changed(self);
}

- (void)finish:(NSString *)failure
{
    _failure = [failure copy];
    _stage = GMTaskDone;
    [_source finish];
    [[NSFileManager defaultManager] removeItemAtPath:_workFolder error:NULL];
    [self tell];
}

// Why an uninstall mustn't run in target now, or nil. GOG's uninstaller
// may delete its whole folder (and GOGManager removes an unpacked one), so
// the folder mustn't hold, nor be in, the folders the request keeps; nor
// hold the install folder, Galaxy's, the system's own, or another game;
// nor be one of the home folder's own; and nothing may run from it.
- (NSString *)unsafe:(NSString *)target
{
    target = GMInstallPath(target);
    if (!target) return @"its folder isn't a full path";
    NSMutableArray *holdsOrIn = [NSMutableArray arrayWithArray:_request.keep];
    NSMutableArray *holds = [NSMutableArray arrayWithObject:_request.root.length ? _request.root : [GMInstallRequest defaultRootFor:_request.os]];
    if (_installs.galaxyFolder) [holds addObject:_installs.galaxyFolder];
    [holds addObject:NSTemporaryDirectory()];
#ifdef _WIN32
    NSDictionary *env = [NSProcessInfo processInfo].environment;
    for (NSString *k in @[ @"SystemRoot", @"ProgramFiles", @"ProgramFiles(x86)", @"ProgramW6432", @"ProgramData", @"PUBLIC", @"USERPROFILE", @"APPDATA", @"LOCALAPPDATA" ])
        if (env[k]) [holds addObject:env[k]];
#else
    [holds addObjectsFromArray:@[ @"/usr", @"/etc", @"/bin", @"/lib", @"/opt", @"/var", @"/System", @"/Applications", @"/Library", NSHomeDirectory() ]];
#endif
    for (NSString *k in holdsOrIn) {
        NSString *p = GMInstallPath(k);
        if (p && (GMPathUnder(p, target) || GMPathUnder(target, p))) return [NSString stringWithFormat:@"its folder holds, or is in, %@", GMShownPath(p)];
    }
    for (NSString *k in holds) {
        NSString *p = GMInstallPath(k);
        if (p && GMPathUnder(p, target)) return [NSString stringWithFormat:@"its folder holds %@", GMShownPath(p)];
    }
    NSString *home = GMInstallPath(NSHomeDirectory());
    if (home && GMEqualFold([target stringByDeletingLastPathComponent], home) && ![target hasPrefix:[home stringByAppendingString:@"/GOG Games"]])
        return [NSString stringWithFormat:@"its folder is one of %@'s own", GMShownPath(home)];
    for (GMInstalled *o in _installs.list) {
        BOOL mine = NO;
        for (GMInstallStep *s in _plan.steps) mine |= s.regID == o.gogID;
        if (!mine && o.present && o.path && GMPathUnder(o.path, target))
            return [NSString stringWithFormat:@"its folder holds another game, %@, installed there", o.name.length ? o.name : [NSString stringWithFormat:@"%lld", (long long)o.gogID]];
    }
    BOOL ok = NO;
    NSArray *running = [GMProcess programsRunningUnder:target ok:&ok];
    if (!ok) return @"the programs running couldn't be listed";
    if (running.count) return [NSString stringWithFormat:@"%@ is running: close it first", GMShownPath(running[0])];
    return nil;
}

// The checks a plan can't make itself: the queue, the folder, and what
// runs from it.
- (BOOL)check
{
    [self checkPlan];
    return !_plan.refusal;
}

- (void)checkPlan
{
    if (_plan.refusal) return;
    BOOL un = _plan.mode == GMPlanUninstall;
    if (_busy && !un) {
        _plan.refusal = @"the queue has unfinished downloads of this game";
        return;
    }
    BOOL fresh = _plan.mode == GMPlanInstall && _plan.steps.count && _plan.steps[0].kind != GMStepDLC;
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL exists = [fm fileExistsAtPath:_plan.target];
    if (fresh && exists && [fm contentsOfDirectoryAtPath:_plan.target error:NULL].count) {
        _plan.refusal = [NSString stringWithFormat:@"%@ is already there, and not empty", GMShownPath(_plan.target)];
        return;
    }
    for (GMInstallStep *st in _plan.steps) {
        if (st.method == GMMethodShell && ![GMProcess toolNamed:@"unzip"]) _plan.refusal = @"unzip isn't installed, which unpacks GOG's Linux installers";
        if (st.method == GMMethodLutris && ![GMProcess toolNamed:@"lutris"]) _plan.refusal = @"Lutris isn't installed (no lutris on PATH)";
        if (_plan.refusal) return;
    }
    if (un) {
        _plan.refusal = [self unsafe:_plan.target];
    } else if (exists) {
        BOOL ok = NO;
        NSArray *running = [GMProcess programsRunningUnder:_plan.target ok:&ok];
        if (!ok) _plan.refusal = @"the programs running couldn't be listed";
        else if (running.count) _plan.refusal = [NSString stringWithFormat:@"%@ is running: close it first", GMShownPath(running[0])];
    }
}

- (BOOL)prepareVerifying:(BOOL)verify
{
    _stage = GMTaskChecking;
    [self checkPlan];
    if (_plan.refusal) {
        _stage = GMTaskReady;
        [self tell];
        return NO;
    }
    _stage = GMTaskFetching;
    for (GMInstallStep *st in _plan.steps) _toFetch += st.set ? st.set.bytes : 0;
    [self tell];
    [[NSFileManager defaultManager] createDirectoryAtPath:_workFolder withIntermediateDirectories:YES attributes:nil error:NULL];
    NSInteger unchecked = 0;
    for (GMInstallStep *st in _plan.steps) {
        if (!st.set) continue;
        int64_t before = _fetched;
        NSString *program = nil, *problem = nil;
        NSInteger n = 0;
        __weak GMInstallTask *me = self;
        NSString *folder = [_source partsOf:st.set
                                       into:GMUnique(_workFolder, @"parts")
                                    program:&program
                                     verify:^BOOL { return verify && !me.verifySkipped; }
                                  unchecked:&n
                                   progress:^(int64_t done, int64_t total) {
                                       me.fetched = before + done;
                                       [me tell];
                                   }
                                       stop:^BOOL { return me.cancelled; }
                                    problem:&problem];
        if (_cancel) {
            [self finish:nil];
            return NO;
        }
        if (!folder) {
            _plan.refusal = problem ?: @"its installer couldn't be had";
            _stage = GMTaskReady;
            [self tell];
            return NO;
        }
        unchecked += n;
        st.program = program;
        _fetched = before + st.set.bytes;
    }
    if (unchecked)
        [_plan addNote:[NSString stringWithFormat:@"%ld %@ verified against GOG's checksums: skipped.", (long)unchecked, unchecked == 1 ? @"part wasn't" : @"parts weren't"]];
    _stage = GMTaskReady;
    [self tell];
    return YES;
}

- (void)include:(NSInteger)i on:(BOOL)on
{
    GMInstallStep *st = _plan.steps[i];
    if (_stage == GMTaskReady && st.kind == GMStepDLC && _plan.mode != GMPlanUninstall && (st.status == GMStepReady || st.status == GMStepOff))
        st.status = on ? GMStepReady : GMStepOff;
}

// Each step's log, named for the game and the time, and its arguments.
- (BOOL)name:(NSString *)logs
{
    GMGame *g = _plan.game;
    NSDateFormatter *f = [[NSDateFormatter alloc] init];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyyMMdd-HHmmss";
    NSString *when = [f stringFromDate:[NSDate date]];
    NSString *what = _plan.mode == GMPlanUninstall ? @"-uninstall-" : _plan.mode == GMPlanUpgrade ? @"-upgrade-" : _plan.mode == GMPlanReinstall ? @"-reinstall-" : @"-";
    NSString *slug = g.slug.length ? g.slug : [NSString stringWithFormat:@"%lld", (long long)g.gogID];
    for (NSUInteger i = 0; i < _plan.steps.count; i++) {
        GMInstallStep *st = _plan.steps[i];
        st.log = [NSString stringWithFormat:@"%@/%@%@%@-%lu.log", GMInstallPath(logs) ?: logs, slug, what, when, (unsigned long)i + 1];
        if (st.method == GMMethodInno) {
            st.window = _request.window;
            st.arguments = GMSetupArguments(st.dir, st.inno, st.log, st.window);
        } else if (st.method == GMMethodUninstaller) {
            st.arguments = GMUninstallerArguments(st.log);
        }
        if ((st.method == GMMethodInno || st.method == GMMethodUninstaller) && !GMInnoPathOK(st.log)) return NO;
    }
    return YES;
}

// A setup that stopped, unattended, at its license page, ready to go
// again with its window, into a log of its own.
- (void)again:(GMInstallStep *)st
{
    NSString *log = [st.log hasSuffix:@".log"] ? [st.log substringToIndex:st.log.length - 4] : st.log;
    st.log = [log stringByAppendingString:@"-window.log"];
    st.arguments = GMSetupArguments(st.dir, st.inno, st.log, YES);
    st.window = YES;
    st.stopped = NO;
    st.status = GMStepReady;
    st.note = nil;
    st.code = 0;
}

// Whether a setup that ran unattended stopped at a page it wouldn't leave,
// by its log: GOG's older setups (Inno 5.5.9) want their license accepted
// in their window.
- (BOOL)stoppedSilent:(GMInstallStep *)st
{
    NSString *log = [NSString stringWithContentsOfFile:st.log encoding:NSISOLatin1StringEncoding error:NULL];
    return [log rangeOfString:@"Failed to proceed to next wizard page"].location != NSNotFound;
}

static NSString *GMNameOf(GMInstalled *in)
{
    return in.name.length ? in.name : [NSString stringWithFormat:@"%lld", (long long)in.gogID];
}

// Judge a step that ran by the registrations before and after: the game's
// id at its folder, a DLC of the game there, or for an extra, whatever
// registered anew.
- (void)judge:(GMInstallStep *)st was:(GMInstalls *)was now:(GMInstalls *)now
{
    int64_t gid = _plan.game.gogID;
    BOOL unpacked = st.method == GMMethodShell || st.method == GMMethodPackage || st.method == GMMethodDiskImage || st.method == GMMethodLutris || st.method == GMMethodRemove;
    NSString *who = unpacked ? @"it" : st.method == GMMethodUninstaller ? @"the uninstaller" : @"the installer";
    if (_plan.mode == GMPlanUninstall) {
        if (!now.ok) {
            st.status = GMStepFailed;
            st.note = [NSString stringWithFormat:@"it ran, but the registrations couldn't be read afterwards; %@ exited with %@", who, GMExitCode(st.code)];
        } else if (![now installedWithID:st.regID]) {
            st.status = GMStepDone;
            if (st.kind == GMStepGame && [[NSFileManager defaultManager] fileExistsAtPath:st.dir]) {
                _plan.left = st.dir;
                st.note = @"its folder stays, with what the uninstaller kept";
            }
        } else if (st.code == 2 || st.code == 5) {
            st.status = GMStepCancelled;
            st.note = st.code == 2 ? @"cancelled, or consent declined" : @"cancelled";
        } else {
            st.status = GMStepFailed;
            st.note = [NSString stringWithFormat:@"still registered; %@ exited with %@", who, GMExitCode(st.code)];
        }
        return;
    }
    if (!now.ok) {
        st.status = GMStepFailed;
        st.note = [NSString stringWithFormat:@"it ran, but the registrations couldn't be read afterwards; %@ exited with %@", who, GMExitCode(st.code)];
        return;
    }
    GMInstalled *hit = nil;
    for (GMInstalled *in in now.list) {
        if (!in.present) continue;
        GMInstalled *old = [was installedWithID:in.gogID];
        // Changed by this step: a registration that was there before, even
        // one whose folder was gone, must have been written anew
        BOOL fresh = !old || ![old.date ?: @"" isEqual:in.date ?: @""] || ![old.version isEqual:in.version] || !GMEqualFold(old.path, in.path);
        BOOL here = GMEqualFold(in.path, st.dir);
        switch (st.kind) {
        case GMStepGame:
            if (fresh && in.gogID == gid && here) hit = in;
            break;
        case GMStepDLC:
            if (fresh && here && in.baseID == gid &&
                (!hit || [[GMInstallPlan productOf:in in:_plan.game].title isEqual:st.productTitle] || in.gogID == st.regID))
                hit = in;
            break;
        case GMStepExtra:
            if (fresh && !hit) hit = in;
            break;
        }
    }
    if (hit) {
        st.status = GMStepDone;
        st.regID = hit.gogID;
        if (st.kind == GMStepExtra) {
            GMInstalled *w = [was installedWithID:hit.gogID];
            st.note = [@"registered as " stringByAppendingString:GMNameOf(hit)];
            if (w.present) st.note = [st.note stringByAppendingFormat:@", over the install in %@", GMShownPath(w.path)];
        } else if (st.version.length && st.set && ![st.set isVersion:hit.version]) {
            st.note = [@"registered as version " stringByAppendingString:hit.version];
        }
    } else if (st.kind == GMStepExtra && st.code == 0) {
        st.status = GMStepDone;
        st.note = @"it registered nothing";
    } else if (st.code == 2 || st.code == 5) {
        st.status = GMStepCancelled;
        st.note = st.code == 2 ? @"cancelled, or consent declined" : @"cancelled";
    } else if (st.method == GMMethodInno && !st.window && [self stoppedSilent:st]) {
        st.status = GMStepFailed;
        st.stopped = YES;
        st.note = @"it won't install unattended: GOG's older installers stop at their license page";
    } else if (st.method == GMMethodLutris) {
        st.status = GMStepFailed;
        st.note = [NSString stringWithFormat:@"Lutris didn't install it (it exited with %@)", GMExitCode(st.code)];
    } else if (_plan.mode != GMPlanInstall) {
        st.status = GMStepFailed;
        st.note = [NSString stringWithFormat:@"its registration didn't change; %@ exited with %@", who, GMExitCode(st.code)];
    } else {
        st.status = GMStepFailed;
        st.note = [NSString stringWithFormat:@"not registered; %@ exited with %@", who, GMExitCode(st.code)];
    }
}

- (void)skipRest
{
    for (NSInteger i = _current + 1; i < (NSInteger)_plan.steps.count; i++)
        if (_plan.steps[i].status == GMStepReady) _plan.steps[i].status = GMStepSkipped;
}

// Why a step mustn't run now, or nil: an uninstall's registration as the
// plan saw it, its uninstaller still there, its folder still safe; an
// upgrade's registration still where it was, nothing running from it.
- (NSString *)stepProblem:(GMInstallStep *)st
{
    GMInstalled *now = [_installs installedWithID:st.regID];
    if (_plan.mode == GMPlanUninstall) {
        if (!_installs.ok || !now) return @"the registrations couldn't be read";
        if (!now.present || (st.method == GMMethodUninstaller && !now.uninstaller.length))
            return @"its folder or its uninstaller is gone, maybe deleted by the uninstaller before it; its registration stays";
        if (!GMEqualFold(now.path, st.dir) || (st.method == GMMethodUninstaller && !GMEqualFold(now.uninstaller, st.program)))
            return @"its registration changed since the plan; look again";
        return [self unsafe:st.dir];
    }
    if ((_plan.mode == GMPlanUpgrade || _plan.mode == GMPlanReinstall) && st.regID) {
        if (!_installs.ok) return @"the registrations couldn't be read";
        if (!now || !now.present || !GMEqualFold(now.path, st.dir)) return @"its registration changed since the plan; look again";
        BOOL ok = NO;
        NSArray *running = [GMProcess programsRunningUnder:st.dir ok:&ok];
        if (!ok) return @"the programs running couldn't be listed";
        if (running.count) return [NSString stringWithFormat:@"%@ is running: close it first", GMShownPath(running[0])];
    }
    return nil;
}

- (void)record:(GMInstalled *)made step:(GMInstallStep *)st
{
    if (made) {
        [GMInstalls record:made inFile:_recordFile];
    } else if (st.method == GMMethodRemove) {
        for (GMInstalled *d in [_installs dlcOf:st.regID]) [GMInstalls forget:d.gogID inFile:_recordFile];
        [GMInstalls forget:st.regID inFile:_recordFile];
    }
}

- (void)run
{
    if (_stage != GMTaskReady || _plan.refusal) return;
    [[NSFileManager defaultManager] createDirectoryAtPath:_logsFolder withIntermediateDirectories:YES attributes:nil error:NULL];
    if (![self name:_logsFolder]) {
        [self finish:@"the logs folder's path has a character installers can't take"];
        return;
    }
    _stage = GMTaskRunning;
    if (_plan.mode != GMPlanInstall) _installs = _readInstalls();  // the plan may be old: see how things stand now
    [self tell];
    NSArray<GMInstallStep *> *ss = _plan.steps;
    for (_current = 0; _current < (NSInteger)ss.count; _current++) {
        GMInstallStep *st = ss[_current];
        if (st.status != GMStepReady) continue;
        if (_cancel) {
            for (NSInteger i = _current; i < (NSInteger)ss.count; i++)
                if (ss[i].status == GMStepReady) ss[i].status = GMStepSkipped;
            break;
        }
        if (_plan.mode == GMPlanUninstall && _installs.ok && ![_installs installedWithID:st.regID]) {
            st.status = GMStepSkipped;
            st.note = @"its registration had gone already";
            continue;
        }
        NSString *why = [self stepProblem:st];
        if (why) {
            st.status = GMStepFailed;
            st.note = why;
            _failed++;
            [self skipRest];
            break;
        }
        [self tell];
        int64_t code = 0;
        BOOL detached = NO;
        GMInstalled *made = nil;
        NSString *problem = nil;
        BOOL ran = [_runner run:st task:self exitCode:&code detached:&detached made:&made problem:&problem];
        if (ran && detached) {
            st.status = GMStepDetached;
            [self skipRest];
            break;
        }
        if (!ran) {
            st.status = GMStepFailed;
            st.note = problem;
            _failed++;
            [self skipRest];
            break;
        }
        st.code = code;
        if (!code) [self record:made step:st];
        GMInstalls *was = _installs;
        GMInstalls *now = _readInstalls();
        [self judge:st was:was now:now];
        _installs = now;
        if (st.stopped && !st.window && !_cancel) {
            [self again:st];
            _current--;
            continue;
        }
        if (st.status == GMStepDone) {
            _done++;
        } else {
            _failed += st.status == GMStepFailed;
            [self skipRest];
            break;
        }
    }
    [self finish:nil];
}

@end
