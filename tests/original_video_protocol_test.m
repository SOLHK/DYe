#import <Foundation/Foundation.h>
#import "DKOriginalVideoService.h"
#include <stdio.h>

// Production protocol AND model implementations are linked unchanged; no UIKit,
// private host classes, live network, or application account data is required.

static NSUInteger checks;
static NSString *const workID = @"7533111941145840931";
static void expect(BOOL condition, NSString *message) {
    checks++;
    if (!condition) @throw [NSException exceptionWithName:@"ProtocolRegression" reason:message userInfo:nil];
}
static NSData *fixture(NSString *name) {
    NSData *data = [NSData dataWithContentsOfFile:[@"tests/fixtures/" stringByAppendingString:name]];
    expect(data.length > 0, [@"fixture exists: " stringByAppendingString:name]);
    return data;
}
static NSMutableDictionary *mutableSuccess(void) {
    return [NSJSONSerialization JSONObjectWithData:fixture(@"original-interface-success.sanitized.json")
                                           options:NSJSONReadingMutableContainers error:NULL];
}
static NSData *encode(id object) {
    return [NSJSONSerialization dataWithJSONObject:object options:0 error:NULL];
}
static NSArray<DKOriginalVideoCandidate *> *parse(id object, NSString **reason) {
    return DKOriginalParseResponse(encode(object), 200, workID, reason);
}

static void testShareIdentityAndQualityParams(void) {
    NSString *expectedVideo = [@"https://www.douyin.com/video/" stringByAppendingString:workID];
    NSString *expectedNote = [@"https://www.douyin.com/note/" stringByAppendingString:workID];
    NSArray *goodVideos = @[
        expectedVideo,
        [expectedVideo stringByAppendingString:@"/?share_device_id=private&user_id=private#private"],
        [@"https://www.iesdouyin.com/share/video/" stringByAppendingFormat:@"%@/?region=CN", workID],
        [@"http://www.amemv.com/share/video/" stringByAppendingFormat:@"%@/", workID],
        [@"HTTPS://DOUYIN.COM/video/" stringByAppendingString:workID],
    ];
    for (NSString *URL in goodVideos) {
        expect([DKOriginalCanonicalShareURL(URL, workID) isEqualToString:expectedVideo], @"recognized video share URL validates ID and removes private query/fragment");
    }
    NSString *modal = [@"https://www.douyin.com/?modal_id=" stringByAppendingString:workID];
    expect([DKOriginalCanonicalShareURL(modal, workID) isEqualToString:expectedVideo], @"matching modal_id is canonicalized");
    expect(DKOriginalCanonicalShareURL([modal stringByAppendingFormat:@"&modal_id=%@", workID], workID) == nil,
           @"duplicate modal_id is rejected");
    NSArray *goodNotes = @[
        expectedNote,
        [@"https://www.douyin.com/slides/" stringByAppendingFormat:@"%@/?from=share", workID],
        [@"https://www.iesdouyin.com/share/note/" stringByAppendingFormat:@"%@/?region=CN", workID],
        [@"https://www.iesdouyin.com/share/slides/" stringByAppendingFormat:@"%@/", workID],
    ];
    for (NSString *URL in goodNotes) {
        expect([DKOriginalCanonicalShareURL(URL, workID) isEqualToString:expectedNote], @"recognized gallery/LivePhoto note share URL canonicalizes cleanly");
    }
    NSArray *bad = @[
        @"", @"https://www.douyin.com/video/7533111941145840932", @"https://www.douyin.com/",
        @"https://v.douyin.com/ABC123/",
        [@"https://evil.test/video/" stringByAppendingString:workID],
        [@"https://www.douyin.com.evil.test/video/" stringByAppendingString:workID],
        [@"https://user:secret@www.douyin.com/video/" stringByAppendingString:workID],
        [@"https://www.douyin.com:8080/video/" stringByAppendingString:workID],
        [@"https://www.douyin.com/video%2F" stringByAppendingString:workID],
        [@"https://www.douyin.com/video/../video/" stringByAppendingString:workID],
        [@"https://www.douyin.com.example.invalid/video/" stringByAppendingString:workID],
        [@"file:///video/" stringByAppendingString:workID],
        [@"https://www.douyin.com/video/" stringByAppendingFormat:@"%@/extra", workID],
        [expectedVideo stringByAppendingString:@"\nHeader: secret"],
    ];
    for (NSString *URL in bad) expect(DKOriginalCanonicalShareURL(URL, workID) == nil, @"unproven or hostile share URL rejected");
    expect(DKOriginalCanonicalShareURL(nil, workID) == nil, @"missing share evidence never synthesizes a URL");
    expect(DKOriginalCanonicalShareURL(expectedVideo, @"0000000000000000000") == nil, @"all-zero ID rejected");
    expect(DKOriginalCanonicalShareURL(expectedVideo, @"753311194114584093x") == nil, @"nondecimal ID rejected");

    for (NSString *tier in @[@"origin", @"1080p", @"720p", @"540p", @"480p", @"ORIGIN", @" 1080P "]) {
        BOOL ok = NO;
        NSString *norm = DKOriginalNormalizeQualityParam(tier, &ok);
        expect(ok && norm.length > 0, @"supported quality parameter normalized");
    }
    BOOL defaultOk = NO;
    expect(DKOriginalNormalizeQualityParam(nil, &defaultOk) == nil && defaultOk, @"nil quality selects default regular tier");
    expect(DKOriginalNormalizeQualityParam(@"", &defaultOk) == nil && defaultOk, @"empty quality selects default regular tier");
    for (NSString *badTier in @[@"4k", @"origin&evil=1", @"2160p", @"auto"]) {
        BOOL ok = YES;
        expect(DKOriginalNormalizeQualityParam(badTier, &ok) == nil && !ok, @"unsupported quality parameter rejected");
    }
}

