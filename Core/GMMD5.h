// GMMD5: MD5 (RFC 1321), incremental, for checking downloads against
// GOG's checksum XML and the CDN's ETags. Foundation has none on every
// platform (CommonCrypto is Apple's), so this is magog's md5.cpp.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface GMMD5 : NSObject
- (void)update:(const void *)bytes length:(NSUInteger)length;
- (void)updateWithData:(NSData *)data;
// Lowercase hex, as GOG writes it. The object is done with after.
- (NSString *)hexDigest;
+ (NSString *)hexOfData:(NSData *)data;
// Of a file's bytes [from, from+length), or nil if they can't be read.
+ (nullable NSString *)hexOfFile:(NSString *)path from:(int64_t)from length:(int64_t)length;
@end

NS_ASSUME_NONNULL_END
