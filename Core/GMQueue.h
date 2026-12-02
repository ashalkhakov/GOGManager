// GMQueue: the download queue of an installers folder, and its
// coordinator. The queue holds installer sets and single files as items
// (QueueItem), their files as members (Download, each with its durable
// record), in the store. Item ids are never reused.
//
// A pump starts jobs while there is room (the settings' parallel
// downloads, 3 by default, at most 6), and applies their outcomes as they
// come, one at a time on the coordinator's own queue:
//
//   queued -> checking (parts present are hashed: identical ones are
//   kept) -> Galaxy's partials taken over, when asked -> active (each
//   part fetched, then read back and staged in !Temp) -> staged ->
//   finalizing (placed; a reissue's old file into old/<date>/) -> done
//
// held: waiting on its own (the CDN asked, the re-resolve budget, Galaxy
// running where it would write); blocked: needs the user (why says);
// failed: retries exhausted, partials kept for a retry. Five network
// failures in a row hold every download, then one probe every 2 minutes.
// An item left active by an unclean exit is reconciled with the disk
// before anything else.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMFinalize.h"
#import "GMStore.h"
#import "GMModel.h"

NS_ASSUME_NONNULL_BEGIN

// What adding sets did.
@interface GMAddSum : NSObject
@property (nonatomic) NSInteger items, files, checks, queued, resumed, blocked, adopted;
@property (nonatomic) NSInteger galaxy, unresolved, guessed, outside, removing, notGalaxy;
@property (nonatomic) int64_t bytes;
- (NSString *)summary;
@end

@interface GMQueue : NSObject

- (instancetype)initWithStore:(GMStore *)store gog:(GMGOG *)gog dataFolder:(NSString *)dataFolder;

// Told on the coordinator's queue when items changed state; finished
// says an item was placed (the folder is to be scanned again).
@property (nonatomic, copy, nullable) void (^changed)(BOOL finished);
// When changed is told: other jobs still run, or items wait to (the queue
// still works, so a folder scan can wait for it).
@property (atomic, readonly) BOOL working;
// The tests' slow CDN: bytes a second per transfer.
@property (nonatomic) int64_t rate;

- (void)start;
- (void)stop;  // every job stopped, waited for

// Sets (FileSet object ids) to fetch: their files the view says to fetch,
// those present but unverified checked first. anyFile: files outside the
// filter too. adopt: Galaxy's partials of them taken over.
- (GMAddSum *)addSets:(NSArray<NSManagedObjectID *> *)sets anyFile:(BOOL)anyFile adopt:(BOOL)adopt;

- (void)pauseAll:(BOOL)on;
@property (nonatomic, readonly) BOOL paused;
- (BOOL)pauseItem:(int64_t)itemID on:(BOOL)on;
// Its own files discarded, then gone; nil, or why not.
- (nullable NSString *)removeItem:(int64_t)itemID;
- (BOOL)retryItem:(int64_t)itemID;
- (NSInteger)clearDone;
// Hash a file in place against GOG's MD5 (and its chunks), recording the
// result on the file: its category follows (Reissue when it differs).
- (void)verifyFile:(NSManagedObjectID *)fileID;

// Wait until nothing is running or due (the tests).
- (BOOL)waitIdle:(NSTimeInterval)timeout;

@end

NS_ASSUME_NONNULL_END
