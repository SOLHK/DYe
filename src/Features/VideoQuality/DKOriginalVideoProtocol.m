// Protocol observed against the configured service on 2026-11-30.
// API labels are hints; only DKOriginalProbeURL may turn them into measurements.
#import "DKOriginalVideoService.h"
#import <CoreFoundation/CoreFoundation.h>
#include <math.h>

static BOOL DKOriginalIsAwemeID(NSString *value) {
    if (![value isKindOfClass:NSString.class] || value.length < 15 || value.length > 22) return NO;
    BOOL nonzero = NO;
    for (NSUInteger i = 0; i < value.length; i++) {
        unichar c = [value characterAtIndex:i];
        if (c < '0' || c > '9') return NO;
        nonzero |= c != '0';
    }
    return nonzero;
}

static BOOL DKOriginalHasUnsafeURLCharacters(NSString *value) {
    if ([value rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) return YES;
    return [value rangeOfString:@"\\"].location != NSNotFound;
}

NSString *DKOriginalCanonicalShareURL(NSString *shareURL, NSString *awemeID) {
    if (!DKOriginalIsAwemeID(awemeID) || ![shareURL isKindOfClass:NSString.class] ||
        shareURL.length == 0 || shareURL.length > 4096 || DKOriginalHasUnsafeURLCharacters(shareURL)) return nil;
    NSString *input = [shareURL stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSURLComponents *parts = [NSURLComponents componentsWithString:input];
    NSString *scheme = parts.scheme.lowercaseString;
    NSString *host = parts.host.lowercaseString;
    if (!parts.URL || (![@"https" isEqualToString:scheme] && ![@"http" isEqualToString:scheme]) ||
        parts.user != nil || parts.password != nil || parts.port != nil || parts.percentEncodedHost.length == 0 ||
        [parts.percentEncodedHost containsString:@"%"] || [parts.percentEncodedPath containsString:@"%"] ||
        [parts.percentEncodedPath containsString:@"//"]) return nil;

    // Short-link tokens do not prove the current work's identity. Without resolving a
    // trusted redirect to an ID-bearing share URL, leave this work on its native gear.
    BOOL web = [host isEqualToString:@"www.douyin.com"] || [host isEqualToString:@"douyin.com"];
    BOOL share = [host isEqualToString:@"www.iesdouyin.com"] || [host isEqualToString:@"iesdouyin.com"] ||
                 [host isEqualToString:@"www.amemv.com"] || [host isEqualToString:@"amemv.com"];
    if (!web && !share) return nil;
    NSString *path = parts.path;
    if ([path hasSuffix:@"/"]) path = [path substringToIndex:path.length - 1];
    NSString *prefix = web ? @"/video/" : @"/share/video/";
    if (![path hasPrefix:prefix]) return nil;
    NSString *pathID = [path substringFromIndex:prefix.length];
    if (!DKOriginalIsAwemeID(pathID) || ![pathID isEqualToString:awemeID]) return nil;
    // This canonical form is derived only AFTER the supplied public link proved the ID.
    // Tracking parameters, account/device fields and fragments never reach the service.
    return [@"https://www.douyin.com/video/" stringByAppendingString:pathID];
}

static BOOL DKOriginalJSONNumber(id value) {
    return [value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID();
}

static BOOL DKOriginalNumericHint(id value, double *output) {
    double number = 0;
    if (DKOriginalJSONNumber(value)) {
        number = [value doubleValue];
    } else if ([value isKindOfClass:NSString.class] && [value length] > 0 && [value length] <= 24) {
        NSScanner *scanner = [NSScanner scannerWithString:value];
        scanner.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        scanner.charactersToBeSkipped = nil;
        if (![scanner scanDouble:&number] || !scanner.isAtEnd) return NO;
    } else {
        return NO;
    }
    if (!isfinite(number)) return NO;
    if (output) *output = number;
    return YES;
}

static BOOL DKOriginalVideoURL(NSString *raw, NSString *videoID) {
    if (![raw isKindOfClass:NSString.class] || raw.length == 0 || raw.length > 16384 ||
        DKOriginalHasUnsafeURLCharacters(raw)) return NO;
    NSURLComponents *parts = [NSURLComponents componentsWithString:raw];
    NSString *host = parts.host.lowercaseString;
    NSString *path = parts.path.lowercaseString;
    if (!parts.URL || ![parts.scheme.lowercaseString isEqualToString:@"https"] ||
        parts.user != nil || parts.password != nil || (parts.port && parts.port.integerValue != 443) ||
        parts.fragment != nil || [parts.percentEncodedHost containsString:@"%"] ||
        [parts.percentEncodedPath.lowercaseString containsString:@"%2f"] ||
        [parts.percentEncodedPath.lowercaseString containsString:@"%5c"]) return NO;

    // Observed media origins only. Host suffix is boundary checked; IP literals,
    // artwork hosts, arbitrary hosts and service advertisements are never candidates.
    BOOL cdn = [host hasSuffix:@".douyinvod.com"] && host.length > @".douyinvod.com".length;
    BOOL play = [host isEqualToString:@"www.douyin.com"] && [path isEqualToString:@"/aweme/v1/play/"];
    if (!cdn && !play) return NO;
    if (cdn && [path rangeOfString:@"/video/tos/"].location == NSNotFound) return NO;
    for (NSString *word in @[@"playwm", @"watermark", @"thumbnail", @"/thumb", @"/cover", @"/image"]) {
        if ([path containsString:word]) return NO;
    }
    NSString *extension = path.pathExtension;
    if ([@[@"jpg", @"jpeg", @"png", @"webp", @"gif", @"avif", @"svg", @"m3u8", @"mpd", @"m4s"] containsObject:extension]) return NO;

    NSMutableDictionary<NSString *, NSString *> *query = [NSMutableDictionary dictionary];
    NSSet *playKeys = [NSSet setWithArray:@[@"aid", @"biz_sign", @"file_id", @"is_play_url", @"line", @"sign", @"source", @"video_id"]];
    for (NSURLQueryItem *item in parts.queryItems) {
        NSString *key = item.name.lowercaseString;
        if (query[key] != nil || [@[@"url", @"redirect", @"redirect_url", @"target", @"callback", @"watermark"] containsObject:key]) return NO;
        if (play && ![playKeys containsObject:key]) return NO;
        query[key] = item.value ?: @"";
    }
    if (cdn && query[@"mime_type"] && ![query[@"mime_type"] isEqualToString:@"video_mp4"]) return NO;
    if (play && (![query[@"video_id"] isEqualToString:videoID] || ![query[@"is_play_url"] isEqualToString:@"1"])) return NO;
    return YES;
}

NSArray<DKOriginalVideoCandidate *> *DKOriginalParseResponse(NSData *data, NSInteger status,
                                                           NSString *awemeID, NSString **reason) {
    if (reason) *reason = nil;
    if (!DKOriginalIsAwemeID(awemeID)) {
        if (reason) *reason = @"invalid_aweme_id";
        return @[];
    }
    if (status != 200) {
        if (reason) *reason = [NSString stringWithFormat:@"interface_http_%ld", (long)status];
        return @[];
    }
    if (![data isKindOfClass:NSData.class] || data.length == 0 || data.length > 1024 * 1024) {
        if (reason) *reason = @"interface_payload_size";
        return @[];
    }
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![root isKindOfClass:NSDictionary.class] || !DKOriginalJSONNumber(root[@"code"])) {
        if (reason) *reason = @"interface_schema";
        return @[];
    }
    if ([root[@"code"] doubleValue] != 0) {
        if (reason) *reason = @"interface_error_code";
        return @[];
    }
    id payload = root[@"data"];
    if (![payload isKindOfClass:NSDictionary.class] || ![payload[@"media_type"] isEqual:@"video"]) {
        if (reason) *reason = @"interface_not_video";
        return @[];
    }
    NSString *videoID = payload[@"video_id"];
    // Observed data.video_id is a MEDIA URI (v0d...), not the numeric aweme ID.
    // The service does not echo aweme_id; request identity is bound by the validated
    // share link and the request generation in the resolver, never by a fabricated field.
    if (![videoID isKindOfClass:NSString.class] ||
        !DKVideoIDIsValid(videoID.UTF8String, [videoID lengthOfBytesUsingEncoding:NSUTF8StringEncoding])) {
        if (reason) *reason = @"interface_video_id";
        return @[];
    }
    id list = payload[@"video_list"];
    if (![list isKindOfClass:NSArray.class] || [list count] == 0 || [list count] > 64) {
        if (reason) *reason = @"interface_video_list";
        return @[];
    }
    NSRegularExpression *dimensions = [NSRegularExpression regularExpressionWithPattern:@"^(?:原画[ ]+)?([1-9][0-9]{1,4})[x×]([1-9][0-9]{1,4})$" options:0 error:NULL];
    NSMutableArray<DKOriginalVideoCandidate *> *candidates = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (id entry in list) {
        if (![entry isKindOfClass:NSDictionary.class]) continue;
        NSString *URL = entry[@"url"];
        NSString *label = entry[@"level"];
        if (![label isKindOfClass:NSString.class] || label.length > 96 || !DKOriginalVideoURL(URL, videoID) || [seen containsObject:URL]) continue;
        NSTextCheckingResult *match = [dimensions firstMatchInString:label options:0 range:NSMakeRange(0, label.length)];
        if (!match) continue; // Also excludes the observed first-row t.me/play-count ad.
        NSInteger width = [[label substringWithRange:[match rangeAtIndex:1]] integerValue];
        NSInteger height = [[label substringWithRange:[match rangeAtIndex:2]] integerValue];
        if (width > 16384 || height > 16384) continue;
        double fps = 0;
        if (!DKOriginalNumericHint(entry[@"fps"], &fps) || fps <= 0 || fps > 1000) continue;
        if (!DKOriginalJSONNumber(entry[@"size"])) continue;
        double bytes = [entry[@"size"] doubleValue];
        if (!isfinite(bytes) || bytes <= 0 || bytes > 100000000000.0 || floor(bytes) != bytes) continue;
        NSString *sizeLabel = entry[@"video_size"];
        if (![sizeLabel isKindOfClass:NSString.class] || sizeLabel.length > 128) continue;
        NSInteger codec = [sizeLabel hasSuffix:@" · H.265"] ? 1 : ([sizeLabel hasSuffix:@" · H.264"] ? 0 : -1);
        if (codec < 0) continue;

        DKVideoQualityProfile *profile = [DKVideoQualityProfile new];
        profile.width = width;
        profile.height = height;
        profile.fps = fps;
        profile.bitrate = 0; // API does not provide an actual video-track bitrate.
        profile.codec = codec;
        profile.codecName = codec == 1 ? @"hevc" : @"h264";
        profile.hdr = -1;
        profile.duration = 0;
        profile.bytes = (long long)bytes;
        profile.hasVideo = -1;
        profile.hasAudio = -1;
        profile.measured = NO;
        profile.complete = NO;
        profile.transcodeEvidence = @"interface_label_unverified";
        DKOriginalVideoCandidate *candidate = [DKOriginalVideoCandidate new];
        candidate.urls = @[URL];
        candidate.source = @"third_party";
        candidate.gearName = label;
        candidate.videoID = videoID;
        candidate.profile = profile;
        [candidates addObject:candidate];
        [seen addObject:URL];
    }
    // Schedule measurement by advertised dimensions/fps only. A label saying 原画
    // never outranks a genuinely higher raster and never establishes provenance.
    [candidates sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(DKOriginalVideoCandidate *a, DKOriginalVideoCandidate *b) {
        long long areaA = (long long)a.profile.width * a.profile.height;
        long long areaB = (long long)b.profile.width * b.profile.height;
        if (areaA != areaB) return areaA > areaB ? NSOrderedAscending : NSOrderedDescending;
        if (a.profile.fps != b.profile.fps) return a.profile.fps > b.profile.fps ? NSOrderedAscending : NSOrderedDescending;
        return NSOrderedSame;
    }];
    if (candidates.count == 0 && reason) *reason = @"interface_no_valid_video_entry";
    return candidates;
}
