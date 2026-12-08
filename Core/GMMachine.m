// This is free and unencumbered software released into the public domain.

#import "GMMachine.h"
#import "GMInstalls.h"
#import "GMInstallPlan.h"

@implementation GMMachine

+ (GMMachine *)thisMachine
{
    static GMMachine *me;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        me = [self machineKeptIn:[NSURL fileURLWithPath:[[GMInstalls folder] stringByAppendingPathComponent:@"machine.json"]]];
    });
    return me;
}

+ (GMMachine *)machineKeptIn:(NSURL *)file
{
    GMMachine *m = [[self alloc] init];
    NSData *data = [NSData dataWithContentsOfURL:file];
    NSDictionary *kept = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    NSString *kid = [kept isKindOfClass:[NSDictionary class]] && [kept[@"id"] isKindOfClass:[NSString class]] ? kept[@"id"] : nil;
    if (!kid.length) {
        kid = [NSUUID UUID].UUIDString.lowercaseString;
        [[NSFileManager defaultManager] createDirectoryAtURL:[file URLByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:NULL];
        [[NSJSONSerialization dataWithJSONObject:@{ @"id": kid } options:0 error:NULL] writeToURL:file atomically:YES];
    }
    m->_machineID = [kid copy];
    NSString *host = [NSProcessInfo processInfo].hostName ?: @"";
    NSRange dot = [host rangeOfString:@"."];
    m->_name = dot.location != NSNotFound && dot.location > 0 ? [host substringToIndex:dot.location] : host;
    m->_os = GMThisOS();
    return m;
}

@end
