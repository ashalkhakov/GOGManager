// This is free and unencumbered software released into the public domain.

#import "GMInstallPlan.h"
#import "GMBase.h"
#import "GMLanguages.h"

NSString *GMStepWord(GMStepStatus status, GMPlanMode mode)
{
    NSArray *verbs = @[ @[ @"install", @"installed" ], @[ @"uninstall", @"uninstalled" ], @[ @"upgrade", @"upgraded" ], @[ @"reinstall", @"reinstalled" ] ];
    NSArray *v = verbs[mode >= 0 && mode < 4 ? mode : 0];
    switch (status) {
    case GMStepReady: return v[0];
    case GMStepOff: return @"left out";
    case GMStepDone: return v[1];
    case GMStepCancelled: return @"cancelled";
    case GMStepFailed: return @"FAILED";
    case GMStepSkipped: return @"skipped";
    case GMStepDetached: return @"running";
    }
    return @"?";
}

NSString *GMThisOS(void)
{
#if defined(_WIN32)
    return @"windows";
#elif defined(__APPLE__)
    return @"mac";
#else
    return @"linux";
#endif
}

// A Latin-1 letter's base letter (U+00C0 to U+00FF), or 0 to drop it.
static unichar GMLatinBase(unichar r)
{
    static const char map[] = "AAAAAAACEEEEIIII"
                              "DNOOOOO\0OUUUUYTs"
                              "aaaaaaaceeeeiiii"
                              "dnooooo\0ouuuuyty";
    return r >= 0xc0 && r <= 0xff ? (unichar)map[r - 0xc0] : 0;
}

NSString *GMInstallName(NSString *title, NSString *slug)
{
    NSMutableString *raw = [NSMutableString string];
    NSUInteger n = title.length;
    for (NSUInteger i = 0; i < n; i++) {
        unichar r = [title characterAtIndex:i];
        unichar c = 0;
        if (r >= 0xD800 && r <= 0xDBFF) {
            i++;
            continue;
        }
        if (r == ':') {
            [raw appendString:@" -"];
            continue;
        } else if (r >= 0x20 && r < 0x7f) {
            c = strchr("<>\"/\\|?*", r) ? 0 : r;
        } else if (r == 0x2018 || r == 0x2019) {
            c = '\'';
        } else if (r == 0x2013 || r == 0x2014) {
            c = '-';
        } else if (r == 0xa0) {
            c = ' ';
        } else if (r == 0xc6 || r == 0xe6) {
            [raw appendString:r == 0xc6 ? @"AE" : @"ae"];
            continue;
        } else {
            c = GMLatinBase(r);
        }
        if (c) [raw appendFormat:@"%C", c];
    }
    NSMutableString *name = [NSMutableString string];
    for (NSUInteger i = 0; i < raw.length; i++) {
        unichar c = [raw characterAtIndex:i];
        if (c == ' ' && (!name.length || [name characterAtIndex:name.length - 1] == ' ')) continue;
        [name appendFormat:@"%C", c];
    }
    NSString *r = name.length > 64 ? [name substringToIndex:64] : name;
    while (r.length && ([r hasSuffix:@" "] || [r hasSuffix:@"."])) r = [r substringToIndex:r.length - 1];
    return GMSafeName(r) ? r : slug;
}

static NSString *GMBackslashed(NSString *p)
{
    return [p stringByReplacingOccurrencesOfString:@"/" withString:@"\\"];
}

BOOL GMInnoPathOK(NSString *p)
{
    if (!p.length || [p hasSuffix:@"/"] || [p hasSuffix:@"\\"]) return NO;
    for (NSUInteger i = 0; i < p.length; i++) {
        unichar c = [p characterAtIndex:i];
        if (c < 0x20 || c == '"') return NO;
    }
    return YES;
}

NSString *GMSetupArguments(NSString *dir, NSString *inno, NSString *log, BOOL window)
{
    NSMutableString *s = [NSMutableString stringWithString:window ? @"/SP- /NORESTART /NOCLOSEAPPLICATIONS /DIR=\""
                                                                  : @"/SP- /SILENT /SUPPRESSMSGBOXES /NORESTART /NOCLOSEAPPLICATIONS /DIR=\""];
    [s appendFormat:@"%@\"", GMBackslashed(dir)];
    if (inno.length) [s appendFormat:@" /LANG=%@", inno];
    [s appendFormat:@" /LOG=\"%@\"", GMBackslashed(log)];
    return s;
}

