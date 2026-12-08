// This is free and unencumbered software released into the public domain.

#import "GMInstalled.h"
#import "GMBase.h"
#import "GMProcess.h"
#include <ctype.h>
#ifdef _WIN32
#include <windows.h>
#endif

NSString *GMInstallOriginName(GMInstallOrigin o)
{
    switch (o) {
    case GMInstallOffline: return @"offline";
    case GMInstallGalaxy: return @"galaxy";
    case GMInstallUnpacked: return @"unpacked";
    case GMInstallLutris: return @"lutris";
    }
    return @"offline";
}

static GMInstallOrigin GMInstallOriginNamed(NSString *s)
{
    for (GMInstallOrigin o = GMInstallOffline; o <= GMInstallLutris; o++)
        if ([GMInstallOriginName(o) isEqual:s]) return o;
    return GMInstallUnpacked;
}

NSString *GMShownPath(NSString *path)
{
#ifdef _WIN32
    return [path stringByReplacingOccurrencesOfString:@"/" withString:@"\\"];
#else
    return path;
#endif
}

static BOOL GMFoldPaths(void)
{
#if defined(_WIN32) || defined(__APPLE__)
    return YES;
#else
    return NO;
#endif
}

static BOOL GMSamePath(NSString *a, NSString *b)
{
    return GMFoldPaths() ? GMEqualFold(a, b) : [a isEqual:b];
}

BOOL GMPathUnder(NSString *path, NSString *dir)
{
    if (!dir.length || path.length < dir.length || !GMSamePath([path substringToIndex:dir.length], dir)) return NO;
    return path.length == dir.length || [dir hasSuffix:@"/"] || [path characterAtIndex:dir.length] == '/';
}

