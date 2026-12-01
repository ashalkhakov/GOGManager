// GMStore: the library's store, opened: Model/GOGManager.momd over a
// SQLite file (FreeCoreData's on GNUstep), migrated lightly as it opens,
// with contexts for the threads that use it.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <CoreData/CoreData.h>

NS_ASSUME_NONNULL_BEGIN

@interface GMStore : NSObject

// options: added to the store's (persistent history for the server).
+ (nullable instancetype)storeAtURL:(NSURL *)url model:(NSURL *)modelURL error:(NSError **)error;
+ (nullable instancetype)storeAtURL:(NSURL *)url
                              model:(NSURL *)modelURL
                               type:(NSString *)type
                            options:(nullable NSDictionary *)options
                              error:(NSError **)error;
// Over a coordinator opened elsewhere (the server's, ODataKit's model).
+ (instancetype)storeWithCoordinator:(NSPersistentStoreCoordinator *)coordinator;
// The model beside the executable (GOGManager.momd), or in the main
// bundle's resources.
+ (nullable NSURL *)defaultModelURL;

@property (nonatomic, readonly, strong) NSPersistentStoreCoordinator *coordinator;
@property (nonatomic, readonly, strong) NSManagedObjectModel *model;

// A context of its own queue, merging what others save.
- (NSManagedObjectContext *)newContext;

@end

NS_ASSUME_NONNULL_END
