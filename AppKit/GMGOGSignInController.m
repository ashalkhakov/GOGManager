// This is free and unencumbered software released into the public domain.

#import "GMGOGSignInController.h"
#import "GMSession.h"

@implementation GMGOGSignInController {
    GMConnection *_connection;
    NSWindow *_parent;
    NSTimer *_watch;
    NSInteger _changeCount;
    BOOL _signingIn;
}

- (instancetype)initWithConnection:(GMConnection *)connection
{
    if ((self = [super initWithWindowNibName:@"GOGSignIn"])) _connection = connection;
    return self;
}

- (void)beginSheetForWindow:(NSWindow *)parent
{
    _parent = parent;
    NSWindow *sheet = self.window;
    _addressField.stringValue = @"";
    _statusField.stringValue = @"Sign in to GOG in your browser, then copy the address of the page it lands on: GOGManager picks it up.";
    _changeCount = [NSPasteboard generalPasteboard].changeCount;
    _watch = [NSTimer scheduledTimerWithTimeInterval:0.5 target:self selector:@selector(watch:) userInfo:nil repeats:YES];
    [parent beginSheet:sheet completionHandler:nil];
}

/* The clipboard, as it changes: GOG's landing address taken, and sent. */
- (void)watch:(NSTimer *)timer
{
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    if (pb.changeCount == _changeCount) return;
    _changeCount = pb.changeCount;
    NSString *text = [pb stringForType:NSPasteboardTypeString];
    if (text && GMLoginCode(text)) {
        _addressField.stringValue = GMTrim(text);
        [self signIn:nil];
    }
}

- (IBAction)openSignInPage:(id)sender
{
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:GMAuthURL]];
}

- (IBAction)signIn:(id)sender
{
    NSString *address = GMTrim(_addressField.stringValue ?: @"");
    if (_signingIn || !address.length) return;
    _signingIn = YES;
    _signInButton.enabled = NO;
    _statusField.stringValue = @"Signing in…";
    [_connection call:@"SignIn"
           parameters:@{ @"Address": address }
                 done:^(id result, NSString *problem) {
                     self->_signingIn = NO;
                     self->_signInButton.enabled = YES;
                     if (problem) {
                         self->_statusField.stringValue = problem;
                         return;
                     }
                     [self->_connection refresh];
                     [self close:NSModalResponseOK];
                 }];
}

- (IBAction)cancel:(id)sender
{
    [self close:NSModalResponseCancel];
}

- (void)close:(NSModalResponse)response
{
    [_watch invalidate];
    _watch = nil;
    [_parent endSheet:self.window returnCode:response];
}

@end
