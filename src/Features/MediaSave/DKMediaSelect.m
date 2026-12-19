#import "DKMediaSelect.h"
#import "DKKeys.h"
#import "DKOriginalVideoService.h"
#import <string.h>

static NSArray *DKArray(id value) { return [value isKindOfClass:NSArray.class] ? value : nil; }
static NSDictionary *DKDict(id value) { return [value isKindOfClass:NSDictionary.class] ? value : nil; }
static NSString *DKString(id value) { return [value isKindOfClass:NSString.class] ? value : nil; }
static long long DKInteger(id value) { return [value respondsToSelector:@selector(longLongValue)] ? [value longLongValue] : 0; }

#pragma mark - 地址

NSArray<NSString *> *DKSelectCleanURLs(NSArray *urls) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (id value in DKArray(urls)) {
        NSString *url = DKString(value);
        if (!url.length || [url containsString:@"watermark=1"] || [out containsObject:url]) continue;
        [out addObject:url];
    }
    return out;
}

NSString *DKSelectCodecOfKey(NSString *key) {
    for (NSString *codec in @[@"bytevc2", @"bytevc1", @"h264"]) {
        if ([key containsString:[NSString stringWithFormat:@"_%@_", codec]]) return codec;
    }
    return nil;
}

static NSString *DKPathOf(NSString *url) {
    NSString *path = [NSURL URLWithString:url].path ?: url;
    return path.lowercaseString;
}

// 图片模板：vvic 原图（.image）与服务端水印模板一律不用。
static BOOL DKImageURLUsable(NSString *url) {
    NSString *path = DKPathOf(url);
    if ([path hasSuffix:@".image"]) return NO;
    return ![url containsString:@"dy-water"] && ![url containsString:@"-download-webp"];
}

static NSInteger DKImageRank(NSString *url) {
    NSString *ext = DKPathOf(url).pathExtension;
    if ([ext isEqualToString:@"jpeg"] || [ext isEqualToString:@"jpg"]) return 0;
    if ([ext isEqualToString:@"heic"] || [ext isEqualToString:@"heif"] || [ext isEqualToString:@"png"]) return 1;
    if ([ext isEqualToString:@"webp"]) return 2;
    return 3;
}

static NSArray<NSString *> *DKSortedImageURLs(NSArray *urls) {
    NSMutableArray<NSString *> *usable = [NSMutableArray array];
    for (NSString *url in DKSelectCleanURLs(urls)) if (DKImageURLUsable(url)) [usable addObject:url];
    // 稳定排序：同一优先级内保持原有镜像顺序。
    NSMutableArray<NSString *> *sorted = [NSMutableArray array];
    for (NSInteger rank = 0; rank <= 3; rank++) {
        for (NSString *url in usable) if (DKImageRank(url) == rank) [sorted addObject:url];
    }
    return sorted;
}

NSArray<DKMediaCandidate *> *DKSelectImageCandidates(NSArray *urls, NSArray *free) {
    NSMutableArray<DKMediaCandidate *> *out = [NSMutableArray array];
    NSArray<NSString *> *freeURLs = DKSortedImageURLs(free);
    if (freeURLs.count) [out addObject:[DKMediaCandidate candidateWithURLs:freeURLs tag:@"watermark_free"]];
    NSArray<NSString *> *listURLs = DKSortedImageURLs(urls);
    if (listURLs.count) {
        NSString *tag = [NSString stringWithFormat:@"url_list.%@", DKPathOf(listURLs.firstObject).pathExtension];
        [out addObject:[DKMediaCandidate candidateWithURLs:listURLs tag:tag]];
    }
    return out;
}

NSArray<DKMediaCandidate *> *DKSelectPlainCandidates(NSArray *urls, NSString *tag) {
    NSArray<NSString *> *clean = DKSelectCleanURLs(urls);
    return clean.count ? @[[DKMediaCandidate candidateWithURLs:clean tag:tag]] : @[];
}

#pragma mark - 视频

static long long DKAddrArea(NSDictionary *addr, NSString *gear) {
    long long area = DKInteger(addr[@"w"]) * DKInteger(addr[@"h"]);
    if (area > 0) return area;
    long long side = gear.length ? DKVideoParseGearResolution(gear.UTF8String) : 0;
    if (side <= 0) side = DKInteger(gear);
    return side * side;
}

