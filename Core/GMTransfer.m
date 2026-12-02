// This is free and unencumbered software released into the public domain.

#import "GMTransfer.h"
#import "GMMD5.h"
#include <fcntl.h>
#include <unistd.h>
#ifdef _WIN32
#include <windows.h>
#include <tlhelp32.h>
#endif

enum : int64_t {
    GMFlushMillis = 5000,             // between .state writes
    GMMaxTries = 8,                   // network failures with no chunk landing
    GMMaxChunkFail = 3,               // checksum failures of one chunk
    GMMaxRounds = 3,                  // read-backs that find bad chunks
    GMMaxHold = 15 * GMMinute,        // longest Retry-After honored
};

static NSString *const GMAdoptedChanged = @"GOG changed this file since Galaxy began it: its partial is kept for Galaxy";

NSString *GMFileIDString(GMFileID id_)
{
    return id_.ok ? [NSString stringWithFormat:@"%016llx:%016llx", (unsigned long long)id_.volume, (unsigned long long)id_.index] : @"";
}

GMFileID GMFileIDFromString(NSString *s)
{
    GMFileID r = { 0, 0, NO };
    if (s.length != 33 || [s characterAtIndex:16] != ':') return r;
    unsigned long long v = 0, i = 0;
    NSScanner *a = [NSScanner scannerWithString:[s substringToIndex:16]], *b = [NSScanner scannerWithString:[s substringFromIndex:17]];
    if (![a scanHexLongLong:&v] || !a.isAtEnd || ![b scanHexLongLong:&i] || !b.isAtEnd) return r;
    r.volume = v;
    r.index = i;
    r.ok = YES;
    return r;
}

NSString *GMGalaxyRunning(void)
{
    NSArray *names = @[ @"GalaxyClient.exe", @"GalaxyClientService.exe", @"GalaxyCommunication.exe" ];
#if defined(_WIN32)
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snap == INVALID_HANDLE_VALUE) return nil;
    PROCESSENTRY32W pe = { .dwSize = sizeof pe };
    NSString *found = nil;
    for (BOOL ok = Process32FirstW(snap, &pe); ok && !found; ok = Process32NextW(snap, &pe)) {
        NSString *exe = [NSString stringWithCharacters:(const unichar *)pe.szExeFile length:wcslen(pe.szExeFile)];
        for (NSString *n in names) {
            if (GMEqualFold(exe, n)) found = n;
        }
    }
    CloseHandle(snap);
    return found;
#elif defined(__linux__)
    // Under Wine, by the same names: a process's comm is cut to 15 bytes
    for (NSString *pid in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:@"/proc" error:NULL]) {
        if (!pid.length || [pid characterAtIndex:0] < '0' || [pid characterAtIndex:0] > '9') continue;
        NSString *comm = [NSString stringWithContentsOfFile:[NSString stringWithFormat:@"/proc/%@/comm", pid] encoding:NSUTF8StringEncoding error:NULL];
        comm = GMTrim(comm ?: @"");
        for (NSString *n in names) {
            if (comm.length && [GMFold(n) hasPrefix:GMFold(comm)]) return n;
        }
    }
    return nil;
#else
    (void)names;  // Galaxy for macOS keeps its partials elsewhere
    return nil;
#endif
}

/* A file in !Temp is the queue's: a .gogmanager- temporary, an identity
   it recorded, or the .download or .state of "n:<slug>/<file>", a file
   a starting job may be creating. */
static BOOL GMOwnedFile(NSString *path, NSString *rel, NSString *name, NSSet *owned)
{
    if (GMOwnTemp(name)) return YES;
    GMFileID id_ = GMFileIDOf(path);
    if (!id_.ok) return YES;  // gone since it was listed
    if ([owned containsObject:GMFileIDString(id_)]) return YES;
    NSString *base = [rel hasSuffix:@".download"] ? [rel substringToIndex:rel.length - 9]
                   : [rel hasSuffix:@".state"]    ? [rel substringToIndex:rel.length - 6]
                                                  : nil;
    return base && [owned containsObject:[@"n:" stringByAppendingString:GMFold(base)]];
}

static BOOL GMForeignTemp(GMSafeFS *fs, NSString *folder, NSSet *owned)
{
    NSString *temp = [fs pathOf:[folder stringByAppendingString:@"/!Temp"]];
    for (GMEntry *e in GMList(temp)) {
        NSString *path = [temp stringByAppendingPathComponent:e.name];
        if (!e.isDirectory) {
            if (!GMOwnedFile(path, e.name, e.name, owned)) return YES;
            continue;
        }
        for (GMEntry *f in GMList(path)) {
            NSString *rel = [NSString stringWithFormat:@"%@/%@", e.name, f.name];
            if (f.isDirectory || !GMOwnedFile([path stringByAppendingPathComponent:f.name], rel, f.name, owned)) return YES;
        }
    }
    return NO;
}

NSString *GMGalaxyGate(GMSafeFS *fs, NSString *folder, NSSet<NSString *> *owned, BOOL adopted)
{
    NSString *exe = GMGalaxyRunning();
    if (!exe || (!adopted && !GMForeignTemp(fs, folder, owned ?: [NSSet set]))) return nil;
    return [NSString stringWithFormat:@"waiting for Galaxy to close (%@ is running)", exe];
}

@implementation GMRecord

- (instancetype)init
{
    if ((self = [super init])) {
        _file = @"";
        _url = @"";
        _bytes = -1;
        _dirs = @[];
        _dirIDs = @[];
        _resolves = @[];
    }
    return self;
}

