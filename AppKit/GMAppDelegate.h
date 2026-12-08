// GMAppDelegate: the app (MainMenu.xib's delegate): it connects to the
// server last used, or asks for one (ConnectPanel.xib), then opens the
// window over it.
//
//   GOGManager                       the server in the defaults (ServerURL)
//   GOGManager -ServerURL http://host:8080/
//   GOGManager --self-test http://host:8080/   every window and menu loaded
//                                    and connected, then the app driven
//                                    from within against that server (as
//                                    Tests/app-check.sh runs it): exits 0
//                                    when all went well
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <Cocoa/Cocoa.h>
#import "GMConnection.h"
#import "GMInstaller.h"

NS_ASSUME_NONNULL_BEGIN

@interface GMAppDelegate : NSObject <NSApplicationDelegate>

@property (nonatomic, readonly, strong) GMConnection *connection;
@property (nonatomic, readonly, strong) GMInstaller *installer;  // this machine's installs, over the connection

// The connect panel's.
@property (nonatomic, strong) IBOutlet NSWindow *connectPanel;
@property (nonatomic, weak) IBOutlet NSTextField *serverField;
@property (nonatomic, weak) IBOutlet NSTextField *connectStatusField;
@property (nonatomic, weak) IBOutlet NSTextField *codeField;
@property (nonatomic, weak) IBOutlet NSButton *connectButton;        // Return
@property (nonatomic, weak) IBOutlet NSButton *cancelConnectButton;  // Escape
@property (nonatomic, weak) IBOutlet NSButton *openPageButton;       // shown with a sign-in code

- (IBAction)showConnectPanel:(nullable id)sender;
- (IBAction)connect:(nullable id)sender;
- (IBAction)cancelConnect:(nullable id)sender;
- (IBAction)openSignInPage:(nullable id)sender;
- (IBAction)showPreferences:(nullable id)sender;
- (IBAction)showMainWindow:(nullable id)sender;
- (IBAction)showHelp:(nullable id)sender;  // the README, in the browser

@end

NS_ASSUME_NONNULL_END
