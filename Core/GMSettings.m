// This is free and unencumbered software released into the public domain.

#import "GMModel.h"
#import "GMBase.h"

@implementation GMSettings

- (NSArray<NSString *> *)languageList
{
    NSMutableArray *langs = [NSMutableArray array];
    for (NSString *l in [self.languages componentsSeparatedByString:@","]) {
        if (GMTrim(l).length) [langs addObject:GMTrim(l)];
    }
    return langs;
}

+ (instancetype)inContext:(NSManagedObjectContext *)context
{
    NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"Settings"];
    return [context executeFetchRequest:r error:NULL].firstObject
               ?: [NSEntityDescription insertNewObjectForEntityForName:@"Settings" inManagedObjectContext:context];
}

@end
