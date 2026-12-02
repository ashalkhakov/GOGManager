// This is free and unencumbered software released into the public domain.

#import "GMSession.h"

static NSString *const GMClientID = @"46899977096215655";
static NSString *const GMClientSecret = @"9d85c43b1482497dbbce61f6e4aa173a433796eeae2ca8c5f6129f2dc4de46d9";
NSString *const GMRedirectURI = @"https://embed.gog.com/on_login_success?origin=client";
NSString *const GMAuthURL = @"https://auth.gog.com/auth?client_id=46899977096215655"
                            @"&redirect_uri=https%3A%2F%2Fembed.gog.com%2Fon_login_success%3Forigin%3Dclient"
                            @"&response_type=code&layout=client2";

enum : int64_t {
    GMTokenMargin = 5 * GMMinute,  // renewed when this little is left
};

@implementation GMToken

+ (instancetype)tokenWithJSON:(NSData *)json now:(GMMillis)now
{
    if (!json) return nil;
    NSDictionary *d = [NSJSONSerialization JSONObjectWithData:json options:0 error:NULL];
    if (![d isKindOfClass:[NSDictionary class]]) return nil;
    id access = d[@"access_token"], refresh = d[@"refresh_token"], user = d[@"user_id"];
    if (![access isKindOfClass:[NSString class]] || ![refresh isKindOfClass:[NSString class]] || ![access length] || ![refresh length]) {
        return nil;
    }
    // A token too long to be one is taken as none
    if ([access length] > 4096 || [refresh length] > 4096) return nil;
    GMToken *t = [[self alloc] init];
    t.access = access;
    t.refresh = refresh;
    t.userID = [user isKindOfClass:[NSString class]] ? user : [user isKindOfClass:[NSNumber class]] ? [user stringValue] : @"";
    id abs = d[@"gogmanager_expires"] ?: d[@"magog_expires"], rel = d[@"expires_in"];
    // expires_in bounded (0 to a year) before it is multiplied
    int64_t in = [rel isKindOfClass:[NSNumber class]] ? MIN(MAX([rel longLongValue], 0), 365 * GMDay / 1000) : 0;
    t.expires = [abs isKindOfClass:[NSNumber class]] && [abs longLongValue] ? [abs longLongValue] : now + in * 1000;
    return t;
}

- (NSData *)JSON
{
    NSDictionary *d = @{ @"access_token": _access, @"refresh_token": _refresh, @"user_id": _userID ?: @"", @"gogmanager_expires": @(_expires) };
    NSMutableData *data = [[NSJSONSerialization dataWithJSONObject:d options:0 error:NULL] mutableCopy];
    [data appendBytes:"\n" length:1];
    return data;
}

- (id)copyWithZone:(NSZone *)zone
{
    GMToken *t = [[GMToken alloc] init];
    t.access = _access;
    t.refresh = _refresh;
    t.userID = _userID;
    t.expires = _expires;
    return t;
}

@end

NSString *GMLoginCode(NSString *text)
{
    text = GMTrim(text);
    if (![text hasPrefix:@"https://embed.gog.com/on_login_success"] && ![text hasPrefix:@"https://www.gog.com/on_login_success"]) return nil;
    NSString *code = GMQueryParam(text, @"code");
    if (!code.length || code.length > 1024) return nil;
    return GMURLDecode(code, YES);
}

@implementation GMSession {
    NSLock *_renewing;     // one renewal at a time
    GMToken *_token;
    NSInteger _requests;
}

- (instancetype)initWithFolder:(NSString *)folder
{
    if ((self = [super init])) {
        _folder = [folder copy];
        _renewing = [[NSLock alloc] init];
        _token = [self readToken];
    }
    return self;
}

- (NSString *)tokenPath
{
    return [_folder stringByAppendingPathComponent:@"token.json"];
}

- (GMToken *)readToken
{
    return [GMToken tokenWithJSON:[NSData dataWithContentsOfFile:[self tokenPath]] now:GMNow()];
}

- (GMToken *)token
{
    @synchronized(self) {
        return _token;
    }
}

- (void)adopt:(GMToken *)token problem:(NSString *)problem
{
    @synchronized(self) {
        _token = [token copy];
    }
    void (^changed)(GMToken *, NSString *) = self.changed;
    if (changed) changed(token, problem);
}

- (NSInteger)requests
{
    @synchronized(self) {
        return _requests;
    }
}

- (void)countRequest
{
    @synchronized(self) {
        _requests++;
    }
}

/* Written whole, or not at all; retried briefly. */
- (BOOL)write:(NSData *)data to:(NSString *)path
{
    [[NSFileManager defaultManager] createDirectoryAtPath:_folder withIntermediateDirectories:YES attributes:nil error:NULL];
    for (int i = 0; i < 20; i++) {
        if (i) [NSThread sleepForTimeInterval:0.05];
        if ([data writeToFile:path options:NSDataWritingAtomic error:NULL]) {
#ifndef _WIN32
            [[NSFileManager defaultManager] setAttributes:@{ NSFilePosixPermissions: @0600 } ofItemAtPath:path error:NULL];
#endif
            return YES;
        }
    }
    return NO;
}

/* Exchange a code (authorization_code) or a refresh token
   (refresh_token) for a new token, saving nothing. */
