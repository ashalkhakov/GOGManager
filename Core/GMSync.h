// GMSync: the library brought up to date with GOG, in stages, each
// waiting for the one before:
//
//  1. The listing, every page, and the product ids the account owns.
//     Without the whole listing, nothing changes.
//  2. The listing into the store; GOG's "updated" flags become marks,
//     saved before anything else is fetched (fetching a game's details
//     clears GOG's flag: docs/gog-notes.md).
//  3. For each product owned since the last sync that is not a listed
//     game (a DLC just bought or given, which the listing doesn't show),
//     the games it requires (v2/games).
//  4. Each game's details, when older than a day, and always for a
//     marked game or one with such a DLC.
//  5. Every wanted file without a record resolved, every file of a marked
//     game (whatever the filter), and the oldest thirtieth of the other
//     records (a rolling refresh): everything with force. With names,
//     every other file to its name alone, completing the name index.
//  6. The icons: those missing, or all once a day.
//  7. A mark is cleared once its game's details were fetched and every
//     file of it resolved without error; a new product is known once its
//     games' details were fetched.
//
// Run on any thread but the main one: the store is used through the
// context's own queue, and the requests run eight at a time.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMGOG.h"
#import "GMLibrary.h"

NS_ASSUME_NONNULL_BEGIN

// What a sync takes: by OS and language, extras or not.
@interface GMFilter : NSObject
@property (nonatomic, copy) NSArray<NSString *> *oses;   // empty: all
@property (nonatomic) BOOL noOSes;                       // none checked: no installers
@property (nonatomic, copy) NSArray<NSString *> *langs;  // GOG's names; empty: all
@property (nonatomic) BOOL noExtras;
+ (instancetype)filterOfSettings:(nullable GMSettings *)settings;
// fallback: the file's game's GMFallbackLanguage under this filter
- (BOOL)wants:(GMGameFile *)file fallback:(nullable NSString *)fallback;
@end

@interface GMSync : NSObject

- (instancetype)initWithGOG:(GMGOG *)gog context:(NSManagedObjectContext *)context;

@property (nonatomic) BOOL force;   // everything again, ignoring what is known
@property (nonatomic) BOOL names;   // every file to its name, for the Old view
@property (nonatomic, strong, nullable) GMFilter *filter;  // default: the settings'
@property (nonatomic, strong, nullable) GMCancel *cancel;
@property (nonatomic) NSUInteger parallel;  // requests at once, 8
// Only these games (gog ids) checked with GOG: their details fetched
// again, and every file of theirs resolved again (those the filter leaves
// out to their names), nothing else; no icons. Recycling checks so.
@property (nonatomic, copy, nullable) NSSet<NSNumber *> *onlyGames;
// After a run with onlyGames: those checked whole, and why each other
// one wasn't.
@property (nonatomic, readonly, copy) NSSet<NSNumber *> *checkedGames;
@property (nonatomic, readonly, copy) NSDictionary<NSNumber *, NSString *> *uncheckedWhy;

// Each line of the sync's report, as it goes.
@property (nonatomic, copy, nullable) void (^log)(NSString *line);
// The stage, and how far into it.
@property (nonatomic, copy, nullable) void (^progress)(NSString *stage, NSInteger done, NSInteger total);

// Run it: the number of failures (0 when all went well), or -1 when the
// library couldn't be synced at all.
- (NSInteger)run;

@end

// The settings, made if there are none yet; likewise the account.
FOUNDATION_EXPORT GMSettings *GMSettingsIn(NSManagedObjectContext *context);
FOUNDATION_EXPORT GMAccount *GMAccountIn(NSManagedObjectContext *context);

NS_ASSUME_NONNULL_END
