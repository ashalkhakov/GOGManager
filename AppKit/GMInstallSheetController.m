// This is free and unencumbered software released into the public domain.

#import "GMInstallSheetController.h"
#import "GMModel.h"

static NSString *GMModeWord(GMPlanMode mode, BOOL ing)
{
    NSArray *words = ing ? @[ @"Installing", @"Uninstalling", @"Upgrading", @"Reinstalling" ] : @[ @"Install", @"Uninstall", @"Upgrade", @"Reinstall" ];
    return words[mode >= 0 && mode < 4 ? mode : 0];
}

@implementation GMInstallSheetController {
    GMInstaller *_installer;
    NSWindow *_parent;
    NSString *_count;
    void (^_done)(BOOL, BOOL);
    BOOL _due;       // the task changed: shown again soon
    BOOL _started;   // the steps were begun
}

- (instancetype)initWithInstaller:(GMInstaller *)installer
{
    if ((self = [super initWithWindowNibName:@"InstallSheet"])) _installer = installer;
    return self;
}

- (void)beginSheetForWindow:(NSWindow *)parent task:(GMInstallTask *)task count:(NSString *)count done:(void (^)(BOOL, BOOL))done
{
    _task = task;
    _parent = parent;
    _count = [count copy];
    _done = [done copy];
    _started = NO;
    __weak GMInstallSheetController *weak = self;
    task.changed = ^(GMInstallTask *t) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weak changedSoon];
        });
    };
    [self show];
    [parent beginSheet:self.window completionHandler:nil];
    [_installer fetch:task
               verify:YES
                 done:^(BOOL ready) {
                     [self show];
                     if (!self->_count || task != self->_task) return;
                     if (ready) [self go:nil];
                     else [self close];
                 }];
}

/* The task's changes come as often as its bytes do: shown ten times a
   second at most. */
- (void)changedSoon
{
    if (_due) return;
    _due = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), dispatch_get_main_queue(), ^{
        self->_due = NO;
        [self show];
    });
}

- (NSArray<NSString *> *)bulletsFor:(GMInstallPlan *)plan
{
    BOOL un = plan.mode == GMPlanUninstall;
    NSMutableArray *lines = [NSMutableArray array];
    if (!un) [lines addObjectsFromArray:plan.notes];
    BOOL setups = NO, unpacked = NO, lutris = NO;
    for (GMInstallStep *st in plan.steps) {
        setups |= st.method == GMMethodInno || st.method == GMMethodUninstaller;
        unpacked |= st.method == GMMethodShell || st.method == GMMethodPackage || st.method == GMMethodDiskImage || st.method == GMMethodRemove;
        lutris |= st.method == GMMethodLutris;
    }
    if (un) {
        if (setups) [lines addObject:@"• Windows asks for your consent once for each uninstaller."];
        for (NSString *n in plan.notes) [lines addObject:[@"• " stringByAppendingString:n]];
        if (setups) [lines addObject:@"• Its shortcuts go, and GOG’s uninstallers tell Galaxy, if it’s installed."];
    } else if (setups) {
        [lines addObject:@"• Windows asks for your consent once for each installer."];
        [lines addObject:_task.request.window ? @"• Each makes its shortcuts as it would by default: on the desktop and in the Start menu."
                                              : @"• Each shows only its progress window, but GOG’s older ones show theirs, for their license. "
                                                @"Each makes its shortcuts as it would by default: on the desktop and in the Start menu."];
        [lines addObject:@"• GOG’s installers tell Galaxy, if it’s installed, about the game."];
    }
    if (unpacked && !un) {
        [lines addObject:@"• Each installer is unpacked into the game’s folder: nothing of it runs."];
    }
    if (lutris) [lines addObject:@"• Lutris installs it with its community installer for GOG’s when lutris.net has one, else in a Wine prefix of its own, from the installer handed to it; click Install in Lutris’s window. Lutris plays it."];
    if (plan.warning.length) [lines addObject:plan.warning];
    return lines;
}

