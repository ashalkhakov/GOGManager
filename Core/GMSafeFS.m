// This is free and unencumbered software released into the public domain.

#import "GMSafeFS.h"
#import "GMBase.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>
#ifdef _WIN32
#include <windows.h>
#include <shellapi.h>
#include <io.h>
#else
#include <sys/file.h>
#endif
#ifdef __linux__
#include <sys/syscall.h>
#ifndef RENAME_NOREPLACE
#define RENAME_NOREPLACE (1 << 0)
#endif
#endif

enum : NSUInteger {
    GMMaxPath = 240,   // UTF-16 units of anything it creates
    GMMaxTemp = 1000,  // inside a game's !Temp, never run
};

BOOL GMOwnTemp(NSString *name)
{
    NSRange dot = [name rangeOfString:@"." options:NSBackwardsSearch];
    if (dot.location == NSNotFound || dot.location == 0) return NO;
    NSString *tail = [name substringFromIndex:dot.location + 1];
    if (![tail hasPrefix:@"gogmanager-"] || tail.length == 11) return NO;
    for (NSUInteger i = 11; i < tail.length; i++) {
        unichar c = [tail characterAtIndex:i];
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9'))) return NO;
    }
    return YES;
}

NSString *GMOwnTempName(NSString *file, BOOL state)
{
    NSString *id = [[[NSUUID UUID].UUIDString stringByReplacingOccurrencesOfString:@"-" withString:@""] lowercaseString];
    // A .state's own name ends in s, a .download's never does
    return [NSString stringWithFormat:@"%@.gogmanager-%@%@", file, [id substringToIndex:12], state ? @"s" : @"d"];
}

static NSString *GMOwnBase(NSString *name)
{
    NSRange dot = [name rangeOfString:@"." options:NSBackwardsSearch];
    return dot.location == NSNotFound ? name : [name substringToIndex:dot.location];
}

static BOOL GMIsTemp(NSString *s)
{
    return GMEqualFold(s, @"!Temp");
}

/* Inside !Temp/<slug>/: a partial's names. */
static BOOL GMPartialName(NSString *n)
{
    return GMOwnTemp(n) || ([n hasSuffix:@".download"] && n.length > 9) || ([n hasSuffix:@".state"] && n.length > 6);
}

static NSString *GMOpName(GMFSOp op)
{
    static NSString *names[] = { @"mkdir", @"create", @"update", @"stage", @"place", @"archive",
                                 @"link", @"remove", @"rmdir", @"drop", @"trash", @"delete", @"sort" };
    return names[op];
}

/* The path's components, or nil if any is unsafe. */
static NSArray<NSString *> *GMSplit(NSString *rel)
{
    if (!rel.length) return nil;
    NSArray *parts = [rel componentsSeparatedByString:@"/"];
    for (NSString *p in parts) {
        if (!GMSafeName(p)) return nil;
    }
    return parts;
}

#ifdef _WIN32
#define GMW(path) ((const wchar_t *)[(path) cStringUsingEncoding:NSUnicodeStringEncoding])
#endif

static BOOL GMMkdirOne(NSString *path)
{
#ifdef _WIN32
    return CreateDirectoryW(GMW(path), NULL) != 0;
#else
    return mkdir(path.fileSystemRepresentation, 0777) == 0;
#endif
}

static int GMOpenFile(NSString *path, BOOL create)
{
#ifdef _WIN32
    return _wopen(GMW(path), create ? (_O_WRONLY | _O_CREAT | _O_EXCL | _O_BINARY) : (_O_RDWR | _O_BINARY), 0666);
#else
    return open(path.fileSystemRepresentation, create ? (O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC) : (O_RDWR | O_NOFOLLOW | O_CLOEXEC),
                0666);
#endif
}

static GMFileID GMFileIDOfFD(int fd)
{
    GMFileID r = { 0, 0, NO };
#ifdef _WIN32
    BY_HANDLE_FILE_INFORMATION info;
    HANDLE h = (HANDLE)_get_osfhandle(fd);
    if (h != INVALID_HANDLE_VALUE && GetFileInformationByHandle(h, &info)) {
        r.volume = info.dwVolumeSerialNumber;
        r.index = (uint64_t)info.nFileIndexHigh << 32 | info.nFileIndexLow;
        r.ok = YES;
    }
#else
    struct stat st;
    if (!fstat(fd, &st)) {
        r.volume = (uint64_t)st.st_dev;
        r.index = (uint64_t)st.st_ino;
        r.ok = YES;
    }
#endif
    return r;
}

