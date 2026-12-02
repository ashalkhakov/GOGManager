// This is free and unencumbered software released into the public domain.

#import "GMGOG.h"

NSString *const GMOwnedURL = @"https://embed.gog.com/user/data/games";

NSString *GMListingURL(int64_t page)
{
    return [NSString stringWithFormat:@"https://embed.gog.com/account/getFilteredProducts?mediaType=1&sortBy=title&page=%lld", (long long)page];
}

NSString *GMDetailsURL(int64_t gogID)
{
    return [NSString stringWithFormat:@"https://embed.gog.com/account/gameDetails/%lld.json", (long long)gogID];
}

NSString *GMV2GameURL(int64_t gogID)
{
    return [NSString stringWithFormat:@"https://api.gog.com/v2/games/%lld", (long long)gogID];
}

NSString *GMChecksumURL(NSString *url)
{
    NSRange q = [url rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"?#"]];
    NSUInteger i = q.location == NSNotFound ? url.length : q.location;
    return [NSString stringWithFormat:@"%@.xml%@", [url substringToIndex:i], [url substringFromIndex:i]];
}

GMFail GMFailOf(NSInteger status, GMHTTPKind kind)
{
    switch (kind) {
    case GMHTTPOK: break;
    case GMHTTPCancelled: return GMFailStop;
    case GMHTTPConnect:
    case GMHTTPIO: return GMFailRetry;
    default: return GMFailFatal;
    }
    if (status / 100 == 2 || status / 100 == 3) return GMFailNone;
    if (status == 401 || status == 403 || status == 410) return GMFailResolve;
    if (status == 404) return GMFailGone;
    if (status == 416) return GMFailRange;
    if (status == 429) return GMFailHold;
    if (status == 408 || status / 100 == 5) return GMFailRetry;
    return GMFailFatal;
}

@implementation GMAnswer
@end

@implementation GMResolved
- (instancetype)init
{
    if ((self = [super init])) _bytes = -1;
    return self;
}
@end

@implementation GMCDN
- (instancetype)init
{
    if ((self = [super init])) _total = -1;
    return self;
}
@end

static GMCDN *GMCDNFail(GMCDN *r, NSInteger status, GMHTTPKind kind, NSString *error)
{
    r.status = status;
    r.fail = GMFailOf(status, kind);
    if (r.fail == GMFailNone) r.fail = GMFailFatal;
    r.error = error;
    return r;
}

@implementation GMGOG

- (instancetype)initWithSession:(GMSession *)session
{
    if ((self = [super init])) _session = session;
    return self;
}

- (GMAnswer *)getJSON:(NSString *)url cancel:(GMCancel *)cancel
{
    GMAnswer *a = [[GMAnswer alloc] init];
    GMHTTPResponse *r = [_session get:url maxBytes:GMAPIMax cancel:cancel];
    if (r.error) {
        a.error = [NSString stringWithFormat:@"%@: %@", url, r.error];
    } else if (r.status != 200) {
        a.status = r.status;
        a.error = [NSString stringWithFormat:@"%@: HTTP status %ld", url, (long)r.status];
    } else {
        a.JSON = [NSJSONSerialization JSONObjectWithData:r.body options:0 error:NULL];
        if (!a.JSON) a.error = [NSString stringWithFormat:@"%@: not JSON", url];
    }
    return a;
}

