// This is free and unencumbered software released into the public domain.

#import "GMBase.h"
#include <string.h>
#include <sys/time.h>

NSString *const GMErrorDomain = @"GOGManager";

GMMillis GMNow(void)
{
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return (GMMillis)tv.tv_sec * 1000 + tv.tv_usec / 1000;
}

NSError *GMError(NSInteger code, NSString *format, ...)
{
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    return [NSError errorWithDomain:GMErrorDomain code:code userInfo:@{ NSLocalizedDescriptionKey: message }];
}

static unichar GMLower(unichar c)
{
    return c >= 'A' && c <= 'Z' ? (unichar)(c + 32) : c;
}

NSString *GMFold(NSString *s)
{
    NSUInteger n = s.length;
    unichar stack[256];
    unichar *buf = n <= 256 ? stack : malloc(n * sizeof(unichar));
    [s getCharacters:buf range:NSMakeRange(0, n)];
    for (NSUInteger i = 0; i < n; i++) buf[i] = GMLower(buf[i]);
    NSString *r = [NSString stringWithCharacters:buf length:n];
    if (buf != stack) free(buf);
    return r;
}

BOOL GMEqualFold(NSString *a, NSString *b)
{
    if (!a || !b) return a == b;
    if (a.length != b.length) return NO;
    for (NSUInteger i = 0; i < a.length; i++) {
        if (GMLower([a characterAtIndex:i]) != GMLower([b characterAtIndex:i])) return NO;
    }
    return YES;
}

BOOL GMHasSuffixFold(NSString *s, NSString *suffix)
{
    return s.length >= suffix.length && GMEqualFold([s substringFromIndex:s.length - suffix.length], suffix);
}