NSString *GMInstallPath(NSString *path)
{
    NSString *p = GMTrim(path ?: @"");
    p = [p stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
    BOOL drive = p.length >= 3 && isalpha([p characterAtIndex:0]) && [p characterAtIndex:1] == ':' && [p characterAtIndex:2] == '/';
#ifdef _WIN32
    if (!drive) return nil;
#else
    if (!drive && ![p hasPrefix:@"/"]) return nil;
#endif
    NSUInteger keep = drive ? 3 : 1;
    while (p.length > keep && [p hasSuffix:@"/"]) p = [p substringToIndex:p.length - 1];
    return p;
}

@implementation GMProgram

- (NSDictionary *)choice
{
    return @{ @"name": _name ?: @"", @"path": _path ?: @"", @"args": _args ?: @"" };
}

- (NSString *)launch
{
#ifdef _WIN32
    NSString *line = [NSString stringWithFormat:@"\"%@\"%@%@", GMShownPath(_path), _args.length ? @" " : @"", _args ?: @""];
    NSMutableData *cmd = [[line dataUsingEncoding:NSUTF16LittleEndianStringEncoding] mutableCopy];
    [cmd appendBytes:"\0\0" length:2];
    NSMutableData *wd = [[GMShownPath(_dir) dataUsingEncoding:NSUTF16LittleEndianStringEncoding] mutableCopy];
    [wd appendBytes:"\0\0" length:2];
    STARTUPINFOW si = { sizeof si };
    PROCESS_INFORMATION pi;
    if (!CreateProcessW(NULL, cmd.mutableBytes, NULL, NULL, FALSE, 0, NULL, wd.bytes, &si, &pi))
        return [NSString stringWithFormat:@"%@ couldn't be started (error %lu)", GMShownPath(_path), (unsigned long)GetLastError()];
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return nil;
#else
    NSTask *t = [[NSTask alloc] init];
    NSArray *args = [GMProcess argumentsOf:_args ?: @""];
    if ([_path hasSuffix:@".app"]) {
        t.launchPath = @"/usr/bin/open";
        t.arguments = args.count ? [@[ @"-a", _path, @"--args" ] arrayByAddingObjectsFromArray:args] : @[ _path ];
    } else {
        t.launchPath = _path;
        t.arguments = args;
    }
    if (_dir.length) t.currentDirectoryPath = _dir;
    t.environment = [GMProcess hostEnvironment];
    @try {
        [t launch];
    } @catch (NSException *e) {
        return [NSString stringWithFormat:@"%@ couldn't be started: %@", _path, e.reason];
    }
    return nil;
#endif
}

@end

@implementation GMInstalled

- (instancetype)init
{
    if ((self = [super init])) {
        _name = @"";
        _version = @"";
        _language = @"";
        _uninstallerNumber = -1;
        _size = -1;
        _programs = @[];
    }
    return self;
}

- (NSString *)freshInstallProblem:(NSMutableArray<NSString *> *)notes
{
    if (_origin == GMInstallGalaxy && _present) return @"Galaxy installed it: GOGManager only plays it";
    if (_origin == GMInstallGalaxy) return @"Galaxy still registers it, though its folder is gone; uninstall it in Galaxy first";
    if (_present) return [NSString stringWithFormat:@"it's already installed in %@", GMShownPath(_path)];
    [notes addObject:@"Its registration, whose folder is gone, is replaced."];
    return nil;
}

- (NSString *)uninstallProblemTitled:(NSString *)title
{
    if (_origin == GMInstallGalaxy) return [NSString stringWithFormat:@"%@ was installed by Galaxy: uninstall it there", title];
    if (_origin == GMInstallLutris) return [NSString stringWithFormat:@"%@ was handed to Lutris: uninstall it there", title];
    if (!_present) return [NSString stringWithFormat:@"%@'s folder is gone, and its uninstaller with it", title];
    if (_origin == GMInstallOffline && !_uninstaller.length)
        return [NSString stringWithFormat:@"%@ has no uninstaller its registration and Inno Setup's agree on", title];
    return nil;
}

- (GMProgram *)programFor:(NSDictionary *)choice
{
    NSString *path = choice[@"path"], *args = choice[@"args"] ?: @"", *name = choice[@"name"];
    for (GMProgram *p in _programs)
        if (path.length && GMSamePath(p.path, path) && [p.args isEqual:args]) return p;
    for (GMProgram *p in _programs)
        if (name.length && [p.name isEqual:name]) return p;
    for (GMProgram *p in _programs)
        if (p.primary) return p;
    return _programs.firstObject;
}

- (NSDictionary *)record
{
    NSMutableDictionary *r = [@{
        @"id": @(_gogID), @"base": @(_baseID), @"name": _name, @"path": _path ?: @"", @"version": _version,
        @"language": _language, @"origin": GMInstallOriginName(_origin), @"size": @(_size),
    } mutableCopy];
    if (_code) r[@"code"] = _code;
    if (_date) r[@"date"] = _date;
    if (_lutrisSlug) r[@"lutris"] = _lutrisSlug;
    NSMutableArray *progs = [NSMutableArray array];
    for (GMProgram *p in _programs)
        [progs addObject:@{ @"name": p.name, @"path": p.path, @"dir": p.dir ?: @"", @"args": p.args ?: @"", @"primary": @(p.primary), @"tool": @(p.tool) }];
    r[@"programs"] = progs;
    return r;
}

static NSString *GMRecordString(NSDictionary *d, NSString *k)
{
    id v = d[k];
    return [v isKindOfClass:[NSString class]] ? v : nil;
}

+ (instancetype)installedFromRecord:(NSDictionary *)d
{
    if (![d isKindOfClass:[NSDictionary class]] || ![d[@"id"] isKindOfClass:[NSNumber class]]) return nil;
    GMInstalled *r = [[self alloc] init];
    r.gogID = [d[@"id"] longLongValue];
    r.baseID = [d[@"base"] isKindOfClass:[NSNumber class]] ? [d[@"base"] longLongValue] : 0;
    r.name = GMRecordString(d, @"name") ?: @"";
    r.path = GMInstallPath(GMRecordString(d, @"path"));
    r.version = GMRecordString(d, @"version") ?: @"";
    r.language = GMRecordString(d, @"language") ?: @"";
    r.code = GMRecordString(d, @"code");
    r.date = GMRecordString(d, @"date");
    r.lutrisSlug = GMRecordString(d, @"lutris");
    r.origin = GMInstallOriginNamed(GMRecordString(d, @"origin"));
    r.size = [d[@"size"] isKindOfClass:[NSNumber class]] ? [d[@"size"] longLongValue] : -1;
    BOOL isDir = NO;
    r.present = r.origin == GMInstallLutris || (r.path && [[NSFileManager defaultManager] fileExistsAtPath:r.path isDirectory:&isDir] && isDir);
    NSMutableArray *progs = [NSMutableArray array];
    for (NSDictionary *p in [d[@"programs"] isKindOfClass:[NSArray class]] ? d[@"programs"] : @[]) {
        if (![p isKindOfClass:[NSDictionary class]] || !GMRecordString(p, @"path")) continue;
        GMProgram *g = [[GMProgram alloc] init];
        g.name = GMRecordString(p, @"name") ?: r.name;
        g.path = GMRecordString(p, @"path");
        g.dir = GMRecordString(p, @"dir") ?: @"";
        g.args = GMRecordString(p, @"args") ?: @"";
        g.primary = [p[@"primary"] boolValue];
        g.tool = [p[@"tool"] boolValue];
        [progs addObject:g];
    }
    r.programs = progs;
    return r;
}

@end