static DKVideoQualityProfile *DKSelectNativeProfile(NSDictionary *addr, NSDictionary *gear) {
    DKVideoQualityProfile *profile = [DKVideoQualityProfile new];
    profile.width = DKInteger(addr[@"w"]);
    profile.height = DKInteger(addr[@"h"]);
    profile.bytes = DKInteger(addr[@"bytes"]);
    profile.fps = [gear[@"fps"] respondsToSelector:@selector(doubleValue)] ? [gear[@"fps"] doubleValue] : 0;
    profile.bitrate = DKInteger(gear[@"bitrate"]);
    NSString *codec = DKSelectCodecOfKey(DKString(addr[@"key"]));
    profile.codec = gear[@"codec"] ? DKInteger(gear[@"codec"])
        : ([codec isEqualToString:@"h264"] ? 0 : ([codec isEqualToString:@"bytevc1"] ? 1 : -1));
    profile.codecName = profile.codec == 0 ? @"avc1" : (profile.codec == 1 ? @"hvc1" : @"unknown");
    profile.hdr = gear[@"hdr"] ? DKInteger(gear[@"hdr"]) : -1;
    profile.hasVideo = 1;
    // 完整音轨、时长及编码细节由共享远端探测及下载后验证确认。
    // format 是声明信息，不能当作已实测音轨存在/缺失。
    profile.hasAudio = -1;
    profile.measured = NO;
    return profile;
}

