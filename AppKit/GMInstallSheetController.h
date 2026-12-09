// GMInstallSheetController: an install, uninstall, upgrade or reinstall as
// a sheet (InstallSheet.xib), as magog's dialog has it: the checks and
// the installers fetched (Skip Verifying), the plan with its DLC to pick,
// the steps one at a time, and when one fails, what happened (Show Log);
// an uninstall's folder left behind (Show Folder). The task is the
// installer's (GMInstaller); the sheet only shows it and passes on what
// the user asks.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <Cocoa/Cocoa.h>
#import "GMInstaller.h"

NS_ASSUME_NONNULL_BEGIN

@interface GMInstallSheetController : NSWindowController

- (instancetype)initWithInstaller:(GMInstaller *)installer;

// A task the installer prepared, shown on parent until closed: done then
// with whether its steps ran, and whether every one succeeded. Upgrade
// All's: count says "2 of 5"; it goes ahead unasked once fetched, and
// closes when refused or when every step succeeded.
- (void)beginSheetForWindow:(NSWindow *)parent
                       task:(GMInstallTask *)task
                      count:(nullable NSString *)count
                       done:(nullable void (^)(BOOL ran, BOOL succeeded))done;
@property (nonatomic, readonly, strong, nullable) GMInstallTask *task;

@property (nonatomic, weak) IBOutlet NSTextField *headField;
@property (nonatomic, weak) IBOutlet NSTextField *whereField;
@property (nonatomic, weak) IBOutlet NSTableView *stepsTable;
@property (nonatomic, weak) IBOutlet NSTextField *notesField;
@property (nonatomic, weak) IBOutlet NSTextField *statusField;
@property (nonatomic, weak) IBOutlet NSProgressIndicator *progressBar;
@property (nonatomic, weak) IBOutlet NSButton *goButton;          // Return
@property (nonatomic, weak) IBOutlet NSButton *cancelButton;      // Escape: Cancel, Skip the Rest, Close
@property (nonatomic, weak) IBOutlet NSButton *skipVerifyButton;
@property (nonatomic, weak) IBOutlet NSButton *showLogButton;
@property (nonatomic, weak) IBOutlet NSButton *showFolderButton;

- (IBAction)go:(nullable id)sender;
- (IBAction)cancel:(nullable id)sender;
- (IBAction)skipVerifying:(nullable id)sender;
- (IBAction)showLog:(nullable id)sender;
- (IBAction)showFolder:(nullable id)sender;

@end

NS_ASSUME_NONNULL_END
