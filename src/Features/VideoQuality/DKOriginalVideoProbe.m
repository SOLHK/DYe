#import "DKOriginalVideoInternal.h"
#import "DKVideoQualityRuntime.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#include <math.h>

static id DKProbeMetric(double value) { return isfinite(value) ? @(value) : @"non_finite"; }

static NSString *DKFourCC(FourCharCode code) {
    char bytes[] = {(char)(code >> 24), (char)(code >> 16), (char)(code >> 8), (char)code, 0};
    for (int i = 0; i < 4; ++i) if (bytes[i] < 32 || bytes[i] > 126) return @"unknown";
    return [NSString stringWithUTF8String:bytes] ?: @"unknown";
}
NSInteger DKOriginalCodecForMediaSubtype(FourCharCode subtype) {
    if (subtype == kCMVideoCodecType_H264 || subtype == 0x61766333U /* avc3 */) return 0;
    if (subtype == kCMVideoCodecType_HEVC || subtype == 0x68657631U /* hev1 */) return 1;
    return -1;
}
static BOOL DKProbeHostAllowed(NSURL *url) {
    if (url.isFileURL) return YES;
    if (![@[@"https", @"http"] containsObject:url.scheme.lowercaseString] || url.user != nil || url.password != nil ||
        (url.port && !((url.port.integerValue == 443 && [url.scheme.lowercaseString isEqual:@"https"]) ||
                      (url.port.integerValue == 80 && [url.scheme.lowercaseString isEqual:@"http"])))) return NO;
    NSString *host = url.host.lowercaseString;
    for (NSString *suffix in @[@"douyinvod.com", @"zjcdn.com", @"douyinstatic.com", @"douyinpic.com", @"pstatp.com", @"toutiaovod.com", @"douyin.com", @"snssdk.com", @"amemv.com", @"bytecdn.cn", @"bytedance.com", @"ixigua.com", @"byteimg.com"])
        if ([host isEqualToString:suffix] || [host hasSuffix:[@"." stringByAppendingString:suffix]]) return YES;
    return NO;
}
static NSString *DKMediaHeader(NSHTTPURLResponse *response, NSString *name) {
    for (id key in response.allHeaderFields)
        if ([[key description].lowercaseString isEqualToString:name]) return [response.allHeaderFields[key] description];
    return nil;
}
static long long DKMediaPositiveBytes(NSString *value) {
    if (!value.length || value.length > 12) return 0;
    long long bytes = 0;
    for (NSUInteger i = 0; i < value.length; i++) {
        unichar c = [value characterAtIndex:i];
        if (c < '0' || c > '9') return 0;
        bytes = bytes * 10 + c - '0';
        if (bytes > 100000000000LL) return 0;
    }
    return bytes;
}

