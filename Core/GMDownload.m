// This is free and unencumbered software released into the public domain.

#import "GMModel.h"
#import "GMBase.h"

@implementation GMDownload

- (GMRecord *)fileRecord
{
    return [GMRecord recordWithJSON:self.record] ?: [[GMRecord alloc] init];
}

- (void)setFileRecord:(GMRecord *)r
{
    self.record = r.JSON;
}

- (BOOL)isSameFileAs:(GMGameFile *)f
{
    GMRecord *r = self.fileRecord;
    return GMEqualFold(r.file, f.filename) && r.bytes == f.bytes && GMEqualFold(r.md5 ?: @"", f.md5 ?: @"");
}

@end
