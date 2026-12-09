// This is free and unencumbered software released into the public domain.

#import "GMLutris.h"
#import "GMInstallPlan.h"
#import "GMHTTP.h"
#import "GMProcess.h"
#import "GMModel.h"

static NSString *const GMLutrisSite = @"https://lutris.net";

static id GMLutrisJSON(GMHTTPResponse *r)
{
    if (r.kind != GMHTTPOK || r.status != 200 || !r.body.length) return nil;
    return [NSJSONSerialization JSONObjectWithData:r.body options:0 error:NULL];
}

// A file entry's value that asks the user for a file: "N/A:<prompt>", as
// a string or as a url.
static BOOL GMLutrisAsks(id value)
{
    if ([value isKindOfClass:[NSDictionary class]]) value = value[@"url"];
    return [value isKindOfClass:[NSString class]] && [value hasPrefix:@"N/A"];
}

static BOOL GMLutrisIsFolder(NSString *path)
{
    BOOL dir = NO;
    return path && [[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&dir] && dir;
}

// The version installers GOGManager hands Lutris carry: one that names no
// store, or Lutris would fetch the files from its own GOG service instead.
static NSString *const GMLutrisVersion = @"Local installer files";

static NSString *GMYAMLQuoted(NSString *s)
{
    return [NSString stringWithFormat:@"'%@'", [s stringByReplacingOccurrencesOfString:@"'" withString:@"''"]];
}

// A string in YAML's double quotes, where a backslash starts an escape.
static NSString *GMYAMLEscaped(NSString *s)
{
    NSMutableString *e = [NSMutableString stringWithString:@"\""];
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c == '\\') [e appendString:@"\\\\"];
        else if (c == '"') [e appendString:@"\\\""];
        else if (c == '\r') [e appendString:@"\\r"];
        else if (c == '\n') [e appendString:@"\\n"];
        else [e appendFormat:@"%C", c];
    }
    [e appendString:@"\""];
    return e;
}

@implementation GMLutris

+ (NSArray<NSDictionary *> *)installersForGOGID:(int64_t)gogID cancel:(GMCancel *)cancel
{
    NSMutableURLRequest *find = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[GMLutrisSite stringByAppendingString:@"/api/games/service/gog"]]];
    find.HTTPMethod = @"POST";
    [find setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    find.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{ @"appids": @[ [NSString stringWithFormat:@"%lld", (long long)gogID] ] } options:0 error:NULL];
    id games = GMLutrisJSON([GMHTTP request:find maxBytes:4 << 20 cancel:cancel]);
    if (![games isKindOfClass:[NSDictionary class]] || ![games[@"results"] isKindOfClass:[NSArray class]]) return nil;
    NSMutableArray *installers = [NSMutableArray array];
    for (NSDictionary *g in games[@"results"]) {
        NSString *slug = [g isKindOfClass:[NSDictionary class]] && [g[@"slug"] isKindOfClass:[NSString class]] ? g[@"slug"] : nil;
        if (!slug.length) continue;
        NSString *url = [NSString stringWithFormat:@"%@/api/installers/%@", GMLutrisSite, [slug stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLPathAllowedCharacterSet]]];
        id list = GMLutrisJSON([GMHTTP get:url headers:nil maxBytes:4 << 20 cancel:cancel]);
        if (![list isKindOfClass:[NSDictionary class]] || ![list[@"results"] isKindOfClass:[NSArray class]]) return nil;
        for (id i in list[@"results"])
            if ([i isKindOfClass:[NSDictionary class]]) [installers addObject:i];
    }
    return installers;
}

