#import <Foundation/Foundation.h>
#import "DKMediaSelect.h"
#import "DKMediaDownloader.h"
#import "DKMediaFormat.h"
#import "DKOriginalVideoService.h"

// The download orchestrator is tested with real localhost HTTP, while the format
// recognizer is isolated: these fixtures deliberately contain non-media text.
NSString *DKMediaFileExtension(NSURL *file) { (void)file; return @"bin"; }
static NSMutableArray<NSString *> *notes;
BOOL DKVideoQualityWifiOnlyEnabled(void) { return NO; }
// Invalidation is a boundary of this isolated downloader test; resolver generations
// and cache removal are exercised by the separate production-service tests.
@implementation DKOriginalVideoService
+ (instancetype)shared { static DKOriginalVideoService *service; static dispatch_once_t once; dispatch_once(&once, ^{ service = [self new]; }); return service; }
- (void)invalidateAwemeID:(NSString *)awemeID { (void)awemeID; }
- (DKOriginalVideoCandidate *)cachedCandidateForAwemeID:(NSString *)awemeID { (void)awemeID; return nil; }
- (DKOriginalVideoRequest *)resolveAwemeID:(NSString *)awemeID shareURL:(NSString *)shareURL
                        nativeCandidates:(NSArray<DKOriginalVideoCandidate *> *)nativeCandidates
                                 purpose:(NSString *)purpose completion:(void (^)(DKOriginalVideoResult *))completion {
    (void)awemeID; (void)shareURL; (void)nativeCandidates; (void)purpose; (void)completion;
    @throw [NSException exceptionWithName:@"UnexpectedResolverCall" reason:@"The downloader must receive resolved candidates" userInfo:nil];
}
@end
void DKMediaSaveNote(NSString *line) { @synchronized (notes) { [notes addObject:line ?: @""]; } }