+ (instancetype)recordWithJSON:(NSString *)json
{
    NSDictionary *j = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data] options:0 error:NULL];
    if (![j isKindOfClass:[NSDictionary class]]) return nil;
    GMRecord *r = [[self alloc] init];
    NSString *(^str)(NSString *) = ^NSString *(NSString *k) {
        id v = j[k];
        return [v isKindOfClass:[NSString class]] && [v length] ? v : nil;
    };
    int64_t (^num)(NSString *, int64_t) = ^int64_t(NSString *k, int64_t d) {
        id v = j[k];
        return [v isKindOfClass:[NSNumber class]] ? [v longLongValue] : d;
    };
    r.item = num(@"item", 0);
    r.member = (int32_t)num(@"member", 0);
    r.game = num(@"game", 0);
    r.file = str(@"file") ?: @"";
    r.url = str(@"url") ?: @"";
    r.bytes = num(@"bytes", -1);
    r.md5 = str(@"md5");
    r.part = GMFileIDFromString(str(@"part"));
    r.statefile = GMFileIDFromString(str(@"statefile"));
    r.staged = GMFileIDFromString(str(@"staged"));
    r.partName = str(@"partName");
    r.mtime = num(@"mtime", 0);
    r.dirs = [j[@"dirs"] isKindOfClass:[NSArray class]] ? j[@"dirs"] : @[];
    r.dirIDs = [j[@"dirIDs"] isKindOfClass:[NSArray class]] ? j[@"dirIDs"] : @[];
    r.validator = str(@"validator");
    r.host = str(@"host");
    r.candMD5 = str(@"candMD5");
    r.chunkMD5s = str(@"chunkMD5s");
    r.gotMD5 = str(@"gotMD5");
    r.fetched = num(@"fetched", 0);
    r.resolves = [j[@"resolves"] isKindOfClass:[NSArray class]] ? j[@"resolves"] : @[];
    r.heldUntil = num(@"heldUntil", 0);
    r.tries = (int32_t)num(@"tries", 0);
    r.rounds = (int32_t)num(@"rounds", 0);
    r.restarted = num(@"restarted", 0) != 0;
    r.adopted = num(@"adopted", 0) != 0;
    return r;
}

- (NSString *)JSON
{
    NSMutableDictionary *j = [@{ @"item": @(_item), @"member": @(_member), @"game": @(_game), @"file": _file, @"url": _url,
                                 @"bytes": @(_bytes) } mutableCopy];
    if (_md5) j[@"md5"] = _md5;
    if (_part.ok) j[@"part"] = GMFileIDString(_part);
    if (_statefile.ok) j[@"statefile"] = GMFileIDString(_statefile);
    if (_staged.ok) j[@"staged"] = GMFileIDString(_staged);
    if (_partName) j[@"partName"] = _partName;
    if (_mtime) j[@"mtime"] = @(_mtime);
    if (_dirs.count) {
        j[@"dirs"] = _dirs;
        j[@"dirIDs"] = _dirIDs;
    }
    if (_validator) j[@"validator"] = _validator;
    if (_host) j[@"host"] = _host;
    if (_candMD5) j[@"candMD5"] = _candMD5;
    if (_chunkMD5s) j[@"chunkMD5s"] = _chunkMD5s;
    if (_gotMD5) j[@"gotMD5"] = _gotMD5;
    if (_fetched) j[@"fetched"] = @(_fetched);
    if (_resolves.count) j[@"resolves"] = _resolves;
    if (_heldUntil) j[@"heldUntil"] = @(_heldUntil);
    if (_tries) j[@"tries"] = @(_tries);
    if (_rounds) j[@"rounds"] = @(_rounds);
    if (_restarted) j[@"restarted"] = @YES;
    if (_adopted) j[@"adopted"] = @YES;
    NSData *d = [NSJSONSerialization dataWithJSONObject:j options:0 error:NULL];
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}

@end

typedef NS_ENUM(NSInteger, GMGet) {
    GMGetOK, GMGetRetry, GMGetResolve, GMGetGone, GMGetRange, GMGetHold, GMGetFatal, GMGetStop,
    GMGetTooFail, GMGetWrong, GMGetIOError, GMGetReset, GMGetGalaxy,
};

typedef NS_ENUM(NSInteger, GMOpen) {
    GMOpenOK, GMOpenFailed, GMOpenBlocked, GMOpenSpace, GMOpenPresent,
};

static int64_t GMChunkCount(int64_t total)
{
    return (total + GMChunkSize - 1) / GMChunkSize;
}

static int64_t GMChunkLength(int64_t total, int64_t k)
{
    int64_t beg = k * GMChunkSize;
    return MIN(total - beg, GMChunkSize);
}

/* Size a file, allocated (as Galaxy's are), not sparse where it can. */
static BOOL GMSetSize(NSFileHandle *h, int64_t size)
{
    int fd = h.fileDescriptor;
#if defined(__linux__)
    int e = posix_fallocate(fd, 0, size);
    if (e == 0) return YES;
    if (e != EOPNOTSUPP && e != EINVAL) return NO;
#elif defined(__APPLE__)
    fstore_t store = { F_ALLOCATEALL, F_PEOFPOSMODE, 0, size, 0 };
    fcntl(fd, F_PREALLOCATE, &store);
#endif
    @try {
        [h truncateFileAtOffset:(unsigned long long)size];
    } @catch (NSException *e) {
        return NO;
    }
    (void)fd;
    return YES;
}

static int64_t GMSizeOf(NSFileHandle *h)
{
    @try {
        return (int64_t)[h seekToEndOfFile];
    } @catch (NSException *e) {
        return -1;
    }
}

static BOOL GMWriteAt(NSFileHandle *h, NSData *d, int64_t at)
{
    @try {
        [h seekToFileOffset:(unsigned long long)at];
        [h writeData:d];
    } @catch (NSException *e) {
        return NO;
    }
    return YES;
}

static NSData *GMReadAt(NSFileHandle *h, NSUInteger len, int64_t at)
{
    @try {
        [h seekToFileOffset:(unsigned long long)at];
        return [h readDataOfLength:len];
    } @catch (NSException *e) {
        return nil;
    }
}

static BOOL GMFlushFile(NSFileHandle *h)
{
    @try {
        [h synchronizeFile];
    } @catch (NSException *e) {
        return NO;
    }
    return YES;
}

/* A .state written whole and cut to its length, then flushed: one that
   Galaxy wrote may be longer than ours (records of more than a byte), and
   a .state with bytes past its records doesn't decode. */
static BOOL GMWriteState(NSFileHandle *h, NSData *state)
{
    if (!GMWriteAt(h, state, 0)) return NO;
    @try {
        [h truncateFileAtOffset:state.length];
    } @catch (NSException *e) {
        return NO;
    }
    return GMFlushFile(h);
}

@implementation GMTransfer {
    GMGOG *_gog;
    GMSafeFS *_fs;
    GMCancel *_cancel;
    NSString *_folder, *_dir;         // <folder>/!Temp/<slug>
    NSString *_download, *_statePath, *_ptemp, *_stemp;
    NSSet *_owned;
    GMCDN *_cdn;
    BOOL _hasXML, _opened;
    int32_t _n;
    NSMutableArray *_want;            // per chunk: its MD5, or NSNull
    NSMutableData *_state;            // GMChunkTodo or GMChunkDone
    NSMutableData *_fails;
    NSFileHandle *_fd, *_sfd;
    GMMillis _flushed;
    NSString *_galaxy;
    // The request in flight
    NSMutableData *_buf;
    int64_t _off, _beg, _end;
    BOOL _ranged, _headDone;
    NSInteger _status;
    int64_t _retryMS, _rangeTotal;
    int32_t _tooFail;
    BOOL _wrong, _mismatch, _reset;
    NSString *_bad, *_ioError;
}

