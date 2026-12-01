// This is free and unencumbered software released into the public domain.

#import "GMUpdater.h"
#import <Sparkle/Sparkle.h>

/* macOS: Sparkle's standard updater (GMUpdater.h). */
@implementation GMUpdater {
    SPUStandardUpdaterController *_controller;
}

- (instancetype)initStarting:(BOOL)start {
    if ((self = [super init])) {
        _controller = [[SPUStandardUpdaterController alloc] initWithStartingUpdater:start updaterDelegate:nil userDriverDelegate:nil];
    }
    return self;
}

- (BOOL)available {
    return YES;
}

- (BOOL)canCheckForUpdates {
    return _controller.updater.canCheckForUpdates;
}

- (IBAction)checkForUpdates:(id)sender {
    [_controller checkForUpdates:sender];
}

@end