/* What the step running is doing, in words. */
- (NSString *)nowFor:(GMInstallStep *)st mode:(GMPlanMode)mode
{
    if (st.window) return @"in its window: accept GOG’s license there, keep the folder it shows, and click Install";
    switch (st.method) {
    case GMMethodUninstaller: return @"uninstalling: Windows may be asking for consent, then GOG’s uninstaller about saved games";
    case GMMethodInno: return mode == GMPlanInstall ? @"installing: Windows may be asking for consent" : @"installing over it: Windows may be asking for consent";
    case GMMethodLutris: return @"in Lutris: finish its install there";
    case GMMethodRemove: return @"removing its folder";
    default: return @"unpacking";
    }
}

- (void)show
{
    (void)self.window;
    GMInstallTask *t = _task;
    GMInstallPlan *p = t.plan;
    GMPlanMode mode = p.mode;
    BOOL un = mode == GMPlanUninstall;
    BOOL fetching = t.stage == GMTaskChecking || t.stage == GMTaskFetching;
    BOOL refused = t.stage == GMTaskReady && p.refusal.length;
    BOOL ready = t.stage == GMTaskReady && !refused;
    BOOL done = t.stage == GMTaskDone;
    NSString *of = _count ? [NSString stringWithFormat:@" · %@", _count] : @"";

    if (refused) {
        _headField.stringValue = [NSString stringWithFormat:@"Can’t %@ %@", GMModeWord(mode, NO).lowercaseString, p.title];
    } else if (t.stage == GMTaskRunning) {
        _headField.stringValue = [NSString stringWithFormat:@"%@ %@…%@", GMModeWord(mode, YES), p.title, of];
    } else if (done) {
        _headField.stringValue = [p.title stringByAppendingString:of];
    } else {
        _headField.stringValue = [NSString stringWithFormat:@"%@ %@%@", GMModeWord(mode, NO), p.title, of];
    }
    _whereField.stringValue = p.target.length && !refused ? [NSString stringWithFormat:@"%@ %@", un ? @"From" : mode != GMPlanInstall ? @"In" : @"Into", GMShownPath(p.target)] : @"";

    if (refused) {
        _notesField.stringValue = [NSString stringWithFormat:@"Because %@.", p.refusal];
    } else if (fetching) {
        _notesField.stringValue = @"";
    } else if (ready) {
        _notesField.stringValue = [[self bulletsFor:p] componentsJoinedByString:@"\n"];
    } else {
        NSMutableArray *lines = [NSMutableArray array];
        if (t.failure.length) [lines addObject:t.failure];
        if (p.left.length) [lines addObject:[@"Its folder stays: " stringByAppendingString:GMShownPath(p.left)]];
        _notesField.stringValue = [lines componentsJoinedByString:@"\n"];
    }

    if (t.stage == GMTaskChecking) {
        _statusField.stringValue = @"Reading the folder and the installed games…";
    } else if (t.stage == GMTaskFetching) {
        _statusField.stringValue = [NSString stringWithFormat:@"Fetching the installers from the server%@: %@ of %@", t.verifySkipped ? @"" : @" and checking them against GOG’s checksums",
                                                              GMHumanBytes(t.fetched), GMHumanBytes(t.toFetch)];
    } else if (t.stage == GMTaskRunning) {
        _statusField.stringValue = t.cancelled ? @"Stopping after this one…"
                                   : un ? @"An uninstaller can’t be stopped from here: only the rest can be skipped."
                                        : @"An installer can’t be stopped from here: only the rest can be skipped.";
    } else {
        _statusField.stringValue = @"";
    }
    _progressBar.hidden = t.stage != GMTaskFetching;
    _progressBar.doubleValue = t.toFetch > 0 ? 100.0 * (double)t.fetched / (double)t.toFetch : 0;

    NSInteger n = 0;
    for (GMInstallStep *st in p.steps) n += st.status == GMStepReady;
    _goButton.hidden = !ready;
    _goButton.enabled = n > 0;
    _goButton.title = GMModeWord(mode, NO);
    _skipVerifyButton.hidden = t.stage != GMTaskFetching;
    _skipVerifyButton.enabled = !t.verifySkipped;
    _cancelButton.title = t.stage == GMTaskRunning ? @"Skip the Rest" : refused || done ? @"Close" : @"Cancel";
    _cancelButton.enabled = !(t.stage == GMTaskRunning && t.cancelled);
    _showLogButton.hidden = ![self failedLog];
    _showFolderButton.hidden = !(done && p.left.length);
    _stepsTable.hidden = fetching || refused;
    BOOL pick = NO;
    if (!un)
        for (GMInstallStep *st in p.steps) pick |= st.kind == GMStepDLC;
    NSTableColumn *on = [_stepsTable tableColumnWithIdentifier:@"on"];
    if ([on isHidden] == pick) {
        [on setHidden:!pick];
        [_stepsTable sizeLastColumnToFit];
    }
    [_stepsTable reloadData];
}