NSString *GMUninstallerArguments(NSString *log)
{
    return [NSString stringWithFormat:@"/SILENT /SUPPRESSMSGBOXES /NORESTART /LOG=\"%@\"", GMBackslashed(log)];
}

NSString *GMExitCode(int64_t code)
{
    uint32_t u = (uint32_t)code;
    return u >= 0xc0000000u ? [NSString stringWithFormat:@"0x%08X", u] : [NSString stringWithFormat:@"%u", u];
}

@implementation GMInstallRequest

- (instancetype)init
{
    if ((self = [super init])) {
        _languages = @[];
        _os = GMThisOS();
        _keep = @[];
        _root = @"";
    }
    return self;
}

+ (NSString *)defaultRootFor:(NSString *)os
{
    if ([os isEqual:@"windows"]) return @"C:/GOG Games";  // GOG's own default
    if ([os isEqual:@"mac"]) return [NSHomeDirectory() stringByAppendingPathComponent:@"Applications/GOG Games"];
    return [NSHomeDirectory() stringByAppendingPathComponent:@"GOG Games"];
}

@end

@implementation GMInstallStep

- (NSString *)line
{
    NSMutableString *s = [NSMutableString stringWithString:_title];
    if (_language.length) [s appendFormat:@" · %@", GMLanguageInEnglish(_language)];
    if (_version.length) [s appendFormat:@" · %@", _version];
    if (_set) [s appendFormat:@" · %ld file%@, %@", (long)_parts, _parts == 1 ? @"" : @"s", GMHumanBytes(_bytes)];
    else if (_bytes >= 0) [s appendFormat:@" · about %@", GMHumanBytes(_bytes)];
    return s;
}

- (instancetype)init
{
    if ((self = [super init])) {
        _title = @"";
        _dir = @"";
        _bytes = -1;
    }
    return self;
}

@end

@interface GMInstallPlan ()
@property (nonatomic, copy) NSArray<GMInstallStep *> *steps;
@property (nonatomic) GMPlanMode mode;
@property (nonatomic, strong) GMGame *game;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy, nullable) NSString *target;
@property (nonatomic, copy, nullable) NSString *warning;
@end

@implementation GMInstallPlan {
    NSMutableArray<NSString *> *_notes;
    GMInstallRequest *_request;
    GMInstalls *_installs;
}

- (NSArray<NSString *> *)notes
{
    return [_notes copy];
}

- (void)addNote:(NSString *)note
{
    [_notes addObject:note];
}

static BOOL GMWindows(NSString *os)
{
    return [os isEqual:@"windows"];
}

// How a set installs on os, or -1 if it doesn't.
static NSInteger GMMethodFor(GMFileSet *s, GMInstallRequest *q)
{
    NSString *name = s.first.filename ?: @"";
    if (GMWindows(q.os)) {
        if ((s.kind == GMKindInstaller && [s.os isEqual:@"windows"]) || s.kind == GMKindExtra) return GMHasSuffixFold(name, @".exe") ? GMMethodInno : -1;
        return -1;
    }
    if (s.kind != GMKindInstaller) return -1;
    if ([q.os isEqual:@"linux"]) {
        if ([s.os isEqual:@"linux"]) return GMHasSuffixFold(name, @".sh") ? GMMethodShell : -1;
        if ([s.os isEqual:@"windows"] && q.lutris) return GMHasSuffixFold(name, @".exe") ? GMMethodLutris : -1;
        return -1;
    }
    if ([s.os isEqual:@"mac"]) return GMHasSuffixFold(name, @".pkg") ? GMMethodPackage : GMHasSuffixFold(name, @".dmg") ? GMMethodDiskImage : -1;
    return -1;
}

// The OS whose installers install the game here: this one's, else, with
// Lutris, Windows'.
static NSString *GMInstallerOS(GMGame *g, GMInstallRequest *q)
{
    if (![q.os isEqual:@"linux"] || !q.lutris) return q.os;
    for (GMFileSet *s in g.orderedSets)
        if ([s isGameInstallerFor:@"linux"]) return @"linux";
    return @"windows";
}

