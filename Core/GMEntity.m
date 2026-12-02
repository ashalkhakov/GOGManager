// This is free and unencumbered software released into the public domain.

#import "GMEntity.h"

@implementation GMEntity

- (void)awakeFromInsert
{
    [super awakeFromInsert];
    if (![self valueForKey:@"id"]) [self setValue:[NSUUID UUID].UUIDString.lowercaseString forKey:@"id"];  // its OData key
}

@end

NSArray *GMByPosition(id<NSFastEnumeration> items)
{
    NSMutableArray *a = [NSMutableArray array];
    for (id i in items) [a addObject:i];
    [a sortUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"position" ascending:YES] ]];
    return a;
}
