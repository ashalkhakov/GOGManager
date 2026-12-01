// This is free and unencumbered software released into the public domain.

#import "GMScan.h"
#import "GMBase.h"
#import "GMFolder.h"

static NSDictionary<NSString *, GMEntry *> *GMByFoldedName(NSArray<GMEntry *> *entries, BOOL files)
{
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    for (GMEntry *e in entries) {
        if (e.isDirectory == !files) m[GMFold(e.name)] = e;
    }
    return m;
}

static NSDate *GMDate(int64_t ms)
{
    return [NSDate dateWithTimeIntervalSince1970:ms / 1000.0];
}

@implementation GMScan

+ (void)clearFile:(GMGameFile *)f
{
    f.localStatus = GMFileUnknown;
    f.localSize = -1;
    f.localModified = nil;
    f.localFolder = nil;
    f.localSparse = NO;
    f.localElsewhere = NO;
    f.localListedElsewhere = NO;
    f.partialIsDownload = NO;
    f.partialHasState = NO;
    f.partialValid = NO;
    f.partialChunks = 0;
    f.partialDone = 0;
    f.partialStarted = 0;
    f.partialVolume = 0;
    f.partialIndex = 0;
}

/* Installer-looking files of a folder of the game that GOG doesn't list
   for it: old, or listed by another game. dir names one of the game's
   other folders, else nil. */
+ (void)scanOld:(GMGame *)game entries:(NSArray<GMEntry *> *)entries dir:(NSString *)dir known:(NSSet *)known
          index:(NSDictionary<NSString *, NSArray<GMGameFile *> *> *)index context:(NSManagedObjectContext *)context
{
    for (GMEntry *f in entries) {
        if (f.isDirectory || [known containsObject:GMFold(f.name)] || !GMInstallerLike(f.name)) continue;
        GMOldFile *o = [NSEntityDescription insertNewObjectForEntityForName:@"OldFile" inManagedObjectContext:context];
        o.game = game;
        o.name = f.name;
        o.folder = dir;
        o.size = f.size;
        o.modified = GMDate(f.mtime);
        o.sparse = f.sparse;
        // Any product of any game listing the name makes it current
        // somewhere, perhaps at another size: never old. The same size is
        // preferred, then a known size, then a name alone.
        GMGame *lister = nil;
        BOOL same = NO, sizeKnown = NO;
        for (GMGameFile *lf in index[GMFold(f.name)]) {
            BOOL k = lf.bytes >= 0, s = k && lf.bytes == f.size;
            if (!lister || (!same && s) || (!sizeKnown && k)) {
                lister = lf.game;
                same = s;
                sizeKnown = k;
            }
        }
        o.place = lister ? GMOldElsewhere : GMOldUnlisted;
        o.listerID = lister.gogID;
        o.sameSize = same;
        o.sizeKnown = sizeKnown;
    }
}