- (GMInstallStep *)stepFor:(GMFileSet *)s dir:(NSString *)dir kind:(GMStepKind)kind
{
    GMInstallStep *r = [[GMInstallStep alloc] init];
    r.set = s;
    r.kind = kind;
    r.method = GMMethodFor(s, _request);
    r.productTitle = s.product.title;
    r.title = kind == GMStepExtra ? (s.first.name ?: @"") : (s.product.title ?: @"");
    r.dir = dir;
    r.language = s.language.length ? s.language : nil;
    r.inno = r.language ? GMLanguageInno(r.language) : nil;
    r.version = s.version;
    r.parts = s.members.count;
    r.bytes = s.bytes;
    return r;
}

// The game's own installer to install: ready, in the first language
// preferred that has one, else English, else the first.
- (GMFileSet *)gameSet
{
    GMGame *g = _request.game;
    NSString *os = GMInstallerOS(g, _request);
    NSArray *wants = [_request.languages arrayByAddingObject:@"English"];
    for (NSString *want in wants)
        for (GMFileSet *s in g.orderedSets)
            if ([s isGameInstallerFor:os] && GMMethodFor(s, _request) >= 0 && s.readyToInstall && [s.language isEqual:want]) return s;
    for (GMFileSet *s in g.orderedSets)
        if ([s isGameInstallerFor:os] && GMMethodFor(s, _request) >= 0 && s.readyToInstall) return s;
    return nil;
}

- (NSString *)rootProblem:(NSString *)root
{
    if (!root) return GMWindows(_request.os) ? @"the install folder isn't a full path with a drive" : @"the install folder isn't a full path";
    if (GMWindows(_request.os) && root.length > 100) return @"the install folder's path is too long (100 characters at most)";
    for (NSUInteger i = 0; i < root.length; i++) {
        unichar c = [root characterAtIndex:i];
        if (c < 0x20 || (c == '"' && GMWindows(_request.os))) return @"the install folder's path has a character installers can't take";
    }
    for (NSString *k in _request.keep) {
        NSString *p = GMInstallPath(k);
        if (p && (GMPathUnder(root, p) || GMPathUnder(p, root)))
            return [NSString stringWithFormat:@"the install folder can't hold %@, or be in it", GMShownPath(p)];
    }
    if (_installs.galaxyFolder && (GMPathUnder(root, _installs.galaxyFolder) || GMPathUnder(_installs.galaxyFolder, root)))
        return @"the install folder can't hold Galaxy's games folder, or be in it";
    return nil;
}

// The checks every install plan ends with: where it all goes, and what
// installers can take.
- (void)tail
{
    for (NSString *k in _request.keep) {
        NSString *p = GMInstallPath(k);
        if (p && (GMPathUnder(_target, p) || GMPathUnder(p, _target))) {
            _refusal = [NSString stringWithFormat:@"it would go into %@, or hold it", GMShownPath(p)];
            return;
        }
    }
    if (_installs.galaxyFolder && GMPathUnder(_target, _installs.galaxyFolder)) {
        _refusal = @"it would go into Galaxy's games folder";
        return;
    }
    BOOL inno = NO;
    for (GMInstallStep *st in _steps) inno |= st.method == GMMethodInno || st.method == GMMethodLutris;
    if (inno && !GMInnoPathOK(_target)) {
        _refusal = @"its folder's path has a character installers can't take";
        return;
    }
    for (GMInstallStep *st in _steps) {
        if ((st.method == GMMethodInno || st.method == GMMethodLutris) && st.language && !st.inno) {
            [self addNote:[NSString stringWithFormat:@"%@ has no name in Inno Setup: the installer picks its language.", GMLanguageInEnglish(st.language)]];
            break;
        }
    }
    if (_request.window && GMWindows(_request.os))
        [self addNote:@"Each installer shows its window: accept GOG's license there, keep the folder it shows, and click Install."];
    for (GMInstallStep *st in _steps) {
        if (st.method == GMMethodLutris) {
            [self addNote:@"It's handed to Lutris, which installs it into a Wine prefix of its own: Lutris runs it, and plays it."];
            break;
        }
    }
}