- (instancetype)initWithRecord:(GMRecord *)record gog:(GMGOG *)gog fs:(GMSafeFS *)fs folder:(NSString *)folder slug:(NSString *)slug
                         owned:(NSSet<NSString *> *)owned cancel:(GMCancel *)cancel
{
    if ((self = [super init])) {
        _record = record;
        _gog = gog;
        _fs = fs;
        _cancel = cancel;
        _owned = owned ?: [NSSet set];
        _folder = [folder copy];
        _dir = [NSString stringWithFormat:@"%@/!Temp/%@", folder, slug];
        _spaceMargin = (int64_t)1 << 30;
        if (!GMSafeName(folder) || !GMSafeName(slug) || !GMSafeName(record.file)) {
            _error = @"an unsafe file or folder name";
        }
        _download = [NSString stringWithFormat:@"%@/%@.download", _dir, record.file];
        _statePath = [NSString stringWithFormat:@"%@/%@.state", _dir, record.file];
        if (!record.partName) record.partName = GMOwnTempName(record.file, NO);
        _ptemp = [NSString stringWithFormat:@"%@/%@", _dir, record.partName];
        _stemp = [[_ptemp substringToIndex:_ptemp.length - 1] stringByAppendingString:@"s"];
    }
    return self;
}

- (BOOL)stopped
{
    return _cancel.stopped;
}

/* Sleep, waking early when stopped: YES if stopped. */
- (BOOL)sleep:(int64_t)ms
{
    for (int64_t slept = 0; slept < ms; slept += 100) {
        if ([self stopped]) return YES;
        [NSThread sleepForTimeInterval:MIN(ms - slept, 100) / 1000.0];
    }
    return [self stopped];
}

/* Before try k (from 1): 1 s doubling to 5 min, within 25% either way,
   the jitter fixed by the record so tests repeat. YES if stopped. */
- (BOOL)backoff:(int32_t)k
{
    int64_t ms = 1000;
    for (int i = 1; i < k && ms < 300000; i++) ms *= 2;
    ms = MIN(ms, 300000);
    uint64_t h = ((uint64_t)_record.item * 31 + (uint64_t)_record.member + (uint64_t)k) * 0x9e3779b97f4a7c15ULL;
    h ^= h >> 31;
    ms += ms * ((int64_t)(h % 501) - 250) / 1000;
    return [self sleep:ms];
}

- (BOOL)saveRecord
{
    return !_save || _save(_record);
}

- (void)report:(int64_t)extra
{
    if (_progress) _progress(_done + extra, _total);
}

- (NSString *)abs:(NSString *)rel
{
    return [_fs pathOf:rel];
}

- (NSString *)gate
{
    return GMGalaxyGate(_fs, _folder, _owned, _record.adopted);
}

/* The .state from the chunks done, after flushing the .download. */
- (BOOL)flush
{
    if (!_fd || !_sfd) return YES;
    if (!GMFlushFile(_fd)) return NO;
    if (!_hasXML && ![self saveRecord]) return NO;  // recorded MD5s before the .state
    BOOL ok = GMWriteState(_sfd, GMStateEncode(_state));
    _flushed = GMNow();
    return ok;
}

- (void)close
{
    @try {
        [_fd closeFile];
        [_sfd closeFile];
    } @catch (NSException *e) {
    }
    _fd = _sfd = nil;
}

- (GMOutcome)end:(GMOutcome)status error:(NSString *)error
{
    [self flush];
    [self close];
    if (status != GMOutDownloaded) [self saveRecord];  // best effort
    BOOL ok = status == GMOutDownloaded || status == GMOutStaged || status == GMOutDiscarded;
    _error = error ?: ok ? nil : @"failed";
    return status;
}

/* The chunk MD5s of a file without an XML, as recorded so far. */
- (void)wantRecorded
{
    NSString *s = _record.chunkMD5s ?: @"";
    for (int32_t k = 0; k < _n; k++) {
        NSUInteger at = 32 * (NSUInteger)k;
        NSString *w = at + 32 <= s.length ? [s substringWithRange:NSMakeRange(at, 32)] : nil;
        if ([w isEqual:@"00000000000000000000000000000000"]) w = nil;  // a placeholder: not received yet
        _want[k] = w ?: [NSNull null];
    }
}

- (NSString *)wantOf:(int32_t)k
{
    id w = _want[k];
    return w == [NSNull null] ? nil : w;
}

- (uint8_t *)states
{
    return _state.mutableBytes;
}

/* The expected file from a resolve: total, chunks and their MD5s. */
- (void)shape
{
    _hasXML = _cdn.checksum != nil;
    _total = _hasXML ? _cdn.checksum.size : _cdn.total;
    _n = (int32_t)GMChunkCount(_total);
    _want = [NSMutableArray arrayWithCapacity:_n];
    for (int32_t k = 0; k < _n; k++) [_want addObject:[NSNull null]];
    _state = [NSMutableData dataWithLength:_n];
    _fails = [NSMutableData dataWithLength:_n];
    if (_hasXML) {
        for (int32_t k = 0; k < _n; k++) _want[k] = _cdn.checksum.chunks[k].md5;
    } else {
        [self wantRecorded];
    }
}

/* A re-resolve within the budget of 3 an hour, recorded. */
- (BOOL)budget
{
    GMMillis now = GMNow();
    NSArray<NSNumber *> *rs = _record.resolves;
    int recent = 0;
    int64_t oldest = INT64_MAX;
    for (NSNumber *r in rs) {
        recent += now - r.longLongValue < GMHour;
        oldest = MIN(oldest, r.longLongValue);
    }
    if (recent >= 3) {
        _record.heldUntil = oldest + GMHour;
        return NO;
    }
    NSMutableArray *n = [@[ @(now) ] mutableCopy];
    [n addObjectsFromArray:[rs subarrayWithRange:NSMakeRange(0, MIN(rs.count, 2))]];
    _record.resolves = n;
    return YES;
}

