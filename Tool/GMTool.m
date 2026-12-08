// gogmanager: GOGManager's command line, magog's commands over a store
// of its own (no server): the engine (Core/GMEngine.h) run in this
// process, its report on standard error, results on standard output.
//
// This is free and unencumbered software released into the public domain.

#import "GMEngine.h"
#import "GMChecksum.h"
#import "GMScan.h"
#import "GMInstallTask.h"
#import "GMLanguages.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifndef GM_VERSION
#define GM_VERSION "0.1.0"
#endif

static void usage(void)
{
    fputs("usage: gogmanager <command> [options] [args]\n"
          "  login [URL]          sign in to GOG (URL: the address after signing in;\n"
          "                       without it, the address to sign in at, then read)\n"
          "  logout               sign out\n"
          "  get URL              print an authorized GOG API response\n"
          "  sync                 fetch the library, details, and file names\n"
          "  scan [DIR]           compare the installers folder with the library\n"
          "  status [DIR]         the counts the app's views show\n"
          "  allow [GAME...]      let GOGManager change the installers folder (--yes),\n"
          "                       only those game folders if given; --off undoes\n"
          "  plan [SEL...]        what fetching would do (default: updates missing)\n"
          "  fetch SEL...         queue and download: updates, missing, or a game's\n"
          "                       slug or id; waits for the queue\n"
          "  queue [CMD]          list, pause, resume, remove ID, retry ID, clear-done\n"
          "  adopt SEL...         continue Galaxy's partials of these games (--yes)\n"
          "  verify SEL...        check files against GOG's checksums (all: every one)\n"
          "  recycle PATH...      move old installers to the bin, after checking\n"
          "                       with GOG; --yes does it (old: every one listed)\n"
          "  delete PATH...       delete old installers for good; --yes does it\n"
          "  reorganize           move the folder's installers into their games'\n"
          "                       folders, as GOGManager keeps them; --yes does it\n"
          "  ignore KEY           leave a game (g:ID) or file out of updates (--undo)\n"
          "  alias [FOLDER GAME]  list folders matching no game, or confirm FOLDER\n"
          "                       as GAME's (slug or id); --undo forgets it\n"
          "  installed            the games installed here from the library (--all:\n"
          "                       every registration, DLCs and Galaxy's too)\n"
          "  run GAME [N]         play an installed game: its default program, or\n"
          "                       program N; --list lists them, --remember makes N\n"
          "                       its default\n"
          "  install SEL          install a game (slug or id) with its downloaded DLC,\n"
          "                       or one installer (a file name); --dir DIR puts it\n"
          "                       in DIR; --window shows each Windows installer's\n"
          "                       window from the start; --lutris hands a Windows\n"
          "                       game to Lutris (Linux); --yes does it\n"
          "  uninstall GAME       uninstall a game and its DLC; --yes does it\n"
          "  upgrade GAME...      install GOG's installer over each install, in its\n"
          "                       folder, with its DLC (all: each game with an\n"
          "                       upgrade ready); --window as for install; --yes\n"
          "                       does it, in turn\n"
          "  version              print the version\n"
          "options:\n"
          "  -f                   ignore what is known (sync)\n"
          "  --names              also name every file the filter leaves out (sync)\n"
          "  -o OS,...            only windows, mac, linux (saved as the settings)\n"
          "  -l LANG,...          only these languages (saved; default English)\n"
          "  -x                   skip extras (saved)\n"
          "  -v                   every file, not only differences (scan)\n"
          "  --yes                confirm allow, adopt, recycle, delete, reorganize,\n"
          "                       install, uninstall or upgrade\n"
          "  --only-copy          recycle an old installer that is the only one left\n"
          "  --dir DIR            where install puts the game\n"
          "  --datadir DIR        keep data in DIR\n",
          stderr);
}

