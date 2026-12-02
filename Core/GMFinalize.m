// This is free and unencumbered software released into the public domain.

#import "GMBase.h"
#import "GMFinalize.h"
#import "GMMD5.h"

NSString *GMItemStateName(GMItemState s)
{
    static NSString *names[] = { @"queued", @"checking", @"active", @"held", @"staged", @"finalizing", @"done", @"paused", @"failed", @"blocked" };
    return s >= 0 && s <= GMItemBlocked ? names[s] : @"";
}

@implementation GMJobMember
@end

@implementation GMJobItem
- (BOOL)adopted
{
    for (GMJobMember *m in _members) {
        if (m.record.adopted) return YES;
    }
    return NO;
}
@end

@implementation GMHashed
@end

typedef NS_ENUM(NSInteger, GMStepOp) { GMStepMkdir, GMStepPlace, GMStepDrop, GMStepArchive, GMStepLink, GMStepRmdir };
static NSString *const GMStepNames[] = { @"mkdir", @"place", @"drop", @"archive", @"link", @"rmdir" };

static GMFileID GMNoID(void)
{
    return (GMFileID){ 0, 0, NO };
}

@implementation GMFinalize {
    GMGOG *_gog;
    GMSafeFS *_fs;
    NSSet *_owned;
    GMCancel *_cancel;
}

- (instancetype)initWithGOG:(GMGOG *)gog fs:(GMSafeFS *)fs owned:(NSSet<NSString *> *)owned cancel:(GMCancel *)cancel
{
    if ((self = [super init])) {
        _gog = gog;
        _fs = fs;
        _owned = owned ?: [NSSet set];
        _cancel = cancel;
        _verified = @[];
    }
    return self;
}

- (NSString *)abs:(NSString *)rel
{
    return [_fs pathOf:rel];
}

- (GMFileID)idOf:(NSString *)rel
{
    return GMFileIDOf([self abs:rel]);
}

- (NSString *)tempOf:(GMJobItem *)it
{
    return [NSString stringWithFormat:@"%@/!Temp/%@", it.folder, it.slug];
}

/* Why to wait for Galaxy, or nil. */
- (NSString *)gate:(GMJobItem *)it
{
    return GMGalaxyGate(_fs, it.folder, _owned, it.adopted);
}

- (GMHashed *)hashFile:(NSString *)path checksum:(GMChecksum *)xml stopAtFirstBad:(BOOL)stopFirst
{
    GMHashed *r = [[GMHashed alloc] init];
    NSFileHandle *h = [NSFileHandle fileHandleForReadingAtPath:path];
    GMEntry *e = GMStat(path);
    if (!h || !e) {
        r.error = @"could not open it";
        return r;
    }
    r.identity = GMFileIDOf(path);
    r.size = e.size;
    r.mtime = e.mtime;
    int64_t total = e.size;
    BOOL match = xml && xml.size == total;
    r.chunks = (int32_t)((total + GMChunkSize - 1) / GMChunkSize);
    GMMD5 *whole = [[GMMD5 alloc] init];
    for (int32_t k = 0; k < r.chunks; k++) {
        if (_cancel.stopped) {
            [h closeFile];
            r.error = @"stopped";
            return r;
        }
        @autoreleasepool {
            NSData *d = nil;
            @try {
                d = [h readDataOfLength:(NSUInteger)MIN(GMChunkSize, total - k * GMChunkSize)];
            } @catch (NSException *x) {
            }
            if (d.length != (NSUInteger)MIN(GMChunkSize, total - k * GMChunkSize)) {
                [h closeFile];
                r.error = @"could not read it";
                return r;
            }
            [whole updateWithData:d];
            BOOL bad = !match || !GMEqualFold([GMMD5 hexOfData:d], xml.chunks[k].md5);
            r.bad += bad;
            if (_progress) _progress((k + 1) * GMChunkSize > total ? total : (k + 1) * GMChunkSize, total);
            if (bad && stopFirst && match) {
                [h closeFile];
                r.ok = YES;
                return r;
            }
        }
    }
    [h closeFile];
    r.md5 = [whole hexDigest];
    r.ok = YES;
    if (!xml) r.bad = 0;
    return r;
}

