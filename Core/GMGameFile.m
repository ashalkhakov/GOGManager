// This is free and unencumbered software released into the public domain.

#import "GMModel.h"
#import "GMBase.h"

NSString *GMCategoryName(GMCategory c)
{
    static NSString *names[] = { @"", @"OK", @"Unverified", @"Reissue", @"New version", @"New", @"In Galaxy", @"Unresolved",
                                 @"Suspect", @"Partial", @"Ignored", @"Listed elsewhere", @"Another build" };
    return c >= 0 && c < GMCategoryCount ? names[c] : @"";
}

BOOL GMCategoryUpdating(GMCategory c)
{
    return c == GMCategoryReissue || c == GMCategoryNewVersion || c == GMCategoryUnverified || c == GMCategoryPartial;
}

@implementation GMGameFile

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

- (BOOL)present
{
    GMFileStatus s = self.localStatus;
    return s == GMFileOK || s == GMFileSize || s == GMFilePartial;
}

- (NSString *)ignoreKey
{
    return [NSString stringWithFormat:@"%lld:%@", (long long)self.game.gogID, GMFold(self.filename ?: @"")];
}

@end