- (GMFail)resolve
{
    _cdn = [_gog cdn:_record.url filename:_record.file cancel:_cancel];
    return _cdn.ok ? GMFailNone : _cdn.fail ?: GMFailFatal;
}

- (BOOL)changed
{
    if (_cdn.checksum) {
        return (_record.md5.length && !GMEqualFold(_cdn.checksum.md5, _record.md5)) || (_record.bytes >= 0 && _cdn.checksum.size != _record.bytes);
    }
    return _record.bytes >= 0 && _cdn.total != _record.bytes;
}

- (void)adopt
{
    _record.bytes = _cdn.checksum ? _cdn.checksum.size : _cdn.total;
    if (_cdn.checksum) _record.md5 = GMFold(_cdn.checksum.md5);
}

/* Resolve, again on transient failures. */
- (GMGet)freshen
{
    for (;;) {
        GMFail f = [self resolve];
        if (f == GMFailNone) break;
        _error = _cdn.error;
        switch (f) {
        case GMFailStop: return GMGetStop;
        case GMFailGone: return GMGetGone;
        case GMFailHold:
            _record.heldUntil = GMNow() + GMMinute;
            return GMGetHold;
        case GMFailRetry:
        case GMFailResolve:
            if (++_record.tries > GMMaxTries) {
                _netFailed = YES;
                return GMGetFatal;
            }
            if ([self backoff:_record.tries]) return GMGetStop;
            continue;
        default: return GMGetFatal;
        }
    }
    if (_cdn.checksum && !_cdn.checksum.offered) {
        _error = @"GOG no longer offers this file";
        return GMGetGone;
    }
    if (!_cdn.checksum && _cdn.total < 0) {
        _error = @"the CDN didn't give the file's size";
        return GMGetFatal;
    }
    if (_cdn.xml && _cdn.checksum.md5 && _keepXML) _keepXML(_cdn.xml, GMFold(_cdn.checksum.md5));
    return GMGetOK;
}

/* Each missing folder down to !Temp/<slug>, recorded. */
- (BOOL)mkdirs
{
    NSArray *parts = @[ _folder, [_folder stringByAppendingString:@"/!Temp"], _dir ];
    NSMutableArray *dirs = [_record.dirs mutableCopy], *ids = [_record.dirIDs mutableCopy];
    BOOL made = NO;
    for (NSString *p in parts) {
        NSString *abs = [self abs:p];
        if (GMStat(abs)) continue;
        if (![_fs mkdir:p]) {
            // Another download into the same folder may have made it since:
            // recorded by both, it goes once empty, after the last
            if (!GMStat(abs).isDirectory) return NO;
            _fs.why = nil;
        }
        [dirs addObject:p];
        [ids addObject:GMFileIDString(GMFileIDOf(abs))];
        made = YES;
    }
    _record.dirs = dirs;
    _record.dirIDs = ids;
    return !made || [self saveRecord];
}

/* Chunk k of the open .download, checked against its MD5. */
- (BOOL)chunkOK:(int32_t)k
{
    NSString *w = [self wantOf:k];
    if (!w) return NO;
    int64_t len = GMChunkLength(_total, k);
    NSData *d = GMReadAt(_fd, (NSUInteger)len, k * GMChunkSize);
    return d.length == (NSUInteger)len && GMEqualFold([GMMD5 hexOfData:d], w);
}

/* The open .state's chunks, or all not started if it doesn't fit. */
- (void)readState
{
    memset(_state.mutableBytes, GMChunkTodo, _state.length);
    NSData *d = GMReadAt(_sfd, 5 + 6 * (NSUInteger)_n + 1, 0);
    NSData *c = d ? GMStateDecode(d, NULL) : nil;
    if (c.length != (NSUInteger)_n) return;
    const uint8_t *s = c.bytes;
    for (int32_t k = 0; k < _n; k++) [self states][k] = s[k] == GMChunkDone ? GMChunkDone : GMChunkTodo;
}

/* Where an owned file is now: its final name, or its temporary one. */
- (NSString *)find:(GMFileID)id_ final:(NSString *)final temp:(NSString *)temp
{
    if (GMSameFileID(GMFileIDOf([self abs:final]), id_)) return final;
    if (GMSameFileID(GMFileIDOf([self abs:temp]), id_)) return temp;
    return nil;
}

/* A recorded temporary renamed to its final name, opened for writing. */
- (NSFileHandle *)stageOpen:(NSString *)from to:(NSString *)to id:(GMFileID)id_ blocked:(BOOL *)blocked
{
    if (![from isEqual:to] && ![_fs stage:from to:to want:id_]) {
        *blocked = GMFileIDOf([self abs:to]).ok;
        return nil;
    }
    return [_fs update:to want:id_];
}

- (GMOpen)create
{
    if (![self mkdirs]) {
        _error = _fs.why ?: @"could not record the folders it made";
        return GMOpenFailed;
    }
    // Its temporary's name recorded first: a crash right after creating
    // it leaves a file the name proves is the item's (GMFinalize reconcile)
    if (![self saveRecord]) {
        _error = @"could not record the partial's name";
        return GMOpenFailed;
    }
    // 1. Create and size it, against the free space, one at a time
    static NSLock *space;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        space = [[NSLock alloc] init];
    });
    [space lock];
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfFileSystemForPath:_fs.root error:NULL];
    NSNumber *free = attrs[NSFileSystemFreeSize];
    if (free && free.longLongValue - _total < _spaceMargin) {
        [space unlock];
        _error = @"not enough free space";
        return GMOpenSpace;
    }
    GMFileID part = { 0, 0, NO };
    NSFileHandle *h = [_fs create:_ptemp identity:&part];
    if (!h) {
        [space unlock];
        _error = _fs.why ?: @"could not create the partial";
        return GMOpenFailed;
    }
    BOOL sized = GMSetSize(h, _total);
    [space unlock];
    // 2. Recorded
    _record.part = part;
    [h closeFile];
    if (![self saveRecord]) {
        _error = @"could not record the partial";
        return GMOpenFailed;
    }
    if (!sized) {
        [_fs remove:_ptemp want:_record.part];
        _record.part = (GMFileID){ 0, 0, NO };
        [self saveRecord];
        _error = @"not enough free space";
        return GMOpenSpace;
    }
    // 3. Into place as .download
    BOOL blocked = NO;
    _fd = [self stageOpen:_ptemp to:_download id:_record.part blocked:&blocked];
    if (!_fd) {
        _error = blocked ? [_record.file stringByAppendingString:@".download in !Temp belongs to another program"] : @"could not open the partial";
        return blocked ? GMOpenBlocked : GMOpenFailed;
    }
    // 4. The .state, likewise
    if (![self makeState]) return GMOpenFailed;
    _sfd = [self stageOpen:_stemp to:_statePath id:_record.statefile blocked:&blocked];
    if (!_sfd) {
        _error = blocked ? [_record.file stringByAppendingString:@".state in !Temp belongs to another program"] : @"could not open the .state";
        return blocked ? GMOpenBlocked : GMOpenFailed;
    }
    _flushed = GMNow();
    return GMOpenOK;
}