static void out(NSString *s)
{
    fputs(s.UTF8String, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

static void err(NSString *s)
{
    fprintf(stderr, "gogmanager: %s\n", s.UTF8String);
}


@interface GMOptions : NSObject
@property (nonatomic, strong) NSMutableArray<NSString *> *args;
@property (nonatomic, copy) NSString *oses, *langs, *dataFolder, *dir;
@property (nonatomic) BOOL force, names, noExtras, verbose, yes, off, undo, onlyCopy, window, lutris, all, list, remember;
@end

@implementation GMOptions
@end

static GMOptions *parse(int argc, const char **argv)
{
    GMOptions *o = [[GMOptions alloc] init];
    o.args = [NSMutableArray array];
    for (int i = 2; i < argc; i++) {
        NSString *a = [NSString stringWithUTF8String:argv[i]];
        NSString *next = i + 1 < argc ? [NSString stringWithUTF8String:argv[i + 1]] : nil;
        if ([a isEqual:@"-f"]) {
            o.force = YES;
        } else if ([a isEqual:@"--names"]) {
            o.names = YES;
        } else if ([a isEqual:@"-x"]) {
            o.noExtras = YES;
        } else if ([a isEqual:@"-v"]) {
            o.verbose = YES;
        } else if ([a isEqual:@"--yes"] || [a isEqual:@"--force"]) {
            o.yes = YES;
        } else if ([a isEqual:@"--off"]) {
            o.off = YES;
        } else if ([a isEqual:@"--undo"]) {
            o.undo = YES;
        } else if ([a isEqual:@"--only-copy"]) {
            o.onlyCopy = YES;
        } else if ([a isEqual:@"--window"]) {
            o.window = YES;
        } else if ([a isEqual:@"--lutris"]) {
            o.lutris = YES;
        } else if ([a isEqual:@"--all"]) {
            o.all = YES;
        } else if ([a isEqual:@"--list"]) {
            o.list = YES;
        } else if ([a isEqual:@"--remember"]) {
            o.remember = YES;
        } else if (([a isEqual:@"-o"] || [a isEqual:@"-l"] || [a isEqual:@"--datadir"] || [a isEqual:@"--dir"]) && next) {
            if ([a isEqual:@"-o"]) o.oses = next;
            if ([a isEqual:@"-l"]) o.langs = next;
            if ([a isEqual:@"--datadir"]) o.dataFolder = next;
            if ([a isEqual:@"--dir"]) o.dir = next;
            i++;
        } else {
            [o.args addObject:a];
        }
    }
    return o;
}

@interface GMTool : NSObject
@property (nonatomic, strong) GMEngine *engine;
@property (nonatomic, strong) GMStore *store;
@property (nonatomic, strong) NSManagedObjectContext *context;
@property (nonatomic, strong) GMOptions *options;
@end

@implementation GMTool

- (void)store:(void (^)(void))block
{
    [_context performBlockAndWait:block];
}

- (GMLibraryFolder *)folder
{
    return [GMLibraryFolder inContext:_context];
}

/* The options that are settings, saved as them. */
- (void)saveSettings
{
    GMOptions *o = _options;
    if (!o.oses && !o.langs && !o.noExtras) return;
    [self store:^{
        GMSettings *s = [GMSettings inContext:self->_context];
        if (o.oses) {
            NSArray *oses = [o.oses.lowercaseString componentsSeparatedByString:@","];
            s.osWindows = [oses containsObject:@"windows"];
            s.osMac = [oses containsObject:@"mac"];
            s.osLinux = [oses containsObject:@"linux"];
        }
        if (o.langs) s.languages = o.langs;
        if (o.noExtras) s.extras = NO;
        [self->_context save:NULL];
    }];
    [_engine viewChanged];
}

/* Wait for what the engine started, its activities' lines on standard error. */
- (void)waitEngine
{
    while (![_engine waitIdle:1]) {
    }
}

- (int)login
{
    NSString *address = _options.args.firstObject;
    if (!address) {
        fprintf(stderr, "Sign in to GOG at this address, then paste the address of the page it lands on:\n");
        out(GMAuthURL);
        char line[4096];
        if (!fgets(line, sizeof line, stdin)) return 1;
        address = GMTrim([NSString stringWithUTF8String:line] ?: @"");
    }
    NSString *why = [_engine signInWithAddress:address];
    if (why) {
        err(why);
        return 1;
    }
    out([@"signed in as " stringByAppendingString:_engine.session.token.userID ?: @"?"]);
    return 0;
}

- (int)get
{
    NSString *url = _options.args.firstObject;
    if (!url) {
        usage();
        return 2;
    }
    GMHTTPResponse *r = [_engine.session get:url maxBytes:1 << 23 cancel:nil];
    if (r.error) {
        err(r.error);
        return 1;
    }
    fwrite(r.body.bytes, 1, r.body.length, stdout);
    fputc('\n', stdout);
    return r.status == 200 ? 0 : 1;
}

- (int)sync
{
    if (!_engine.session.token) {
        err(@"not signed in, run: gogmanager login");
        return 1;
    }
    [self saveSettings];
    [_engine syncForce:_options.force names:_options.names];
    [self waitEngine];
    __block BOOL ok = NO;
    [self store:^{
        GMActivity *a = [GMActivity newestFirstIn:self->_context].firstObject;
        ok = a.state == GMActivityDone;
    }];
    return ok ? 0 : 1;
}

- (int)scanVerbose:(BOOL)status
{
    [self saveSettings];
    [_engine waitIdle:24 * 3600];
    __block int r = 0;
    [self store:^{
        for (NSManagedObject *o in self->_context.registeredObjects.allObjects) [self->_context refreshObject:o mergeChanges:NO];
        GMLibraryFolder *f = [self folder];
        if (!f.listed) {
            err([f.root ?: @"(no folder)" stringByAppendingString:@" could not be read"]);
            r = 1;
            return;
        }
        if (status) {
            out([NSString stringWithFormat:@"Updates %d\nMissing %d\nDownloaded %d\nAll %d\nOld %d", f.countUpdates, f.countMissing, f.countDownloaded,
                                           f.countAll, f.countOld]);
            return;
        }
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:self->_context];
        for (GMGame *g in lib.games) {
            for (GMGameFile *file in g.orderedFiles) {
                if (!file.wanted || (!self->_options.verbose && file.category == GMCategoryOK)) continue;
                out([NSString stringWithFormat:@"%-12s %@/%@", GMCategoryName(file.category).UTF8String, g.folderName ?: g.slug,
                                               file.filename ?: file.name]);
            }
            for (GMOldFile *old in g.oldFiles) {
                if (old.verdict == GMOldNotOld) continue;
                out([NSString stringWithFormat:@"%-12s %@/%@%@", GMOldVerdictName(old.verdict).UTF8String, old.folder ?: g.folderName,
                                               old.sub ? [old.sub stringByAppendingString:@"/"] : @"", old.name]);
            }
        }
    }];
    return r;
}

/* The root, set from the argument (scan DIR, status DIR) when given. */
- (void)rootFrom:(NSString *)dir
{
    if (!dir) return;
    NSString *root = dir.stringByStandardizingPath;
    if (!root.isAbsolutePath) root = [[NSFileManager defaultManager].currentDirectoryPath stringByAppendingPathComponent:root];
    [self store:^{
        [GMLibraryFolder at:root inContext:self->_context];
        [self->_context save:NULL];
    }];
}

/* Game ids for selectors: a slug, an id, or a title, any case. */
- (NSArray<NSNumber *> *)gamesFor:(NSArray<NSString *> *)selectors unknown:(NSMutableArray *)unknown
{
    NSMutableArray *ids = [NSMutableArray array];
    [self store:^{
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:self->_context];
        for (NSString *s in selectors) {
            BOOL found = NO;
            for (GMGame *g in lib.games) {
                int64_t n = 0;
                if (GMEqualFold(g.slug, s) || GMEqualFold(g.title, s) || (GMParseInt(s, &n) && n == g.gogID)) {
                    [ids addObject:@(g.gogID)];
                    found = YES;
                }
            }
            if (!found) [unknown addObject:s];
        }
    }];
    return ids;
}