+ (NSDictionary *)GOGInstaller:(NSArray<NSDictionary *> *)installers files:(NSArray<NSString *> *)files
{
    for (NSDictionary *installer in installers) {
        NSString *version = [installer[@"version"] isKindOfClass:[NSString class]] ? installer[@"version"] : @"";
        if ([version rangeOfString:@"GOG" options:NSCaseInsensitiveSearch].location == NSNotFound) continue;
        NSDictionary *script = [installer[@"script"] isKindOfClass:[NSDictionary class]] ? installer[@"script"] : nil;
        NSArray *entries = [script[@"files"] isKindOfClass:[NSArray class]] ? script[@"files"] : @[];
        NSMutableArray *filled = [NSMutableArray array];
        NSUInteger used = 0;
        BOOL fits = YES;
        for (id entry in entries) {
            if (![entry isKindOfClass:[NSDictionary class]] || [entry count] != 1) {
                fits = NO;
                break;
            }
            NSString *key = [entry allKeys][0];
            id value = entry[key];
            if (!GMLutrisAsks(value)) {
                [filled addObject:entry];
                continue;
            }
            NSString *prompt = [value isKindOfClass:[NSDictionary class]] ? value[@"url"] : value;
            if (used >= files.count || [prompt rangeOfString:@"linux" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                fits = NO;
                break;
            }
            NSMutableDictionary *v = [value isKindOfClass:[NSDictionary class]] ? [value mutableCopy] : [NSMutableDictionary dictionaryWithObject:value forKey:@"url"];
            v[@"filename"] = files[used++].lastPathComponent;
            [filled addObject:@{ key: v }];
        }
        if (!fits || used == 0 || used != files.count) continue;
        NSMutableDictionary *s = [script mutableCopy];
        s[@"files"] = filled;
        NSMutableDictionary *r = [installer mutableCopy];
        r[@"script"] = s;
        r[@"version"] = GMLutrisVersion;
        return r;
    }
    return nil;
}

+ (BOOL)linkFiles:(NSArray<NSString *> *)files forInstaller:(NSDictionary *)installer cache:(NSString *)cache problem:(NSString **)problem
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *game = [cache stringByAppendingPathComponent:[self gameSlugOf:installer] ?: @""];
    NSUInteger used = 0;
    for (NSDictionary *entry in installer[@"script"][@"files"]) {
        NSString *key = [entry allKeys][0];
        id value = entry[key];
        if (!GMLutrisAsks(value) || ![value isKindOfClass:[NSDictionary class]] || used >= files.count) continue;
        NSString *folder = [game stringByAppendingPathComponent:[key stringByReplacingOccurrencesOfString:@"-" withString:@"_"]];
        NSString *link = [folder stringByAppendingPathComponent:value[@"filename"]];
        NSString *file = files[used++];
        NSError *error = nil;
        if ([fm attributesOfItemAtPath:link error:NULL][NSFileType] == NSFileTypeSymbolicLink) [fm removeItemAtPath:link error:NULL];
        if ([fm fileExistsAtPath:link]) continue;
        if (![fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:&error] ||
            ![fm createSymbolicLinkAtPath:link withDestinationPath:file error:&error]) {
            *problem = [NSString stringWithFormat:@"%@ couldn't be put in Lutris's cache: %@", file.lastPathComponent, error.localizedDescription];
            return NO;
        }
    }
    return YES;
}

