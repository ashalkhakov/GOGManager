// GOGManager's updates, as Logbook's (LBUpdater.h). On macOS, Sparkle
// (GMUpdater-Apple.m): the newest release's appcast (SUFeedURL in
// AppKit/Info.plist, its updates signed with the key SUPublicEDKey names)
// checked once a day if the user allows it, and GOGManager > Check for
// Updates… checks now. On GNUstep (GMUpdater-GNUstep.m), the stack's
// GSUpdater: on Windows WinSparkle, given a feed; on Linux nothing, the
// AppImage carrying its own update information. Each build compiles its own.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface GMUpdater : NSObject

// Started at once unless told not to: a self-test reaches no network.
- (instancetype)initStarting:(BOOL)start;
// Whether this system has an updater at all (Check for Updates… shown).
@property (nonatomic, readonly) BOOL available;
@property (nonatomic, readonly) BOOL canCheckForUpdates;
- (IBAction)checkForUpdates:(nullable id)sender;

@end

NS_ASSUME_NONNULL_END
