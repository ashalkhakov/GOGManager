// This is free and unencumbered software released into the public domain.

#import "GMModel.h"

@implementation GMActivity
+ (NSArray<GMActivity *> *)newestFirstIn:(NSManagedObjectContext *)context
{
    NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"Activity"];
    r.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"startedAt" ascending:NO] ];
    return [context executeFetchRequest:r error:NULL] ?: @[];
}

+ (NSArray<GMActivity *> *)runningIn:(NSManagedObjectContext *)context
{
    NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"Activity"];
    r.predicate = [NSPredicate predicateWithFormat:@"state == %@", @(GMActivityRunning)];
    return [context executeFetchRequest:r error:NULL] ?: @[];
}

@end