// Separately testable: a Range response's one-byte length is NOT the entity size.
// API size labels never enter this path.
long long DKOriginalResponseSize(NSHTTPURLResponse *response, BOOL rangeRequest) {
    if (![response isKindOfClass:NSHTTPURLResponse.class]) return 0;
    NSString *encoding = DKMediaHeader(response, @"content-encoding").lowercaseString;
    if (encoding.length && ![encoding isEqualToString:@"identity"]) return 0;
    NSString *type = [[DKMediaHeader(response, @"content-type").lowercaseString componentsSeparatedByString:@";"] firstObject];
    type = [type stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (![@[@"video/mp4", @"video/quicktime", @"application/octet-stream", @"binary/octet-stream"] containsObject:type ?: @""]) return 0;
    if (response.statusCode == 200) return DKMediaPositiveBytes(DKMediaHeader(response, @"content-length"));
    if (!rangeRequest || response.statusCode != 206) return 0;
    NSString *range = DKMediaHeader(response, @"content-range");
    if (![range hasPrefix:@"bytes 0-0/"]) return 0;
    NSString *length = DKMediaHeader(response, @"content-length");
    if (length && ![length isEqualToString:@"1"]) return 0;
    return DKMediaPositiveBytes([range substringFromIndex:[@"bytes 0-0/" length]]);
}

@interface DKOriginalMediaSizeRequest : NSObject <NSURLSessionDataDelegate, NSURLSessionTaskDelegate>
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSURLSessionDataTask *task;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, strong) DKOriginalVideoRequest *token;
@property (nonatomic, copy) void (^completion)(long long, NSString *);
@property (nonatomic) double deadline;
@property (nonatomic) BOOL rangeRequest;
@property (nonatomic) BOOL finished;
@property (nonatomic) NSUInteger redirects;
@end
@implementation DKOriginalMediaSizeRequest
- (void)finishBytes:(long long)bytes reason:(NSString *)reason {
    if (self.finished) return;
    self.finished = YES;
    [self.task cancel]; [self.session invalidateAndCancel];
    [self.token setCancellationHandler:^{}];
    if (!self.token.isCancelled && self.completion) self.completion(bytes, reason);
    self.completion = nil; self.task = nil; self.session = nil;
}
- (void)startURL:(NSURL *)url range:(BOOL)range {
    double remaining = self.deadline - NSProcessInfo.processInfo.systemUptime;
    if (remaining <= 0 || self.token.isCancelled) { [self finishBytes:0 reason:@"media_size_timeout"]; return; }
    self.rangeRequest = range;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:remaining];
    request.HTTPMethod = range ? @"GET" : @"HEAD"; request.HTTPShouldHandleCookies = NO;
    [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    if (range) [request setValue:@"bytes=0-0" forHTTPHeaderField:@"Range"];
    self.task = [self.session dataTaskWithRequest:request]; [self.task resume];
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    (void)session;
    if (self.finished || task != self.task) { completionHandler(NSURLSessionResponseCancel); return; }
    NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
    long long bytes = DKOriginalResponseSize(http, self.rangeRequest);
    completionHandler(NSURLSessionResponseCancel); // Stop before consuming any entity body.
    if (bytes > 0) { [self finishBytes:bytes reason:nil]; return; }
    if (!self.rangeRequest && http && (http.statusCode == 200 || http.statusCode == 405 || http.statusCode == 501)) [self startURL:response.URL range:YES];
    else [self finishBytes:0 reason:@"media_size_unavailable"];
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    (void)session; (void)data;
    if (task == self.task && !self.finished) [self finishBytes:0 reason:@"unexpected_media_size_body"];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)session; (void)error;
    if (task == self.task && !self.finished) [self finishBytes:0 reason:@"media_size_request_failed"];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completionHandler {
    (void)session; (void)task;
    BOOL downgrade = [response.URL.scheme.lowercaseString isEqual:@"https"] && ![request.URL.scheme.lowercaseString isEqual:@"https"];
    if (self.finished || self.token.isCancelled || ++self.redirects > 3 || request.URL.isFileURL || !DKProbeHostAllowed(request.URL) || downgrade) {
        completionHandler(nil); [self finishBytes:0 reason:@"media_redirect_rejected"]; return;
    }
    NSMutableURLRequest *clean = [request mutableCopy]; clean.HTTPShouldHandleCookies = NO;
    for (NSString *header in @[@"Cookie", @"Authorization", @"Proxy-Authorization", @"Referer"]) [clean setValue:nil forHTTPHeaderField:header];
    [clean setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    if (self.rangeRequest) [clean setValue:@"bytes=0-0" forHTTPHeaderField:@"Range"];
    completionHandler(clean);
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))completionHandler {
    (void)session; (void)task;
    if ([challenge.protectionSpace.authenticationMethod isEqualToString:NSURLAuthenticationMethodServerTrust]) completionHandler(NSURLSessionAuthChallengePerformDefaultHandling, nil);
    else completionHandler(NSURLSessionAuthChallengeCancelAuthenticationChallenge, nil);
}
@end

