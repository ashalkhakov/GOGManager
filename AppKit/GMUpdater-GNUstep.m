// This is free and unencumbered software released into the public domain.

#import "GMUpdater.h"
#import <GSUpdater/GSUpdater.h>

/* GNUstep: the stack's GSUpdater (GMUpdater.h), WinSparkle on Windows; on
   Linux nothing, the AppImage being updated from outside it. */
@implementation GMUpdater {
    GSUpdater *_updater;
}

- (instancetype)initStarting:(BOOL)start {
    if ((self = [super init])) _updater = [[GSUpdater alloc] initStarting:start];
    return self;
}

- (BOOL)available {
    return [_updater available];
}

- (BOOL)canCheckForUpdates {
    return [_updater canCheckForUpdates];
}

- (IBAction)checkForUpdates:(id)sender {
    [_updater checkForUpdates:sender];
}

@end