/* A member's checksum XML: kept, or fetched through the CDN. */
- (GMChecksum *)xmlOf:(GMRecord *)r
{
    GMChecksum *c = _checksumOf ? _checksumOf(r.md5) : nil;
    if (c.valid) return c;
    GMCDN *cdn = [_gog cdn:r.url filename:r.file cancel:_cancel];
    if (cdn.ok && cdn.checksum) {
        if (cdn.xml && _keepXML) _keepXML(cdn.xml, GMFold(cdn.checksum.md5));
        return cdn.checksum;
    }
    c = [[GMChecksum alloc] init];
    c.error = cdn.ok ? @"no checksum XML" : cdn.error;
    return c;
}

- (GMItemOutcome)check:(GMJobItem *)it
{
    for (GMJobMember *m in it.members) {
        if (!m.check) continue;
        m.check = NO;
        m.state = GMMemberTodo;
        GMChecksum *xml = [self xmlOf:m.record];
        if (!xml.valid) continue;  // never counted as unchanged without one
        GMHashed *h = [self hashFile:[self abs:[NSString stringWithFormat:@"%@/%@", it.folder, m.record.file]] checksum:xml stopAtFirstBad:YES];
        if (!h.ok) {
            if (_cancel.stopped) {
                _error = @"stopped";
                return GMItemOutFailed;
            }
            continue;
        }
        if (!h.bad && h.md5 && GMEqualFold(h.md5, xml.md5)) {
            m.state = GMMemberKeep;
            m.record.staged = h.identity;
            m.record.mtime = h.mtime;
            m.record.gotMD5 = h.md5;
        }
    }
    return GMItemOutChecked;
}