/* A new .state at its temporary name, all not started, recorded. */
- (BOOL)makeState
{
    GMFileID sid = { 0, 0, NO };
    NSFileHandle *s = [_fs create:_stemp identity:&sid];
    if (!s) {
        _error = _fs.why ?: @"could not create the .state";
        return NO;
    }
    memset(_state.mutableBytes, GMChunkTodo, _state.length);
    BOOL ok = GMWriteState(s, GMStateEncode(_state));
    _record.statefile = sid;
    [s closeFile];
    if (!ok || ![self saveRecord]) {
        _error = @"could not write the .state";
        return NO;
    }
    return YES;
}

/* Forget the partial's files, removing those still there. One that
   can't be removed stays recorded, never orphaned: NO then. */
- (BOOL)forget
{
    BOOL ok = YES;
    NSString *at = [self find:_record.statefile final:_statePath temp:_stemp];
    if (!at || [_fs remove:at want:_record.statefile]) {
        _record.statefile = (GMFileID){ 0, 0, NO };
    } else {
        ok = NO;
    }
    at = [self find:_record.part final:_download temp:_ptemp];
    if (!at || [_fs remove:at want:_record.part]) {
        _record.part = (GMFileID){ 0, 0, NO };
        _record.chunkMD5s = nil;
        if (!_hasXML && _want) [self wantRecorded];
    } else {
        ok = NO;
    }
    return ok;
}

/* The partial, gone from !Temp, is now <folder>/<file>: Galaxy finishes
   others' partials in place and moves them there whole. */
- (BOOL)placed
{
    NSString *at = [self abs:[NSString stringWithFormat:@"%@/%@", _folder, _record.file]];
    GMEntry *e = GMStat(at);
    return e && !e.isDirectory && !e.isLink && GMSameFileID(GMFileIDOf(at), _record.part);
}

- (GMOpen)open
{
    if (!_record.part.ok) {
        if (_record.statefile.ok && ![self forget]) {
            _error = _fs.why ?: @"could not remove the old .state";
            return GMOpenFailed;
        }
        return [self create];
    }
    NSString *at = [self find:_record.part final:_download temp:_ptemp];
    if (!at && [self placed]) {
        _error = [_record.file stringByAppendingString:@" was finished by another program: checking it"];
        return GMOpenPresent;
    } else if (!at && _record.adopted) {
        _error = [_record.file stringByAppendingString:@".download, Galaxy's partial, is no longer in !Temp"];
        return GMOpenBlocked;
    } else if (!at) {
        if (GMFileIDOf([self abs:_download]).ok) {
            _error = [_record.file stringByAppendingString:@".download in !Temp was changed by another program"];
            return GMOpenBlocked;
        }
        if (![self forget]) {
            _error = _fs.why ?: @"could not remove the old .state";
            return GMOpenFailed;
        }
        return [self create];
    }
    BOOL blocked = NO;
    _fd = [self stageOpen:at to:_download id:_record.part blocked:&blocked];
    if (!_fd) {
        _error = blocked ? [_record.file stringByAppendingString:@".download in !Temp belongs to another program"] : @"could not open the partial";
        return blocked ? GMOpenBlocked : GMOpenFailed;
    }
    int64_t size = GMSizeOf(_fd);
    if (size != _total && _record.adopted) {
        _error = [_record.file stringByAppendingString:@".download, Galaxy's partial, is not this file's size"];
        return GMOpenBlocked;
    } else if (size != _total) {
        // Its own, but not this size (no XML, the CDN's file changed)
        if (!GMSetSize(_fd, _total)) {
            _error = @"not enough free space";
            return GMOpenSpace;
        }
        if (!_hasXML) {
            _record.chunkMD5s = nil;
            [self wantRecorded];
        }
    }

    at = _record.statefile.ok ? [self find:_record.statefile final:_statePath temp:_stemp] : nil;
    GMFileID galaxyState = GMFileIDOf([self abs:_statePath]);
    GMEntry *gse = GMStat([self abs:_statePath]);
    if (at) {
        _sfd = [self stageOpen:at to:_statePath id:_record.statefile blocked:&blocked];
        if (_sfd) [self readState];
    } else if (_record.adopted && galaxyState.ok && !gse.isDirectory && !gse.isLink) {
        // Galaxy wrote its .state anew: taken, since every chunk of an
        // adopted partial is checked again below anyway
        _record.statefile = galaxyState;
        if ([self saveRecord]) _sfd = [_fs update:_statePath want:_record.statefile];
        if (_sfd) [self readState];
    } else if (galaxyState.ok || GMFileIDOf([self abs:_stemp]).ok) {
        blocked = YES;
    } else if ([self makeState]) {
        // Lost before it was recorded: made again
        _sfd = [self stageOpen:_stemp to:_statePath id:_record.statefile blocked:&blocked];
    }
    if (!_sfd) {
        _error = blocked ? [_record.file stringByAppendingString:@".state in !Temp belongs to another program"] : _error ?: @"could not open the .state";
        return blocked ? GMOpenBlocked : GMOpenFailed;
    }

    // Chunks written since the last .state count if their MD5s match;
    // an adopted partial's done chunks are checked too
    _done = 0;
    for (int32_t k = 0; k < _n; k++) {
        uint8_t *s = [self states];
        if (_record.adopted && [self wantOf:k]) {
            s[k] = [self chunkOK:k] ? GMChunkDone : GMChunkTodo;
        } else if (s[k] != GMChunkDone && [self chunkOK:k]) {
            s[k] = GMChunkDone;
        } else if (s[k] == GMChunkDone && ![self wantOf:k]) {
            s[k] = GMChunkTodo;  // no XML, and no MD5 recorded
        }
        _done += s[k] == GMChunkDone ? GMChunkLength(_total, k) : 0;
    }
    _flushed = GMNow();
    return GMOpenOK;
}

