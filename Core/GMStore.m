// This is free and unencumbered software released into the public domain.

#import "GMStore.h"
#import "GMBase.h"

@implementation GMStore {
    NSHashTable<NSManagedObjectContext *> *_contexts;
}

+ (NSURL *)defaultModelURL
{
    // Beside the executable (a build, Linux, Windows); the app's resources
    // for the tools in GOGManager.app/Contents/Helpers (codesign takes
    // nothing but code there); the main bundle's
    NSString *dir = [NSBundle mainBundle].executablePath.stringByDeletingLastPathComponent;
    for (NSString *at in @[ dir, [dir.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"Resources"] ]) {
        NSString *model = [at stringByAppendingPathComponent:@"GOGManager.momd"];
        if ([[NSFileManager defaultManager] fileExistsAtPath:model]) return [NSURL fileURLWithPath:model];
    }
    return [[NSBundle mainBundle] URLForResource:@"GOGManager" withExtension:@"momd"];
}

+ (instancetype)storeAtURL:(NSURL *)url model:(NSURL *)modelURL error:(NSError **)error
{
    return [self storeAtURL:url model:modelURL type:NSSQLiteStoreType options:nil error:error];
}

+ (instancetype)storeAtURL:(NSURL *)url model:(NSURL *)modelURL type:(NSString *)type options:(NSDictionary *)extra error:(NSError **)error
{
    NSManagedObjectModel *model = modelURL ? [[NSManagedObjectModel alloc] initWithContentsOfURL:modelURL] : nil;
    if (!model.entities.count) {
        if (error) *error = GMError(1, @"no model at %@", modelURL.path ?: @"(none)");
        return nil;
    }
    GMStore *s = [[self alloc] init];
    s->_model = model;
    s->_coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    NSMutableDictionary *options = [@{ NSMigratePersistentStoresAutomaticallyOption: @YES,
                                       NSInferMappingModelAutomaticallyOption: @YES } mutableCopy];
    [options addEntriesFromDictionary:extra ?: @{}];
    if (url.isFileURL) {
        [[NSFileManager defaultManager] createDirectoryAtPath:url.path.stringByDeletingLastPathComponent
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:NULL];
    }
    NSError *e = nil;
    if (![s->_coordinator addPersistentStoreWithType:type configuration:nil URL:url options:options error:&e]) {
        if (error) *error = GMError(2, @"the store at %@ does not open: %@", url.path ?: url.absoluteString, e.localizedDescription);
        return nil;
    }
    return s;
}

+ (instancetype)storeWithCoordinator:(NSPersistentStoreCoordinator *)coordinator
{
    GMStore *s = [[self alloc] init];
    s->_coordinator = coordinator;
    s->_model = coordinator.managedObjectModel;
    return s;
}

- (NSManagedObjectContext *)newContext
{
    NSManagedObjectContext *c = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
    c.persistentStoreCoordinator = _coordinator;
    c.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy;
    @synchronized(self) {
        if (!_contexts) {
            _contexts = [NSHashTable weakObjectsHashTable];
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(saved:) name:NSManagedObjectContextDidSaveNotification object:nil];
        }
        [_contexts addObject:c];
    }
    return c;
}

/* What one of the coordinator's contexts saved, merged into the others. */
- (void)saved:(NSNotification *)note
{
    NSManagedObjectContext *saver = note.object;
    if (saver.persistentStoreCoordinator != _coordinator) return;
    NSArray *contexts;
    @synchronized(self) {
        contexts = _contexts.allObjects;
    }
    for (NSManagedObjectContext *c in contexts) {
        if (c == saver) continue;
        [c performBlock:^{
            [c mergeChangesFromContextDidSaveNotification:note];
        }];
    }
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end