/* Never over an existing file. */
static BOOL GMRenameNoReplace(NSString *from, NSString *to)
{
#if defined(_WIN32)
    return MoveFileExW(GMW(from), GMW(to), 0) != 0;
#elif defined(__APPLE__)
    return renamex_np(from.fileSystemRepresentation, to.fileSystemRepresentation, RENAME_EXCL) == 0;
#else
    if (syscall(SYS_renameat2, AT_FDCWD, from.fileSystemRepresentation, AT_FDCWD, to.fileSystemRepresentation, RENAME_NOREPLACE) == 0) {
        return YES;
    }
    if (errno != EINVAL && errno != ENOSYS) return NO;
    // A file system without it: a link then an unlink, which fails if the
    // target exists
    if (link(from.fileSystemRepresentation, to.fileSystemRepresentation)) return NO;
    return unlink(from.fileSystemRepresentation) == 0;
#endif
}

static BOOL GMHardLink(NSString *existing, NSString *link_)
{
#ifdef _WIN32
    return CreateHardLinkW(GMW(link_), GMW(existing), NULL) != 0;
#else
    return link(existing.fileSystemRepresentation, link_.fileSystemRepresentation) == 0;
#endif
}

static BOOL GMRemoveFile(NSString *path)
{
#ifdef _WIN32
    return DeleteFileW(GMW(path)) != 0;
#else
    return unlink(path.fileSystemRepresentation) == 0;
#endif
}

static BOOL GMRemoveDir(NSString *path)
{
#ifdef _WIN32
    return RemoveDirectoryW(GMW(path)) != 0;
#else
    return rmdir(path.fileSystemRepresentation) == 0;
#endif
}

static NSUInteger GMUTF16Length(NSString *s)
{
    return s.length;  // NSString counts UTF-16 units
}

@implementation GMSafeFS {
    GMFileID _rootID;
    BOOL _limited;
    NSSet<NSString *> *_only;
    NSString *_dataFolder;
    NSMutableSet<NSString *> *_newDirs;
    NSMutableSet<NSString *> *_created;
    NSMutableSet<NSString *> *_doomed;
    NSFileHandle *_log;
    int64_t _sequence;
}

static NSRecursiveLock *GMFSLock;

+ (void)initialize
{
    if (self == [GMSafeFS class]) GMFSLock = [[NSRecursiveLock alloc] init];
}

- (instancetype)initWithRoot:(NSString *)root rootID:(GMFileID)rootID writable:(BOOL)writable allow:(NSArray<NSString *> *)allow
                  dataFolder:(NSString *)dataFolder
{
    if ((self = [super init])) {
        while (root.length > 1 && [root hasSuffix:@"/"]) root = [root substringToIndex:root.length - 1];
        _root = [root copy];
        _rootID = rootID;
        _dataFolder = [dataFolder copy];
        _limited = allow != nil;
        NSMutableSet *only = [NSMutableSet set];
        for (NSString *a in allow) [only addObject:GMFold(a)];
        _only = only;
        _newDirs = [NSMutableSet set];
        _created = [NSMutableSet set];
        _doomed = [NSMutableSet set];
        _writable = writable && rootID.ok;

        NSString *why = nil;
        BOOL plain = YES;
        for (NSString *p in [root componentsSeparatedByString:@"/"]) {
            plain &= ![p isEqual:@"."] && ![p isEqual:@".."] && [p rangeOfString:@"~"].location == NSNotFound &&
                     [p rangeOfString:@"\\"].location == NSNotFound;
        }
        NSString *data = dataFolder.stringByStandardizingPath;
        NSString *here = root.stringByStandardizingPath;
        GMFileID dataID = GMFileIDOf(data), hereID = GMFileIDOf(here);
        if (!root.isAbsolutePath) {
            why = @"it is not an absolute path";
        } else if (!plain) {
            why = @"it has a ., .., 8.3 or backslashed name in it";
        } else if (GMEqualFold(data, here) || [GMFold(data) hasPrefix:[GMFold(here) stringByAppendingString:@"/"]] ||
                   [GMFold(here) hasPrefix:[GMFold(data) stringByAppendingString:@"/"]] || [self path:data hasAncestor:hereID] ||
                   [self path:here hasAncestor:dataID]) {
            why = @"it holds GOGManager's data folder, or is inside it";
        }
        if (why && _writable) _readOnlyReason = why;
        _writable &= !why;
    }
    return self;
}

