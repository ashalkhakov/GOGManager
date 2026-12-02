// This is free and unencumbered software released into the public domain.

#import "GMModel.h"

@implementation GMGame
@dynamic id, gogID, title, slug, pagePath, imageURL, iconURL, hidden, position, listedAt, markSeenAt, markClearedAt, detailsFetchedAt, detailsError, folderName, folderAliased, folderGuessed, folderExists, complete, allNamed, wantedCount, otherFolders, category, views, fetchBytes, updateSets, updateBytes, newSets, newBytes, oldCount, unresolvedCount, yoursAt, gogVersion, gogBuilt, ignored, products, sets, oldFiles, aliases;
- (void)awakeFromInsert
{
    [super awakeFromInsert];
    if (!self.id) self.id = [NSUUID UUID].UUIDString.lowercaseString;  // its OData key
}
@end

@implementation GMProduct
@dynamic id, title, slug, isDLC, position, game, files;
- (void)awakeFromInsert
{
    [super awakeFromInsert];
    if (!self.id) self.id = [NSUUID UUID].UUIDString.lowercaseString;  // its OData key
}
@end

@implementation GMGameFile
@dynamic id, manualURL, name, os, language, version, statedSize, extraType, kind, position, part, resolvedAt, resolvedVersion, resolvedSize, filename, bytes, md5, chunkCount, nameOnly, gone, resolveError, built, localStatus, localSize, localModified, localFolder, localSparse, localElsewhere, localListedElsewhere, partialIsDownload, partialHasState, partialValid, partialStarted, partialVolume, partialIndex, partialChunks, partialDone, verifiedMD5, verifiedAt, verifiedSize, verifiedModified, wanted, category, ignored, product, set, downloads;
- (void)awakeFromInsert
{
    [super awakeFromInsert];
    if (!self.id) self.id = [NSUUID UUID].UUIDString.lowercaseString;  // its OData key
}
@end

@implementation GMFileSet
@dynamic id, key, kind, os, note, position, category, ignored, game, members;
- (void)awakeFromInsert
{
    [super awakeFromInsert];
    if (!self.id) self.id = [NSUUID UUID].UUIDString.lowercaseString;  // its OData key
}
@end

@implementation GMChecksumRecord
@dynamic id, md5, xml;
- (void)awakeFromInsert
{
    [super awakeFromInsert];
    if (!self.id) self.id = [NSUUID UUID].UUIDString.lowercaseString;  // its OData key
}
@end

@implementation GMOwnedProduct
@dynamic id, gogID, known;
- (void)awakeFromInsert
{
    [super awakeFromInsert];
    if (!self.id) self.id = [NSUUID UUID].UUIDString.lowercaseString;  // its OData key
}
@end

@implementation GMLibraryFolder
@dynamic id, root, writable, rootVolume, rootIndex, limited, allow, listed, scannedAt, countUpdates, countMissing, countDownloaded, countAll, countOld, named, aliases, strays;
- (void)awakeFromInsert
{
    [super awakeFromInsert];
    if (!self.id) self.id = [NSUUID UUID].UUIDString.lowercaseString;  // its OData key
}
@end

@implementation GMAlias
@dynamic id, folder, game, library;
- (void)awakeFromInsert
{
    [super awakeFromInsert];
    if (!self.id) self.id = [NSUUID UUID].UUIDString.lowercaseString;  // its OData key
}
@end

@implementation GMStrayFolder
@dynamic id, name, guessedGameID, library;
- (void)awakeFromInsert
{
    [super awakeFromInsert];
    if (!self.id) self.id = [NSUUID UUID].UUIDString.lowercaseString;  // its OData key
}
@end

@implementation GMOldFile
@dynamic id, name, folder, sub, size, modified, sparse, place, listerID, sameSize, sizeKnown, verdict, game;
- (void)awakeFromInsert
{
    [super awakeFromInsert];
    if (!self.id) self.id = [NSUUID UUID].UUIDString.lowercaseString;  // its OData key
}
@end

@implementation GMSettings
@dynamic id, osWindows, osMac, osLinux, languages, installers, dlc, patches, extras, mp3, flac, wav, ogg, showHidden, showIgnored, parallel, nameEveryFile, syncEvery, nextItemID, iconsFetchedAt, lastSyncAt, downloadAfterSync;
- (void)awakeFromInsert
{
    [super awakeFromInsert];
    if (!self.id) self.id = [NSUUID UUID].UUIDString.lowercaseString;  // its OData key
}
@end

@implementation GMAccount
@dynamic id, userID, signedIn, expiresAt, problem;
- (void)awakeFromInsert
{
    [super awakeFromInsert];
    if (!self.id) self.id = [NSUUID UUID].UUIDString.lowercaseString;  // its OData key
}
@end

@implementation GMIgnore
@dynamic id, key;
- (void)awakeFromInsert
{
    [super awakeFromInsert];
    if (!self.id) self.id = [NSUUID UUID].UUIDString.lowercaseString;  // its OData key
}
@end

@implementation GMQueueItem
@dynamic id, itemID, state, why, gameID, title, folder, slug, setKey, heldUntil, addedAt, paused, planned, plan, removing, shares, reconcile, swept, unheld, bytesDone, bytesTotal, rate, members;
- (void)awakeFromInsert
{
    [super awakeFromInsert];
    if (!self.id) self.id = [NSUUID UUID].UUIDString.lowercaseString;  // its OData key
}
@end

@implementation GMDownload
@dynamic id, member, state, filename, check, adopt, changed, discard, netFailed, note, record, kept, bytesDone, bytesTotal, rate, item, file;
- (void)awakeFromInsert
{
    [super awakeFromInsert];
    if (!self.id) self.id = [NSUUID UUID].UUIDString.lowercaseString;  // its OData key
}
@end

@implementation GMActivity
@dynamic id, kind, state, stage, done, total, report, startedAt, finishedAt;
- (void)awakeFromInsert
{
    [super awakeFromInsert];
    if (!self.id) self.id = [NSUUID UUID].UUIDString.lowercaseString;  // its OData key
}
@end
