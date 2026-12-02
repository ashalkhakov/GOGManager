// This is free and unencumbered software released into the public domain.

#import "GMRecycle.h"
#import "GMBase.h"
#import "GMScan.h"
#import "GMView.h"

NSString *GMRecycleStatusName(GMRecycleStatus s)
{
    switch (s) {
    case GMRecycleYes: return @"recycle";
    case GMRecycleDelete: return @"delete for good";
    case GMRecycleNoBin: return @"no bin on this volume: delete only";
    case GMRecycleSuspect: return @"sparse file (suspect): left alone";
    case GMRecycleConsent: return @"the only installer present for its system: needs consent";
    case GMRecycleMaybe: return @"Old? until every file is named (sync, naming every file)";
    case GMRecycleUnchecked: return @"could not check its game with GOG";
    case GMRecycleNotOld: return @"not an old installer GOGManager lists";
    }
    return @"?";
}

@implementation GMRecycleFile
@end

@implementation GMRecycle {
    GMStore *_store;
    GMGOG *_gog;
    NSString *_dataFolder;
}

- (instancetype)initWithStore:(GMStore *)store gog:(GMGOG *)gog dataFolder:(NSString *)dataFolder
{
    if ((self = [super init])) {
        _store = store;
        _gog = gog;
        _dataFolder = [dataFolder copy];
    }
    return self;
}

- (void)say:(NSString *)line
{
    if (_log) _log(line);
}

/* An old file's path from the root, as it is on disk. */
static NSString *GMOldPath(GMOldFile *o)
{
    NSString *dir = o.folder.length ? o.folder : o.game.folderName;
    return o.sub.length ? [NSString stringWithFormat:@"%@/%@/%@", dir, o.sub, o.name] : [NSString stringWithFormat:@"%@/%@", dir, o.name];
}

/* A path the user gave, from the root: '/' separated, the root stripped
   if it was given in full. */
static NSString *GMRelative(NSString *root, NSString *path)
{
    NSString *p = [path stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
    NSString *r = [root stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
    while ([r hasSuffix:@"/"]) r = [r substringToIndex:r.length - 1];
    if (r.length && p.length > r.length && [p characterAtIndex:r.length] == '/' && GMEqualFold([p substringToIndex:r.length], r)) {
        p = [p substringFromIndex:r.length + 1];
    }
    while ([p hasPrefix:@"/"]) p = [p substringFromIndex:1];
    return p;
}

- (NSArray<NSString *> *)oldPaths
{
    NSMutableArray *paths = [NSMutableArray array];
    NSManagedObjectContext *c = [_store newContext];
    [c performBlockAndWait:^{
        for (GMOldFile *o in [c executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"OldFile"] error:NULL]) {
            if (o.verdict != GMOldNotOld) [paths addObject:GMOldPath(o)];
        }
    }];
    return [paths sortedArrayUsingSelector:@selector(compare:)];
}

/* The old files by their paths as they are, and case-folded. */
static NSDictionary *GMOldFilesByPath(NSManagedObjectContext *c)
{
    NSMutableDictionary *exact = [NSMutableDictionary dictionary], *folded = [NSMutableDictionary dictionary];
    for (GMOldFile *o in [c executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"OldFile"] error:NULL]) {
        exact[GMOldPath(o)] = o;
        folded[GMFold(GMOldPath(o))] = o;
    }
    return @{ @"exact": exact, @"folded": folded };
}

/* A path's old file: its exact name first, then one differing only in
   case (a case-sensitive folder may hold both). */
static GMOldFile *GMOldFileAt(NSDictionary *byPath, NSString *rel)
{
    return byPath[@"exact"][rel] ?: byPath[@"folded"][GMFold(rel)];
}