- (int)planOrFetch:(BOOL)fetch
{
    NSArray *args = _options.args.count ? _options.args : @[ @"updates", @"missing" ];
    NSMutableArray *games = [NSMutableArray array];
    BOOL updates = NO, missing = NO;
    for (NSString *a in args) {
        if (GMEqualFold(a, @"updates")) {
            updates = YES;
        } else if (GMEqualFold(a, @"missing")) {
            missing = YES;
        } else {
            [games addObject:a];
        }
    }
    NSMutableArray *unknown = [NSMutableArray array];
    NSArray *ids = games.count ? [self gamesFor:games unknown:unknown] : @[];
    for (NSString *u in unknown) err([u stringByAppendingString:@": no such game"]);
    if (games.count && !ids.count) return 1;
    if (games.count) updates = missing = YES;
    if (!fetch) {
        [self store:^{
            GMLibrary *lib = [[GMLibrary alloc] initWithContext:self->_context];
            for (NSNumber *kind in @[ @(GMViewUpdates), @(GMViewMissing) ]) {
                GMViewKind view = kind.shortValue;
                if ((view == GMViewUpdates && !updates) || (view == GMViewMissing && !missing)) continue;
                NSMutableArray *list = [NSMutableArray array];
                for (GMGame *g in [GMView gamesInView:view search:nil library:lib]) {
                    if (!ids.count || [ids containsObject:@(g.gogID)]) [list addObject:g];
                }
                GMActionSum *sum = [GMView actionForView:view games:list];
                out([NSString stringWithFormat:@"%@: %ld game%@, %ld file%@, %@%@", GMViewName(view), (long)sum.games, sum.games == 1 ? @"" : @"s",
                                               (long)sum.files, sum.files == 1 ? @"" : @"s", GMHumanBytes(sum.bytes),
                                               sum.galaxy ? [NSString stringWithFormat:@" (%ld left to Galaxy)", (long)sum.galaxy] : @""]);
                for (GMGameFile *f in sum.filesToFetch) out([NSString stringWithFormat:@"  %@/%@", f.game.folderName ?: f.game.slug, f.filename]);
            }
        }];
        return 0;
    }
    if (updates) err([@"updates: " stringByAppendingString:[_engine downloadView:GMViewUpdates games:ids].summary]);
    if (missing) err([@"missing: " stringByAppendingString:[_engine downloadView:GMViewMissing games:ids].summary]);
    return [self waitQueue];
}

/* Until the queue settles, its progress on standard error. */
- (int)waitQueue
{
    __block int failed = 0;
    while (![_engine.queue waitIdle:2]) {
        [self store:^{
            for (NSManagedObject *o in self->_context.registeredObjects.allObjects) [self->_context refreshObject:o mergeChanges:NO];
            for (GMQueueItem *it in [GMQueueItem allIn:self->_context]) {
                if (it.state == GMItemActive && it.bytesTotal > 0) {
                    fprintf(stderr, "  %s: %s of %s\n", it.title.UTF8String, GMHumanBytes(it.bytesDone).UTF8String, GMHumanBytes(it.bytesTotal).UTF8String);
                }
            }
        }];
    }
    [self store:^{
        for (NSManagedObject *o in self->_context.registeredObjects.allObjects) [self->_context refreshObject:o mergeChanges:NO];
        for (GMQueueItem *it in [GMQueueItem allIn:self->_context]) {
            if (it.state == GMItemFailed || it.state == GMItemBlocked) {
                failed++;
                err([NSString stringWithFormat:@"%@ (%@): %@", it.title, it.setKey, it.why ?: GMItemStateName(it.state)]);
            }
        }
    }];
    return failed ? 1 : 0;
}

