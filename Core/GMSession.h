// GMSession: signed in to GOG, as GOG Galaxy's client (GOG issues no
// credentials to anyone else, so every tool signs in as Galaxy). Galaxy's
// client may only land on a page on embed.gog.com, never on a local
// listener: the user signs in in a browser and hands over that page's
// address (the desktop app picks it up from the clipboard), whose code is
// exchanged for a token here.
//
// The token is kept in token.json in the data folder, written whole
// (atomically) each time GOG issues one, since the refresh token it
// replaced may no longer work. Renewal happens once for everyone: callers
// on any thread take turns, and one finding the token already renewed
// since the one that failed takes that. A token GOG refuses
// (invalid_grant) is set aside as token-revoked-<ms>.json, never lost.
// The token is sent only to embed.gog.com and api.gog.com (GMGOGHost).
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMHTTP.h"
#import "GMBase.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const GMAuthURL;      // where the user signs in
FOUNDATION_EXPORT NSString *const GMRedirectURI;  // the page GOG lands on

@interface GMToken : NSObject <NSCopying>
@property (nonatomic, copy) NSString *access;
@property (nonatomic, copy) NSString *refresh;
@property (nonatomic, copy) NSString *userID;
@property (nonatomic) GMMillis expires;
+ (nullable instancetype)tokenWithJSON:(nullable NSData *)json now:(GMMillis)now;
- (NSData *)JSON;
@end

// The login code in the address of the page GOG lands on after signing
// in, or nil if text isn't one (or its code is implausibly long).
FOUNDATION_EXPORT NSString *_Nullable GMLoginCode(NSString *text);

@interface GMSession : NSObject

// token.json and what is set aside, in folder (made when first written).
- (instancetype)initWithFolder:(NSString *)folder;
@property (nonatomic, readonly, copy) NSString *folder;

// The token as of now, nil when signed out; read from token.json first.
@property (atomic, readonly, nullable) GMToken *token;
@property (atomic) BOOL noRenew;                  // never renew (a scan)
@property (atomic, readonly) NSInteger requests;  // made to GOG so far
- (void)countRequest;

// Exchange a login code (or the whole landing address) for a token, and
// save it. Nil on success, else why not.
- (nullable NSString *)signInWithCode:(NSString *)codeOrAddress cancel:(nullable GMCancel *)cancel;
- (void)signOut;
// Renew the token unless it already changed from seen (the one that
// failed, or nil) and has time left. Nil on success, else why not.
- (nullable NSString *)renewSeen:(nullable NSString *)seen cancel:(nullable GMCancel *)cancel;

// An authorized GET to embed.gog.com or api.gog.com, renewed first when
// about to expire and once more on a 401. Callable from any thread.
- (GMHTTPResponse *)get:(NSString *)url maxBytes:(NSUInteger)maxBytes cancel:(nullable GMCancel *)cancel;

// Told whenever the token changes (signed in, renewed, signed out),
// on the thread that changed it.
@property (atomic, copy, nullable) void (^changed)(GMToken *_Nullable token, NSString *_Nullable problem);

@end

NS_ASSUME_NONNULL_END
