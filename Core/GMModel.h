// GMModel: the classes of Model/GOGManager.xcdatamodeld's entities, by
// hand, so that Apple's and GNUstep's builds share them. Regenerate with
// Scripts/model-classes.py after changing the model.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <CoreData/CoreData.h>

NS_ASSUME_NONNULL_BEGIN

@class GMGame, GMProduct, GMGameFile, GMFileSet, GMChecksumRecord, GMOwnedProduct, GMLibraryFolder, GMAlias, GMStrayFolder, GMOldFile, GMSettings, GMAccount, GMIgnore, GMQueueItem, GMDownload, GMActivity;

@interface GMGame : NSManagedObject
@property (nonatomic, copy, nullable) NSString *id;
@property (nonatomic) int64_t gogID;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *slug;
@property (nonatomic, copy, nullable) NSString *pagePath;
@property (nonatomic, copy, nullable) NSString *imageURL;
@property (nonatomic, copy, nullable) NSString *iconURL;
@property (nonatomic) BOOL hidden;
@property (nonatomic) int32_t position;
@property (nonatomic, strong, nullable) NSDate *listedAt;
@property (nonatomic, strong, nullable) NSDate *markSeenAt;
@property (nonatomic, strong, nullable) NSDate *markClearedAt;
@property (nonatomic, strong, nullable) NSDate *detailsFetchedAt;
@property (nonatomic, copy, nullable) NSString *detailsError;
@property (nonatomic, copy, nullable) NSString *folderName;
@property (nonatomic) BOOL folderAliased;
@property (nonatomic) BOOL folderGuessed;
@property (nonatomic) BOOL folderExists;
@property (nonatomic) BOOL complete;
@property (nonatomic) BOOL allNamed;
@property (nonatomic) int32_t wantedCount;
@property (nonatomic, copy, nullable) NSString *otherFolders;
@property (nonatomic) int16_t category;
@property (nonatomic) int16_t views;
@property (nonatomic) int64_t fetchBytes;
@property (nonatomic) int32_t updateSets;
@property (nonatomic) int64_t updateBytes;
@property (nonatomic) int32_t newSets;
@property (nonatomic) int64_t newBytes;
@property (nonatomic) int32_t oldCount;
@property (nonatomic) int32_t unresolvedCount;
@property (nonatomic, strong, nullable) NSDate *yoursAt;
@property (nonatomic, copy, nullable) NSString *gogVersion;
@property (nonatomic, copy, nullable) NSString *gogBuilt;
@property (nonatomic) BOOL ignored;
@property (nonatomic, strong) NSSet<GMProduct *> *products;
@property (nonatomic, strong) NSSet<GMFileSet *> *sets;
@property (nonatomic, strong) NSSet<GMOldFile *> *oldFiles;
@property (nonatomic, strong) NSSet<GMAlias *> *aliases;
@end

@interface GMProduct : NSManagedObject
@property (nonatomic, copy, nullable) NSString *id;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy, nullable) NSString *slug;
@property (nonatomic) BOOL isDLC;
@property (nonatomic) int32_t position;
@property (nonatomic, strong, nullable) GMGame *game;
@property (nonatomic, strong) NSSet<GMGameFile *> *files;
@end

