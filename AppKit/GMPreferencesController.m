// This is free and unencumbered software released into the public domain.

#import "GMPreferencesController.h"
#import "GMModel.h"

@implementation GMPreferencesController {
    GMConnection *_connection;
    GMInstaller *_installer;
}

- (instancetype)initWithConnection:(GMConnection *)connection installer:(GMInstaller *)installer
{
    if ((self = [super initWithWindowNibName:@"Preferences"])) {
        _connection = connection;
        _installer = installer;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshed:) name:GMConnectionDidRefreshNotification object:connection];
    }
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)windowDidLoad
{
    [super windowDidLoad];
    NSArray *keys = @[ @"osWindows", @"osMac", @"osLinux", @"installers", @"dlc", @"patches", @"extras", @"mp3", @"flac", @"wav", @"ogg",
                       @"showHidden", @"showIgnored", @"nameEveryFile", @"downloadAfterSync" ];
    NSMutableArray *boxes = [NSMutableArray array];
    NSMutableArray *views = [((NSView *)self.window.contentView).subviews mutableCopy];
    while (views.count) {
        NSView *v = views.lastObject;
        [views removeLastObject];
        [views addObjectsFromArray:v.subviews];
        if ([v isKindOfClass:[NSButton class]] && [keys containsObject:v.identifier ?: @""]) [boxes addObject:v];
    }
    _checkboxes = boxes;
    [self show];
}

- (void)refreshed:(NSNotification *)note
{
    // Not while the user is typing in it
    if (self.isWindowLoaded && !self.window.isKeyWindow) [self show];
}

- (GMSettings *)settings
{
    return [_connection latestOne:@"Settings"];
}

- (void)show
{
    GMSettings *s = [self settings];
    GMLibraryFolder *f = [_connection latestOne:@"Library"];
    for (NSButton *b in _checkboxes) {
        id v = s ? [s valueForKey:b.identifier] : nil;
        b.state = [v boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
        b.enabled = s != nil;
    }
    _languagesField.stringValue = s.languages ?: @"";
    [_parallelPopUp selectItemWithTag:s.parallel ?: 3];  // 0: the server's default, 3
    [self showSyncEvery:s.syncEvery];
    _parallelPopUp.enabled = _syncEveryPopUp.enabled = _languagesField.enabled = s != nil;
    _allowChangesBox.state = f.writable ? NSControlStateValueOn : NSControlStateValueOff;
    _allowChangesBox.enabled = f.root.length > 0;
    _folderField.stringValue = f.root.length ? f.root : @"None";
    _installFolderField.stringValue = GMShownPath(_installer.installFolder);
    _lutrisBox.hidden = ![GMThisOS() isEqual:@"linux"];
    _lutrisBox.state = _installer.handToLutris ? NSControlStateValueOn : NSControlStateValueOff;
}

/* A period the menu has not (set by the command line): added, as it is. */
- (void)showSyncEvery:(int)minutes
{
    if (![_syncEveryPopUp selectItemWithTag:minutes]) {
        [_syncEveryPopUp addItemWithTitle:[NSString stringWithFormat:@"Every %d minutes", minutes]];
        _syncEveryPopUp.lastItem.tag = minutes;
        [_syncEveryPopUp selectItem:_syncEveryPopUp.lastItem];
    }
}

- (IBAction)settingChanged:(id)sender
{
    GMSettings *s = [self settings];
    if (!s) return;
    // Saved as a job: the window stays as the user set it meanwhile
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    for (NSButton *b in _checkboxes) values[b.identifier] = @(b.state == NSControlStateValueOn);
    values[@"languages"] = _languagesField.stringValue ?: @"";
    values[@"parallel"] = @((int16_t)MIN(MAX(_parallelPopUp.selectedTag, 1), 6));
    values[@"syncEvery"] = @((int32_t)MAX(_syncEveryPopUp.selectedTag, 0));
    [_connection change:s
                 values:values
                   done:^(NSString *problem) {
                       self->_statusField.stringValue = problem ? [@"Not saved on the server: " stringByAppendingString:problem] : @"";
                       [self->_connection refresh];
                   }];
}

- (IBAction)chooseInstallFolder:(id)sender
{
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseDirectories = YES;
    panel.canChooseFiles = NO;
    panel.canCreateDirectories = YES;
    panel.prompt = @"Choose";
    panel.directoryURL = [NSURL fileURLWithPath:_installer.installFolder];
    [panel beginSheetModalForWindow:self.window
                  completionHandler:^(NSModalResponse r) {
                      if (r != NSModalResponseOK || !panel.URL.path) return;
                      self->_installer.installFolder = panel.URL.path;
                      [self show];
                  }];
}

- (IBAction)handToLutris:(id)sender
{
    _installer.handToLutris = _lutrisBox.state == NSControlStateValueOn;
}

- (IBAction)allowChanges:(id)sender
{
    BOOL allow = _allowChangesBox.state == NSControlStateValueOn;
    [_connection call:@"AllowChanges"
           parameters:@{ @"Allow": @(allow) }
                 done:^(id result, NSString *problem) {
                     self->_statusField.stringValue = problem ?: @"";
                     [self->_connection refresh];
                 }];
}

@end
