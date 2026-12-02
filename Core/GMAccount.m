// This is free and unencumbered software released into the public domain.

#import "GMModel.h"

@implementation GMAccount

+ (instancetype)inContext:(NSManagedObjectContext *)context
{
    NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"Account"];
    return [context executeFetchRequest:r error:NULL].firstObject
               ?: [NSEntityDescription insertNewObjectForEntityForName:@"Account" inManagedObjectContext:context];
}

@end
