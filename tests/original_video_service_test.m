#import <Foundation/Foundation.h>
#import "DKOriginalVideoInternal.h"
#include <stdatomic.h>
#include <stdio.h>

// Link the production service/parser/types. Only network transport and AVAsset
// probing are substituted, so dedup, cancellation, expiry and decisions are real.
static _Atomic int apiCount, probeCount, activeAPIs, maximumAPIs;
static NSInteger mockStatus = 200;
static double thirdFPS = 60;
static BOOL nativeProbeFails;
static BOOL wifiOnly, unmetered = YES;
static NSString *lastPublicLink;
static NSString *const awemeID = @"7533111941145840931";
static NSString *const mediaID = @"v0d00fg10000d25f7v7og65itv0df6ng";
static NSUInteger checks;

BOOL DKVideoQualityWifiOnlyEnabled(void) { return wifiOnly; }
BOOL DKVideoQualityIsUnmeteredWiFi(void) { return unmetered; }

static void check(BOOL condition, NSString *message) {
    checks++;
    if (!condition) @throw [NSException exceptionWithName:@"ServiceRegression" reason:message userInfo:nil];
}
static void spin(double seconds) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (end.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
}
static void until(BOOL (^predicate)(void), NSString *message) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:4];
    while (!predicate() && end.timeIntervalSinceNow > 0) spin(0.01);
    check(predicate(), message);
}
static DKVideoQualityProfile *profile(BOOL native) {
    DKVideoQualityProfile *p = [DKVideoQualityProfile new];
    p.width = native ? 1920 : 3840; p.height = native ? 1080 : 2160;
    p.fps = native ? 60 : thirdFPS; p.bitrate = native ? 5000000 : 8000000;
    p.codec = 1; p.codecName = @"hvc1"; p.hdr = 0; p.duration = 10;
    p.bytes = native ? 7000000 : 11000000; p.hasVideo = 1; p.hasAudio = 1; p.measured = YES;
    return p;
}
static DKOriginalVideoCandidate *nativeCandidate(void) {
    DKOriginalVideoCandidate *c = [DKOriginalVideoCandidate new];
    c.urls = @[@"https://v11-weba.douyinvod.com/video/tos/native?signature=DO_NOT_LOG"];
    c.videoID = mediaID; c.profile = profile(YES); c.profile.measured = NO;
    return c;
}
DKOriginalVideoRequest *DKOriginalFetchPublicLinkWithQuality(NSString *shareURL, NSString *quality, void (^completion)(NSData *, NSInteger, NSString *)) {
    (void)quality;
    DKOriginalVideoRequest *token = [DKOriginalVideoRequest new];
    atomic_fetch_add(&apiCount, 1);
    int active = atomic_fetch_add(&activeAPIs, 1) + 1;
    int maximum = atomic_load(&maximumAPIs);
    while (active > maximum && !atomic_compare_exchange_weak(&maximumAPIs, &maximum, active)) {}
    @synchronized ([DKOriginalVideoService class]) { lastPublicLink = [shareURL copy]; }
    NSInteger status = mockStatus;
    BOOL useSecondFixture = [shareURL hasSuffix:@"7712752008243072291"];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.06 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        atomic_fetch_sub(&activeAPIs, 1);
        if (token.isCancelled) return;
        NSString *fixturePath = useSecondFixture
            ? @"tests/fixtures/original-interface-second-success.sanitized.json"
            : @"tests/fixtures/original-interface-success.sanitized.json";
        NSData *body = [NSData dataWithContentsOfFile:fixturePath];
        completion(body, status, nil);
    });
    return token;
}
DKOriginalVideoRequest *DKOriginalFetchPublicLink(NSString *shareURL, void (^completion)(NSData *, NSInteger, NSString *)) {
    return DKOriginalFetchPublicLinkWithQuality(shareURL, @"origin", completion);
}
DKOriginalVideoRequest *DKOriginalProbeURL(NSURL *URL, BOOL fullFile, void (^completion)(DKVideoQualityProfile *, NSString *)) {
    (void)fullFile;
    DKOriginalVideoRequest *token = [DKOriginalVideoRequest new];
    atomic_fetch_add(&probeCount, 1);
    BOOL native = [URL.path containsString:@"native"];
    DKVideoQualityProfile *p = profile(native);
    BOOL fail = native && nativeProbeFails;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.04 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        if (!token.isCancelled) completion(fail ? nil : p, fail ? @"native_probe_test_failure" : nil);
    });
    return token;
}
static DKOriginalVideoRequest *resolve(DKOriginalVideoService *service, NSString *identifier, NSArray *native,
                                     void (^completion)(DKOriginalVideoResult *)) {
    NSString *link = [NSString stringWithFormat:@"https://www.iesdouyin.com/share/video/%@/?device_id=PRIVATE&token=PRIVATE", identifier];
    return [service resolveAwemeID:identifier shareURL:link nativeCandidates:native purpose:@"download_test" completion:completion];
}

