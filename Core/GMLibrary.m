// This is free and unencumbered software released into the public domain.

#import "GMLibrary.h"
#import "GMBase.h"

static NSArray *GMByPosition(id<NSFastEnumeration> items)
{
    NSMutableArray *a = [NSMutableArray array];
    for (id i in items) [a addObject:i];
    [a sortUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"position" ascending:YES] ]];
    return a;
}

static NSString *GMString(id v)
{
    return [v isKindOfClass:[NSString class]] ? v : nil;
}

NSString *GMPagePath(id url)
{
    NSString *s = GMString(url);
    if (s.length < 2 || [s characterAtIndex:0] != '/' || [s characterAtIndex:1] == '/') return nil;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '-' || c == '.' || c == '/';
        if (!ok) return nil;
    }
    return s;
}

@implementation GMGameFile (GMLibrary)

- (BOOL)recordCurrent
{
    return self.resolvedAt && [self.resolvedVersion ?: @"" isEqual:self.version ?: @""] && [self.resolvedSize ?: @"" isEqual:self.statedSize ?: @""];
}

- (BOOL)resolved
{
    return self.recordCurrent && !self.gone && GMSafeName(self.filename);
}

- (GMGame *)game
{
    return self.product.game;
}

- (BOOL)isDLC
{
    return self.product.isDLC;
}

@end

@implementation GMGame (GMLibrary)

- (NSArray<GMProduct *> *)orderedProducts
{
    return GMByPosition(self.products);
}

- (NSArray<GMGameFile *> *)orderedFiles
{
    NSMutableArray *files = [NSMutableArray array];
    for (GMProduct *p in self.products) [files addObjectsFromArray:p.files.allObjects];
    return GMByPosition(files);
}

- (NSArray<GMFileSet *> *)orderedSets
{
    return GMByPosition(self.sets);
}

- (BOOL)marked
{
    return self.markSeenAt && (!self.markClearedAt || [self.markSeenAt compare:self.markClearedAt] == NSOrderedDescending);
}

@end

@implementation GMFileSet (GMLibrary)

- (NSArray<GMGameFile *> *)orderedMembers
{
    NSMutableArray *a = [self.members.allObjects mutableCopy];
    [a sortUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"part" ascending:YES] ]];
    return a;
}

@end

// Installer sets

typedef NS_ENUM(int, GMStemScheme) {
    GMStemNone,
    GMStemExe,  // <stem>.exe is part 0, <stem>-N.bin is part N
    GMStemZip,  // <stem>_part_N.zip is part N-1
};

typedef struct {
    __unsafe_unretained NSString *stem;
    int part;
    GMStemScheme scheme;
} GMStem;

/* A trailing number after a separator: "x-12" gives "x" and 12. */
static GMStem GMTrailNumber(NSString *base, NSString *sep, GMStemScheme scheme, NSString **keep)
{
    GMStem r = { nil, 0, GMStemNone };
    NSUInteger i = base.length;
    while (i > 0 && [base characterAtIndex:i - 1] >= '0' && [base characterAtIndex:i - 1] <= '9') i--;
    NSString *head = [base substringToIndex:i];
    int64_t n = 0;
    if (i == base.length || !GMHasSuffixFold(head, sep) || !GMParseInt([base substringFromIndex:i], &n) || n < 1 || n > 9999) return r;
    *keep = [head substringToIndex:head.length - sep.length];
    r.stem = *keep;
    r.part = (int)n - 1 + (scheme == GMStemExe);
    r.scheme = r.stem.length ? scheme : GMStemNone;
    return r;
}

static GMStem GMParseStem(NSString *name, NSString **keep)
{
    GMStem r = { nil, 0, GMStemNone };
    if (!name) return r;
    if (GMHasSuffixFold(name, @".exe")) {
        *keep = [name substringToIndex:name.length - 4];
        r.stem = *keep;
        r.scheme = r.stem.length ? GMStemExe : GMStemNone;
    } else if (GMHasSuffixFold(name, @".bin")) {
        r = GMTrailNumber([name substringToIndex:name.length - 4], @"-", GMStemExe, keep);
    } else if (GMHasSuffixFold(name, @".zip")) {
        r = GMTrailNumber([name substringToIndex:name.length - 4], @"_part_", GMStemZip, keep);
    }
    return r;
}