+ (BOOL)scanFolder:(GMLibraryFolder *)folder library:(GMLibrary *)library
{
    NSManagedObjectContext *context = library.context;
    NSString *root = folder.root;
    NSArray<GMGame *> *games = library.games;
    NSDictionary<NSString *, NSArray<GMGameFile *> *> *index = library.nameIndex;
    NSMutableDictionary<NSString *, GMGame *> *bySlug = [NSMutableDictionary dictionary];
    for (GMGame *g in games) bySlug[GMFold(g.slug)] = g;

    for (GMStrayFolder *s in [folder.strays copy]) [context deleteObject:s];
    for (GMGame *g in games) {
        for (GMOldFile *o in [g.oldFiles copy]) [context deleteObject:o];
    }

    NSArray<GMEntry *> *list = GMList(root);
    BOOL isDir = NO;
    folder.listed = list || ([[NSFileManager defaultManager] fileExistsAtPath:root isDirectory:&isDir] && isDir);
    folder.scannedAt = [NSDate date];
    NSDictionary<NSString *, GMEntry *> *folders = GMByFoldedName(list, NO);

    // Each existing alias folder, by game; and every alias folder
    NSMutableDictionary<NSNumber *, NSMutableArray<GMEntry *> *> *aliased = [NSMutableDictionary dictionary];
    NSMutableSet *isAlias = [NSMutableSet set];
    for (GMAlias *al in folder.aliases) {
        GMGame *g = al.game;
        GMEntry *e = GMSafeName(al.folder) ? folders[GMFold(al.folder)] : nil;
        GMGame *owner = e ? bySlug[GMFold(e.name)] : nil;
        if (!g || !e || e.isLink || (owner && owner != g)) continue;  // a game no longer listed, a folder gone, a link, or another game's own folder
        [isAlias addObject:GMFold(e.name)];
        if (!GMEqualFold(e.name, g.slug)) {
            NSMutableArray *a = aliased[@(g.gogID)] ?: (aliased[@(g.gogID)] = [NSMutableArray array]);
            [a addObject:e];
        }
    }

    for (GMGame *g in games) {
        @autoreleasepool {
            NSArray<GMEntry *> *al = aliased[@(g.gogID)] ?: @[];
            GMEntry *fe = GMSafeName(g.slug) ? folders[GMFold(g.slug)] : nil;
            if (fe.isLink) fe = nil;
            // The write target: the slug folder, else its first alias
            GMEntry *pe = fe ?: al.firstObject;
            NSString *dir = [root stringByAppendingPathComponent:pe ? pe.name : g.slug];
            g.folderExists = pe != nil;
            g.folderAliased = !fe && al.count;
            g.folderGuessed = NO;
            g.folderName = pe.name;
            NSMutableArray *others = [NSMutableArray array];
            for (NSUInteger k = fe ? 0 : 1; k < al.count; k++) [others addObject:al[k].name];
            g.otherFolders = others.count ? [others componentsJoinedByString:@"\n"] : nil;

            NSArray<GMEntry *> *entries = pe ? GMList(dir) : nil;
            NSDictionary *local = GMByFoldedName(entries, YES);
            NSString *tempdir = [[dir stringByAppendingPathComponent:@"!Temp"] stringByAppendingPathComponent:g.slug];
            NSDictionary *parts = pe && GMSafeName(g.slug) ? GMByFoldedName(GMList(tempdir), YES) : @{};
            // Its other folders, files only: the first holding a name wins
            NSMutableArray<NSArray<GMEntry *> *> *otherEntries = [NSMutableArray array];
            NSMutableDictionary<NSString *, GMEntry *> *otherLocal = [NSMutableDictionary dictionary];
            NSMutableDictionary<NSString *, NSString *> *otherDir = [NSMutableDictionary dictionary];
            for (NSString *o in others) {
                NSArray *oe = GMList([root stringByAppendingPathComponent:o]) ?: @[];
                [otherEntries addObject:oe];
                for (GMEntry *f in oe) {
                    NSString *key = GMFold(f.name);
                    if (!f.isDirectory && !otherLocal[key]) {
                        otherLocal[key] = f;
                        otherDir[key] = o;
                    }
                }
            }

            NSArray<GMGameFile *> *files = g.orderedFiles;
            NSMutableSet *known = [NSMutableSet set];
            BOOL allNamed = YES;
            for (GMGameFile *d in files) {
                if (d.resolved) {
                    [known addObject:GMFold(d.filename)];
                } else {
                    allNamed = NO;
                }
            }
            g.allNamed = allNamed;

            for (GMGameFile *d in files) {
                [self clearFile:d];
                if (!d.resolved) continue;
                NSString *key = GMFold(d.filename);
                GMEntry *f = local[key];
                GMEntry *p = parts[key];
                GMEntry *q = parts[GMFold([d.filename stringByAppendingString:@".download"])];
                GMEntry *qs = parts[GMFold([d.filename stringByAppendingString:@".state"])];
                if (!f && !p && !q) {
                    // Present in one of its other folders, perhaps
                    f = otherLocal[key];
                    if (f) {
                        d.localElsewhere = YES;
                        d.localFolder = otherDir[key];
                    }
                } else if (f) {
                    d.localFolder = g.folderName;
                }
                if (f) {
                    d.localSize = f.size;
                    d.localModified = GMDate(f.mtime);
                    d.localSparse = f.sparse;
                }
                if (f && d.bytes < 0) {
                    d.localStatus = GMFileUnknown;
                } else if (f && f.size == d.bytes) {
                    d.localStatus = GMFileOK;
                } else if (f) {
                    d.localStatus = GMFileSize;
                    // A name shared with another product, at the size that one
                    // lists, is that file: never a reissue
                    for (GMGameFile *o in index[key]) {
                        if (o != d && o.bytes == f.size && (o.game != d.game || o.product != d.product)) {
                            d.localListedElsewhere = YES;
                            break;
                        }
                    }
                } else if (q || p) {
                    d.localStatus = GMFilePartial;
                    d.partialIsDownload = q != nil;
                    GMFileID fid = GMFileIDOf([tempdir stringByAppendingPathComponent:q ? q.name : p.name]);
                    d.partialVolume = (int64_t)fid.volume;
                    d.partialIndex = (int64_t)fid.index;
                    if (q) {
                        NSData *state = qs ? [NSData dataWithContentsOfFile:[tempdir stringByAppendingPathComponent:qs.name]] : nil;
                        GMPartial pt = GMPartialOf(state.length <= 1 << 20 ? state : nil, q.size);
                        d.localSize = q.size;
                        d.partialHasState = pt.hasState;
                        d.partialValid = pt.valid;
                        d.partialChunks = pt.chunks;
                        d.partialDone = pt.done;
                        d.partialStarted = pt.started;
                    }
                } else {
                    d.localStatus = GMFileMissing;
                }
            }

            // Local installer-looking files GOG no longer lists, in every
            // folder of the game
            [self scanOld:g entries:entries ?: @[] dir:nil known:known index:index context:context];
            for (NSUInteger k = 0; k < others.count; k++) {
                [self scanOld:g entries:otherEntries[k] dir:others[k] known:known index:index context:context];
            }

            // Archived sets, moved into old/<date>/ by a reissue
            NSString *olddir = [dir stringByAppendingPathComponent:@"old"];
            for (GMEntry *de in pe ? GMList(olddir) : nil) {
                if (!de.isDirectory || de.isLink || !GMOldDate(de.name)) continue;
                NSString *sub = [@"old/" stringByAppendingString:de.name];
                for (GMEntry *f in GMList([olddir stringByAppendingPathComponent:de.name])) {
                    if (f.isDirectory || f.isLink) continue;
                    GMOldFile *o = [NSEntityDescription insertNewObjectForEntityForName:@"OldFile" inManagedObjectContext:context];
                    o.game = g;
                    o.name = f.name;
                    o.sub = sub;
                    o.size = f.size;
                    o.modified = GMDate(f.mtime);
                    o.sparse = f.sparse;
                    o.place = GMOldArchived;
                }
            }
        }
    }

    // Folders matching no game, and the game their files suggest: no new
    // folder is made for that game until the guess is confirmed
    for (GMEntry *e in list) {
        NSString *key = GMFold(e.name);
        if (!e.isDirectory || bySlug[key] || [isAlias containsObject:key]) continue;
        GMStrayFolder *s = [NSEntityDescription insertNewObjectForEntityForName:@"StrayFolder" inManagedObjectContext:context];
        s.name = e.name;
        s.library = folder;
        if (e.isLink || !GMSafeName(e.name)) continue;
        GMGame *guess = [self guessFolder:[root stringByAppendingPathComponent:e.name] index:index];
        if (guess) {
            s.guessedGameID = guess.gogID;
            guess.folderGuessed = YES;
        }
    }
    return folder.listed;
}

