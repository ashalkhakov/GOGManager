// This is free and unencumbered software released into the public domain.

#import "GMModel.h"

NSString *GMItemStateName(GMItemState s)
{
    static NSString *names[] = { @"queued", @"checking", @"active", @"held", @"staged", @"finalizing", @"done", @"paused", @"failed", @"blocked" };
    return s >= 0 && s <= GMItemBlocked ? names[s] : @"";
}

@implementation GMQueueItem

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
