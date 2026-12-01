// GMSafeFS: every change GOGManager makes in an installers folder, and
// nothing else changes one. Each is a single primitive that never
// replaces a file, checked first, in order: that the folder allows
// changes (and the game folder is on its allowlist, if it has one); that
// each path stays inside the root, one safe name per component, short
// enough to stay usable (240 UTF-16 units, so an installer in
// old/<date>/ stays runnable; 1000 inside !Temp, never run); that no
// component is a link, and the root is still the folder changes were
// allowed on (its volume and file index); and the operation's own rule
// about the paths it may touch. Then a "begin" record goes to
// actions.log (synced), the primitive runs, and its outcome is logged.
// A refusal is logged too, and changes nothing.
//
// The operations and their rules (paths relative to the root):
//   mkdir    <game> (one it may create), <game>/!Temp, <game>/old,
//            <game>/!Temp/<slug>, <game>/old/<date>
//   create   <game>/!Temp/<slug>/<file>.gogmanager-<id>: a new partial
//   update   a partial (.gogmanager-<id>, .download, .state) it recorded
//   stage    .gogmanager-<id> to .download (or ...s to .state), and
//            <file>.download to <file>, inside !Temp/<slug>/
//   place    !Temp/<slug>/<file> to <game>/<file>
//   archive  <game>/<file> to <game>/old/<date>/<file>
//   link     a hard link in old/<date>/ to <game>/<file>
//   remove   one of its partials; drop  a finished download in !Temp
//   rmdir    an empty folder it created
//   trash, delete  a file the user confirmed, in a game folder or its
//            old/<date>/
//   sort     <file> at the top, or <folder>/<entry> in another folder (a
//            file or a folder), to <game>/<entry> (GMSort.h)
//
// Callable from any thread: each holds the folder's lock from its checks
// to its last log record.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import "GMFolder.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, GMFSOp) {
    GMFSMkdir, GMFSCreate, GMFSUpdate, GMFSStage, GMFSPlace, GMFSArchive,
    GMFSLink, GMFSRemove, GMFSRmdir, GMFSDrop, GMFSTrash, GMFSDelete,
    GMFSSort,
};

typedef NS_ENUM(NSInteger, GMTrashResult) {
    GMTrashOK,
    GMTrashRefused,   // the checks refused it (why says)
    GMTrashNotFile,   // not the file that was confirmed
    GMTrashNoBin,     // no bin on this volume
    GMTrashFailed,
};

// The partial GOGManager names its own before it becomes <file>.download.
FOUNDATION_EXPORT BOOL GMOwnTemp(NSString *name);
FOUNDATION_EXPORT NSString *GMOwnTempName(NSString *file, BOOL state);

@interface GMSafeFS : NSObject

// root: absolute; rootID: its identity when changes were allowed (none:
// read-only); allow: game folders that alone may change, or nil for all.
// dataFolder: never changed, nor a folder holding it or inside it.
- (instancetype)initWithRoot:(NSString *)root
                      rootID:(GMFileID)rootID
                    writable:(BOOL)writable
                       allow:(nullable NSArray<NSString *> *)allow
                  dataFolder:(NSString *)dataFolder;

@property (nonatomic, readonly, copy) NSString *root;
@property (nonatomic, readonly) BOOL writable;
// Why the folder is read-only although asked to be writable, or nil.
@property (nonatomic, readonly, copy, nullable) NSString *readOnlyReason;
// The last refusal of this thread's calls (per object: one per worker).
@property (atomic, copy, nullable) NSString *why;

// Whether the allowlist, if any, lets this game folder change.
- (BOOL)allowsFolder:(NSString *)folder;
// A game folder it may create, for the planner.
- (void)allowNewFolder:(NSString *)folder;
// A folder created earlier (the queue recorded it): removable once empty.
- (void)rememberCreated:(NSString *)rel;
// Confirm (on) or withdraw a file the user chose to recycle or delete.
- (void)confirm:(NSString *)rel on:(BOOL)on;

- (BOOL)mkdir:(NSString *)rel;
// A new partial, open for writing.
- (nullable NSFileHandle *)create:(NSString *)rel identity:(GMFileID *_Nullable)identity;
// One of its partials, open for writing, if it is the file want names.
- (nullable NSFileHandle *)update:(NSString *)rel want:(GMFileID)want;
- (BOOL)stage:(NSString *)from to:(NSString *)to want:(GMFileID)want;
- (BOOL)place:(NSString *)from to:(NSString *)to want:(GMFileID)want;
- (BOOL)archive:(NSString *)from to:(NSString *)to want:(GMFileID)want;
- (BOOL)link:(NSString *)existing to:(NSString *)link want:(GMFileID)want;
- (BOOL)sort:(NSString *)from to:(NSString *)to want:(GMFileID)want;
- (BOOL)remove:(NSString *)rel want:(GMFileID)want;
- (BOOL)drop:(NSString *)rel want:(GMFileID)want;
- (BOOL)rmdir:(NSString *)rel;
- (GMTrashResult)trash:(NSString *)rel want:(GMFileID)want;
- (BOOL)deleteFile:(NSString *)rel want:(GMFileID)want;

// The absolute path of rel, for reading.
- (NSString *)pathOf:(NSString *)rel;

@end

NS_ASSUME_NONNULL_END