static void testObservedVideoGalleryAndLivePhotoSuccess(void) {
    NSString *reason = @"must be reset";
    DKOriginalParsedMedia *media = DKOriginalParseMediaResponse(fixture(@"original-interface-success.sanitized.json"), 200, workID, &reason);
    expect(media != nil && reason == nil, @"real parse.lxin.us.ci video envelope parses cleanly");
    expect([media.author isEqualToString:@"测试创作者"] && [media.uid isEqualToString:@"1585076581"], @"author & UID extracted");
    expect([media.signatureText isEqualToString:@"原画测试签名"] && media.likeCount == 19925, @"signature & like count extracted");
    expect([media.publishTime isEqualToString:@"2026-12-09 20:15:00"] && [media.title isEqualToString:@"4K 原画测试样本"], @"time & title extracted");
    expect(media.avatarURL.length > 0 && media.coverURL.length > 0 && media.musicURL.length > 0, @"avatar, cover & background music extracted");
    expect(!media.isGallery && media.videoCandidates.count == 1, @"video response produces one direct candidate");

    NSArray<DKOriginalVideoCandidate *> *items = DKOriginalParseResponse(fixture(@"original-interface-success.sanitized.json"), 200, workID, &reason);
    expect(items.count == 1 && reason == nil, @"DKOriginalParseResponse returns video candidate");
    DKOriginalVideoCandidate *best = items.firstObject;
    expect(best.profile.width == 3840 && best.profile.height == 2160, @"observed dimensions retained as hints");
    expect(best.profile.bytes == 89225940, @"observed byte size retained as hint");
    expect(best.profile.bitrate == 0 && best.profile.duration == 0, @"missing track bitrate/duration never fabricated");
    expect(!best.profile.measured && !best.profile.complete, @"API metadata is never reported as measured or complete");
    expect(best.profile.hasVideo == -1 && best.profile.hasAudio == -1 && best.profile.hdr == -1, @"audio/video/HDR evidence remains unknown until AVAsset probe");
    expect([best.source isEqualToString:@"third_party"] && [best.gearName isEqualToString:@"origin"], @"third-party origin provenance explicit");
    expect([best.videoID isEqualToString:@"v0d00fg10000d25f7v7og65itv0df6ng"], @"video_id extracted when present on URL");
    expect(![best.urls.firstObject containsString:@"t.me"], @"channel link never enters candidates");

    NSArray<DKOriginalVideoCandidate *> *second = DKOriginalParseResponse(fixture(@"original-interface-second-success.sanitized.json"), 200, @"7712752008243072291", &reason);
    expect(second.count == 1, @"direct zjcdn URL without video_id query parameter parses cleanly");
    DKOriginalVideoCandidate *secondBest = second.firstObject;
    expect(secondBest.profile.width == 1920 && secondBest.profile.height == 1380 && [secondBest.videoID isEqualToString:@""], @"unbound zjcdn candidate awaits native baseline verification");

    // Gallery (图集) + LivePhoto (实况图) payload verification
    NSMutableDictionary *galleryRoot = mutableSuccess();
    galleryRoot[@"data"][@"url"] = @"当前为图文解析，共2张图片";
    galleryRoot[@"data"][@"size"] = @0;
    galleryRoot[@"data"][@"images"] = @[
        @"https://p3-sign.douyinpic.com/tos-cn-i-0813/gallery-1.jpeg",
        @{
            @"url": @"https://p3-sign.douyinpic.com/tos-cn-i-0813/live-2.jpeg",
            @"live_photo": @"https://v5-dy-ov-experiment.zjcdn.com/redacted/6939878b/video/tos/cn/tos-cn-v-0015c001/live-clip-2/"
        }
    ];
    DKOriginalParsedMedia *gallery = DKOriginalParseMediaResponse(encode(galleryRoot), 200, workID, &reason);
    expect(gallery != nil && gallery.isGallery && gallery.hasLivePhotos && gallery.imageURLs.count == 2, @"gallery + LivePhoto response parsed");
    expect([gallery.liveVideoURLs[0] isEqualToString:@""] && gallery.liveVideoURLs[1].length > 0, @"LivePhoto clip paired accurately by index");
    expect(DKOriginalParseResponse(encode(galleryRoot), 200, workID, &reason).count == 0 && [reason isEqualToString:@"interface_not_video"], @"video-only caller cleanly receives interface_not_video for gallery");
    NSArray *entries = galleryRoot[@"data"][@"images"];
    galleryRoot[@"data"][@"images"] = @[@"https://example.invalid/missing.jpg", entries[1]];
    gallery = DKOriginalParseMediaResponse(encode(galleryRoot), 200, workID, &reason);
    expect(gallery.imageURLs.count == 2 && gallery.imageURLs[0].length == 0 &&
           gallery.liveVideoURLs[1].length > 0, @"rejected image URL cannot shift the following LivePhoto index");
}