- (int)queue
{
    NSString *cmd = _options.args.firstObject ?: @"list";
    int64_t item = 0;
    BOOL hasID = _options.args.count > 1 && GMParseInt(_options.args[1], &item);
    if ([cmd isEqual:@"list"]) {
        [self store:^{
            for (GMQueueItem *it in [GMQueueItem allIn:self->_context]) {
                out([NSString stringWithFormat:@"%4lld %-10s %@ (%@)%@", (long long)it.itemID, GMItemStateName(it.state).UTF8String, it.title, it.setKey,
                                               it.why ? [@": " stringByAppendingString:it.why] : @""]);
            }
        }];
        return 0;
    }
    if ([cmd isEqual:@"pause"] || [cmd isEqual:@"resume"]) {
        if (hasID) return [_engine.queue pauseItem:item on:[cmd isEqual:@"pause"]] ? 0 : 1;
        [_engine.queue pauseAll:[cmd isEqual:@"pause"]];
        return [cmd isEqual:@"resume"] ? [self waitQueue] : 0;
    }
    if ([cmd isEqual:@"remove"] && hasID) {
        NSString *why = [_engine.queue removeItem:item];
        if (why) err(why);
        if (!why) [self waitQueue];
        return why ? 1 : 0;
    }
    if ([cmd isEqual:@"retry"] && hasID) {
        if (![_engine.queue retryItem:item]) {
            err(@"not a failed, blocked or held item");
            return 1;
        }
        return [self waitQueue];
    }
    if ([cmd isEqual:@"clear-done"]) {
        out([NSString stringWithFormat:@"%ld cleared", (long)[_engine.queue clearDone]]);
        return 0;
    }
    usage();
    return 2;
}

- (int)allow
{
    NSString *why = [_engine allowChanges:!_options.off];
    if (why) {
        err(why);
        return 1;
    }
    if (!_options.off && !_options.yes) {
        [_engine allowChanges:NO];
        err(@"GOGManager would then create game folders, download into !Temp, and move reissued files into old/<date>/: confirm with --yes");
        return 1;
    }
    [self store:^{
        GMLibraryFolder *f = [self folder];
        f.limited = self->_options.args.count > 0;
        f.allow = f.limited ? [self->_options.args componentsJoinedByString:@"\n"] : nil;
        [self->_context save:NULL];
    }];
    return 0;
}

- (int)adopt
{
    NSMutableArray *unknown = [NSMutableArray array];
    NSArray *ids = [self gamesFor:_options.args unknown:unknown];
    for (NSString *u in unknown) err([u stringByAppendingString:@": no such game"]);
    NSMutableArray *sets = [NSMutableArray array];
    [self store:^{
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:self->_context];
        for (NSNumber *gid in ids) {
            for (GMFileSet *s in [lib gameWithID:gid.longLongValue].orderedSets) {
                if (s.category == GMCategoryGalaxy) [sets addObject:s.id];
            }
        }
    }];
    if (!_options.yes) {
        out([NSString stringWithFormat:@"%lu set%@ of Galaxy's to continue: confirm with --yes", (unsigned long)sets.count, sets.count == 1 ? @"" : @"s"]);
        return 0;
    }
    err([_engine downloadSets:sets anyFile:YES adopt:YES].summary);
    return [self waitQueue];
}

- (int)verify
{
    NSMutableArray *ids = [NSMutableArray array];
    BOOL all = [_options.args containsObject:@"all"];
    NSMutableArray *unknown = [NSMutableArray array];
    NSArray *games = all ? @[] : [self gamesFor:_options.args unknown:unknown];
    for (NSString *u in unknown) err([u stringByAppendingString:@": no such game"]);
    [self store:^{
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:self->_context];
        for (GMGame *g in lib.games) {
            if (!all && ![games containsObject:@(g.gogID)]) continue;
            for (GMGameFile *f in g.wholeFiles) [ids addObject:f.id];
        }
    }];
    [_engine verifyFiles:ids];
    [_engine.queue waitIdle:24 * 3600];
    __block int bad = 0;
    [self store:^{
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:self->_context];
        for (GMGameFile *f in [lib filesWithIDs:ids]) {
            GMVerdict v = f.verdict;
            bad += v == GMVerdictDiffers;
            out([NSString stringWithFormat:@"%-24s %@/%@", (v == GMVerdictNoMD5 ? "GOG lists no MD5" : v == GMVerdictMatches ? "matches GOG's" : "differs from GOG's"),
                                           f.game.folderName ?: f.game.slug, f.filename]);
        }
    }];
    return bad ? 1 : 0;
}

- (int)recycleDelete:(BOOL)del
{
    NSArray *paths = _options.args;
    if ([paths isEqual:@[ @"old" ]]) {
        GMRecycle *r = [[GMRecycle alloc] initWithStore:_store gog:nil dataFolder:_engine.dataFolder];
        paths = [r oldPaths];
    }
    if (!paths.count) {
        usage();
        return 2;
    }
    NSString *why = nil;
    NSArray<GMRecycleFile *> *plan = [_engine recyclePaths:paths delete:del onlyCopy:_options.onlyCopy run:_options.yes error:&why];
    if (!plan) {
        err(why);
        return 1;
    }
    int refused = 0;
    for (GMRecycleFile *f in plan) {
        BOOL go = f.status == GMRecycleYes || f.status == GMRecycleDelete;
        refused += !go || (_options.yes && !f.done);
        out([NSString stringWithFormat:@"%-24s %@ (%@)%@", (f.done ? (del ? "deleted" : "recycled") : GMRecycleStatusName(f.status).UTF8String), f.path,
                                       GMHumanBytes(f.size), f.note.length ? [@": " stringByAppendingString:f.note] : f.error ? [@": " stringByAppendingString:f.error] : @""]);
    }
    if (!_options.yes) err(del ? @"delete these for good: confirm with --yes" : @"recycle these: confirm with --yes");
    return refused ? 1 : 0;
}