typedef struct {
    __unsafe_unretained NSString *base;  // the name without its part text
    int n;                               // from 1
    int m;
    BOOL ok;
} GMPartName;

/* "(Part N of M)" in a GOG name, also without parentheses or in
   lowercase, as GOG sometimes writes it. */
static GMPartName GMParsePartName(NSString *name, NSString **keep)
{
    GMPartName r = { nil, 0, 0, NO };
    NSUInteger len = name.length;
    for (NSUInteger i = 0; i + 5 <= len; i++) {
        if (!GMEqualFold([name substringWithRange:NSMakeRange(i, 5)], @"part ")) continue;
        NSUInteger j = i + 5, a = j;
        while (j < len && [name characterAtIndex:j] >= '0' && [name characterAtIndex:j] <= '9') j++;
        int64_t n = 0, m = 0;
        if (!GMParseInt([name substringWithRange:NSMakeRange(a, j - a)], &n) || ![[name substringFromIndex:j] hasPrefix:@" of "]) continue;
        j += 4;
        NSUInteger b = j;
        while (j < len && [name characterAtIndex:j] >= '0' && [name characterAtIndex:j] <= '9') j++;
        if (!GMParseInt([name substringWithRange:NSMakeRange(b, j - b)], &m) || n < 1 || n > m || m > 9999) continue;
        NSUInteger beg = i, end = j;
        if (beg > 0 && [name characterAtIndex:beg - 1] == '(' && end < len && [name characterAtIndex:end] == ')') {
            beg--;
            end++;
        }
        *keep = GMTrim([name substringToIndex:beg]);
        r.base = *keep;
        r.n = (int)n;
        r.m = (int)m;
        r.ok = YES;
        return r;
    }
    return r;
}

/* Product, kind, OS, language and version: what the files of one set
   share, as part of a grouping key. */
static NSString *GMSetKeyPrefix(GMGameFile *f)
{
    return [NSString stringWithFormat:@"%d|%d|%@|%@|%@|", f.product.position, f.kind, f.os, f.language, f.version ?: @""];
}

@implementation GMLibrary

- (instancetype)initWithContext:(NSManagedObjectContext *)context
{
    if ((self = [super init])) _context = context;
    return self;
}

- (NSArray *)all:(NSString *)entity
{
    NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:entity];
    return [_context executeFetchRequest:r error:NULL] ?: @[];
}

- (NSArray<GMGame *> *)games
{
    return GMByPosition([self all:@"Game"]);
}

- (GMGame *)gameWithID:(int64_t)gogID
{
    NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"Game"];
    r.predicate = [NSPredicate predicateWithFormat:@"gogID == %@", @(gogID)];
    return [_context executeFetchRequest:r error:NULL].firstObject;
}

- (BOOL)takeListing:(NSArray<NSDictionary *> *)pages sentAt:(NSArray<NSDate *> *)sentAt error:(NSError **)error
{
    NSMutableArray *products = [NSMutableArray array];
    NSMutableArray *when = [NSMutableArray array];
    for (NSUInteger i = 0; i < pages.count; i++) {
        NSArray *list = [pages[i] isKindOfClass:[NSDictionary class]] ? pages[i][@"products"] : nil;
        if (![list isKindOfClass:[NSArray class]]) {
            if (error) *error = GMError(1, @"page %lu of the listing has no products", (unsigned long)i + 1);
            return NO;
        }
        for (id p in list) {
            if (![p isKindOfClass:[NSDictionary class]] || ![p[@"id"] isKindOfClass:[NSNumber class]]) continue;
            [products addObject:p];
            [when addObject:sentAt[i]];
        }
    }
    NSMutableDictionary<NSNumber *, GMGame *> *existing = [NSMutableDictionary dictionary];
    for (GMGame *g in [self all:@"Game"]) existing[@(g.gogID)] = g;
    NSMutableSet *listed = [NSMutableSet set];
    int32_t position = 0;
    for (NSUInteger i = 0; i < products.count; i++) {
        NSDictionary *p = products[i];
        NSNumber *gid = @([p[@"id"] longLongValue]);
        if ([listed containsObject:gid]) continue;
        [listed addObject:gid];
        GMGame *g = existing[gid];
        if (!g) {
            g = [NSEntityDescription insertNewObjectForEntityForName:@"Game" inManagedObjectContext:_context];
            g.gogID = gid.longLongValue;
        }
        g.position = position++;
        g.title = GMTrim(GMString(p[@"title"]) ?: @"");
        g.slug = GMString(p[@"slug"]) ?: @"";
        g.pagePath = GMPagePath(p[@"url"]);
        g.imageURL = GMString(p[@"image"]);
        id hidden = p[@"isHidden"];
        g.hidden = [hidden isKindOfClass:[NSNumber class]] && [hidden boolValue];
        g.listedAt = when[i];
        id updates = p[@"updates"];
        if ([updates isKindOfClass:[NSNumber class]] && [updates longLongValue] > 0 &&
            (!g.markSeenAt || [g.markSeenAt compare:when[i]] == NSOrderedAscending)) {
            g.markSeenAt = when[i];
        }
    }
    for (NSNumber *gid in existing) {
        if (![listed containsObject:gid]) [_context deleteObject:existing[gid]];
    }
    return YES;
}

