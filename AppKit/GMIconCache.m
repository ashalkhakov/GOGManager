// This is free and unencumbered software released into the public domain.

#import "GMIconCache.h"
#import "GMGOG.h"
#import "GMHTTP.h"
#import "GMMD5.h"

enum {
    GMIconMax = 1 << 20,  // bytes of a PNG, at most
    GMIconsAtOnce = 4,
};

@implementation GMIconCache {
    NSString *_folder;
    NSMutableDictionary<NSString *, id> *_icons;  // by file name: the NSImage, or NSNull when it failed
    NSMutableSet<NSString *> *_pending;
    dispatch_queue_t _fetches[GMIconsAtOnce];  // serial, taken in turn: a few at once, no thread per icon
    NSUInteger _turn;
}

+ (NSString *)defaultFolder
{
    // The self-test's own (GNUstep finds the home folder whatever HOME says)
    NSString *mine = [NSProcessInfo processInfo].environment[@"GM_ICON_CACHE"];
    if (mine.length) return mine;
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject ?: NSTemporaryDirectory();
    return [[caches stringByAppendingPathComponent:@"GOGManager"] stringByAppendingPathComponent:@"Icons"];
}

- (instancetype)initWithFolder:(NSString *)folder
{
    if ((self = [super init])) {
        _folder = [folder copy];
        _icons = [NSMutableDictionary dictionary];
        _pending = [NSMutableSet set];
        for (NSUInteger i = 0; i < GMIconsAtOnce; i++) _fetches[i] = dispatch_queue_create("gogmanager.icons", DISPATCH_QUEUE_SERIAL);
        // Made once here: fetches making it at once race on GNUstep
        [[NSFileManager defaultManager] createDirectoryAtPath:_folder withIntermediateDirectories:YES attributes:nil error:NULL];
    }
    return self;
}

/* <id>-<the address's MD5, 12 digits>.png */
static NSString *GMIconName(int64_t gogID, NSString *url)
{
    NSString *md5 = [GMMD5 hexOfData:[url dataUsingEncoding:NSUTF8StringEncoding]];
    return [NSString stringWithFormat:@"%lld-%@.png", (long long)gogID, [md5 substringToIndex:12]];
}

- (NSImage *)iconOfGame:(int64_t)gogID url:(NSString *)url
{
    if (!GMIconURLAllowed(url)) return nil;
    NSString *name = GMIconName(gogID, url);
    id icon = _icons[name];
    if (icon) return [icon isKindOfClass:[NSImage class]] ? icon : nil;
    if ([_pending containsObject:name]) return nil;
    [_pending addObject:name];
    NSString *path = [_folder stringByAppendingPathComponent:name];
    __weak GMIconCache *weak = self;
    dispatch_async(_fetches[_turn++ % GMIconsAtOnce], ^{
        NSData *png = [NSData dataWithContentsOfFile:path];
        if (!GMIsPNG(png)) {
            png = nil;
            GMHTTPResponse *r = [GMHTTP get:url headers:nil maxBytes:GMIconMax cancel:nil];
            if (!r.error && r.status == 200 && !r.tooLarge && GMIsPNG(r.body)) {
                png = r.body;
                if (![png writeToFile:path atomically:YES]) {
                    // The folder removed since (a cache cleaner): made again
                    [[NSFileManager defaultManager] createDirectoryAtPath:[path stringByDeletingLastPathComponent] withIntermediateDirectories:YES
                                                               attributes:nil error:NULL];
                    [png writeToFile:path atomically:YES];  // else fetched again next time
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [weak took:png name:name game:gogID];
        });
    });
    return nil;
}

- (void)took:(NSData *)png name:(NSString *)name game:(int64_t)gogID
{
    [_pending removeObject:name];
    NSImage *image = png ? [[NSImage alloc] initWithData:png] : nil;
    _icons[name] = image ?: (id)[NSNull null];
    if (!image) return;
    _loadedCount++;
    if (_loaded) _loaded(gogID);
}

@end