- (GMItemOutcome)adopt:(GMJobItem *)it look:(BOOL)look
{
    NSString *exe = GMGalaxyRunning();
    if (exe) {
        _error = [NSString stringWithFormat:@"Galaxy is running (%@): close it first", exe];
        return GMItemOutGalaxy;
    }
    for (GMJobMember *m in it.members) {
        GMRecord *r = m.record;
        if (!m.adopt) continue;
        m.adopt = NO;
        r.adopted = NO;
        NSString *fin = [NSString stringWithFormat:@"%@/%@", [self tempOf:it], r.file];
        NSString *dl = [fin stringByAppendingString:@".download"], *st = [fin stringByAppendingString:@".state"];
        GMEntry *efin = GMStat([self abs:fin]), *edl = GMStat([self abs:dl]), *est = GMStat([self abs:st]);
        if (!edl && !efin) {
            m.note = @"nothing of Galaxy's: fetched by GOGManager";
            continue;
        }
        GMChecksum *xml = [self xmlOf:r];
        BOOL hasXML = xml.valid && xml.size == r.bytes;
        if (_cancel.stopped) {
            _error = @"stopped";
            return GMItemOutFailed;
        }
        if (!edl) {
            // Galaxy finished it, in !Temp
            GMHashed *h = [self hashFile:[self abs:fin] checksum:hasXML ? xml : nil stopAtFirstBad:NO];
            NSString *want = hasXML ? xml.md5 : r.md5;
            if (!h.ok) {
                _error = [@"could not read Galaxy's finished " stringByAppendingString:r.file];
                return GMItemOutBlocked;
            }
            if (h.bad || !want.length || !GMEqualFold(h.md5, want) || h.size != r.bytes) {
                _error = [r.file stringByAppendingString:@", finished by Galaxy, doesn't match GOG's checksum"];
                return GMItemOutBlocked;
            }
            r.staged = h.identity;
            r.part = GMNoID();
            r.gotMD5 = h.md5;
            r.adopted = YES;
            m.state = GMMemberStaged;
            m.note = @"finished by Galaxy: matches GOG's checksum";
            continue;
        }
        if (edl.isDirectory || edl.isLink || est.isDirectory || est.isLink) {
            _error = [r.file stringByAppendingString:@": Galaxy's partial is not a plain file"];
            return GMItemOutBlocked;
        }
        if (edl.size != r.bytes) {
            _error = [r.file stringByAppendingString:@".download, Galaxy's partial, is not this file's size"];
            return GMItemOutBlocked;
        }
        int32_t n = (int32_t)((r.bytes + GMChunkSize - 1) / GMChunkSize);
        if (!est) {
            // Galaxy writes one at once: it may be making it now
            _error = [r.file stringByAppendingString:@".download, Galaxy's partial, has no .state: left to Galaxy"];
            return GMItemOutBlocked;
        }
        BOOL plain = NO;
        NSData *text = [NSData dataWithContentsOfFile:[self abs:st]];
        NSData *states = text.length <= 5 + 6 * (NSUInteger)n + 1 ? GMStateDecode(text, &plain) : nil;
        if (!states || !plain || states.length != (NSUInteger)n) {
            _error = [r.file stringByAppendingString:@".state, Galaxy's, has a shape GOGManager doesn't know"];
            return GMItemOutBlocked;
        }
        const uint8_t *s = states.bytes;
        int32_t done = 0, started = 0, matched = 0;
        int64_t kept = 0;
        NSFileHandle *fd = hasXML ? [NSFileHandle fileHandleForReadingAtPath:[self abs:dl]] : nil;
        for (int32_t k = 0; k < n; k++) {
            done += s[k] == GMChunkDone;
            started += s[k] == GMChunkStarted;
            if (!fd || s[k] == GMChunkTodo) continue;
            @autoreleasepool {
                int64_t len = MIN(GMChunkSize, r.bytes - k * GMChunkSize);
                NSData *d = nil;
                @try {
                    [fd seekToFileOffset:(unsigned long long)(k * GMChunkSize)];
                    d = [fd readDataOfLength:(NSUInteger)len];
                } @catch (NSException *x) {
                }
                BOOL eq = d.length == (NSUInteger)len && GMEqualFold([GMMD5 hexOfData:d], xml.chunks[k].md5);
                matched += eq;
                kept += eq ? len : 0;
            }
        }
        [fd closeFile];
        r.part = GMFileIDOf([self abs:dl]);
        r.statefile = GMFileIDOf([self abs:st]);
        r.staged = GMNoID();
        r.adopted = YES;
        m.state = GMMemberTodo;
        m.kept = kept;
        NSMutableString *note = [NSMutableString stringWithFormat:@"Galaxy's partial: %d of %d chunks done", done, n];
        if (started) [note appendFormat:@", %d in progress", started];
        if (!hasXML) {
            [note appendString:@"; no checksums to check them by, so all are fetched"];
        } else if (done + started) {
            [note appendFormat:@"; %d of %d match GOG's checksums", matched, done + started];
        }
        [note appendFormat:@"; %d chunk%@ to fetch", n - matched, n - matched == 1 ? @"" : @"s"];
        m.note = note;
    }
    // Galaxy started meanwhile: nothing is taken, not even records
    exe = GMGalaxyRunning();
    if (exe) {
        _error = [NSString stringWithFormat:@"Galaxy is running (%@): close it first", exe];
        return GMItemOutGalaxy;
    }
    for (GMJobMember *m in it.members) {
        if (!look && m.record.adopted && _saveRecord && !_saveRecord(m.record)) {
            _error = @"could not record Galaxy's partial";
            return GMItemOutFailed;
        }
    }
    return GMItemOutAdopted;
}

// Finalize

- (NSMutableDictionary *)step:(GMStepOp)op from:(NSString *)from to:(NSString *)to id:(GMFileID)id_ member:(NSInteger)member
{
    NSMutableDictionary *s = [@{ @"op": GMStepNames[op], @"from": from, @"member": @(member) } mutableCopy];
    if (to) s[@"to"] = to;
    if (id_.ok) s[@"id"] = GMFileIDString(id_);
    return s;
}

/* Every step decided from what is in the folder now; nil and error set
   if it can't be. */
