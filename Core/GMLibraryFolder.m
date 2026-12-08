// This is free and unencumbered software released into the public domain.

#import "GMModel.h"

@implementation GMLibraryFolder

- (int)countOfView:(NSInteger)view
{
    switch (view) {
    case GMViewUpdates: return self.countUpdates;
    case GMViewMissing: return self.countMissing;
    case GMViewDownloaded: return self.countDownloaded;
    case GMViewAll: return self.countAll;
    case GMViewOld: return self.countOld;
    default: return 0;
    }
}

+ (GMLibraryFolder *)inContext:(NSManagedObjectContext *)context
{
    return [context executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Library"] error:NULL].firstObject;
}

+ (GMLibraryFolder *)at:(NSString *)root inContext:(NSManagedObjectContext *)context
{
    GMLibraryFolder *f = [self inContext:context] ?: [NSEntityDescription insertNewObjectForEntityForName:@"Library" inManagedObjectContext:context];
    if (root.length && ![f.root isEqual:root]) {
        f.root = root;
        f.writable = NO;
        f.rootVolume = f.rootIndex = -1;
    }
    return f;
}

@end
