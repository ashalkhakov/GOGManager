// GMGOGSignInController: signing the server in to GOG (GOGSignIn.xib).
// GOG lets only Galaxy's client sign in, and that client lands on a page
// of GOG's own: the user signs in in the browser, then copies that page's
// address, which this sheet picks up from the clipboard as it changes and
// hands to the server (SignIn), which exchanges it for the token it keeps.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <Cocoa/Cocoa.h>
#import "GMConnection.h"

NS_ASSUME_NONNULL_BEGIN

@interface GMGOGSignInController : NSWindowController

- (instancetype)initWithConnection:(GMConnection *)connection;
- (void)beginSheetForWindow:(NSWindow *)parent;

@property (nonatomic, weak) IBOutlet NSTextField *addressField;
@property (nonatomic, weak) IBOutlet NSTextField *statusField;
@property (nonatomic, weak) IBOutlet NSButton *signInButton;  // Return
@property (nonatomic, weak) IBOutlet NSButton *cancelButton;  // Escape

- (IBAction)openSignInPage:(nullable id)sender;
- (IBAction)signIn:(nullable id)sender;
- (IBAction)cancel:(nullable id)sender;

@end

NS_ASSUME_NONNULL_END