- (GMResolved *)resolve:(NSString *)manualURL extra:(BOOL)extra nameOnly:(BOOL)nameOnly
          previousBytes:(int64_t)previousBytes previousName:(NSString *)previousName cancel:(GMCancel *)cancel
{
    GMResolved *d = [[GMResolved alloc] init];
    if (![manualURL hasPrefix:@"/"] || [manualURL hasPrefix:@"//"]) {
        d.error = @"unexpected manualUrl";
        return d;
    }
    GMHTTPResponse *r = [_session get:[@"https://embed.gog.com" stringByAppendingString:manualURL] maxBytes:1 << 16 cancel:cancel];
    if (!r.error && (r.status == 403 || r.status == 404 || r.status == 410)) {
        // Definitive: GOG has no file here, or refuses this one, so there
        // is no name to know
        d.gone = YES;
        d.error = r.status == 403 ? @"GOG refuses this download (HTTP 403)"
                : [NSString stringWithFormat:@"GOG has no file here (HTTP %ld)", (long)r.status];
        return d;
    } else if (r.error || r.status / 100 != 3 || !r.location.length) {
        d.error = r.error ?: [NSString stringWithFormat:@"no redirect to the CDN (HTTP %ld)", (long)r.status];
        return d;
    }
    NSString *cdn = r.location;
    d.filename = GMURLDecode(GMURLBasename(cdn), NO);
    if (!GMSafeName(d.filename)) {
        d.filename = nil;
        d.gone = YES;
        d.error = @"the CDN gave an unusable file name";
        return d;
    } else if (nameOnly) {
        d.nameOnly = YES;
        d.ok = YES;
        return d;
    }

    if (!extra) {
        [_session countRequest];
        GMHTTPResponse *x = [GMHTTP get:GMChecksumURL(cdn) headers:nil maxBytes:1 << 22 cancel:cancel];
        if (!x.error && x.status == 200) {
            GMChecksum *c = [GMChecksum checksumWithXML:x.body];
            if (c.error) {
                d.error = c.error;
                d.keepName = YES;
                return d;
            } else if (![c.name isEqual:d.filename]) {
                d.error = @"the checksum XML names another file";
                d.keepName = YES;
                return d;
            }
            d.bytes = c.size;
            d.chunks = (int32_t)c.chunks.count;
            d.md5 = GMFold(c.md5);
            d.built = c.timestamp;
            d.xml = x.body;
        } else if (x.error || x.status != 404) {
            // Only a 404 means GOG has no XML for it; anything else is
            // worth trying again later, so nothing is recorded
            d.error = [@"checksum XML: " stringByAppendingString:x.error ?: [NSString stringWithFormat:@"HTTP status %ld", (long)x.status]];
            d.keepName = YES;
            return d;
        }
    }

    if (d.bytes < 0) {
        [_session countRequest];
        GMHTTPResponse *h = [GMHTTP head:cdn cancel:cancel];
        int64_t n = 0;
        if (!h.error && h.status == 200 && GMParseInt([h header:@"Content-Length"], &n)) {
            d.bytes = n;
        } else if (h.kind == GMHTTPCancelled) {
            d.error = @"stopped";
            return d;
        }
        // A size known before isn't forgotten over a failed HEAD
        if (d.bytes < 0 && previousBytes >= 0 && [previousName isEqual:d.filename]) d.bytes = previousBytes;
    }
    d.ok = YES;
    return d;
}

- (GMCDN *)cdn:(NSString *)manualURL filename:(NSString *)filename cancel:(GMCancel *)cancel
{
    GMCDN *r = [[GMCDN alloc] init];
    if (![manualURL hasPrefix:@"/"] || [manualURL hasPrefix:@"//"]) return GMCDNFail(r, 0, GMHTTPInvalid, @"unexpected manualUrl");
    GMHTTPResponse *e = [_session get:[@"https://embed.gog.com" stringByAppendingString:manualURL] maxBytes:1 << 16 cancel:cancel];
    if (e.error) return GMCDNFail(r, e.status, e.kind == GMHTTPOK ? GMHTTPInvalid : e.kind, e.error);
    if (e.status == 401) {
        GMCDNFail(r, e.status, GMHTTPOK, @"GOG refused the sign-in: sign in again");
        r.fail = GMFailFatal;
        return r;
    }
    if (e.status / 100 != 3 || !GMURLHost(e.location ?: @"").length) {
        GMCDNFail(r, e.status, GMHTTPOK, @"no redirect to the CDN");
        if (e.status / 100 == 2) r.fail = GMFailFatal;
        return r;
    }
    // Further redirects, without the token
    NSString *cdn = e.location;
    for (int hop = 0;; hop++) {
        [_session countRequest];
        GMHTTPResponse *h = [GMHTTP head:cdn cancel:cancel];
        if (h.error) return GMCDNFail(r, 0, h.kind, h.error);
        if (h.status / 100 == 3) {
            if (hop == 3 || !GMURLHost(h.location ?: @"").length) return GMCDNFail(r, h.status, GMHTTPInvalid, @"too many redirects from the CDN");
            cdn = h.location;
            continue;
        }
        if (h.status != 200) {
            return GMCDNFail(r, h.status, GMHTTPOK, [NSString stringWithFormat:@"the CDN answered HTTP status %ld", (long)h.status]);
        }
        int64_t n = 0;
        r.total = GMParseInt([h header:@"Content-Length"], &n) ? n : -1;
        r.validator = [h header:@"ETag"].length ? [h header:@"ETag"] : [h header:@"Last-Modified"];
        break;
    }
    if (![GMURLDecode(GMURLBasename(cdn), NO) isEqual:filename]) return GMCDNFail(r, 0, GMHTTPInvalid, @"the CDN names another file");

    [_session countRequest];
    GMHTTPResponse *x = [GMHTTP get:GMChecksumURL(cdn) headers:nil maxBytes:1 << 22 cancel:cancel];
    if (!x.error && x.status == 200) {
        GMChecksum *k = [GMChecksum checksumWithXML:x.body];
        if (!k.valid) return GMCDNFail(r, 0, GMHTTPInvalid, k.error);
        if (![k.name isEqual:filename]) return GMCDNFail(r, 0, GMHTTPInvalid, @"the checksum XML names another file");
        r.checksum = k;  // k.error set: no longer offered
        if (!k.error) r.xml = x.body;
    } else if (x.error || x.status != 404) {
        return GMCDNFail(r, x.status, x.error ? x.kind : GMHTTPOK, x.error ?: @"checksum XML unavailable");
    }
    r.url = cdn;
    r.ok = YES;
    return r;
}