- (int)reorganize
{
    NSString *why = nil;
    NSArray<GMSortFile *> *plan = [_engine reorganizeRun:_options.yes error:&why];
    if (!plan) {
        err(why);
        return 1;
    }
    int failed = 0;
    for (GMSortFile *f in plan) {
        failed += _options.yes && f.moves && !f.done;
        NSString *what = f.done ? @"moved" : f.moves ? [@"to move: " stringByAppendingString:GMSortStatusName(f.status)] : GMSortStatusName(f.status);
        out([NSString stringWithFormat:@"%-36s %@%@%@", what.UTF8String, f.path, f.folder.length ? [@" -> " stringByAppendingFormat:@"%@/", f.folder] : @"",
                                       f.error.length ? [@": " stringByAppendingString:f.error] : @""]);
    }
    if (!_options.yes) err(@"move these into their games' folders: confirm with --yes");
    return failed ? 1 : 0;
}

- (int)ignore
{
    NSString *key = _options.args.firstObject;
    if (!key) {
        usage();
        return 2;
    }
    [_engine ignore:key on:!_options.undo];
    [self waitEngine];
    return 0;
}

- (int)alias
{
    if (!_options.args.count) {
        [self store:^{
            GMLibraryFolder *f = [self folder];
            GMLibrary *lib = [[GMLibrary alloc] initWithContext:self->_context];
            for (GMAlias *a in f.aliases) out([NSString stringWithFormat:@"%@ = %@ (%@)", a.folder, a.game.slug, a.game.title]);
            for (GMStrayFolder *s in f.strays) {
                GMGame *guess = s.guessedGameID ? [lib gameWithID:s.guessedGameID] : nil;
                NSArray *like = [GMScan suggestionsForFolder:s.name library:lib max:3];
                out([NSString stringWithFormat:@"%@: no game%@%@", s.name, guess ? [@", its files are " stringByAppendingString:guess.slug] : @"",
                                               like.count ? [@", like " stringByAppendingString:[[like valueForKey:@"slug"] componentsJoinedByString:@", "]] : @""]);
            }
        }];
        return 0;
    }
    NSString *folder = _options.args[0];
    if (_options.undo) {
        NSString *why = [_engine forgetFolder:folder];
        if (why) err(why);
        return why ? 1 : 0;
    }
    if (_options.args.count < 2) {
        usage();
        return 2;
    }
    NSMutableArray *unknown = [NSMutableArray array];
    NSArray *ids = [self gamesFor:@[ _options.args[1] ] unknown:unknown];
    if (ids.count != 1) {
        err([_options.args[1] stringByAppendingString:@": no such game"]);
        return 1;
    }
    NSString *why = [_engine confirmFolder:folder game:[ids[0] longLongValue]];
    if (why) err(why);
    [self waitEngine];
    return why ? 1 : 0;
}

// Installs

static NSInteger GMByFoldedTitle(id a, id b, void *context)
{
    return [GMFold([a[0] title]) compare:GMFold([b[0] title])];
}

static NSString *GMShellQuoted(NSString *s)
{
    return [s rangeOfString:@" "].location == NSNotFound ? s : [NSString stringWithFormat:@"\"%@\"", s];
}

/* The installed games: present ones of the library's, and with --all
   their DLC, then every other registration. */
- (int)installed
{
    if (_options.args.count) {
        err(@"usage: gogmanager installed [--all]");
        return 2;
    }
    GMInstalls *ins = [GMInstalls onThisMachine];
    if (!ins.ok) {
        err(@"the installed games couldn't be read");
        return 1;
    }
    BOOL all = _options.all;
    __block int r = 0;
    [self store:^{
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:self->_context];
        NSMutableSet *done = [NSMutableSet set];
        NSMutableArray *rows = [NSMutableArray array];
        for (GMInstalled *in in ins.list) {
            GMGame *g = in.baseID ? nil : [lib gameWithID:in.gogID];
            if (g && (in.present || all)) [rows addObject:@[ g, in ]];
        }
        [rows sortUsingFunction:GMByFoldedTitle context:NULL];
        void (^line)(GMInstalled *, NSString *, NSString *, BOOL) = ^(GMInstalled *in, NSString *title, NSString *indent, BOOL upgrade) {
            NSString *state = upgrade ? @"upgrade" : !in.present ? (in.origin == GMInstallGalaxy ? @"leftover" : @"gone")
                                    : in.origin == GMInstallGalaxy ? @"galaxy" : in.origin == GMInstallLutris ? @"lutris" : @"installed";
            out([NSString stringWithFormat:@"%@%lld  %@  %@  %@  %@", indent, (long long)in.gogID, state, title.length ? title : in.name,
                                           in.version.length ? in.version : @"(no version)", in.path.length ? GMShownPath(in.path) : @"(no folder)"]);
        };
        for (NSArray *row in rows) {
            GMGame *g = row[0];
            GMInstalled *in = row[1];
            line(in, g.title, @"", [GMInstallPlan upgradeReadyFor:g over:in os:GMThisOS()]);
            [done addObject:@(in.gogID)];
            for (GMInstalled *d in all ? [ins dlcOf:in.gogID] : @[]) {
                line(d, [GMInstallPlan productOf:d in:g].title, @"    ", NO);
                [done addObject:@(d.gogID)];
            }
        }
        NSMutableArray *rest = [NSMutableArray array];
        for (GMInstalled *in in ins.list)
            if (![done containsObject:@(in.gogID)]) [rest addObject:in];
        if (rest.count && all) {
            out(@"Not in the library as last synced, or DLCs without their game:");
            for (GMInstalled *in in rest) line(in, nil, @"    ", NO);
        } else if (rest.count) {
            out([NSString stringWithFormat:@"%lu more registration%@ (DLCs, Galaxy's leftovers, games outside the library): gogmanager installed --all",
                                           (unsigned long)rest.count, rest.count == 1 ? @"" : @"s"]);
        }
    }];
    return r;
}

