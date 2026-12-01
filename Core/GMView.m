// This is free and unencumbered software released into the public domain.

#import "GMView.h"
#import "GMBase.h"
#import "GMLanguages.h"
#import "GMScan.h"
#import "GMFinalize.h"

NSString *GMCategoryName(GMCategory c)
{
    static NSString *names[] = { @"", @"OK", @"Unverified", @"Reissue", @"New version", @"New", @"In Galaxy", @"Unresolved",
                                 @"Suspect", @"Partial", @"Ignored", @"Listed elsewhere", @"Another build" };
    return c >= 0 && c < GMCategoryCount ? names[c] : @"";
}

NSString *GMViewName(GMViewKind v)
{
    static NSString *names[] = { @"Updates", @"Missing", @"Downloaded", @"All", @"Old" };
    return v >= 0 && v < GMViewCount ? names[v] : @"";
}

NSString *GMOldVerdictName(GMOldVerdict v)
{
    static NSString *names[] = { @"Superseded", @"Only copy", @"Old?", @"Replaced", @"" };
    return v >= 0 && v <= GMOldNotOld ? names[v] : @"";
}

int GMCategoryRank(GMCategory c)
{
    static const int rank[] = { 0, 2, 6, 9, 7, 5, 4, 3, 10, 8, 1, 2, 3 };
    return c >= 0 && c < GMCategoryCount ? rank[c] : 0;
}

BOOL GMCategoryFetchable(GMCategory c)
{
    return c == GMCategoryReissue || c == GMCategoryNewVersion || c == GMCategoryNew || c == GMCategoryPartial;
}

BOOL GMCategoryUpdating(GMCategory c)
{
    return c == GMCategoryReissue || c == GMCategoryNewVersion || c == GMCategoryUnverified || c == GMCategoryPartial;
}

NSString *GMIgnoreKeyOfGame(GMGame *g)
{
    return [NSString stringWithFormat:@"g:%lld", (long long)g.gogID];
}

NSString *GMIgnoreKeyOfSet(GMFileSet *s)
{
    return [NSString stringWithFormat:@"%lld:%@", (long long)s.game.gogID, s.key];
}

NSString *GMIgnoreKeyOfFile(GMGameFile *f)
{
    return [NSString stringWithFormat:@"%lld:%@", (long long)f.game.gogID, GMFold(f.filename ?: @"")];
}

@implementation GMActionSum
@end

/* The operating system an installer's name suggests, for old files. */
static NSString *GMOSOfFilename(NSString *name)
{
    if (GMHasSuffixFold(name, @".exe") || GMHasSuffixFold(name, @".bin")) return @"windows";
    if (GMHasSuffixFold(name, @".pkg") || GMHasSuffixFold(name, @".dmg")) return @"mac";
    if (GMHasSuffixFold(name, @".sh") || GMHasSuffixFold(name, @".deb")) return @"linux";
    return @"other";
}

static BOOL GMMemberFold(NSArray<NSString *> *set, NSString *s)
{
    for (NSString *m in set) {
        if (GMEqualFold(m, s)) return YES;
    }
    return NO;
}

static BOOL GMPresent(GMGameFile *f)
{
    return f.localStatus == GMFileOK || f.localStatus == GMFileSize || f.localStatus == GMFilePartial;
}

@implementation GMView

/* A file passes the filter's kinds and OS, and an extra its audio
   formats. Languages are per game. */
+ (BOOL)kindWanted:(GMGameFile *)f settings:(GMSettings *)s
{
    if (f.kind == GMKindExtra) {
        GMAudio audio = GMAudioFormats(f.name) | GMAudioFormats(f.filename ?: @"");
        return s.extras && (!audio || ((audio & GMAudioMP3) && s.mp3) || ((audio & GMAudioFLAC) && s.flac) ||
                            ((audio & GMAudioWAV) && s.wav) || ((audio & GMAudioOGG) && s.ogg));
    }
    if (f.kind == GMKindPatch && !s.patches) return NO;
    if (f.kind == GMKindInstaller && !(f.isDLC ? s.dlc : s.installers)) return NO;
    return ([f.os isEqual:@"windows"] && s.osWindows) || ([f.os isEqual:@"mac"] && s.osMac) || ([f.os isEqual:@"linux"] && s.osLinux);
}

/* The language a game's files are wanted in when none of them is in the
   filter's: its first, in listing order; nil if the filter matches one of
   its languages, or takes them all. */
