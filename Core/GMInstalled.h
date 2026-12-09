// GMInstalled: a game or DLC installed on this machine, and the programs
// it lists (GMProgram). On Windows, GOG's registration of it (GOG's
// installers, Inno Setup's, and Galaxy's register alike); on Linux and
// macOS, GOGManager's own record of the installer it unpacked, or handed
// to Lutris.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(int16_t, GMInstallOrigin) {
    GMInstallOffline,   // GOG's offline installer (Windows)
    GMInstallGalaxy,    // Galaxy's: its file list, or under its games
                        // folder (or an offline install Galaxy has since
                        // updated)
    GMInstallUnpacked,  // GOG's Linux or macOS installer, unpacked by
                        // GOGManager into a folder of its own
    GMInstallLutris,    // a Windows installer handed to Lutris (Linux)
};

FOUNDATION_EXPORT NSString *GMInstallOriginName(GMInstallOrigin o);

// A path as the platform shows it: C:\GOG Games\X on Windows.
FOUNDATION_EXPORT NSString *GMShownPath(NSString *path);
// Whether path is dir or below it: by name, in any letter case on Windows
// and macOS. Both absolute, with forward slashes and none trailing.
FOUNDATION_EXPORT BOOL GMPathUnder(NSString *_Nullable path, NSString *_Nullable dir);
// A path as GOGManager compares them: absolute (a drive's on Windows),
// forward slashes, none trailing (but a drive's root keeps it: "C:/"); nil
// if it isn't absolute.
FOUNDATION_EXPORT NSString *_Nullable GMInstallPath(NSString *_Nullable path);

@interface GMProgram : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *path;  // absolute
@property (nonatomic, copy) NSString *dir;   // its working directory
@property (nonatomic, copy) NSString *args;  // as listed, quotes and all
@property (nonatomic) BOOL primary;          // the one GOG starts by default
@property (nonatomic) BOOL tool;             // settings, an editor: not the game
// What remembers it as a game's default, for Play.
@property (nonatomic, readonly) NSDictionary<NSString *, NSString *> *choice;
// Started, without waiting for it: nil, or why not.
- (nullable NSString *)launch;
@end

@interface GMInstalled : NSObject
@property (nonatomic) int64_t gogID;
@property (nonatomic) int64_t baseID;  // the game a DLC depends on, else 0
@property (nonatomic, copy) NSString *name;  // as the installer had it
@property (nonatomic, copy, nullable) NSString *path;  // its folder (GMInstallPath)
@property (nonatomic, copy) NSString *version;
@property (nonatomic, copy) NSString *language;  // Inno's name: "english"
@property (nonatomic, copy, nullable) NSString *code;  // "en-US"
@property (nonatomic, copy, nullable) NSString *date;  // "2026-11-29 19:47:02"
@property (nonatomic, copy, nullable) NSString *saves;  // its saved games' folder
// Its uninstaller, unins###.exe directly in path, agreeing with Inno's
// entry; nil without one. Unpacked installs have none: GOGManager removes
// their folder.
@property (nonatomic, copy, nullable) NSString *uninstaller;
@property (nonatomic) int uninstallerNumber;  // that ###, -1 without one
@property (nonatomic) int64_t size;  // bytes, as estimated; -1 if unknown
@property (nonatomic) GMInstallOrigin origin;
@property (nonatomic) BOOL present;  // its folder exists
@property (nonatomic, copy) NSArray<GMProgram *> *programs;
// Lutris's name for it (GMInstallLutris).
@property (nonatomic, copy, nullable) NSString *lutrisSlug;

// Why a fresh install of its game can't go over it, or nil (adding a note
// to notes when its registration, whose folder is gone, is replaced).
- (nullable NSString *)freshInstallProblem:(NSMutableArray<NSString *> *)notes;
// Why it can't be uninstalled, as title, or nil.
- (nullable NSString *)uninstallProblemTitled:(NSString *)title;
// The program Play runs: the remembered one (choice), by its path and
// arguments (DOSBox games run one program with several), else by its
// name; else GOG's primary; else the first. nil if there are none.
- (nullable GMProgram *)programFor:(nullable NSDictionary<NSString *, NSString *> *)choice;
// Its record (Linux and macOS), and from one.
@property (nonatomic, readonly) NSDictionary *record;
+ (nullable instancetype)installedFromRecord:(NSDictionary *)record;
@end

NS_ASSUME_NONNULL_END
