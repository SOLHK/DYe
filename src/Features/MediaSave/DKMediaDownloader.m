#import "DKMediaDownloader.h"
#import "DKMediaFormat.h"
#import "DKMediaSaveDiagnostics.h"
#import "DKOriginalVideoService.h"
#import "DKVideoQualityRuntime.h"

@interface DKMediaDownloader ()
@property (nonatomic, strong) NSURL *directory;
@property (nonatomic, strong) NSURLSession *session;
@property (atomic, strong) NSURLSessionTask *task;
@property (atomic, assign) BOOL cancelled;
@property (nonatomic, strong) dispatch_queue_t queue;
@end

@implementation DKMediaDownloader

- (instancetype)initWithDirectory:(NSURL *)directory {
    if ((self = [super init])) {
        _directory = directory;
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        config.timeoutIntervalForRequest = 30;
        config.timeoutIntervalForResource = 300;
        config.HTTPMaximumConnectionsPerHost = 4;
        config.HTTPShouldSetCookies = NO;
        config.HTTPCookieStorage = nil;
        config.URLCredentialStorage = nil;
        config.URLCache = nil;
        _session = [NSURLSession sessionWithConfiguration:config];
        _queue = dispatch_queue_create("com.dykiller.mediasave.download", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (double)fraction {
    NSURLSessionTask *task = self.task;
    if (!task || task.countOfBytesExpectedToReceive <= 0) return 0;
    return MIN(1.0, (double)task.countOfBytesReceived / (double)task.countOfBytesExpectedToReceive);
}

- (void)cancel {
    self.cancelled = YES;
    [self.task cancel];
    [self.session invalidateAndCancel];
}

- (void)fetch:(NSArray<DKMediaCandidate *> *)candidates accept:(NSString *)accept
     validate:(DKMediaValidator)validate completion:(DKMediaFetchCompletion)completion {
    [self fetch:candidates accept:accept validateCandidate:^(NSURL *file, DKMediaCandidate *candidate, void (^done)(NSString *)) {
        done(validate ? validate(file) : nil);
    } completion:completion];
}

- (void)fetch:(NSArray<DKMediaCandidate *> *)candidates accept:(NSString *)accept
 validateCandidate:(DKMediaCandidateValidator)validate completion:(DKMediaFetchCompletion)completion {
    // 下载与文件验证在串行队列衔接；AVAsset 的异步回调不阻塞主线程。
    self.task = nil;
    dispatch_async(self.queue, ^{
        [self attempt:candidates candidate:0 url:0 accept:accept validate:validate lastError:nil completion:completion];
    });
}

- (void)attempt:(NSArray<DKMediaCandidate *> *)candidates candidate:(NSUInteger)ci url:(NSUInteger)ui
         accept:(NSString *)accept validate:(DKMediaCandidateValidator)validate lastError:(NSString *)lastError
     completion:(DKMediaFetchCompletion)completion {
    if (self.cancelled) { completion(nil, nil, nil, @"已取消"); return; }
    if (ci >= candidates.count) { completion(nil, nil, nil, lastError ?: @"没有可用地址"); return; }
    DKMediaCandidate *candidate = candidates[ci];
    if (ui >= candidate.urls.count) {
        [self attempt:candidates candidate:ci + 1 url:0 accept:accept validate:validate lastError:lastError completion:completion];
        return;
    }
    NSString *urlString = candidate.urls[ui];
    NSURL *url = [NSURL URLWithString:urlString];
    void (^next)(NSString *) = ^(NSString *error) {
        [self attempt:candidates candidate:ci url:ui + 1 accept:accept validate:validate lastError:error completion:completion];
    };
    if (!url.host.length || url.user.length || url.password.length ||
        ![@[@"https", @"http"] containsObject:url.scheme.lowercaseString]) { next(@"地址无效"); return; }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPShouldHandleCookies = NO;
    if ([candidate.source isEqualToString:@"third_party"] && DKVideoQualityWifiOnlyEnabled()) {
        request.allowsCellularAccess = NO;
        request.allowsExpensiveNetworkAccess = NO;
        request.allowsConstrainedNetworkAccess = NO;
    }
    NSString *host = url.host.lowercaseString;
    if ([host isEqualToString:@"snssdk.com"] || [host hasSuffix:@".snssdk.com"] ||
        [host isEqualToString:@"douyin.com"] || [host hasSuffix:@".douyin.com"] ||
        [host isEqualToString:@"amemv.com"] || [host hasSuffix:@".amemv.com"]) {
        [request setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
       forHTTPHeaderField:@"User-Agent"];
    }
    if (accept.length) [request setValue:accept forHTTPHeaderField:@"Accept"];
    NSURL *destination = [self.directory URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    __weak typeof(self) weakSelf = self;
    NSURLSessionDownloadTask *task = [self.session downloadTaskWithRequest:request completionHandler:^(NSURL *location, NSURLResponse *response, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        NSString *failure = nil;
        if (self.cancelled) failure = @"已取消";
        // NSError 的 localizedDescription 可能包含带签名的完整 URL，不将其写入日志或 UI。
        else if (error) failure = [NSString stringWithFormat:@"下载网络错误 %ld", (long)error.code];
        else if (status < 200 || status >= 300) failure = [NSString stringWithFormat:@"HTTP %ld", (long)status];
        else if (!location || ![NSFileManager.defaultManager moveItemAtURL:location toURL:destination error:nil]) failure = @"无法写入临时文件";
        dispatch_async(self.queue, ^{
            if (self.cancelled) { [NSFileManager.defaultManager removeItemAtURL:destination error:nil]; completion(nil, nil, nil, @"已取消"); return; }
            NSString *reason = failure;
            NSURL *file = destination;
            if (!reason) {
                NSNumber *size = nil;
                [file getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
                // 文件头决定扩展名，不能依赖服务端名字或 Content-Type。
                NSString *extension = size.longLongValue > 0 ? DKMediaFileExtension(file) : nil;
                NSURL *named = extension ? [file URLByAppendingPathExtension:extension] : nil;
                if (named && [NSFileManager.defaultManager moveItemAtURL:file toURL:named error:nil]) file = named;
                if (size.longLongValue <= 0) reason = @"文件为空";
            }
            NSURL *validatedFile = file;
            __block BOOL consumed = NO;
            void (^validated)(NSString *) = ^(NSString *validationError) {
                dispatch_async(self.queue, ^{
                    if (consumed) return;
                    consumed = YES;
                    if (self.cancelled) {
                        [NSFileManager.defaultManager removeItemAtURL:validatedFile error:nil];
                        completion(nil, nil, nil, @"已取消");
                    } else if (validationError) {
                        [NSFileManager.defaultManager removeItemAtURL:validatedFile error:nil];
                        DKMediaSaveNote([NSString stringWithFormat:@"下载候选被拒绝 source=%@ fallback=true reason=%@", candidate.source, validationError]);
                        DKVideoQualityLog(@"download_candidate_rejected", candidate.awemeID,
                            @{@"source": candidate.source ?: @"native", @"http_status": @(status),
                              @"reason": validationError, @"fallback": @YES});
                        if ([candidate.source isEqualToString:@"third_party"] && candidate.awemeID.length &&
                            ![validationError isEqualToString:@"native_separate_track_metadata_incomplete"])
                            [[DKOriginalVideoService shared] invalidateAwemeID:candidate.awemeID];
                        next(validationError);
                    } else {
                        candidate.downloadFallbackReason = lastError;
                        completion(validatedFile, candidate, urlString, nil);
                    }
                });
            };
            if (reason) validated(reason);
            else if (validate) validate(file, candidate, validated);
            else validated(nil);
        });
    }];
    self.task = task;
    [task resume];
}

@end