static DKOriginalVideoRequest *DKRemoteMediaSize(NSURL *URL, void (^completion)(long long, NSString *)) {
    DKOriginalMediaSizeRequest *client = [DKOriginalMediaSizeRequest new];
    client.token = [DKOriginalVideoRequest new];
    client.queue = dispatch_queue_create("com.dye.original.media-size", DISPATCH_QUEUE_SERIAL);
    client.completion = completion; client.deadline = NSProcessInfo.processInfo.systemUptime + 5;
    NSOperationQueue *delegateQueue = [NSOperationQueue new];
    delegateQueue.maxConcurrentOperationCount = 1; delegateQueue.underlyingQueue = client.queue;
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.HTTPCookieStorage = nil; config.HTTPShouldSetCookies = NO;
    config.URLCredentialStorage = nil; config.URLCache = nil;
    config.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    config.timeoutIntervalForRequest = 5; config.timeoutIntervalForResource = 5; config.waitsForConnectivity = NO;
    if (DKVideoQualityWifiOnlyEnabled()) {
        config.allowsCellularAccess = NO; config.allowsExpensiveNetworkAccess = NO; config.allowsConstrainedNetworkAccess = NO;
    }
    client.session = [NSURLSession sessionWithConfiguration:config delegate:client delegateQueue:delegateQueue];
    // The session delegate and bounded deadline own the client while active.
    // A token must not own its client back through the cancellation handler.
    __weak DKOriginalMediaSizeRequest *weakClient = client;
    [client.token setCancellationHandler:^{
        DKOriginalMediaSizeRequest *strongClient = weakClient;
        if (!strongClient) return;
        dispatch_async(strongClient.queue, ^{ [strongClient finishBytes:0 reason:@"cancelled"]; });
    }];
    dispatch_async(client.queue, ^{ [client startURL:URL range:NO]; });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), client.queue, ^{ [client finishBytes:0 reason:@"media_size_timeout"]; });
    return client.token;
}

@interface DKOriginalTrackScan : NSObject
@property (nonatomic, strong) AVAssetReaderTrackOutput *output;
@property (nonatomic) long long samples;
@property (nonatomic) long long bytes;
@property (nonatomic) double firstPTS;
@property (nonatomic) double finalPTS;
@property (nonatomic) BOOL exhausted;
@end
@implementation DKOriginalTrackScan
@end

// Core Media also emits valid, ready control buffers with no media samples.
// https://developer.apple.com/documentation/coremedia/cmsamplebufferdataisready(_:)
// Return 0 only for a zero-duration marker, 1 for payload, and -1 for invalid data.
// Markers must never contribute to frame counts, bitrates, or track coverage.
NSInteger DKOriginalPacketDisposition(CMSampleBufferRef sample) {
    if (!sample || !CMSampleBufferIsValid(sample) || !CMSampleBufferDataIsReady(sample)) return -1;
    CMItemCount count = CMSampleBufferGetNumSamples(sample);
    size_t bytes = CMSampleBufferGetTotalSampleSize(sample);
    if (count > 0 && bytes > 0)
        return isfinite(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))) ? 1 : -1;
    if (count != 0 || bytes != 0 || CMSampleBufferGetDataBuffer(sample) != NULL ||
        CMSampleBufferGetImageBuffer(sample) != NULL) return -1;
    // A stream event has no presentation requirement; AVAssetReader's audio end
    // marker has invalid PTS. Only payload participates in timestamp validation.
    double duration = CMTimeGetSeconds(CMSampleBufferGetDuration(sample));
    return isfinite(duration) && duration == 0 ? 0 : -1;
}