@interface GMGameFile : NSManagedObject
@property (nonatomic, copy, nullable) NSString *id;
@property (nonatomic, copy) NSString *manualURL;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *os;
@property (nonatomic, copy) NSString *language;
@property (nonatomic, copy, nullable) NSString *version;
@property (nonatomic, copy, nullable) NSString *statedSize;
@property (nonatomic, copy, nullable) NSString *extraType;
@property (nonatomic) int16_t kind;
@property (nonatomic) int32_t position;
@property (nonatomic) int32_t part;
@property (nonatomic, strong, nullable) NSDate *resolvedAt;
@property (nonatomic, copy, nullable) NSString *resolvedVersion;
@property (nonatomic, copy, nullable) NSString *resolvedSize;
@property (nonatomic, copy, nullable) NSString *filename;
@property (nonatomic) int64_t bytes;
@property (nonatomic, copy, nullable) NSString *md5;
@property (nonatomic) int32_t chunkCount;
@property (nonatomic) BOOL nameOnly;
@property (nonatomic) BOOL gone;
@property (nonatomic, copy, nullable) NSString *resolveError;
@property (nonatomic, copy, nullable) NSString *built;
@property (nonatomic) int16_t localStatus;
@property (nonatomic) int64_t localSize;
@property (nonatomic, strong, nullable) NSDate *localModified;
@property (nonatomic, copy, nullable) NSString *localFolder;
@property (nonatomic) BOOL localSparse;
@property (nonatomic) BOOL localElsewhere;
@property (nonatomic) BOOL localListedElsewhere;
@property (nonatomic) BOOL partialIsDownload;
@property (nonatomic) BOOL partialHasState;
@property (nonatomic) BOOL partialValid;
@property (nonatomic) int32_t partialStarted;
@property (nonatomic) int64_t partialVolume;
@property (nonatomic) int64_t partialIndex;
@property (nonatomic) int32_t partialChunks;
@property (nonatomic) int32_t partialDone;
@property (nonatomic, copy, nullable) NSString *verifiedMD5;
@property (nonatomic, strong, nullable) NSDate *verifiedAt;
@property (nonatomic) int64_t verifiedSize;
@property (nonatomic, strong, nullable) NSDate *verifiedModified;
@property (nonatomic) BOOL wanted;
@property (nonatomic) int16_t category;
@property (nonatomic) BOOL ignored;
@property (nonatomic, strong, nullable) GMProduct *product;
@property (nonatomic, strong, nullable) GMFileSet *set;
@property (nonatomic, strong) NSSet<GMDownload *> *downloads;
@end

@interface GMFileSet : NSManagedObject
@property (nonatomic, copy, nullable) NSString *id;
@property (nonatomic, copy) NSString *key;
@property (nonatomic) int16_t kind;
@property (nonatomic, copy) NSString *os;
@property (nonatomic) BOOL note;
@property (nonatomic) int32_t position;
@property (nonatomic) int16_t category;
@property (nonatomic) BOOL ignored;
@property (nonatomic, strong, nullable) GMGame *game;
@property (nonatomic, strong) NSSet<GMGameFile *> *members;
@end

@interface GMChecksumRecord : NSManagedObject
@property (nonatomic, copy, nullable) NSString *id;
@property (nonatomic, copy) NSString *md5;
@property (nonatomic, copy) NSString *xml;
@end

@interface GMOwnedProduct : NSManagedObject
@property (nonatomic, copy, nullable) NSString *id;
@property (nonatomic) int64_t gogID;
@property (nonatomic) BOOL known;
@end

@interface GMLibraryFolder : NSManagedObject
@property (nonatomic, copy, nullable) NSString *id;
@property (nonatomic, copy) NSString *root;
@property (nonatomic) BOOL writable;
@property (nonatomic) int64_t rootVolume;
@property (nonatomic) int64_t rootIndex;
@property (nonatomic) BOOL limited;
@property (nonatomic, copy, nullable) NSString *allow;
@property (nonatomic) BOOL listed;
@property (nonatomic, strong, nullable) NSDate *scannedAt;
@property (nonatomic) int32_t countUpdates;
@property (nonatomic) int32_t countMissing;
@property (nonatomic) int32_t countDownloaded;
@property (nonatomic) int32_t countAll;
@property (nonatomic) int32_t countOld;
@property (nonatomic) BOOL named;
@property (nonatomic, strong) NSSet<GMAlias *> *aliases;
@property (nonatomic, strong) NSSet<GMStrayFolder *> *strays;
@end

@interface GMAlias : NSManagedObject
@property (nonatomic, copy, nullable) NSString *id;
@property (nonatomic, copy) NSString *folder;
@property (nonatomic, strong, nullable) GMGame *game;
@property (nonatomic, strong, nullable) GMLibraryFolder *library;
@end

@interface GMStrayFolder : NSManagedObject
@property (nonatomic, copy, nullable) NSString *id;
@property (nonatomic, copy) NSString *name;
@property (nonatomic) int64_t guessedGameID;
@property (nonatomic, strong, nullable) GMLibraryFolder *library;
@end

@interface GMOldFile : NSManagedObject
@property (nonatomic, copy, nullable) NSString *id;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy, nullable) NSString *folder;
@property (nonatomic, copy, nullable) NSString *sub;
@property (nonatomic) int64_t size;
@property (nonatomic, strong, nullable) NSDate *modified;
@property (nonatomic) BOOL sparse;
@property (nonatomic) int16_t place;
@property (nonatomic) int64_t listerID;
@property (nonatomic) BOOL sameSize;
@property (nonatomic) BOOL sizeKnown;
@property (nonatomic) int16_t verdict;
@property (nonatomic, strong, nullable) GMGame *game;
@end

