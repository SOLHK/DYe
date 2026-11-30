#import <Foundation/Foundation.h>
#import "DKOriginalVideoService.h"
#import <CoreMedia/CoreMedia.h>
#include <math.h>
#include <stdio.h>

extern long long DKOriginalResponseSize(NSHTTPURLResponse *, BOOL);
extern NSInteger DKOriginalCodecForMediaSubtype(FourCharCode);
extern NSInteger DKOriginalPacketDisposition(CMSampleBufferRef);
BOOL DKVideoQualityWifiOnlyEnabled(void) { return NO; }
static NSUInteger checks;
static void expect(BOOL condition, NSString *message) {
    checks++;
    if (!condition) @throw [NSException exceptionWithName:@"ProbeRegression" reason:message userInfo:nil];
}
static NSHTTPURLResponse *headers(NSInteger code, NSDictionary *values) {
    return [[NSHTTPURLResponse alloc] initWithURL:[NSURL URLWithString:@"https://v11-weba.douyinvod.com/video/tos/fixture.mp4"] statusCode:code HTTPVersion:@"HTTP/1.1" headerFields:values];
}
static void testEntitySize(void) {
    expect(DKOriginalCodecForMediaSubtype(kCMVideoCodecType_H264) == 0 && DKOriginalCodecForMediaSubtype(0x61766333U) == 0, @"avc1 and avc3 classify as H264");
    expect(DKOriginalCodecForMediaSubtype(kCMVideoCodecType_HEVC) == 1 && DKOriginalCodecForMediaSubtype(0x68657631U) == 1, @"hvc1 and hev1 classify as HEVC");
    expect(DKOriginalCodecForMediaSubtype(0x61763031U) == -1, @"unsupported AV1 does not masquerade as HEVC");
    expect(DKOriginalResponseSize(headers(200, @{@"Content-Type": @"video/mp4", @"Content-Length": @"89225940"}), NO) == 89225940, @"HEAD returns actual media entity size");
    expect(DKOriginalResponseSize(headers(206, @{@"Content-Type": @"video/mp4", @"Content-Length": @"1", @"Content-Range": @"bytes 0-0/89225940"}), YES) == 89225940, @"Range uses total size rather than single-byte Content-Length");
    expect(DKOriginalResponseSize(headers(200, @{@"Content-Type": @"application/octet-stream", @"Content-Length": @"89225940"}), YES) == 89225940, @"ignored Range can supply full size before body is cancelled");
    NSArray *bad = @[
        @{@"Content-Type": @"video/mp4"},
        @{@"Content-Type": @"image/jpeg", @"Content-Length": @"1000"},
        @{@"Content-Type": @"text/html", @"Content-Length": @"1000"},
        @{@"Content-Type": @"video/mp4", @"Content-Length": @"-1"},
        @{@"Content-Type": @"video/mp4", @"Content-Length": @"0"},
        @{@"Content-Type": @"video/mp4", @"Content-Length": @"9999999999999999999999"},
        @{@"Content-Type": @"video/mp4", @"Content-Length": @"1000", @"Content-Encoding": @"gzip"},
    ];
    for (NSDictionary *value in bad) expect(DKOriginalResponseSize(headers(200, value), NO) == 0, @"unknown, nonmedia, or compressed entity size rejected");
    for (NSString *range in @[@"bytes 1-1/1000", @"bytes 0-100/1000", @"bytes 0-0/*", @"bytes 0-0/-1", @"bytes 0-0/0", @"bytes 0-0/1000junk"]) {
        expect(DKOriginalResponseSize(headers(206, @{@"Content-Type": @"video/mp4", @"Content-Length": @"1", @"Content-Range": range}), YES) == 0, @"malformed or mismatched Range rejected");
    }
    expect(DKOriginalResponseSize(headers(403, @{@"Content-Type": @"video/mp4", @"Content-Length": @"89225940"}), NO) == 0, @"error status cannot claim valid media size");
}
static void testControlMarkers(void) {
    expect(DKOriginalPacketDisposition(NULL) < 0, @"missing sample buffer is invalid");
    CMSampleTimingInfo timing = {kCMTimeZero, CMTimeMake(2, 30), kCMTimeInvalid};
    CMSampleBufferRef marker = NULL;
    OSStatus status = CMSampleBufferCreate(kCFAllocatorDefault, NULL, true, NULL, NULL, NULL, 0, 1, &timing, 0, NULL, &marker);
    expect(status == noErr && marker != NULL, @"Core Media creates a valid zero-sample control marker");
    expect(DKOriginalPacketDisposition(marker) == 0, @"ready control marker without EmptyMedia attachment is ignored");
    CMSampleBufferInvalidate(marker);
    expect(DKOriginalPacketDisposition(marker) < 0, @"invalidated control marker is rejected");
    CFRelease(marker);

    CMSampleTimingInfo untimed = {kCMTimeZero, kCMTimeInvalid, kCMTimeInvalid};
    marker = NULL;
    status = CMSampleBufferCreate(kCFAllocatorDefault, NULL, true, NULL, NULL, NULL, 0, 1, &untimed, 0, NULL, &marker);
    expect(status == noErr && marker != NULL, @"Core Media creates an untimed stream control marker");
    expect(DKOriginalPacketDisposition(marker) == 0, @"untimed zero-payload control marker is ignored without contributing coverage");
    CFRelease(marker);

    // A positive sample count cannot turn an empty media packet into a marker.
    size_t emptySize = 0;
    CMSampleBufferRef emptyPacket = NULL;
    status = CMSampleBufferCreate(kCFAllocatorDefault, NULL, true, NULL, NULL, NULL, 1, 1, &timing, 1, &emptySize, &emptyPacket);
    expect(status == noErr && emptyPacket != NULL, @"Core Media constructs the empty payload boundary case");
    expect(DKOriginalPacketDisposition(emptyPacket) < 0, @"positive sample count with zero payload remains invalid");
    CFRelease(emptyPacket);
}
static NSData *fixtureBytes(NSString *name) {
    NSString *text = [NSString stringWithContentsOfFile:[@"tests/fixtures/" stringByAppendingString:name] encoding:NSUTF8StringEncoding error:NULL];
    NSData *bytes = [[NSData alloc] initWithBase64EncodedString:text options:NSDataBase64DecodingIgnoreUnknownCharacters];
    expect(bytes.length > 0, @"real encoded media fixture decodes"); return bytes;
}
static DKVideoQualityProfile *probe(NSURL *URL, BOOL full, NSString **failure) {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block DKVideoQualityProfile *profile = nil; __block NSString *reason = nil; __block BOOL background = NO;
    DKOriginalVideoRequest *token = DKOriginalProbeURL(URL, full, ^(DKVideoQualityProfile *result, NSString *error) {
        profile = result; reason = error; background = !NSThread.isMainThread; dispatch_semaphore_signal(done);
    });
    long waited = dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC));
    if (waited) [token cancel];
    expect(waited == 0, @"real AVFoundation probe completes within test deadline");
    expect(background, @"probe completion never blocks main thread");
    if (!profile) fprintf(stderr, "PROBE failure reason=%s diagnostics=%s\n", (reason ?: @"none").UTF8String, DKVideoQualityDiagnostics().UTF8String);
    if (failure) *failure = reason; return profile;
}
static void testActualTracks(void) {
    NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"dye-probe-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    expect([NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:NULL], @"temporary fixture directory created");
    NSData *bytes = fixtureBytes(@"original-probe-fixture.mp4.base64");
    NSURL *file = [NSURL fileURLWithPath:[directory stringByAppendingPathComponent:@"complete.mp4"]];
    expect([bytes writeToURL:file atomically:YES], @"complete fixture saved");
    NSString *reason = nil;
    DKVideoQualityProfile *profile = probe(file, YES, &reason);
    expect(profile != nil && reason == nil && profile.measured && profile.complete,
        [NSString stringWithFormat:@"actual audio/video packet scan completes; reason=%@ profile=%@", reason ?: @"none", [profile diagnosticFields] ?: @{}]);
    expect(profile.width == 128 && profile.height == 72 && profile.codec == 0, @"measured 128x72 H264 matches independently generated fixture");
    expect(fabs(profile.fps - 30) < 0.05 && fabs(profile.duration - 2.0) < 0.1, @"sample count and track timing produce 30fps/2s");
    expect(profile.hasVideo == 1 && profile.hasAudio == 1 && profile.bitrate > 0 && profile.audioBitrate > 0, @"both actual compressed tracks have measured payload rates");
    expect(profile.bytes == (long long)bytes.length, @"file bytes come from actual filesystem");
    DKVideoQualityProfile *metadata = probe(file, NO, &reason);
    expect(metadata != nil && metadata.measured && !metadata.complete, @"metadata-only probe never claims full-file completeness");
    NSURL *truncated = [NSURL fileURLWithPath:[directory stringByAppendingPathComponent:@"truncated.mp4"]];
    expect([[bytes subdataWithRange:NSMakeRange(0, bytes.length * 2 / 3)] writeToURL:truncated atomically:YES], @"fixture truncated after valid faststart moov");
    expect(probe(truncated, YES, &reason) == nil && reason.length > 0, @"real truncated media never passes completeness");
    NSURL *silent = [NSURL fileURLWithPath:[directory stringByAppendingPathComponent:@"missing-audio.mp4"]];
    expect([fixtureBytes(@"original-probe-no-audio.mp4.base64") writeToURL:silent atomically:YES], @"missing-audio fixture saved");
    expect(probe(silent, YES, &reason) == nil && [reason isEqual:@"missing_or_ambiguous_tracks"], @"actual video-only stream rejected");
    expect(probe([NSURL URLWithString:@"https://127.0.0.1/private.mp4"], NO, &reason) == nil && [reason isEqual:@"probe_origin_rejected"], @"private endpoint rejected without network access");
    [NSFileManager.defaultManager removeItemAtPath:directory error:NULL];
}
int main(void) {
    @autoreleasepool {
        @try { testEntitySize(); testControlMarkers(); testActualTracks(); printf("PASS original-video probe: %lu assertions\n", (unsigned long)checks); return 0; }
        @catch (NSException *exception) { fprintf(stderr, "FAIL original-video probe: %s\n", exception.reason.UTF8String); return 1; }
    }
}