NSArray<DKMediaCandidate *> *DKSelectVideoCandidatesWithMode(NSDictionary *video, DKDownloadVideoCodecMode mode) {
    NSMutableArray<DKMediaCandidate *> *out = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    void (^add)(NSDictionary *, NSString *, NSDictionary *) = ^(NSDictionary *addr, NSString *tag, NSDictionary *gear) {
        NSArray<NSString *> *urls = DKSelectCleanURLs(addr[@"urls"]);
        if (!urls.count || [seen containsObject:urls.firstObject]) return;
        [seen addObject:urls.firstObject];
        DKMediaCandidate *candidate = [DKMediaCandidate candidateWithURLs:urls tag:tag];
        candidate.qualityProfile = DKSelectNativeProfile(addr, gear);
        candidate.declaredArea = DKAddrArea(addr, DKString(gear[@"gear"]));
        [out addObject:candidate];
    };

    // is_h265：0 为 H.264，1 为 bytevc1（标准 HEVC），2 为 bytevc2（相册不可解码）。
    NSMutableArray<NSDictionary *> *gears = [NSMutableArray array];
    for (id value in DKArray(video[@"bitrates"])) {
        NSDictionary *gear = DKDict(value);
        if ([DKString(gear[@"format"]).lowercaseString isEqualToString:@"dash"]) continue;
        NSDictionary *addr = DKDict(gear[@"addr"]);
        long long codec = DKInteger(gear[@"codec"]);
        if (!addr || codec < 0 || codec > 1) continue;
        if ([DKSelectCodecOfKey(DKString(addr[@"key"])) isEqualToString:@"bytevc2"]) continue;
        if (!DKSelectCleanURLs(addr[@"urls"]).count) continue;
        [gears addObject:gear];
    }
    [gears sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSString *ga = DKString(a[@"gear"]), *gb = DKString(b[@"gear"]);
        DKVideoGearMetric ma = {
            DKAddrArea(a[@"addr"], ga), DKInteger(a[@"bitrate"]), (int)DKInteger(a[@"codec"]), 1,
            (int)DKInteger(a[@"fps"]), (int)DKInteger(a[@"hdr"]), DKVideoGearIsOriginal(ga.UTF8String, DKInteger(a[@"qtype"])), 0, 0
        };
        DKVideoGearMetric mb = {
            DKAddrArea(b[@"addr"], gb), DKInteger(b[@"bitrate"]), (int)DKInteger(b[@"codec"]), 1,
            (int)DKInteger(b[@"fps"]), (int)DKInteger(b[@"hdr"]), DKVideoGearIsOriginal(gb.UTF8String, DKInteger(b[@"qtype"])), 0, 0
        };
        int cmp = DKVideoGearCompareForDownload(ma, mb, mode);
        return cmp < 0 ? NSOrderedAscending : (cmp > 0 ? NSOrderedDescending : NSOrderedSame);
    }];

    // 此处只构建原生候选。原画下载在任务开始时先调用共享解析器，
    // 通过实际媒体探测比较后再插入第三方候选；不再构造 ratio=default 直链。
    NSDictionary *h264 = DKDict(video[@"h264"]);
    NSDictionary *play = DKDict(video[@"play"]);
    NSString *playCodec = DKSelectCodecOfKey(DKString(play[@"key"]));
    BOOL playUsable = (play != nil && ![playCodec isEqualToString:@"bytevc2"]);
    NSString *h264Tag = h264 ? [NSString stringWithFormat:@"play_addr_h264 %lldx%lld", DKInteger(h264[@"w"]), DKInteger(h264[@"h"])] : nil;
    NSString *playTag = playUsable ? [NSString stringWithFormat:@"play_addr %@ %lldx%lld", playCodec ?: @"unknown", DKInteger(play[@"w"]), DKInteger(play[@"h"])] : nil;

    void (^addGear)(NSDictionary *) = ^(NSDictionary *gear) {
        NSDictionary *addr = gear[@"addr"];
        NSString *tag = [NSString stringWithFormat:@"%@ %lldx%lld %@", DKInteger(gear[@"codec"]) == 1 ? @"bytevc1" : @"h264",
                         DKInteger(addr[@"w"]), DKInteger(addr[@"h"]), DKString(gear[@"gear"]) ?: @""];
        add(addr, tag, gear);
    };

    if (mode == DKDownloadVideoCodecH264) {
        // 先排全部 H.264 档位与 play_addr_h264，缺失时再回退 H.265/play_addr。
        for (NSDictionary *gear in gears) if (DKInteger(gear[@"codec"]) == 0) addGear(gear);
        if (h264) add(h264, h264Tag, @{@"codec": @0});
        if (playUsable && [playCodec isEqualToString:@"h264"]) add(play, playTag, nil);
        for (NSDictionary *gear in gears) if (DKInteger(gear[@"codec"]) == 1) addGear(gear);
        if (playUsable) add(play, playTag, nil);
        return out;
    }

    if (mode == DKDownloadVideoCodecH265) {
        // 先排全部 H.265(ByteVC1) 档位，缺失时自动回退 H.264。
        for (NSDictionary *gear in gears) if (DKInteger(gear[@"codec"]) == 1) addGear(gear);
        if (playUsable && [playCodec isEqualToString:@"bytevc1"]) add(play, playTag, nil);
        for (NSDictionary *gear in gears) if (DKInteger(gear[@"codec"]) == 0) addGear(gear);
        if (h264) add(h264, h264Tag, @{@"codec": @0});
        if (playUsable) add(play, playTag, nil);
        return out;
    }

    for (NSDictionary *gear in gears) addGear(gear);
    if (h264) add(h264, h264Tag, @{@"codec": @0});
    if (playUsable) add(play, playTag, nil);
    // 通用 play/h264 字段也可能含有比 bitrateModels 更高的完整档位；参与同一排序。
    [out sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(DKMediaCandidate *a, DKMediaCandidate *b) {
        DKVideoQualityProfile *pa = a.qualityProfile, *pb = b.qualityProfile;
        DKVideoGearMetric ma = {a.declaredArea, pa.bitrate, (int)pa.codec, 1, (int)pa.fps, pa.hdr == 1, 0, 0, 0};
        DKVideoGearMetric mb = {b.declaredArea, pb.bitrate, (int)pb.codec, 1, (int)pb.fps, pb.hdr == 1, 0, 0, 0};
        int result = DKVideoGearCompareForDownload(ma, mb, mode);
        return result < 0 ? NSOrderedAscending : (result > 0 ? NSOrderedDescending : NSOrderedSame);
    }];
    return out;
}

