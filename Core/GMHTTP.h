// GMHTTP: one HTTPS request at a time per caller, on NSURLSession, as the
// core needs them: synchronous (any thread but the main one), redirects
// reported and never followed, the body streamed to a block or collected
// up to a limit, and stoppable from another thread.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, GMHTTPKind) {
    GMHTTPOK,          // an answer came, whatever its status
    GMHTTPCancelled,   // stopped by GMCancel
    GMHTTPConnect,     // no connection, a timeout, the line dropped
    GMHTTPTrust,       // the certificate was refused
    GMHTTPIO,          // anything else on the way
    GMHTTPInvalid,     // a request that can't be made, or an answer that makes no sense
};

// Stops what is in flight under it, from any thread, and anything started
// under it afterwards.
@interface GMCancel : NSObject
@property (atomic, readonly) BOOL stopped;
- (void)stop;
@end

@interface GMHTTPResponse : NSObject
@property (nonatomic) GMHTTPKind kind;
@property (nonatomic) NSInteger status;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *headers;
@property (nonatomic, copy, nullable) NSString *location;  // of a redirect, resolved against the request's URL
@property (nonatomic, strong) NSData *body;                // empty, never nil, once answered
@property (nonatomic, copy, nullable) NSString *error;     // nil on success, including non-2xx statuses
@property (nonatomic) BOOL tooLarge;
// By case-insensitive name.
- (nullable NSString *)header:(NSString *)name;
@end

// Called with each piece of the body as it comes: NO stops the request
// (GMHTTPCancelled). The response's status and headers are set before
// the first call.
typedef BOOL (^GMHTTPSink)(GMHTTPResponse *response, NSData *data);

@interface GMHTTP : NSObject

// For the tests' fake GOG (Tests/fake-gog.py) only: every https URL
// https://<host>/<path> is asked of <base>/<host>/<path> instead (base
// http://127.0.0.1:<port>). Read from GM_FAKE_GOG at first use too.
+ (void)setFakeBase:(nullable NSString *)base;
+ (nullable NSString *)fakeBase;

// The whole response, at most maxBytes of body (tooLarge past that).
// Unless raw, a compressed answer is asked for and decoded.
+ (GMHTTPResponse *)request:(NSURLRequest *)request maxBytes:(NSUInteger)maxBytes cancel:(nullable GMCancel *)cancel;
+ (GMHTTPResponse *)get:(NSString *)url headers:(nullable NSDictionary *)headers maxBytes:(NSUInteger)maxBytes cancel:(nullable GMCancel *)cancel;
+ (GMHTTPResponse *)head:(NSString *)url cancel:(nullable GMCancel *)cancel;
// The body to sink, nothing kept.
+ (GMHTTPResponse *)request:(NSURLRequest *)request sink:(GMHTTPSink)sink cancel:(nullable GMCancel *)cancel;
// The same of a gogmanager-server, at the address the user gave: http too.
+ (GMHTTPResponse *)requestOfServer:(NSURLRequest *)request sink:(GMHTTPSink)sink cancel:(nullable GMCancel *)cancel;

@end

NS_ASSUME_NONNULL_END
