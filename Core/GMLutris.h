// GMLutris: Lutris as GOGManager hands it a Windows-only game. Its
// community installer for GOG's when lutris.net has one GOGManager can
// fill (found by the game's GOG id, as Lutris's own GOG service finds
// games), the installers GOGManager fetched linked into Lutris's cache where
// it looks for the files it asks the user to select; else GOGManager's own,
// a Wine prefix running GOG's setups.
// And where Lutris installed a game.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class GMGame, GMInstallStep, GMCancel;

@interface GMLutris : NSObject
// The installers lutris.net has for the Lutris games of a GOG id; nil when
// it couldn't be asked.
+ (nullable NSArray<NSDictionary *> *)installersForGOGID:(int64_t)gogID cancel:(nullable GMCancel *)cancel;
// The first of installers made for GOG's (its version names GOG) whose
// files to select are as many as files, each named for one of them in
// order (the setup first, then its parts); nil when none is.
+ (nullable NSDictionary *)GOGInstaller:(NSArray<NSDictionary *> *)installers files:(NSArray<NSString *> *)files;
// Puts files, as links, where Lutris looks for the files that installer
// names in its cache, so that Lutris finds them selected; files are absolute.
+ (BOOL)linkFiles:(NSArray<NSString *> *)files forInstaller:(NSDictionary *)installer cache:(NSString *)cache problem:(NSString *_Nullable *_Nonnull)problem;
// The folder Lutris caches installers' files in, as Lutris finds it from
// the environment's home and XDG folders and its lutris.conf.
+ (NSString *)installerCacheIn:(NSDictionary<NSString *, NSString *> *)env;
// The slug Lutris knows an installer's game by.
+ (nullable NSString *)gameSlugOf:(NSDictionary *)installer;
// GOGManager's own installer of a game: a Wine prefix of its own, each
// step's setup run into C:\GOG Games\<name>, and a launcher that starts
// GOG's "Launch" shortcut there; and the slug it gives the game.
+ (NSString *)wineScriptFor:(GMGame *)game steps:(NSArray<GMInstallStep *> *)steps;
+ (NSString *)wineSlugFor:(GMGame *)game;
// Where Lutris installed the game of a slug, or nil: from what lutris
// --list-games --json prints, the list on lines of its own among Lutris's
// log lines.
+ (nullable NSString *)directoryOfGame:(NSString *)slug lutris:(NSString *)lutris;
+ (nullable NSString *)directoryOfGame:(NSString *)slug inList:(NSString *)output;
@end

NS_ASSUME_NONNULL_END
