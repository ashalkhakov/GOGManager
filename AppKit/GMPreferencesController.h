// GMPreferencesController: the server's settings (Preferences.xib): what
// the views take (systems, languages, kinds of files, audio formats,
// hidden and ignored games), how it works (a sync every so often,
// downloading after it, downloads at once), and whether it may change the
// installers folder. Each change is saved on the server at once, as the
// HIG has Preferences (no Apply, no Done); only a failure is said.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <Cocoa/Cocoa.h>
#import "GMConnection.h"

NS_ASSUME_NONNULL_BEGIN

@interface GMPreferencesController : NSWindowController

- (instancetype)initWithConnection:(GMConnection *)connection;

// The checkboxes: the window's buttons whose identifier is a setting's
// key (osWindows, dlc, mp3...).
@property (nonatomic, readonly, copy) NSArray<NSButton *> *checkboxes;
@property (nonatomic, weak) IBOutlet NSTextField *languagesField;
@property (nonatomic, weak) IBOutlet NSPopUpButton *parallelPopUp;   // the item's tag: how many
@property (nonatomic, weak) IBOutlet NSPopUpButton *syncEveryPopUp;  // the item's tag: minutes, 0 manually
@property (nonatomic, weak) IBOutlet NSButton *allowChangesBox;
@property (nonatomic, weak) IBOutlet NSTextField *folderField;
@property (nonatomic, weak) IBOutlet NSTextField *statusField;

- (IBAction)settingChanged:(nullable id)sender;
- (IBAction)allowChanges:(nullable id)sender;

@end

NS_ASSUME_NONNULL_END