- (void)planInstall
{
    GMGame *g = _request.game;
    NSString *root = GMInstallPath(_request.root.length ? _request.root : [GMInstallRequest defaultRootFor:_request.os]);
    if ((_refusal = [self rootProblem:root])) return;
    GMInstalled *in = [_installs installedWithID:g.gogID];
    NSMutableArray *steps = [NSMutableArray array];

    if (!_request.set) {
        GMFileSet *gs = [self gameSet];
        if (!gs) {
            NSString *os = GMInstallerOS(g, _request);
            BOOL any = NO;
            for (GMFileSet *s in g.orderedSets) any |= [s isGameInstallerFor:os] && GMMethodFor(s, _request) >= 0;
            NSString *osName = [os isEqual:@"windows"] ? @"Windows" : [os isEqual:@"mac"] ? @"macOS" : @"Linux";
            _refusal = any ? [NSString stringWithFormat:@"no %@ installer of it is wholly downloaded", osName]
                           : [NSString stringWithFormat:@"GOG lists no %@ installer for it", osName];
            if (!any && [_request.os isEqual:@"linux"] && !_request.lutris)
                for (GMFileSet *s in g.orderedSets)
                    if ([s isGameInstallerFor:@"windows"]) _refusal = @"GOG lists only Windows installers for it: turn on Lutris in Preferences to hand those to it";
            return;
        }
        if (in && (_refusal = [in freshInstallProblem:_notes])) return;
        _target = [NSString stringWithFormat:@"%@/%@", root, GMInstallName(g.title, g.slug)];
        [steps addObject:[self stepFor:gs dir:_target kind:GMStepGame]];

        // Its DLC, in the game's language
        NSString *lang = gs.language;
        NSInteger missing = 0;
        for (GMProduct *p in g.orderedProducts) {
            if (!p.isDLC) continue;
            GMFileSet *ready = nil;
            BOOL any = NO;
            for (GMFileSet *s in g.orderedSets) {
                if (s.product != p || s.kind != GMKindInstaller || ![s.os isEqual:gs.os] || ![s.language isEqual:lang] || GMMethodFor(s, _request) < 0) continue;
                any = YES;
                if (!ready && s.readyToInstall) ready = s;
            }
            if (ready) [steps addObject:[self stepFor:ready dir:_target kind:GMStepDLC]];
            else missing += any;
        }
        if (missing) [self addNote:[NSString stringWithFormat:@"%ld %@ downloaded, and won't be installed.", (long)missing, missing == 1 ? @"DLC isn't" : @"DLCs aren't"]];
    } else {
        GMFileSet *s = _request.set;
        NSInteger method = GMMethodFor(s, _request);
        if (s.kind == GMKindPatch) {
            _refusal = @"GOGManager doesn't install patches: install the game's current installer";
            return;
        } else if (s.kind == GMKindInstaller && method < 0) {
            NSString *os = [s.os isEqual:@"windows"] ? @"Windows" : [s.os isEqual:@"mac"] ? @"macOS" : [s.os isEqual:@"linux"] ? @"Linux" : s.os;
            _refusal = [NSString stringWithFormat:@"it's an installer for %@", os];
            return;
        } else if (s.kind == GMKindExtra && method < 0) {
            _refusal = GMWindows(_request.os) ? @"it isn't an installer" : @"extras are installed on Windows only";
            return;
        } else if (!s.readyToInstall) {
            _refusal = @"it isn't wholly downloaded";
            return;
        }
        GMInstallStep *st;
        if (s.kind == GMKindExtra) {
            _target = [NSString stringWithFormat:@"%@/%@", root, GMInstallName(s.first.name ?: @"", s.first.filename ?: @"extra")];
            st = [self stepFor:s dir:_target kind:GMStepExtra];
            [self addNote:@"An extra runs only if it's an Inno Setup installer, and what it registers is found afterwards."];
        } else if (!s.product.isDLC) {
            if (in && (_refusal = [in freshInstallProblem:_notes])) return;
            _target = [NSString stringWithFormat:@"%@/%@", root, GMInstallName(g.title, g.slug)];
            st = [self stepFor:s dir:_target kind:GMStepGame];
        } else {
            if (!in || !in.present) {
                _refusal = [NSString stringWithFormat:@"%@ isn't installed", g.title];
                return;
            } else if (in.origin == GMInstallGalaxy) {
                _refusal = [NSString stringWithFormat:@"%@ was installed by Galaxy: install its DLC there", g.title];
                return;
            } else if (in.origin == GMInstallLutris) {
                _refusal = [NSString stringWithFormat:@"%@ was handed to Lutris: install its DLC there", g.title];
                return;
            } else if (method == GMMethodLutris) {
                _refusal = [NSString stringWithFormat:@"%@'s DLC installs with the game's own kind of installer", g.title];
                return;
            }
            _target = in.path;
            st = [self stepFor:s dir:_target kind:GMStepDLC];
        }
        [steps addObject:st];
    }
    _steps = steps;
    [self tail];
}

