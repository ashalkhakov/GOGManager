// GMView: what each file is to the user, which games each view lists, the
// counts on the views, and what the actions would take, from the library
// and the scan, under the settings' filter. Computed into the store
// (GameFile.wanted and category, FileSet.category, Game.views and its
// sums, OldFile.verdict, the Library's counts), so that the server, the
// command line and the desktop app agree.
//
// Categories, for wanted files only (None otherwise):
//   OK            name and exact size match
//   Unverified    size matches, but another part of its set is a reissue
//   Reissue       same name, another size (or, verified, another MD5)
//   New version   missing, but the folder has older installers for the
//                 same OS, or other parts of its set (installers only)
//   New           missing, and none of that
//   In Galaxy     a partial download in !Temp, Galaxy's
//   Unresolved    no exact size yet, so can't tell
//   Suspect       a sparse local file: never OK
//   Partial       a partial download of GOGManager's own, in its queue
//   Ignored       marked by the user: out of the counts and actions
//   Listed elsewhere  another product lists this name at the local size
//   Another build another size in one of the game's other folders
//
// Views: Updates (any Reissue, Unverified, New version, In Galaxy or
// Partial), Missing (any New), Downloaded (local files, none of those and
// nothing suspect), All, and Old (installers no product lists, by
// verdict).
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMLibrary.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *GMViewName(GMViewKind v);
FOUNDATION_EXPORT NSString *GMOldVerdictName(GMOldVerdict v);
// How pressing a category is, for a set's or a game's summary.
FOUNDATION_EXPORT int GMCategoryRank(GMCategory c);
// A file of one of these is downloaded by an action.
FOUNDATION_EXPORT BOOL GMCategoryFetchable(GMCategory c);

// What an action would take, over some games.
@interface GMActionSum : NSObject
@property (nonatomic) NSInteger games, sets, files, galaxy, unresolved;
@property (nonatomic) int64_t bytes;
@property (nonatomic, copy) NSArray<GMGameFile *> *filesToFetch;
@end

@interface GMView : NSObject

// Everything above, computed into the store for folder (the scanned one).
+ (void)computeForFolder:(GMLibraryFolder *)folder library:(GMLibrary *)library settings:(GMSettings *)settings;

// The games a view lists, after a search (title or slug, any case), by title.
+ (NSArray<GMGame *> *)gamesInView:(GMViewKind)view search:(nullable NSString *)search library:(GMLibrary *)library;
+ (NSArray<GMGame *> *)gamesInView:(GMViewKind)view search:(nullable NSString *)search among:(NSArray<GMGame *> *)games;
// The games that pass, after a search, by title.
+ (NSArray<GMGame *> *)games:(NSArray<GMGame *> *)games search:(nullable NSString *)search passing:(BOOL (^)(GMGame *game))test;

// What the view's action takes from games: Update all (Updates) or
// Download all missing (Missing).
+ (GMActionSum *)actionForView:(GMViewKind)view games:(NSArray<GMGame *> *)games;

@end

NS_ASSUME_NONNULL_END
