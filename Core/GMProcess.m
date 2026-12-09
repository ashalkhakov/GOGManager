// This is free and unencumbered software released into the public domain.

#import "GMProcess.h"
#import "GMInstalled.h"
#import "GMBase.h"
#ifdef _WIN32
#include <windows.h>
#include <tlhelp32.h>
#elif defined(__APPLE__)
#include <libproc.h>
#else
#include <limits.h>
#include <unistd.h>
#endif

#ifdef _WIN32
static NSMutableData *GMWideZ(NSString *s)
{
    NSMutableData *d = [[s dataUsingEncoding:NSUTF16LittleEndianStringEncoding] mutableCopy];
    [d appendBytes:"\0\0" length:2];
    return d;
}

static NSString *GMFromWide(const wchar_t *w, DWORD n)
{
    return [[NSString alloc] initWithBytes:w length:n * sizeof(wchar_t) encoding:NSUTF16LittleEndianStringEncoding] ?: @"";
}
#endif

@implementation GMProcess

+ (NSArray<NSString *> *)argumentsOf:(NSString *)s
{
    NSMutableArray *r = [NSMutableArray array];
    NSMutableString *cur = nil;
    BOOL quoted = NO;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c == '"') {
            quoted = !quoted;
            if (!cur) cur = [NSMutableString string];
        } else if (c == ' ' && !quoted) {
            if (cur) [r addObject:cur];
            cur = nil;
        } else {
            if (!cur) cur = [NSMutableString string];
            [cur appendFormat:@"%C", c];
        }
    }
    if (cur) [r addObject:cur];
    return r;
}

+ (BOOL)run:(NSString *)program arguments:(NSString *)arguments in:(NSString *)dir exitCode:(int64_t *)code detached:(BOOL *)detached stop:(BOOL (^)(void))stop problem:(NSString **)problem
{
    *detached = NO;
    *code = 0;
#ifdef _WIN32
    NSString *line = [NSString stringWithFormat:@"\"%@\" %@", GMShownPath(program), arguments];
    NSMutableData *cmd = GMWideZ(line), *wd = GMWideZ(GMShownPath(dir));
    HANDLE job = CreateJobObjectW(NULL, NULL);
    if (!job) {
        if (problem) *problem = @"the program could not be started";
        return NO;
    }
    AllowSetForegroundWindow(ASFW_ANY);
    STARTUPINFOW si = { sizeof si };
    PROCESS_INFORMATION pi;
    if (!CreateProcessW(NULL, cmd.mutableBytes, NULL, NULL, FALSE, CREATE_SUSPENDED, NULL, wd.bytes, &si, &pi)) {
        if (problem) *problem = [NSString stringWithFormat:@"the program could not be started (error %lu)", (unsigned long)GetLastError()];
        CloseHandle(job);
        return NO;
    }
    AssignProcessToJobObject(job, pi.hProcess);
    ResumeThread(pi.hThread);
    CloseHandle(pi.hThread);
    BOOL mainDone = NO;
    for (;;) {
        if (!mainDone && WaitForSingleObject(pi.hProcess, 0) == WAIT_OBJECT_0) {
            DWORD c = 0;
            GetExitCodeProcess(pi.hProcess, &c);
            *code = (int64_t)(int32_t)c;
            mainDone = YES;
        }
        JOBOBJECT_BASIC_ACCOUNTING_INFORMATION info;
        if (mainDone && QueryInformationJobObject(job, JobObjectBasicAccountingInformation, &info, sizeof info, NULL) && info.ActiveProcesses == 0) break;
        if (stop && stop()) {
            *detached = YES;
            break;
        }
        Sleep(250);
    }
    CloseHandle(pi.hProcess);
    CloseHandle(job);
    return YES;
#else
    NSTask *t = [[NSTask alloc] init];
    t.launchPath = program;
    t.arguments = [self argumentsOf:arguments];
    t.currentDirectoryPath = dir;
    t.environment = [self hostEnvironment];
    @try {
        [t launch];
    } @catch (NSException *e) {
        if (problem) *problem = [NSString stringWithFormat:@"the program could not be started: %@", e.reason];
        return NO;
    }
    while (t.isRunning) {
        if (stop && stop()) {
            *detached = YES;
            return YES;
        }
        [NSThread sleepForTimeInterval:0.25];
    }
    *code = t.terminationStatus;
    return YES;
#endif
}

+ (int)tool:(NSString *)path arguments:(NSArray<NSString *> *)arguments output:(NSString **)output
{
    NSTask *t = [[NSTask alloc] init];
    t.launchPath = path;
    t.arguments = arguments;
    t.environment = [self hostEnvironment];
    NSPipe *pipe = [NSPipe pipe];
    t.standardOutput = pipe;
    t.standardError = pipe;
    @try {
        [t launch];
    } @catch (NSException *e) {
        if (output) *output = e.reason;
        return -1;
    }
    NSData *data = [pipe.fileHandleForReading readDataToEndOfFile];
    [t waitUntilExit];
    if (output) *output = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
    return t.terminationStatus;
}