// A note on n installed DLC that stay as they are, because they have
// what, or (nil) are already GOG's version.
- (void)dlcNote:(NSInteger)n what:(NSString *)what
{
    if (!n) return;
    NSString *s = what ? [NSString stringWithFormat:@"%ld installed %@%@", (long)n, n == 1 ? @"DLC has" : @"DLCs have", what]
                       : [NSString stringWithFormat:@"%ld installed %@ already GOG's version", (long)n, n == 1 ? @"DLC is" : @"DLCs are"];
    [self addNote:[s stringByAppendingString:n == 1 ? @", and stays as it is." : @", and stay as they are."]];
}

+ (GMProduct *)productOf:(GMInstalled *)installed in:(GMGame *)game
{
    for (GMProduct *p in game.orderedProducts)
        if (p.isDLC && GMEqualFold(GMTrim(p.title), installed.name)) return p;
    return nil;
}

static BOOL GMSetLanguageFits(GMFileSet *s, GMInstalled *in)
{
    if (!s.language.length) return YES;
    if (in.origin == GMInstallUnpacked) return [s.language isEqual:in.language];
    return GMLanguageMatches(s.language, in.language, in.code);
}

+ (GMFileSet *)upgradeSetOf:(GMGame *)game over:(GMInstalled *)in os:(NSString *)os upgrade:(BOOL *)upgrade
{
    NSString *setOS = in.origin == GMInstallLutris ? @"windows" : os;
    GMFileSet *same = nil, *only = nil;
    NSInteger n = 0;
    for (GMFileSet *s in game.orderedSets) {
        if (![s isGameInstallerFor:setOS] || !GMSetLanguageFits(s, in)) continue;
        if (!same && [s isVersion:in.version]) same = s;
        only = s;
        n++;
    }
    GMFileSet *r = same ?: n == 1 ? only : nil;
    if (upgrade) *upgrade = !same && r;
    return r;
}

+ (BOOL)upgradeReadyFor:(GMGame *)game over:(GMInstalled *)in os:(NSString *)os
{
    if (!in.present || in.baseID || in.origin != GMInstallOffline || !in.uninstaller.length || game.ignored) return NO;
    BOOL upgrade = NO;
    GMFileSet *up = [self upgradeSetOf:game over:in os:os upgrade:&upgrade];
    return upgrade && up.readyToInstall;
}

