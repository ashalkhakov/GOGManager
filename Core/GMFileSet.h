// GMFileSet: files that go together: an installer with its parts, a multi-
// part patch or extra, or one file.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMEntity.h"
#import "GMGameFile.h"

NS_ASSUME_NONNULL_BEGIN

// A set's key as shown: its stem and version, without the "@" between
// them when it has no version.
FOUNDATION_EXPORT NSString *GMShownSetKey(NSString *key);

@interface GMFileSet : GMEntity
// Its files, part by part.
@property (nonatomic, readonly) NSArray<GMGameFile *> *orderedMembers;
// Its key in Ignore: the game, and the set's.
@property (nonatomic, readonly) NSString *ignoreKey;
// The product its files are of: the game (first) or a DLC.
@property (nonatomic, readonly, nullable) GMProduct *product;
// Its first part's: what GOG lists of it.
@property (nonatomic, readonly, nullable) GMGameFile *first;
@property (nonatomic, readonly) NSString *language;
@property (nonatomic, readonly, nullable) NSString *version;
@property (nonatomic, readonly) int64_t bytes;
// One of its game's own installers (not a DLC's) for os.
- (BOOL)isGameInstallerFor:(NSString *)os;
// Every part in the folder at the size GOG lists, none sparse.
@property (nonatomic, readonly) BOOL whollyDownloaded;
// It can be installed: every part named and resolved, none in doubt,
// wholly downloaded, all in one folder (Inno looks for its .bin files
// beside its .exe).
@property (nonatomic, readonly) BOOL readyToInstall;
// Whether ver, as a registration has it, is this set's: the version GOG
// lists, or the one in its file name (GOG lists older installers by build
// alone, "(gog-4)", while they register their name's: setup_avernum_2.1.0.4.exe
// registers 2.1.0.4).
- (BOOL)isVersion:(nullable NSString *)ver;
@end

NS_ASSUME_NONNULL_END

#import "GMFileSet+CoreDataProperties.h"