- (NSString *)failedLog
{
    for (GMInstallStep *st in _task.plan.steps)
        if (st.status == GMStepFailed && st.log.length && [[NSFileManager defaultManager] fileExistsAtPath:st.log]) return st.log;
    return nil;
}

- (void)close
{
    BOOL ran = _started, succeeded = [self succeeded];
    GMInstallTask *t = _task;
    _task = nil;
    t.changed = nil;
    [_installer finish:t];
    [_parent endSheet:self.window];
    [self.window orderOut:nil];
    void (^done)(BOOL, BOOL) = _done;
    _done = nil;
    if (done) done(ran, succeeded);
}

- (BOOL)succeeded
{
    if (!_started || _task.failure) return NO;
    for (GMInstallStep *st in _task.plan.steps)
        if (st.status != GMStepOff && st.status != GMStepDone) return NO;
    return YES;
}

- (IBAction)go:(id)sender
{
    if (_task.stage != GMTaskReady || _task.plan.refusal) return;
    _started = YES;
    [_installer run:_task
               done:^{
                   [self show];
                   if (self->_count && [self succeeded]) [self close];
               }];
    [self show];
}

- (IBAction)cancel:(id)sender
{
    GMInstallTask *t = _task;
    if (t.stage == GMTaskRunning) {
        [t cancel];
        [self show];
        return;
    }
    if (t.stage == GMTaskChecking || t.stage == GMTaskFetching) {
        // The fetching stops at its next piece; the sheet goes now
        [t cancel];
    }
    [self close];
}

- (IBAction)skipVerifying:(id)sender
{
    [_task skipVerifying];
    [self show];
}

- (IBAction)showLog:(id)sender
{
    NSString *log = [self failedLog];
    if (log) [[NSWorkspace sharedWorkspace] selectFile:log inFileViewerRootedAtPath:@""];
}

- (IBAction)showFolder:(id)sender
{
    NSString *left = _task.plan.left;
    if (left.length) [[NSWorkspace sharedWorkspace] selectFile:left inFileViewerRootedAtPath:@""];
}

// The steps: a DLC's checkbox while the plan waits, what each is, how it went

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table
{
    return (NSInteger)_task.plan.steps.count;
}

- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    GMInstallTask *t = _task;
    GMInstallStep *st = t.plan.steps[(NSUInteger)row];
    NSString *key = column.identifier;
    if ([key isEqual:@"on"]) return @(st.status != GMStepOff);
    if ([key isEqual:@"step"]) return st.kind == GMStepDLC ? [@"DLC: " stringByAppendingString:st.line] : st.line;
    if (t.stage == GMTaskReady) return @"";
    if (t.stage == GMTaskRunning && row == t.current && st.status == GMStepReady) return [self nowFor:st mode:t.plan.mode];
    return st.note.length ? st.note : GMStepWord(st.status, t.plan.mode);
}

- (void)tableView:(NSTableView *)table setObjectValue:(id)value forTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    if (![column.identifier isEqual:@"on"]) return;
    [_task include:row on:[value boolValue]];
    [self show];
}

- (BOOL)tableView:(NSTableView *)table shouldEditTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    return NO;
}

/* Only a DLC's checkbox, while the plan waits, can be changed. */
- (void)tableView:(NSTableView *)table willDisplayCell:(id)cell forTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    if (![column.identifier isEqual:@"on"]) return;
    GMInstallStep *st = _task.plan.steps[(NSUInteger)row];
    [cell setEnabled:_task.stage == GMTaskReady && st.kind == GMStepDLC && _task.plan.mode != GMPlanUninstall];
}

@end
