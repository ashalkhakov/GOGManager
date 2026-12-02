// GMFileSet: files that go together: an installer with its parts, a multi-
// part patch or extra, or one file. Its stored properties are generated
// from the model (GMFileSet+CoreDataProperties.h); its rules are here.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMEntity.h"
#import "GMGameFile.h"

NS_ASSUME_NONNULL_BEGIN

@interface GMFileSet : GMEntity
// Its files, part by part.
@property (nonatomic, readonly) NSArray<GMGameFile *> *orderedMembers;
// Its key in Ignore: the game, and the set's.
@property (nonatomic, readonly) NSString *ignoreKey;
@end

NS_ASSUME_NONNULL_END

#import "GMFileSet+CoreDataProperties.h"