NSArray<DKOriginalVideoCandidate *> *DKSelectNativeQualityCandidates(NSDictionary *video) {
    NSMutableArray<DKOriginalVideoCandidate *> *out = [NSMutableArray array];
    NSMapTable<DKOriginalVideoCandidate *, NSNumber *> *areas = [NSMapTable strongToStrongObjectsMapTable];
    NSMutableSet<NSString *> *seenURLs = [NSMutableSet set];
    BOOL hasSeparateDeclaration = NO;
    NSString *videoID = DKString(video[@"vid"]) ?: @"";
    for (DKMediaCandidate *selected in DKSelectVideoCandidatesWithMode(video, DKDownloadVideoCodecOriginalDirect)) {
        DKOriginalVideoCandidate *candidate = [DKOriginalVideoCandidate new];
        candidate.urls = selected.urls;
        candidate.source = @"native";
        candidate.videoID = videoID;
        candidate.gearName = selected.tag;
        candidate.profile = [selected.qualityProfile copy];
        [areas setObject:@(selected.declaredArea) forKey:candidate];
        [seenURLs addObject:candidate.urls.firstObject];
        [out addObject:candidate];
    }
    // Compatibility is a download concern. ByteVC2/raw-only/DASH higher native streams
    // still constrain whether a third-party replacement can be called an upgrade.
    for (id value in DKArray(video[@"bitrates"])) {
        NSDictionary *gear = DKDict(value);
        if (!gear) continue;
        NSDictionary *addr = DKDict(gear[@"addr"]);
        NSArray<NSString *> *urls = DKSelectCleanURLs(addr[@"urls"]);
        BOOL dashDeclaration = [DKString(gear[@"format"]).lowercaseString isEqualToString:@"dash"];
        if (!dashDeclaration && (!urls.count || [seenURLs containsObject:urls.firstObject])) continue;
        hasSeparateDeclaration |= dashDeclaration;
        DKOriginalVideoCandidate *candidate = [DKOriginalVideoCandidate new];
        candidate.urls = urls;
        candidate.source = @"native";
        candidate.videoID = videoID;
        candidate.gearName = DKString(gear[@"gear"]) ?: @"native_unclassified";
        candidate.profile = DKSelectNativeProfile(addr, gear);
        candidate.separateTracks = dashDeclaration;
        [areas setObject:@(DKAddrArea(addr, DKString(gear[@"gear"]))) forKey:candidate];
        if (urls.count) [seenURLs addObject:urls.firstObject];
        [out addObject:candidate];
    }
    if ([video[@"dashModelPresent"] boolValue] && !hasSeparateDeclaration) {
        DKOriginalVideoCandidate *unknown = [DKOriginalVideoCandidate new];
        unknown.source = @"native";
        unknown.videoID = videoID;
        unknown.gearName = @"native_dash_metadata_unknown";
        unknown.urls = @[];
        unknown.separateTracks = YES;
        // 保留未知 profile，禁止借完整 MP4 的低档指标填充该独立 DASH 模型。
        [areas setObject:@0 forKey:unknown];
        [out addObject:unknown];
    }
    [out sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(DKOriginalVideoCandidate *a, DKOriginalVideoCandidate *b) {
        DKVideoQualityProfile *pa = a.profile, *pb = b.profile;
        DKVideoGearMetric ma = {[[areas objectForKey:a] longLongValue], pa.bitrate, (int)pa.codec, 1, (int)pa.fps, pa.hdr == 1, 0, 0, 0};
        DKVideoGearMetric mb = {[[areas objectForKey:b] longLongValue], pb.bitrate, (int)pb.codec, 1, (int)pb.fps, pb.hdr == 1, 0, 0, 0};
        int result = DKVideoGearCompareForDownload(ma, mb, DKDownloadVideoCodecOriginalDirect);
        return result < 0 ? NSOrderedAscending : (result > 0 ? NSOrderedDescending : NSOrderedSame);
    }];
    return out;
}

DKVideoQualityProfile *DKSelectDeclaredFloor(DKVideoQualityProfile *declared, DKVideoQualityProfile *measured) {
    DKVideoQualityProfile *floor = [measured copy];
    if (!declared) return floor;
    if (declared.width > 0 && declared.height > 0) { floor.width = declared.width; floor.height = declared.height; }
    if (declared.fps > 0) floor.fps = declared.fps;
    if (declared.bitrate > 0) floor.bitrate = declared.bitrate;
    if (declared.hdr >= 0) floor.hdr = declared.hdr;
    if (declared.duration > 0) floor.duration = declared.duration;
    return floor;
}

