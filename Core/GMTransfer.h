// GMTransfer: one file from GOG's CDN into a partial in !Temp, read back,
// and staged, in Galaxy's layout, so either can continue the other's
// download:
//
//   <folder>/!Temp/<slug>/<file>.download, beside <file>.state
//
// Its durable record (GMRecord, kept on the Download entity) names every
// file it made by identity, so no moment leaves a file it can't tell is
// its own:
//   1. create <file>.gogmanager-<id>d and size it (free space checked)
//   2. record its identity, close it
//   3. rename it to <file>.download, never replacing, and reopen it
//   4. likewise <file>.gogmanager-<id>s, written all not started,
//      becomes <file>.state
// Chunks (10 MiB) are fetched in order and checked by MD5 before they are
// written. Every 5 s the .download is flushed before the .state is
// written, so a .state never claims a chunk that isn't on the disk. On
// reopening, chunks not marked done are checked against their MD5s, so
// those written since the last .state count too. An extra has no
// checksum XML: its chunks' MD5s are recorded as received, and the
// CDN's ETag (Fastly's is the file's MD5) checks the whole.
//
// No signed CDN address leaves the transfer: not in a record, an error
// or a log.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMGOG.h"
#import "GMSafeFS.h"
#import "GMRecord.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, GMOutcome) {
    GMOutDownloaded = 1,  // every chunk done: read it back next
    GMOutStaged,          // read back and staged as <file> in !Temp
    GMOutBadChunks,       // the read-back found bad chunks, to fetch again
    GMOutReissued,        // GOG changed the file: the record has its new
                          //   size and MD5, the partial is to discard
    GMOutGone,            // GOG no longer offers it
    GMOutHeld,            // wait until the record's heldUntil
    GMOutBlocked,         // needs the user: error says why
    GMOutSpace,           // not enough free space
    GMOutFailed,          // error says why
    GMOutDiscarded,       // the member's files are gone
    GMOutGalaxy,          // Galaxy is running where this would write
    GMOutPresent,         // another program finished it and put it in place
};

// The first of Galaxy's programs found running, or nil.
FOUNDATION_EXPORT NSString *_Nullable GMGalaxyRunning(void);
// Galaxy's gate: why a write into folder must wait for Galaxy, or nil to
// go ahead. While Galaxy runs, nothing is written in a game folder whose
// !Temp holds files the queue doesn't own (owned: GMFileIDString
// identities, and "n:<slug>/<file>" folded, of files a starting job may
// create), and nothing at all to a partial adopted from Galaxy.
FOUNDATION_EXPORT NSString *_Nullable GMGalaxyGate(GMSafeFS *fs, NSString *folder, NSSet<NSString *> *_Nullable owned, BOOL adopted);

@interface GMTransfer : NSObject

// folder: the game's folder (relative to the root); slug: its !Temp/<slug>.
// owned: identities (GMFileIDString) of files in the folder's !Temp this
// queue owns, so that a !Temp holding only those isn't Galaxy's.
- (instancetype)initWithRecord:(GMRecord *)record
                           gog:(GMGOG *)gog
                            fs:(GMSafeFS *)fs
                        folder:(NSString *)folder
                          slug:(NSString *)slug
                         owned:(NSSet<NSString *> *)owned
                        cancel:(nullable GMCancel *)cancel;

@property (nonatomic, readonly, strong) GMRecord *record;
@property (nonatomic, readonly, copy, nullable) NSString *error;
@property (nonatomic, readonly) int64_t done;   // bytes of chunks done
@property (nonatomic, readonly) int64_t total;
@property (nonatomic, readonly) BOOL netFailed; // gave up on the network
@property (nonatomic, readonly) NSInteger badChunks;

// Saves the record durably; NO if it couldn't (then nothing more is done).
@property (nonatomic, copy, nullable) BOOL (^save)(GMRecord *record);
// Bytes done of total, as they land.
@property (nonatomic, copy, nullable) void (^progress)(int64_t done, int64_t total);
// A checksum XML the CDN served, to keep by its file's MD5.
@property (nonatomic, copy, nullable) void (^keepXML)(NSData *xml, NSString *md5);
// The checksum XML kept for an MD5, for the read-back.
@property (nonatomic, copy, nullable) GMChecksum *_Nullable (^checksumOf)(NSString *_Nullable md5);
// Bytes a second at most, 0 for no limit (the tests' slow CDN).
@property (nonatomic) int64_t rate;
// The free space it would leave at least (default 1 GB).
@property (nonatomic) int64_t spaceMargin;

- (GMOutcome)fetch;
- (GMOutcome)readBack;
// Remove its own files by identity, and the folders its fetch made when
// empty (unless keepDirs).
- (GMOutcome)discardKeepingDirs:(BOOL)keepDirs;

@end

NS_ASSUME_NONNULL_END
