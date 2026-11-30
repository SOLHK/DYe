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
static NSArray *parse(id object, NSString **reason) {
    return DKOriginalParseResponse(encode(object), 200, workID, reason);
}
static NSMutableDictionary *singleEntry(void) {
    NSMutableDictionary *root = mutableSuccess();
    NSMutableDictionary *payload = root[@"data"];
    payload[@"video_list"] = [NSMutableArray arrayWithObject:[payload[@"video_list"][1] mutableCopy]];
    return root;
}

static void testShareIdentity(void) {
    NSString *expected = [@"https://www.douyin.com/video/" stringByAppendingString:workID];
    NSArray *good = @[
        expected,
        [expected stringByAppendingString:@"/?share_device_id=private&user_id=private#private"],
        [@"https://www.iesdouyin.com/share/video/" stringByAppendingFormat:@"%@/?region=CN", workID],
        [@"http://www.amemv.com/share/video/" stringByAppendingFormat:@"%@/", workID],
        [@"HTTPS://DOUYIN.COM/video/" stringByAppendingString:workID],
    ];
    for (NSString *URL in good) {
        expect([DKOriginalCanonicalShareURL(URL, workID) isEqualToString:expected], @"recognized share URL validates ID and removes private query/fragment");
    }
    NSArray *bad = @[
        @"", @"https://www.douyin.com/video/7533111941145840932", @"https://www.douyin.com/",
        @"https://v.douyin.com/ABC123/", // A short token is not proof of this work's ID.
        [@"https://www.douyin.com/note/" stringByAppendingString:workID],
        [@"https://evil.test/video/" stringByAppendingString:workID],
        [@"https://www.douyin.com.evil.test/video/" stringByAppendingString:workID],
        [@"https://user:secret@www.douyin.com/video/" stringByAppendingString:workID],
        [@"https://www.douyin.com:8080/video/" stringByAppendingString:workID],
        [@"https://www.douyin.com/video%2F" stringByAppendingString:workID],
        [@"https://www.douyin.com/video/../video/" stringByAppendingString:workID],
        [@"file:///video/" stringByAppendingString:workID],
        [@"https://www.douyin.com/video/" stringByAppendingFormat:@"%@/extra", workID],
        [expected stringByAppendingString:@"\nHeader: secret"],
    ];
    for (NSString *URL in bad) expect(DKOriginalCanonicalShareURL(URL, workID) == nil, @"unproven or hostile share URL rejected");
    expect(DKOriginalCanonicalShareURL(nil, workID) == nil, @"missing share evidence never synthesizes a URL");
    expect(DKOriginalCanonicalShareURL(expected, @"0000000000000000000") == nil, @"all-zero ID rejected");
    expect(DKOriginalCanonicalShareURL(expected, @"753311194114584093x") == nil, @"nondecimal ID rejected");
}

static void testObservedSuccess(void) {
    NSString *reason = @"must be reset";
    NSArray<DKOriginalVideoCandidate *> *items = DKOriginalParseResponse(fixture(@"original-interface-success.sanitized.json"), 200, workID, &reason);
    expect(items.count == 7 && reason == nil, @"real successful envelope returns seven media rows and skips the ad");
    DKOriginalVideoCandidate *best = items.firstObject;
    expect(best.profile.width == 3840 && best.profile.height == 2160 && best.profile.fps == 30, @"observed dimensions and fps retained as hints");
    expect(best.profile.bytes == 89225940 && best.profile.codec == 1, @"observed byte size and H265 label retained as hints");
    expect(best.profile.bitrate == 0 && best.profile.duration == 0, @"missing track bitrate/duration never fabricated");
    expect(!best.profile.measured && !best.profile.complete, @"label and successful URL are never reported as measured or complete");
    expect(best.profile.hasVideo == -1 && best.profile.hasAudio == -1 && best.profile.hdr == -1, @"audio/video/HDR evidence remains unknown until probe");
    expect([best.source isEqualToString:@"third_party"], @"third-party provenance remains explicit");
    expect([best.videoID isEqualToString:@"v0d00fg10000d25f7v7og65itv0df6ng"], @"media URI is preserved separately for native video identity checks");
    expect([best.profile.transcodeEvidence isEqualToString:@"interface_label_unverified"], @"原画 label is explicitly unverified");
    for (DKOriginalVideoCandidate *item in items) {
        NSString *URL = item.urls.firstObject;
        expect(![URL containsString:@"t.me"] && ![URL containsString:@"douyinpic.com"], @"ads and covers never enter candidates");
    }
    NSArray *second = DKOriginalParseResponse(fixture(@"original-interface-second-success.sanitized.json"), 200, @"7712752008243072291", &reason);
    // The captured response has seven rows: one ad and SIX distinct media URLs.
    // Two 720p and two 576p entries are different codecs, not duplicate URLs.
    expect(second.count == 6, @"second live response contains six media candidates after removing one ad");
    DKOriginalVideoCandidate *secondBest = second.firstObject;
    expect(secondBest.profile.width == 1920 && secondBest.profile.height == 1380, @"nonstandard aspect ratio remains exact");
}

