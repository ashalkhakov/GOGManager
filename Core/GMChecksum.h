// GMChecksum: GOG's checksum XML of an installer, beside its signed CDN
// URL (+ ".xml"): the exact size, the MD5, and an MD5 per 10 MiB chunk.
//
//   <file name= available="1" notavailablemsg= md5= chunks= timestamp=
//         total_size=> <chunk id= from= to= method="md5">md5</chunk>... </file>
//
// "to" is inclusive; every chunk is 10 MiB but the last, and together
// they cover the file exactly. Anything else is refused.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

enum : int64_t { GMChunkSize = 10 << 20 };

@interface GMChunk : NSObject
@property (nonatomic) int64_t from;
@property (nonatomic) int64_t to;  // inclusive
@property (nonatomic, copy) NSString *md5;
@end

@interface GMChecksum : NSObject
@property (nonatomic, copy, nullable) NSString *name;
@property (nonatomic, copy, nullable) NSString *md5;
@property (nonatomic, copy, nullable) NSString *timestamp;  // when GOG built the file
@property (nonatomic) int64_t size;
@property (nonatomic, copy) NSArray<GMChunk *> *chunks;
@property (nonatomic) BOOL offered;  // available="1"
@property (nonatomic) BOOL valid;    // well formed, whether offered or not
@property (nonatomic, copy, nullable) NSString *error;  // nil when valid and offered
+ (instancetype)checksumWithXML:(nullable NSData *)xml;
// The XML parser set up, on the main thread, before any checksum is read
// on another: GNUstep sets libxml2 up on the main thread, and a reader on
// another waits for it there.
+ (void)prepare;
@end

NS_ASSUME_NONNULL_END