- (NSMutableDictionary *)planOf:(GMJobItem *)it removeFolders:(BOOL)rmdirs
{
    NSString *folder = it.folder, *temp = [self tempOf:it];
    NSMutableArray *steps = [NSMutableArray array];
    NSMutableArray *later = [NSMutableArray array];  // ARCHIVE then PLACE pairs
    NSMutableArray *same = [NSMutableArray array];   // in place and identical: linked if archiving
    int64_t newest = 0;
    BOOL archive = NO;

    for (NSUInteger i = 0; i < it.members.count; i++) {
        GMJobMember *m = it.members[i];
        if (m.state != GMMemberStaged) continue;
        NSString *from = [NSString stringWithFormat:@"%@/%@", temp, m.record.file];
        NSString *to = [NSString stringWithFormat:@"%@/%@", folder, m.record.file];
        GMFileID at = [self idOf:to];
        if (!GMSameFileID([self idOf:from], m.record.staged)) {
            _error = [m.record.file stringByAppendingString:@" in !Temp was changed by another program"];
            return nil;
        }
        if (!at.ok) {
            [steps addObject:[self step:GMStepPlace from:from to:to id:m.record.staged member:i]];
            continue;
        }
        GMHashed *h = [self hashFile:[self abs:to] checksum:nil stopAtFirstBad:NO];
        if (!h.ok) {
            _error = [@"could not read " stringByAppendingString:m.record.file];
            return nil;
        }
        if (GMSameFileID(h.identity, at) && GMEqualFold(h.md5, m.record.gotMD5) && h.size == m.record.bytes) {
            if (!m.record.adopted) [steps addObject:[self step:GMStepDrop from:from to:nil id:m.record.staged member:i]];  // Galaxy's is left
            NSMutableDictionary *s = [self step:GMStepLink from:to to:nil id:at member:i];
            s[@"mtime"] = @(h.mtime);
            [same addObject:s];
        } else {
            archive = YES;
            newest = MAX(newest, h.mtime);
            [later addObject:[self step:GMStepArchive from:to to:nil id:at member:i]];
            [later addObject:[self step:GMStepPlace from:from to:to id:m.record.staged member:i]];
        }
    }

    NSString *olddate = nil;
    if (archive) {
        // One date for the old set: its newest local file's
        for (GMJobMember *m in it.members) {
            if (m.state == GMMemberKeep) newest = MAX(newest, m.record.mtime);
        }
        for (NSDictionary *s in same) newest = MAX(newest, [s[@"mtime"] longLongValue]);
        NSDate *when = [NSDate dateWithTimeIntervalSince1970:newest / 1000.0];
        GMMillis local = newest + (GMMillis)[[NSTimeZone localTimeZone] secondsFromGMTForDate:when] * 1000;
        NSString *date = GMISODate(local), *old = [folder stringByAppendingString:@"/old"], *dir = nil;
        for (int n = 1;; n++) {
            NSString *name = n > 1 ? [NSString stringWithFormat:@"%@-%d", date, n] : date;
            dir = [NSString stringWithFormat:@"%@/%@", old, name];
            if (![self idOf:dir].ok) {
                olddate = name;
                break;
            }
            if (n == 99) {
                _error = @"too many old folders for one date";
                return nil;
            }
        }
        if (![self idOf:old].ok) [steps addObject:[self step:GMStepMkdir from:old to:nil id:GMNoID() member:-1]];
        [steps addObject:[self step:GMStepMkdir from:dir to:nil id:GMNoID() member:-1]];
        for (NSMutableDictionary *s in later) {
            if ([s[@"op"] isEqual:GMStepNames[GMStepArchive]]) s[@"to"] = [NSString stringWithFormat:@"%@/%@", dir, [s[@"from"] lastPathComponent]];
            [steps addObject:s];
        }
        // Parts verified identical complete the old set, as links
        for (NSUInteger i = 0; i < it.members.count; i++) {
            GMJobMember *m = it.members[i];
            if (m.state != GMMemberKeep) continue;
            NSString *from = [NSString stringWithFormat:@"%@/%@", folder, m.record.file];
            GMEntry *e = GMStat([self abs:from]);
            if (!GMSameFileID([self idOf:from], m.record.staged) || !GMSameMTime(e.mtime, m.record.mtime) || e.size != m.record.bytes) {
                _error = [m.record.file stringByAppendingString:@" changed since it was checked"];
                return nil;
            }
            [steps addObject:[self step:GMStepLink from:from to:[NSString stringWithFormat:@"%@/%@", dir, m.record.file] id:m.record.staged member:i]];
        }
        // So are parts in place that a fetch proved identical
        for (NSMutableDictionary *s in same) {
            s[@"to"] = [NSString stringWithFormat:@"%@/%@", dir, [s[@"from"] lastPathComponent]];
            [s removeObjectForKey:@"mtime"];
            [steps addObject:s];
        }
    }
    if (rmdirs) {
        // Only what this item's fetches made, innermost first
        NSMutableArray *made = [NSMutableArray array];
        NSMutableDictionary *ids = [NSMutableDictionary dictionary];
        for (GMJobMember *m in it.members) {
            for (NSUInteger k = 0; k < m.record.dirs.count; k++) {
                NSString *d = m.record.dirs[k];
                if ([made containsObject:d] || [d isEqual:folder]) continue;
                [made addObject:d];
                ids[d] = k < m.record.dirIDs.count ? m.record.dirIDs[k] : @"";
            }
        }
        GMSortStable(made, ^NSComparisonResult(NSString *a, NSString *b) {
            return a.length > b.length ? NSOrderedAscending : a.length < b.length ? NSOrderedDescending : NSOrderedSame;
        });
        for (NSString *d in made) [steps addObject:[self step:GMStepRmdir from:d to:nil id:GMFileIDFromString(ids[d]) member:-1]];
    }
    NSMutableDictionary *plan = [@{ @"item": @(it.itemID), @"steps": steps } mutableCopy];
    if (olddate) plan[@"olddate"] = olddate;
    return plan;
}

