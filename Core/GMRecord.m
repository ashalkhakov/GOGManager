// This is free and unencumbered software released into the public domain.

#import "GMRecord.h"

NSString *GMFileIDString(GMFileID id_)
{
    return id_.ok ? [NSString stringWithFormat:@"%016llx:%016llx", (unsigned long long)id_.volume, (unsigned long long)id_.index] : @"";
}

GMFileID GMFileIDFromString(NSString *s)
{
    GMFileID r = { 0, 0, NO };
    if (s.length != 33 || [s characterAtIndex:16] != ':') return r;
    unsigned long long v = 0, i = 0;
    NSScanner *a = [NSScanner scannerWithString:[s substringToIndex:16]], *b = [NSScanner scannerWithString:[s substringFromIndex:17]];
    if (![a scanHexLongLong:&v] || !a.isAtEnd || ![b scanHexLongLong:&i] || !b.isAtEnd) return r;
    r.volume = v;
    r.index = i;
    r.ok = YES;
    return r;
}

@implementation GMRecord

- (instancetype)init
{
    if ((self = [super init])) {
        _file = @"";
        _url = @"";
        _bytes = -1;
        _dirs = @[];
        _dirIDs = @[];
        _resolves = @[];
    }
    return self;
}

+ (instancetype)recordWithJSON:(NSString *)json
{
    NSDictionary *j = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data] options:0 error:NULL];
    if (![j isKindOfClass:[NSDictionary class]]) return nil;
    GMRecord *r = [[self alloc] init];
    NSString *(^str)(NSString *) = ^NSString *(NSString *k) {
        id v = j[k];
        return [v isKindOfClass:[NSString class]] && [v length] ? v : nil;
    };
    int64_t (^num)(NSString *, int64_t) = ^int64_t(NSString *k, int64_t d) {
        id v = j[k];
        return [v isKindOfClass:[NSNumber class]] ? [v longLongValue] : d;
    };
    r.item = num(@"item", 0);
    r.member = (int32_t)num(@"member", 0);
    r.game = num(@"game", 0);
    r.file = str(@"file") ?: @"";
    r.url = str(@"url") ?: @"";
    r.bytes = num(@"bytes", -1);
    r.md5 = str(@"md5");
    r.part = GMFileIDFromString(str(@"part"));
    r.statefile = GMFileIDFromString(str(@"statefile"));
    r.staged = GMFileIDFromString(str(@"staged"));
    r.partName = str(@"partName");
    r.mtime = num(@"mtime", 0);
    r.dirs = [j[@"dirs"] isKindOfClass:[NSArray class]] ? j[@"dirs"] : @[];
    r.dirIDs = [j[@"dirIDs"] isKindOfClass:[NSArray class]] ? j[@"dirIDs"] : @[];
    r.validator = str(@"validator");
    r.host = str(@"host");
    r.candMD5 = str(@"candMD5");
    r.chunkMD5s = str(@"chunkMD5s");
    r.gotMD5 = str(@"gotMD5");
    r.fetched = num(@"fetched", 0);
    r.resolves = [j[@"resolves"] isKindOfClass:[NSArray class]] ? j[@"resolves"] : @[];
    r.heldUntil = num(@"heldUntil", 0);
    r.tries = (int32_t)num(@"tries", 0);
    r.rounds = (int32_t)num(@"rounds", 0);
    r.restarted = num(@"restarted", 0) != 0;
    r.adopted = num(@"adopted", 0) != 0;
    return r;
}

- (NSString *)JSON
{
    NSMutableDictionary *j = [@{ @"item": @(_item), @"member": @(_member), @"game": @(_game), @"file": _file, @"url": _url,
                                 @"bytes": @(_bytes) } mutableCopy];
    if (_md5) j[@"md5"] = _md5;
    if (_part.ok) j[@"part"] = GMFileIDString(_part);
    if (_statefile.ok) j[@"statefile"] = GMFileIDString(_statefile);
    if (_staged.ok) j[@"staged"] = GMFileIDString(_staged);
    if (_partName) j[@"partName"] = _partName;
    if (_mtime) j[@"mtime"] = @(_mtime);
    if (_dirs.count) {
        j[@"dirs"] = _dirs;
        j[@"dirIDs"] = _dirIDs;
    }
    if (_validator) j[@"validator"] = _validator;
    if (_host) j[@"host"] = _host;
    if (_candMD5) j[@"candMD5"] = _candMD5;
    if (_chunkMD5s) j[@"chunkMD5s"] = _chunkMD5s;
    if (_gotMD5) j[@"gotMD5"] = _gotMD5;
    if (_fetched) j[@"fetched"] = @(_fetched);
    if (_resolves.count) j[@"resolves"] = _resolves;
    if (_heldUntil) j[@"heldUntil"] = @(_heldUntil);
    if (_tries) j[@"tries"] = @(_tries);
    if (_rounds) j[@"rounds"] = @(_rounds);
    if (_restarted) j[@"restarted"] = @YES;
    if (_adopted) j[@"adopted"] = @YES;
    NSData *d = [NSJSONSerialization dataWithJSONObject:j options:0 error:NULL];
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}

@end
