// This is free and unencumbered software released into the public domain.

#import "GMModel.h"

NSString *GMItemStateName(GMItemState s)
{
    static NSString *names[] = { @"queued", @"checking", @"active", @"held", @"staged", @"finalizing", @"done", @"paused", @"failed", @"blocked" };
    return s >= 0 && s <= GMItemBlocked ? names[s] : @"";
}

@implementation GMQueueItem

+ (NSString *)statusOf:(NSArray<GMQueueItem *> *)items allPaused:(BOOL)paused
{
    int queued = 0, active = 0;
    int64_t done = 0, total = 0;
    for (GMQueueItem *it in items) {
        if (it.finished || it.state == GMItemFailed || it.state == GMItemBlocked) continue;
        queued++;
        if (it.state == GMItemPaused) continue;
        active++;
        done += it.bytesDone;
        total += it.bytesTotal;
    }
    if (active && !paused)
        return [NSString stringWithFormat:@"Downloading %d installer%@: %@ of %@", active, active == 1 ? @"" : @"s", GMHumanBytes(done), GMHumanBytes(total)];
    if (queued && paused) return [NSString stringWithFormat:@"Downloads paused (%d left)", queued];
    return nil;
}

+ (NSArray<GMQueueItem *> *)allIn:(NSManagedObjectContext *)context
{
    NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"QueueItem"];
    r.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"itemID" ascending:YES] ];
    return [context executeFetchRequest:r error:NULL] ?: @[];
}

+ (BOOL)anyUnfinishedOfGame:(int64_t)gameID in:(NSManagedObjectContext *)context
{
    NSFetchRequest *req = [NSFetchRequest fetchRequestWithEntityName:@"QueueItem"];
    req.predicate = [NSPredicate predicateWithFormat:@"gameID == %@", @(gameID)];
    for (GMQueueItem *it in [context executeFetchRequest:req error:NULL])
        if (!it.finished) return YES;
    return NO;
}

- (NSArray<GMDownload *> *)orderedMembers
{
    return [self.members.allObjects sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"member" ascending:YES] ]];
}

/* shares: the ids, comma-separated, ascending. */
- (NSSet<NSNumber *> *)sharedWith
{
    NSMutableSet *ids = [NSMutableSet set];
    for (NSString *s in [self.shares ?: @"" componentsSeparatedByString:@","]) {
        long long n = s.longLongValue;
        if (n > 0) [ids addObject:@(n)];
    }
    return ids;
}

- (void)setSharedWith:(NSSet<NSNumber *> *)ids
{
    NSArray *sorted = [ids.allObjects sortedArrayUsingSelector:@selector(compare:)];
    self.shares = sorted.count ? [sorted componentsJoinedByString:@","] : nil;
}

- (BOOL)finished
{
    return self.state == GMItemDone;
}

- (BOOL)retryable
{
    return self.state == GMItemFailed || self.state == GMItemBlocked || self.state == GMItemHeld;
}

- (void)blockWhy:(NSString *)why
{
    self.state = GMItemBlocked;
    self.why = why.length ? why : @"needs you";
}

- (void)holdUntil:(GMMillis)until why:(NSString *)why
{
    if (self.state != GMItemHeld) self.unheld = self.state;
    self.state = GMItemHeld;
    self.heldUntil = [NSDate dateWithTimeIntervalSince1970:until / 1000.0];
    self.why = why;
}

@end