+ (NSString *)fallbackOf:(NSArray<GMGameFile *> *)files langs:(NSArray<NSString *> *)langs
{
    if (!langs.count) return nil;
    NSString *first = nil;
    for (GMGameFile *f in files) {
        if (f.kind == GMKindExtra || !f.language.length) continue;
        if (GMMemberFold(langs, f.language)) return nil;
        if (!first) first = f.language;
    }
    return first;
}

+ (BOOL)langWanted:(GMGameFile *)f langs:(NSArray<NSString *> *)langs fallback:(NSString *)fallback
{
    if (!langs.count) return YES;
    if (f.kind == GMKindExtra) {
        // An extra passes when its name gives no language, or one of the
        // filter's (or the game's fallback)
        NSArray *el = GMExtraLanguages(f.name);
        for (NSString *l in el) {
            if (fallback) {
                if ([l isEqual:GMLanguageBase(GMLanguageInEnglish(fallback))]) return YES;
                continue;
            }
            for (NSString *k in langs) {
                if ([l isEqual:GMLanguageBase(GMLanguageInEnglish(k))]) return YES;
            }
        }
        return !el.count;
    }
    if (!f.language.length) return YES;
    return fallback ? [f.language isEqual:fallback] : GMMemberFold(langs, f.language);
}

+ (GMCategory)baseCategoryOf:(GMGameFile *)f
{
    if (!f.resolved || f.nameOnly || f.localStatus == GMFileUnknown) return GMCategoryUnresolved;
    if (f.localSparse) return GMCategorySuspect;
    switch ((GMFileStatus)f.localStatus) {
    case GMFileOK: return GMCategoryOK;
    case GMFileSize: return f.localListedElsewhere ? GMCategoryListed : f.localElsewhere ? GMCategoryElsewhere : GMCategoryReissue;
    case GMFilePartial: return GMCategoryGalaxy;
    case GMFileMissing: return GMCategoryNew;
    default: return GMCategoryUnresolved;
    }
}

