// Protocol observed against https://parse.lxin.us.ci/?url= on 2026-12-10.
// Supports video (视频), gallery (图集), LivePhoto (实况图) and background music (背景音乐).
// API labels/dimensions are hints only; DKOriginalProbeURL turns video streams into verified measurements.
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

NSString *DKOriginalNormalizeQualityParam(NSString *quality, BOOL *validOut) {
    if (quality == nil) {
        if (validOut) *validOut = YES;
        return nil;
    }
    if (![quality isKindOfClass:NSString.class]) {
        if (validOut) *validOut = NO;
        return nil;
    }
    NSString *trimmed = [[quality stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
    if (trimmed.length == 0) {
        if (validOut) *validOut = YES;
        return nil;
    }
    static NSSet<NSString *> *allowed;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        allowed = [NSSet setWithArray:@[@"origin", @"1080p", @"720p", @"540p", @"480p"]];
    });
    BOOL ok = [allowed containsObject:trimmed];
    if (validOut) *validOut = ok;
    return ok ? trimmed : nil;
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

    if (web && (path.length == 0 || [path isEqualToString:@"/discover"])) {
        NSString *modalID = nil;
        for (NSURLQueryItem *item in parts.queryItems) {
            if (![item.name isEqualToString:@"modal_id"]) continue;
            if (modalID || ![item.value isEqualToString:awemeID]) return nil;
            modalID = item.value;
        }
        return modalID ? [@"https://www.douyin.com/video/" stringByAppendingString:modalID] : nil;
    }

    NSArray<NSString *> *videoPrefixes = web ? @[@"/video/"] : @[@"/share/video/"];
    NSArray<NSString *> *notePrefixes = web ? @[@"/note/", @"/slides/"] : @[@"/share/note/", @"/share/slides/"];
    NSString *matchedPrefix = nil;
    BOOL isNotePath = NO;
    for (NSString *p in videoPrefixes) {
        if ([path hasPrefix:p]) { matchedPrefix = p; break; }
    }
    if (!matchedPrefix) {
        for (NSString *p in notePrefixes) {
            if ([path hasPrefix:p]) { matchedPrefix = p; isNotePath = YES; break; }
        }
    }
    if (!matchedPrefix) return nil;

    NSString *pathID = [path substringFromIndex:matchedPrefix.length];
    if (!DKOriginalIsAwemeID(pathID) || ![pathID isEqualToString:awemeID]) return nil;
    // Canonical public link stripped of all tracking query parameters and fragments.
    NSString *canonicalPrefix = isNotePath ? @"https://www.douyin.com/note/" : @"https://www.douyin.com/video/";
    return [canonicalPrefix stringByAppendingString:pathID];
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

static BOOL DKOriginalHTTPSComponents(NSString *raw, NSURLComponents **outParts,
                                      NSMutableDictionary<NSString *, NSString *> **outQuery) {
    if (![raw isKindOfClass:NSString.class] || raw.length == 0 || raw.length > 16384 ||
        DKOriginalHasUnsafeURLCharacters(raw)) return NO;
    NSURLComponents *parts = [NSURLComponents componentsWithString:raw];
    if (!parts.URL || ![parts.scheme.lowercaseString isEqualToString:@"https"] ||
        parts.user != nil || parts.password != nil || (parts.port && parts.port.integerValue != 443) ||
        parts.fragment != nil || parts.percentEncodedHost.length == 0 ||
        [parts.percentEncodedHost containsString:@"%"] ||
        [parts.percentEncodedPath.lowercaseString containsString:@"%2f"] ||
        [parts.percentEncodedPath.lowercaseString containsString:@"%5c"]) return NO;

    NSMutableDictionary<NSString *, NSString *> *query = [NSMutableDictionary dictionary];
    for (NSURLQueryItem *item in parts.queryItems) {
        NSString *key = item.name.lowercaseString;
        if (query[key] != nil || [@[@"url", @"redirect", @"redirect_url", @"target", @"callback", @"watermark"] containsObject:key]) {
            return NO;
        }
        query[key] = item.value ?: @"";
    }
    if (outParts) *outParts = parts;
    if (outQuery) *outQuery = query;
    return YES;
}

static BOOL DKOriginalHostMatchesSuffixes(NSString *host, NSArray<NSString *> *suffixes) {
    for (NSString *suffix in suffixes) {
        if ([host hasSuffix:suffix] && host.length > suffix.length) return YES;
    }
    return NO;
}

static BOOL DKOriginalVideoURL(NSString *raw, NSString *expectedVideoID, NSString **outVideoID) {
    if (outVideoID) *outVideoID = @"";
    NSURLComponents *parts = nil;
    NSMutableDictionary<NSString *, NSString *> *query = nil;
    if (!DKOriginalHTTPSComponents(raw, &parts, &query)) return NO;

    NSString *host = parts.host.lowercaseString;
    NSString *path = parts.path.lowercaseString;

    // Observed Douyin/ByteDance video CDN origins (including parse.lxin.us.ci's *.zjcdn.com & *.douyinvod.com).
    BOOL cdn = DKOriginalHostMatchesSuffixes(host, @[
        @".douyinvod.com", @".zjcdn.com", @".bytecdn.cn", @".toutiaovod.com", @".douyinstatic.com"
    ]);
    BOOL play = ([host isEqualToString:@"www.douyin.com"] || [host isEqualToString:@"aweme.snssdk.com"])
        && [path isEqualToString:@"/aweme/v1/play/"];
    if (!cdn && !play) return NO;
    if (cdn && [path rangeOfString:@"/video/tos/"].location == NSNotFound
        && [path rangeOfString:@"/obj/tos-"].location == NSNotFound) return NO;

    for (NSString *word in @[@"playwm", @"watermark", @"thumbnail", @"/thumb", @"/cover", @"/image", @"ies-music"]) {
        if ([path containsString:word]) return NO;
    }
    NSString *extension = path.pathExtension;
    if ([@[@"jpg", @"jpeg", @"png", @"webp", @"gif", @"avif", @"svg", @"m3u8", @"mpd", @"m4s", @"mp3", @"m4a", @"aac", @"wav"] containsObject:extension]) {
        return NO;
    }

    if (play) {
        NSSet *playKeys = [NSSet setWithArray:@[@"aid", @"biz_sign", @"file_id", @"is_play_url", @"line", @"ratio", @"sign", @"source", @"video_id"]];
        for (NSString *k in query) {
            if (![playKeys containsObject:k]) return NO;
        }
        if (![query[@"is_play_url"] isEqualToString:@"1"]) return NO;
    }
    if (cdn && query[@"mime_type"] && ![query[@"mime_type"] isEqualToString:@"video_mp4"]) return NO;

    NSString *queryVid = query[@"video_id"];
    if (play && !queryVid.length) return NO;
    if (queryVid.length) {
        if (!DKVideoIDIsValid(queryVid.UTF8String, [queryVid lengthOfBytesUsingEncoding:NSUTF8StringEncoding])) return NO;
        if (expectedVideoID.length && ![queryVid isEqualToString:expectedVideoID]) return NO;
        if (outVideoID) *outVideoID = queryVid;
    } else if (expectedVideoID.length) {
        if (outVideoID) *outVideoID = expectedVideoID;
    }
    return YES;
}

static BOOL DKOriginalImageURL(NSString *raw) {
    NSURLComponents *parts = nil;
    if (!DKOriginalHTTPSComponents(raw, &parts, NULL)) return NO;
    NSString *host = parts.host.lowercaseString;
    NSString *path = parts.path.lowercaseString;
    if (!DKOriginalHostMatchesSuffixes(host, @[
        @".douyinpic.com", @".byteimg.com", @".pstatp.com", @".douyinstatic.com", @".zjcdn.com", @".snssdk.com", @".amemv.com"
    ])) return NO;
    if ([path containsString:@"watermark"] || [path containsString:@"dy-water"]) return NO;
    NSString *ext = path.pathExtension;
    if ([@[@"mp4", @"mov", @"m3u8", @"mpd", @"m4s", @"mp3", @"m4a"] containsObject:ext]) return NO;
    return YES;
}

static BOOL DKOriginalAudioURL(NSString *raw) {
    NSURLComponents *parts = nil;
    if (!DKOriginalHTTPSComponents(raw, &parts, NULL)) return NO;
    NSString *host = parts.host.lowercaseString;
    return DKOriginalHostMatchesSuffixes(host, @[
        @".douyinstatic.com", @".douyinvod.com", @".zjcdn.com", @".bytecdn.cn", @".pstatp.com", @".snssdk.com", @".amemv.com"
    ]);
}

static NSString *DKOriginalTrimmedString(id value, NSUInteger maxLen) {
    if (![value isKindOfClass:NSString.class]) return @"";
    NSString *s = (NSString *)value;
    if (s.length > maxLen) s = [s substringToIndex:maxLen];
    return s;
}

static NSInteger DKOriginalQualityDimensionFloor(NSString *qualityLabel) {
    NSString *q = qualityLabel.lowercaseString;
    if ([q isEqualToString:@"1080p"]) return 1080;
    if ([q isEqualToString:@"720p"]) return 720;
    if ([q isEqualToString:@"540p"]) return 540;
    if ([q isEqualToString:@"480p"]) return 480;
    return 0;
}

DKOriginalParsedMedia *DKOriginalParseMediaResponse(NSData *data, NSInteger status,
                                                    NSString *awemeID, NSString **reason) {
    if (reason) *reason = nil;
    if (!DKOriginalIsAwemeID(awemeID)) {
        if (reason) *reason = @"invalid_aweme_id";
        return nil;
    }
    if (status != 200) {
        if (reason) *reason = [NSString stringWithFormat:@"interface_http_%ld", (long)status];
        return nil;
    }
    if (![data isKindOfClass:NSData.class] || data.length == 0 || data.length > 1024 * 1024) {
        if (reason) *reason = @"interface_payload_size";
        return nil;
    }
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![root isKindOfClass:NSDictionary.class] || !DKOriginalJSONNumber(root[@"code"])) {
        if (reason) *reason = @"interface_schema";
        return nil;
    }
    double code = [root[@"code"] doubleValue];
    if (code != 200.0) {
        if (reason) *reason = @"interface_error_code";
        return nil;
    }
    id payloadObj = root[@"data"];
    if (![payloadObj isKindOfClass:NSDictionary.class]) {
        if (reason) *reason = @"interface_schema";
        return nil;
    }
    NSDictionary *payload = (NSDictionary *)payloadObj;

    NSString *explicitVideoID = nil;
    if (payload[@"video_id"] != nil && payload[@"video_id"] != NSNull.null) {
        id rawVid = payload[@"video_id"];
        if (![rawVid isKindOfClass:NSString.class] ||
            !DKVideoIDIsValid([rawVid UTF8String], [rawVid lengthOfBytesUsingEncoding:NSUTF8StringEncoding])) {
            if (reason) *reason = @"interface_video_id";
            return nil;
        }
        explicitVideoID = rawVid;
    }

    DKOriginalParsedMedia *media = [DKOriginalParsedMedia new];
    media.author = DKOriginalTrimmedString(payload[@"author"], 256);
    if (DKOriginalJSONNumber(payload[@"uid"])) {
        long long uidVal = [payload[@"uid"] longLongValue];
        if (uidVal > 0) media.uid = [NSString stringWithFormat:@"%lld", uidVal];
    } else if ([payload[@"uid"] isKindOfClass:NSString.class]) {
        media.uid = DKOriginalTrimmedString(payload[@"uid"], 64);
    }
    media.signatureText = DKOriginalTrimmedString(payload[@"sign"], 1024);
    if ([payload[@"avatar"] isKindOfClass:NSString.class] && DKOriginalImageURL(payload[@"avatar"])) {
        media.avatarURL = payload[@"avatar"];
    }
    if (DKOriginalJSONNumber(payload[@"like"])) {
        double likes = [payload[@"like"] doubleValue];
        if (isfinite(likes) && likes >= 0 && likes <= 1e13 && floor(likes) == likes) {
            media.likeCount = (long long)likes;
        }
    }

    NSInteger width = 0, height = 0;
    if (payload[@"width"] != nil && payload[@"width"] != NSNull.null) {
        if (!DKOriginalJSONNumber(payload[@"width"])) {
            if (reason) *reason = @"interface_invalid_dimensions";
            return nil;
        }
        double w = [payload[@"width"] doubleValue];
        if (!isfinite(w) || w < 0 || w > 16384 || floor(w) != w) {
            if (reason) *reason = @"interface_invalid_dimensions";
            return nil;
        }
        width = (NSInteger)w;
    }
    if (payload[@"height"] != nil && payload[@"height"] != NSNull.null) {
        if (!DKOriginalJSONNumber(payload[@"height"])) {
            if (reason) *reason = @"interface_invalid_dimensions";
            return nil;
        }
        double h = [payload[@"height"] doubleValue];
        if (!isfinite(h) || h < 0 || h > 16384 || floor(h) != h) {
            if (reason) *reason = @"interface_invalid_dimensions";
            return nil;
        }
        height = (NSInteger)h;
    }
    media.width = width;
    media.height = height;
    media.quality = DKOriginalTrimmedString(payload[@"quality"], 32);

    long long sizeBytes = 0;
    if (payload[@"size"] != nil && payload[@"size"] != NSNull.null) {
        if (!DKOriginalJSONNumber(payload[@"size"])) {
            if (reason) *reason = @"interface_invalid_size";
            return nil;
        }
        double sz = [payload[@"size"] doubleValue];
        if (!isfinite(sz) || sz < 0 || sz > 100000000000.0 || floor(sz) != sz) {
            if (reason) *reason = @"interface_invalid_size";
            return nil;
        }
        sizeBytes = (long long)sz;
    }
    media.sizeBytes = sizeBytes;
    media.publishTime = DKOriginalTrimmedString(payload[@"time"], 64);
    media.title = DKOriginalTrimmedString(payload[@"title"], 2048);
    if ([payload[@"cover"] isKindOfClass:NSString.class] && DKOriginalImageURL(payload[@"cover"])) {
        media.coverURL = payload[@"cover"];
    }

    id musicObj = payload[@"music"];
    if ([musicObj isKindOfClass:NSDictionary.class]) {
        NSDictionary *music = (NSDictionary *)musicObj;
        NSString *mTitle = DKOriginalTrimmedString(music[@"title"], 256);
        NSString *mAuthor = DKOriginalTrimmedString(music[@"author"], 256);
        if (mTitle.length) media.musicTitle = mTitle;
        if (mAuthor.length) media.musicAuthor = mAuthor;
        if ([music[@"avatar"] isKindOfClass:NSString.class] && DKOriginalImageURL(music[@"avatar"])) {
            media.musicAvatarURL = music[@"avatar"];
        }
        if ([music[@"url"] isKindOfClass:NSString.class] && DKOriginalAudioURL(music[@"url"])) {
            media.musicURL = music[@"url"];
        }
    } else if ([musicObj isKindOfClass:NSString.class] && DKOriginalAudioURL(musicObj)) {
        media.musicURL = musicObj;
    }

    // Parse gallery (图集) & LivePhoto (实况图) entries from data.images (plus optional parallel live_photos / live_videos).
    NSMutableArray<NSString *> *imageURLs = [NSMutableArray array];
    NSMutableArray<NSString *> *liveVideoURLs = [NSMutableArray array];
    BOOL hasValidImage = NO;
    id rawImages = payload[@"images"];
    id rawParallelLive = [payload[@"live_photos"] isKindOfClass:NSArray.class] ? payload[@"live_photos"]
        : ([payload[@"live_videos"] isKindOfClass:NSArray.class] ? payload[@"live_videos"] : nil);
    if (rawImages != nil && rawImages != NSNull.null) {
        if (![rawImages isKindOfClass:NSArray.class] || [(NSArray *)rawImages count] > 64) {
            if (reason) *reason = @"interface_images_schema";
            return nil;
        }
        NSArray *imgArray = (NSArray *)rawImages;
        NSArray *parallelLive = [rawParallelLive isKindOfClass:NSArray.class] ? (NSArray *)rawParallelLive : nil;
        for (NSUInteger idx = 0; idx < imgArray.count; idx++) {
            id entry = imgArray[idx];
            NSString *imgURL = nil;
            NSString *liveURL = nil;
            if ([entry isKindOfClass:NSString.class]) {
                if (DKOriginalImageURL(entry)) imgURL = entry;
            } else if ([entry isKindOfClass:NSDictionary.class]) {
                NSDictionary *dict = (NSDictionary *)entry;
                for (NSString *ik in @[@"url", @"image", @"image_url", @"pic"]) {
                    if ([dict[ik] isKindOfClass:NSString.class] && DKOriginalImageURL(dict[ik])) {
                        imgURL = dict[ik];
                        break;
                    }
                }
                for (NSString *vk in @[@"live_photo", @"live_url", @"video_url", @"video", @"live", @"clip_url"]) {
                    if ([dict[vk] isKindOfClass:NSString.class] && DKOriginalVideoURL(dict[vk], nil, NULL)) {
                        liveURL = dict[vk];
                        break;
                    }
                }
            }
            if (!liveURL && parallelLive && idx < parallelLive.count) {
                id pEntry = parallelLive[idx];
                if ([pEntry isKindOfClass:NSString.class] && DKOriginalVideoURL(pEntry, nil, NULL)) {
                    liveURL = pEntry;
                }
            }
            hasValidImage |= imgURL.length > 0;
            // Preserve the album indices used by the native save items.
            [imageURLs addObject:imgURL ?: @""];
            [liveVideoURLs addObject:liveURL ?: @""];
        }
    }
    if (hasValidImage) {
        media.imageURLs = imageURLs;
        media.liveVideoURLs = liveVideoURLs;
    }

    // Parse direct video candidate(s): primary data.url from https://parse.lxin.us.ci/ + optional multi-tier video_list.
    NSMutableArray<DKOriginalVideoCandidate *> *candidates = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];

    id primaryURLObj = payload[@"url"];
    if ([primaryURLObj isKindOfClass:NSString.class] && [(NSString *)primaryURLObj length] > 0) {
        NSString *rawURL = (NSString *)primaryURLObj;
        NSString *extractedVid = @"";
        if (DKOriginalVideoURL(rawURL, explicitVideoID, &extractedVid)) {
            media.videoURL = rawURL;
            DKVideoQualityProfile *profile = [DKVideoQualityProfile new];
            NSInteger floorSide = DKOriginalQualityDimensionFloor(media.quality);
            profile.width = width > 0 ? width : floorSide;
            profile.height = height > 0 ? height : floorSide;
            double fps = 0;
            if (payload[@"fps"] != nil && payload[@"fps"] != NSNull.null) {
                if (!DKOriginalNumericHint(payload[@"fps"], &fps) || fps <= 0 || fps > 1000) {
                    if (reason) *reason = @"interface_invalid_fps";
                    return nil;
                }
                profile.fps = fps;
            }
            profile.bitrate = 0; // Measured strictly from actual AVAsset track via DKOriginalProbeURL.
            profile.codec = -1;
            profile.codecName = @"unknown";
            profile.hdr = -1;
            profile.duration = 0;
            profile.bytes = sizeBytes;
            profile.hasVideo = -1;
            profile.hasAudio = -1;
            profile.measured = NO;
            profile.complete = NO;
            profile.transcodeEvidence = @"interface_label_unverified";

            DKOriginalVideoCandidate *candidate = [DKOriginalVideoCandidate new];
            candidate.urls = @[rawURL];
            candidate.source = @"third_party";
            candidate.gearName = media.quality.length ? media.quality : @"origin";
            candidate.videoID = extractedVid ?: @"";
            candidate.profile = profile;
            [candidates addObject:candidate];
            [seen addObject:rawURL];
        } else if (imageURLs.count == 0) {
            // When images is empty, data.url must be a valid HTTPS Douyin video stream (not an ad/private/invalid link).
            if (reason) *reason = @"interface_no_valid_video_entry";
            return nil;
        }
    }

    id listObj = payload[@"video_list"];
    if (listObj != nil && listObj != NSNull.null) {
        if (![listObj isKindOfClass:NSArray.class] || [(NSArray *)listObj count] > 64) {
            if (reason) *reason = @"interface_video_list";
            return nil;
        }
        for (id entryObj in (NSArray *)listObj) {
            if (![entryObj isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *entry = (NSDictionary *)entryObj;
            NSString *entryURL = entry[@"url"];
            NSString *entryVid = @"";
            if (!DKOriginalVideoURL(entryURL, explicitVideoID, &entryVid) || [seen containsObject:entryURL]) continue;

            NSInteger ew = 0, eh = 0;
            if (DKOriginalJSONNumber(entry[@"width"]) && DKOriginalJSONNumber(entry[@"height"])) {
                double rw = [entry[@"width"] doubleValue], rh = [entry[@"height"] doubleValue];
                if (rw > 0 && rw <= 16384 && floor(rw) == rw && rh > 0 && rh <= 16384 && floor(rh) == rh) {
                    ew = (NSInteger)rw;
                    eh = (NSInteger)rh;
                }
            }
            NSString *tier = DKOriginalTrimmedString(entry[@"quality"] ?: entry[@"level"], 64);
            if ((ew <= 0 || eh <= 0) && tier.length) {
                NSInteger side = DKOriginalQualityDimensionFloor(tier);
                ew = side;
                eh = side;
            }
            double efps = 0;
            if (entry[@"fps"] != nil && entry[@"fps"] != NSNull.null) {
                if (!DKOriginalNumericHint(entry[@"fps"], &efps) || efps <= 0 || efps > 1000) continue;
            }
            long long ebytes = 0;
            if (entry[@"size"] != nil && entry[@"size"] != NSNull.null) {
                if (!DKOriginalJSONNumber(entry[@"size"])) continue;
                double b = [entry[@"size"] doubleValue];
                if (!isfinite(b) || b < 0 || b > 100000000000.0 || floor(b) != b) continue;
                ebytes = (long long)b;
            }

            DKVideoQualityProfile *profile = [DKVideoQualityProfile new];
            profile.width = ew;
            profile.height = eh;
            profile.fps = efps;
            profile.bytes = ebytes;
            profile.transcodeEvidence = @"interface_label_unverified";

            DKOriginalVideoCandidate *candidate = [DKOriginalVideoCandidate new];
            candidate.urls = @[entryURL];
            candidate.source = @"third_party";
            candidate.gearName = tier.length ? tier : @"origin";
            candidate.videoID = entryVid ?: @"";
            candidate.profile = profile;
            [candidates addObject:candidate];
            [seen addObject:entryURL];
        }
    }

    [candidates sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(DKOriginalVideoCandidate *a, DKOriginalVideoCandidate *b) {
        long long areaA = (long long)a.profile.width * a.profile.height;
        long long areaB = (long long)b.profile.width * b.profile.height;
        if (areaA != areaB) return areaA > areaB ? NSOrderedAscending : NSOrderedDescending;
        if (a.profile.fps != b.profile.fps) return a.profile.fps > b.profile.fps ? NSOrderedAscending : NSOrderedDescending;
        if (a.profile.bytes != b.profile.bytes) return a.profile.bytes > b.profile.bytes ? NSOrderedAscending : NSOrderedDescending;
        return NSOrderedSame;
    }];
    media.videoCandidates = candidates;

    if (candidates.count == 0 && !hasValidImage) {
        if (reason) *reason = @"interface_no_valid_video_entry";
        return nil;
    }
    return media;
}

NSArray<DKOriginalVideoCandidate *> *DKOriginalParseResponse(NSData *data, NSInteger status,
                                                           NSString *awemeID, NSString **reason) {
    NSString *parseReason = nil;
    DKOriginalParsedMedia *media = DKOriginalParseMediaResponse(data, status, awemeID, &parseReason);
    if (!media) {
        if (reason) *reason = parseReason;
        return @[];
    }
    if (media.videoCandidates.count == 0) {
        if (reason) *reason = @"interface_not_video";
        return @[];
    }
    if (reason) *reason = nil;
    return media.videoCandidates;
}
