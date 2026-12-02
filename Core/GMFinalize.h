// GMFinalize: the jobs on whole queue items: checking the parts already
// present, taking over Galaxy's partials, placing a finished set, finding
// an item's files after an unclean exit, and verifying a file in place.
//
// Finalizing places a set only when every member it needs is staged in
// !Temp. Its plan is computed once and saved before any step runs, and
// that saved plan is the commit point: after it exists, a re-run makes no
// network request and changes no decision, it only finishes the steps.
// Each step checks file identities at its source and target, so running
// it again after a crash is harmless. No step replaces a file. A reissue's
// old file goes into old/<date>/ (its newest local file's date), and the
// parts of the old set that didn't change join it there as hard links, so
// the old set stays complete.
//
// The jobs work on plain values (GMJobItem), off the store; the queue
// applies what they return.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMTransfer.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(int16_t, GMItemState) {
    GMItemQueued,      // waiting
    GMItemChecking,    // its present parts are being checked
    GMItemActive,      // downloading
    GMItemHeld,        // waiting until heldUntil, on its own
    GMItemStaged,      // every needed part staged, to finalize
    GMItemFinalizing,
    GMItemDone,
    GMItemPaused,      // by the user
    GMItemFailed,      // retries exhausted: partials kept
    GMItemBlocked,     // needs the user: why says
};

typedef NS_ENUM(int16_t, GMMemberState) {
    GMMemberTodo,        // to fetch
    GMMemberKeep,        // present and verified identical: not fetched
    GMMemberDownloaded,  // every chunk in the partial, to read back
    GMMemberStaged,      // read back, finished in !Temp
    GMMemberPlaced,      // in its folder
    GMMemberFailed,
};

FOUNDATION_EXPORT NSString *GMItemStateName(GMItemState s);

typedef NS_ENUM(NSInteger, GMItemOutcome) {
    GMItemOutDone = 32,   // finalize: the set is in place
    GMItemOutRecheck,     // finalize: GOG changed members since
    GMItemOutChecked,     // check: members marked keep or todo
    GMItemOutReconciled,  // reconcile: the item as found
    GMItemOutAdopted,     // adopt: Galaxy's files taken
    GMItemOutBlocked,
    GMItemOutGalaxy,
    GMItemOutHeld,        // the network failed on the way: held, then tried again
    GMItemOutFailed,
};

@interface GMJobMember : NSObject
@property (nonatomic) GMMemberState state;
@property (nonatomic) BOOL check, adopt, changed;
@property (nonatomic, copy, nullable) NSString *note;
@property (nonatomic) int64_t kept;
@property (nonatomic, strong) GMRecord *record;
@end

@interface GMJobItem : NSObject
@property (nonatomic) int64_t itemID;
@property (nonatomic) int64_t gameID;
@property (nonatomic, copy) NSString *folder;
@property (nonatomic, copy) NSString *slug;
@property (nonatomic) BOOL planned;
@property (nonatomic, copy, nullable) NSString *plan;  // the saved plan, JSON
@property (nonatomic, copy) NSArray<GMJobMember *> *members;
@property (nonatomic, readonly) BOOL adopted;           // a member's record is Galaxy's
@end

// A file hashed whole, and per chunk against a checksum when given.
@interface GMHashed : NSObject
@property (nonatomic, copy, nullable) NSString *md5;
@property (nonatomic) GMFileID identity;
@property (nonatomic) int64_t size, mtime;
@property (nonatomic) int32_t bad, chunks;
@property (nonatomic) BOOL ok;
@property (nonatomic, copy, nullable) NSString *error;
@end

@interface GMFinalize : NSObject

- (instancetype)initWithGOG:(GMGOG *)gog fs:(GMSafeFS *)fs owned:(NSSet<NSString *> *)owned cancel:(nullable GMCancel *)cancel;

// The checksum XML kept for an MD5 (the queue's store), and where newly
// served ones are kept.
@property (nonatomic, copy, nullable) GMChecksum *_Nullable (^checksumOf)(NSString *_Nullable md5);
@property (nonatomic, copy, nullable) void (^keepXML)(NSData *xml, NSString *md5);
// Saves a member's record durably (adopt, reconcile).
@property (nonatomic, copy, nullable) BOOL (^saveRecord)(GMRecord *record);
// Saves the item's plan durably: the commit point.
@property (nonatomic, copy, nullable) BOOL (^savePlan)(NSString *plan);
@property (nonatomic, copy, nullable) void (^progress)(int64_t done, int64_t total);
@property (nonatomic, readonly, copy, nullable) NSString *error;
@property (atomic, strong, nullable) GMCancel *cancel;
// Finalize's verify records: for each placed file, {path, size, mtime, md5}.
@property (nonatomic, readonly, copy) NSArray<NSDictionary *> *verified;

- (GMHashed *)hashFile:(NSString *)path checksum:(nullable GMChecksum *)xml stopAtFirstBad:(BOOL)stopFirst;

- (GMItemOutcome)check:(GMJobItem *)item;
// look: only look, take nothing.
- (GMItemOutcome)adopt:(GMJobItem *)item look:(BOOL)look;
// rmdirs: no other item writes into its folder, so folders may go.
- (GMItemOutcome)finalize:(GMJobItem *)item removeFolders:(BOOL)rmdirs;
- (GMItemOutcome)reconcile:(GMJobItem *)item;

@end

NS_ASSUME_NONNULL_END
