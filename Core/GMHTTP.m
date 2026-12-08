// This is free and unencumbered software released into the public domain.

#import "GMHTTP.h"
#import "GMBase.h"

@implementation GMCancel {
    NSMutableArray<NSURLSessionTask *> *_tasks;
    BOOL _stopped;
}

- (instancetype)init
{
    if ((self = [super init])) _tasks = [NSMutableArray array];
    return self;
}

- (BOOL)stopped
{
    @synchronized(self) {
        return _stopped;
    }
}

- (void)stop
{
    NSArray *tasks;
    @synchronized(self) {
        _stopped = YES;
        tasks = [_tasks copy];
    }
    for (NSURLSessionTask *t in tasks) [t cancel];
}

/* NO if already stopped: the task is not started. */
- (BOOL)watch:(NSURLSessionTask *)task
{
    @synchronized(self) {
        if (_stopped) return NO;
        [_tasks addObject:task];
        return YES;
    }
}

- (void)forget:(NSURLSessionTask *)task
{
    @synchronized(self) {
        [_tasks removeObjectIdenticalTo:task];
    }
}

@end

@implementation GMHTTPResponse

- (instancetype)init
{
    if ((self = [super init])) {
        _headers = @{};
        _body = [NSData data];
    }
    return self;
}

- (NSString *)header:(NSString *)name
{
    for (NSString *key in _headers) {
        if (GMEqualFold(key, name)) return _headers[key];
    }
    return nil;
}

@end

/* One request's state, kept by the session's delegate by task. */
@interface GMHTTPCall : NSObject
@property (nonatomic, strong) GMHTTPResponse *response;
@property (nonatomic, copy, nullable) GMHTTPSink sink;
@property (nonatomic, strong, nullable) NSMutableData *collected;
@property (nonatomic) NSUInteger maxBytes;
@property (nonatomic) BOOL sinkStopped;
@property (nonatomic, strong) NSCondition *done;
@property (nonatomic) BOOL finished;
@property (nonatomic, strong) NSURL *original;  // as asked, before any fake GOG
@end

@implementation GMHTTPCall
@end

@interface GMHTTPDelegate : NSObject <NSURLSessionDataDelegate>
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, GMHTTPCall *> *calls;
@end

@implementation GMHTTPDelegate

- (GMHTTPCall *)callOf:(NSURLSessionTask *)task
{
    @synchronized(self) {
        return _calls[@(task.taskIdentifier)];
    }
}

/* An address of the fake GOG's, as GOG's own. */
static NSString *GMUnrouted(NSString *url)
{
    NSString *base = [GMHTTP fakeBase];
    if (base && [url hasPrefix:[base stringByAppendingString:@"/"]]) return [@"https://" stringByAppendingString:[url substringFromIndex:base.length + 1]];
    return url;
}

static void GMTakeHead(GMHTTPCall *call, NSHTTPURLResponse *http, NSURL *requestURL)
{
    call.response.status = http.statusCode;
    NSMutableDictionary *headers = [NSMutableDictionary dictionary];
    NSDictionary *fields = http.allHeaderFields;
    for (id key in fields) headers[[key description]] = [fields[key] description];
    call.response.headers = headers;
    NSString *location = call.response.location ?: [call.response header:@"Location"];
    if (location.length) call.response.location = GMUnrouted([NSURL URLWithString:location relativeToURL:requestURL].absoluteString ?: location);
}

- (void)URLSession:(NSURLSession *)session
                          task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response
                    newRequest:(NSURLRequest *)request
             completionHandler:(void (^)(NSURLRequest *))completionHandler
{
    /* Never followed: the caller decides where to go, and with which
       headers (the token goes only to GOG's API hosts). */
    GMHTTPCall *call = [self callOf:task];
    call.response.location = GMUnrouted(request.URL.absoluteString);
    GMTakeHead(call, response, task.originalRequest.URL);
    completionHandler(nil);
}