/* No XML, and the CDN's file changed: every chunk again. */
- (void)restart
{
    memset(_state.mutableBytes, GMChunkTodo, _state.length);
    for (int32_t k = 0; k < _n; k++) _want[k] = [NSNull null];
    _done = 0;
    _record.chunkMD5s = nil;
    _record.validator = nil;
    _record.host = nil;
    _record.candMD5 = nil;
    [self saveRecord];  // the recorded MD5s go before the .state does
    [self flush];
}

- (void)recordChunk:(int32_t)k md5:(NSString *)hex
{
    NSMutableString *s = [(_record.chunkMD5s ?: @"") mutableCopy];
    while (s.length < 32 * (NSUInteger)_n) [s appendString:@"0"];
    [s replaceCharactersInRange:NSMakeRange(32 * (NSUInteger)k, 32) withString:hex];
    _record.chunkMD5s = s;
    _want[k] = hex;
}

/* A whole chunk arrived: checked, written, marked. NO stops the request. */
- (BOOL)chunk:(int32_t)k
{
    uint8_t *s = [self states];
    if (s[k] == GMChunkDone) return YES;  // a 200 resent it
    int64_t len = GMChunkLength(_total, k);
    NSData *d = [NSData dataWithBytesNoCopy:_buf.mutableBytes length:(NSUInteger)len freeWhenDone:NO];
    NSString *hex = [GMMD5 hexOfData:d];
    NSString *w = [self wantOf:k];
    if (w && !GMEqualFold(hex, w)) {
        _mismatch = YES;
        uint8_t *f = _fails.mutableBytes;
        if (++f[k] >= GMMaxChunkFail) {
            _tooFail = k + 1;
            return NO;
        }
        return YES;  // fetched again by the next run
    }
    if (!GMWriteAt(_fd, d, k * GMChunkSize)) {
        _ioError = @"could not write the partial";
        return NO;
    }
    if (!w) [self recordChunk:k md5:hex];
    s[k] = GMChunkDone;
    _done += len;
    _record.fetched++;
    _record.tries = 0;
    [self report:0];
    if (GMNow() - _flushed >= GMFlushMillis) {
        _galaxy = [self gate];
        if (_galaxy) return NO;
        if (![self flush]) {
            _ioError = @"could not write the .state";
            return NO;
        }
    }
    return YES;
}

/* The response's head: NO refuses it. */
- (BOOL)head:(GMHTTPResponse *)h
{
    _status = h.status;
    if (h.status == 429) {
        _retryMS = GMRetryAfter([h header:@"Retry-After"], GMNow());
        return NO;
    } else if (h.status == 416) {
        NSString *cr = GMTrim([h header:@"Content-Range"] ?: @"");
        int64_t n = 0;
        _rangeTotal = [cr hasPrefix:@"bytes */"] && GMParseInt([cr substringFromIndex:8], &n) ? n : -1;
        return NO;
    } else if (h.status != 200 && h.status != 206) {
        return NO;
    }
    NSString *enc = GMTrim([h header:@"Content-Encoding"] ?: @"");
    if (enc.length && !GMEqualFold(enc, @"identity")) {
        _bad = @"the CDN compressed the file";
        return NO;
    }
    NSString *v = nil, *host = nil, *e = nil;
    if (!_hasXML) {
        v = [h header:@"ETag"].length ? [h header:@"ETag"] : [h header:@"Last-Modified"];
        host = GMURLHost(_cdn.url);
        if (!_record.validator.length) {
            _record.validator = v;
            _record.host = host;
        } else if (v.length && ![v isEqual:_record.validator] && [host isEqual:_record.host]) {
            _reset = YES;
        }
        e = v.length >= 34 && [v hasPrefix:@"\""] && [v hasSuffix:@"\""] ? [v substringWithRange:NSMakeRange(1, v.length - 2)] : v;
        if (GMIsHex32(e) && !_record.candMD5.length) _record.candMD5 = GMFold(e);
    }
    if (h.status == 206) {
        GMContentRange cr = GMParseContentRange([h header:@"Content-Range"]);
        if (!_ranged || !cr.ok || cr.begin != _beg || cr.end != _end || cr.total != _total) {
            _wrong = YES;
            if (!_hasXML && cr.ok && cr.total != _total) _reset = YES;
            return NO;
        }
        if (_reset) return NO;  // start over from a full response
        _off = _beg;
    } else {
        int64_t n = 0;
        if (GMParseInt([h header:@"Content-Length"], &n) && n != _total) {
            _bad = @"the CDN sent a file of another size";
            return NO;
        }
        if (!_hasXML && (_ranged || _reset)) {
            [self restart];  // a full response to a ranged request
            _reset = NO;
            _record.validator = v;
            _record.host = host;
            _record.candMD5 = GMIsHex32(e) ? GMFold(e) : nil;
        }
        _off = 0;
        _end = _total - 1;
    }
    return YES;
}

- (BOOL)body:(NSData *)data
{
    const uint8_t *d = data.bytes;
    NSUInteger len = data.length, at = 0;
    while (at < len) {
        if (_off > _end) {
            _bad = @"the CDN sent more than asked for";
            return NO;
        }
        int64_t k = _off / GMChunkSize, cb = k * GMChunkSize, clen = GMChunkLength(_total, k);
        int64_t take = MIN((int64_t)(len - at), cb + clen - _off);
        memcpy((uint8_t *)_buf.mutableBytes + (_off - cb), d + at, (size_t)take);
        _off += take;
        at += (NSUInteger)take;
        [self report:[self states][k] == GMChunkDone ? 0 : _off - cb];
        if (_off == cb + clen && ![self chunk:(int32_t)k]) return NO;
    }
    if (_rate > 0) [self sleep:(int64_t)len * 1000 / _rate];
    return YES;
}

