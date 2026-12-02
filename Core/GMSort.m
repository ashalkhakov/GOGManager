// This is free and unencumbered software released into the public domain.

#import "GMSort.h"
#import "GMBase.h"
#import "GMLibrary.h"
#import "GMSafeFS.h"
#import "GMScan.h"
#import "GMSync.h"
#import "GMView.h"
#include <errno.h>
#include <string.h>

NSString *GMSortStatusName(GMSortStatus s)
{
    switch (s) {
    case GMSortListed: return @"listed";
    case GMSortWithFolder: return @"with its folder";
    case GMSortShared: return @"more than one game's";
    case GMSortUnknown: return @"no game's";
    case GMSortTaken: return @"already in the game's folder";
    case GMSortSkipped: return @"left alone";
    }
    return @"";
}

static NSString *GMErrnoText(int e)
{
    return e ? [NSString stringWithUTF8String:strerror(e)] : @"it failed";
}

@implementation GMSortFile
- (BOOL)moves
{
    return _status == GMSortListed || _status == GMSortWithFolder;
}
@end

@implementation GMSort {
    GMStore *_store;
    NSString *_dataFolder;
}

- (instancetype)initWithStore:(GMStore *)store dataFolder:(NSString *)dataFolder
{
    if ((self = [super init])) {
        _store = store;
        _dataFolder = [dataFolder copy];
    }
    return self;
}

- (void)say:(NSString *)line
{
    if (_log) _log(line);
}

/* Never moved: a link, a hidden file, a partial download. */
static BOOL GMLeftAlone(GMEntry *e)
{
    NSString *lower = e.name.lowercaseString;
    return e.isLink || [e.name hasPrefix:@"."] || !GMSafeName(e.name) || GMOwnTemp(e.name) || [lower hasSuffix:@".download"] ||
           [lower hasSuffix:@".state"];
}

