// This is free and unencumbered software released into the public domain.

#import "GMModel.h"
#import "GMBase.h"
#import "GMFolder.h"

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

- (BOOL)verifiedAsGOGs
{
    return self.verifiedMD5 && self.md5.length && GMEqualFold(self.verifiedMD5, self.md5) && self.verifiedSize == self.localSize && self.verifiedModified &&
           self.localModified &&
           GMSameMTime((int64_t)(self.verifiedModified.timeIntervalSince1970 * 1000), (int64_t)(self.localModified.timeIntervalSince1970 * 1000));
}

- (GMVerdict)verdict
{
    if (!self.md5) return GMVerdictNoMD5;
    return GMEqualFold(self.verifiedMD5, self.md5) ? GMVerdictMatches : GMVerdictDiffers;
}

@end
