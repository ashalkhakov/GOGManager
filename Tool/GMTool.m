// gogmanager: GOGManager's command line, magog's commands over a store
// of its own (no server): the engine (Core/GMEngine.h) run in this
// process, its report on standard error, results on standard output.
//
// This is free and unencumbered software released into the public domain.

#import "GMEngine.h"
#import "GMScan.h"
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
          "  version              print the version\n"
          "options:\n"
          "  -f                   ignore what is known (sync)\n"
          "  --names              also name every file the filter leaves out (sync)\n"
          "  -o OS,...            only windows, mac, linux (saved as the settings)\n"
          "  -l LANG,...          only these languages (saved; default English)\n"
          "  -x                   skip extras (saved)\n"
          "  -v                   every file, not only differences (scan)\n"
          "  --yes                confirm allow, adopt, recycle, delete or reorganize\n"
          "  --only-copy          recycle an old installer that is the only one left\n"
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

/* Where its data goes, by default: as each system keeps an app's. */
static NSString *defaultDataFolder(void)
{
#if defined(__APPLE__)
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/GOGManager"];
#elif defined(_WIN32)
    NSString *local = [NSProcessInfo processInfo].environment[@"LOCALAPPDATA"];
    return local.length ? [local stringByAppendingPathComponent:@"GOGManager"] : nil;
#else
    NSString *xdg = [NSProcessInfo processInfo].environment[@"XDG_DATA_HOME"];
    return xdg.length ? [xdg stringByAppendingPathComponent:@"gogmanager"] : [NSHomeDirectory() stringByAppendingPathComponent:@".local/share/gogmanager"];
#endif
}

@interface GMOptions : NSObject
@property (nonatomic, strong) NSMutableArray<NSString *> *args;
@property (nonatomic, copy) NSString *oses, *langs, *dataFolder;
@property (nonatomic) BOOL force, names, noExtras, verbose, yes, off, undo, onlyCopy;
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
        } else if (([a isEqual:@"-o"] || [a isEqual:@"-l"] || [a isEqual:@"--datadir"]) && next) {
            if ([a isEqual:@"-o"]) o.oses = next;
            if ([a isEqual:@"-l"]) o.langs = next;
            if ([a isEqual:@"--datadir"]) o.dataFolder = next;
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
    return [_context executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Library"] error:NULL].firstObject;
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
        NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"Activity"];
        r.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"startedAt" ascending:NO] ];
        r.fetchLimit = 1;
        GMActivity *a = [self->_context executeFetchRequest:r error:NULL].firstObject;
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
        GMLibraryFolder *f = [self folder];
        if (!f) f = [NSEntityDescription insertNewObjectForEntityForName:@"Library" inManagedObjectContext:self->_context];
        if (![f.root isEqual:root]) {
            f.root = root;
            f.writable = NO;
            f.rootVolume = f.rootIndex = -1;
        }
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
            for (GMQueueItem *it in [self->_context executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"QueueItem"] error:NULL]) {
                if (it.state == GMItemActive && it.bytesTotal > 0) {
                    fprintf(stderr, "  %s: %s of %s\n", it.title.UTF8String, GMHumanBytes(it.bytesDone).UTF8String, GMHumanBytes(it.bytesTotal).UTF8String);
                }
            }
        }];
    }
    [self store:^{
        for (NSManagedObject *o in self->_context.registeredObjects.allObjects) [self->_context refreshObject:o mergeChanges:NO];
        for (GMQueueItem *it in [self->_context executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"QueueItem"] error:NULL]) {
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
            NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"QueueItem"];
            r.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"itemID" ascending:YES] ];
            for (GMQueueItem *it in [self->_context executeFetchRequest:r error:NULL]) {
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
            for (GMGameFile *f in g.orderedFiles) {
                if (f.localStatus == GMFileOK) [ids addObject:f.id];
            }
        }
    }];
    [_engine verifyFiles:ids];
    [_engine.queue waitIdle:24 * 3600];
    __block int bad = 0;
    [self store:^{
        NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"GameFile"];
        r.predicate = [NSPredicate predicateWithFormat:@"id IN %@", ids];
        for (GMGameFile *f in [self->_context executeFetchRequest:r error:NULL]) {
            [self->_context refreshObject:f mergeChanges:NO];
            BOOL same = f.md5 && GMEqualFold(f.verifiedMD5, f.md5);
            bad += f.md5 && !same;
            out([NSString stringWithFormat:@"%-24s %@/%@", (!f.md5 ? "GOG lists no MD5" : same ? "matches GOG's" : "differs from GOG's"),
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
        NSString *data = o.dataFolder ?: defaultDataFolder();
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
        BOOL quiet = takesRoot || [cmd isEqual:@"login"] || [cmd isEqual:@"logout"] || [cmd isEqual:@"get"];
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
        } else {
            usage();
        }
        [t.engine stop];
        return r;
    }
}
