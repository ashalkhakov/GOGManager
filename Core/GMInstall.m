// This is free and unencumbered software released into the public domain.

#import "GMModel.h"
#import "GMInstalled.h"

@implementation GMInstall

+ (NSArray<NSString *> *)machineNamesHaving:(int64_t)gogID among:(NSArray<GMInstall *> *)installs except:(NSString *)machine
{
    NSMutableOrderedSet *names = [NSMutableOrderedSet orderedSet];
    for (GMInstall *i in installs)
        if (i.gogID == gogID && i.present && ![i.machine isEqual:machine]) [names addObject:i.machineName.length ? i.machineName : i.machine];
    return [names.array sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

+ (BOOL)replaceForMachine:(NSString *)machine name:(NSString *)name os:(NSString *)os records:(NSArray<NSDictionary *> *)records in:(NSManagedObjectContext *)context
{
    NSMutableArray<GMInstalled *> *installed = [NSMutableArray array];
    NSMutableArray<NSNumber *> *present = [NSMutableArray array];
    for (NSDictionary *r in records) {
        GMInstalled *in = [GMInstalled installedFromRecord:r];
        if (!in) return NO;
        [installed addObject:in];
        [present addObject:@(![r[@"present"] isKindOfClass:[NSNumber class]] || [r[@"present"] boolValue])];
    }
    NSFetchRequest *req = [NSFetchRequest fetchRequestWithEntityName:@"Install"];
    req.predicate = [NSPredicate predicateWithFormat:@"machine == %@", machine];
    for (GMInstall *old in [context executeFetchRequest:req error:NULL]) [context deleteObject:old];
    NSDate *now = [NSDate date];
    for (NSUInteger n = 0; n < installed.count; n++) {
        GMInstalled *in = installed[n];
        GMInstall *i = [NSEntityDescription insertNewObjectForEntityForName:@"Install" inManagedObjectContext:context];
        i.machine = machine;
        i.machineName = name;
        i.machineOS = os;
        i.gogID = in.gogID;
        i.baseID = in.baseID;
        i.name = in.name;
        i.path = in.path ?: @"";
        i.version = in.version;
        i.language = in.language;
        i.installedAt = in.date;
        i.origin = in.origin;
        i.present = present[n].boolValue;
        i.reportedAt = now;
    }
    return YES;
}

@end