/* One request for beg..end, inclusive, or the whole file. */
- (GMGet)getFrom:(int64_t)beg to:(int64_t)end ranged:(BOOL)ranged
{
    _beg = ranged ? beg : 0;
    _end = ranged ? end : _total - 1;
    _ranged = ranged;
    _off = _beg;
    _status = 0;
    _retryMS = _rangeTotal = -1;
    _tooFail = 0;
    _wrong = _reset = _mismatch = _headDone = NO;
    _bad = _ioError = nil;

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:_cdn.url]];
    [req setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    [req setValue:@"GOGManager" forHTTPHeaderField:@"User-Agent"];
    if (ranged) {
        [req setValue:[NSString stringWithFormat:@"bytes=%lld-%lld", (long long)_beg, (long long)_end] forHTTPHeaderField:@"Range"];
        if (!_hasXML && _record.validator.length) [req setValue:_record.validator forHTTPHeaderField:@"If-Range"];
    }
    [_gog.session countRequest];
    __block BOOL refused = NO;
    GMHTTPResponse *r = [GMHTTP request:req
                                   sink:^BOOL(GMHTTPResponse *resp, NSData *data) {
                                       if (!self->_headDone) {
                                           self->_headDone = YES;
                                           if (![self head:resp]) {
                                               refused = YES;
                                               return NO;
                                           }
                                       }
                                       return [self body:data];
                                   }
                                 cancel:_cancel];
    if (!_headDone && r.kind == GMHTTPOK) {
        _headDone = YES;
        refused = ![self head:r];
        if (!refused && _off != _end + 1) {
            _error = @"the connection ended early";
            return GMGetRetry;
        }
    }
    if (r.kind == GMHTTPCancelled && [self stopped]) return GMGetStop;
    if (!refused && r.kind == GMHTTPOK && (_status == 200 || _status == 206)) {
        if (_off == _end + 1) return GMGetOK;
        _error = @"the connection ended early";
        return GMGetRetry;
    }
    if (!refused && r.kind != GMHTTPOK && r.kind != GMHTTPCancelled) {
        _error = r.error ?: @"no connection";
        return GMFailOf(0, r.kind) == GMFailFatal ? GMGetFatal : GMGetRetry;
    }
    // The sink ended it, or a status it doesn't take
    if (_galaxy) {
        _error = _galaxy;
        return GMGetGalaxy;
    }
    if (_ioError) {
        _error = _ioError;
        return GMGetIOError;
    }
    if (_tooFail) return GMGetTooFail;
    if (_reset) return GMGetReset;
    if (_wrong) return GMGetWrong;
    if (_bad) {
        _error = _bad;
        return GMGetRetry;
    }
    _error = [NSString stringWithFormat:@"the CDN answered HTTP status %ld", (long)_status];
    if (_status / 100 == 3) return GMGetResolve;  // never followed blindly
    switch (GMFailOf(_status, GMHTTPOK)) {
    case GMFailRetry: return GMGetRetry;
    case GMFailResolve: return GMGetResolve;
    case GMFailGone: return GMGetGone;
    case GMFailRange: return GMGetRange;
    case GMFailHold: return GMGetHold;
    default: return GMGetFatal;
    }
}

- (GMOutcome)outcomeOf:(GMGet)g
{
    return g == GMGetGone ? GMOutGone : g == GMGetHold ? GMOutHeld : GMOutFailed;
}

- (GMOutcome)fetch
{
    if (_error) return [self end:GMOutFailed error:_error];
    NSString *why = [self gate];
    if (why) return [self end:GMOutGalaxy error:why];
    GMGet g = [self freshen];
    if (g != GMGetOK) return [self end:g == GMGetStop ? GMOutFailed : [self outcomeOf:g] error:g == GMGetStop ? @"stopped" : _error];
    if ([self changed] && _record.adopted) return [self end:GMOutBlocked error:GMAdoptedChanged];
    if ([self changed]) {
        [self adopt];
        if (_record.part.ok) return [self end:GMOutReissued error:@"GOG changed this file since it was queued"];
    } else {
        [self adopt];
    }
    [self shape];
    _buf = [NSMutableData dataWithLength:GMChunkSize];
    switch ([self open]) {
    case GMOpenOK: break;
    case GMOpenBlocked: return [self end:GMOutBlocked error:_error];
    case GMOpenSpace: return [self end:GMOutSpace error:_error];
    case GMOpenPresent: return [self end:GMOutPresent error:_error];
    default: return [self end:GMOutFailed error:_error];
    }
    _opened = YES;
    [self report:0];

    int wrongs = 0, ranges = 0;
    BOOL whole = NO;  // ask without Range
    for (;;) {
        uint8_t *s = [self states];
        int32_t k0 = 0;
        while (k0 < _n && s[k0] == GMChunkDone) k0++;
        if (k0 == _n) break;
        int32_t k1 = k0;
        while (k1 + 1 < _n && s[k1 + 1] != GMChunkDone) k1++;
        g = [self getFrom:k0 * GMChunkSize to:k1 * GMChunkSize + GMChunkLength(_total, k1) - 1 ranged:!whole];
        switch (g) {
        case GMGetOK: continue;
        case GMGetReset:
            [self restart];
            whole = YES;
            continue;
        case GMGetWrong:
            if (!_hasXML) {
                [self restart];
                whole = YES;
            } else if (++wrongs >= 2) {
                whole = YES;
            }
            continue;
        case GMGetRetry:
            if (++_record.tries > GMMaxTries) {
                _netFailed = YES;
                return [self end:GMOutFailed error:_error];
            }
            if ([self backoff:_record.tries]) return [self end:GMOutFailed error:@"stopped"];
            continue;
        case GMGetRange:
            if (_rangeTotal >= 0 && _rangeTotal != _total && _record.adopted) return [self end:GMOutBlocked error:GMAdoptedChanged];
            if (_rangeTotal >= 0 && _rangeTotal != _total) {
                _record.bytes = _rangeTotal;
                return [self end:GMOutReissued error:@"GOG changed this file since it was queued"];
            }
            if (++ranges >= 2) return [self end:GMOutFailed error:@"the CDN refuses this range"];
            // fall through: resolve again and recheck
        case GMGetResolve:
        case GMGetTooFail: {
            int32_t tooFail = _tooFail;
            if (![self budget]) return [self end:GMOutHeld error:@"waiting before asking GOG for the file again"];
            GMGet f = [self freshen];
            if (f != GMGetOK) return [self end:[self outcomeOf:f] error:_error];
            if ([self changed] && _record.adopted) return [self end:GMOutBlocked error:GMAdoptedChanged];
            if ([self changed]) {
                [self adopt];
                return [self end:GMOutReissued error:@"GOG changed this file since it was queued"];
            }
            if (tooFail) return [self end:GMOutFailed error:[NSString stringWithFormat:@"chunk %d failed its checksum 3 times", tooFail]];
            continue;
        }
        case GMGetGone: return [self end:GMOutGone error:_error];
        case GMGetHold: {
            int64_t ms = MIN(_retryMS < 0 ? GMMinute : _retryMS, GMMaxHold);
            _record.heldUntil = GMNow() + ms;
            return [self end:GMOutHeld error:@"the CDN asked to wait"];
        }
        case GMGetIOError: return [self end:GMOutFailed error:_error];
        case GMGetGalaxy: return [self end:GMOutGalaxy error:_error];
        case GMGetStop: return [self end:GMOutFailed error:@"stopped"];
        default: return [self end:GMOutFailed error:_error];
        }
    }
    return [self end:GMOutDownloaded error:nil];
}

