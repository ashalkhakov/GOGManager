// This is free and unencumbered software released into the public domain.

#import "GMModel.h"

@implementation GMFileSet

- (NSArray<GMGameFile *> *)orderedMembers
{
    NSMutableArray *a = [self.members.allObjects mutableCopy];
    [a sortUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"part" ascending:YES] ]];
    return a;
}

- (NSString *)ignoreKey
{
    return [NSString stringWithFormat:@"%lld:%@", (long long)self.game.gogID, self.key];
}

@end
