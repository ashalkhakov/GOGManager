// This is free and unencumbered software released into the public domain.

#import "GMModel.h"

NSString *GMShownSetKey(NSString *key)
{
    return [key hasSuffix:@"@"] ? [key substringToIndex:key.length - 1] : key;
}

@implementation GMFileSet

- (NSArray<GMGameFile *> *)orderedMembers
{
    NSMutableArray *a = [self.members.allObjects mutableCopy];
    [a sortUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"part" ascending:YES] ]];
    return a;
}

- (NSString *)ignoreKey
{
    return [NSString stringWithFormat:@"%lld:%@", (long long)self.game.gogID, self.key];
}

- (GMGameFile *)first
{
    return self.orderedMembers.firstObject;
}

- (GMProduct *)product
{
    return self.first.product;
}

- (NSString *)language
{
    return self.first.language ?: @"";
}

- (NSString *)version
{
    return self.first.version;
}

- (int64_t)bytes
{
    int64_t n = 0;
    for (GMGameFile *f in self.members) n += f.bytes > 0 ? f.bytes : 0;
    return n;
}

- (BOOL)isGameInstallerFor:(NSString *)os
{
    return self.kind == GMKindInstaller && [self.os isEqual:os] && self.product && !self.product.isDLC;
}

- (BOOL)whollyDownloaded
{
    if (!self.members.count) return NO;
    for (GMGameFile *f in self.members)
        if (f.localStatus != GMFileOK || f.localSparse) return NO;
    return YES;
}

- (BOOL)readyToInstall
{
    if (self.note || !self.whollyDownloaded) return NO;
    NSString *folder = self.first.localFolder ?: @"";
    for (GMGameFile *f in self.members)
        if (!f.resolved || f.nameOnly || ![(f.localFolder ?: @"") isEqual:folder]) return NO;
    return YES;
}

- (BOOL)isVersion:(NSString *)ver
{
    if (!ver.length) return NO;
    if ([self.version isEqual:ver]) return YES;
    NSString *name = self.first.filename ?: @"";
    for (NSRange r = [name rangeOfString:ver]; r.location != NSNotFound;) {
        NSString *after = [name substringFromIndex:NSMaxRange(r)];
        if (r.location && [name characterAtIndex:r.location - 1] == '_' && ([after hasPrefix:@".exe"] || [after hasPrefix:@"_("])) return YES;
        NSUInteger from = r.location + 1;
        r = [name rangeOfString:ver options:0 range:NSMakeRange(from, name.length - from)];
    }
    return NO;
}

@end