- (void)takeDetails:(NSDictionary *)details forGame:(GMGame *)game fetchedAt:(NSDate *)at
{
    NSMutableDictionary<NSString *, NSMutableArray<GMGameFile *> *> *byURL = [NSMutableDictionary dictionary];
    for (GMProduct *p in game.products) {
        for (GMGameFile *f in p.files) {
            NSMutableArray *list = byURL[f.manualURL] ?: (byURL[f.manualURL] = [NSMutableArray array]);
            [list addObject:f];
        }
    }
    NSMutableSet *oldProducts = [game.products mutableCopy];
    __block int32_t productPosition = 0, filePosition = 0;
    __block void (^addProduct)(NSDictionary *, NSString *, NSString *, BOOL);
    __block __weak void (^weakAdd)(NSDictionary *, NSString *, NSString *, BOOL);
    weakAdd = addProduct = ^(NSDictionary *d, NSString *title, NSString *slug, BOOL dlc) {
        GMProduct *p = [NSEntityDescription insertNewObjectForEntityForName:@"Product" inManagedObjectContext:self.context];
        p.title = title ?: @"";
        p.slug = slug;
        p.isDLC = dlc;
        p.position = productPosition++;
        p.game = game;
        GMGameFile *(^file)(NSDictionary *) = ^GMGameFile *(NSDictionary *j) {
            NSString *url = GMString(j[@"manualUrl"]) ?: @"";
            GMGameFile *f = byURL[url].firstObject;
            if (f) {
                [byURL[url] removeObjectAtIndex:0];
            } else {
                f = [NSEntityDescription insertNewObjectForEntityForName:@"GameFile" inManagedObjectContext:self.context];
                f.manualURL = url;
            }
            f.name = GMString(j[@"name"]) ?: @"";
            f.version = GMString(j[@"version"]);
            f.statedSize = GMString(j[@"size"]);
            f.position = filePosition++;
            f.product = p;
            return f;
        };
        // "downloads": [["English", {"windows": [{...}, ...], ...}], ...]
        NSArray *downloads = [d[@"downloads"] isKindOfClass:[NSArray class]] ? d[@"downloads"] : @[];
        for (id pair in downloads) {
            if (![pair isKindOfClass:[NSArray class]] || [pair count] < 2) continue;
            NSString *lang = GMString(pair[0]) ?: @"";
            NSDictionary *byOS = [pair[1] isKindOfClass:[NSDictionary class]] ? pair[1] : @{};
            // In the order GOG wrote them (NSJSONSerialization keeps none):
            // windows, mac, linux, then any other
            NSMutableArray *order = [byOS.allKeys mutableCopy];
            GMSortStable(order, ^NSComparisonResult(NSString *a, NSString *b) {
                NSArray *known = @[ @"windows", @"mac", @"linux" ];
                NSUInteger ia = [known indexOfObject:a], ib = [known indexOfObject:b];
                return ia != ib ? (ia < ib ? NSOrderedAscending : NSOrderedDescending) : [a compare:b];
            });
            for (NSString *os in order) {
                NSArray *files = [byOS[os] isKindOfClass:[NSArray class]] ? byOS[os] : @[];
                for (id j in files) {
                    if (![j isKindOfClass:[NSDictionary class]]) continue;
                    GMGameFile *f = file(j);
                    f.os = os;
                    f.language = lang;
                    f.extraType = nil;
                    f.kind = [GMURLBasename(f.manualURL) rangeOfString:@"patch"].location == NSNotFound ? GMKindInstaller : GMKindPatch;
                }
            }
        }
        NSArray *extras = [d[@"extras"] isKindOfClass:[NSArray class]] ? d[@"extras"] : @[];
        for (id j in extras) {
            if (![j isKindOfClass:[NSDictionary class]]) continue;
            GMGameFile *f = file(j);
            f.os = @"";
            f.language = @"";
            f.extraType = GMString(j[@"type"]);
            f.kind = GMKindExtra;
        }
        if (!p.slug.length) {
            GMGameFile *first = GMByPosition(p.files).firstObject;
            p.slug = first ? GMURLSlug(first.manualURL) : nil;
        }
        NSArray *dlcs = [d[@"dlcs"] isKindOfClass:[NSArray class]] ? d[@"dlcs"] : @[];
        for (id dlc in dlcs) {
            if ([dlc isKindOfClass:[NSDictionary class]]) weakAdd(dlc, GMTrim(GMString(dlc[@"title"]) ?: @""), nil, YES);
        }
    };
    addProduct(details, game.title, game.slug, NO);
    for (NSArray *left in byURL.allValues) {
        for (GMGameFile *f in left) [_context deleteObject:f];
    }
    for (GMProduct *p in oldProducts) [_context deleteObject:p];
    game.detailsFetchedAt = at;
    game.detailsError = nil;
    [self groupSets:game];
}

