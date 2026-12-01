// GMFolder: what the scan and the downloads need to know of a folder's
// entries, beyond NSFileManager's: whether a file is sparse (allocated
// short of its size: a download never finished, never trusted as whole),
// whether an entry is a link (never followed into), and a file's identity
// (volume and index), so that a folder later found elsewhere is not taken
// for the one changes were allowed on. And Galaxy's partial downloads:
//
//   <dir>/<slug>/!Temp/<slug>/<file>.download, beside <file>.state
//
// The .download is allocated at full size; one without a .state was
// never started. The .state is a version byte (2) and a little-endian u32
// count of 10 MiB chunks, then per chunk: its state (0 not started, 1 in
// progress, 2 done), a u32 count of sub-chunks, and one byte per
// sub-chunk. Galaxy writes one sub-chunk per chunk, flagged 1 unless not
// started.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface GMEntry : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic) BOOL isDirectory;
@property (nonatomic) BOOL isLink;     // a symbolic link, junction or other reparse point
@property (nonatomic) BOOL sparse;
@property (nonatomic) int64_t size;
@property (nonatomic) int64_t mtime;   // ms
@end

typedef struct {
    uint64_t volume;
    uint64_t index;
    BOOL ok;
} GMFileID;

FOUNDATION_EXPORT BOOL GMSameFileID(GMFileID a, GMFileID b);

// Whether two modification times (ms) are a file's same one: within 2
// seconds. FAT keeps times to 2 seconds, and an SMB share's change in the
// second after a write is closed (the client's own time, then the
// server's), as rsync's --modify-window allows.
#define GMMTimeWindow 2000
FOUNDATION_EXPORT BOOL GMSameMTime(int64_t a, int64_t b);

// The entries of a folder, in the order the file system lists them; nil
// if it can't be listed.
FOUNDATION_EXPORT NSArray<GMEntry *> *_Nullable GMList(NSString *path);
FOUNDATION_EXPORT GMEntry *_Nullable GMStat(NSString *path);
FOUNDATION_EXPORT GMFileID GMFileIDOf(NSString *path);

typedef NS_ENUM(uint8_t, GMChunkState) {
    GMChunkTodo,
    GMChunkStarted,
    GMChunkDone,
};

// A .state's chunk states, or nil if malformed. plain: every record in
// one of the three shapes Galaxy writes.
FOUNDATION_EXPORT NSData *_Nullable GMStateDecode(NSData *state, BOOL *_Nullable plain);
// A .state as Galaxy writes it, each chunk done or not started (one in
// progress is written as not started).
FOUNDATION_EXPORT NSData *GMStateEncode(NSData *chunkStates);

typedef struct {
    int64_t size;  // of the .download
    int32_t chunks;
    int32_t done;
    int32_t started;
    BOOL hasState;
    BOOL valid;    // the .state could be read
} GMPartial;

FOUNDATION_EXPORT GMPartial GMPartialOf(NSData *_Nullable state, int64_t size);

NS_ASSUME_NONNULL_END
