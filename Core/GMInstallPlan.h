// GMInstallPlan: what installing a game runs, and where; or uninstalling,
// upgrading or reinstalling it. Made from a GMInstallRequest, the library
// (as the server has it) and this machine's GMInstalls; GMInstallTask runs
// it.
//
// How a set is installed depends on this machine:
//   Windows  GOG's offline installers (Inno Setup), unattended (/SILENT:
//            only their progress window shows, and Windows asks for
//            consent once each); GOG's older setups stop at their license
//            page when silent, and go again with their window. An
//            installer's exit code says little (GOG's setups crash after a
//            good install), so each step is judged by the registrations it
//            leaves. GOG's uninstallers ask whether to keep saved games
//            despite /SUPPRESSMSGBOXES, and "No" deletes the whole folder,
//            so the plan says so first.
//   Linux    GOG's installer (a MojoSetup .sh) unpacked: its data/noarch,
//            the game as GOG ships it, into a folder of its own; with
//            Lutris, a Windows installer handed to it instead, into a Wine
//            prefix of its own (GMLutris).
//   macOS    GOG's installer package's payload, or a disk image's app,
//            copied into a folder of its own.
// Unpacked games are GOGManager's own record (GMInstalls), and an
// uninstall removes their folder.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMModel.h"
#import "GMInstalls.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(int16_t, GMPlanMode) {
    GMPlanInstall,
    GMPlanUninstall,
    GMPlanUpgrade,    // another version over the install, in its folder
    GMPlanReinstall,  // or the same one again
};

typedef NS_ENUM(int16_t, GMStepKind) {
    GMStepGame,   // the game's own installer, or uninstaller
    GMStepDLC,    // a DLC's, into the game's folder, or out of it
    GMStepExtra,  // an extra's (classic versions and such), in a folder of its own
};

typedef NS_ENUM(int16_t, GMStepStatus) {
    GMStepReady,      // to run
    GMStepOff,        // left out: unchecked
    GMStepDone,
    GMStepCancelled,  // the installer was cancelled, or consent declined
    GMStepFailed,
    GMStepSkipped,    // not run: one before it failed, or a stop
    GMStepDetached,   // GOGManager quit while it ran, which it still does
};

typedef NS_ENUM(int16_t, GMInstallMethod) {
    GMMethodInno,         // a Windows setup, run
    GMMethodUninstaller,  // its uninstaller, run
    GMMethodShell,        // a Linux .sh, unpacked
    GMMethodPackage,      // a macOS .pkg, its payload copied
    GMMethodDiskImage,    // a macOS .dmg, its app copied
    GMMethodLutris,       // a Windows setup, handed to Lutris
    GMMethodRemove,       // an unpacked install's folder, removed
};

FOUNDATION_EXPORT NSString *GMStepWord(GMStepStatus status, GMPlanMode mode);

// This machine's OS as GOG names it: windows, mac or linux.
FOUNDATION_EXPORT NSString *GMThisOS(void);
// A game's folder name from its title: printable ASCII only, letters such
// as é made plain, marks such as ™ dropped, what Windows forbids in a name
// dropped (a colon becomes " -"), spaces collapsed, at most 64 bytes; the
// slug if that leaves nothing usable.
FOUNDATION_EXPORT NSString *GMInstallName(NSString *title, NSString *slug);
// Whether Inno can take a path quoted: no quote or control character, and
// no backslash before the closing quote.
FOUNDATION_EXPORT BOOL GMInnoPathOK(NSString *_Nullable path);
// A setup's arguments: unattended, or with its window, into dir, in Inno's
// language inno (or setup's own choice), logging to log.
FOUNDATION_EXPORT NSString *GMSetupArguments(NSString *dir, NSString *_Nullable inno, NSString *log, BOOL window);
// An uninstaller's: unattended, logging to log. GOG's still asks about
// saved games.
FOUNDATION_EXPORT NSString *GMUninstallerArguments(NSString *log);
// An exit code as Windows shows it: hex for an NTSTATUS crash.
FOUNDATION_EXPORT NSString *GMExitCode(int64_t code);

@interface GMInstallRequest : NSObject
@property (nonatomic) GMPlanMode mode;  // Install, Uninstall, or Upgrade
                                        // (Reinstall when the version is the same)