- (GMToken *)tokenForGrant:(NSString *)grant value:(NSString *)value revoked:(BOOL *)revoked error:(NSString **)error cancel:(GMCancel *)cancel
{
    NSMutableString *u = [NSMutableString stringWithFormat:@"https://auth.gog.com/token?client_id=%@&client_secret=%@&grant_type=%@",
                                                          GMClientID, GMClientSecret, grant];
    if ([grant isEqual:@"authorization_code"]) {
        [u appendFormat:@"&code=%@&redirect_uri=%@", GMURLEncode(value), GMURLEncode(GMRedirectURI)];
    } else {
        [u appendFormat:@"&refresh_token=%@", GMURLEncode(value)];
    }
    [self countRequest];
    GMHTTPResponse *r = [GMHTTP get:u headers:nil maxBytes:1 << 16 cancel:cancel];
    if (r.error) {
        *error = [@"token request failed: " stringByAppendingString:r.error];
        return nil;
    }
    if (r.status != 200) {
        NSDictionary *d = [NSJSONSerialization JSONObjectWithData:r.body options:0 error:NULL];
        id e = [d isKindOfClass:[NSDictionary class]] ? d[@"error"] : nil;
        e = [e isKindOfClass:[NSString class]] ? e : nil;
        if (revoked) *revoked = [e isEqual:@"invalid_grant"];
        *error = [NSString stringWithFormat:@"token request failed: HTTP status %ld%@", (long)r.status,
                                            [e length] && GMSafeName(e) ? [NSString stringWithFormat:@" (%@)", e] : @""];
        return nil;
    }
    GMToken *t = [GMToken tokenWithJSON:r.body now:GMNow()];
    if (!t) *error = @"token response lacks a token";
    return t;
}

- (NSString *)signInWithCode:(NSString *)codeOrAddress cancel:(GMCancel *)cancel
{
    NSString *code = GMLoginCode(codeOrAddress) ?: GMTrim(codeOrAddress);
    if (!code.length || code.length > 1024) return @"not a sign-in code or GOG's landing address";
    [_renewing lock];
    NSString *error = nil;
    GMToken *t = [self tokenForGrant:@"authorization_code" value:code revoked:NULL error:&error cancel:cancel];
    if (t) {
        [self adopt:t problem:nil];
        if (![self write:t.JSON to:[self tokenPath]]) error = @"could not save the token";
    }
    [_renewing unlock];
    return error;
}

- (void)signOut
{
    [_renewing lock];
    [[NSFileManager defaultManager] removeItemAtPath:[self tokenPath] error:NULL];
    [self adopt:nil problem:nil];
    [_renewing unlock];
}

- (NSString *)renewSeen:(NSString *)seen cancel:(GMCancel *)cancel
{
    [_renewing lock];
    GMMillis now = GMNow();
    GMToken *cur = self.token;
    if (seen && cur && ![cur.access isEqual:seen] && cur.expires - now > GMTokenMargin) {
        [_renewing unlock];
        return nil;  // another caller renewed it meanwhile
    }
    // The file's refresh token, never one only in memory, which may be stale
    NSData *saved = [NSData dataWithContentsOfFile:[self tokenPath]];
    GMToken *t = [GMToken tokenWithJSON:saved now:now];
    NSString *error = nil;
    if (!t) {
        [self adopt:nil problem:@"not signed in"];
        error = @"not signed in";
    } else if (![t.access isEqual:seen] && t.expires - now > GMTokenMargin) {
        [self adopt:t problem:nil];
    } else {
        BOOL revoked = NO;
        GMToken *n = [self tokenForGrant:@"refresh_token" value:t.refresh revoked:&revoked error:&error cancel:cancel];
        if (revoked) {
            // Set aside, never lost: GOG no longer takes it
            NSString *aside = [_folder stringByAppendingPathComponent:[NSString stringWithFormat:@"token-revoked-%lld.json", (long long)now]];
            error = @"GOG ended the session: sign in again";
            if (![self write:saved to:aside]) {
                error = @"GOG ended the session, and token.json could not be set aside";
            } else {
                [[NSFileManager defaultManager] removeItemAtPath:[self tokenPath] error:NULL];
            }
            [self adopt:nil problem:error];
        } else if (n) {
            [self adopt:n problem:nil];  // in use even if it can't be saved
            if (![self write:n.JSON to:[self tokenPath]]) error = @"could not save the token";
        }
        // else perhaps only for now: token.json is untouched
    }
    [_renewing unlock];
    return error;
}

- (GMHTTPResponse *)get:(NSString *)url maxBytes:(NSUInteger)maxBytes cancel:(GMCancel *)cancel
{
    GMHTTPResponse *r = nil;
    if (!GMGOGHost(url)) {
        r = [[GMHTTPResponse alloc] init];
        r.kind = GMHTTPInvalid;
        r.error = @"refusing to send the token outside gog.com";
        return r;
    }
    for (int attempt = 0; attempt < 2; attempt++) {
        GMToken *t = self.token;
        if (!_noRenew && t && t.expires - GMNow() < GMTokenMargin) {
            [self renewSeen:t.access cancel:cancel];
            t = self.token;
        }
        if (!t) {
            r = [[GMHTTPResponse alloc] init];
            r.kind = GMHTTPInvalid;
            r.error = @"not signed in";
            return r;
        }
        [self countRequest];
        r = [GMHTTP get:url headers:@{ @"Authorization": [@"Bearer " stringByAppendingString:t.access] } maxBytes:maxBytes cancel:cancel];
        if (r.error || r.status != 401 || attempt || _noRenew) return r;
        // Once more with a new token
        [self renewSeen:t.access cancel:cancel];
        GMToken *n = self.token;
        if (!n || [n.access isEqual:t.access]) return r;
    }
    return r;
}

@end