- (void)planUpgrade
{
    GMGame *g = _request.game;
    _mode = GMPlanUpgrade;
    GMInstalled *in = [_installs installedWithID:g.gogID];
    if (!in || in.baseID || !in.present) {
        _refusal = [NSString stringWithFormat:@"%@ isn't installed", g.title];
        return;
    }
    if (in.origin == GMInstallGalaxy) {
        _refusal = [NSString stringWithFormat:@"%@ was installed by Galaxy: update it there", g.title];
        return;
    } else if (in.origin == GMInstallLutris) {
        _refusal = [NSString stringWithFormat:@"%@ was handed to Lutris: update it there", g.title];
        return;
    } else if (in.origin == GMInstallOffline && !in.uninstaller.length) {
        _refusal = [NSString stringWithFormat:@"%@ has no uninstaller its registration and Inno Setup's agree on, so it may not be an install of GOG's installer", g.title];
        return;
    }
    BOOL upgrade = NO;
    GMFileSet *up = [GMInstallPlan upgradeSetOf:g over:in os:_request.os upgrade:&upgrade];
    if (!up || g.ignored) {
        _refusal = @"GOG lists no one installer of it in its installed language to install over it, or the game is ignored";
        return;
    } else if (!up.readyToInstall) {
        _refusal = @"GOG's installer of it isn't wholly downloaded";
        return;
    }
    _mode = upgrade ? GMPlanUpgrade : GMPlanReinstall;
    _target = in.path;
    NSMutableArray *steps = [NSMutableArray array];
    GMInstallStep *st = [self stepFor:up dir:_target kind:GMStepGame];
    st.regID = in.gogID;
    if (in.language.length && [in.language rangeOfCharacterFromSet:[[NSCharacterSet lowercaseLetterCharacterSet] invertedSet]].location == NSNotFound)
        st.inno = in.language;
    [steps addObject:st];

    // Its installed DLC, in the game's set's language
    NSInteger missing = 0, same = 0, none = 0, many = 0;
    for (GMInstalled *d in [_installs dlcOf:g.gogID]) {
        if (!d.present) continue;
        NSString *name = d.name.length ? d.name : [NSString stringWithFormat:@"%lld", (long long)d.gogID];
        if (!GMEqualFold(d.path, in.path)) {
            _refusal = [NSString stringWithFormat:@"its DLC %@ is registered in another folder", name];
            return;
        }
        GMProduct *p = [GMInstallPlan productOf:d in:g];
        if (!p) {
            [self addNote:[NSString stringWithFormat:@"Its DLC %@ isn't in the library, and stays as it is.", name]];
            continue;
        }
        GMFileSet *sameSet = nil, *only = nil;
        NSInteger n = 0;
        for (GMFileSet *s in g.orderedSets) {
            if (s.product != p || s.kind != GMKindInstaller || ![s.os isEqual:up.os] ||
                (s.language.length && ![s.language isEqual:up.language] && !GMSetLanguageFits(s, d)))
                continue;
            if (!sameSet && [s isVersion:d.version]) sameSet = s;
            only = s;
            n++;
        }
        GMFileSet *ready = sameSet ?: n == 1 ? only : nil;
        if (!n) {
            none++;
            continue;
        } else if (!ready) {
            many++;
            continue;
        } else if (!ready.readyToInstall) {
            missing++;
            continue;
        }
        if (_mode == GMPlanUpgrade && [ready isVersion:d.version]) {
            same++;
            continue;
        }
        GMInstallStep *ds = [self stepFor:ready dir:_target kind:GMStepDLC];
        ds.regID = d.gogID;
        if (d.language.length && [d.language rangeOfCharacterFromSet:[[NSCharacterSet lowercaseLetterCharacterSet] invertedSet]].location == NSNotFound)
            ds.inno = d.language;
        else
            ds.inno = st.inno;
        [steps addObject:ds];
    }
    [self dlcNote:none what:@" no installer from GOG in its language"];
    [self dlcNote:many what:@" more than one installer from GOG in its language, none of its version"];
    [self dlcNote:missing what:@" no downloaded installer"];
    [self dlcNote:same what:nil];
    [self addNote:_mode == GMPlanUpgrade
                      ? @"It installs over the install, into its folder: saved games, settings and files the installer doesn't ship stay, and the files it ships are replaced. Files the old version had and the new one doesn't stay too."
                      : @"It installs the same version over the install, into its folder: saved games, settings and files the installer doesn't ship stay, and the files it ships are replaced."];
    _steps = steps;
    [self tail];
}

- (GMInstallStep *)uninstallStepFor:(GMInstalled *)in
{
    GMGame *g = _request.game;
    GMProduct *p = in.baseID ? [GMInstallPlan productOf:in in:g] : g.orderedProducts.firstObject;
    GMInstallStep *r = [[GMInstallStep alloc] init];
    r.kind = in.baseID ? GMStepDLC : GMStepGame;
    r.method = in.origin == GMInstallUnpacked ? GMMethodRemove : GMMethodUninstaller;
    r.title = p.title ?: in.name;
    r.productTitle = p.title;
    r.program = in.uninstaller;
    r.dir = in.path ?: @"";
    r.version = in.version;
    r.bytes = in.size;
    r.regID = in.gogID;
    return r;
}