- (GMOutcome)readBack
{
    if (_error) return [self end:GMOutFailed error:_error];
    NSString *why = [self gate];
    if (why) return [self end:GMOutGalaxy error:why];
    _total = _record.bytes;
    _n = (int32_t)GMChunkCount(_total);
    _want = [NSMutableArray arrayWithCapacity:_n];
    for (int32_t k = 0; k < _n; k++) [_want addObject:[NSNull null]];
    _state = [NSMutableData dataWithLength:_n];
    GMChecksum *xml = _checksumOf ? _checksumOf(_record.md5) : nil;
    _hasXML = xml.valid && xml.size == _total && (int32_t)xml.chunks.count == _n;
    if (_hasXML) {
        for (int32_t k = 0; k < _n; k++) _want[k] = xml.chunks[k].md5;
    } else {
        [self wantRecorded];
    }

    NSString *path = [self abs:_download];
    NSFileHandle *fd = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!fd || !GMSameFileID(GMFileIDOf(path), _record.part)) {
        [fd closeFile];
        if ([self placed]) return [self end:GMOutPresent error:[_record.file stringByAppendingString:@" was finished by another program: checking it"]];
        return [self end:GMOutBlocked error:[_record.file stringByAppendingString:@".download in !Temp was changed by another program"]];
    }
    GMMD5 *whole = [[GMMD5 alloc] init];
    NSMutableIndexSet *bad = [NSMutableIndexSet indexSet];
    _done = 0;
    for (int32_t k = 0; k < _n; k++) {
        if ([self stopped]) {
            [fd closeFile];
            return [self end:GMOutFailed error:@"stopped"];
        }
        @autoreleasepool {
            int64_t len = GMChunkLength(_total, k);
            NSData *d = GMReadAt(fd, (NSUInteger)len, k * GMChunkSize);
            if (d.length != (NSUInteger)len) {
                [fd closeFile];
                return [self end:GMOutFailed error:@"could not read the partial back"];
            }
            [whole updateWithData:d];
            NSString *w = [self wantOf:k];
            if (!w || !GMEqualFold([GMMD5 hexOfData:d], w)) [bad addIndex:k];
            _done += len;
            [self report:0];
        }
    }
    [fd closeFile];
    NSString *got = [whole hexDigest];

    BOOL restart = !bad.count && !_hasXML && _record.candMD5.length && !GMEqualFold(got, _record.candMD5);
    if (restart && _record.restarted) return [self end:GMOutFailed error:@"the download doesn't match the CDN's checksum"];
    if (restart) {
        _record.restarted = YES;
        _record.chunkMD5s = nil;
        [bad addIndexesInRange:NSMakeRange(0, (NSUInteger)_n)];
    } else if (!bad.count && _hasXML && !GMEqualFold(got, xml.md5)) {
        return [self end:GMOutFailed error:@"the download doesn't match its checksum"];
    }

    if (bad.count) {
        _sfd = [_fs update:_statePath want:_record.statefile];
        if (!_sfd) return [self end:GMOutFailed error:@"could not open the .state"];
        [self readState];
        for (NSUInteger i = bad.firstIndex; i != NSNotFound; i = [bad indexGreaterThanIndex:i]) [self states][i] = GMChunkTodo;
        BOOL ok = GMWriteState(_sfd, GMStateEncode(_state));
        [_sfd closeFile];
        _sfd = nil;
        _record.rounds++;
        _badChunks = (NSInteger)bad.count;
        if (!ok) return [self end:GMOutFailed error:@"could not write the .state"];
        if (_record.rounds > GMMaxRounds) return [self end:GMOutFailed error:@"the download kept failing its read-back check"];
        return [self end:GMOutBadChunks error:@"chunks failed the read-back check"];
    }

    _record.gotMD5 = got;
    NSString *staged = [NSString stringWithFormat:@"%@/%@", _dir, _record.file];
    if (![_fs stage:_download to:staged want:_record.part]) {
        BOOL blocked = GMFileIDOf([self abs:staged]).ok;
        return [self end:blocked ? GMOutBlocked : GMOutFailed
                   error:blocked ? [_record.file stringByAppendingString:@" in !Temp belongs to another program"] : @"could not stage the download"];
    }
    _record.staged = _record.part;
    [self saveRecord];
    if (_record.statefile.ok && [_fs remove:_statePath want:_record.statefile]) _record.statefile = (GMFileID){ 0, 0, NO };
    return [self end:GMOutStaged error:nil];
}

- (GMOutcome)discardKeepingDirs:(BOOL)keepDirs
{
    if (_error) return [self end:GMOutFailed error:_error];
    NSString *why = [self gate];
    if (why) return [self end:GMOutGalaxy error:why];
    if (_record.adopted) return [self end:GMOutFailed error:@"GOGManager never removes a partial Galaxy began"];
    BOOL ok = [self forget];
    if (_record.staged.ok) {
        NSString *staged = [NSString stringWithFormat:@"%@/%@", _dir, _record.file];
        if (!GMSameFileID(GMFileIDOf([self abs:staged]), _record.staged) || [_fs drop:staged want:_record.staged]) {
            _record.staged = (GMFileID){ 0, 0, NO };
        } else {
            ok = NO;
        }
    }
    if (!ok) return [self end:GMOutFailed error:_fs.why ?: @"a file could not be removed"];
    if (!keepDirs) {
        for (NSString *d in _record.dirs.reverseObjectEnumerator) {
            if ([[NSFileManager defaultManager] contentsOfDirectoryAtPath:[self abs:d] error:NULL].count) break;  // not empty
            [_fs rmdir:d];
        }
        _record.dirs = @[];
        _record.dirIDs = @[];
    }
    _record.gotMD5 = _record.validator = _record.host = _record.candMD5 = nil;
    _record.rounds = _record.tries = 0;
    _record.restarted = NO;
    return [self end:GMOutDiscarded error:nil];
}

@end