/* An installed game's programs: the default played, or program N; listed;
   or N remembered as the default. */
- (int)run
{
    NSArray *args = _options.args;
    if (args.count < 1 || args.count > 2 || (_options.remember && args.count != 2)) {
        err(@"usage: gogmanager run GAME [N] [--list | --remember]");
        return 2;
    }
    NSMutableArray *unknown = [NSMutableArray array];
    NSArray *ids = [self gamesFor:@[ args[0] ] unknown:unknown];
    int64_t gid = 0;
    if (ids.count) gid = [ids[0] longLongValue];
    else if (!GMParseInt(args[0], &gid)) {
        err([args[0] stringByAppendingString:@" is no game of the library"]);
        return 1;
    }
    GMInstalled *in = [[GMInstalls onThisMachine] installedWithID:gid];
    if (!in || !in.present || in.baseID) {
        err([args[0] stringByAppendingString:in.baseID ? @" is a DLC: run its game" : @" is not installed here"]);
        return 1;
    }
    if (!in.programs.count) {
        err([NSString stringWithFormat:@"no program of %@ is known", in.name]);
        return 1;
    }
    GMProgram *def = [in programFor:[GMInstalls choiceFor:gid]];
    GMProgram *pick = def;
    if (args.count == 2) {
        int64_t n = 0;
        if (!GMParseInt(args[1], &n) || n < 1 || n > (int64_t)in.programs.count) {
            err([NSString stringWithFormat:@"N must be 1 to %lu: gogmanager run GAME --list", (unsigned long)in.programs.count]);
            return 1;
        }
        pick = in.programs[(NSUInteger)n - 1];
    }
    if (_options.list) {
        for (NSUInteger i = 0; i < in.programs.count; i++) {
            GMProgram *p = in.programs[i];
            out([NSString stringWithFormat:@"%lu  %@%@%@\n   %@%@", (unsigned long)i + 1, p.name.length ? p.name : @"(unnamed)", p == def ? @"  [default]" : @"",
                                           p.tool ? @"  [tool]" : @"", GMShownPath(p.path), p.args.length ? [@" " stringByAppendingString:p.args] : @""]);
        }
        return 0;
    }
    if (_options.remember) {
        if (![GMInstalls remember:pick.choice for:gid]) {
            err(@"the default program couldn't be saved");
            return 1;
        }
        out([@"default program: " stringByAppendingString:pick.name]);
        return 0;
    }
    NSString *why = [pick launch];
    if (why) {
        err(why);
        return 1;
    }
    out([@"running " stringByAppendingString:pick.name.length ? pick.name : GMShownPath(pick.path)]);
    return 0;
}

- (GMInstallRequest *)request:(GMPlanMode)mode game:(GMGame *)g set:(GMFileSet *)set
{
    GMInstallRequest *q = [[GMInstallRequest alloc] init];
    q.mode = mode;
    q.game = g;
    q.set = set;
    q.languages = [GMSettings inContext:_context].languageList;
    if (_options.dir.length) q.root = _options.dir;
    q.window = _options.window && mode != GMPlanUninstall;
    q.lutris = _options.lutris;
    NSMutableArray *keep = [NSMutableArray arrayWithObject:_engine.dataFolder];
    if ([self folder].root.length) [keep addObject:[self folder].root];
    q.keep = keep;
    return q;
}

static void GMPrintStep(GMInstallStep *st)
{
    NSString *kind = @[ @"game", @"DLC", @"extra" ][st.kind];
    out([NSString stringWithFormat:@"    %@%@%@", kind, [@"       " substringFromIndex:MIN(kind.length, 7)], st.line]);
    if (st.method == GMMethodInno || st.method == GMMethodUninstaller)
        out([NSString stringWithFormat:@"           \"%@\" %@", GMShownPath(st.program ?: st.set.first.filename ?: @""), st.arguments ?: @""]);
}

/* One plan: printed, and with --yes, run to its end. again: the command
   that goes ahead. 0 done, 1 a step didn't succeed, 2 refused. */