- (NSArray<GMSortFile *> *)sortRun:(BOOL)run error:(NSString **)error
{
    NSManagedObjectContext *c = [_store newContext];
    __block NSString *why = nil;
    NSMutableArray<GMSortFile *> *plan = [NSMutableArray array];
    [c performBlockAndWait:^{
        GMLibraryFolder *f = [c executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Library"] error:NULL].firstObject;
        if (!f.root.length) {
            why = @"there is no installers folder";
            return;
        }
        GMLibrary *lib = [[GMLibrary alloc] initWithContext:c];
        [GMScan scanFolder:f library:lib];
        GMFileID rid = { (uint64_t)f.rootVolume, (uint64_t)f.rootIndex, f.rootVolume >= 0 && f.rootIndex >= 0 };
        NSMutableArray *allow = nil;
        if (f.limited) {
            allow = [NSMutableArray array];
            for (NSString *a in [f.allow ?: @"" componentsSeparatedByString:@"\n"]) {
                if (a.length) [allow addObject:a];
            }
        }
        GMSafeFS *fs = [[GMSafeFS alloc] initWithRoot:f.root rootID:rid writable:f.writable allow:allow dataFolder:self->_dataFolder];
        if (run && !fs.writable) {
            why = fs.readOnlyReason ?: @"changes are not allowed in the folder (Preferences → Allow GOGManager to change this folder)";
            return;
        }

        // The games each name is listed by; the games' slug folders
        NSMutableDictionary<NSString *, NSMutableSet<GMGame *> *> *byName = [NSMutableDictionary dictionary];
        NSMutableSet<NSString *> *slugs = [NSMutableSet set];
        for (GMGame *g in lib.games) {
            if (GMSafeName(g.slug ?: @"")) [slugs addObject:GMFold(g.slug)];
        }
        [[lib nameIndex] enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSArray<GMGameFile *> *files, BOOL *stop) {
            for (GMGameFile *gf in files) {
                GMGame *g = gf.game;
                if (!g || !GMSafeName(g.slug ?: @"")) continue;
                NSMutableSet *n = byName[key] ?: (byName[key] = [NSMutableSet set]);
                [n addObject:g];
            }
        }];

        // The games each spelling of a title or slug is (letters and digits)
        NSMutableDictionary<NSString *, NSMutableSet<GMGame *> *> *bySpelling = [NSMutableDictionary dictionary];
        for (GMGame *g in lib.games) {
            if (!GMSafeName(g.slug ?: @"")) continue;
            for (NSString *name in @[ g.title ?: @"", g.slug ]) {
                NSString *key = GMSquash(name);
                if (key.length < 3) continue;
                NSMutableSet *set = bySpelling[key] ?: (bySpelling[key] = [NSMutableSet set]);
                [set addObject:g];
            }
        }

        // The files: loose at the top, and in the top's other folders
        NSArray *(^sorted)(NSArray<GMEntry *> *) = ^NSArray *(NSArray<GMEntry *> *l) {
            return [l sortedArrayUsingComparator:^NSComparisonResult(GMEntry *a, GMEntry *b) {
                return [a.name compare:b.name];
            }];
        };
        NSMutableArray<NSArray *> *groups = [NSMutableArray array];  // [folder or "", entries]
        NSMutableArray *loose = [NSMutableArray array];
        for (GMEntry *e in sorted(GMList(f.root) ?: @[])) {
            if (!e.isDirectory) {
                [loose addObject:e];
            } else if (!e.isLink && ![e.name hasPrefix:@"."] && GMSafeName(e.name) && ![slugs containsObject:GMFold(e.name)] &&
                       !GMEqualFold(e.name, @"!Temp") && ![e.name isEqual:@"old"]) {
                [groups addObject:@[ e.name, sorted(GMList([f.root stringByAppendingPathComponent:e.name]) ?: @[]) ]];
            }
        }
        [groups insertObject:@[ @"", loose ] atIndex:0];

        NSMutableDictionary<NSString *, NSMutableSet *> *going = [NSMutableDictionary dictionary];  // slug -> names planned into it
        NSMutableArray<NSString *> *emptied = [NSMutableArray array];                              // folders all of whose entries move
        for (NSArray *group in groups) {
            NSString *folder = group[0];
            NSArray<GMEntry *> *entries = group[1];
            // The folder's game: the one its listed files all are (a name
            // more than one game lists counting only when one of them is
            // the rest's); none listed, the one its name spells
            NSMutableSet<GMGame *> *folderGames = [NSMutableSet set];
            for (GMEntry *e in entries) {
                NSSet *gs = !e.isDirectory && !GMLeftAlone(e) ? byName[GMFold(e.name)] : nil;
                if (gs.count == 1) [folderGames unionSet:gs];
            }
            if (folder.length && !folderGames.count) [folderGames unionSet:bySpelling[GMSquash(folder)] ?: [NSSet set]];
            GMGame *folderGame = folder.length && folderGames.count == 1 ? folderGames.anyObject : nil;
            BOOL allMove = folder.length > 0;
            for (GMEntry *e in entries) {
                GMSortFile *r = [[GMSortFile alloc] init];
                r.path = folder.length ? [folder stringByAppendingPathComponent:e.name] : e.name;
                r.size = e.size;
                [plan addObject:r];
                if (GMLeftAlone(e) || (e.isDirectory && !folderGame)) {
                    r.status = GMSortSkipped;
                    allMove = NO;
                    continue;
                }
                NSSet<GMGame *> *games = e.isDirectory ? nil : byName[GMFold(e.name)];
                GMGame *g = nil;
                if (games.count == 1) {
                    g = games.anyObject;
                    r.status = GMSortListed;
                } else if (folderGame && (!games.count || [games containsObject:folderGame])) {
                    // Yours (a folder of tools too), or a name its game shares
                    g = folderGame;
                    r.status = GMSortWithFolder;
                } else {
                    r.status = games.count ? GMSortShared : GMSortUnknown;
                    allMove = NO;
                    continue;
                }
                r.folder = g.slug;
                r.title = g.title;
                NSMutableSet *names = going[GMFold(g.slug)] ?: (going[GMFold(g.slug)] = [NSMutableSet set]);
                if (GMStat([f.root stringByAppendingPathComponent:[g.slug stringByAppendingPathComponent:e.name]]) ||
                    [names containsObject:GMFold(e.name)]) {
                    r.status = GMSortTaken;
                    allMove = NO;
                    continue;
                }
                [names addObject:GMFold(e.name)];
            }
            if (allMove) [emptied addObject:folder];
        }

        if (run) {
            NSUInteger moved = 0, failed = 0;
            for (GMSortFile *r in plan) {
                if (!r.moves) continue;
                BOOL isDir = NO;
                NSString *dir = [f.root stringByAppendingPathComponent:r.folder];
                if (![[NSFileManager defaultManager] fileExistsAtPath:dir isDirectory:&isDir]) {
                    [fs allowNewFolder:r.folder];
                    if (![fs mkdir:r.folder]) {
                        r.error = [@"its game's folder could not be made: " stringByAppendingString:fs.why ?: GMErrnoText(errno)];
                        failed++;
                        [self say:[NSString stringWithFormat:@"%@: %@", r.path, r.error]];
                        continue;
                    }
                } else if (!isDir) {
                    r.error = [r.folder stringByAppendingString:@" is a file"];
                    failed++;
                    [self say:[NSString stringWithFormat:@"%@: %@", r.path, r.error]];
                    continue;
                }
                GMFileID id_ = GMFileIDOf([f.root stringByAppendingPathComponent:r.path]);
                if ([fs sort:r.path to:[r.folder stringByAppendingPathComponent:r.path.lastPathComponent] want:id_]) {
                    r.done = YES;
                    moved++;
                } else {
                    r.error = fs.why ?: GMErrnoText(errno);
                    failed++;
                    [self say:[NSString stringWithFormat:@"%@: %@", r.path, r.error]];
                }
            }
            // The folders the moves emptied
            for (NSString *folder in emptied) {
                [fs rememberCreated:folder];
                [fs rmdir:folder];
            }
            [self say:[NSString stringWithFormat:@"moved %lu file%@ into game folders%@", (unsigned long)moved, moved == 1 ? @"" : @"s",
                                                 failed ? [NSString stringWithFormat:@", %lu failed", (unsigned long)failed] : @""]];
            [GMScan scanFolder:f library:lib];
            [GMView computeForFolder:f library:lib settings:[GMSettings inContext:c]];
            [c save:NULL];
        }
    }];
    if (why) {
        if (error) *error = why;
        return nil;
    }
    NSUInteger moves = 0, stays = 0;
    for (GMSortFile *r in plan) {
        if (r.moves && !r.error) {
            moves++;
        } else if (!r.moves) {
            stays++;
            [self say:[NSString stringWithFormat:@"%@ stays: %@", r.path, GMSortStatusName(r.status)]];
        }
    }
    if (!run) [self say:[NSString stringWithFormat:@"%lu file%@ to move into game folders, %lu to leave", (unsigned long)moves, moves == 1 ? @"" : @"s", (unsigned long)stays]];
    return plan;
}

@end
