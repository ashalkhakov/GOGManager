// GMQueueItem: an installer set (or one file) of one game in the download
// queue: its members are its files.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMEntity.h"
#import "GMBase.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(int16_t, GMItemState) {
    GMItemQueued,      // waiting
    GMItemChecking,    // its present parts are being checked
    GMItemActive,      // downloading
    GMItemHeld,        // waiting until heldUntil, on its own
    GMItemStaged,      // every needed part staged, to finalize
    GMItemFinalizing,
    GMItemDone,
    GMItemPaused,      // by the user
    GMItemFailed,      // retries exhausted: partials kept
    GMItemBlocked,     // needs the user: why says
};

FOUNDATION_EXPORT NSString *GMItemStateName(GMItemState s);

@interface GMQueueItem : GMEntity
// Its files, member by member.
@property (nonatomic, readonly) NSArray<GMDownload *> *orderedMembers;
// The items fetching files it left to them (shares: their ids).
@property (nonatomic, copy) NSSet<NSNumber *> *sharedWith;
// Placed: nothing left to do.
@property (nonatomic, readonly) BOOL finished;
// The queue's state in words, for the status line: what is downloading,
// or that it is paused; nil when nothing is left.
+ (nullable NSString *)statusOf:(NSArray<GMQueueItem *> *)items allPaused:(BOOL)paused;
// Whether the queue has a game's downloads still to finish.
// Every item, by id.
+ (NSArray<GMQueueItem *> *)allIn:(NSManagedObjectContext *)context;
+ (BOOL)anyUnfinishedOfGame:(int64_t)gameID in:(NSManagedObjectContext *)context;
// Waiting on the user or the network: Retry sends it on.
@property (nonatomic, readonly) BOOL retryable;
// Waiting on the user, saying why.
- (void)blockWhy:(nullable NSString *)why;
// Waiting until then (the server said, or Galaxy, or the network).
- (void)holdUntil:(GMMillis)until why:(nullable NSString *)why;
@end

NS_ASSUME_NONNULL_END

#import "GMQueueItem+CoreDataProperties.h"