- (NSArray<GMRecycleFile *> *)recyclePaths:(NSArray<NSString *> *)paths delete:(BOOL)del onlyCopy:(BOOL)onlyCopy run:(BOOL)run error:(NSString **)error
{
    NSManagedObjectContext *c = [_store newContext];
    __block NSString *root = nil;
    __block NSMutableSet<NSNumber *> *games = [NSMutableSet set];
    // The games the files are of, as the view has them now
    [c performBlockAndWait:^{
        GMLibraryFolder *f = [c executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Library"] error:NULL].firstObject;
        root = f.root;
        NSDictionary *byPath = GMOldFilesByPath(c);
        for (NSString *p in paths) {
            GMOldFile *o = GMOldFileAt(byPath, GMRelative(f.root ?: @"", p));
            if (o.game) [games addObject:@(o.game.gogID)];
        }
    }];
    if (!root.length) {
        if (error) *error = @"no installers folder";
        return nil;
    }

    // Checked with GOG again, then the folder scanned
    GMSync *sync = [[GMSync alloc] initWithGOG:_gog context:c];
    sync.onlyGames = games;
    __weak GMRecycle *weak = self;
    sync.log = ^(NSString *line) {
        [weak say:line];
    };
    if (games.count && [sync run] < 0) {
        if (error) *error = @"the library could not be checked with GOG";
        return nil;
    }
    NSMutableArray<GMRecycleFile *> *plan = [NSMutableArray array];
    __block GMSafeFS *fs = nil;
    [c performBlockAndWait:^{
        GMLibraryFolder *f = [c executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Library"] error:NULL].firstObject;
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:c];
        [GMScan scanFolder:f library:lib];
        [GMView computeForFolder:f library:lib settings:GMSettingsIn(c)];
        [c save:NULL];
        NSMutableArray *allow = nil;
        if (f.limited) {
            allow = [NSMutableArray array];
            for (NSString *a in [f.allow ?: @"" componentsSeparatedByString:@"\n"]) {
                if (a.length) [allow addObject:a];
            }
        }
        GMFileID rid = { (uint64_t)f.rootVolume, (uint64_t)f.rootIndex, f.rootVolume >= 0 && f.rootIndex >= 0 };
        fs = [[GMSafeFS alloc] initWithRoot:f.root rootID:rid writable:f.writable allow:allow dataFolder:self->_dataFolder];
        NSDictionary *byPath = GMOldFilesByPath(c);
        NSMutableSet *seen = [NSMutableSet set];
        for (NSString *p in paths) {
            NSString *rel = GMRelative(f.root, p);
            GMOldFile *o = GMOldFileAt(byPath, rel);
            NSString *key = o ? GMOldPath(o) : GMFold(rel);  // once each
            if ([seen containsObject:key]) continue;
            [seen addObject:key];
            GMRecycleFile *r = [[GMRecycleFile alloc] init];
            r.path = o ? GMOldPath(o) : rel;
            r.title = o.game.title;
            r.size = o.size;
            NSNumber *gid = o.game ? @(o.game.gogID) : nil;
            if (!o || o.verdict == GMOldNotOld) {
                r.status = GMRecycleNotOld;
            } else if (o.verdict == GMOldMaybe) {
                r.status = GMRecycleMaybe;
            } else if (![sync.checkedGames containsObject:gid]) {
                r.status = GMRecycleUnchecked;
                r.note = sync.uncheckedWhy[gid] ?: @"not in GOG's listing any more";
            } else if (o.sparse) {
                r.status = GMRecycleSuspect;
            } else if (o.verdict == GMOldOnlyCopy && !onlyCopy) {
                r.status = GMRecycleConsent;
            } else {
                r.status = del ? GMRecycleDelete : GMRecycleYes;
            }
            [plan addObject:r];
        }
    }];
    if (!run) return plan;

    for (GMRecycleFile *r in plan) {
        if (r.status != GMRecycleYes && r.status != GMRecycleDelete) continue;
        GMFileID want = GMFileIDOf([fs pathOf:r.path]);
        [fs confirm:r.path on:YES];
        if (r.status == GMRecycleYes) {
            GMTrashResult t = [fs trash:r.path want:want];
            r.done = t == GMTrashOK;
            if (t == GMTrashNoBin) r.status = GMRecycleNoBin;
        } else {
            r.done = [fs deleteFile:r.path want:want];
        }
        if (!r.done) r.error = fs.why ?: @"failed";
        [self say:[NSString stringWithFormat:@"%@ %@%@", r.done ? (r.status == GMRecycleDelete ? @"deleted" : @"recycled") : @"kept", r.path,
                                             r.done ? @"" : [@": " stringByAppendingString:r.error]]];
    }
    // The folder as it is now
    [c performBlockAndWait:^{
        GMLibraryFolder *f = [c executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Library"] error:NULL].firstObject;
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:c];
        [GMScan scanFolder:f library:lib];
        [GMView computeForFolder:f library:lib settings:GMSettingsIn(c)];
        [c save:NULL];
    }];
    return plan;
}

@end