- (void)planUninstall
{
    GMGame *g = _request.game;
    _mode = GMPlanUninstall;
    GMInstalled *in = [_installs installedWithID:g.gogID];
    if (!in || in.baseID) {
        _refusal = [NSString stringWithFormat:@"%@ isn't installed", g.title];
        return;
    }
    if ((_refusal = [in uninstallProblemTitled:g.title])) return;
    _target = in.path;
    BOOL unpacked = in.origin == GMInstallUnpacked;

    // Its DLC, the highest uninstaller first; any registered must go first
    NSMutableArray<GMInstalled *> *dlc = [NSMutableArray array];
    for (GMInstalled *d in [_installs dlcOf:g.gogID]) {
        NSString *name = d.name.length ? d.name : [NSString stringWithFormat:@"%lld", (long long)d.gogID];
        NSString *why = [d uninstallProblemTitled:name];
        if (why) {
            _refusal = [@"its DLC " stringByAppendingString:why];
            return;
        }
        // Each DLC uninstaller in the game's folder, and its own: one
        // elsewhere could delete a folder this plan never checked
        if (!GMEqualFold(d.path, in.path)) {
            _refusal = [NSString stringWithFormat:@"its DLC %@ is registered in another folder", name];
            return;
        }
        if (!unpacked) {
            BOOL shared = GMEqualFold(d.uninstaller, in.uninstaller);
            for (GMInstalled *o in dlc) shared |= GMEqualFold(d.uninstaller, o.uninstaller);
            if (shared) {
                _refusal = [NSString stringWithFormat:@"its DLC %@ shares an uninstaller with another registration", name];
                return;
            }
        }
        [dlc addObject:d];
    }
    [dlc sortUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"uninstallerNumber" ascending:NO] ]];
    NSMutableArray *steps = [NSMutableArray array];
    if (!unpacked)
        for (GMInstalled *d in dlc) [steps addObject:[self uninstallStepFor:d]];
    [steps addObject:[self uninstallStepFor:in]];
    _steps = steps;

    // An uninstaller may delete its whole folder: never a drive, the
    // library or the data folder
    NSString *home = GMInstallPath(NSHomeDirectory());
    if (_target.length <= 3 || [_target isEqual:@"/"] || GMEqualFold(_target, home)) {
        _refusal = @"its folder is a drive's root, or the home folder";
        return;
    }
    for (NSString *k in _request.keep) {
        NSString *p = GMInstallPath(k);
        if (p && (GMPathUnder(_target, p) || GMPathUnder(p, _target))) {
            _refusal = [NSString stringWithFormat:@"its folder holds, or is in, %@", GMShownPath(p)];
            return;
        }
    }
    NSString *root = GMInstallPath(_request.root.length ? _request.root : [GMInstallRequest defaultRootFor:_request.os]);
    if (root && GMPathUnder(root, _target)) {
        _refusal = @"its folder holds the install folder, where every game goes";
        return;
    }
    if (_installs.galaxyFolder && GMPathUnder(_installs.galaxyFolder, _target)) {
        _refusal = @"its folder holds Galaxy's games folder";
        return;
    }
    // Nor another game's folder: No would delete it too
    for (GMInstalled *o in _installs.list) {
        if (o != in && o.baseID != g.gogID && o.present && GMPathUnder(o.path, _target)) {
            _refusal = [NSString stringWithFormat:@"its folder holds another game, %@, installed there", o.name.length ? o.name : [NSString stringWithFormat:@"%lld", (long long)o.gogID]];
            return;
        }
    }
    if (unpacked) {
        [self addNote:[NSString stringWithFormat:@"Its folder, %@, is removed with everything in it, saved games and settings kept there too.", GMShownPath(_target)]];
        return;
    }
    for (GMInstallStep *st in _steps) {
        if (!GMInnoPathOK(st.program)) {
            _refusal = @"an uninstaller's path has a character it can't take";
            return;
        }
    }
    [self addNote:@"GOG's uninstaller asks whether to keep saved games. Yes keeps the folder, with the saves and every file it didn't install; No deletes the whole folder."];
    if (dlc.count)
        [self addNote:@"A DLC's uninstaller may ask too: answer Yes there, or it deletes the folder before the game's own uninstaller runs, which leaves the game registered."];
    if (in.saves.length && GMPathUnder(in.saves, in.path))
        _warning = [NSString stringWithFormat:@"Its saved games are in %@, inside that folder: answer Yes to keep them.", GMShownPath(in.saves)];
}

+ (instancetype)planFor:(GMInstallRequest *)request installs:(GMInstalls *)installs
{
    GMInstallPlan *p = [[self alloc] init];
    p->_notes = [NSMutableArray array];
    p->_request = request;
    p->_installs = installs;
    p.game = request.game;
    p.title = request.game.title ?: @"";
    p.mode = request.mode;
    p.steps = @[];
    if (!installs.ok) {
        p.refusal = @"the installed games couldn't be read";
        return p;
    }
    switch (request.mode) {
    case GMPlanUninstall: [p planUninstall]; break;
    case GMPlanUpgrade:
    case GMPlanReinstall: [p planUpgrade]; break;
    default: [p planInstall];
    }
    return p;
}

@end
