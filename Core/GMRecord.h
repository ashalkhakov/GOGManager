// GMRecord: the durable record of one file of a queue item (a Download's
// record, JSON in the store, and its sidecar beside the partial): what the
// transfer, the read-back and finalize found, so a restart goes on from
// there.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMFolder.h"

NS_ASSUME_NONNULL_BEGIN

// The durable record of one file of a queue item.
@interface GMRecord : NSObject
@property (nonatomic) int64_t item;
@property (nonatomic) int32_t member;
@property (nonatomic) int64_t game;
@property (nonatomic, copy) NSString *file;      // its name in the game folder
@property (nonatomic, copy) NSString *url;       // its manualUrl
@property (nonatomic) int64_t bytes;             // expected size
@property (nonatomic, copy, nullable) NSString *md5;
@property (nonatomic) GMFileID part;             // .gogmanager-…d, then .download
@property (nonatomic) GMFileID statefile;        // .gogmanager-…s, then .state
@property (nonatomic) GMFileID staged;           // the finished file in !Temp, then placed
@property (nonatomic, copy, nullable) NSString *partName;  // its own temporary name
@property (nonatomic) int64_t mtime;
@property (nonatomic, copy) NSArray<NSString *> *dirs;     // made by its fetch, outermost first
@property (nonatomic, copy) NSArray<NSString *> *dirIDs;   // and their identities
@property (nonatomic, copy, nullable) NSString *validator; // no XML: the CDN's, at the first response
@property (nonatomic, copy, nullable) NSString *host;
@property (nonatomic, copy, nullable) NSString *candMD5;   // a 32-hex ETag
@property (nonatomic, copy, nullable) NSString *chunkMD5s; // no XML: per chunk, as received
@property (nonatomic, copy, nullable) NSString *gotMD5;    // the read-back's
@property (nonatomic) int64_t fetched;
@property (nonatomic, copy) NSArray<NSNumber *> *resolves; // recent re-resolves (ms)
@property (nonatomic) int64_t heldUntil;
@property (nonatomic) int32_t tries;
@property (nonatomic) int32_t rounds;
@property (nonatomic) BOOL restarted;
@property (nonatomic) BOOL adopted;  // Galaxy began the partial: never removed
+ (nullable instancetype)recordWithJSON:(NSString *)json;
- (NSString *)JSON;
@end

FOUNDATION_EXPORT NSString *GMFileIDString(GMFileID id);
FOUNDATION_EXPORT GMFileID GMFileIDFromString(NSString *_Nullable s);

NS_ASSUME_NONNULL_END
