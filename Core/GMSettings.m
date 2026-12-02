// This is free and unencumbered software released into the public domain.

#import "GMModel.h"

@implementation GMSettings

+ (instancetype)inContext:(NSManagedObjectContext *)context
{
    NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"Settings"];
    return [context executeFetchRequest:r error:NULL].firstObject
               ?: [NSEntityDescription insertNewObjectForEntityForName:@"Settings" inManagedObjectContext:context];
}

@end