NSString *DKSelectOriginalNativeFloorRejection(DKVideoQualityProfile *actual, NSArray<DKOriginalVideoCandidate *> *native) {
    for (DKOriginalVideoCandidate *candidate in native) {
        DKVideoQualityProfile *declared = candidate.profile;
        if (candidate.separateTracks && (declared.width <= 0 || declared.height <= 0 ||
            !isfinite(declared.fps) || declared.fps <= 0 || declared.bitrate <= 0 ||
            (declared.hdr != 0 && declared.hdr != 1))) return @"native_separate_track_metadata_incomplete";
    }
    for (DKOriginalVideoCandidate *candidate in native) {
        DKVideoQualityProfile *floor = DKSelectDeclaredFloor(candidate.profile, actual);
        NSString *reason = DKOriginalQualityRejection(actual, floor, YES);
        if (reason) return reason;
    }
    return nil;
}

NSString *DKSelectDownloadedVideoRejection(DKVideoQualityProfile *actual, DKMediaCandidate *candidate,
                                           DKVideoQualityProfile *baseline, NSArray<DKOriginalVideoCandidate *> *native) {
    if (!actual) return @"file_probe_failed";
    DKVideoQualityProfile *expected = candidate.qualityProfile;
    NSString *reason = nil;
    if ([candidate.source isEqualToString:@"third_party"]) {
        reason = DKSelectOriginalNativeFloorRejection(actual, native);
        if (!reason) reason = DKOriginalQualityRejection(actual, baseline ?: actual, YES);
        if (!reason && expected) reason = DKOriginalQualityRejection(actual, expected, YES);
    } else {
        // Native candidates are tried in quality order. Each URL promises its own rendition.
        DKVideoQualityProfile *floor = DKSelectDeclaredFloor(expected, actual);
        if (!expected.measured && expected.bytes > 0 && expected.bytes == actual.bytes && actual.duration > 0) {
            double muxedRate = 8.0 * (double)actual.bytes / actual.duration;
            // The host rounds duration to milliseconds and the muxed rate to whole bits/s.
            if (fabs(expected.bitrate - muxedRate) <= 1.0 + muxedRate * 0.001 / actual.duration)
                floor.bitrate = actual.bitrate;
        }
        reason = DKOriginalQualityRejection(actual, floor, YES);
        if (!reason && baseline.duration > 0 &&
            fabs(actual.duration - baseline.duration) > fmax(0.35, baseline.duration * 0.005))
            reason = @"duration_mismatch";
    }
    if (!reason && expected && expected.codec >= 0 && actual.codec != expected.codec) return @"download_codec_changed";
    return reason;
}

NSArray<DKMediaCandidate *> *DKSelectVideoCandidates(NSDictionary *video) {
    NSInteger raw = [NSUserDefaults.standardUserDefaults integerForKey:DKKeyMediaSaveVideoCodec];
    return DKSelectVideoCandidatesWithMode(video, DKDownloadVideoCodecNormalizeMode((long long)raw));
}

#pragma mark - 作品

BOOL DKSelectAwemeIsAlbum(NSDictionary *aweme) {
    return DKInteger(aweme[@"type"]) == 68 && DKArray(aweme[@"images"]).count > 0;
}

NSUInteger DKSelectAlbumCurrentIndex(NSDictionary *aweme) {
    NSUInteger count = DKArray(aweme[@"images"]).count;
    if (!count) return 0;
    long long current = DKInteger(aweme[@"currentIndex"]);
    // currentImageIndex 从 1 开始；未展示过的作品为 0。
    long long index = current > 0 ? current - 1 : 0;
    return (NSUInteger)MIN(MAX(index, 0LL), (long long)count - 1);
}

DKMediaSaveItem *DKSelectAlbumEntry(NSDictionary *entry) {
    NSArray<DKMediaCandidate *> *images = DKSelectImageCandidates(entry[@"urls"], entry[@"free"]);
    NSDictionary *clip = DKDict(entry[@"clip"]);
    NSArray<DKMediaCandidate *> *clipVideo = clip ? DKSelectVideoCandidates(clip) : @[];
    if (clipVideo.count && DKInteger(entry[@"clipType"]) == 4) {
        return [DKMediaSaveItem itemWithKind:DKMediaKindVideo primary:clipVideo];
    }
    if (clipVideo.count && images.count) {
        DKMediaSaveItem *item = [DKMediaSaveItem itemWithKind:DKMediaKindLivePhoto primary:images];
        item.paired = clipVideo;
        return item;
    }
    return images.count ? [DKMediaSaveItem itemWithKind:DKMediaKindImage primary:images] : nil;
}