static void testDedupAndCache(void) {
    DKOriginalVideoService *service = [DKOriginalVideoService new];
    __block NSInteger completed = 0;
    int start = atomic_load(&apiCount), probes = atomic_load(&probeCount);
    NSMutableArray *tokens = [NSMutableArray array];
    for (NSInteger i = 0; i < 30; ++i) {
        DKOriginalVideoRequest *request = resolve(service, awemeID, @[nativeCandidate()], ^(DKOriginalVideoResult *result) {
            check(NSThread.isMainThread, @"consumer completion is on main");
            check(result.candidate.profile.measured, @"actual measured third-party chosen");
            check(result.nativeBaseline.profile.measured, @"native also measured"); completed++;
        });
        [tokens addObject:request];
    }
    for (NSInteger i = 0; i < 20; ++i) [tokens[i] cancel];
    until(^BOOL{ return completed == 10; }, @"cancelled observers suppressed, remaining observers complete");
    check(atomic_load(&apiCount) - start == 1, @"30 consumers coalesce into one API request");
    check(atomic_load(&probeCount) - probes == 2, @"direct origin candidate probe plus one shared native probe");
    check([lastPublicLink isEqualToString:[@"https://www.douyin.com/video/" stringByAppendingString:awemeID]], @"only sanitized public URL reaches HTTP transport");
    __block BOOL cached = NO;
    resolve(service, awemeID, @[nativeCandidate()], ^(DKOriginalVideoResult *result) { cached = result.cacheHit && result.candidate != nil; });
    until(^BOOL{ return cached; }, @"positive cache reuses measured candidates with fresh native decision");
    check(atomic_load(&apiCount) - start == 1, @"cache hit makes no API call");
    DKOriginalVideoCandidate *copy = [service cachedCandidateForAwemeID:awemeID]; copy.profile.width = 1;
    check([service cachedCandidateForAwemeID:awemeID].profile.width == 3840, @"cache snapshots cannot be mutated by a consumer");
    [service invalidateAwemeID:awemeID];
    __block BOOL refreshed = NO;
    resolve(service, awemeID, @[nativeCandidate()], ^(DKOriginalVideoResult *result) { refreshed = !result.cacheHit && result.candidate != nil; });
    until(^BOOL{ return refreshed; }, @"failed link invalidation causes new resolution");
    check(atomic_load(&apiCount) - start == 2, @"invalidation removes stale URL");
}
static void testFailuresAndFloors(void) {
    mockStatus = 502;
    DKOriginalVideoService *service = [DKOriginalVideoService new];
    int start = atomic_load(&apiCount); __block BOOL failed = NO;
    resolve(service, awemeID, @[nativeCandidate()], ^(DKOriginalVideoResult *r) { failed = !r.candidate && [r.reason isEqualToString:@"interface_http_502"]; });
    until(^BOOL{ return failed; }, @"HTTP502 falls back to native without successful-original claim");
    __block BOOL cachedFailure = NO;
    resolve(service, awemeID, @[nativeCandidate()], ^(DKOriginalVideoResult *r) { cachedFailure = r.cacheHit && !r.candidate; });
    until(^BOOL{ return cachedFailure; }, @"negative cache prevents outage request storms");
    check(atomic_load(&apiCount) - start == 1, @"one API call during negative cache");
    mockStatus = 200; thirdFPS = 30;
    service = [DKOriginalVideoService new]; __block BOOL fps = NO;
    resolve(service, awemeID, @[nativeCandidate()], ^(DKOriginalVideoResult *r) { fps = !r.candidate && [r.reason isEqualToString:@"fps_regression"]; });
    until(^BOOL{ return fps; }, @"4K30 cannot replace native1080p60"); thirdFPS = 60;
    nativeProbeFails = YES;
    service = [DKOriginalVideoService new]; __block BOOL unknown = NO;
    resolve(service, awemeID, @[nativeCandidate()], ^(DKOriginalVideoResult *r) { unknown = !r.candidate && [r.reason isEqualToString:@"native_probe_test_failure"]; });
    until(^BOOL{ return unknown; }, @"unknown native evidence preserves native"); nativeProbeFails = NO;
    service = [DKOriginalVideoService new]; __block BOOL identity = NO;
    DKOriginalVideoCandidate *wrong = nativeCandidate(); wrong.videoID = @"v0200fg10000OTHER123456";
    resolve(service, awemeID, @[wrong], ^(DKOriginalVideoResult *r) { identity = !r.candidate && [r.reason isEqualToString:@"media_identity_mismatch"]; });
    until(^BOOL{ return identity; }, @"response for another media URI cannot contaminate this work");
    service = [DKOriginalVideoService new]; __block BOOL declared = NO;
    DKOriginalVideoCandidate *higher = nativeCandidate(); higher.profile.width = 7680; higher.profile.height = 4320; higher.profile.codec = 2; higher.separateTracks = YES;
    resolve(service, awemeID, @[higher, nativeCandidate()], ^(DKOriginalVideoResult *r) { declared = !r.candidate && [r.reason isEqualToString:@"resolution_regression"]; });
    until(^BOOL{ return declared; }, @"higher separate-track native declaration remains a floor while a complete baseline is probed");
    service = [DKOriginalVideoService new]; __block BOOL unknownSeparate = NO;
    higher.profile.width = 0; higher.profile.height = 0;
    resolve(service, awemeID, @[higher, nativeCandidate()], ^(DKOriginalVideoResult *r) {
        unknownSeparate = !r.candidate && [r.reason isEqualToString:@"native_separate_track_metadata_incomplete"];
    });
    until(^BOOL{ return unknownSeparate; }, @"unknown separate-track quality cannot be filled from a lower complete baseline");
}
static void testCancellationAndPolicy(void) {
    DKOriginalVideoService *service = [DKOriginalVideoService new]; __block NSInteger callbacks = 0;
    DKOriginalVideoRequest *old = resolve(service, awemeID, @[nativeCandidate()], ^(DKOriginalVideoResult *r) { (void)r; callbacks++; });
    spin(0.01); [old cancel];
    __block BOOL next = NO;
    resolve(service, @"7712752008243072291", @[nativeCandidate()], ^(DKOriginalVideoResult *r) {
        next = r.candidate != nil && [r.candidate.videoID isEqualToString:mediaID];
    });
    until(^BOOL{ return next; }, @"direct zjcdn URL without video_id binds native media URI after verified track probe");
    spin(0.15); check(callbacks == 0, @"late old-work response is suppressed");
    wifiOnly = YES; unmetered = NO; int start = atomic_load(&apiCount); __block BOOL gated = NO;
    resolve(service, awemeID, @[nativeCandidate()], ^(DKOriginalVideoResult *r) { gated = !r.candidate && [r.reason isEqualToString:@"wifi_only_policy"]; });
    until(^BOOL{ return gated; }, @"Wi-Fi-only preserves native on metered path");
    check(atomic_load(&apiCount) == start, @"Wi-Fi-only does not send a public link on cellular");
    wifiOnly = NO; unmetered = YES;
    DKVideoQualityLog(@"privacy_test", awemeID, @{@"url": @"https://cdn.example/private?signature=DO_NOT_LOG", @"token": @"DO_NOT_LOG",
        @"error": @"failed https://cdn.example/private?signature=DO_NOT_LOG", @"actual": profile(YES).diagnosticFields, @"invalid_metric": @(NAN)});
    NSString *log = DKVideoQualityDiagnostics();
    check(![log containsString:@"DO_NOT_LOG"] && ![log containsString:@"device_id=PRIVATE"], @"logs redact credentials and signed URLs recursively");
    check([log containsString:@"unknown_nonfinite"] && ![log isEqualToString:@"[]"], @"nonfinite metadata cannot corrupt the diagnostic export");
}
int main(void) {
    @autoreleasepool {
        @try {
            testDedupAndCache(); testFailuresAndFloors(); testCancellationAndPolicy();
            check(atomic_load(&maximumAPIs) <= 2, @"resolver bounds concurrent API requests");
            printf("PASS: %lu resolver concurrency, cache, cancellation, comparison, fallback and privacy checks\n", (unsigned long)checks);
        } @catch (NSException *exception) { fprintf(stderr, "FAIL: %s\n", exception.reason.UTF8String); return 1; }
    }
    return 0;
}