- (NSDictionary<NSNumber *, NSString *> *)iconsOf:(NSArray<NSNumber *> *)ids error:(NSString **)error cancel:(GMCancel *)cancel
{
    NSMutableDictionary *icons = [NSMutableDictionary dictionary];
    if (!ids.count) return icons;
    NSString *url = [@"https://api.gog.com/products?ids=" stringByAppendingString:[ids componentsJoinedByString:@","]];
    [_session countRequest];
    GMHTTPResponse *r = [GMHTTP get:url headers:nil maxBytes:GMAPIMax cancel:cancel];
    id list = !r.error && r.status == 200 ? [NSJSONSerialization JSONObjectWithData:r.body options:0 error:NULL] : nil;
    if (![list isKindOfClass:[NSArray class]]) {
        if (error) *error = [NSString stringWithFormat:@"%@: %@", url, r.error ?: [NSString stringWithFormat:@"HTTP status %ld", (long)r.status]];
        return icons;
    }
    for (id p in list) {
        if (![p isKindOfClass:[NSDictionary class]] || ![p[@"id"] isKindOfClass:[NSNumber class]]) continue;
        NSDictionary *images = [p[@"images"] isKindOfClass:[NSDictionary class]] ? p[@"images"] : @{};
        NSString *icon = [images[@"icon"] isKindOfClass:[NSString class]] ? images[@"icon"] : nil;
        if (!icon.length) icon = [images[@"sidebarIcon2x"] isKindOfClass:[NSString class]] ? images[@"sidebarIcon2x"] : nil;
        if (!icon.length) continue;
        if ([icon hasPrefix:@"//"]) icon = [@"https:" stringByAppendingString:icon];
        if ([icon hasPrefix:@"https://"]) icons[@([p[@"id"] longLongValue])] = icon;
    }
    return icons;
}

@end

BOOL GMIconURLAllowed(NSString *url)
{
    NSString *pre = @"https://images-";
    if (![url hasPrefix:pre] || url.length > 1024 || ![url hasSuffix:@".png"]) return NO;
    NSUInteger i = pre.length, n = 0;
    while (i + n < url.length && n < 3 && [url characterAtIndex:i + n] >= '0' && [url characterAtIndex:i + n] <= '9') n++;
    if (!n || n > 2 || ![[url substringFromIndex:i + n] hasPrefix:@".gog-statics.com/"]) return NO;
    for (NSUInteger k = 0; k < url.length; k++) {
        unichar c = [url characterAtIndex:k];
        if (c <= ' ' || c >= 0x7f || c == '\\') return NO;
    }
    return YES;
}

BOOL GMIsPNG(NSData *data)
{
    static const uint8_t sig[8] = { 0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n' };
    return data.length > 8 && !memcmp(data.bytes, sig, 8);
}

