// This is free and unencumbered software released into the public domain.

#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE  // glibc's SEEK_HOLE
#endif
#import "GMFolder.h"
#include <stdlib.h>
#ifdef _WIN32
#include <windows.h>
#else
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#endif

@implementation GMEntry
@end

BOOL GMSameFileID(GMFileID a, GMFileID b)
{
    return a.ok && b.ok && a.volume == b.volume && a.index == b.index;
}

BOOL GMSameMTime(int64_t a, int64_t b)
{
    return llabs(a - b) <= GMMTimeWindow;
}

#ifdef _WIN32

static GMEntry *GMEntryOf(NSString *path, NSString *name)
{
    WIN32_FILE_ATTRIBUTE_DATA a;
    if (!GetFileAttributesExW((const wchar_t *)[path cStringUsingEncoding:NSUnicodeStringEncoding], GetFileExInfoStandard, &a)) return nil;
    GMEntry *e = [[GMEntry alloc] init];
    e.name = name;
    e.isDirectory = (a.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
    e.isLink = (a.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0;
    e.sparse = (a.dwFileAttributes & FILE_ATTRIBUTE_SPARSE_FILE) != 0;
    e.size = (int64_t)a.nFileSizeHigh << 32 | a.nFileSizeLow;
    int64_t t = (int64_t)a.ftLastWriteTime.dwHighDateTime << 32 | a.ftLastWriteTime.dwLowDateTime;
    e.mtime = t / 10000 - 11644473600000LL;
    return e;
}

GMFileID GMFileIDOf(NSString *path)
{
    GMFileID r = { 0, 0, NO };
    HANDLE h = CreateFileW((const wchar_t *)[path cStringUsingEncoding:NSUnicodeStringEncoding], 0,
                           FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_EXISTING,
                           FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    if (h == INVALID_HANDLE_VALUE) return r;
    BY_HANDLE_FILE_INFORMATION info;
    if (GetFileInformationByHandle(h, &info)) {
        r.volume = info.dwVolumeSerialNumber;
        r.index = (uint64_t)info.nFileIndexHigh << 32 | info.nFileIndexLow;
        r.ok = YES;
    }
    CloseHandle(h);
    return r;
}

#else

/* Whether a file has holes: a hole short of its end, as the file system
   reports it (SEEK_HOLE). Not its blocks against its size: a compressed
   file (ZFS, btrfs) has fewer blocks than bytes, and an SMB share reports
   what the server likes (a whole file short, a holed one full). Where
   SEEK_HOLE is refused, the blocks; a small file may live in its inode
   (blocks 0), so only past a block's worth. */
static BOOL GMHasHoles(NSString *path, const struct stat *st)
{
    if (st->st_size <= 4096) return NO;
#ifdef SEEK_HOLE
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK);
    if (fd >= 0) {
        off_t hole = lseek(fd, 0, SEEK_HOLE);
        close(fd);
        if (hole >= 0) return hole < st->st_size;
    }
#endif
    return (int64_t)st->st_blocks * 512 < st->st_size;
}
#ifndef SEEK_HOLE
#warning "No SEEK_HOLE: sparse files told by their blocks"
#endif

static GMEntry *GMEntryOf(NSString *path, NSString *name)
{
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st)) return nil;
    GMEntry *e = [[GMEntry alloc] init];
    e.name = name;
    e.isLink = S_ISLNK(st.st_mode);
    e.isDirectory = S_ISDIR(st.st_mode);
    e.size = st.st_size;
    e.sparse = S_ISREG(st.st_mode) && GMHasHoles(path, &st);
#ifdef __APPLE__
    e.mtime = (int64_t)st.st_mtimespec.tv_sec * 1000 + st.st_mtimespec.tv_nsec / 1000000;
#else
    e.mtime = (int64_t)st.st_mtim.tv_sec * 1000 + st.st_mtim.tv_nsec / 1000000;
#endif
    return e;
}

GMFileID GMFileIDOf(NSString *path)
{
    GMFileID r = { 0, 0, NO };
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st)) return r;
    r.volume = (uint64_t)st.st_dev;
    r.index = (uint64_t)st.st_ino;
    r.ok = YES;
    return r;
}

#endif

GMEntry *GMStat(NSString *path)
{
    return GMEntryOf(path, path.lastPathComponent);
}

NSArray<GMEntry *> *GMList(NSString *path)
{
    NSArray *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:path error:NULL];
    if (!names) return nil;
    NSMutableArray *r = [NSMutableArray arrayWithCapacity:names.count];
    for (NSString *name in names) {
        GMEntry *e = GMEntryOf([path stringByAppendingPathComponent:name], name);
        if (e) [r addObject:e];
    }
    return r;
}

static uint32_t GMLoad32(const uint8_t *s)
{
    return (uint32_t)s[0] | (uint32_t)s[1] << 8 | (uint32_t)s[2] << 16 | (uint32_t)s[3] << 24;
}

NSData *GMStateDecode(NSData *data, BOOL *plainOut)
{
    const uint8_t *s = data.bytes;
    size_t len = data.length;
    if (len < 5 || s[0] != 2) return nil;
    uint32_t n = GMLoad32(s + 1);
    if (n > (len - 5) / 6) return nil;  // a record is at least 6 bytes
    NSMutableData *states = [NSMutableData dataWithLength:n];
    uint8_t *out = states.mutableBytes;
    BOOL plain = YES;
    size_t i = 5;
    for (uint32_t k = 0; k < n; k++) {
        if (len - i < 5) return nil;
        uint8_t st = s[i];
        uint32_t m = GMLoad32(s + i + 1);
        i += 5;
        if (st > GMChunkDone || m > len - i) return nil;
        plain &= m == 1 && s[i] == (st != GMChunkTodo);
        out[k] = st;
        i += m;
    }
    if (i != len) return nil;
    if (plainOut) *plainOut = plain;
    return states;
}

NSData *GMStateEncode(NSData *chunkStates)
{
    uint32_t n = (uint32_t)chunkStates.length;
    const uint8_t *st = chunkStates.bytes;
    NSMutableData *b = [NSMutableData dataWithCapacity:5 + 6 * (size_t)n];
    uint8_t head[5] = { 2, (uint8_t)n, (uint8_t)(n >> 8), (uint8_t)(n >> 16), (uint8_t)(n >> 24) };
    [b appendBytes:head length:5];
    for (uint32_t k = 0; k < n; k++) {
        BOOL done = st[k] == GMChunkDone;
        uint8_t rec[6] = { done ? GMChunkDone : GMChunkTodo, 1, 0, 0, 0, (uint8_t)done };
        [b appendBytes:rec length:6];
    }
    return b;
}

GMPartial GMPartialOf(NSData *state, int64_t size)
{
    GMPartial r = { size, 0, 0, 0, state != nil, NO };
    NSData *states = state ? GMStateDecode(state, NULL) : nil;
    r.valid = states != nil;
    r.chunks = (int32_t)states.length;
    const uint8_t *s = states.bytes;
    for (NSUInteger i = 0; i < states.length; i++) {
        r.done += s[i] == GMChunkDone;
        r.started += s[i] == GMChunkStarted;
    }
    return r;
}
