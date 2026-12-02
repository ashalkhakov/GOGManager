// GMGame: a game the account owns, as GOG lists it (the library, by sync).
// Its stored properties are generated from the model
// (GMGame+CoreDataProperties.h); its rules are here.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMEntity.h"
#import "GMGameFile.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(int16_t, GMViewKind) {
    GMViewUpdates,
    GMViewMissing,
    GMViewDownloaded,
    GMViewAll,
    GMViewOld,
    GMViewCount,
};

@interface GMGame : GMEntity
// Products in listing order, the game first; files in listing order.
@property (nonatomic, readonly) NSArray<GMProduct *> *orderedProducts;
@property (nonatomic, readonly) NSArray<GMGameFile *> *orderedFiles;
@property (nonatomic, readonly) NSArray<GMFileSet *> *orderedSets;
// GOG flagged it updated since its files were last resolved.
@property (nonatomic, readonly) BOOL marked;
// Its key in Ignore.
@property (nonatomic, readonly) NSString *ignoreKey;
// The language its installers fall back to under the filter's languages:
// none of them listed in any, the first one listed (as magog's sync and
// view do). nil when one is, or when langs is empty (every language).
- (nullable NSString *)fallbackLanguageFor:(NSArray<NSString *> *)langs;
@end

NS_ASSUME_NONNULL_END

#import "GMGame+CoreDataProperties.h"