typedef NS_ENUM(NSInteger, GMRun) { GMRunOK, GMRunBlocked, GMRunFailed };

/* One step, or the finding that it already ran. */
- (GMRun)run:(NSDictionary *)s
{
    NSUInteger op = [@[ @"mkdir", @"place", @"drop", @"archive", @"link", @"rmdir" ] indexOfObject:s[@"op"]];
    NSString *from = s[@"from"], *to = s[@"to"];
    GMFileID id_ = GMFileIDFromString(s[@"id"]);
    switch (op) {
    case GMStepMkdir:
        if (GMStat([self abs:from]).isDirectory) return GMRunOK;
        return [_fs mkdir:from] ? GMRunOK : GMRunFailed;
    case GMStepRmdir: {
        GMFileID d = [self idOf:from];
        if (!d.ok || (id_.ok && !GMSameFileID(d, id_)) || [[NSFileManager defaultManager] contentsOfDirectoryAtPath:[self abs:from] error:NULL].count) {
            return GMRunOK;  // gone, someone else's anew, or in use: left alone
        }
        [_fs rememberCreated:from];
        [_fs rmdir:from];
        return GMRunOK;
    }
    case GMStepDrop: {
        GMFileID at = [self idOf:from];
        if (!at.ok) return GMRunOK;
        if (!GMSameFileID(at, id_)) break;
        return [_fs drop:from want:id_] ? GMRunOK : GMRunFailed;
    }
    case GMStepPlace:
    case GMStepArchive:
    case GMStepLink: {
        GMFileID at = [self idOf:to], src = [self idOf:from];
        if (GMSameFileID(at, id_)) return GMRunOK;  // already there
        if (at.ok) {
            _error = [to stringByAppendingString:@" is in the way"];
            return GMRunBlocked;
        }
        if (!GMSameFileID(src, id_)) break;
        BOOL ok = op == GMStepPlace ? [_fs place:from to:to want:id_] : op == GMStepArchive ? [_fs archive:from to:to want:id_] : [_fs link:from to:to want:id_];
        return ok ? GMRunOK : GMRunFailed;
    }
    }
    _error = [from stringByAppendingString:@" was changed by another program"];
    return GMRunBlocked;
}

/* GOG still offers each member as recorded? Changed ones are marked;
   NO if it couldn't be asked, *net set when that was the network's (or
   GOG's asking to wait): the item is held and tried again, not failed. */
