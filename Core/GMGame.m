// This is free and unencumbered software released into the public domain.

#import "GMModel.h"
#import "GMBase.h"

@implementation GMGame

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

- (NSString *)ignoreKey
{
    return [NSString stringWithFormat:@"g:%lld", (long long)self.gogID];
}

- (NSString *)fallbackLanguageFor:(NSArray<NSString *> *)langs
{
    if (!langs.count) return nil;
    NSString *first = nil;
    for (GMGameFile *f in self.orderedFiles) {
        if (f.kind == GMKindExtra || !f.language.length) continue;
        for (NSString *l in langs) {
            if (GMEqualFold(l, f.language)) return nil;
        }
        if (!first) first = f.language;
    }
    return first;
}

- (NSArray<GMGameFile *> *)wholeFiles
{
    NSMutableArray *whole = [NSMutableArray array];
    for (GMGameFile *f in self.orderedFiles)
        if (f.localStatus == GMFileOK) [whole addObject:f];
    return whole;
}

@end