@property (nonatomic, strong) GMGame *game;
// A set to install by itself, or nil: the game and its downloaded DLC.
@property (nonatomic, strong, nullable) GMFileSet *set;
@property (nonatomic, copy) NSArray<NSString *> *languages;  // GOG's names, preferred first
@property (nonatomic, copy) NSString *os;  // GMThisOS() but in the tests
// Where games go (default: GMInstallRequest's defaultRoot).
@property (nonatomic, copy) NSString *root;
// Never installed into, nor may an uninstall hold them: the library (when
// it is local), the data folder, the record's folder.
@property (nonatomic, copy) NSArray<NSString *> *keep;
// Windows' setups show their windows from the start (else only one that
// stops unattended).
@property (nonatomic) BOOL window;
// Linux: a game with only Windows installers is handed to Lutris.
@property (nonatomic) BOOL lutris;
+ (NSString *)defaultRootFor:(NSString *)os;
@end

@interface GMInstallStep : NSObject
@property (nonatomic, strong, nullable) GMFileSet *set;  // nil: an uninstaller
@property (nonatomic, copy, nullable) NSString *productTitle;
@property (nonatomic) GMStepKind kind;
@property (nonatomic) GMStepStatus status;
@property (nonatomic) GMInstallMethod method;
@property (nonatomic, copy) NSString *title;  // the product's, or the extra's name
// Its setup program once fetched, or its uninstaller: absolute.
@property (nonatomic, copy, nullable) NSString *program;
@property (nonatomic, copy) NSString *dir;  // where it installs, or out of
@property (nonatomic, copy, nullable) NSString *language;  // GOG's, or nil (an extra)
@property (nonatomic, copy, nullable) NSString *inno;  // Inno's, for /LANG
@property (nonatomic, copy, nullable) NSString *version;
@property (nonatomic) int64_t bytes;  // its parts'; an uninstall's estimate, or -1
@property (nonatomic) NSInteger parts;
@property (nonatomic, copy, nullable) NSString *log;  // the log it writes, once it runs
@property (nonatomic, copy, nullable) NSString *arguments;
@property (nonatomic) int64_t code;   // its exit code, when it ran
@property (nonatomic) int64_t regID;  // the registration it made, or 0; that it removes
@property (nonatomic, copy, nullable) NSString *note;  // why it failed, or what it registered as
@property (nonatomic) BOOL window;   // a setup run with its window
@property (nonatomic) BOOL stopped;  // a setup that stopped, unattended, at its license page
@property (nonatomic, copy, nullable) NSString *lutrisSlug;  // the game's in Lutris, once it installed it
// What it is, in a line: its title, language, version, and its parts'
// size (an uninstall's estimate).
@property (nonatomic, readonly) NSString *line;
@end

@interface GMInstallPlan : NSObject
@property (nonatomic, readonly, copy) NSArray<GMInstallStep *> *steps;
@property (nonatomic, readonly) GMPlanMode mode;
@property (nonatomic, readonly, strong) GMGame *game;
@property (nonatomic, readonly, copy) NSString *title;
// The folder the first step installs into, or the install's the steps remove.
@property (nonatomic, readonly, copy, nullable) NSString *target;
@property (nonatomic, copy, nullable) NSString *refusal;  // why nothing may run
@property (nonatomic, readonly, copy) NSArray<NSString *> *notes;  // what the dialog and the CLI say besides
@property (nonatomic, readonly, copy, nullable) NSString *warning;
@property (nonatomic, copy, nullable) NSString *left;  // a folder an uninstall left behind, once run
- (void)addNote:(NSString *)note;

+ (instancetype)planFor:(GMInstallRequest *)request installs:(GMInstalls *)installs;
// What Upgrade or Reinstall would install over a game's install: its own
// installer for this OS in the installed language, the installed
// version's if listed, else the only one; nil if none. upgrade: its
// version isn't the installed one.
+ (nullable GMFileSet *)upgradeSetOf:(GMGame *)game over:(GMInstalled *)installed os:(NSString *)os upgrade:(nullable BOOL *)upgrade;
// Whether Upgrade has a downloaded installer of another version to
// install over a game's install, made by GOG's installer, and present.
+ (BOOL)upgradeReadyFor:(GMGame *)game over:(GMInstalled *)installed os:(NSString *)os;
// The library's product a DLC registration is, by title in any case.
+ (nullable GMProduct *)productOf:(GMInstalled *)installed in:(GMGame *)game;
@end

NS_ASSUME_NONNULL_END