- (void)URLSession:(NSURLSession *)session
              dataTask:(NSURLSessionDataTask *)task
    didReceiveResponse:(NSURLResponse *)response
     completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler
{
    GMHTTPCall *call = [self callOf:task];
    if ([response isKindOfClass:[NSHTTPURLResponse class]]) GMTakeHead(call, (NSHTTPURLResponse *)response, task.originalRequest.URL);
    completionHandler(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data
{
    GMHTTPCall *call = [self callOf:task];
    if (call.sinkStopped) return;
    if (call.sink) {
        if (!call.sink(call.response, data)) {
            call.sinkStopped = YES;
            [task cancel];
        }
        return;
    }
    if (call.collected.length + data.length > call.maxBytes) {
        call.response.tooLarge = YES;
        call.sinkStopped = YES;
        [task cancel];
        return;
    }
    [call.collected appendData:data];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error
{
    GMHTTPCall *call = [self callOf:task];
    GMHTTPResponse *r = call.response;
    if (call.collected) r.body = call.collected;
    if (r.tooLarge) {
        r.kind = GMHTTPIO;
        r.error = @"response too large";
    } else if (call.sinkStopped) {
        r.kind = GMHTTPCancelled;
        r.error = @"stopped";
    } else if (error && !(r.location && error.code == NSURLErrorCancelled && r.status / 100 == 3)) {
        NSInteger c = error.code;
        r.kind = c == NSURLErrorCancelled ? GMHTTPCancelled
               : c == NSURLErrorServerCertificateUntrusted || c == NSURLErrorServerCertificateHasBadDate ||
                         c == NSURLErrorServerCertificateHasUnknownRoot || c == NSURLErrorServerCertificateNotYetValid ||
                         c == NSURLErrorSecureConnectionFailed
                   ? GMHTTPTrust
               : c == NSURLErrorTimedOut || c == NSURLErrorCannotConnectToHost || c == NSURLErrorCannotFindHost ||
                         c == NSURLErrorNetworkConnectionLost || c == NSURLErrorNotConnectedToInternet || c == NSURLErrorDNSLookupFailed
                   ? GMHTTPConnect
               : c == NSURLErrorBadURL || c == NSURLErrorUnsupportedURL ? GMHTTPInvalid
                                                                       : GMHTTPIO;
        r.error = r.kind == GMHTTPCancelled ? @"stopped" : error.localizedDescription ?: @"request failed";
    }
    [call.done lock];
    call.finished = YES;
    [call.done signal];
    [call.done unlock];
}

@end

@implementation GMHTTP

static NSString *GMFakeBase;
static BOOL GMFakeRead;
static NSURLSession *GMSession;
static GMHTTPDelegate *GMDelegate;

+ (void)setFakeBase:(NSString *)base
{
    @synchronized(self) {
        GMFakeBase = [base copy];
        GMFakeRead = YES;
    }
}

+ (NSString *)fakeBase
{
    @synchronized(self) {
        if (!GMFakeRead) {
            NSString *env = [NSProcessInfo processInfo].environment[@"GM_FAKE_GOG"];
            GMFakeBase = env.length ? env : nil;
            GMFakeRead = YES;
        }
        return GMFakeBase;
    }
}

/* The request as sent: to the fake GOG, when there is one. */
+ (NSURLRequest *)routed:(NSURLRequest *)request
{
    NSString *base = [self fakeBase];
    NSString *url = request.URL.absoluteString;
    if (!base || ![url hasPrefix:@"https://"]) return request;
    NSMutableURLRequest *r = [request mutableCopy];
    r.URL = [NSURL URLWithString:[NSString stringWithFormat:@"%@/%@", base, [url substringFromIndex:8]]];
    return r;
}

+ (NSURLSession *)session
{
    @synchronized(self) {
        if (!GMSession) {
            if (!GMDelegate) {
                GMDelegate = [[GMHTTPDelegate alloc] init];
                GMDelegate.calls = [NSMutableDictionary dictionary];
            }
            NSURLSessionConfiguration *c = [NSURLSessionConfiguration ephemeralSessionConfiguration];
            c.URLCache = nil;
            c.HTTPCookieStorage = nil;
            c.HTTPShouldSetCookies = NO;
            c.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
            c.timeoutIntervalForRequest = 60;
            c.HTTPMaximumConnectionsPerHost = 16;
            NSOperationQueue *queue = [[NSOperationQueue alloc] init];
            queue.maxConcurrentOperationCount = 1;
            GMSession = [NSURLSession sessionWithConfiguration:c delegate:GMDelegate delegateQueue:queue];
        }
        return GMSession;
    }
}

+ (GMHTTPResponse *)run:(NSURLRequest *)request call:(GMHTTPCall *)call cancel:(GMCancel *)cancel
{
    return [self run:request call:call plain:NO cancel:cancel];
}

+ (GMHTTPResponse *)run:(NSURLRequest *)request call:(GMHTTPCall *)call plain:(BOOL)plain cancel:(GMCancel *)cancel
{
    call.response = [[GMHTTPResponse alloc] init];
    call.done = [[NSCondition alloc] init];
    if (![request.URL.scheme isEqual:@"https"] && !(plain && [request.URL.scheme isEqual:@"http"])) {
        call.response.kind = GMHTTPInvalid;
        call.response.error = @"only https";
        return call.response;
    }
    call.original = request.URL;
    NSURLSessionDataTask *task = [[self session] dataTaskWithRequest:plain ? request : [self routed:request]];
    @synchronized(GMDelegate) {
        GMDelegate.calls[@(task.taskIdentifier)] = call;
    }
    if (cancel && ![cancel watch:task]) {
        @synchronized(GMDelegate) {
            [GMDelegate.calls removeObjectForKey:@(task.taskIdentifier)];
        }
        call.response.kind = GMHTTPCancelled;
        call.response.error = @"stopped";
        return call.response;
    }
    [task resume];
    [call.done lock];
    while (!call.finished) [call.done wait];
    [call.done unlock];
    [cancel forget:task];
    @synchronized(GMDelegate) {
        [GMDelegate.calls removeObjectForKey:@(task.taskIdentifier)];
    }
    return call.response;
}

+ (GMHTTPResponse *)request:(NSURLRequest *)request maxBytes:(NSUInteger)maxBytes cancel:(GMCancel *)cancel
{
    GMHTTPCall *call = [[GMHTTPCall alloc] init];
    call.collected = [NSMutableData data];
    call.maxBytes = maxBytes;
    return [self run:request call:call cancel:cancel];
}

+ (GMHTTPResponse *)request:(NSURLRequest *)request sink:(GMHTTPSink)sink cancel:(GMCancel *)cancel
{
    GMHTTPCall *call = [[GMHTTPCall alloc] init];
    call.sink = sink;
    return [self run:request call:call cancel:cancel];
}

+ (GMHTTPResponse *)requestOfServer:(NSURLRequest *)request sink:(GMHTTPSink)sink cancel:(GMCancel *)cancel
{
    GMHTTPCall *call = [[GMHTTPCall alloc] init];
    call.sink = sink;
    return [self run:request call:call plain:YES cancel:cancel];
}

+ (NSMutableURLRequest *)requestFor:(NSString *)url method:(NSString *)method
{
    NSURL *u = [NSURL URLWithString:url];
    if (!u) return nil;
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:u];
    r.HTTPMethod = method;
    [r setValue:@"GOGManager" forHTTPHeaderField:@"User-Agent"];
    return r;
}

+ (GMHTTPResponse *)invalid:(NSString *)why
{
    GMHTTPResponse *r = [[GMHTTPResponse alloc] init];
    r.kind = GMHTTPInvalid;
    r.error = why;
    return r;
}

+ (GMHTTPResponse *)get:(NSString *)url headers:(NSDictionary *)headers maxBytes:(NSUInteger)maxBytes cancel:(GMCancel *)cancel
{
    NSMutableURLRequest *r = [self requestFor:url method:@"GET"];
    if (!r) return [self invalid:@"not a URL"];
    for (NSString *key in headers) [r setValue:headers[key] forHTTPHeaderField:key];
    return [self request:r maxBytes:maxBytes cancel:cancel];
}

+ (GMHTTPResponse *)head:(NSString *)url cancel:(GMCancel *)cancel
{
    NSMutableURLRequest *r = [self requestFor:url method:@"HEAD"];
    if (!r) return [self invalid:@"not a URL"];
    // Raw: the size of the file, not of a compressed answer
    [r setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    return [self request:r maxBytes:1 << 16 cancel:cancel];
}

@end