NSArray<DKMediaSaveItem *> *DKSelectAlbumItems(NSDictionary *aweme, BOOL all) {
    NSArray *entries = DKArray(aweme[@"images"]);
    if (!DKSelectAwemeIsAlbum(aweme)) return @[];
    NSString *awemeID = DKString(aweme[@"awemeID"]);
    NSString *shareURL = DKString(aweme[@"shareURL"]);
    BOOL wantOriginal = DKDownloadVideoCodecNormalizeMode(
        [NSUserDefaults.standardUserDefaults integerForKey:DKKeyMediaSaveVideoCodec]) == DKDownloadVideoCodecOriginalDirect;
    NSMutableArray<DKMediaSaveItem *> *out = [NSMutableArray array];
    if (all) {
        for (NSUInteger idx = 0; idx < entries.count; idx++) {
            DKMediaSaveItem *item = DKSelectAlbumEntry(DKDict(entries[idx]));
            if (item) {
                item.awemeID = awemeID;
                item.shareURL = shareURL;
                item.albumIndex = (NSInteger)idx;
                item.originalRequested = wantOriginal;
                [out addObject:item];
            }
        }
    } else {
        NSUInteger currentIdx = DKSelectAlbumCurrentIndex(aweme);
        DKMediaSaveItem *item = DKSelectAlbumEntry(DKDict(entries[currentIdx]));
        if (item) {
            item.awemeID = awemeID;
            item.shareURL = shareURL;
            item.albumIndex = (NSInteger)currentIdx;
            item.originalRequested = wantOriginal;
            [out addObject:item];
        }
    }
    return out;
}

DKMediaSaveItem *DKSelectAwemeMain(NSDictionary *aweme) {
    if (DKSelectAwemeIsAlbum(aweme)) return nil;
    NSDictionary *video = DKDict(aweme[@"video"]);
    NSArray<DKMediaCandidate *> *videos = video ? DKSelectVideoCandidates(video) : @[];
    if (!videos.count) return nil;
    if ([aweme[@"animated"] boolValue]) {
        NSArray<DKMediaCandidate *> *cover = DKSelectImageCandidates(DKDict(video[@"cover"])[@"urls"], nil);
        if (cover.count) {
            DKMediaSaveItem *item = [DKMediaSaveItem itemWithKind:DKMediaKindLivePhoto primary:cover];
            item.paired = videos;
            item.awemeID = DKString(aweme[@"awemeID"]);
            item.shareURL = DKString(aweme[@"shareURL"]);
            item.albumIndex = 0;
            item.originalRequested = DKDownloadVideoCodecNormalizeMode(
                [NSUserDefaults.standardUserDefaults integerForKey:DKKeyMediaSaveVideoCodec]) == DKDownloadVideoCodecOriginalDirect;
            return item;
        }
    }
    DKMediaSaveItem *item = [DKMediaSaveItem itemWithKind:DKMediaKindVideo primary:videos];
    item.music = DKSelectPlainCandidates(DKDict(aweme[@"music"])[@"urls"], @"music");
    item.awemeID = DKString(aweme[@"awemeID"]);
    item.shareURL = DKString(aweme[@"shareURL"]);
    item.originalRequested = DKDownloadVideoCodecNormalizeMode([NSUserDefaults.standardUserDefaults integerForKey:DKKeyMediaSaveVideoCodec]) == DKDownloadVideoCodecOriginalDirect;
    for (DKMediaCandidate *videoCandidate in videos) videoCandidate.awemeID = item.awemeID;
    item.nativeCandidates = DKSelectNativeQualityCandidates(video);
    item.nativeQualityFloor = item.nativeCandidates.firstObject.profile;
    return item;
}

DKMediaSaveItem *DKSelectAwemeCover(NSDictionary *aweme) {
    if (DKSelectAwemeIsAlbum(aweme)) return nil;
    NSArray<DKMediaCandidate *> *cover = DKSelectImageCandidates(DKDict(DKDict(aweme[@"video"])[@"cover"])[@"urls"], nil);
    return cover.count ? [DKMediaSaveItem itemWithKind:DKMediaKindImage primary:cover] : nil;
}

DKMediaSaveItem *DKSelectAwemeMusic(NSDictionary *aweme) {
    NSArray<DKMediaCandidate *> *music = DKSelectPlainCandidates(DKDict(aweme[@"music"])[@"urls"], @"music");
    return music.count ? [DKMediaSaveItem itemWithKind:DKMediaKindAudio primary:music] : nil;
}