// Alternate compressed packet outputs to avoid buffering an entire second track.
// Packet validation does not decode/re-encode and never changes the saved file.
static NSString *DKScanFile(AVAsset *asset, DKVideoQualityProfile *profile, DKOriginalVideoRequest *token, double probeDeadline) {
    NSError *creationError = nil;
    AVAssetReader *reader = [[AVAssetReader alloc] initWithAsset:asset error:&creationError];
    if (!reader) {
        DKVideoQualityLog(@"file_reader_creation_failed", nil, @{@"error_domain": creationError.domain ?: @"none", @"error_code": @(creationError.code)});
        return @"asset_reader_unavailable";
    }
    NSMutableArray<DKOriginalTrackScan *> *tracks = [NSMutableArray array];
    for (AVAssetTrack *track in asset.tracks) {
        if (![track.mediaType isEqualToString:AVMediaTypeVideo] && ![track.mediaType isEqualToString:AVMediaTypeAudio]) continue;
        AVAssetReaderTrackOutput *output = [[AVAssetReaderTrackOutput alloc] initWithTrack:track outputSettings:nil];
        output.alwaysCopiesSampleData = NO;
        if (![reader canAddOutput:output]) return @"track_reader_unavailable";
        [reader addOutput:output];
        DKOriginalTrackScan *scan = [DKOriginalTrackScan new]; scan.output = output; scan.firstPTS = INFINITY;
        [tracks addObject:scan];
    }
    if (!tracks.count) return @"empty_media_track";
    [token setCancellationHandler:^{ [asset cancelLoading]; [reader cancelReading]; }];
    if (token.isCancelled) return @"cancelled";
    if (![reader startReading]) {
        DKVideoQualityLog(@"file_reader_start_failed", nil, @{@"reader_status": @(reader.status), @"error_domain": reader.error.domain ?: @"none", @"error_code": @(reader.error.code)});
        return @"file_packet_scan_failed";
    }
    double deadline = fmin(probeDeadline, NSProcessInfo.processInfo.systemUptime + 60);
    double remainingSeconds = deadline - NSProcessInfo.processInfo.systemUptime;
    if (remainingSeconds <= 0) { [reader cancelReading]; return @"file_verification_timeout"; }
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(remainingSeconds * NSEC_PER_SEC)), DISPATCH_TIME_FOREVER, NSEC_PER_MSEC * 50);
    dispatch_source_set_event_handler(timer, ^{ [reader cancelReading]; }); dispatch_resume(timer);
    NSString *failure = nil;
    NSUInteger remaining = tracks.count;
    @try {
        while (remaining && !failure) {
            for (DKOriginalTrackScan *scan in tracks) {
                if (scan.exhausted) continue;
                if (token.isCancelled) { failure = @"cancelled"; break; }
                if (NSProcessInfo.processInfo.systemUptime >= deadline) { failure = @"file_verification_timeout"; break; }
                @autoreleasepool {
                    CMSampleBufferRef sample = [scan.output copyNextSampleBuffer];
                    if (!sample) { scan.exhausted = YES; remaining--; continue; }
                    double pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample));
                    double span = CMTimeGetSeconds(CMSampleBufferGetDuration(sample));
                    CMItemCount samples = CMSampleBufferGetNumSamples(sample);
                    size_t bytes = CMSampleBufferGetTotalSampleSize(sample);
                    NSInteger disposition = DKOriginalPacketDisposition(sample);
                    if (disposition == 0) { CFRelease(sample); continue; }
                    if (disposition < 0) {
                        CFTypeRef emptyMedia = CMGetAttachment(sample, kCMSampleBufferAttachmentKey_EmptyMedia, NULL);
                        DKVideoQualityLog(@"file_packet_invalid", nil, @{@"media_type": scan.output.track.mediaType,
                            @"data_ready": @(CMSampleBufferDataIsReady(sample)), @"samples": @(samples), @"bytes": @(bytes),
                            @"empty_media_marker": @(emptyMedia && CFEqual(emptyMedia, kCFBooleanTrue)),
                            @"sample_valid": @(CMSampleBufferIsValid(sample)), @"has_data_buffer": @(CMSampleBufferGetDataBuffer(sample) != NULL),
                            @"pts": DKProbeMetric(pts), @"span": DKProbeMetric(span),
                            @"pts_valid": @(isfinite(pts)), @"duration_valid": @(isfinite(span)),
                            @"reader_status": @(reader.status)});
                        CFRelease(sample); failure = @"invalid_media_packet"; break;
                    }
                    scan.firstPTS = fmin(scan.firstPTS, pts);
                    scan.finalPTS = fmax(scan.finalPTS, pts + (isfinite(span) && span > 0 ? span : 0));
                    scan.bytes += (long long)bytes; scan.samples += samples;
                    CFRelease(sample);
                }
            }
        }
    } @catch (NSException *exception) {
        DKVideoQualityLog(@"file_reader_exception", nil, @{@"exception_name": exception.name ?: @"unknown"});
        failure = @"file_packet_scan_exception";
    }
    dispatch_source_cancel(timer);
    if (!failure && token.isCancelled) failure = @"cancelled";
    if (!failure && NSProcessInfo.processInfo.systemUptime >= deadline) failure = @"file_verification_timeout";
    if (!failure && reader.status != AVAssetReaderStatusCompleted) failure = @"file_packet_scan_failed";
    if (failure) {
        NSMutableArray *statistics = [NSMutableArray array];
        for (DKOriginalTrackScan *scan in tracks) [statistics addObject:@{@"media_type": scan.output.track.mediaType,
            @"samples": @(scan.samples), @"payload_bytes": @(scan.bytes), @"exhausted": @(scan.exhausted),
            @"first_pts": @(isfinite(scan.firstPTS) ? scan.firstPTS : 0), @"final_pts": @(isfinite(scan.finalPTS) ? scan.finalPTS : 0)}];
        DKVideoQualityLog(@"file_packet_scan_failed", nil, @{@"reason": failure, @"reader_status": @(reader.status),
            @"error_domain": reader.error.domain ?: @"none", @"error_code": @(reader.error.code), @"tracks": statistics});
        [reader cancelReading]; return failure;
    }
    for (DKOriginalTrackScan *scan in tracks) {
        if (scan.samples == 0 || scan.bytes <= 0) return @"empty_media_track";
        double duration = CMTimeGetSeconds(scan.output.track.timeRange.duration), start = CMTimeGetSeconds(scan.output.track.timeRange.start);
        if (!isfinite(duration) || duration <= 0 || !isfinite(start)) return @"invalid_track_duration";
        double tolerance = fmax(0.35, duration * 0.005);
        if (scan.finalPTS + tolerance < start + duration || scan.firstPTS > start + tolerance) {
            DKVideoQualityLog(@"file_track_truncated", nil, @{@"media_type": scan.output.track.mediaType,
                @"start": @(start), @"duration": @(duration), @"first_pts": @(scan.firstPTS), @"final_pts": @(scan.finalPTS), @"samples": @(scan.samples)});
            return @"truncated_media_track";
        }
        if ([scan.output.track.mediaType isEqualToString:AVMediaTypeVideo]) {
            profile.bitrate = (long long)llround((double)scan.bytes * 8.0 / duration); profile.fps = (double)scan.samples / duration;
        } else if (scan.output.track == [asset tracksWithMediaType:AVMediaTypeAudio].firstObject) {
            profile.audioBitrate = (long long)llround((double)scan.bytes * 8.0 / duration);
        }
    }
    profile.complete = YES;
    return nil;
}

