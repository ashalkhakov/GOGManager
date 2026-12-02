// GMGOG: GOG's API, as the sync and the downloads ask it, from any thread
// and off any Core Data context: plain values in and out, applied to the
// store by the caller. See docs/gog-notes.md for what is known of it.
//
// Resolving a download: its manualUrl (with the token) redirects once to
// a signed CDN URL whose last component is the file name. Installers have
// a checksum XML beside that URL (+ ".xml") with the exact size, the MD5
// and an MD5 per 10 MiB chunk. Extras have none: their size comes from a
// HEAD at the CDN.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMSession.h"
#import "GMChecksum.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *GMListingURL(int64_t page);  // from 1
FOUNDATION_EXPORT NSString *GMDetailsURL(int64_t gogID);
FOUNDATION_EXPORT NSString *GMV2GameURL(int64_t gogID);
FOUNDATION_EXPORT NSString *const GMOwnedURL;
// A file's checksum XML beside it: ".xml" before any query.
FOUNDATION_EXPORT NSString *GMChecksumURL(NSString *url);
// Whether an icon's address is one of GOG's image servers, over https,
// a PNG (https://images-N.gog-statics.com/...png): only those are fetched.
FOUNDATION_EXPORT BOOL GMIconURLAllowed(NSString *_Nullable url);
// Whether data is a PNG, by its signature.
FOUNDATION_EXPORT BOOL GMIsPNG(NSData *_Nullable data);

enum : NSUInteger { GMAPIMax = 1 << 23 };  // bytes of one API response

// One JSON answer of GOG's API, or why not ("URL: why").
@interface GMAnswer : NSObject
@property (nonatomic, strong, nullable) id JSON;
@property (nonatomic, copy, nullable) NSString *error;
@property (nonatomic) NSInteger status;  // GOG's, when it failed with one
@end

// What resolving one manualUrl found.
@interface GMResolved : NSObject
@property (nonatomic, copy, nullable) NSString *filename;
@property (nonatomic, copy, nullable) NSString *md5;     // of the whole file, from the checksum XML
@property (nonatomic) int64_t bytes;                     // exact size, or -1 if unknown
@property (nonatomic) int32_t chunks;
@property (nonatomic, copy, nullable) NSString *built;   // the XML's timestamp
@property (nonatomic, strong, nullable) NSData *xml;     // to keep, by md5
@property (nonatomic, copy, nullable) NSString *error;
@property (nonatomic) BOOL nameOnly;  // only the name is known
@property (nonatomic) BOOL gone;      // GOG has no file to name (403, 404, 410): recorded
@property (nonatomic) BOOL ok;        // recorded
@property (nonatomic) BOOL keepName;  // failed after the CDN named it: record the name alone, unless a record stands
@end

// How a failed request is handled.
typedef NS_ENUM(NSInteger, GMFail) {
    GMFailNone,     // it didn't fail
    GMFailRetry,    // transient: back off and try again
    GMFailResolve,  // the signed address expired: resolve it again
    GMFailGone,     // GOG no longer offers it
    GMFailRange,    // 416: the file isn't what it was
    GMFailHold,     // 429: wait as told
    GMFailFatal,    // trying again won't help
    GMFailStop,     // stopped
};
FOUNDATION_EXPORT GMFail GMFailOf(NSInteger status, GMHTTPKind kind);

// What the CDN says about a file just before downloading it.
@interface GMCDN : NSObject
@property (nonatomic, copy, nullable) NSString *url;  // signed: never written anywhere
@property (nonatomic, strong, nullable) GMChecksum *checksum;
@property (nonatomic, strong, nullable) NSData *xml;
@property (nonatomic) int64_t total;                   // HEAD's Content-Length, -1 if unknown
@property (nonatomic, copy, nullable) NSString *validator;
@property (nonatomic) NSInteger status;
@property (nonatomic) GMFail fail;
@property (nonatomic, copy, nullable) NSString *error;
@property (nonatomic) BOOL ok;
@end

@interface GMGOG : NSObject

- (instancetype)initWithSession:(GMSession *)session;
@property (nonatomic, readonly, strong) GMSession *session;

- (GMAnswer *)getJSON:(NSString *)url cancel:(nullable GMCancel *)cancel;

// Resolve a manualUrl. nameOnly: one request, the name alone. previous is
// the record standing (bytes kept over a failed HEAD), or nil.
- (GMResolved *)resolve:(NSString *)manualURL extra:(BOOL)extra nameOnly:(BOOL)nameOnly
          previousBytes:(int64_t)previousBytes previousName:(nullable NSString *)previousName cancel:(nullable GMCancel *)cancel;

// Resolve a manualUrl to its signed CDN address, which must name
// filename, and fetch its checksum XML: through embed.gog.com with the
// token, then at most 3 more redirects without it.
- (GMCDN *)cdn:(NSString *)manualURL filename:(NSString *)filename cancel:(nullable GMCancel *)cancel;

// Icons of up to 50 products (no token): id to https URL.
- (NSDictionary<NSNumber *, NSString *> *)iconsOf:(NSArray<NSNumber *> *)ids error:(NSString *_Nullable *_Nullable)error cancel:(nullable GMCancel *)cancel;

@end

NS_ASSUME_NONNULL_END