- (int)runPlan:(GMInstallRequest *)q installs:(GMInstalls *)ins again:(NSString *)again
{
    GMInstallPlan *p = [GMInstallPlan planFor:q installs:ins];
    GMInstallTask *t = [[GMInstallTask alloc] initWithPlan:p request:q installs:ins source:[[GMFolderSource alloc] initWithLibrary:[self folder].root ?: @""]];
    t.busy = [GMQueueItem anyUnfinishedOfGame:q.game.gogID in:_context];
    BOOL un = p.mode == GMPlanUninstall, yes = _options.yes;
    if (yes && !un) out(@"==> Checking the installers first");
    if (yes ? ![t prepareVerifying:YES] : ![t check]) {
        if (t.failure) {
            err(t.failure);
            return 1;
        }
        err([NSString stringWithFormat:@"cannot %@ %@: %@", GMStepWord(GMStepReady, p.mode), p.title, p.refusal]);
        return 2;
    }
    out([@"==> " stringByAppendingString:p.title]);
    out([NSString stringWithFormat:@"    %@ %@", un ? @"from" : p.mode != GMPlanInstall ? @"in" : @"into", GMShownPath(p.target)]);
    for (GMInstallStep *st in p.steps) GMPrintStep(st);
    for (NSString *n in p.notes) out([@"    " stringByAppendingString:n]);
    if (p.warning.length) out([@"    warning: " stringByAppendingString:p.warning]);
    if (!yes) {
        out([@"nothing changed; to go ahead: " stringByAppendingString:again]);
        return 0;
    }
    NSString *consent = ![GMThisOS() isEqual:@"windows"] ? @"" : un ? @": Windows asks for consent to each uninstaller, and GOG's asks about saved games"
                                                                                              : @": Windows asks for consent to each installer";
    NSArray *doing = @[ @"Installing", @"Uninstalling", @"Upgrading", @"Reinstalling" ];
    out([NSString stringWithFormat:@"==> %@%@", doing[p.mode], consent]);
    __block NSInteger seen = -1;
    t.changed = ^(GMInstallTask *task) {
        if (task.stage != GMTaskRunning || task.current >= (NSInteger)task.plan.steps.count) return;
        GMInstallStep *st = task.plan.steps[task.current];
        NSInteger now = task.current * 2 + st.window;
        if (now == seen || st.status != GMStepReady) return;
        seen = now;
        out([NSString stringWithFormat:@"    running %@%@", st.title,
                                       st.window ? @" in its window: accept GOG's license there, keep the folder it shows, and click Install" : @""]);
    };
    [t run];
    int r = t.failure ? 1 : 0;
    if (t.failure) err(t.failure);
    for (GMInstallStep *st in p.steps) {
        if (st.status == GMStepOff) continue;
        out([NSString stringWithFormat:@"    %@  %@%@", GMStepWord(st.status, p.mode), st.title, st.note.length ? [@": " stringByAppendingString:st.note] : @""]);
        if (st.status == GMStepFailed && st.log.length) out([@"      its log: " stringByAppendingString:GMShownPath(st.log)]);
        if (st.status != GMStepDone) r = 1;
    }
    if (p.left.length) out([@"    its folder stays: " stringByAppendingString:GMShownPath(p.left)]);
    return r;
}

/* Install a game with its downloaded DLC, or one installer (a file
   name); or uninstall a game with its DLC. */
- (int)install:(GMPlanMode)mode
{
    BOOL un = mode == GMPlanUninstall;
    if (_options.args.count != 1 || (un && _options.dir)) {
        err(un ? @"usage: gogmanager uninstall GAME [--yes]" : @"usage: gogmanager install SEL [--dir DIR] [--window] [--lutris] [--yes]");
        return 2;
    }
    GMInstalls *ins = [GMInstalls onThisMachine];
    if (!ins.ok) {
        err(@"the installed games couldn't be read");
        return 1;
    }
    NSString *sel = _options.args[0];
    NSMutableString *again = [NSMutableString stringWithFormat:@"gogmanager %@ %@", un ? @"uninstall" : @"install", GMShellQuoted(sel)];
    if (_options.dir.length) [again appendFormat:@" --dir %@", GMShellQuoted(_options.dir)];
    if (_options.window && !un) [again appendString:@" --window"];
    if (_options.lutris && !un) [again appendString:@" --lutris"];
    [again appendString:@" --yes"];
    __block int r = 1;
    [self store:^{
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:self->_context];
        NSMutableArray *unknown = [NSMutableArray array];
        NSArray *ids = [self gamesFor:@[ sel ] unknown:unknown];
        GMGame *g = ids.count ? [lib gameWithID:[ids[0] longLongValue]] : nil;
        GMFileSet *set = nil;
        if (!g && !un) {
            GMGameFile *f = [lib nameIndex][GMFold(sel)].firstObject;
            set = f.set;
            g = f.set.game;
        }
        if (!g) {
            err([sel stringByAppendingString:un ? @" is no game of the library" : @" is no game or file of the library"]);
            return;
        }
        r = [self runPlan:[self request:mode game:g set:set] installs:ins again:again] ? 1 : 0;
    }];
    return r;
}

/* Upgrade games in turn ("all": each with an upgrade ready). With --yes
   the first that runs and doesn't succeed stops the rest; a refused one
   is passed over. */
- (int)upgrade
{
    if (!_options.args.count || _options.dir) {
        err(@"usage: gogmanager upgrade GAME...|all [--window] [--yes]");
        return 2;
    }
    GMInstalls *ins = [GMInstalls onThisMachine];
    if (!ins.ok) {
        err(@"the installed games couldn't be read");
        return 1;
    }
    NSMutableString *again = [NSMutableString stringWithString:@"gogmanager upgrade"];
    for (NSString *a in _options.args) [again appendFormat:@" %@", GMShellQuoted(a)];
    [again appendString:_options.window ? @" --window --yes" : @" --yes"];
    __block int r = 0;
    [self store:^{
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:self->_context];
        NSMutableArray<GMGame *> *games = [NSMutableArray array];
        BOOL all = NO;
        for (NSString *a in self->_options.args) {
            if ([a isEqual:@"all"]) {
                all = YES;
                for (GMGame *g in lib.games) {
                    GMInstalled *in = [ins installedWithID:g.gogID];
                    if (in && [GMInstallPlan upgradeReadyFor:g over:in os:GMThisOS()] && ![games containsObject:g]) [games addObject:g];
                }
                continue;
            }
            NSMutableArray *unknown = [NSMutableArray array];
            NSArray *ids = [self gamesFor:@[ a ] unknown:unknown];
            GMGame *g = ids.count ? [lib gameWithID:[ids[0] longLongValue]] : nil;
            if (!g) {
                err([a stringByAppendingString:@" is no game of the library"]);
                r = 1;
                return;
            }
            if (![games containsObject:g]) [games addObject:g];
        }
        if (!games.count && all) {
            out(@"no installed game has an upgrade ready");
            return;
        }
        NSUInteger i = 0;
        for (; i < games.count; i++) {
            int one = [self runPlan:[self request:GMPlanUpgrade game:games[i] set:nil] installs:[GMInstalls onThisMachine] again:again];
            if (one) r = 1;
            if (one == 1 && self->_options.yes) {
                i++;
                break;
            }
        }
        if (i < games.count) {
            out(@"==> Stopping: the rest aren't upgraded");
            r = 1;
        }
    }];
    return r;
}