- (void)groupAllSets
{
    for (GMGame *g in [self all:@"Game"]) [self groupSets:g];
}

- (void)groupSets:(GMGame *)game
{
    // The ignored marks belong to set keys, which are kept in Ignore: the
    // set entities are made anew
    for (GMFileSet *s in [game.sets copy]) [_context deleteObject:s];
    NSArray<GMGameFile *> *files = game.orderedFiles;
    NSUInteger n = files.count;
    NSMutableArray<NSNumber *> *group = [NSMutableArray array];  // of each file, from 1
    NSMutableArray<NSNumber *> *number = [NSMutableArray array]; // its part
    for (NSUInteger k = 0; k < n; k++) {
        [group addObject:@0];
        [number addObject:@0];
    }
    NSMutableDictionary<NSNumber *, NSNumber *> *count = [NSMutableDictionary dictionary];
    int groups = 0;

    // By stem
    NSMutableDictionary<NSString *, NSNumber *> *byStem = [NSMutableDictionary dictionary];
    for (NSUInteger k = 0; k < n; k++) {
        GMGameFile *f = files[k];
        NSString *keep = nil;
        GMStem s = f.resolved ? GMParseStem(f.filename, &keep) : (GMStem){ nil, 0, GMStemNone };
        if (!s.scheme) continue;
        NSString *key = [NSString stringWithFormat:@"%@%d|%@", GMSetKeyPrefix(f), s.scheme, GMFold(s.stem)];
        NSNumber *gid = byStem[key] ?: (byStem[key] = @(++groups));
        group[k] = gid;
        number[k] = @(s.part);
        count[gid] = @(count[gid].intValue + 1);
    }

    // Files outside stem groups of two or more, by "(Part N of M)"
    NSMutableDictionary<NSString *, NSNumber *> *byName = [NSMutableDictionary dictionary];
    int first = groups;
    for (NSUInteger k = 0; k < n; k++) {
        if (group[k].intValue && count[group[k]].intValue > 1) continue;
        NSString *keep = nil;
        GMPartName p = GMParsePartName(files[k].name, &keep);
        if (!p.ok || p.m < 2) continue;
        NSString *key = [NSString stringWithFormat:@"%@%d|%@", GMSetKeyPrefix(files[k]), p.m, p.base];
        NSNumber *gid = byName[key] ?: (byName[key] = @(++groups));
        group[k] = gid;
        number[k] = @(p.n - 1);
    }
    // A name group holds exactly parts 1 to M, or it falls apart
    for (int gid = first + 1; gid <= groups; gid++) {
        int m = 0, got = 0;
        NSMutableIndexSet *seen = [NSMutableIndexSet indexSet];
        BOOL bad = NO;
        for (NSUInteger k = 0; k < n; k++) {
            if (group[k].intValue != gid) continue;
            NSString *keep = nil;
            m = GMParsePartName(files[k].name, &keep).m;
            if ([seen containsIndex:number[k].unsignedIntegerValue]) bad = YES;
            [seen addIndex:number[k].unsignedIntegerValue];
            got++;
        }
        if (bad || got != m) {
            for (NSUInteger k = 0; k < n; k++) {
                if (group[k].intValue == gid) group[k] = @0;
            }
        }
    }

    // The sets, in listing order of their first files
    NSMutableIndexSet *done = [NSMutableIndexSet indexSet];
    int32_t position = 0;
    for (NSUInteger k = 0; k < n; k++) {
        int gid = group[k].intValue;
        if (gid && [done containsIndex:gid]) continue;
        NSMutableArray<NSArray *> *parts = [NSMutableArray array];  // pairs of file and part
        for (NSUInteger j = k; j < n; j++) {
            if (j == k || (gid && group[j].intValue == gid)) [parts addObject:@[ files[j], gid ? number[j] : @0 ]];
        }
        if (gid) [done addIndex:gid];
        GMSortStable(parts, ^NSComparisonResult(NSArray *a, NSArray *b) {
            return [a[1] compare:b[1]];
        });
        GMGameFile *head = parts[0][0];
        GMFileSet *s = [NSEntityDescription insertNewObjectForEntityForName:@"FileSet" inManagedObjectContext:_context];
        s.game = game;
        s.kind = head.kind;
        s.os = head.os;
        s.position = position++;
        int base = [parts[0][1] intValue];
        BOOL note = base != 0;  // its first part is missing
        for (NSUInteger p = 0; p < parts.count; p++) {
            GMGameFile *f = parts[p][0];
            f.set = s;
            f.part = (int32_t)p;
            // Parts run on without gaps, matching any part names
            NSString *keep = nil;
            GMPartName pn = GMParsePartName(f.name, &keep);
            note |= [parts[p][1] intValue] != base + (int)p;
            note |= pn.ok && parts.count > 1 && (pn.m != (int)parts.count || pn.n != (int)p + 1);
        }
        s.note = note;
        NSString *keep = nil;
        GMStem st = head.resolved ? GMParseStem(head.filename, &keep) : (GMStem){ nil, 0, GMStemNone };
        NSString *stem = st.scheme && parts.count > 1 ? st.stem : head.resolved ? head.filename : head.manualURL;
        s.key = [NSString stringWithFormat:@"%@@%@", stem, head.version ?: @""];
    }
}