static DKVideoQualityProfile *DKProfileFromAsset(AVAsset *asset, NSString **failure) {
    AVAssetTrack *video = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject, *audio = [asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
    DKVideoQualityProfile *profile = [DKVideoQualityProfile new]; profile.hasVideo = 1; profile.hasAudio = 1;
    profile.width = (NSInteger)llround(fabs(video.naturalSize.width)); profile.height = (NSInteger)llround(fabs(video.naturalSize.height));
    profile.fps = video.nominalFrameRate; profile.bitrate = (long long)llround(video.estimatedDataRate);
    profile.audioBitrate = (long long)llround(audio.estimatedDataRate); profile.duration = CMTimeGetSeconds(asset.duration);
    profile.hdr = [video hasMediaCharacteristic:AVMediaCharacteristicContainsHDRVideo] ? 1 : 0;
    for (id raw in video.formatDescriptions) {
        CMFormatDescriptionRef description = (__bridge CMFormatDescriptionRef)raw;
        FourCharCode subtype = CMFormatDescriptionGetMediaSubType(description);
        profile.codecName = DKFourCC(subtype);
        profile.codec = DKOriginalCodecForMediaSubtype(subtype);
        CMVideoDimensions coded = CMVideoFormatDescriptionGetDimensions(description);
        if (coded.width > 0 && coded.height > 0) { profile.width = coded.width; profile.height = coded.height; }
        NSDictionary *extensions = (__bridge NSDictionary *)CMFormatDescriptionGetExtensions(description);
        NSString *primaries = [extensions[(__bridge NSString *)kCMFormatDescriptionExtension_ColorPrimaries] description];
        NSString *transfer = [extensions[(__bridge NSString *)kCMFormatDescriptionExtension_TransferFunction] description];
        NSString *matrix = [extensions[(__bridge NSString *)kCMFormatDescriptionExtension_YCbCrMatrix] description];
        if (primaries.length) profile.colorPrimaries = primaries;
        if (transfer.length) profile.transferFunction = transfer;
        if (matrix.length) profile.ycbcrMatrix = matrix;
        if (primaries.length || transfer.length || matrix.length) {
            NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithCapacity:3];
            if (primaries.length) [parts addObject:primaries];
            if (transfer.length) [parts addObject:transfer];
            if (matrix.length) [parts addObject:matrix];
            profile.colorSpace = [parts componentsJoinedByString:@" / "];
        }
        id bitsObj = extensions[@"BitsPerComponent"];
        NSInteger bits = [bitsObj respondsToSelector:@selector(integerValue)] ? [bitsObj integerValue] : 0;
        if (bits <= 0) {
            id depthObj = extensions[(__bridge NSString *)kCMFormatDescriptionExtension_Depth];
            NSInteger depth = [depthObj respondsToSelector:@selector(integerValue)] ? [depthObj integerValue] : 0;
            if (depth == 24) bits = 8;
            else if (depth == 30) bits = 10;
            else if (depth == 36) bits = 12;
        }
        if (bits > 0) {
            profile.pixelFormat = [NSString stringWithFormat:@"%@ (%ld-bit)", profile.codecName ?: @"unknown", (long)bits];
        } else if (profile.codecName.length && ![profile.codecName isEqualToString:@"unknown"]) {
            profile.pixelFormat = profile.codecName;
        }
        if ([transfer containsString:@"2084"] || [transfer containsString:@"HLG"]) profile.hdr = 1;
        break;
    }
    if (audio.formatDescriptions.count) {
        CMFormatDescriptionRef audioDesc = (__bridge CMFormatDescriptionRef)audio.formatDescriptions.firstObject;
        profile.audioCodecName = DKFourCC(CMFormatDescriptionGetMediaSubType(audioDesc));
        const AudioStreamBasicDescription *asbd = CMAudioFormatDescriptionGetStreamBasicDescription(audioDesc);
        if (asbd) {
            if (isfinite(asbd->mSampleRate) && asbd->mSampleRate > 0) profile.audioSampleRate = asbd->mSampleRate;
            if (asbd->mChannelsPerFrame > 0) profile.audioChannels = (NSInteger)asbd->mChannelsPerFrame;
        }
    }
    double probedAudioDuration = CMTimeGetSeconds(audio.timeRange.duration);
    if (isfinite(probedAudioDuration) && probedAudioDuration > 0) profile.audioDuration = probedAudioDuration;
    if ([asset isKindOfClass:AVURLAsset.class]) {
        NSString *ext = ((AVURLAsset *)asset).URL.pathExtension.lowercaseString;
        if (ext.length) profile.containerFormat = ext;
    }
    profile.probedAt = NSDate.date.timeIntervalSince1970;
    profile.transcodeEvidence = @"unknown_not_author_original";
    for (AVMetadataItem *item in asset.metadata) {
        NSString *key = [[item.key description] lowercaseString], *value = (item.stringValue ?: @"").lowercaseString;
        if ([key containsString:@"encoder"] || [value containsString:@"lavf"] || [value containsString:@"ffmpeg"]) profile.transcodeEvidence = @"container_encoder_tag_present_not_proof";
    }
    double videoDuration = CMTimeGetSeconds(video.timeRange.duration), audioDuration = CMTimeGetSeconds(audio.timeRange.duration);
    if (!isfinite(profile.duration) || profile.duration <= 0 || !isfinite(videoDuration) || !isfinite(audioDuration) ||
        fabs(videoDuration - profile.duration) > fmax(0.35, profile.duration * 0.005) ||
        fabs(audioDuration - profile.duration) > fmax(0.35, profile.duration * 0.005)) {
        DKVideoQualityLog(@"media_duration_mismatch", nil, @{@"asset_duration": DKProbeMetric(profile.duration),
            @"video_duration": DKProbeMetric(videoDuration), @"audio_duration": DKProbeMetric(audioDuration),
            @"video_start": DKProbeMetric(CMTimeGetSeconds(video.timeRange.start)), @"audio_start": DKProbeMetric(CMTimeGetSeconds(audio.timeRange.start))});
        *failure = @"audio_video_duration_mismatch"; return nil;
    }
    if (profile.width <= 0 || profile.height <= 0 || !isfinite(profile.fps) || profile.fps <= 0 || profile.bitrate <= 0 || profile.codec < 0) {
        DKVideoQualityLog(@"media_metrics_unavailable", nil, @{@"width": @(profile.width), @"height": @(profile.height),
            @"fps": DKProbeMetric(profile.fps), @"video_bps": @(profile.bitrate), @"codec": @(profile.codec), @"codec_name": profile.codecName});
        *failure = @"media_metrics_unavailable"; return nil;
    }
    return profile;
}