/* Whether some folder from path up to / is the folder with identity id. */
- (BOOL)path:(NSString *)path hasAncestor:(GMFileID)id_
{
    if (!id_.ok) return NO;
    for (NSString *p = path; p.length; p = p.stringByDeletingLastPathComponent) {
        if (GMSameFileID(GMFileIDOf(p), id_)) return YES;
        if ([p isEqual:@"/"] || [p isEqual:p.stringByDeletingLastPathComponent]) break;
    }
    return NO;
}

- (NSString *)pathOf:(NSString *)rel
{
    return [NSString stringWithFormat:@"%@/%@", _root, rel];
}

- (BOOL)allowsFolder:(NSString *)folder
{
    return !_limited || [_only containsObject:GMFold(folder)];
}

- (void)allowNewFolder:(NSString *)folder
{
    [GMFSLock lock];
    [_newDirs addObject:GMFold(folder)];
    [GMFSLock unlock];
}

- (void)rememberCreated:(NSString *)rel
{
    [GMFSLock lock];
    [_created addObject:GMFold(rel)];
    [GMFSLock unlock];
}

- (void)confirm:(NSString *)rel on:(BOOL)on
{
    [GMFSLock lock];
    if (on) {
        [_doomed addObject:GMFold(rel)];
    } else {
        [_doomed removeObject:GMFold(rel)];
    }
    [GMFSLock unlock];
}

/* Whether the operation's rule allows it, on paths already split into
   safe components; nil if it does. */
- (NSString *)rule:(GMFSOp)op p:(NSArray<NSString *> *)p to:(NSArray<NSString *> *)to hasID:(BOOL)hasID
{
    NSUInteger n = p.count;
    switch (op) {
    case GMFSMkdir:
    case GMFSRmdir:
        if (n == 1) return op == GMFSMkdir && ![_newDirs containsObject:GMFold(p[0])] ? @"not a game folder it may create" : nil;
        if (n == 2 && (GMIsTemp(p[1]) || [p[1] isEqual:@"old"])) return nil;
        if (n == 3 && GMIsTemp(p[1])) return nil;
        if (n == 3 && [p[1] isEqual:@"old"] && GMOldDate(p[2])) return nil;
        return @"not a folder it makes";
    case GMFSCreate:
        return n == 4 && GMIsTemp(p[1]) && GMOwnTemp(p[3]) ? nil : @"not a new partial";
    case GMFSUpdate:
    case GMFSRemove:
        if (!hasID) return @"not a file it recorded";
        return n == 4 && GMIsTemp(p[1]) && GMPartialName(p[3]) ? nil : @"not a partial";
    case GMFSDrop:
        if (!hasID) return @"not a file it recorded";
        return n == 4 && GMIsTemp(p[1]) && !GMPartialName(p[3]) ? nil : @"not a finished download in !Temp";
    case GMFSStage:
        if (!hasID) return @"not a file it recorded";
        if (n != 4 || to.count != 4 || !GMIsTemp(p[1]) || ![p[0] isEqual:to[0]] || ![p[1] isEqual:to[1]] || ![p[2] isEqual:to[2]]) {
            return @"not a rename inside !Temp";
        }
        if (GMOwnTemp(p[3]) && ![p[3] hasSuffix:@"s"] && [to[3] isEqual:[GMOwnBase(p[3]) stringByAppendingString:@".download"]]) return nil;
        if (GMOwnTemp(p[3]) && [p[3] hasSuffix:@"s"] && [to[3] isEqual:[GMOwnBase(p[3]) stringByAppendingString:@".state"]]) return nil;
        if ([p[3] hasSuffix:@".download"] && [to[3] isEqual:[p[3] substringToIndex:p[3].length - 9]] && !GMPartialName(to[3])) return nil;
        return @"not a step from partial to finished";
    case GMFSPlace:
        if (!hasID) return @"not a file it recorded";
        return n == 4 && to.count == 2 && GMIsTemp(p[1]) && [p[0] isEqual:to[0]] && [p[3] isEqual:to[1]] && !GMPartialName(to[1])
                   ? nil
                   : @"not a finished download going into its folder";
    case GMFSArchive:
    case GMFSLink:
        if (!hasID) return @"not a file it recorded";
        return n == 2 && to.count == 4 && [p[0] isEqual:to[0]] && [to[1] isEqual:@"old"] && GMOldDate(to[2]) && [p[1] isEqual:to[3]]
                   ? nil
                   : @"not a file going into old/<date>/";
    case GMFSTrash:
    case GMFSDelete:
        if (!hasID) return @"not a file it identified";
        if (n == 2 && !GMIsTemp(p[1]) && ![p[1] isEqual:@"old"]) return nil;
        if (n == 4 && [p[1] isEqual:@"old"] && GMOldDate(p[2])) return nil;
        return @"not a file in a game folder or its old/";
    case GMFSSort:
        if (!hasID) return @"not a file it identified";
        if (to.count != 2 || GMIsTemp(to[0]) || [to[0] isEqual:@"old"] || GMIsTemp(to[1]) || [to[1] isEqual:@"old"] ||
            ![p.lastObject isEqual:to[1]] || GMPartialName(to[1])) {
            return @"not a file or folder going into a game folder";
        }
        return n == 1 || (n == 2 && !GMIsTemp(p[0]) && ![p[0] isEqual:@"old"] && !GMEqualFold(p[0], to[0])) ? nil : @"not a file of the top or of a folder there";
    }
    return @"unknown operation";
}