/* The one game a folder's files name, if only one: by the names GOG
   lists, ignoring names more than one game lists. */
+ (GMGame *)guessFolder:(NSString *)dir index:(NSDictionary<NSString *, NSArray<GMGameFile *> *> *)index
{
    GMGame *r = nil;
    for (GMEntry *f in GMList(dir)) {
        if (f.isDirectory) continue;
        NSArray<GMGameFile *> *hits = index[GMFold(f.name)];
        GMGame *game = nil;
        BOOL one = hits.count > 0;
        for (GMGameFile *h in hits) {
            one &= !game || h.game == game;
            game = h.game;
        }
        if (!one) continue;  // unknown, or shared between games
        if (r && r != game) return nil;  // names of two games: no guess
        r = game;
    }
    return r;
}

+ (NSString *)relativePathOf:(GMGameFile *)f
{
    GMGame *g = f.game;
    NSString *dir = f.localFolder.length ? f.localFolder : g.folderName.length ? g.folderName : g.slug;
    return [NSString stringWithFormat:@"%@/%@", dir, f.filename];
}

+ (NSArray<GMGame *> *)suggestionsForFolder:(NSString *)folder library:(GMLibrary *)library max:(NSUInteger)max
{
    NSString *name = GMSquash(folder);
    NSMutableArray<NSArray *> *scored = [NSMutableArray array];
    for (GMGame *g in library.games) {
        if (g.folderExists) continue;
        int score = MAX(GMLikeness(name, GMSquash(g.slug)), GMLikeness(name, GMSquash(g.title)));
        if (score >= 50) [scored addObject:@[ @(score), g ]];
    }
    GMSortStable(scored, ^NSComparisonResult(NSArray *a, NSArray *b) {
        return [b[0] compare:a[0]];
    });
    NSMutableArray *r = [NSMutableArray array];
    for (NSArray *s in scored) {
        if (r.count == max) break;
        [r addObject:s[1]];
    }
    return r;
}

@end