DKOriginalVideoRequest *DKOriginalProbeURL(NSURL *URL, BOOL fullFile, void (^completion)(DKVideoQualityProfile *, NSString *)) {
    DKOriginalVideoRequest *token = [DKOriginalVideoRequest new];
    dispatch_queue_t queue = dispatch_queue_create("com.dye.original.probe", DISPATCH_QUEUE_SERIAL);
    if (!URL || !DKProbeHostAllowed(URL) || (fullFile && !URL.isFileURL)) {
        dispatch_async(queue, ^{ if (!token.isCancelled) completion(nil, @"probe_origin_rejected"); }); return token;
    }
    BOOL wifiOnly = DKVideoQualityWifiOnlyEnabled();
    NSDictionary *options = @{AVURLAssetPreferPreciseDurationAndTimingKey: @YES, AVURLAssetHTTPCookiesKey: @[],
        AVURLAssetAllowsCellularAccessKey: @(!wifiOnly), AVURLAssetAllowsExpensiveNetworkAccessKey: @(!wifiOnly), AVURLAssetAllowsConstrainedNetworkAccessKey: @(!wifiOnly)};
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:URL options:options];
    __block DKOriginalVideoRequest *sizeRequest = nil;
    double probeDeadline = NSProcessInfo.processInfo.systemUptime + (fullFile ? 70 : 7);
    __block BOOL finished = NO;
    __block long long actualBytes = 0;
    __block DKVideoQualityProfile *pendingProfile = nil;
    void (^finish)(DKVideoQualityProfile *, NSString *) = ^(DKVideoQualityProfile *profile, NSString *reason) {
        if (finished) return;
        finished = YES; [asset cancelLoading]; [sizeRequest cancel]; [token setCancellationHandler:^{}];
        if (reason) DKVideoQualityLog(@"media_probe_failed", nil, @{@"reason": reason, @"full_file": @(fullFile),
            @"local_file": @(URL.isFileURL), @"actual_bytes": @(actualBytes), @"profile": [pendingProfile diagnosticFields] ?: @{}});
        if (!token.isCancelled) completion(profile, reason);
    };
    void (^ready)(void) = ^{
        if (!pendingProfile || actualBytes <= 0 || finished || token.isCancelled) return;
        pendingProfile.bytes = actualBytes; pendingProfile.measured = YES;
        if (fullFile) { NSString *failure = DKScanFile(asset, pendingProfile, token, probeDeadline); if (failure) { finish(nil, failure); return; } }
        finish(pendingProfile, nil);
    };
    [token setCancellationHandler:^{ [asset cancelLoading]; [sizeRequest cancel]; }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((fullFile ? 70 : 7) * NSEC_PER_SEC)), queue, ^{ if (!finished) finish(nil, @"media_probe_timeout"); });
    if (URL.isFileURL) {
        NSNumber *size = nil; [URL getResourceValue:&size forKey:NSURLFileSizeKey error:NULL]; actualBytes = size.longLongValue;
        if (actualBytes <= 0) { dispatch_async(queue, ^{ finish(nil, @"media_size_unavailable"); }); return token; }
    } else {
        sizeRequest = DKRemoteMediaSize(URL, ^(long long bytes, NSString *reason) {
            dispatch_async(queue, ^{
                if (finished || token.isCancelled) return;
                if (bytes <= 0) { finish(nil, reason ?: @"media_size_unavailable"); return; }
                actualBytes = bytes; ready();
            });
        });
    }
    [asset loadValuesAsynchronouslyForKeys:@[@"tracks", @"duration", @"playable", @"metadata"] completionHandler:^{
        dispatch_async(queue, ^{
            if (finished || token.isCancelled) return;
            for (NSString *key in @[@"tracks", @"duration", @"playable"]) {
                NSError *error = nil;
                AVKeyValueStatus status = [asset statusOfValueForKey:key error:&error];
                if (status != AVKeyValueStatusLoaded) {
                    DKVideoQualityLog(@"asset_metadata_failed", nil, @{@"key": key, @"status": @(status), @"error_domain": error.domain ?: @"none", @"error_code": @(error.code)});
                    finish(nil, @"asset_metadata_unavailable"); return;
                }
            }
            if (!asset.playable) { finish(nil, @"asset_not_playable"); return; }
            if ([asset tracksWithMediaType:AVMediaTypeVideo].count != 1 || [asset tracksWithMediaType:AVMediaTypeAudio].count == 0) { finish(nil, @"missing_or_ambiguous_tracks"); return; }
            dispatch_group_t group = dispatch_group_create();
            NSArray *videoKeys = @[@"naturalSize", @"nominalFrameRate", @"estimatedDataRate", @"formatDescriptions", @"timeRange"];
            NSArray *audioKeys = @[@"estimatedDataRate", @"formatDescriptions", @"timeRange"];
            NSMutableArray<AVAssetTrack *> *tracks = [NSMutableArray array];
            [tracks addObjectsFromArray:[asset tracksWithMediaType:AVMediaTypeVideo]]; [tracks addObjectsFromArray:[asset tracksWithMediaType:AVMediaTypeAudio]];
            for (AVAssetTrack *track in tracks) {
                dispatch_group_enter(group);
                NSArray *keys = [track.mediaType isEqualToString:AVMediaTypeVideo] ? videoKeys : audioKeys;
                [track loadValuesAsynchronouslyForKeys:keys completionHandler:^{ dispatch_group_leave(group); }];
            }
            dispatch_group_notify(group, queue, ^{
                if (finished || token.isCancelled) return;
                for (AVAssetTrack *track in tracks) {
                    NSArray *keys = [track.mediaType isEqualToString:AVMediaTypeVideo] ? videoKeys : audioKeys;
                    for (NSString *key in keys) {
                        NSError *error = nil;
                        AVKeyValueStatus status = [track statusOfValueForKey:key error:&error];
                        if (status != AVKeyValueStatusLoaded) {
                            DKVideoQualityLog(@"track_metadata_failed", nil, @{@"media_type": track.mediaType, @"key": key, @"status": @(status), @"error_domain": error.domain ?: @"none", @"error_code": @(error.code)});
                            finish(nil, @"track_metadata_unavailable"); return;
                        }
                    }
                }
                NSString *failure = nil; pendingProfile = DKProfileFromAsset(asset, &failure);
                if (!pendingProfile) { finish(nil, failure ?: @"media_metrics_unavailable"); return; }
                ready();
            });
        });
    }];
    return token;
}