static void testEnvelopeFailures(void) {
    NSString *reason = nil;
    expect(DKOriginalParseResponse(fixture(@"original-interface-empty-url.json"), 400, workID, &reason).count == 0 && [reason isEqual:@"interface_http_400"], @"observed HTTP400 is a native-fallback result");
    expect(DKOriginalParseResponse(fixture(@"original-interface-invalid-id.json"), 502, workID, &reason).count == 0 && [reason isEqual:@"interface_http_502"], @"observed HTTP502 is a native-fallback result");
    expect(DKOriginalParseResponse([@"<html>Bad gateway</html>" dataUsingEncoding:NSUTF8StringEncoding], 200, workID, &reason).count == 0, @"HTML masquerading as HTTP200 rejected");
    expect(DKOriginalParseResponse([NSData data], 200, workID, &reason).count == 0, @"empty body rejected");
    expect(DKOriginalParseResponse([NSMutableData dataWithLength:1024 * 1024 + 1], 200, workID, &reason).count == 0, @"oversized body rejected");
    expect(parse(@[], &reason).count == 0, @"array root rejected");
    NSMutableDictionary *root = mutableSuccess();
    root[@"code"] = @NO;
    expect(parse(root, &reason).count == 0, @"Boolean false is not success code zero");
    root[@"code"] = @500;
    expect(parse(root, &reason).count == 0, @"application error rejects even HTTP200");
    root = mutableSuccess();
    root[@"data"][@"media_type"] = @"image";
    expect(parse(root, &reason).count == 0, @"image payload rejected");
    root = mutableSuccess();
    root[@"data"][@"video_id"] = workID;
    expect(parse(root, &reason).count == 0, @"numeric work ID is not the observed v0d media URI field");
    root = mutableSuccess();
    [root[@"data"] removeObjectForKey:@"video_list"];
    expect(parse(root, &reason).count == 0, @"generic video/url/video_url aliases cannot bypass missing video_list");
    root = mutableSuccess();
    root[@"data"][@"video_list"] = @[@"https://example.invalid/video.mp4"];
    expect(parse(root, &reason).count == 0, @"unknown list entry schema rejected");
    root = mutableSuccess();
    NSMutableArray *tooMany = [NSMutableArray array];
    for (NSUInteger i = 0; i < 65; i++) [tooMany addObject:root[@"data"][@"video_list"][1]];
    root[@"data"][@"video_list"] = tooMany;
    expect(parse(root, &reason).count == 0, @"candidate count bounded before probing");
}

static void testMediaOriginAndHints(void) {
    NSArray *badURLs = @[
        @"https://t.me/DouYinHook",
        @"https://127.0.0.1/video/tos/clip.mp4",
        @"https://169.254.169.254/video/tos/clip.mp4",
        @"https://evil.test/video/tos/clip.mp4",
        @"https://v11-weba.douyinvod.com.evil.test/video/tos/clip.mp4",
        @"https://user:secret@v11-weba.douyinvod.com/video/tos/clip.mp4",
        @"https://v11-weba.douyinvod.com:8080/video/tos/clip.mp4",
        @"http://v11-weba.douyinvod.com/video/tos/clip.mp4",
        @"https://v11-weba.douyinvod.com/video/tos/cover.jpg",
        @"https://v11-weba.douyinvod.com/video/tos/clip.m3u8",
        @"https://v11-weba.douyinvod.com/video/tos/clip.mpd",
        @"https://v11-weba.douyinvod.com/video/tos/clip.m4s",
        @"https://v11-weba.douyinvod.com/video/tos/watermark/clip.mp4",
        @"https://v11-weba.douyinvod.com/video/tos/clip.mp4?mime_type=image_jpeg",
        @"https://v11-weba.douyinvod.com/video/tos/clip.mp4?mime_type=video_mp4&mime_type=image_jpeg",
        @"https://v11-weba.douyinvod.com/video/tos/clip.mp4?redirect=https%3A%2F%2Fevil.test",
        @"https://www.douyin.com/aweme/v1/play/?video_id=v0d00fg10000different000000000&is_play_url=1",
        @"https://www.douyin.com/aweme/v1/playwm/?video_id=v0d00fg10000d25f7v7og65itv0df6ng&is_play_url=1",
    ];
    NSString *reason = nil;
    for (NSString *URL in badURLs) {
        NSMutableDictionary *root = singleEntry();
        root[@"data"][@"video_list"][0][@"url"] = URL;
        expect(parse(root, &reason).count == 0, @"unsupported origin, redirect, artwork, watermark or split stream rejected");
    }
    NSArray *badHints = @[
        @{@"level": @"原画 4K"}, @{@"level": @"原画 99999x2160"}, @{@"level": @"播放量: 19925"},
        @{@"fps": @"30fps"}, @{@"fps": @"nan"}, @{@"fps": @(-1)}, @{@"fps": @2000},
        @{@"size": @(-1)}, @{@"size": @1.5}, @{@"size": @NO}, @{@"size": @"89225940"},
        @{@"video_size": @"89.23 MB · unknown"},
    ];
    for (NSDictionary *override in badHints) {
        NSMutableDictionary *root = singleEntry();
        [root[@"data"][@"video_list"][0] addEntriesFromDictionary:override];
        expect(parse(root, &reason).count == 0, @"malformed/unobserved hint values do not create a video candidate");
    }
    NSMutableDictionary *root = singleEntry();
    NSMutableArray *list = root[@"data"][@"video_list"];
    [list addObject:[list.firstObject mutableCopy]];
    expect(parse(root, &reason).count == 1, @"duplicate signed URL is probed once");
    root = singleEntry();
    root[@"data"][@"video_list"][0][@"fps"] = @29.97;
    DKOriginalVideoCandidate *fractional = parse(root, &reason).firstObject;
    expect(fractional.profile.fps == 29.97, @"fractional frame-rate hint is not truncated");
}

int main(void) {
    @autoreleasepool {
        @try {
            testShareIdentity();
            testObservedSuccess();
            testEnvelopeFailures();
            testMediaOriginAndHints();
            printf("PASS original-video protocol: %lu assertions\n", (unsigned long)checks);
            return 0;
        } @catch (NSException *exception) {
            fprintf(stderr, "FAIL original-video protocol: %s\n", exception.reason.UTF8String);
            return 1;
        }
    }
}
