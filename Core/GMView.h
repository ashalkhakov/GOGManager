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

typedef NS_ENUM(int16_t, GMCategory) {
    GMCategoryNone,
    GMCategoryOK,
    GMCategoryUnverified,
    GMCategoryReissue,
    GMCategoryNewVersion,
    GMCategoryNew,
    GMCategoryGalaxy,
    GMCategoryUnresolved,
    GMCategorySuspect,
    GMCategoryPartial,
    GMCategoryIgnored,
    GMCategoryListed,
    GMCategoryElsewhere,
    GMCategoryCount,
};

typedef NS_ENUM(int16_t, GMViewKind) {
    GMViewUpdates,
    GMViewMissing,
    GMViewDownloaded,
    GMViewAll,
    GMViewOld,
    GMViewCount,
};

typedef NS_ENUM(int16_t, GMOldVerdict) {
    GMOldSuperseded,  // a current installer set for its OS is in place
    GMOldOnlyCopy,    // none is: the only installer for that OS
    GMOldMaybe,       // the library isn't fully named: no verdict
    GMOldReplaced,    // in old/<date>/, where a reissued set was moved
    GMOldNotOld,      // another game lists it (GMOldElsewhere): not shown
};

FOUNDATION_EXPORT NSString *GMCategoryName(GMCategory c);
FOUNDATION_EXPORT NSString *GMViewName(GMViewKind v);
FOUNDATION_EXPORT NSString *GMOldVerdictName(GMOldVerdict v);
// How pressing a category is, for a set's or a game's summary.
FOUNDATION_EXPORT int GMCategoryRank(GMCategory c);
// What the update action takes: a set in one of these.
FOUNDATION_EXPORT BOOL GMCategoryUpdating(GMCategory c);
// A file of one of these is downloaded by an action.
FOUNDATION_EXPORT BOOL GMCategoryFetchable(GMCategory c);
// "g:<game id>", "<game id>:<set key>", "<game id>:<folded filename>".
FOUNDATION_EXPORT NSString *GMIgnoreKeyOfGame(GMGame *game);
FOUNDATION_EXPORT NSString *GMIgnoreKeyOfSet(GMFileSet *set);
FOUNDATION_EXPORT NSString *GMIgnoreKeyOfFile(GMGameFile *file);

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

// What the view's action takes from games: Update all (Updates) or
// Download all missing (Missing).
+ (GMActionSum *)actionForView:(GMViewKind)view games:(NSArray<GMGame *> *)games;

@end

NS_ASSUME_NONNULL_END
