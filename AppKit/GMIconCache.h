// GMIconCache: each game's icon, as magog shows them beside the titles.
// The sync keeps each game's icon address (GOG's products API); the icon
// itself is fetched here, once, from GOG's image servers only
// (GMIconURLAllowed), checked to be a PNG, and kept on disk under the
// game's id and its address, so a new address is fetched anew.
//
// Asked from the main thread; fetched in the background, a few at once;
// loaded is called on the main thread as each one comes.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface GMIconCache : NSObject

// folder: where the PNGs are kept, made if need be.
- (instancetype)initWithFolder:(NSString *)folder;
// The user's caches folder's GOGManager/Icons (GM_ICON_CACHE instead,
// when set: the self-test's).
+ (NSString *)defaultFolder;

// The icon if it is here; else nil, and it is fetched (if its address is
// GOG's), loaded called once it comes. A failed one is not asked again.
- (nullable NSImage *)iconOfGame:(int64_t)gogID url:(nullable NSString *)url;

@property (nonatomic, copy, nullable) void (^loaded)(int64_t gogID);
// The icons loaded so far (the self-test's).
@property (nonatomic, readonly) NSUInteger loadedCount;

@end

NS_ASSUME_NONNULL_END
