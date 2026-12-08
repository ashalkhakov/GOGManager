// This is free and unencumbered software released into the public domain.

#import "GMRegistry.h"
#import "GMBase.h"
#ifdef _WIN32
#include <windows.h>
#endif

@interface GMRegistryKey ()
@property (nonatomic) BOOL found, missing;
@property (nonatomic, copy) NSArray<NSString *> *subkeys;
@property (nonatomic, copy) NSDictionary<NSString *, id> *values;
@end

@implementation GMRegistryKey

- (id)valueNamed:(NSString *)name
{
    for (NSString *k in _values)
        if (GMEqualFold(k, name)) return _values[k];
    return nil;
}

- (NSString *)text:(NSString *)name
{
    id v = [self valueNamed:name];
    return [v isKindOfClass:[NSString class]] ? GMTrim(v) : nil;
}

- (int64_t)number:(NSString *)name
{
    id v = [self valueNamed:name];
    return [v isKindOfClass:[NSNumber class]] ? [v longLongValue] : -1;
}

@end

@implementation GMRegistry {
    NSMutableDictionary<NSString *, NSDictionary *> *_fake;
}

+ (instancetype)system
{
#ifdef _WIN32
    return [[self alloc] init];
#else
    return nil;
#endif
}

+ (instancetype)standInAt:(NSURL *)file
{
    GMRegistry *r = [[self alloc] init];
    r->_standInFile = file;
    NSData *data = [NSData dataWithContentsOfURL:file];
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : @{};
    if (![json isKindOfClass:[NSDictionary class]]) return nil;
    r->_fake = [json mutableCopy];
    return r;
}

- (GMRegistryKey *)fakeKeyAt:(NSString *)path
{
    GMRegistryKey *r = [[GMRegistryKey alloc] init];
    NSMutableArray *subs = [NSMutableArray array];
    for (NSString *name in _fake) {
        if (GMEqualFold(name, path)) {
            r.found = YES;
            id v = _fake[name];
            r.values = [v isKindOfClass:[NSDictionary class]] ? v : @{};
        } else if (name.length > path.length && [name characterAtIndex:path.length] == '\\' &&
                   GMEqualFold([name substringToIndex:path.length], path)) {
            r.found = YES;
            NSString *sub = [[name substringFromIndex:path.length + 1] componentsSeparatedByString:@"\\"][0];
            BOOL dup = NO;
            for (NSString *s in subs) dup |= GMEqualFold(s, sub);
            if (!dup) [subs addObject:sub];
        }
    }
    r.subkeys = subs;
    r.missing = !r.found;
    if (!r.values) r.values = @{};
    return r;
}

- (BOOL)setKey:(NSString *)path values:(NSDictionary *)values
{
    if (!_standInFile) return NO;
    for (NSString *name in [_fake allKeys])
        if (GMEqualFold(name, path)) [_fake removeObjectForKey:name];
    if (values) _fake[path] = values;
    NSData *data = [NSJSONSerialization dataWithJSONObject:_fake options:NSJSONWritingPrettyPrinted error:NULL];
    return [data writeToURL:_standInFile atomically:YES];
}

#ifdef _WIN32
static NSString *GMWide(const wchar_t *w, size_t n)
{
    return [[NSString alloc] initWithBytes:w length:n * sizeof(wchar_t) encoding:NSUTF16LittleEndianStringEncoding] ?: @"";
}

- (GMRegistryKey *)systemKeyAt:(NSString *)path
{
    GMRegistryKey *r = [[GMRegistryKey alloc] init];
    r.subkeys = @[];
    r.values = @{};
    NSData *wpath = [path dataUsingEncoding:NSUTF16LittleEndianStringEncoding];
    NSMutableData *z = [wpath mutableCopy];
    [z appendBytes:"\0\0" length:2];
    HKEY k;
    LONG e = RegOpenKeyExW(HKEY_LOCAL_MACHINE, z.bytes, 0, KEY_READ | KEY_WOW64_32KEY, &k);
    if (e != ERROR_SUCCESS) {
        r.missing = e == ERROR_FILE_NOT_FOUND;
        return r;
    }
    r.found = YES;
    NSMutableArray *subs = [NSMutableArray array];
    wchar_t name[256];
    for (DWORD i = 0;; i++) {
        DWORD n = 256;
        if (RegEnumKeyExW(k, i, name, &n, NULL, NULL, NULL, NULL) != ERROR_SUCCESS) break;
        [subs addObject:GMWide(name, n)];
    }
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    for (DWORD i = 0;; i++) {
        wchar_t vname[16384];
        DWORD n = 16384, type = 0, size = 0;
        if (RegEnumValueW(k, i, vname, &n, NULL, &type, NULL, &size) != ERROR_SUCCESS) break;
        NSMutableData *buf = [NSMutableData dataWithLength:size + 4];
        n = 16384;
        DWORD got = size;
        if (RegEnumValueW(k, i, vname, &n, NULL, &type, buf.mutableBytes, &got) != ERROR_SUCCESS) continue;
        NSString *key = GMWide(vname, n);
        if (type == REG_SZ || type == REG_EXPAND_SZ) {
            size_t chars = got / sizeof(wchar_t);
            const wchar_t *w = buf.bytes;
            while (chars && !w[chars - 1]) chars--;
            values[key] = GMWide(w, chars);
        } else if (type == REG_DWORD && got >= 4) {
            values[key] = @(*(const uint32_t *)buf.bytes);
        } else if (type == REG_QWORD && got >= 8) {
            values[key] = @(*(const uint64_t *)buf.bytes);
        }
    }
    RegCloseKey(k);
    r.subkeys = subs;
    r.values = values;
    return r;
}
#endif

- (GMRegistryKey *)keyAt:(NSString *)path
{
    if (_fake) return [self fakeKeyAt:path];
#ifdef _WIN32
    return [self systemKeyAt:path];
#else
    return [self fakeKeyAt:path];
#endif
}

@end