/* A link (or reparse point) anywhere below the root on the way to path. */
- (BOOL)hasLink:(NSString *)path
{
    NSString *rel = [path substringFromIndex:_root.length + 1];
    NSString *at = _root;
    for (NSString *c in [rel componentsSeparatedByString:@"/"]) {
        at = [at stringByAppendingFormat:@"/%@", c];
        GMEntry *e = GMStat(at);
        if (!e) return NO;  // what doesn't exist yet links nowhere
        if (e.isLink) return YES;
    }
    return NO;
}

- (BOOL)log:(NSDictionary *)record
{
    if (!_log) {
        NSString *path = [_dataFolder stringByAppendingPathComponent:@"actions.log"];
        [[NSFileManager defaultManager] createDirectoryAtPath:_dataFolder withIntermediateDirectories:YES attributes:nil error:NULL];
        if (![[NSFileManager defaultManager] fileExistsAtPath:path]) [[NSData data] writeToFile:path atomically:NO];
        _log = [NSFileHandle fileHandleForWritingAtPath:path];
        if (!_log) return NO;
    }
    NSMutableData *line = [[NSJSONSerialization dataWithJSONObject:record options:0 error:NULL] mutableCopy];
    if (!line) return NO;
    [line appendBytes:"\n" length:1];
    @try {
        [_log seekToEndOfFile];
        [_log writeData:line];
        [_log synchronizeFile];
    } @catch (NSException *e) {
        return NO;
    }
    return YES;
}

- (NSDictionary *)record:(GMFSOp)op seq:(int64_t)seq state:(NSString *)state rel:(NSString *)rel to:(NSString *)to
                      id:(GMFileID)id_ why:(NSString *)why
{
    NSMutableDictionary *r = [@{ @"seq": @(seq), @"t": @(GMNow()), @"op": GMOpName(op), @"state": state, @"root": _root } mutableCopy];
    if (rel) r[@"path"] = rel;
    if (to) r[@"to"] = to;
    if (id_.ok) r[@"id"] = [NSString stringWithFormat:@"%llu:%llu", (unsigned long long)id_.volume, (unsigned long long)id_.index];
    if (why) r[@"why"] = why;
    return r;
}

/* Every check, then the beginning logged: the absolute paths, or nil
   (why says why). Called under the lock. */
