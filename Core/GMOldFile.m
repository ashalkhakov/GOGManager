// This is free and unencumbered software released into the public domain.

#import "GMModel.h"

@implementation GMOldFile

- (NSString *)path
{
    NSString *dir = self.folder.length ? self.folder : self.game.folderName;
    return self.sub.length ? [NSString stringWithFormat:@"%@/%@/%@", dir, self.sub, self.name] : [NSString stringWithFormat:@"%@/%@", dir, self.name];
}

@end