@end

int main(int argc, const char **argv)
{
    @autoreleasepool {
        NSString *cmd = argc > 1 ? [NSString stringWithUTF8String:argv[1]] : nil;
        if (!cmd || [cmd isEqual:@"help"] || [cmd isEqual:@"-h"] || [cmd isEqual:@"--help"]) {
            usage();
            return cmd ? 0 : 2;
        }
        if ([cmd isEqual:@"version"]) {
            out(@"gogmanager " GM_VERSION);
            return 0;
        }
        GMOptions *o = parse(argc, argv);
        [GMChecksum prepare];
        NSString *data = o.dataFolder ?: [GMInstalls folder];
        [GMInstalls setFolder:data];
        if (!data.length) {
            err(@"no place for its data: name one with --datadir");
            return 1;
        }
        NSURL *model = [GMStore defaultModelURL];
        NSError *e = nil;
        GMStore *store = [GMStore storeAtURL:[NSURL fileURLWithPath:[data stringByAppendingPathComponent:@"GOGManager.sqlite"]] model:model error:&e];
        if (!store) {
            err(e.localizedDescription);
            return 1;
        }
        GMTool *t = [[GMTool alloc] init];
        t.options = o;
        t.store = store;
        t.context = [store newContext];
        BOOL takesRoot = [cmd isEqual:@"scan"] || [cmd isEqual:@"status"];
        if (takesRoot) [t rootFrom:o.args.firstObject];
        t.engine = [[GMEngine alloc] initWithStore:store dataFolder:data libraryRoot:nil];
        t.engine.log = ^(NSString *line) {
            fprintf(stderr, "%s\n", line.UTF8String);
        };
        BOOL quiet = takesRoot || [cmd isEqual:@"login"] || [cmd isEqual:@"logout"] || [cmd isEqual:@"get"] || [cmd isEqual:@"installed"] ||
                     [cmd isEqual:@"run"];
        // Only what downloads runs the queue (and resumes what it holds)
        t.engine.queueRuns = [cmd isEqual:@"fetch"] || [cmd isEqual:@"queue"] || [cmd isEqual:@"adopt"] || [cmd isEqual:@"verify"];
        if (!quiet) {
            [t.engine start];
            [t.engine waitIdle:24 * 3600];  // its first scan
        }
        int r = 2;
        if ([cmd isEqual:@"login"]) {
            r = [t login];
        } else if ([cmd isEqual:@"logout"]) {
            [t.engine signOut];
            r = 0;
        } else if ([cmd isEqual:@"get"]) {
            r = [t get];
        } else if ([cmd isEqual:@"sync"]) {
            r = [t sync];
        } else if (takesRoot) {
            [t.engine start];
            [t.engine waitIdle:24 * 3600];  // its first scan is the one asked for
            r = [t scanVerbose:[cmd isEqual:@"status"]];
        } else if ([cmd isEqual:@"allow"]) {
            r = [t allow];
        } else if ([cmd isEqual:@"plan"]) {
            [t.engine waitIdle:24 * 3600];
            r = [t planOrFetch:NO];
        } else if ([cmd isEqual:@"fetch"]) {
            [t.engine waitIdle:24 * 3600];
            r = o.args.count ? [t planOrFetch:YES] : (usage(), 2);
        } else if ([cmd isEqual:@"queue"]) {
            r = [t queue];
        } else if ([cmd isEqual:@"adopt"]) {
            [t.engine waitIdle:24 * 3600];
            r = [t adopt];
        } else if ([cmd isEqual:@"verify"]) {
            [t.engine waitIdle:24 * 3600];
            r = [t verify];
        } else if ([cmd isEqual:@"recycle"] || [cmd isEqual:@"delete"]) {
            [t.engine waitIdle:24 * 3600];
            r = [t recycleDelete:[cmd isEqual:@"delete"]];
        } else if ([cmd isEqual:@"reorganize"]) {
            [t.engine waitIdle:24 * 3600];
            r = [t reorganize];
        } else if ([cmd isEqual:@"ignore"]) {
            r = [t ignore];
        } else if ([cmd isEqual:@"alias"]) {
            [t.engine waitIdle:24 * 3600];
            r = [t alias];
        } else if ([cmd isEqual:@"installed"]) {
            r = [t installed];
        } else if ([cmd isEqual:@"run"]) {
            r = [t run];
        } else if ([cmd isEqual:@"install"] || [cmd isEqual:@"uninstall"]) {
            [t.engine waitIdle:24 * 3600];
            r = [t install:[cmd isEqual:@"install"] ? GMPlanInstall : GMPlanUninstall];
        } else if ([cmd isEqual:@"upgrade"]) {
            [t.engine waitIdle:24 * 3600];
            r = [t upgrade];
        } else {
            usage();
        }
        [t.engine stop];
        return r;
    }
}