static void Check(BOOL value, NSString *message) {
    if (!value) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); }
}
static NSDictionary *Addr(NSString *name, int w, int h, NSString *codec) {
    return @{@"urls": @[[NSString stringWithFormat:@"https://v.example.com/%@.mp4", name]],
             @"w": @(w), @"h": @(h), @"key": [NSString stringWithFormat:@"v1234567890123456_%@_%@", codec, name]};
}
static NSDictionary *Gear(NSString *name, int w, int h, int fps, long long bitrate, int codec) {
    return @{@"addr": Addr(name, w, h, codec == 0 ? @"h264" : (codec == 1 ? @"bytevc1" : @"bytevc2")),
             @"codec": @(codec), @"fps": @(fps), @"bitrate": @(bitrate), @"hdr": @0, @"gear": name};
}
static void SelectionTests(void) {
    NSDictionary *high = Gear(@"normal_2160_1", 3840, 2160, 60, 20000000, 1);
    NSDictionary *label = Gear(@"original_1080_0", 1920, 1080, 30, 4000000, 0);
    NSDictionary *medium = Gear(@"normal_1080_1", 1920, 1080, 60, 6000000, 1);
    NSDictionary *video = @{@"bitrates": @[label, medium, high], @"vid": @"v1234567890123456"};
    NSArray<DKMediaCandidate *> *original = DKSelectVideoCandidatesWithMode(video, DKDownloadVideoCodecOriginalDirect);
    Check(original.count == 3, @"original mode retains only issued native candidates until asynchronous resolution");
    Check(original.firstObject.qualityProfile.width == 3840, @"original label must not outrank actual 4K dimensions");
    Check(original[1].qualityProfile.fps == 60, @"60fps native outranks lower-fps same resolution");
    for (DKMediaCandidate *c in original) for (NSString *url in c.urls)
        Check(![url containsString:@"ratio=default"], @"must not synthesize old ratio=default original URL");
    Check(DKSelectVideoCandidatesWithMode(video, DKDownloadVideoCodecH264).firstObject.qualityProfile.codec == 0, @"explicit H264 retained");
    Check(DKSelectVideoCandidatesWithMode(video, DKDownloadVideoCodecH265).firstObject.qualityProfile.codec == 1, @"explicit H265 retained");

    NSDictionary *h264High = @{@"bitrates": @[label], @"h264": Addr(@"main2160", 3840, 2160, @"h264")};
    Check(DKSelectVideoCandidatesWithMode(h264High, DKDownloadVideoCodecOriginalDirect).firstObject.qualityProfile.width == 3840,
          @"generic native h264 URL participates in highest-quality comparison");

    [NSUserDefaults.standardUserDefaults setInteger:DKDownloadVideoCodecOriginalDirect forKey:@"DYKillerMediaSaveVideoCodec"];
    NSDictionary *unsupportedHigh = @{@"bitrates": @[label, Gear(@"normal_2160_2", 3840, 2160, 60, 15000000, 2)], @"vid": @"v1234567890123456"};
    DKMediaSaveItem *item = DKSelectAwemeMain(@{@"video": unsupportedHigh, @"awemeID": @"7533111941145840931",
        @"shareURL": @"https://www.douyin.com/video/7533111941145840931"});
    Check(item.originalRequested, @"original download selection is captured without firing network during menu rendering");
    Check(item.primary.firstObject.qualityProfile.width == 1920, @"album compatibility filtering remains in place");
    Check(item.nativeQualityFloor.width == 3840, @"unsupported native 4K still guards against reverse downgrade");
    Check([item.nativeCandidates.firstObject.videoID isEqualToString:@"v1234567890123456"], @"native media identity retained for response binding");
    NSMutableDictionary *dash = [Gear(@"dash_2160_1", 3840, 2160, 60, 18000000, 1) mutableCopy];
    dash[@"format"] = @"dash";
    NSDictionary *dashVideo = @{@"bitrates": @[label, dash], @"vid": @"v1234567890123456"};
    NSArray<DKMediaCandidate *> *completeOnly = DKSelectVideoCandidatesWithMode(dashVideo, DKDownloadVideoCodecOriginalDirect);
    Check(completeOnly.count == 1 && completeOnly.firstObject.qualityProfile.width == 1920, @"separate DASH stream never enters complete-file downloads");
    NSArray<DKOriginalVideoCandidate *> *allQuality = DKSelectNativeQualityCandidates(dashVideo);
    Check(allQuality.count == 2 && allQuality.firstObject.profile.width == 3840 && allQuality.firstObject.profile.fps == 60,
          @"native 4K60 DASH declaration survives compatibility filtering");
    Check(allQuality.firstObject.separateTracks && allQuality.firstObject.profile.hasAudio == -1,
          @"DASH is explicitly separate tracks without fabricating an actual audio measurement");
    DKMediaSaveItem *dashItem = DKSelectAwemeMain(@{@"video": dashVideo, @"awemeID": @"7533111941145840931",
        @"shareURL": @"https://www.douyin.com/video/7533111941145840931"});
    Check(dashItem.nativeQualityFloor.width == 3840 && dashItem.nativeQualityFloor.fps == 60,
          @"original download floor still protects DASH-only 4K60 native quality");

    DKVideoQualityProfile *actual = [DKVideoQualityProfile new];
    actual.width = 1920; actual.height = 1080; actual.fps = 30; actual.bitrate = 4000000;
    actual.hdr = 0; actual.codec = 0; actual.duration = 10; actual.bytes = 6000000;
    actual.hasVideo = 1; actual.hasAudio = 1; actual.measured = YES; actual.complete = YES;
    DKOriginalVideoCandidate *unknownDash = [allQuality.firstObject copy];
    unknownDash.profile.width = 0;
    Check([DKSelectOriginalNativeFloorRejection(actual, @[unknownDash]) isEqualToString:@"native_separate_track_metadata_incomplete"],
          @"unknown native DASH raster is never filled by a downloaded 1080p file");
    for (NSString *key in @[@"height", @"fps", @"bitrate", @"hdr"]) {
        DKOriginalVideoCandidate *incomplete = [allQuality.firstObject copy];
        [incomplete.profile setValue:[key isEqualToString:@"hdr"] ? @(-1) : @0 forKey:key];
        Check([DKSelectOriginalNativeFloorRejection(actual, @[incomplete]) isEqualToString:@"native_separate_track_metadata_incomplete"],
              [@"incomplete native DASH quality rejected: " stringByAppendingString:key]);
    }
    Check([DKSelectOriginalNativeFloorRejection(actual, allQuality) isEqualToString:@"resolution_regression"],
          @"complete 4K60 DASH declarations reject lower actual downloads");
    actual.width = 3840; actual.height = 2160; actual.fps = 60; actual.bitrate = 18000000;
    actual.bytes = 25000000; actual.codec = 1;
    Check(DKSelectOriginalNativeFloorRejection(actual, allQuality) == nil,
          @"complete muxed 4K60 file may satisfy all known native DASH and MP4 quality floors");
    DKOriginalVideoCandidate *higherFPS = [allQuality.firstObject copy];
    higherFPS.profile.fps = 120;
    Check([DKSelectOriginalNativeFloorRejection(actual, @[allQuality.lastObject, higherFPS]) isEqualToString:@"fps_regression"],
          @"post-download validation compares every native quality floor, not only the first");

    NSMutableDictionary *withoutURL = [dash mutableCopy];
    withoutURL[@"addr"] = @{@"urls": @[], @"w": @3840, @"h": @2160};
    NSDictionary *withoutURLVideo = @{@"bitrates": @[label, withoutURL], @"vid": @"v1234567890123456"};
    NSArray<DKOriginalVideoCandidate *> *URLLessQuality = DKSelectNativeQualityCandidates(withoutURLVideo);
    Check(URLLessQuality.count == 2 && URLLessQuality.firstObject.separateTracks && URLLessQuality.firstObject.urls.count == 0,
          @"DASH declaration with a separate manifest survives without a play URL");
    Check(URLLessQuality.firstObject.profile.width == 3840 && URLLessQuality.firstObject.profile.fps == 60,
          @"known 4K60 metadata remains a floor even when its URL is held in the DASH model");
    Check(DKSelectOriginalNativeFloorRejection(actual, URLLessQuality) == nil,
          @"complete downloaded 4K60 may satisfy a fully declared URL-less DASH floor");
    Check(DKSelectVideoCandidatesWithMode(withoutURLVideo, DKDownloadVideoCodecOriginalDirect).count == 1,
          @"URL-less DASH declarations never become direct downloads");

    NSMutableDictionary *withoutAddress = [dash mutableCopy];
    [withoutAddress removeObjectForKey:@"addr"];
    NSArray<DKOriginalVideoCandidate *> *addressless = DKSelectNativeQualityCandidates(@{@"bitrates": @[label, withoutAddress]});
    Check(addressless.count == 2 && [DKSelectOriginalNativeFloorRejection(actual, addressless) isEqualToString:@"native_separate_track_metadata_incomplete"],
          @"explicit DASH with no playAddr remains unknown quality instead of disappearing");

    NSDictionary *opaqueDashVideo = @{@"bitrates": @[label], @"dashModelPresent": @YES, @"vid": @"v1234567890123456"};
    NSArray<DKOriginalVideoCandidate *> *opaque = DKSelectNativeQualityCandidates(opaqueDashVideo);
    Check(opaque.count == 2 && opaque.lastObject.separateTracks && opaque.lastObject.urls.count == 0,
          @"opaque native DASH model adds a declaration-only sentinel without guessing its schema");
    Check([DKSelectOriginalNativeFloorRejection(actual, opaque) isEqualToString:@"native_separate_track_metadata_incomplete"],
          @"opaque DASH sentinel prevents unproven original-quality success");
    Check(DKSelectVideoCandidatesWithMode(opaqueDashVideo, DKDownloadVideoCodecH264).count == 1 &&
          DKSelectVideoCandidatesWithMode(opaqueDashVideo, DKDownloadVideoCodecH265).count == 1,
          @"explicit codec download choices remain available when DASH metadata is opaque");
    [NSUserDefaults.standardUserDefaults removeObjectForKey:@"DYKillerMediaSaveVideoCodec"];
}
static void NativeRenditionTests(void) {
    DKOriginalVideoCandidate *higher = [DKOriginalVideoCandidate new];
    higher.profile.width = 1080; higher.profile.height = 1440;
    DKMediaCandidate *native = [DKMediaCandidate candidateWithURLs:@[] tag:@"native"];
    DKVideoQualityProfile *declared = [DKVideoQualityProfile new];
    declared.width = 864; declared.height = 1152; declared.codec = 1;
    declared.bitrate = 681468; declared.bytes = 2532848;
    native.qualityProfile = declared;
    DKVideoQualityProfile *file = [declared copy];
    file.duration = 29.734; file.fps = 29.999327; file.bitrate = 623725;
    file.audioBitrate = 50693; file.hdr = 0; file.hasVideo = file.hasAudio = 1;
    file.complete = file.measured = YES;
    NSString *(^validate)(void) = ^{ return DKSelectDownloadedVideoRejection(file, native, higher.profile, @[higher]); };
    Check(validate() == nil, @"complete native 864x1152 file with correctly declared muxed bitrate is usable");
    native.source = @"third_party";
    Check([validate() isEqualToString:@"resolution_regression"], @"same file cannot qualify as original over 1080x1440");
    native.source = @"native";
    file.width = 576;
    Check([validate() isEqualToString:@"resolution_regression"], @"redirect to lower raster still rejected");
    file.width = 864; file.bytes--;
    Check([validate() isEqualToString:@"bitrate_regression"], @"different bytes cannot establish muxed rate");
    file.bytes++; declared.bitrate = 650000;
    Check([validate() isEqualToString:@"bitrate_regression"], @"unexplained video bitrate regression still rejected");
    declared.bitrate = 681468; declared.measured = YES;
    Check([validate() isEqualToString:@"bitrate_regression"], @"measured track bitrate is always a track bitrate");
    declared.measured = NO; file.hasAudio = 0;
    Check([validate() isEqualToString:@"missing_audio_or_video"], @"silent native fallback rejected");
    file.hasAudio = 1; file.complete = NO;
    Check([validate() isEqualToString:@"file_integrity_unverified"], @"incomplete fallback rejected");
    file.complete = YES; file.codec = 0;
    Check([validate() isEqualToString:@"download_codec_changed"], @"redirect to a different codec rejected");
    file.codec = 1; higher.profile.duration = 40;
    Check([validate() isEqualToString:@"duration_mismatch"], @"short clip cannot replace the complete work");
}
static NSURL *Directory(void) {
    NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:url withIntermediateDirectories:YES attributes:nil error:nil];
    return url;
}
static NSString *Body(NSURL *file) { return [NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nil]; }
static void Wait(dispatch_semaphore_t semaphore, NSString *label) {
    Check(dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8 * NSEC_PER_SEC))) == 0, label);
}
static void DownloadTests(NSString *base) {
    NSURL *origin = [NSURL URLWithString:base];
    Check([origin.scheme isEqualToString:@"http"] && [origin.host isEqualToString:@"127.0.0.1"] &&
          origin.port.integerValue > 0 && origin.port.integerValue <= 65535,
          @"real localhost HTTP fixture must supply its bound port");
    NSHTTPCookie *cookie = [NSHTTPCookie cookieWithProperties:@{NSHTTPCookieDomain: origin.host,
        NSHTTPCookiePath: @"/", NSHTTPCookieName: @"DYe-test-cookie", NSHTTPCookieValue: @"do-not-transmit"}];
    [NSHTTPCookieStorage.sharedHTTPCookieStorage setCookie:cookie];
    NSURL *directory = Directory();
    DKMediaDownloader *downloader = [[DKMediaDownloader alloc] initWithDirectory:directory];
    DKMediaCandidate *expired = [DKMediaCandidate candidateWithURLs:@[[base stringByAppendingString:@"/expired?signature=secret"], [base stringByAppendingString:@"/low"]] tag:@"third_party_verified"];
    expired.source = @"third_party";
    DKMediaCandidate *native = [DKMediaCandidate candidateWithURLs:@[[base stringByAppendingString:@"/good"]] tag:@"native_highest"];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block NSUInteger completions = 0;
    __block BOOL nativeUsed = NO;
    __block NSString *fallbackError;
    [downloader fetch:@[expired, native] accept:nil validateCandidate:^(NSURL *file, DKMediaCandidate *candidate, void (^validated)(NSString *)) {
        (void)candidate;
        NSString *data = Body(file);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.03 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
            NSString *rejection = [data isEqualToString:@"GOOD"] ? nil : @"quality_regression";
            validated(rejection);
            validated(rejection); // a defensive duplicate must not spawn parallel retries
        });
    } completion:^(NSURL *file, DKMediaCandidate *candidate, NSString *url, NSString *error) {
        (void)url;
        completions++;
        fallbackError = error;
        nativeUsed = file && !error && candidate == native && [Body(file) isEqualToString:@"GOOD"];
        dispatch_semaphore_signal(done);
    }];
    Wait(done, @"asynchronous quality fallback completes");
    if (!nativeUsed || completions != 1) {
        fprintf(stderr, "HTTP fallback details: completions=%lu error=%s notes=%s\n", (unsigned long)completions,
                (fallbackError ?: @"none").UTF8String, notes.description.UTF8String);
    }
    Check(nativeUsed && completions == 1, @"expired/low third party falls back to native exactly once");
    NSArray *files = [NSFileManager.defaultManager contentsOfDirectoryAtURL:directory includingPropertiesForKeys:nil options:0 error:nil];
    Check(files.count == 1, @"rejected files removed, only verified download retained");
    for (NSString *note in notes) Check(![note containsString:@"secret"] && ![note containsString:@"http://"], @"diagnostics omit signed URLs");
    [downloader cancel];
    [NSFileManager.defaultManager removeItemAtURL:directory error:nil];

    // Cancellation while asynchronous validation is still outstanding must clean
    // up the downloaded file and must not continue to another native candidate.
    directory = Directory();
    downloader = [[DKMediaDownloader alloc] initWithDirectory:directory];
    dispatch_semaphore_t validationStarted = dispatch_semaphore_create(0);
    done = dispatch_semaphore_create(0);
    __block BOOL cancelled = NO;
    __block NSUInteger cancelCompletions = 0;
    __block void (^pendingValidation)(NSString *);
    [downloader fetch:@[native] accept:nil validateCandidate:^(NSURL *file, DKMediaCandidate *candidate, void (^validated)(NSString *)) {
        (void)file; (void)candidate;
        pendingValidation = [validated copy];
        dispatch_semaphore_signal(validationStarted);
    } completion:^(NSURL *file, DKMediaCandidate *candidate, NSString *url, NSString *error) {
        (void)candidate; (void)url;
        cancelCompletions++;
        cancelled = !file && [error isEqualToString:@"已取消"];
        dispatch_semaphore_signal(done);
    }];
    Wait(validationStarted, @"download reached async validator");
    [downloader cancel];
    pendingValidation(nil);
    pendingValidation(nil);
    pendingValidation = nil;
    Wait(done, @"cancelled validator finishes");
    Check(cancelled && cancelCompletions == 1, @"cancel race never accepts a late validated file");
    files = [NSFileManager.defaultManager contentsOfDirectoryAtURL:directory includingPropertiesForKeys:nil options:0 error:nil];
    Check(files.count == 0, @"cancelled validation file removed");
    [NSFileManager.defaultManager removeItemAtURL:directory error:nil];

    // A URL containing credentials is rejected before NSURLSession can transmit it.
    directory = Directory();
    downloader = [[DKMediaDownloader alloc] initWithDirectory:directory];
    DKMediaCandidate *invalid = [DKMediaCandidate candidateWithURLs:@[@"file:///etc/passwd", @"http://user:password@127.0.0.1/private"] tag:@"invalid"];
    done = dispatch_semaphore_create(0);
    __block BOOL cleanFallback = NO;
    [downloader fetch:@[invalid, native] accept:nil validate:nil completion:^(NSURL *file, DKMediaCandidate *candidate, NSString *url, NSString *error) {
        (void)url;
        cleanFallback = file && !error && candidate == native && [Body(file) isEqualToString:@"GOOD"];
        dispatch_semaphore_signal(done);
    }];
    Wait(done, @"invalid URL fails over");
    Check(cleanFallback, @"unsafe URL schemes and embedded credentials are never requested");
    [downloader cancel];
    [NSFileManager.defaultManager removeItemAtURL:directory error:nil];
    [NSHTTPCookieStorage.sharedHTTPCookieStorage deleteCookie:cookie];
}
int main(int argc, char **argv) {
    @autoreleasepool {
        Check(argc == 2, @"localhost test server URL required");
        notes = [NSMutableArray array];
        SelectionTests();
        NativeRenditionTests();
        DownloadTests([NSString stringWithUTF8String:argv[1]]);
        printf("media original download tests: passed (selection, codec preferences, fallback, async validation, cancellation, URL privacy)\n");
    }
    return 0;
}