- (NSDictionary<NSString *, NSArray<GMGameFile *> *> *)nameIndex
{
    NSMutableDictionary *index = [NSMutableDictionary dictionary];
    for (GMGameFile *f in [self all:@"GameFile"]) {
        if (!f.resolved) continue;
        NSString *key = GMFold(f.filename);
        NSMutableArray *list = index[key] ?: (index[key] = [NSMutableArray array]);
        [list addObject:f];
    }
    return index;
}

- (BOOL)named
{
    NSUInteger unnamed = 0, gone = 0;
    for (GMGame *g in [self all:@"Game"]) {
        if (!g.detailsFetchedAt) return NO;
    }
    for (GMGameFile *f in [self all:@"GameFile"]) {
        if (f.recordCurrent && f.gone) {
            gone++;
        } else if (!f.resolved) {
            unnamed++;
        }
    }
    // A few downloads GOG won't name don't hold verdicts back, but many
    // means something else went wrong: their names might be any file's
    return !unnamed && gone <= GMGoneMax;
}

@end

NSString *GMFallbackLanguage(NSArray<GMGameFile *> *files, NSArray<NSString *> *langs)
{
    if (!langs.count) return nil;
    NSString *first = nil;
    for (GMGameFile *f in files) {
        if (f.kind == GMKindExtra || !f.language.length) continue;
        for (NSString *l in langs) {
            if (GMEqualFold(l, f.language)) return nil;
        }
        if (!first) first = f.language;
    }
    return first;
}