static void testEnvelopeAndOriginFailures(void) {
    NSString *reason = nil;
    expect(DKOriginalParseResponse(fixture(@"original-interface-empty-url.json"), 400, workID, &reason).count == 0 && [reason isEqual:@"interface_http_400"], @"HTTP400 triggers native fallback");
    expect(DKOriginalParseResponse(fixture(@"original-interface-invalid-id.json"), 200, workID, &reason).count == 0 && [reason isEqual:@"interface_error_code"], @"HTTP200 with code:400 triggers native fallback");
    expect(DKOriginalParseResponse(fixture(@"original-interface-invalid-id.json"), 502, workID, &reason).count == 0 && [reason isEqual:@"interface_http_502"], @"HTTP502 triggers native fallback");
    expect(DKOriginalParseResponse([@"<html>Bad gateway</html>" dataUsingEncoding:NSUTF8StringEncoding], 200, workID, &reason).count == 0, @"HTML masquerading as HTTP200 rejected");
    expect(DKOriginalParseResponse([NSData data], 200, workID, &reason).count == 0, @"empty body rejected");
    expect(DKOriginalParseResponse([NSMutableData dataWithLength:1024 * 1024 + 1], 200, workID, &reason).count == 0, @"oversized body rejected");
    expect(parse(@[], &reason).count == 0, @"array root rejected");

    NSMutableDictionary *root = mutableSuccess();
    root[@"code"] = @NO;
    expect(parse(root, &reason).count == 0, @"Boolean is not code 200");
    root[@"code"] = @0;
    expect(parse(root, &reason).count == 0, @"legacy code 0 rejected on code:200 contract");

    NSArray *badURLs = @[
        @"https://t.me/LxinDev",
        @"https://127.0.0.1/video/tos/clip.mp4",
        @"https://169.254.169.254/video/tos/clip.mp4",
        @"https://evil.test/video/tos/clip.mp4",
        @"https://v5-dy-ov-experiment.zjcdn.com.evil.test/video/tos/clip.mp4",
        @"https://user:secret@v5-dy-ov-experiment.zjcdn.com/video/tos/clip.mp4",
        @"https://v5-dy-ov-experiment.zjcdn.com:8080/video/tos/clip.mp4",
        @"http://v5-dy-ov-experiment.zjcdn.com/video/tos/clip.mp4",
        @"https://v5-dy-ov-experiment.zjcdn.com/video/tos/cover.jpg",
        @"https://v5-dy-ov-experiment.zjcdn.com/video/tos/clip.m3u8",
        @"https://v5-dy-ov-experiment.zjcdn.com/video/tos/clip.mpd",
        @"https://v5-dy-ov-experiment.zjcdn.com/video/tos/clip.m4s",
        @"https://v5-dy-ov-experiment.zjcdn.com/video/tos/watermark/clip.mp4",
        @"https://v5-dy-ov-experiment.zjcdn.com/video/tos/clip.mp4?mime_type=image_jpeg",
        @"https://v5-dy-ov-experiment.zjcdn.com/video/tos/clip.mp4?redirect=https%3A%2F%2Fevil.test",
        @"https://www.douyin.com/aweme/v1/playwm/?video_id=v0d00fg10000d25f7v7og65itv0df6ng&is_play_url=1",
    ];
    for (NSString *URL in badURLs) {
        NSMutableDictionary *bad = mutableSuccess();
        bad[@"data"][@"url"] = URL;
        expect(parse(bad, &reason).count == 0, @"unsupported origin, redirect, artwork, watermark or split stream rejected");
    }
}

int main(void) {
    @autoreleasepool {
        @try {
            testShareIdentityAndQualityParams();
            testObservedVideoGalleryAndLivePhotoSuccess();
            testEnvelopeAndOriginFailures();
            printf("PASS original-video protocol: %lu assertions\n", (unsigned long)checks);
            return 0;
        } @catch (NSException *exception) {
            fprintf(stderr, "FAIL original-video protocol: %s\n", exception.reason.UTF8String);
            return 1;
        }
    }
}