- (NSArray<NSString *> *)begin:(GMFSOp)op rel:(NSString *)rel to:(NSString *)to id:(GMFileID)id_ seq:(int64_t *)seq
{
    NSArray *p = GMSplit(rel), *q = to ? GMSplit(to) : nil;
    *seq = ++_sequence;
    NSString *why = nil;
    if (!_writable) {
        why = @"read-only";
    } else if (!p || (to && !q)) {
        why = @"not a safe path inside the folder";
    } else if (_limited && ((op != GMFSSort && ![_only containsObject:GMFold(p[0])]) || (q && ![_only containsObject:GMFold(q[0])]))) {
        why = @"not on the allowlist";
    }
    NSString *full = nil, *dest = nil;
    if (!why) {
        full = [self pathOf:rel];
        dest = to ? [self pathOf:to] : nil;
        BOOL creates = op == GMFSMkdir || op == GMFSCreate || dest;
        NSArray *parts = dest ? q : p;
        BOOL temp = parts.count >= 2 && GMIsTemp(parts[1]);
        if (creates && GMUTF16Length(dest ?: full) > (temp ? GMMaxTemp : GMMaxPath)) why = @"path too long";
    }
    if (!why) why = [self rule:op p:p to:q hasID:id_.ok];
    if (!why && op == GMFSRmdir && ![_created containsObject:GMFold(rel)]) why = @"not a folder this plan created";
    if (!why && (op == GMFSTrash || op == GMFSDelete) && ![_doomed containsObject:GMFold(rel)]) why = @"not a file you confirmed";
    if (!why) {
        GMEntry *e = GMStat(_root);
        if (!GMSameFileID(GMFileIDOf(_root), _rootID) || !e || e.isLink || !e.isDirectory) {
            why = @"the folder is no longer the one changes were allowed on";
        } else if ([self hasLink:full] || (dest && [self hasLink:dest])) {
            why = @"a link is in the way";
        }
    }
    self.why = why;
    if (why) {
        [self log:[self record:op seq:*seq state:@"refused" rel:rel to:to id:id_ why:why]];
        return nil;
    }
    if (![self log:[self record:op seq:*seq state:@"begin" rel:rel to:to id:id_ why:nil]]) {
        self.why = @"could not write actions.log, so changed nothing";
        return nil;
    }
    return dest ? @[ full, dest ] : @[ full ];
}

- (BOOL)end:(GMFSOp)op seq:(int64_t)seq ok:(BOOL)ok
{
    [self log:[self record:op seq:seq state:ok ? @"ok" : @"fail" rel:nil to:nil id:(GMFileID){ 0, 0, NO } why:nil]];
    if (!ok && !self.why) self.why = [NSString stringWithUTF8String:strerror(errno)];
    return ok;
}

- (BOOL)mkdir:(NSString *)rel
{
    [GMFSLock lock];
    int64_t seq = 0;
    NSArray *a = [self begin:GMFSMkdir rel:rel to:nil id:(GMFileID){ 0, 0, NO } seq:&seq];
    BOOL ok = a && GMMkdirOne(a[0]);
    if (ok) [_created addObject:GMFold(rel)];
    if (a) ok = [self end:GMFSMkdir seq:seq ok:ok];
    [GMFSLock unlock];
    return ok;
}

- (NSFileHandle *)create:(NSString *)rel identity:(GMFileID *)identity
{
    [GMFSLock lock];
    int64_t seq = 0;
    NSArray *a = [self begin:GMFSCreate rel:rel to:nil id:(GMFileID){ 0, 0, NO } seq:&seq];
    int fd = a ? GMOpenFile(a[0], YES) : -1;
    if (a) [self end:GMFSCreate seq:seq ok:fd >= 0];
    [GMFSLock unlock];
    if (fd < 0) return nil;
    if (identity) *identity = GMFileIDOfFD(fd);
    return [[NSFileHandle alloc] initWithFileDescriptor:fd closeOnDealloc:YES];
}

- (NSFileHandle *)update:(NSString *)rel want:(GMFileID)want
{
    [GMFSLock lock];
    int64_t seq = 0;
    NSArray *a = [self begin:GMFSUpdate rel:rel to:nil id:want seq:&seq];
    int fd = a ? GMOpenFile(a[0], NO) : -1;
    if (fd >= 0 && !GMSameFileID(GMFileIDOfFD(fd), want)) {
        close(fd);
        fd = -1;
        self.why = @"not the file it recorded";
    }
    if (a) [self end:GMFSUpdate seq:seq ok:fd >= 0];
    [GMFSLock unlock];
    return fd < 0 ? nil : [[NSFileHandle alloc] initWithFileDescriptor:fd closeOnDealloc:YES];
}