- (BOOL)recheck:(GMJobItem *)it changed:(NSInteger *)changed net:(BOOL *)net
{
    for (GMJobMember *m in it.members) {
        if (m.state != GMMemberStaged && m.state != GMMemberKeep) continue;
        GMCDN *c = [_gog cdn:m.record.url filename:m.record.file cancel:_cancel];
        if (!c.ok) {
            _error = c.error;
            *net = c.fail == GMFailRetry || c.fail == GMFailHold || c.fail == GMFailStop;
            return NO;
        }
        NSString *md5 = m.state == GMMemberStaged ? m.record.gotMD5 : m.record.md5;
        BOOL diff = c.checksum ? !GMEqualFold(c.checksum.md5, md5) || c.checksum.size != m.record.bytes : c.total != m.record.bytes;
        if (diff) {
            m.changed = YES;
            m.record.bytes = c.checksum ? c.checksum.size : c.total;
            m.record.md5 = c.checksum ? GMFold(c.checksum.md5) : nil;
            (*changed)++;
        }
    }
    return YES;
}

- (GMItemOutcome)finalize:(GMJobItem *)it removeFolders:(BOOL)rmdirs
{
    NSString *why = [self gate:it];
    if (why) {
        _error = why;
        return GMItemOutGalaxy;
    }
    // The saved plan, if any, is the commit point
    NSMutableDictionary *plan = nil;
    if (it.plan) {
        NSDictionary *p = [NSJSONSerialization JSONObjectWithData:[it.plan dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
        if ([p isKindOfClass:[NSDictionary class]] && [p[@"item"] longLongValue] == it.itemID) {
            plan = [p mutableCopy];
            NSMutableArray *steps = [NSMutableArray array];
            for (NSDictionary *s in p[@"steps"]) [steps addObject:[s mutableCopy]];
            plan[@"steps"] = steps;
        }
    }
    if (!plan) {
        NSInteger changed = 0;
        BOOL net = NO;
        if (![self recheck:it changed:&changed net:&net]) return net ? GMItemOutHeld : GMItemOutFailed;
        if (changed) {
            _error = @"GOG changed files of this set since they were fetched";
            return GMItemOutRecheck;
        }
        plan = [self planOf:it removeFolders:rmdirs];
        if (!plan) return GMItemOutBlocked;
        if (![self save:plan item:it]) {
            _error = @"could not save the plan";
            return GMItemOutFailed;
        }
        it.planned = YES;
    }
    for (NSMutableDictionary *s in plan[@"steps"]) {
        if ([s[@"done"] boolValue]) continue;
        why = [self gate:it];
        if (why) {
            _error = why;
            return GMItemOutGalaxy;
        }
        GMRun r = [self run:s];
        if (r == GMRunBlocked) return GMItemOutBlocked;
        if (r == GMRunFailed) {
            _error = [NSString stringWithFormat:@"%@: %@", s[@"op"], _fs.why ?: @"a step failed"];
            return GMItemOutFailed;
        }
        s[@"done"] = @YES;
        [self save:plan item:it];
    }
    // Everything needed is in place: the verify records of what came
    NSMutableArray *verified = [NSMutableArray array];
    for (GMJobMember *m in it.members) {
        if (m.state != GMMemberStaged) continue;
        m.state = GMMemberPlaced;
        NSString *rel = [NSString stringWithFormat:@"%@/%@", it.folder, m.record.file];
        GMEntry *e = GMStat([self abs:rel]);
        [verified addObject:@{ @"path": rel, @"size": @(e.size), @"mtime": @(e.mtime), @"md5": m.record.gotMD5 ?: @"", @"file": m.record.url }];
    }
    _verified = verified;
    return GMItemOutDone;
}

- (BOOL)save:(NSDictionary *)plan item:(GMJobItem *)it
{
    NSData *d = [NSJSONSerialization dataWithJSONObject:plan options:0 error:NULL];
    NSString *text = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    it.plan = text;
    return !_savePlan || _savePlan(text);
}

- (GMItemOutcome)reconcile:(GMJobItem *)it
{
    NSString *why = [self gate:it];
    if (why) {
        _error = why;
        return GMItemOutGalaxy;
    }
    if (it.planned || it.plan) {
        it.planned = YES;  // the plan finishes what it began
        return GMItemOutReconciled;
    }
    NSString *dir = [self tempOf:it];
    for (GMJobMember *m in it.members) {
        GMRecord *r = m.record;
        if (m.state == GMMemberKeep || m.state == GMMemberPlaced) continue;
        NSString *ptemp = r.partName ? [NSString stringWithFormat:@"%@/%@", dir, r.partName] : nil;
        NSString *stemp = ptemp ? [[ptemp substringToIndex:ptemp.length - 1] stringByAppendingString:@"s"] : nil;
        NSString *dl = [NSString stringWithFormat:@"%@/%@.download", dir, r.file];
        NSString *st = [NSString stringWithFormat:@"%@/%@.state", dir, r.file];
        NSString *staged = [NSString stringWithFormat:@"%@/%@", dir, r.file];
        GMFileID atpart = ptemp ? [self idOf:ptemp] : GMNoID(), atstmp = stemp ? [self idOf:stemp] : GMNoID();
        GMFileID atdl = [self idOf:dl], atst = [self idOf:st], atfin = [self idOf:staged];
        // Galaxy never makes a .gogmanager- name: the name proves it
        if (!r.part.ok && atpart.ok) r.part = atpart;
        if (!r.statefile.ok && atstmp.ok) r.statefile = atstmp;
        BOOL hasPart = GMSameFileID(atpart, r.part) || GMSameFileID(atdl, r.part);
        BOOL hasState = GMSameFileID(atstmp, r.statefile) || GMSameFileID(atst, r.statefile);
        BOOL hasStaged = r.staged.ok && GMSameFileID(atfin, r.staged);
        if (!hasStaged && !hasPart && r.part.ok && GMSameFileID(atfin, r.part)) {
            // Staged, but the record of it was lost: it was checked
            // before it was staged, so only its MD5 is missing
            GMChecksum *xml = _checksumOf ? _checksumOf(r.md5) : nil;
            GMHashed *h = [self hashFile:[self abs:staged] checksum:xml.valid ? xml : nil stopAtFirstBad:NO];
            if (!h.ok) {
                // Not hashed to the end (held by another program, a read
                // error, a stop): nothing of this member changes, and the
                // reconcile runs again later, else the file would be
                // forgotten, fetched again, and its own staged copy block it
                _error = [NSString stringWithFormat:@"%@: %@", r.file, h.error ?: @"could not be read"];
                return GMItemOutHeld;
            }
            if (!h.bad && (!r.md5.length || GMEqualFold(h.md5, r.md5))) {
                r.staged = r.part;
                r.gotMD5 = h.md5;
                hasStaged = YES;
            } else if (h.ok && !r.adopted) {
                [_fs drop:staged want:r.part];
            }
        }
        // Finished by another program and placed whole: Galaxy resumes
        // others' partials in place and moves them into the game folder
        BOOL placed = NO;
        if (!hasStaged && !hasPart && (r.part.ok || r.staged.ok)) {
            NSString *fin = [NSString stringWithFormat:@"%@/%@", it.folder, r.file];
            GMEntry *e = GMStat([self abs:fin]);
            GMFileID atfn = [self idOf:fin];
            placed = e && !e.isDirectory && !e.isLink && e.size == r.bytes && (GMSameFileID(atfn, r.part) || GMSameFileID(atfn, r.staged));
        }
        if (placed || hasStaged) {
            if (hasState) [_fs remove:GMSameFileID(atst, r.statefile) ? st : stemp want:r.statefile];
            r.statefile = GMNoID();
        }
        if (placed) {
            r.part = r.staged = GMNoID();
            r.chunkMD5s = nil;
            m.state = GMMemberTodo;
            m.check = YES;
            m.note = @"finished by another program: checking it";
        } else if (hasStaged) {
            m.state = GMMemberStaged;
        } else {
            r.staged = GMNoID();
            if (!hasPart) r.part = GMNoID();
            if (!hasState) r.statefile = GMNoID();
            if (m.state == GMMemberStaged || m.state == GMMemberDownloaded) m.state = hasPart ? GMMemberDownloaded : GMMemberTodo;
        }
        if (_saveRecord) _saveRecord(r);
    }
    return GMItemOutReconciled;
}

@end