// A setting of lutris.conf's [lutris] section, read as Python's configparser
// reads it.
static NSString *GMLutrisSetting(NSString *conf, NSString *name)
{
    BOOL inLutris = NO;
    for (NSString *line in [conf componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSString *l = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([l hasPrefix:@"["]) {
            inLutris = [l isEqualToString:@"[lutris]"];
            continue;
        }
        if (!inLutris || [l hasPrefix:@"#"] || [l hasPrefix:@";"]) continue;
        NSRange sep = [l rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"=:"]];
        if (sep.location == NSNotFound) continue;
        NSString *key = [[l substringToIndex:sep.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([key caseInsensitiveCompare:name] == NSOrderedSame)
            return [[l substringFromIndex:NSMaxRange(sep)] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    }
    return nil;
}

+ (NSString *)installerCacheIn:(NSDictionary<NSString *, NSString *> *)env
{
    NSString *home = env[@"HOME"] ?: NSHomeDirectory();
    NSString *(^xdg)(NSString *, NSString *) = ^NSString *(NSString *var, NSString *fallback) {
        return env[var].length ? env[var] : [home stringByAppendingPathComponent:fallback];
    };
    NSString *config = [xdg(@"XDG_CONFIG_HOME", @".config") stringByAppendingPathComponent:@"lutris"];
    if (!GMLutrisIsFolder(config)) config = [xdg(@"XDG_DATA_HOME", @".local/share") stringByAppendingPathComponent:@"lutris"];
    NSString *conf = [NSString stringWithContentsOfFile:[config stringByAppendingPathComponent:@"lutris.conf"] encoding:NSUTF8StringEncoding error:NULL];
    NSString *custom = GMLutrisSetting(conf, @"pga_cache_path");
    if (custom.length) {
        if ([custom isEqualToString:@"~"] || [custom hasPrefix:@"~/"]) custom = [home stringByAppendingPathComponent:[custom substringFromIndex:1]];
        if (GMLutrisIsFolder(custom) || GMLutrisIsFolder(custom.stringByDeletingLastPathComponent)) return custom;
    }
    NSString *cacheDir = GMLutrisSetting(conf, @"cache_dir");
    return [(cacheDir.length ? cacheDir : [xdg(@"XDG_CACHE_HOME", @".cache") stringByAppendingPathComponent:@"lutris"]) stringByAppendingPathComponent:@"installer"];
}

+ (NSString *)gameSlugOf:(NSDictionary *)installer
{
    for (NSString *k in @[ @"game_slug", @"slug" ])
        if ([installer[k] isKindOfClass:[NSString class]] && [installer[k] length]) return installer[k];
    return nil;
}

+ (NSString *)wineSlugFor:(GMGame *)game
{
    return [NSString stringWithFormat:@"gog-%@-gogmanager", game.slug.length ? game.slug : [NSString stringWithFormat:@"%lld", (long long)game.gogID]];
}

+ (NSString *)wineScriptFor:(GMGame *)game steps:(NSArray<GMInstallStep *> *)steps
{
    NSString *name = GMInstallName(game.title, game.slug);
    NSString *slug = [self wineSlugFor:game];
    NSString *winDir = [NSString stringWithFormat:@"C:\\GOG Games\\%@", name];
    NSMutableString *y = [NSMutableString string];
    [y appendFormat:@"name: %@\ngame_slug: %@\nslug: %@\nversion: %@\nrunner: wine\nscript:\n", GMYAMLQuoted(game.title), GMYAMLQuoted(slug), GMYAMLQuoted(slug), GMYAMLQuoted(GMLutrisVersion)];
    [y appendString:@"  game:\n    exe: drive_c/gogmanager-play.bat\n    prefix: $GAMEDIR\n  installer:\n"];
    [y appendString:@"  - task:\n      name: create_prefix\n      prefix: $GAMEDIR\n"];
    for (GMInstallStep *st in steps) {
        NSString *args = [NSString stringWithFormat:@"/SP- /SILENT /SUPPRESSMSGBOXES /NORESTART /NOCLOSEAPPLICATIONS /DIR=\"%@\"%@", winDir,
                                                    st.inno.length ? [@" /LANG=" stringByAppendingString:st.inno] : @""];
        [y appendFormat:@"  - task:\n      name: wineexec\n      prefix: $GAMEDIR\n      executable: %@\n      args: %@\n", GMYAMLQuoted(st.program ?: @""), GMYAMLQuoted(args)];
    }
    NSString *bat = [NSString stringWithFormat:@"@echo off\r\ncd /d \"%@\"\r\nfor %%%%f in (\"Launch *.lnk\") do (start \"\" \"%%%%f\" & goto :eof)\r\n", winDir];
    [y appendFormat:@"  - write_file:\n      file: $GAMEDIR/drive_c/gogmanager-play.bat\n      content: %@\n", GMYAMLEscaped(bat)];
    return y;
}

+ (NSString *)directoryOfGame:(NSString *)slug lutris:(NSString *)lutris
{
    NSString *out = nil;
    if ([GMProcess tool:lutris arguments:@[ @"--list-games", @"--json" ] output:&out] != 0) return nil;
    return [self directoryOfGame:slug inList:out];
}

+ (NSString *)directoryOfGame:(NSString *)slug inList:(NSString *)output
{
    NSMutableString *json = nil;
    for (NSString *line in [output componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        if (!json) {
            if ([line isEqualToString:@"[]"]) return nil;
            if ([line isEqualToString:@"["]) json = [NSMutableString stringWithString:@"["];
            continue;
        }
        if (![line hasPrefix:@" "] && ![line isEqualToString:@"]"]) continue;
        [json appendFormat:@"\n%@", line];
        if ([line isEqualToString:@"]"]) break;
    }
    id games = json ? [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL] : nil;
    for (NSDictionary *g in [games isKindOfClass:[NSArray class]] ? games : @[])
        if ([g isKindOfClass:[NSDictionary class]] && [g[@"slug"] isEqual:slug] && [g[@"directory"] isKindOfClass:[NSString class]]) return g[@"directory"];
    return nil;
}

@end