- (BOOL)rename:(GMFSOp)op from:(NSString *)from to:(NSString *)to want:(GMFileID)want
{
    [GMFSLock lock];
    int64_t seq = 0;
    NSArray *a = [self begin:op rel:from to:to id:want seq:&seq];
    BOOL ok = a && GMSameFileID(GMFileIDOf(a[0]), want) && GMRenameNoReplace(a[0], a[1]);
    if (a) ok = [self end:op seq:seq ok:ok];
    [GMFSLock unlock];
    return ok;
}

- (BOOL)stage:(NSString *)from to:(NSString *)to want:(GMFileID)want
{
    return [self rename:GMFSStage from:from to:to want:want];
}

- (BOOL)place:(NSString *)from to:(NSString *)to want:(GMFileID)want
{
    return [self rename:GMFSPlace from:from to:to want:want];
}

- (BOOL)archive:(NSString *)from to:(NSString *)to want:(GMFileID)want
{
    return [self rename:GMFSArchive from:from to:to want:want];
}

- (BOOL)sort:(NSString *)from to:(NSString *)to want:(GMFileID)want
{
    return [self rename:GMFSSort from:from to:to want:want];
}

- (BOOL)link:(NSString *)existing to:(NSString *)link_ want:(GMFileID)want
{
    [GMFSLock lock];
    int64_t seq = 0;
    NSArray *a = [self begin:GMFSLink rel:existing to:link_ id:want seq:&seq];
    BOOL ok = a && GMSameFileID(GMFileIDOf(a[0]), want) && GMHardLink(a[0], a[1]);
    ok = ok && GMSameFileID(GMFileIDOf(a[1]), want);
    if (a) ok = [self end:GMFSLink seq:seq ok:ok];
    [GMFSLock unlock];
    return ok;
}

- (BOOL)delete:(GMFSOp)op rel:(NSString *)rel want:(GMFileID)want
{
    [GMFSLock lock];
    int64_t seq = 0;
    NSArray *a = [self begin:op rel:rel to:nil id:want seq:&seq];
    BOOL ok = a && GMSameFileID(GMFileIDOf(a[0]), want) && GMRemoveFile(a[0]);
    if (a) ok = [self end:op seq:seq ok:ok];
    if (op == GMFSDelete) [_doomed removeObject:GMFold(rel)];
    [GMFSLock unlock];
    return ok;
}

- (BOOL)remove:(NSString *)rel want:(GMFileID)want
{
    return [self delete:GMFSRemove rel:rel want:want];
}

- (BOOL)drop:(NSString *)rel want:(GMFileID)want
{
    return [self delete:GMFSDrop rel:rel want:want];
}

- (BOOL)deleteFile:(NSString *)rel want:(GMFileID)want
{
    return [self delete:GMFSDelete rel:rel want:want];
}

- (BOOL)rmdir:(NSString *)rel
{
    [GMFSLock lock];
    int64_t seq = 0;
    NSArray *a = [self begin:GMFSRmdir rel:rel to:nil id:(GMFileID){ 0, 0, NO } seq:&seq];
    BOOL ok = a && GMRemoveDir(a[0]);
    if (a) ok = [self end:GMFSRmdir seq:seq ok:ok];
    [GMFSLock unlock];
    return ok;
}

- (GMTrashResult)trash:(NSString *)rel want:(GMFileID)want
{
    [GMFSLock lock];
    int64_t seq = 0;
    NSArray *a = [self begin:GMFSTrash rel:rel to:nil id:want seq:&seq];
    GMTrashResult r = GMTrashRefused;
    if (a) {
        r = GMSameFileID(GMFileIDOf(a[0]), want) ? [self recycle:a[0]] : GMTrashNotFile;
        NSString *why = r == GMTrashOK ? nil : r == GMTrashNotFile ? @"not the file that was confirmed" : r == GMTrashNoBin ? @"no bin on this volume" : @"the bin refused it";
        [self log:[self record:GMFSTrash seq:seq state:r == GMTrashOK ? @"ok" : @"fail" rel:nil to:nil id:(GMFileID){ 0, 0, NO } why:why]];
        self.why = why;
    }
    [_doomed removeObject:GMFold(rel)];
    [GMFSLock unlock];
    return r;
}