+ (NSString *)toolNamed:(NSString *)name
{
#ifdef _WIN32
    NSString *path = [[NSProcessInfo processInfo] environment][@"PATH"] ?: @"";
    NSArray *dirs = [path componentsSeparatedByString:@";"];
    NSString *file = [name stringByAppendingPathExtension:@"exe"];
#else
    NSString *path = [self hostEnvironment][@"PATH"] ?: @"/usr/bin:/bin";
    NSArray *dirs = [path componentsSeparatedByString:@":"];
    NSString *file = name;
#endif
    for (NSString *dir in dirs) {
        if (!dir.length) continue;
        NSString *p = [dir stringByAppendingPathComponent:file];
        if ([[NSFileManager defaultManager] isExecutableFileAtPath:p]) return p;
    }
    return nil;
}

+ (NSDictionary<NSString *, NSString *> *)hostEnvironment
{
    return [self hostEnvironmentFrom:[NSProcessInfo processInfo].environment];
}

+ (NSDictionary<NSString *, NSString *> *)hostEnvironmentFrom:(NSDictionary<NSString *, NSString *> *)environment
{
    NSMutableDictionary *env = [environment mutableCopy];
    NSString *hostPath = env[@"APPIMAGE_HOST_PATH"];
    if (!hostPath) return env;
    NSString *hostLibraries = env[@"APPIMAGE_HOST_LD_LIBRARY_PATH"];
    for (NSString *k in env.allKeys)
        if ([k hasPrefix:@"GNUSTEP_"] || [k hasPrefix:@"APPIMAGE_HOST_"]) [env removeObjectForKey:k];
    [env removeObjectForKey:@"FONTCONFIG_FILE"];
    env[@"PATH"] = hostPath;
    if (hostLibraries.length) env[@"LD_LIBRARY_PATH"] = hostLibraries;
    else [env removeObjectForKey:@"LD_LIBRARY_PATH"];
    return env;
}

+ (NSArray<NSString *> *)programsRunningUnder:(NSString *)dir ok:(BOOL *)ok
{
    NSMutableArray *r = [NSMutableArray array];
    *ok = YES;
#ifdef _WIN32
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snap == INVALID_HANDLE_VALUE) {
        *ok = NO;
        return r;
    }
    PROCESSENTRY32W pe = { sizeof pe };
    for (BOOL more = Process32FirstW(snap, &pe); more; more = Process32NextW(snap, &pe)) {
        HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pe.th32ProcessID);
        if (!h) continue;
        wchar_t buf[32768];
        DWORD n = 32768;
        if (QueryFullProcessImageNameW(h, 0, buf, &n)) {
            NSString *p = GMInstallPath(GMFromWide(buf, n));
            if (p && GMPathUnder(p, dir)) [r addObject:p];
        }
        CloseHandle(h);
    }
    CloseHandle(snap);
#elif defined(__APPLE__)
    int n = proc_listallpids(NULL, 0);
    if (n <= 0) {
        *ok = NO;
        return r;
    }
    NSMutableData *pids = [NSMutableData dataWithLength:(n + 64) * sizeof(pid_t)];
    n = proc_listallpids(pids.mutableBytes, (int)pids.length);
    for (int i = 0; i < n; i++) {
        char path[PROC_PIDPATHINFO_MAXSIZE];
        if (proc_pidpath(((pid_t *)pids.mutableBytes)[i], path, sizeof path) <= 0) continue;
        NSString *p = GMInstallPath([NSString stringWithUTF8String:path]);
        if (p && GMPathUnder(p, dir)) [r addObject:p];
    }
#else
    NSArray *procs = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:@"/proc" error:NULL];
    if (!procs) {
        *ok = NO;
        return r;
    }
    for (NSString *pid in procs) {
        if (!pid.intValue) continue;
        char buf[PATH_MAX];
        ssize_t n = readlink([NSString stringWithFormat:@"/proc/%@/exe", pid].fileSystemRepresentation, buf, sizeof buf - 1);
        if (n <= 0) continue;
        NSString *p = GMInstallPath([[NSFileManager defaultManager] stringWithFileSystemRepresentation:buf length:(NSUInteger)n]);
        if (p && GMPathUnder(p, dir)) [r addObject:p];
    }
#endif
    return r;
}

+ (BOOL)isInnoSetup:(NSString *)path
{
    NSFileHandle *h = [NSFileHandle fileHandleForReadingAtPath:path];
    NSData *head = [h readDataOfLength:1 << 20];
    [h closeFile];
    if (!head) return NO;
    NSData *a = [@"rDlPtS" dataUsingEncoding:NSASCIIStringEncoding], *b = [@"Inno Setup Setup Data" dataUsingEncoding:NSASCIIStringEncoding];
    return [head rangeOfData:a options:0 range:NSMakeRange(0, head.length)].location != NSNotFound &&
           [head rangeOfData:b options:0 range:NSMakeRange(0, head.length)].location != NSNotFound;
}

@end