#pragma mark - 评论

static DKMediaSaveItem *DKCommentImageItem(NSDictionary *image) {
    NSDictionary *origin = DKDict(image[@"origin"]), *medium = DKDict(image[@"medium"]);
    NSArray<DKMediaCandidate *> *photos = DKSelectImageCandidates(origin[@"urls"], nil);
    if (!photos.count) photos = DKSelectImageCandidates(medium[@"urls"], nil);
    if (!photos.count) return nil;
    NSArray<DKMediaCandidate *> *live = DKSelectPlainCandidates(image[@"live"], @"live_video");
    if (live.count) {
        DKMediaSaveItem *item = [DKMediaSaveItem itemWithKind:DKMediaKindLivePhoto primary:photos];
        item.paired = live;
        return item;
    }
    return [DKMediaSaveItem itemWithKind:DKMediaKindImage primary:photos];
}

NSArray<DKMediaSaveItem *> *DKSelectCommentItems(NSDictionary *comment, NSInteger index) {
    NSMutableArray<DKMediaSaveItem *> *out = [NSMutableArray array];
    NSArray *images = DKArray(comment[@"images"]);
    if (index >= 0 && (NSUInteger)index < images.count) {
        DKMediaSaveItem *item = DKCommentImageItem(DKDict(images[index]));
        if (item) [out addObject:item];
        return out;
    }
    for (id image in images) {
        DKMediaSaveItem *item = DKCommentImageItem(DKDict(image));
        if (item) [out addObject:item];
    }
    for (id aweme in DKArray(comment[@"videos"])) {
        DKMediaSaveItem *item = DKSelectAwemeMain(DKDict(aweme));
        if (item) [out addObject:item];
    }
    return out;
}

BOOL DKSelectCommentHasMedia(NSDictionary *comment) {
    return DKArray(comment[@"images"]).count > 0 || DKArray(comment[@"videos"]).count > 0;
}

DKMediaSaveItem *DKSelectStickerItem(NSArray<NSArray *> *urlGroups) {
    NSMutableArray<NSString *> *urls = [NSMutableArray array];
    for (id group in DKArray(urlGroups)) {
        for (NSString *url in DKSelectCleanURLs(DKArray(group))) if (![urls containsObject:url]) [urls addObject:url];
    }
    return urls.count ? [DKMediaSaveItem itemWithKind:DKMediaKindAnimated primary:@[[DKMediaCandidate candidateWithURLs:urls tag:@"sticker"]]] : nil;
}

DKMediaSaveItem *DKSelectCommentSticker(NSDictionary *comment) {
    NSDictionary *sticker = DKDict(comment[@"sticker"]);
    if (!sticker) return nil;
    NSArray *animated = DKSelectCleanURLs(DKDict(sticker[@"animate"])[@"urls"]);
    return DKSelectStickerItem(@[animated.count ? animated : (DKDict(sticker[@"static"])[@"urls"] ?: @[])]);
}

#pragma mark - 面板标题

NSString *DKSelectMainTitle(NSDictionary *aweme) {
    DKMediaSaveItem *item = DKSelectAwemeMain(aweme);
    return item.kind == DKMediaKindLivePhoto ? @"保存实况" : @"保存视频";
}

NSString *DKSelectAlbumCurrentTitle(NSDictionary *aweme) {
    NSArray<DKMediaSaveItem *> *items = DKSelectAlbumItems(aweme, NO);
    NSString *noun = @"图片";
    if (items.firstObject.kind == DKMediaKindLivePhoto) noun = @"实况";
    else if (items.firstObject.kind == DKMediaKindVideo) noun = @"视频";
    BOOL multiple = DKArray(aweme[@"images"]).count > 1;
    return [NSString stringWithFormat:@"保存%@%@", multiple ? @"当前" : @"", noun];
}

NSString *DKSelectAlbumAllTitle(NSDictionary *aweme) {
    BOOL live = NO, video = NO;
    for (DKMediaSaveItem *item in DKSelectAlbumItems(aweme, YES)) {
        live = live || item.kind == DKMediaKindLivePhoto;
        video = video || item.kind == DKMediaKindVideo;
    }
    if (video) return @"保存全部";
    return live ? @"保存全部实况" : @"保存全部图片";
}
