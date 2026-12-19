#import "DKOriginalVideoInternal.h"
#import "DKVideoQualityRuntime.h"

// Fixed-origin HTTPS endpoint: https://parse.lxin.us.ci/?url=<canonical>[&quality=<tier>]
// Ephemeral NSURLSession with zero cookies, zero credentials, zero redirect following, and 1 MiB response cap.
static NSString *const DKOriginalAPIScheme = @"https";
static NSString *const DKOriginalAPIHost = @"parse.lxin.us.ci";
static NSString *const DKOriginalAPIPath = @"/";
static const NSUInteger DKOriginalResponseLimit = 1024 * 1024;

// Strict bounded HTTP framing verifier; never follows redirects or accepts compressed bodies.
NSData *DKOriginalHTTPBody(NSData *wire, NSInteger *status, NSString **reason) {
    if (status) *status = 0;
    if (reason) *reason = nil;
    if (![wire isKindOfClass:NSData.class] || !wire.length || wire.length > DKOriginalResponseLimit) {
        if (reason) *reason = @"invalid_http_envelope"; return nil;
    }
    NSData *delimiter = [@"\r\n\r\n" dataUsingEncoding:NSASCIIStringEncoding];
    NSRange split = [wire rangeOfData:delimiter options:0 range:NSMakeRange(0, MIN(wire.length, 16384))];
    if (split.location == NSNotFound || wire.length > DKOriginalResponseLimit) { if (reason) *reason = @"invalid_http_envelope"; return nil; }
    NSString *header = [[NSString alloc] initWithData:[wire subdataWithRange:NSMakeRange(0, split.location)] encoding:NSASCIIStringEncoding];
    if (!header.length) { if (reason) *reason = @"invalid_http_header"; return nil; }
    NSArray<NSString *> *lines = [header componentsSeparatedByString:@"\r\n"];
    if ([lines.firstObject rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) {
        if (reason) *reason = @"invalid_http_status"; return nil;
    }
    NSArray *first = [lines.firstObject componentsSeparatedByString:@" "];
    if (first.count < 2 || ![@[@"HTTP/1.0", @"HTTP/1.1", @"HTTP/2"] containsObject:first[0]] || [first[1] length] != 3 ||
        [first[1] rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789"].invertedSet].location != NSNotFound) {
        if (reason) *reason = @"invalid_http_status"; return nil;
    }
    NSInteger code = [first[1] integerValue];
    if (code < 200 || code > 599) { if (reason) *reason = @"invalid_http_status"; return nil; }
    if (status) *status = code;
    NSMutableDictionary *headers = [NSMutableDictionary dictionary];
    for (NSString *line in [lines subarrayWithRange:NSMakeRange(1, lines.count - 1)]) {
        NSRange colon = [line rangeOfString:@":"];
        if (colon.location == NSNotFound) { if (reason) *reason = @"invalid_http_header"; return nil; }
        NSString *key = [[line substringToIndex:colon.location] lowercaseString];
        NSCharacterSet *nonToken = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789!#$%&'*+-.^_`|~"].invertedSet;
        if (!key.length || [key rangeOfCharacterFromSet:nonToken].location != NSNotFound) {
            if (reason) *reason = @"invalid_http_header"; return nil;
        }
        NSString *value = [[line substringFromIndex:colon.location + 1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        NSMutableCharacterSet *forbidden = [NSCharacterSet.controlCharacterSet mutableCopy];
        [forbidden removeCharactersInString:@"\t"];
        if ([value rangeOfCharacterFromSet:forbidden].location != NSNotFound) {
            if (reason) *reason = @"invalid_http_header"; return nil;
        }
        if (headers[key] && ([@[@"content-length", @"transfer-encoding", @"content-type", @"content-encoding", @"connection"] containsObject:key])) {
            if (reason) *reason = @"ambiguous_http_framing"; return nil;
        }
        headers[key] = value;
    }
    if (code >= 300 && code < 400) { if (reason) *reason = @"api_redirect_rejected"; return nil; }
    NSString *type = [[[headers[@"content-type"] lowercaseString] componentsSeparatedByString:@";"] firstObject];
    type = [type stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (![type isEqualToString:@"application/json"]) { if (reason) *reason = @"api_non_json"; return nil; }
    NSString *encoding = [headers[@"content-encoding"] lowercaseString];
    if (encoding.length && ![encoding isEqualToString:@"identity"]) { if (reason) *reason = @"unsupported_http_encoding"; return nil; }
    NSUInteger start = split.location + 4;
    NSData *body = [wire subdataWithRange:NSMakeRange(start, wire.length - start)];
    NSString *transfer = [headers[@"transfer-encoding"] lowercaseString];
    NSString *length = headers[@"content-length"];
    if (transfer != nil && length != nil) { if (reason) *reason = @"ambiguous_http_framing"; return nil; }
    if (transfer == nil) {
        if (length != nil) {
            NSCharacterSet *nonDigits = [NSCharacterSet characterSetWithCharactersInString:@"0123456789"].invertedSet;
            if (!length.length || length.length > 10 || [length rangeOfCharacterFromSet:nonDigits].location != NSNotFound ||
                length.longLongValue > (long long)DKOriginalResponseLimit || length.longLongValue != (long long)body.length) {
                if (reason) *reason = @"truncated_http_body"; return nil;
            }
        }
        return body;
    }
    if (![transfer isEqualToString:@"chunked"]) { if (reason) *reason = @"unsupported_http_framing"; return nil; }
    NSData *crlf = [@"\r\n" dataUsingEncoding:NSASCIIStringEncoding];
    NSMutableData *decoded = [NSMutableData data];
    NSUInteger offset = 0;
    while (offset < body.length) {
        NSRange line = [body rangeOfData:crlf options:0 range:NSMakeRange(offset, body.length - offset)];
        if (line.location == NSNotFound || line.location - offset > 64) break;
        NSString *sizeText = [[NSString alloc] initWithData:[body subdataWithRange:NSMakeRange(offset, line.location - offset)] encoding:NSASCIIStringEncoding];
        if (!sizeText.length || [sizeText rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"].invertedSet].location != NSNotFound) break;
        unsigned long long chunk = 0;
        NSScanner *scanner = [NSScanner scannerWithString:sizeText];
        if (![scanner scanHexLongLong:&chunk] || !scanner.isAtEnd || chunk > DKOriginalResponseLimit) break;
        offset = line.location + 2;
        if (chunk == 0) {
            if (offset + 2 == body.length && [[body subdataWithRange:NSMakeRange(offset, 2)] isEqualToData:crlf]) return decoded;
            break;
        }
        if (offset + chunk + 2 > body.length || decoded.length + chunk > DKOriginalResponseLimit) break;
        [decoded appendData:[body subdataWithRange:NSMakeRange(offset, (NSUInteger)chunk)]];
        offset += (NSUInteger)chunk;
        if (![[body subdataWithRange:NSMakeRange(offset, 2)] isEqualToData:crlf]) break;
        offset += 2;
    }
    if (reason) *reason = @"invalid_chunked_body";
    return nil;
}

NSString *DKOriginalBuildRequestURLString(NSString *shareURL, NSString *quality) {
    if (![shareURL isKindOfClass:NSString.class] || !shareURL.length) return nil;
    NSString *workID = [NSURL URLWithString:shareURL].lastPathComponent;
    NSString *canonical = DKOriginalCanonicalShareURL(shareURL, workID);
    if (!canonical || ![canonical isEqualToString:shareURL]) return nil;

    BOOL qualityValid = NO;
    NSString *normalizedQuality = DKOriginalNormalizeQualityParam(quality, &qualityValid);
    if (!qualityValid) return nil;

    NSCharacterSet *unreserved = [NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
    NSString *encodedShare = [canonical stringByAddingPercentEncodingWithAllowedCharacters:unreserved];
    if (!encodedShare.length) return nil;

    NSURLComponents *components = [NSURLComponents new];
    components.scheme = DKOriginalAPIScheme;
    components.host = DKOriginalAPIHost;
    components.path = DKOriginalAPIPath;
    if (normalizedQuality.length) {
        components.percentEncodedQuery = [NSString stringWithFormat:@"url=%@&quality=%@", encodedShare, normalizedQuality];
    } else {
        components.percentEncodedQuery = [NSString stringWithFormat:@"url=%@", encodedShare];
    }
    return components.URL.absoluteString;
}

@interface DKOriginalHTTPSClient : NSObject <NSURLSessionDataDelegate, NSURLSessionTaskDelegate>
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSURLSessionDataTask *task;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, strong) NSMutableData *buffer;
@property (nonatomic, strong) DKOriginalVideoRequest *token;
@property (nonatomic, copy) void (^completion)(NSData * _Nullable, NSInteger, NSString * _Nullable);
@property (nonatomic) NSInteger statusCode;
@property (nonatomic) long long expectedLength;
@property (nonatomic) BOOL finished;
@end

@implementation DKOriginalHTTPSClient

- (void)finishWithBody:(NSData *)body status:(NSInteger)status reason:(NSString *)reason {
    if (self.finished) return;
    self.finished = YES;
    [self.task cancel];
    [self.session invalidateAndCancel];
    [self.token setCancellationHandler:^{}];
    if (!self.token.isCancelled && self.completion) {
        self.completion(body, status, reason);
    }
    self.completion = nil;
    self.task = nil;
    self.session = nil;
}

- (void)URLSession:(NSURLSession *)session
          dataTask:(NSURLSessionDataTask *)dataTask
didReceiveResponse:(NSURLResponse *)response
 completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    (void)session;
    if (self.finished || dataTask != self.task || self.token.isCancelled) {
        completionHandler(NSURLSessionResponseCancel);
        return;
    }
    NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
    if (!http || ![http.URL.host.lowercaseString isEqualToString:DKOriginalAPIHost]
        || ![http.URL.scheme.lowercaseString isEqualToString:DKOriginalAPIScheme]) {
        completionHandler(NSURLSessionResponseCancel);
        [self finishWithBody:nil status:0 reason:@"invalid_http_status"];
        return;
    }
    NSInteger code = http.statusCode;
    if (code < 200 || code > 599) {
        completionHandler(NSURLSessionResponseCancel);
        [self finishWithBody:nil status:0 reason:@"invalid_http_status"];
        return;
    }
    if (code >= 300 && code < 400) {
        completionHandler(NSURLSessionResponseCancel);
        [self finishWithBody:nil status:code reason:@"api_redirect_rejected"];
        return;
    }
    NSString *rawType = nil;
    NSString *rawLength = nil;
    for (id key in http.allHeaderFields) {
        NSString *lowerKey = [key description].lowercaseString;
        if ([lowerKey isEqualToString:@"content-type"]) rawType = [http.allHeaderFields[key] description];
        else if ([lowerKey isEqualToString:@"content-length"]) rawLength = [http.allHeaderFields[key] description];
    }
    NSString *mime = [[[rawType lowercaseString] componentsSeparatedByString:@";"] firstObject];
    mime = [mime stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (![mime isEqualToString:@"application/json"]) {
        completionHandler(NSURLSessionResponseCancel);
        [self finishWithBody:nil status:code reason:@"api_non_json"];
        return;
    }
    self.expectedLength = -1;
    if (rawLength.length) {
        long long parsedLen = rawLength.longLongValue;
        if (parsedLen < 0 || parsedLen > (long long)DKOriginalResponseLimit) {
            completionHandler(NSURLSessionResponseCancel);
            [self finishWithBody:nil status:code reason:@"api_response_too_large"];
            return;
        }
        self.expectedLength = parsedLen;
    }
    self.statusCode = code;
    completionHandler(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask didReceiveData:(NSData *)data {
    (void)session;
    if (self.finished || dataTask != self.task || self.token.isCancelled) return;
    if (self.buffer.length + data.length > DKOriginalResponseLimit) {
        [self finishWithBody:nil status:self.statusCode reason:@"api_response_too_large"];
        return;
    }
    [self.buffer appendData:data];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)session;
    if (self.finished || task != self.task) return;
    if (error) {
        NSString *errReason = (error.code == NSURLErrorTimedOut) ? @"api_timeout" : @"api_network_error";
        [self finishWithBody:nil status:self.statusCode reason:errReason];
        return;
    }
    if (self.expectedLength >= 0 && (long long)self.buffer.length != self.expectedLength) {
        [self finishWithBody:nil status:self.statusCode reason:@"truncated_http_body"];
        return;
    }
    [self finishWithBody:[self.buffer copy] status:self.statusCode reason:nil];
}

- (void)URLSession:(NSURLSession *)session
              task:(NSURLSessionTask *)task
willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest * _Nullable))completionHandler {
    (void)session; (void)task; (void)request;
    completionHandler(nil);
    [self finishWithBody:nil status:response.statusCode reason:@"api_redirect_rejected"];
}

- (void)URLSession:(NSURLSession *)session
              task:(NSURLSessionTask *)task
didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
 completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential * _Nullable))completionHandler {
    (void)session; (void)task;
    if ([challenge.protectionSpace.authenticationMethod isEqualToString:NSURLAuthenticationMethodServerTrust]
        && [challenge.protectionSpace.host.lowercaseString isEqualToString:DKOriginalAPIHost]) {
        completionHandler(NSURLSessionAuthChallengePerformDefaultHandling, nil);
    } else {
        completionHandler(NSURLSessionAuthChallengeCancelAuthenticationChallenge, nil);
    }
}

@end

DKOriginalVideoRequest *DKOriginalFetchPublicLinkWithQuality(
    NSString *shareURL,
    NSString *quality,
    void (^completion)(NSData * _Nullable, NSInteger, NSString * _Nullable)
) {
    DKOriginalVideoRequest *token = [DKOriginalVideoRequest new];
    dispatch_queue_t queue = dispatch_queue_create("com.dye.original.https", DISPATCH_QUEUE_SERIAL);

    BOOL qualityValid = NO;
    (void)DKOriginalNormalizeQualityParam(quality, &qualityValid);
    if (!qualityValid) {
        dispatch_async(queue, ^{
            if (!token.isCancelled) completion(nil, 0, @"invalid_quality_parameter");
        });
        return token;
    }

    NSString *requestURLString = DKOriginalBuildRequestURLString(shareURL, quality);
    NSURL *targetURL = requestURLString.length ? [NSURL URLWithString:requestURLString] : nil;
    if (!targetURL || ![targetURL.host.lowercaseString isEqualToString:DKOriginalAPIHost]) {
        dispatch_async(queue, ^{
            if (!token.isCancelled) completion(nil, 0, @"invalid_public_share_url");
        });
        return token;
    }

    DKOriginalHTTPSClient *client = [DKOriginalHTTPSClient new];
    client.queue = queue;
    client.buffer = [NSMutableData data];
    client.token = token;
    client.completion = completion;
    client.expectedLength = -1;

    NSOperationQueue *delegateQueue = [NSOperationQueue new];
    delegateQueue.maxConcurrentOperationCount = 1;
    delegateQueue.underlyingQueue = queue;

    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.HTTPCookieStorage = nil;
    config.HTTPShouldSetCookies = NO;
    config.URLCredentialStorage = nil;
    config.URLCache = nil;
    config.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    config.timeoutIntervalForRequest = 12.0;
    config.timeoutIntervalForResource = 12.0;
    config.waitsForConnectivity = NO;
    if (DKVideoQualityWifiOnlyEnabled()) {
        config.allowsCellularAccess = NO;
        config.allowsExpensiveNetworkAccess = NO;
        config.allowsConstrainedNetworkAccess = NO;
    }

    client.session = [NSURLSession sessionWithConfiguration:config delegate:client delegateQueue:delegateQueue];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:targetURL
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:12.0];
    request.HTTPMethod = @"GET";
    request.HTTPShouldHandleCookies = NO;
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    [request setValue:@"DYe-OriginalResolver/2" forHTTPHeaderField:@"User-Agent"];
    client.task = [client.session dataTaskWithRequest:request];

    __weak DKOriginalHTTPSClient *weakClient = client;
    [token setCancellationHandler:^{
        DKOriginalHTTPSClient *strongClient = weakClient;
        if (!strongClient) return;
        dispatch_async(strongClient.queue, ^{
            [strongClient finishWithBody:nil status:0 reason:@"cancelled"];
        });
    }];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC), queue, ^{
        [client finishWithBody:nil status:client.statusCode reason:@"api_timeout"];
    });
    [client.task resume];
    return token;
}

DKOriginalVideoRequest *DKOriginalFetchPublicLink(
    NSString *shareURL,
    void (^completion)(NSData * _Nullable, NSInteger, NSString * _Nullable)
) {
    return DKOriginalFetchPublicLinkWithQuality(shareURL, @"origin", completion);
}
