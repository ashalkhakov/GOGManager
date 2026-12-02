// GMLibrary: the games, products and files the account owns, kept in the
// store as GOG lists them. The listing (getFilteredProducts, 100 games a
// page) makes the games; each game's details (gameDetails/ID.json) its
// products (the game first, then its DLCs, whose files all go in the
// game's folder) and their files: installers by language and OS, then
// extras. A file keeps what resolving it found (its name at the CDN, its
// exact size and MD5) while GOG lists the same version and stated size.
//
// Files that go together form sets: an installer <stem>.exe with
// <stem>-1.bin up to -N.bin, or <stem>_part_1.zip up to _part_N.zip, of
// one product, kind, OS, language and version; failing that, files whose
// GOG names carry a consistent "(Part N of M)". Every other file is a set
// of its own.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMModel.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(int16_t, GMKind) {
    GMKindInstaller,
    GMKindPatch,
    GMKindExtra,
};

enum : NSUInteger {
    GMGoneMax = 16,  // files GOG won't name, yet the name index counts as complete
};

@interface GMGameFile (GMLibrary)
// Resolved for what GOG lists now: a name, maybe more, not gone.
@property (nonatomic, readonly) BOOL resolved;
// What resolving found is still about this version and stated size.
@property (nonatomic, readonly) BOOL recordCurrent;
@property (nonatomic, readonly) GMGame *game;
@property (nonatomic, readonly) BOOL isDLC;
@end

@interface GMGame (GMLibrary)
// Products in listing order, the game first; files in listing order.
@property (nonatomic, readonly) NSArray<GMProduct *> *orderedProducts;
@property (nonatomic, readonly) NSArray<GMGameFile *> *orderedFiles;
@property (nonatomic, readonly) NSArray<GMFileSet *> *orderedSets;
@property (nonatomic, readonly) BOOL marked;  // GOG flagged it updated since its files were last resolved
@end

@interface GMFileSet (GMLibrary)
@property (nonatomic, readonly) NSArray<GMGameFile *> *orderedMembers;
@end

// The listing's "url", the path of a game's store page, or nil unless a
// plain path.
FOUNDATION_EXPORT NSString *_Nullable GMPagePath(id _Nullable url);

@interface GMLibrary : NSObject

- (instancetype)initWithContext:(NSManagedObjectContext *)context;
@property (nonatomic, readonly, strong) NSManagedObjectContext *context;

// Every game, in listing order.
- (NSArray<GMGame *> *)games;
- (nullable GMGame *)gameWithID:(int64_t)gogID;

// The listing's pages, in order, each with when GOG sent it: games made
// or updated, in the listing's order, and those no longer listed
// deleted. GOG's "updated" flags become marks (seen when the page was
// sent). NO, and nothing changed, if a page is not a listing.
- (BOOL)takeListing:(NSArray<NSDictionary *> *)pages sentAt:(NSArray<NSDate *> *)sentAt error:(NSError **)error;

// A game's details: its products and files made anew, each file that GOG
// still lists (by manualUrl) keeping what was found of it.
- (void)takeDetails:(NSDictionary *)details forGame:(GMGame *)game fetchedAt:(NSDate *)at;

// The sets of a game's files, made anew.
- (void)groupSets:(GMGame *)game;
- (void)groupAllSets;

// Every resolved file by its case-folded name, across all games.
- (NSDictionary<NSString *, NSArray<GMGameFile *> *> *)nameIndex;

// Every file's name known, every game's details loaded: the name index
// can say a name is listed by no game.
- (BOOL)named;

@end

// The language a game's files are wanted in when none of them is in
// langs: its first, in listing order; nil if langs matches one of its
// languages, or takes them all. The view, the sync and the scan share it,
// so what the view wants is also what gets resolved.
NSString *_Nullable GMFallbackLanguage(NSArray<GMGameFile *> *files, NSArray<NSString *> *langs);

NS_ASSUME_NONNULL_END
