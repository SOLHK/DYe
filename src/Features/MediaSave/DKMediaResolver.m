#import "DKMediaResolver.h"
#import "DKVideoQualityRuntime.h"
#import "DKOriginalVideoService.h"

id DKMediaValue(id object, NSString *key) {
    if (!object || !key.length) return nil;
    @try {
        id value = [object valueForKey:key];
        return value == NSNull.null ? nil : value;
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static NSArray<NSString *> *DKStrings(id value) {
    if (![value isKindOfClass:NSArray.class]) return @[];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (id item in value) if ([item isKindOfClass:NSString.class] && [item length]) [out addObject:item];
    return out;
}

static NSDictionary *DKURLModelAllowEmpty(id model, BOOL allowEmptyURLs) {
    if (!model) return nil;
    NSArray<NSString *> *urls = DKStrings(DKMediaValue(model, @"originURLList"));
    if (!urls.count && !allowEmptyURLs) return nil;
    NSMutableDictionary *dict = [@{@"urls": urls} mutableCopy];
    id key = DKMediaValue(model, @"URLKey");
    if ([key isKindOfClass:NSString.class]) dict[@"key"] = key;
    id uri = DKMediaValue(model, @"URI");
    if ([uri isKindOfClass:NSString.class] && [uri length]) dict[@"uri"] = uri;
    id width = DKMediaValue(model, @"imageWidth"), height = DKMediaValue(model, @"imageHeight");
    if ([width isKindOfClass:NSNumber.class]) dict[@"w"] = width;
    if ([height isKindOfClass:NSNumber.class]) dict[@"h"] = height;
    id bytes = DKMediaValue(model, @"sizeByte") ?: DKMediaValue(model, @"dataSize");
    if ([bytes respondsToSelector:@selector(longLongValue)]) dict[@"bytes"] = @([bytes longLongValue]);
    return dict;
}

static NSDictionary *DKURLModel(id model) { return DKURLModelAllowEmpty(model, NO); }

static NSNumber *DKMediaHDRValue(id value) {
    if ([value isKindOfClass:NSNumber.class]) return @([value integerValue] > 0);
    if (![value isKindOfClass:NSString.class]) return nil;
    NSString *text = [value lowercaseString];
    if ([text isEqualToString:@"0"] || [text isEqualToString:@"sdr"]) return @NO;
    if ([text containsString:@"hdr"] || [text containsString:@"hlg"] || [text containsString:@"pq"] ||
        [text containsString:@"dolby"] || text.integerValue > 0) return @YES;
    return nil;
}

static NSDictionary *DKRawVideoAddress(id value, BOOL allowEmptyURLs) {
    if (![value isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *raw = value;
    NSArray *urls = DKStrings(raw[@"url_list"] ?: raw[@"originURLList"]);
    if (!urls.count && !allowEmptyURLs) return nil;
    NSMutableDictionary *address = [@{@"urls": urls} mutableCopy];
    NSDictionary *mapping = @{@"key": @[@"url_key", @"URLKey"], @"uri": @[@"uri", @"URI"],
                              @"w": @[@"width", @"imageWidth"], @"h": @[@"height", @"imageHeight"],
                              @"bytes": @[@"data_size", @"sizeByte"]};
    for (NSString *target in mapping) {
        for (NSString *source in mapping[target]) {
            id field = raw[source];
            if ([field isKindOfClass:NSString.class] || [field isKindOfClass:NSNumber.class]) { address[target] = field; break; }
        }
    }
    return address;
}

static NSDictionary *DKReadNativeVideo(id video) {
    if (!video) return nil;
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    NSMutableArray *gears = [NSMutableArray array];
    NSMutableArray *models = [NSMutableArray array];
    for (NSString *key in @[@"bitrateModels", @"manualBitrateModels"]) {
        id list = DKMediaValue(video, key);
        if ([list isKindOfClass:NSArray.class]) [models addObjectsFromArray:list];
    }
    for (id model in models) {
        NSString *fmt = DKMediaValue(model, @"format");
        BOOL separate = [fmt isKindOfClass:NSString.class] && [fmt caseInsensitiveCompare:@"dash"] == NSOrderedSame;
        NSDictionary *addr = DKURLModelAllowEmpty(DKMediaValue(model, @"playAddr"), separate);
        if (!addr && !separate) continue;
        NSMutableDictionary *gear = [@{@"addr": addr ?: @{@"urls": @[]}} mutableCopy];
        // DASH 可能是唯一的 4K/高帧率声明。保留作质量下限，由下载选址排除单轨流。
        if ([fmt isKindOfClass:NSString.class]) gear[@"format"] = fmt.lowercaseString;
        id codec = DKMediaValue(model, @"isH265"), bitrate = DKMediaValue(model, @"bitrate"), name = DKMediaValue(model, @"gearName");
        id fps = DKMediaValue(model, @"FPS") ?: DKMediaValue(model, @"fps");
        id qtype = DKMediaValue(model, @"qualityType");
        id hdr = DKMediaValue(model, @"HDRType") ?: DKMediaValue(model, @"hdrType");
        if (codec) gear[@"codec"] = codec;
        if (bitrate) gear[@"bitrate"] = bitrate;
        if ([name isKindOfClass:NSString.class]) gear[@"gear"] = name;
        if (fps) gear[@"fps"] = fps;
        if (qtype) gear[@"qtype"] = qtype;
        NSNumber *hdrValue = DKMediaHDRValue(hdr);
        if (hdrValue) gear[@"hdr"] = hdrValue;
        [gears addObject:gear];
    }
    // 某些宿主版本仅在 raw data 中下发高档元数据，不能因 model getter 缺项而忽略。
    id rawGears = DKMediaValue(video, @"bitrateRawData");
    for (id value in [rawGears isKindOfClass:NSArray.class] ? rawGears : @[]) {
        if (![value isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *raw = value;
        BOOL separate = [raw[@"format"] isKindOfClass:NSString.class] && [raw[@"format"] caseInsensitiveCompare:@"dash"] == NSOrderedSame;
        NSDictionary *addr = DKRawVideoAddress(raw[@"play_addr"] ?: raw[@"playAddr"], separate);
        if (!addr && !separate) continue;
        NSMutableDictionary *gear = [@{@"addr": addr ?: @{@"urls": @[]}} mutableCopy];
        if ([raw[@"format"] isKindOfClass:NSString.class]) gear[@"format"] = [raw[@"format"] lowercaseString];
        NSDictionary *mapping = @{@"codec": @[@"is_h265", @"isH265"], @"bitrate": @[@"bit_rate", @"bitrate"],
                                  @"gear": @[@"gear_name", @"gearName"], @"fps": @[@"FPS", @"fps"],
                                  @"qtype": @[@"quality_type", @"qualityType"]};
        for (NSString *target in mapping) {
            for (NSString *source in mapping[target]) {
                id field = raw[source];
                if ([field isKindOfClass:NSString.class] || [field isKindOfClass:NSNumber.class]) { gear[target] = field; break; }
            }
        }
        if (!gear[@"codec"] && [raw[@"is_bytevc1"] boolValue]) gear[@"codec"] = @1;
        NSNumber *hdr = DKMediaHDRValue(raw[@"HDR_type"] ?: raw[@"hdrType"]);
        if (hdr) gear[@"hdr"] = hdr;
        [gears addObject:gear];
    }
    dict[@"bitrates"] = gears;
    // 只记录宿主独立 DASH 模型是否存在；不猜测其 manifest/音视频私有字段。
    dict[@"dashModelPresent"] = @(DKMediaValue(video, @"dashVideoModel") != nil);
    NSDictionary *h264 = DKURLModel(DKMediaValue(video, @"h264URL"));
    NSDictionary *play = DKURLModel(DKMediaValue(video, @"playURL"));
    NSDictionary *cover = DKURLModel(DKMediaValue(video, @"coverURL"));
    if (h264) dict[@"h264"] = h264;
    if (play) dict[@"play"] = play;
    if (cover) dict[@"cover"] = cover;
    NSString *vid = DKVideoQualityExtractVideoIDFromAddrDict(play)
        ?: DKVideoQualityExtractVideoIDFromAddrDict(h264);
    if (!vid.length) {
        for (NSDictionary *gear in gears) {
            vid = DKVideoQualityExtractVideoIDFromAddrDict(gear[@"addr"]);
            if (vid.length) break;
        }
    }
    if (vid.length) dict[@"vid"] = vid;
    return dict;
}

// 选档与保存共用原始视频快照。播放路径无需读取图片、配乐及每张实况的 clipVideo。
NSDictionary *DKResolveVideo(id video) {
    DKVideoQualityBypassBegin();
    @try { return DKReadNativeVideo(video); }
    @finally { DKVideoQualityBypassEnd(); }
}

NSDictionary *DKResolveAweme(id aweme) {
    if (!aweme) return @{};
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    NSString *awemeID = DKVideoQualityAwemeID(aweme);
    if (awemeID.length) dict[@"awemeID"] = awemeID;
    NSString *share = DKVideoQualityPublicShareURL(aweme);
    if (share.length) dict[@"shareURL"] = share;
    id type = DKMediaValue(aweme, @"awemeType"), index = DKMediaValue(aweme, @"currentImageIndex");
    if (type) dict[@"type"] = type;
    if (index) dict[@"currentIndex"] = index;
    dict[@"animated"] = @(DKMediaValue(aweme, @"animatedImageVideoInfo") != nil);
    NSDictionary *video = DKResolveVideo(DKMediaValue(aweme, @"video"));
    if (video) dict[@"video"] = video;
    NSDictionary *music = DKURLModel(DKMediaValue(DKMediaValue(aweme, @"music"), @"playURL"));
    if (music) dict[@"music"] = music;
    NSMutableArray *images = [NSMutableArray array];
    id album = DKMediaValue(aweme, @"albumImages");
    for (id image in [album isKindOfClass:NSArray.class] ? album : @[]) {
        NSMutableDictionary *entry = [@{@"urls": DKStrings(DKMediaValue(image, @"urlList")),
                                        @"free": DKStrings(DKMediaValue(image, @"watermarkFreeUrlList"))} mutableCopy];
        id clipType = DKMediaValue(image, @"type"), liveType = DKMediaValue(image, @"livePhotoType");
        if (clipType) entry[@"clipType"] = clipType;
        if (liveType) entry[@"livePhotoType"] = liveType;
        NSDictionary *clip = DKResolveVideo(DKMediaValue(image, @"clipVideo"));
        if (clip) entry[@"clip"] = clip;
        [images addObject:entry];
    }
    dict[@"images"] = images;
    return dict;
}

NSDictionary *DKResolveComment(id comment) {
    if (!comment) return @{};
    NSMutableArray *images = [NSMutableArray array];
    id list = DKMediaValue(comment, @"imageList");
    for (id image in [list isKindOfClass:NSArray.class] ? list : @[]) {
        NSMutableDictionary *entry = [NSMutableDictionary dictionary];
        NSDictionary *origin = DKURLModel(DKMediaValue(image, @"originUrl"));
        NSDictionary *medium = DKURLModel(DKMediaValue(image, @"mediumUrl"));
        if (origin) entry[@"origin"] = origin;
        if (medium) entry[@"medium"] = medium;
        entry[@"live"] = DKStrings(DKMediaValue(DKMediaValue(image, @"livePhotoModel"), @"videoUrl"));
        [images addObject:entry];
    }
    NSMutableArray *videos = [NSMutableArray array];
    id replies = DKMediaValue(comment, @"commentVideoReplyStruct");
    for (id reply in [replies isKindOfClass:NSArray.class] ? replies : @[]) {
        id aweme = DKMediaValue(reply, @"awemeModel");
        if (aweme) [videos addObject:DKResolveAweme(aweme)];
    }
    id replyVideo = DKMediaValue(comment, @"replyVideoModel");
    if (replyVideo && !videos.count) [videos addObject:DKResolveAweme(replyVideo)];
    NSMutableDictionary *dict = [@{@"images": images, @"videos": videos} mutableCopy];
    id sticker = DKMediaValue(comment, @"sticker");
    if (sticker) {
        NSMutableDictionary *s = [NSMutableDictionary dictionary];
        NSDictionary *animate = DKURLModel(DKMediaValue(sticker, @"animateURLModel"));
        NSDictionary *still = DKURLModel(DKMediaValue(sticker, @"staticURLModel"));
        if (animate) s[@"animate"] = animate;
        if (still) s[@"static"] = still;
        if (s.count) dict[@"sticker"] = s;
    }
    return dict;
}

static void DKAppendGroup(NSMutableArray<NSArray *> *groups, NSArray<NSString *> *urls) {
    if (urls.count && ![groups containsObject:urls]) [groups addObject:urls];
}

static void DKAppendString(NSMutableArray<NSArray *> *groups, id value) {
    if ([value isKindOfClass:NSString.class] && [value length]) DKAppendGroup(groups, @[value]);
}

static void DKCollectStickerURLs(id model, NSMutableArray *animated, NSMutableArray *still, NSHashTable *visited) {
    if (!model || [visited containsObject:model]) return;
    [visited addObject:model];
    for (NSString *key in @[@"animationURL", @"animateURL", @"animate_url"]) DKAppendString(animated, DKMediaValue(model, key));
    for (NSString *key in @[@"giphyURL", @"animateURLModel"]) {
        DKAppendGroup(animated, DKStrings(DKMediaValue(DKMediaValue(model, key), @"originURLList")));
    }
    for (NSString *key in @[@"staticURL", @"static_url", @"displayIconURL"]) DKAppendString(still, DKMediaValue(model, key));
    DKAppendGroup(still, DKStrings(DKMediaValue(DKMediaValue(model, @"staticURLModel"), @"originURLList")));
    for (NSString *key in @[@"emoticonModel", @"giphyMessage"]) {
        DKCollectStickerURLs(DKMediaValue(model, key), animated, still, visited);
    }
}

NSArray<NSArray *> *DKResolveStickerURLGroups(id model) {
    NSMutableArray *animated = [NSMutableArray array], *still = [NSMutableArray array];
    NSHashTable *visited = [NSHashTable hashTableWithOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality];
    DKCollectStickerURLs(model, animated, still, visited);
    // 动画地址存在时保留动画来源，下载失败由任务报告。
    return animated.count ? animated : still;
}
