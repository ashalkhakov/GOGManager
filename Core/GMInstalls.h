// GMInstalls: what is installed on this machine (GMInstalled), by id.
//
// On Windows, GOG's registrations: its installers (Inno Setup) register a
// game under SOFTWARE\GOG.com\Games\<id> of HKEY_LOCAL_MACHINE, in the
// 32-bit view, beside Inno's own uninstall entry, Uninstall\<id>_is1. A
// DLC registers on its own, with dependsOn its game's id, the game's
// folder as its path, and an uninstaller of its own there (unins001.exe
// and on). Value names come in either case: older installers capitalize
// them. Galaxy's installs register the same way, so they are told apart
// by Galaxy's file list in the folder (goggame-galaxyFileList.ini counting
// files: offline installers write one counting only folders), or by a
// folder under Galaxy's games folder. Galaxy leaves registrations behind
// whose folders are gone. A game's programs are its goggame-<id>.info's
// playTasks, else the one its registration names.
//
// On Linux and macOS, GOGManager's own record (a JSON file in its
// Application Support folder) of the installers it unpacked or handed to
// Lutris.
//
// Reading changes nothing.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMInstalled.h"
#import "GMRegistry.h"

NS_ASSUME_NONNULL_BEGIN

@interface GMInstalls : NSObject
// This machine's: Windows' registry, else the record at recordFile.
+ (instancetype)onThisMachine;
+ (instancetype)fromRegistry:(GMRegistry *)registry;
+ (instancetype)fromRecord:(NSURL *)file;
// Where this machine's record of its installs, its id (GMMachine) and
// Play's choices are kept: the data folder, as each system keeps an app's
// (Application Support/GOGManager, %LOCALAPPDATA%\GOGManager,
// $XDG_DATA_HOME/gogmanager), or as set (the command line's --datadir).
+ (NSString *)folder;
+ (void)setFolder:(nullable NSString *)folder;
// The record's file there (Linux and macOS).
+ (NSURL *)recordFile;

// Read, or there are none; NO when they couldn't be.
@property (nonatomic, readonly) BOOL ok;
@property (nonatomic, readonly, copy) NSArray<GMInstalled *> *list;  // by id
// Galaxy's games folder (GMInstallPath), or nil.
@property (nonatomic, readonly, copy, nullable) NSString *galaxyFolder;

- (nullable GMInstalled *)installedWithID:(int64_t)gogID;
// A game's DLC installed, present or not.
- (NSArray<GMInstalled *> *)dlcOf:(int64_t)gogID;

// The program Play runs for a game, as remembered (GMInstalled's choice),
// or nil; and remembering one (nil: forgotten). Kept beside the record.
+ (nullable NSDictionary<NSString *, NSString *> *)choiceFor:(int64_t)gogID;
+ (BOOL)remember:(nullable NSDictionary<NSString *, NSString *> *)choice for:(int64_t)gogID;
+ (nullable NSDictionary<NSString *, NSString *> *)choiceFor:(int64_t)gogID inFile:(NSURL *)file;
+ (BOOL)remember:(nullable NSDictionary<NSString *, NSString *> *)choice for:(int64_t)gogID inFile:(NSURL *)file;

// The record changed: one added in place of any of its id, or removed.
+ (BOOL)record:(GMInstalled *)installed inFile:(NSURL *)file;
+ (BOOL)forget:(int64_t)gogID inFile:(NSURL *)file;
@end

NS_ASSUME_NONNULL_END