+ (void)computeForFolder:(GMLibraryFolder *)folder library:(GMLibrary *)library settings:(GMSettings *)s
{
    NSManagedObjectContext *ctx = library.context;
    NSMutableSet *ignore = [NSMutableSet set];
    for (GMIgnore *i in [ctx executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Ignore"] error:NULL]) [ignore addObject:i.key];
    NSMutableArray *langs = [NSMutableArray array];
    for (NSString *l in [s.languages componentsSeparatedByString:@","]) {
        if (GMTrim(l).length) [langs addObject:GMTrim(l)];
    }
    BOOL named = library.named;
    int counts[GMViewCount] = { 0 };
    NSMutableArray *sup = [NSMutableArray array], *only = [NSMutableArray array], *maybe = [NSMutableArray array];
    NSUInteger archived = 0;

    for (GMGame *g in library.games) {
        @autoreleasepool {
            NSArray<GMGameFile *> *files = g.orderedFiles;
            NSArray<GMFileSet *> *sets = g.orderedSets;
            BOOL shown = !g.hidden || s.showHidden;
            NSString *fallback = [self fallbackOf:files langs:langs];
            BOOL gameIgnored = [ignore containsObject:GMIgnoreKeyOfGame(g)];
            g.ignored = gameIgnored;

            // Wanted files, and their categories before sets are considered
            for (GMGameFile *f in files) {
                f.wanted = shown && [self kindWanted:f settings:s] && [self langWanted:f langs:langs fallback:fallback];
                f.ignored = gameIgnored || [ignore containsObject:GMIgnoreKeyOfSet(f.set)] || (f.resolved && [ignore containsObject:GMIgnoreKeyOfFile(f)]);
                if (!f.wanted) {
                    f.category = GMCategoryNone;
                    continue;
                }
                GMCategory c = [self baseCategoryOf:f];
                if (f.ignored) {
                    c = GMCategoryIgnored;
                } else if (c == GMCategoryGalaxy) {
                    // A partial an unfinished queue item recorded as its own
                    GMFileID partial = { (uint64_t)f.partialVolume, (uint64_t)f.partialIndex, YES };
                    for (GMDownload *d in f.downloads) {
                        GMRecord *r = d.item.state != GMItemDone ? [GMRecord recordWithJSON:d.record] : nil;
                        if (r && (GMSameFileID(r.part, partial) || GMSameFileID(r.staged, partial))) c = GMCategoryPartial;
                    }
                } else if (c == GMCategoryOK && f.verifiedMD5 && f.md5 && f.verifiedSize == f.localSize &&
                           f.verifiedModified && f.localModified &&
                           GMSameMTime((int64_t)(f.verifiedModified.timeIntervalSince1970 * 1000), (int64_t)(f.localModified.timeIntervalSince1970 * 1000)) && !GMEqualFold(f.verifiedMD5, f.md5)) {
                    c = f.localElsewhere ? GMCategoryElsewhere : GMCategoryReissue;
                }
                f.category = c;
            }

            // Within sets: a reissued part makes its size-matching siblings
            // unverified, and a missing installer part beside present ones,
            // or beside older installers for its OS, is a new version
            int32_t updateSets = 0, newSets = 0;
            int64_t updateBytes = 0, newBytes = 0;
            for (GMFileSet *set in sets) {
                set.ignored = [ignore containsObject:GMIgnoreKeyOfSet(set)];
                NSArray<GMGameFile *> *members = set.orderedMembers;
                BOOL reissue = NO, local = NO;
                for (GMGameFile *f in members) {
                    reissue |= f.category == GMCategoryReissue;
                    local |= GMPresent(f);
                }
                // Old installers stand for the game's own product only, so a
                // missing DLC beside them is still New
                BOOL olderOS = NO;
                BOOL own = !members.firstObject.isDLC;
                for (GMOldFile *o in own ? g.oldFiles : nil) {
                    if (o.place == GMOldUnlisted && [GMOSOfFilename(o.name) isEqual:set.os]) olderOS = YES;
                }
                GMCategory worst = GMCategoryNone;
                int64_t bytes = 0;
                for (GMGameFile *f in members) {
                    GMCategory c = f.category;
                    if (c == GMCategoryOK && reissue) {
                        c = GMCategoryUnverified;
                    } else if (c == GMCategoryNew && set.kind == GMKindInstaller && (local || olderOS)) {
                        c = GMCategoryNewVersion;
                    }
                    f.category = c;
                    if (GMCategoryRank(c) > GMCategoryRank(worst)) worst = c;
                    if (GMCategoryFetchable(c) && f.bytes > 0) bytes += f.bytes;
                }
                set.category = worst;
                if (GMCategoryUpdating(worst)) {
                    updateSets++;
                    updateBytes += bytes;
                } else if (worst == GMCategoryNew) {
                    newSets++;
                    newBytes += bytes;
                }
            }

            // Per game: counts, the second line of an updated game, and the
            // views that list it
            int ncat[GMCategoryCount] = { 0 };
            BOOL hasLocal = NO;
            int64_t yours = 0;
            NSString *gogVersion = nil, *gogBuilt = nil;
            for (GMGameFile *f in files) {
                if (!f.wanted) continue;
                GMCategory c = f.category;
                ncat[c]++;
                hasLocal |= GMPresent(f);
                if (c == GMCategoryReissue || c == GMCategoryNewVersion) {
                    if (!gogVersion) {
                        gogVersion = f.version;
                        gogBuilt = f.built;
                    }
                    if (c == GMCategoryReissue) {
                        yours = MAX(yours, (int64_t)(f.localModified.timeIntervalSince1970 * 1000));
                    } else {
                        for (GMOldFile *o in g.oldFiles) {
                            if (o.place == GMOldUnlisted && [GMOSOfFilename(o.name) isEqual:f.os]) {
                                yours = MAX(yours, (int64_t)(o.modified.timeIntervalSince1970 * 1000));
                            }
                        }
                        for (GMGameFile *m in f.set.members) {
                            if (GMPresent(m)) yours = MAX(yours, (int64_t)(m.localModified.timeIntervalSince1970 * 1000));
                        }
                    }
                }
            }
            GMCategory worst = GMCategoryNone;
            for (int c = 1; c < GMCategoryCount; c++) {
                if (ncat[c] && GMCategoryRank(c) > GMCategoryRank(worst)) worst = c;
            }
            int oldCount = 0;
            for (GMOldFile *o in g.oldFiles) oldCount += o.place == GMOldUnlisted;
            g.category = worst;
            g.updateSets = updateSets;
            g.updateBytes = updateBytes;
            g.newSets = newSets;
            g.newBytes = newBytes;
            g.fetchBytes = updateBytes + newBytes;
            g.unresolvedCount = ncat[GMCategoryUnresolved];
            g.oldCount = oldCount;
            g.yoursAt = yours ? [NSDate dateWithTimeIntervalSince1970:yours / 1000.0] : nil;
            g.gogVersion = gogVersion;
            g.gogBuilt = gogBuilt;
            int16_t views = 0;
            if (shown && (s.showIgnored || !gameIgnored)) {
                BOOL update = ncat[GMCategoryReissue] || ncat[GMCategoryUnverified] || ncat[GMCategoryNewVersion] || ncat[GMCategoryGalaxy] ||
                              ncat[GMCategoryPartial];
                BOOL missing = ncat[GMCategoryNew] > 0;
                BOOL suspect = ncat[GMCategorySuspect] > 0;
                views |= 1 << GMViewAll;
                if (update) views |= 1 << GMViewUpdates;
                if (missing) views |= 1 << GMViewMissing;
                if (hasLocal && !update && !missing && !suspect) views |= 1 << GMViewDownloaded;
                if (oldCount) views |= 1 << GMViewOld;
                for (int v = 0; v < GMViewOld; v++) counts[v] += (views >> v) & 1;
            }
            g.views = views;

            // Old: Superseded when an installer set of the game itself for
            // its OS is wholly in place and wanted, else Only copy; Old?
            // until every file has a name
            for (GMOldFile *o in g.oldFiles) {
                if (o.place == GMOldElsewhere) {
                    o.verdict = GMOldNotOld;
                    continue;
                }
                if (!shown) {
                    o.verdict = GMOldNotOld;
                    continue;
                }
                if (o.place == GMOldArchived) {
                    o.verdict = GMOldReplaced;
                    archived++;
                    continue;
                }
                NSString *os = GMOSOfFilename(o.name);
                BOOL current = NO;
                for (GMFileSet *set in sets) {
                    NSArray<GMGameFile *> *members = set.orderedMembers;
                    if (current || set.kind != GMKindInstaller || ![set.os isEqual:os] || members.firstObject.isDLC) continue;
                    BOOL any = NO, all = YES;
                    for (GMGameFile *f in members) {
                        any |= f.wanted;
                        all &= f.localStatus == GMFileOK && !f.localSparse;
                    }
                    current = all && any;
                }
                o.verdict = !named ? GMOldMaybe : current ? GMOldSuperseded : GMOldOnlyCopy;
                [(!named ? maybe : current ? sup : only) addObject:o];
            }
        }
    }
    folder.countUpdates = counts[GMViewUpdates];
    folder.countMissing = counts[GMViewMissing];
    folder.countDownloaded = counts[GMViewDownloaded];
    folder.countAll = counts[GMViewAll];
    folder.countOld = (int32_t)(sup.count + only.count + maybe.count + archived);
    folder.named = named;
}

+ (NSArray<GMGame *> *)gamesInView:(GMViewKind)view search:(NSString *)search library:(GMLibrary *)library
{
    NSString *q = GMTrim(search ?: @"");
    NSMutableArray *r = [NSMutableArray array];
    for (GMGame *g in library.games) {
        if (!((g.views >> view) & 1)) continue;
        if (q.length && [g.title rangeOfString:q options:NSCaseInsensitiveSearch].location == NSNotFound &&
            [g.slug rangeOfString:q options:NSCaseInsensitiveSearch].location == NSNotFound) {
            continue;
        }
        [r addObject:g];
    }
    GMSortStable(r, ^NSComparisonResult(GMGame *a, GMGame *b) {
        NSComparisonResult c = [GMFold(a.title) compare:GMFold(b.title)];
        return c != NSOrderedSame ? c : a.position < b.position ? NSOrderedAscending : NSOrderedDescending;
    });
    return r;
}

+ (GMActionSum *)actionForView:(GMViewKind)view games:(NSArray<GMGame *> *)games
{
    GMActionSum *r = [[GMActionSum alloc] init];
    NSMutableArray *fetch = [NSMutableArray array];
    for (GMGame *g in games) {
        BOOL taken = NO;
        for (GMFileSet *set in g.orderedSets) {
            GMCategory sc = set.category;
            BOOL want = view == GMViewUpdates ? GMCategoryUpdating(sc) : view == GMViewMissing ? sc == GMCategoryNew : NO;
            if (!want) {
                r.galaxy += sc == GMCategoryGalaxy && view == GMViewUpdates;
                continue;
            }
            taken = YES;
            r.sets++;
            BOOL galaxy = NO;  // a part Galaxy is downloading: left to it
            for (GMGameFile *f in set.orderedMembers) {
                galaxy |= f.category == GMCategoryGalaxy;
                if (GMCategoryFetchable(f.category)) {
                    r.files++;
                    r.bytes += MAX(f.bytes, 0);
                    [fetch addObject:f];
                }
            }
            r.galaxy += galaxy;
        }
        r.games += taken;
        r.unresolved += g.unresolvedCount;
    }
    r.filesToFetch = fetch;
    return r;
}

@end