/* Into the bin of the volume holding path. */
- (GMTrashResult)recycle:(NSString *)path
{
#if defined(__APPLE__)
    NSError *e = nil;
    return [[NSFileManager defaultManager] trashItemAtURL:[NSURL fileURLWithPath:path] resultingItemURL:NULL error:&e] ? GMTrashOK : GMTrashFailed;
#elif defined(_WIN32)
    NSString *from = [[path stringByReplacingOccurrencesOfString:@"/" withString:@"\\"] stringByAppendingString:@"\0"];
    NSMutableData *w = [[from dataUsingEncoding:NSUTF16LittleEndianStringEncoding] mutableCopy];
    [w appendBytes:"\0\0" length:2];
    SHFILEOPSTRUCTW op = { 0 };
    op.wFunc = FO_DELETE;
    op.pFrom = w.bytes;
    op.fFlags = FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_NOERRORUI | FOF_SILENT;
    return SHFileOperationW(&op) == 0 && !op.fAnyOperationsAborted ? GMTrashOK : GMTrashFailed;
#else
    // The freedesktop.org trash: $topdir/.Trash-$uid on the file's own
    // volume, its info file reserving the name first
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) || !S_ISREG(st.st_mode)) return GMTrashNotFile;
    NSString *top = path.stringByDeletingLastPathComponent;
    for (;;) {
        NSString *up = top.stringByDeletingLastPathComponent;
        struct stat ust;
        if ([up isEqual:top] || lstat(up.fileSystemRepresentation, &ust) || ust.st_dev != st.st_dev) break;
        top = up;
    }
    NSString *bin = [top stringByAppendingPathComponent:[NSString stringWithFormat:@".Trash-%u", (unsigned)getuid()]];
    NSString *files = [bin stringByAppendingPathComponent:@"files"], *info = [bin stringByAppendingPathComponent:@"info"];
    mkdir(bin.fileSystemRepresentation, 0700);
    mkdir(files.fileSystemRepresentation, 0700);
    mkdir(info.fileSystemRepresentation, 0700);
    struct stat bst;
    if (lstat(bin.fileSystemRepresentation, &bst) || !S_ISDIR(bst.st_mode) || bst.st_uid != getuid() || bst.st_dev != st.st_dev) {
        return GMTrashNoBin;
    }
    NSString *rel = [path substringFromIndex:[top isEqual:@"/"] ? 1 : top.length + 1];
    NSMutableString *escaped = [NSMutableString string];
    for (const unsigned char *c = (const unsigned char *)rel.UTF8String; *c; c++) {
        BOOL plain = (*c >= 'a' && *c <= 'z') || (*c >= 'A' && *c <= 'Z') || (*c >= '0' && *c <= '9') || strchr("/-_.~", *c);
        [escaped appendFormat:plain ? @"%c" : @"%%%02X", *c];
    }
    time_t now = time(NULL);
    struct tm tm;
    localtime_r(&now, &tm);
    NSString *text = [NSString stringWithFormat:@"[Trash Info]\nPath=%@\nDeletionDate=%04d-%02d-%02dT%02d:%02d:%02d\n", escaped, tm.tm_year + 1900,
                                                tm.tm_mon + 1, tm.tm_mday, tm.tm_hour, tm.tm_min, tm.tm_sec];
    for (int n = 1; n < 1000; n++) {
        NSString *as = n > 1 ? [NSString stringWithFormat:@"%@.%d", path.lastPathComponent, n] : path.lastPathComponent;
        NSString *infoPath = [[info stringByAppendingPathComponent:as] stringByAppendingString:@".trashinfo"];
        int fd = open(infoPath.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (fd < 0) {
            if (errno == EEXIST) continue;
            return GMTrashFailed;
        }
        NSData *d = [text dataUsingEncoding:NSUTF8StringEncoding];
        BOOL ok = write(fd, d.bytes, d.length) == (ssize_t)d.length && !fsync(fd);
        ok &= !close(fd);
        if (ok && GMRenameNoReplace(path, [files stringByAppendingPathComponent:as])) return GMTrashOK;
        unlink(infoPath.fileSystemRepresentation);
        if (!ok || errno != EEXIST) return GMTrashFailed;
    }
    return GMTrashFailed;
#endif
}

@end