@interface GMSettings : NSManagedObject
@property (nonatomic, copy, nullable) NSString *id;
@property (nonatomic) BOOL osWindows;
@property (nonatomic) BOOL osMac;
@property (nonatomic) BOOL osLinux;
@property (nonatomic, copy) NSString *languages;
@property (nonatomic) BOOL installers;
@property (nonatomic) BOOL dlc;
@property (nonatomic) BOOL patches;
@property (nonatomic) BOOL extras;
@property (nonatomic) BOOL mp3;
@property (nonatomic) BOOL flac;
@property (nonatomic) BOOL wav;
@property (nonatomic) BOOL ogg;
@property (nonatomic) BOOL showHidden;
@property (nonatomic) BOOL showIgnored;
@property (nonatomic) int16_t parallel;
@property (nonatomic) BOOL nameEveryFile;
@property (nonatomic) int32_t syncEvery;
@property (nonatomic) int64_t nextItemID;
@property (nonatomic, strong, nullable) NSDate *iconsFetchedAt;
@property (nonatomic, strong, nullable) NSDate *lastSyncAt;
@property (nonatomic) BOOL downloadAfterSync;
@end

@interface GMAccount : NSManagedObject
@property (nonatomic, copy, nullable) NSString *id;
@property (nonatomic, copy, nullable) NSString *userID;
@property (nonatomic) BOOL signedIn;
@property (nonatomic, strong, nullable) NSDate *expiresAt;
@property (nonatomic, copy, nullable) NSString *problem;
@end

@interface GMIgnore : NSManagedObject
@property (nonatomic, copy, nullable) NSString *id;
@property (nonatomic, copy) NSString *key;
@end

@interface GMQueueItem : NSManagedObject
@property (nonatomic, copy, nullable) NSString *id;
@property (nonatomic) int64_t itemID;
@property (nonatomic) int16_t state;
@property (nonatomic, copy, nullable) NSString *why;
@property (nonatomic) int64_t gameID;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *folder;
@property (nonatomic, copy) NSString *slug;
@property (nonatomic, copy) NSString *setKey;
@property (nonatomic, strong, nullable) NSDate *heldUntil;
@property (nonatomic, strong, nullable) NSDate *addedAt;
@property (nonatomic) BOOL paused;
@property (nonatomic) BOOL planned;
@property (nonatomic, copy, nullable) NSString *plan;
@property (nonatomic) BOOL removing;
@property (nonatomic, copy, nullable) NSString *shares;
@property (nonatomic) BOOL reconcile;
@property (nonatomic) BOOL swept;
@property (nonatomic) int16_t unheld;
@property (nonatomic) int64_t bytesDone;
@property (nonatomic) int64_t bytesTotal;
@property (nonatomic) int64_t rate;
@property (nonatomic, strong) NSSet<GMDownload *> *members;
@end

@interface GMDownload : NSManagedObject
@property (nonatomic, copy, nullable) NSString *id;
@property (nonatomic) int32_t member;
@property (nonatomic) int16_t state;
@property (nonatomic, copy) NSString *filename;
@property (nonatomic) BOOL check;
@property (nonatomic) BOOL adopt;
@property (nonatomic) BOOL changed;
@property (nonatomic) BOOL discard;
@property (nonatomic) BOOL netFailed;
@property (nonatomic, copy, nullable) NSString *note;
@property (nonatomic, copy) NSString *record;
@property (nonatomic) int64_t kept;
@property (nonatomic) int64_t bytesDone;
@property (nonatomic) int64_t bytesTotal;
@property (nonatomic) int64_t rate;
@property (nonatomic, strong, nullable) GMQueueItem *item;
@property (nonatomic, strong, nullable) GMGameFile *file;
@end

@interface GMActivity : NSManagedObject
@property (nonatomic, copy, nullable) NSString *id;
@property (nonatomic, copy) NSString *kind;
@property (nonatomic) int16_t state;
@property (nonatomic, copy, nullable) NSString *stage;
@property (nonatomic) int64_t done;
@property (nonatomic) int64_t total;
@property (nonatomic, copy) NSString *report;
@property (nonatomic, strong, nullable) NSDate *startedAt;
@property (nonatomic, strong, nullable) NSDate *finishedAt;
@end

NS_ASSUME_NONNULL_END