static BOOL GMWhitespace(unichar c)
{
    return c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

NSString *GMTrim(NSString *s)
{
    NSUInteger b = 0, e = s.length;
    while (b < e && GMWhitespace([s characterAtIndex:b])) b++;
    while (e > b && GMWhitespace([s characterAtIndex:e - 1])) e--;
    return b == 0 && e == s.length ? s : [s substringWithRange:NSMakeRange(b, e - b)];
}

BOOL GMParseInt(NSString *s, int64_t *value)
{
    if (!s) return NO;
    const char *c = s.UTF8String;
    size_t len = strlen(c);
    BOOL neg = len && c[0] == '-';
    size_t i = neg;
    if (i == len) return NO;
    int64_t v = 0;  // accumulated negatively, which reaches INT64_MIN
    for (; i < len; i++) {
        if (c[i] < '0' || c[i] > '9') return NO;
        int d = c[i] - '0';
        if (v < (INT64_MIN + d) / 10) return NO;
        v = v * 10 - d;
    }
    if (!neg && v == INT64_MIN) return NO;
    if (value) *value = neg ? v : -v;
    return YES;
}

/* The next code point of UTF-8 at *i, strictly: -1 for a stray byte, an
   overlong form, a surrogate or a value past U+10FFFF. */
static int32_t GMUTF8Next(const unsigned char *s, size_t len, size_t *i)
{
    unsigned char c = s[*i];
    int n = c < 0x80 ? 1 : (c & 0xe0) == 0xc0 ? 2 : (c & 0xf0) == 0xe0 ? 3 : (c & 0xf8) == 0xf0 ? 4 : 0;
    if (!n || *i + n > len) {
        (*i)++;
        return -1;
    }
    int32_t r = n == 1 ? c : n == 2 ? (c & 0x1f) : n == 3 ? (c & 0x0f) : (c & 0x07);
    for (int k = 1; k < n; k++) {
        unsigned char d = s[*i + k];
        if ((d & 0xc0) != 0x80) {
            (*i)++;
            return -1;
        }
        r = r << 6 | (d & 0x3f);
    }
    *i += n;
    int32_t min = n == 2 ? 0x80 : n == 3 ? 0x800 : n == 4 ? 0x10000 : 0;
    if (r < min || r > 0x10ffff || (r >= 0xd800 && r <= 0xdfff)) return -1;
    return r;
}

BOOL GMSafeName(NSString *name)
{
    if (!name.length || [name isEqual:@"."] || [name isEqual:@".."]) return NO;
    NSData *data = [name dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char *s = data.bytes;
    size_t len = data.length;
    if (!s) return NO;
    unsigned char last = s[len - 1];
    if (last == '.' || last == ' ') return NO;
    size_t units = 0;
    for (size_t i = 0; i < len;) {
        unsigned char c = s[i];
        if (c < 0x20 || c == 0x7f) return NO;
        switch (c) {
        case '<': case '>': case ':': case '"': case '/':
        case '\\': case '|': case '?': case '*':
            return NO;
        }
        // Like an 8.3 alias (PROGRA~1), which may name another file
        if (c == '~' && i + 1 < len && s[i + 1] >= '0' && s[i + 1] <= '9') return NO;
        int32_t r = GMUTF8Next(s, len, &i);
        if (r < 0) return NO;
        units += r > 0xffff ? 2 : 1;
    }
    if (units > 255 || len > 255) return NO;  // NTFS counts UTF-16 units, ext4 and APFS bytes

    // Device names: the part before the first dot, ignoring trailing
    // spaces, as Windows compares them
    NSRange dot = [name rangeOfString:@"."];
    NSString *stem = dot.location == NSNotFound ? name : [name substringToIndex:dot.location];
    while (stem.length && GMWhitespace([stem characterAtIndex:stem.length - 1])) stem = [stem substringToIndex:stem.length - 1];
    for (NSString *device in @[ @"con", @"prn", @"aux", @"nul", @"conin$", @"conout$" ]) {
        if (GMEqualFold(stem, device)) return NO;
    }
    if (stem.length == 4) {
        NSString *head = [stem substringToIndex:3];
        unichar d = [stem characterAtIndex:3];
        if ((GMEqualFold(head, @"com") || GMEqualFold(head, @"lpt")) && ((d >= '0' && d <= '9') || d == 0xb9 || d == 0xb2 || d == 0xb3)) {
            // COM and LPT with a digit, or superscript 1, 2 or 3
            return NO;
        }
    }
    return YES;
}

BOOL GMOldDate(NSString *s)
{
    if (s.length < 10) return NO;
    for (NSUInteger i = 0; i < 10; i++) {
        unichar c = [s characterAtIndex:i];
        BOOL dash = i == 4 || i == 7;
        if (dash ? c != '-' : !(c >= '0' && c <= '9')) return NO;
    }
    NSString *n = [s substringFromIndex:10];
    if (!n.length) return YES;
    int64_t v = 0;
    return [n characterAtIndex:0] == '-' && n.length > 1 && [n characterAtIndex:1] >= '0' && [n characterAtIndex:1] <= '9' &&
           GMParseInt([n substringFromIndex:1], &v) && v > 1;
}

BOOL GMInstallerLike(NSString *name)
{
    for (NSString *ext in @[ @".exe", @".bin", @".sh", @".pkg", @".dmg" ]) {
        if (GMHasSuffixFold(name, ext)) return YES;
    }
    return NO;
}

NSString *GMHumanBytes(int64_t n)
{
    static NSString *units[] = { @"B", @"KB", @"MB", @"GB", @"TB" };
    int u = 0;
    double v = (double)n;
    for (; v >= 1000 && u < 4; u++) v /= 1000;
    return u ? [NSString stringWithFormat:@"%.1f %@", v, units[u]] : [NSString stringWithFormat:@"%lld %@", (long long)n, units[u]];
}

// URLs

static BOOL GMAlnum(unsigned char c)
{
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9');
}

NSString *GMURLEncode(NSString *s)
{
    const unsigned char *c = (const unsigned char *)s.UTF8String;
    NSMutableString *r = [NSMutableString string];
    for (; *c; c++) {
        if (GMAlnum(*c) || *c == '-' || *c == '.' || *c == '_' || *c == '~') {
            [r appendFormat:@"%c", *c];
        } else {
            [r appendFormat:@"%%%02X", *c];
        }
    }
    return r;
}

static int GMHexValue(unsigned char c)
{
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

NSString *GMURLDecode(NSString *s, BOOL form)
{
    NSData *in = [s dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char *c = in.bytes;
    NSMutableData *out = [NSMutableData dataWithCapacity:in.length];
    for (NSUInteger i = 0; i < in.length; i++) {
        unsigned char b = c[i];
        if (b == '%' && i + 2 < in.length && GMHexValue(c[i + 1]) >= 0 && GMHexValue(c[i + 2]) >= 0) {
            b = (unsigned char)(GMHexValue(c[i + 1]) << 4 | GMHexValue(c[i + 2]));
            i += 2;
        } else if (b == '+' && form) {
            b = ' ';
        }
        [out appendBytes:&b length:1];
    }
    // Bytes that aren't UTF-8 stay as they were: never a name, since
    // GMSafeName refuses what doesn't decode
    return [[NSString alloc] initWithData:out encoding:NSUTF8StringEncoding] ?: @"";
}

NSString *GMQueryParam(NSString *url, NSString *name)
{
    NSRange q = [url rangeOfString:@"?"];
    if (q.location == NSNotFound) return nil;
    NSString *query = [url substringFromIndex:q.location + 1];
    NSRange hash = [query rangeOfString:@"#"];
    if (hash.location != NSNotFound) query = [query substringToIndex:hash.location];
    for (NSString *pair in [query componentsSeparatedByString:@"&"]) {
        NSRange eq = [pair rangeOfString:@"="];
        NSString *key = eq.location == NSNotFound ? pair : [pair substringToIndex:eq.location];
        if ([key isEqual:name]) return eq.location == NSNotFound ? @"" : [pair substringFromIndex:eq.location + 1];
    }
    return nil;
}

static NSString *GMURLPath(NSString *url)
{
    NSRange q = [url rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"?#"]];
    return q.location == NSNotFound ? url : [url substringToIndex:q.location];
}

NSString *GMURLBasename(NSString *url)
{
    NSString *path = GMURLPath(url);
    NSRange slash = [path rangeOfString:@"/" options:NSBackwardsSearch];
    return slash.location == NSNotFound ? path : [path substringFromIndex:slash.location + 1];
}

NSString *GMURLHost(NSString *url)
{
    if (![url hasPrefix:@"https://"]) return nil;
    NSString *rest = [url substringFromIndex:8];
    NSRange end = [rest rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/?:"]];
    return end.location == NSNotFound ? rest : [rest substringToIndex:end.location];
}

BOOL GMGOGHost(NSString *url)
{
    return [url hasPrefix:@"https://embed.gog.com/"] || [url hasPrefix:@"https://api.gog.com/"];
}

NSString *GMURLSlug(NSString *url)
{
    NSArray *parts = [url componentsSeparatedByString:@"/"];
    if (parts.count < 3 || [parts[0] length] || ![parts[1] isEqual:@"downloads"]) return nil;
    return parts[2];
}

// HTTP

NSString *GMHeader(NSString *headers, NSString *name)
{
    for (NSString *line in [headers componentsSeparatedByString:@"\n"]) {
        NSRange colon = [line rangeOfString:@":"];
        if (colon.location == NSNotFound) continue;
        if (GMEqualFold(GMTrim([line substringToIndex:colon.location]), name)) {
            return GMTrim([line substringFromIndex:colon.location + 1]);
        }
    }
    return nil;
}

GMContentRange GMParseContentRange(NSString *v)
{
    GMContentRange r = { 0, 0, 0, NO };
    v = GMTrim(v ?: @"");
    if (![v hasPrefix:@"bytes "]) return r;
    NSString *rest = [v substringFromIndex:6];
    NSRange dash = [rest rangeOfString:@"-"];
    NSRange slash = [rest rangeOfString:@"/"];
    if (dash.location == NSNotFound || slash.location == NSNotFound || slash.location < dash.location) return r;
    int64_t b = 0, e = 0, t = 0;
    BOOL ok = GMParseInt([rest substringToIndex:dash.location], &b) &&
              GMParseInt([rest substringWithRange:NSMakeRange(dash.location + 1, slash.location - dash.location - 1)], &e) &&
              GMParseInt([rest substringFromIndex:slash.location + 1], &t);
    r.ok = ok && b >= 0 && e >= b && t > e;
    r.begin = b;
    r.end = e;
    r.total = t;
    return r;
}

int64_t GMEpochDays(int64_t y, int64_t m, int64_t d)
{
    y -= m <= 2;
    int64_t era = (y >= 0 ? y : y - 399) / 400;
    int64_t yoe = y - era * 400;
    int64_t doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
    int64_t doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    return era * 146097 + doe - 719468;
}

typedef struct {
    int64_t year, month, day, hour, min, sec;
} GMCivil;

static GMCivil GMCivilOf(GMMillis ms)
{
    int64_t secs = (ms >= 0 ? ms : ms - 999) / 1000;
    int64_t days = (secs >= 0 ? secs : secs - 86399) / 86400;
    int64_t rem = secs - days * 86400;
    int64_t z = days + 719468;
    int64_t era = (z >= 0 ? z : z - 146096) / 146097;
    int64_t doe = z - era * 146097;
    int64_t yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    int64_t doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    int64_t mp = (5 * doy + 2) / 153;
    GMCivil c;
    c.day = doy - (153 * mp + 2) / 5 + 1;
    c.month = mp < 10 ? mp + 3 : mp - 9;
    c.year = yoe + era * 400 + (c.month <= 2);
    c.hour = rem / 3600;
    c.min = rem / 60 % 60;
    c.sec = rem % 60;
    return c;
}

NSString *GMISODate(GMMillis ms)
{
    GMCivil c = GMCivilOf(ms);
    return [NSString stringWithFormat:@"%04lld-%02lld-%02lld", (long long)c.year, (long long)c.month, (long long)c.day];
}

NSString *GMISOTime(GMMillis ms)
{
    GMCivil c = GMCivilOf(ms);
    return [NSString stringWithFormat:@"%04lld-%02lld-%02lldT%02lld:%02lld:%02lldZ", (long long)c.year, (long long)c.month,
                                      (long long)c.day, (long long)c.hour, (long long)c.min, (long long)c.sec];
}

GMMillis GMParseHTTPDate(NSString *v)
{
    static NSString *months = @"JanFebMarAprMayJunJulAugSepOctNovDec";
    v = GMTrim(v ?: @"");
    NSRange comma = [v rangeOfString:@","];
    if (comma.location == NSNotFound) return -1;
    NSMutableArray *f = [NSMutableArray array];
    for (NSString *w in [[v substringFromIndex:comma.location + 1] componentsSeparatedByString:@" "]) {
        if (w.length) [f addObject:w];
    }
    while (f.count < 5) [f addObject:@""];
    int64_t day = 0, year = 0, h = 0, mi = 0, se = 0;
    int mon = 0;
    for (int m = 0; m < 12; m++) {
        if ([f[1] isEqual:[months substringWithRange:NSMakeRange(3 * m, 3)]]) mon = m + 1;
    }
    NSArray *hms = [f[3] componentsSeparatedByString:@":"];
    if (hms.count != 3 || !GMParseInt(f[0], &day) || !GMParseInt(f[2], &year) || !mon || !GMParseInt(hms[0], &h) ||
        !GMParseInt(hms[1], &mi) || !GMParseInt(hms[2], &se) || ![f[4] isEqual:@"GMT"] || day < 1 || day > 31 || h < 0 || h > 23 ||
        mi < 0 || mi > 59 || se < 0 || se > 60) {
        return -1;
    }
    int64_t days = GMEpochDays(year, mon, day);
    return ((days * 24 + h) * 60 + mi) * 60000 + se * 1000;
}

int64_t GMRetryAfter(NSString *v, GMMillis now)
{
    int64_t n = 0;
    if (GMParseInt(GMTrim(v ?: @""), &n)) return n < 0 ? -1 : MIN(n, GMDay / 1000) * 1000;  // bounded before it is multiplied
    GMMillis at = GMParseHTTPDate(v);
    return at < 0 ? -1 : at > now ? at - now : 0;
}

NSString *GMValidator(NSString *headers)
{
    NSString *e = GMHeader(headers, @"ETag");
    return e.length ? e : GMHeader(headers, @"Last-Modified");
}

// XML

NSString *GMXMLUnescape(NSString *s)
{
    if ([s rangeOfString:@"&"].location == NSNotFound) return s;
    NSMutableString *r = [NSMutableString stringWithCapacity:s.length];
    NSArray *ents = @[ @"&amp;", @"&lt;", @"&gt;", @"&quot;", @"&apos;" ];
    NSArray *chars = @[ @"&", @"<", @">", @"\"", @"'" ];
    for (NSUInteger i = 0; i < s.length;) {
        BOOL done = NO;
        for (NSUInteger k = 0; k < ents.count && !done; k++) {
            NSString *e = ents[k];
            if (i + e.length <= s.length && [[s substringWithRange:NSMakeRange(i, e.length)] isEqual:e]) {
                [r appendString:chars[k]];
                i += e.length;
                done = YES;
            }
        }
        if (!done) {
            [r appendString:[s substringWithRange:NSMakeRange(i, 1)]];
            i++;
        }
    }
    return r;
}

NSString *GMTagAttr(NSString *tag, NSString *name)
{
    NSUInteger n = name.length;
    for (NSUInteger i = 0; i + n + 2 <= tag.length; i++) {
        if ((i == 0 || GMWhitespace([tag characterAtIndex:i - 1])) && [[tag substringWithRange:NSMakeRange(i, n)] isEqual:name] &&
            [tag characterAtIndex:i + n] == '=' && [tag characterAtIndex:i + n + 1] == '"') {
            NSString *rest = [tag substringFromIndex:i + n + 2];
            NSRange q = [rest rangeOfString:@"\""];
            return GMXMLUnescape(q.location == NSNotFound ? rest : [rest substringToIndex:q.location]);
        }
    }
    return nil;
}

NSString *GMXMLAttr(NSString *xml, NSString *name)
{
    NSRange lt = [xml rangeOfString:@"<"];
    if (lt.location == NSNotFound) return nil;
    NSString *rest = [xml substringFromIndex:lt.location + 1];
    NSRange gt = [rest rangeOfString:@">"];
    return GMTagAttr(gt.location == NSNotFound ? rest : [rest substringToIndex:gt.location], name);
}

BOOL GMIsHex32(NSString *s)
{
    if (s.length != 32) return NO;
    for (NSUInteger i = 0; i < 32; i++) {
        unichar c = GMLower([s characterAtIndex:i]);
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return NO;
    }
    return YES;
}

NSString *GMSquash(NSString *s)
{
    NSMutableString *r = [NSMutableString string];
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = GMLower([s characterAtIndex:i]);
        if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) [r appendFormat:@"%C", c];
    }
    return r;
}

int GMLikeness(NSString *a, NSString *b)
{
    if (a.length < 2 || b.length < 2) return a.length && [a isEqual:b] ? 100 : 0;
    NSCountedSet *pairs = [NSCountedSet set];
    for (NSUInteger i = 0; i + 1 < a.length; i++) [pairs addObject:[a substringWithRange:NSMakeRange(i, 2)]];
    NSUInteger common = 0;
    for (NSUInteger i = 0; i + 1 < b.length; i++) {
        NSString *p = [b substringWithRange:NSMakeRange(i, 2)];
        if ([pairs countForObject:p]) {
            [pairs removeObject:p];
            common++;
        }
    }
    return (int)(200 * common / (a.length - 1 + b.length - 1));
}

void GMSortStable(NSMutableArray *array, NSComparator compare)
{
    // A merge sort: the order of equals kept, and no block-taking
    // Foundation method (gnustep-base calls those not portable)
    NSUInteger n = array.count;
    if (n < 2) return;
    NSMutableArray *a = [array mutableCopy], *b = [array mutableCopy];
    for (NSUInteger width = 1; width < n; width *= 2) {
        for (NSUInteger lo = 0; lo < n; lo += 2 * width) {
            NSUInteger mid = MIN(lo + width, n), hi = MIN(lo + 2 * width, n), i = lo, j = mid, k = lo;
            while (i < mid && j < hi) b[k++] = compare(a[j], a[i]) == NSOrderedAscending ? a[j++] : a[i++];
            while (i < mid) b[k++] = a[i++];
            while (j < hi) b[k++] = a[j++];
        }
        NSMutableArray *t = a;
        a = b;
        b = t;
    }
    [array setArray:a];
}

static void GMFlatten(NSError *error, NSMutableArray *into)
{
    NSArray *each = error.userInfo[@"NSDetailedErrors"];
    if (!each.count) {
        [into addObject:error];
        return;
    }
    for (NSError *e in each) GMFlatten(e, into);
}

NSString *GMSaveFailure(NSError *error)
{
    NSMutableArray *each = [NSMutableArray array], *said = [NSMutableArray array];
    GMFlatten(error, each);
    for (NSError *e in each) {
        id object = e.userInfo[@"NSValidationErrorObject"];
        NSString *key = e.userInfo[@"NSValidationErrorKey"];
        NSString *entity = [object respondsToSelector:NSSelectorFromString(@"entity")] ? [object valueForKeyPath:@"entity.name"] : @"";
        [said addObject:[NSString stringWithFormat:@"%@%@%@: %@", entity, key ? @"." : @"", key ?: @"", e.localizedDescription]];
    }
    return [said componentsJoinedByString:@"; "];
}
