// GMDownload: a file of a queue item, and its durable record (GMRecord,
// JSON). Its stored properties are generated from the model
// (GMDownload+CoreDataProperties.h); its rules are here.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMEntity.h"
#import "GMRecord.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(int16_t, GMMemberState) {
    GMMemberTodo,        // to fetch
    GMMemberKeep,        // present and verified identical: not fetched
    GMMemberDownloaded,  // every chunk in the partial, to read back
    GMMemberStaged,      // read back, finished in !Temp
    GMMemberPlaced,      // in its folder
    GMMemberFailed,
};

@interface GMDownload : GMEntity
// Its durable record (record, JSON), parsed: an empty one when there is
// none or it can't be read. Set, it is written back.
@property (nonatomic, strong) GMRecord *fileRecord;
// The file it fetches is f: the same name (folded), size and MD5.
- (BOOL)isSameFileAs:(GMGameFile *)f;
@end

NS_ASSUME_NONNULL_END

#import "GMDownload+CoreDataProperties.h"
