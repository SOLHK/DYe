//
//  DKMediaWorkInfoExport.m
//  视频技术信息与作品数据导出核心：三层证据区分、纯文本/JSON 双格式与严格隐私脱敏。
//

#import "DKMediaWorkInfoExport.h"
#import <math.h>

NSString *const DKMediaInfoExportSettingsKey = @"DYKillerMediaInfoExportSettings";
NSString *const DKMediaInfoExportFormatKey = @"DYKillerMediaInfoExport.format";
NSString *const DKMediaInfoExportVideoEntryKey = @"DYKillerMediaInfoExport.entry.video";
NSString *const DKMediaInfoExportWorkEntryKey = @"DYKillerMediaInfoExport.entry.work";
NSString *const DKMediaInfoExportFullEntryKey = @"DYKillerMediaInfoExport.entry.full";

static NSString *const kDKExportSchemaKey = @"DYKillerMediaInfoExport.schemaVersion";
static const NSInteger kDKExportSchemaVersion = 1;

NSArray<DKSettingsValue *> *DKMediaInfoExportBackupValues(void) {
    return @[
        [DKSettingsValue integerWithKey:kDKExportSchemaKey minimum:kDKExportSchemaVersion maximum:kDKExportSchemaVersion],
        [DKSettingsValue integerWithKey:DKMediaInfoExportFormatKey minimum:0 maximum:1],
        [DKSettingsValue boolWithKey:DKMediaInfoExportVideoEntryKey],
        [DKSettingsValue boolWithKey:DKMediaInfoExportWorkEntryKey],
        [DKSettingsValue boolWithKey:DKMediaInfoExportFullEntryKey],
    ];
}

DKMediaWorkInfoFormat DKMediaInfoExportConfiguredFormat(id<DKSettingsStore> store) {
    id<DKSettingsStore> s = store ?: NSUserDefaults.standardUserDefaults;
    id raw = [s objectForKey:DKMediaInfoExportFormatKey];
    NSInteger val = [raw respondsToSelector:@selector(integerValue)] ? [raw integerValue] : 0;
    return val == DKMediaWorkInfoFormatJSON ? DKMediaWorkInfoFormatJSON : DKMediaWorkInfoFormatPlainText;
}

@implementation DKWorkInfoRecord
- (instancetype)init {
    if ((self = [super init])) {
        _hashtags = @[];
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    DKWorkInfoRecord *c = [[[self class] allocWithZone:zone] init];
    c.awemeID = self.awemeID;
    c.shareURL = self.shareURL;
    c.descriptionText = self.descriptionText;
    c.createTimeUnix = self.createTimeUnix;
    c.workType = self.workType;
    c.authorNickname = self.authorNickname;
    c.authorUID = self.authorUID;
    c.authorSecUID = self.authorSecUID;
    c.authorUniqueID = self.authorUniqueID;
    c.durationMs = self.durationMs;
    c.playCount = self.playCount;
    c.diggCount = self.diggCount;
    c.commentCount = self.commentCount;
    c.collectCount = self.collectCount;
    c.shareCount = self.shareCount;
    c.hashtags = [self.hashtags copy];
    c.musicTitle = self.musicTitle;
    c.musicAuthor = self.musicAuthor;
    c.mixID = self.mixID;
    c.mixName = self.mixName;
    c.mixCurrentEpisode = self.mixCurrentEpisode;
    c.mixTotalEpisode = self.mixTotalEpisode;
    return c;
}
@end

@implementation DKMediaInfoRecord
- (id)copyWithZone:(NSZone *)zone {
    DKMediaInfoRecord *c = [[[self class] allocWithZone:zone] init];
    c.awemeID = self.awemeID;
    c.videoID = self.videoID;
    c.declaredSourceType = self.declaredSourceType;
    c.declaredGearName = self.declaredGearName;
    c.declaredContainerFormat = self.declaredContainerFormat;
    c.declaredProfile = [self.declaredProfile copy];
    c.playerObservation = [self.playerObservation copy];
    c.remoteProbedCandidate = [self.remoteProbedCandidate copy];
    c.completeFileProbe = [self.completeFileProbe copy];
    c.collectedAt = self.collectedAt;
    return c;
}
@end

#pragma mark - 脱敏与清洗

static id DKNullIfNil(id val) {
    if (!val || val == NSNull.null) return NSNull.null;
    if ([val isKindOfClass:NSString.class] && [(NSString *)val length] == 0) return NSNull.null;
    if ([val isKindOfClass:NSNumber.class]) {
        double d = [val doubleValue];
        if (!isfinite(d)) return NSNull.null;
    }
    return val;
}

static NSString *DKFormatISO8601(NSTimeInterval ts) {
    if (!isfinite(ts) || ts <= 0.0) return nil;
    static NSDateFormatter *fmt;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fmt = [NSDateFormatter new];
        fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        fmt.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
        fmt.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss'Z'";
    });
    return [fmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:ts]];
}

static BOOL DKIsSensitiveKeyName(NSString *key) {
    if (![key isKindOfClass:NSString.class] || !key.length) return NO;
    NSString *lower = key.lowercaseString;
    static NSArray<NSString *> *banned;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        banned = @[
            @"cookie", @"authorization", @"token", @"sessionid", @"session_key",
            @"idfa", @"idfv", @"device_id", @"install_id", @"openudid", @"udid",
            @"sandbox", @"local_path", @"file_path", @"signed_url", @"play_url",
            @"originurllist", @"url_list", @"private_account", @"phone_number", @"email",
        ];
    });
    for (NSString *b in banned) {
        if ([lower containsString:b]) return YES;
    }
    return NO;
}

static BOOL DKIsAllowedPublicShareURL(NSString *text) {
    if (![text isKindOfClass:NSString.class] || !text.length) return NO;
    NSURL *url = [NSURL URLWithString:text];
    if (!url || ![@[@"https", @"http"] containsObject:url.scheme.lowercaseString]) return NO;
    if (url.query.length || url.fragment.length || url.user || url.password) return NO;
    NSString *host = url.host.lowercaseString;
    return [host isEqualToString:@"www.douyin.com"]
        || [host isEqualToString:@"douyin.com"]
        || [host isEqualToString:@"www.iesdouyin.com"]
        || [host isEqualToString:@"iesdouyin.com"];
}

static BOOL DKStringHasSensitiveContent(NSString *text, NSString *keyHint) {
    if (![text isKindOfClass:NSString.class] || !text.length) return NO;
    if ([keyHint isEqualToString:@"share_url"] && DKIsAllowedPublicShareURL(text)) return NO;

    NSString *lower = text.lowercaseString;
    static NSArray<NSString *> *patterns;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        patterns = @[
            @"cookie:", @"set-cookie:", @"authorization:", @"bearer ",
            @"x-expires=", @"x-signature=", @"signature=", @"a_bogus=", @"ms_token=", @"mstoken=",
            @"sessionid=", @"ttwid=", @"passport_csrf_token=", @"odin_tt=",
            @"idfa=", @"idfv=", @"device_id=", @"install_id=", @"openudid=",
            @"/var/mobile/", @"/private/var/", @"/containers/data/", @"/users/", @"file://",
            @"douyinvod.com/", @"bytecdn.cn/", @"snssdk.com/", @"amemv.com/", @"ixigua.com/",
        ];
    });
    for (NSString *pat in patterns) {
        if ([lower containsString:pat]) return YES;
    }
    return NO;
}

BOOL DKMediaWorkInfoContainsSensitiveLeak(NSString *text) {
    return DKStringHasSensitiveContent(text, nil);
}

static id DKSanitizeRecursive(id obj, NSString *keyHint, NSUInteger depth) {
    if (!obj || obj == NSNull.null || depth > 8) return NSNull.null;
    if ([obj isKindOfClass:NSString.class]) {
        NSString *s = obj;
        if (DKStringHasSensitiveContent(s, keyHint)) return NSNull.null;
        return s;
    }
    if ([obj isKindOfClass:NSNumber.class]) {
        double d = [obj doubleValue];
        return isfinite(d) ? obj : NSNull.null;
    }
    if ([obj isKindOfClass:NSArray.class]) {
        NSMutableArray *out = [NSMutableArray array];
        for (id item in (NSArray *)obj) {
            id clean = DKSanitizeRecursive(item, keyHint, depth + 1);
            if (clean && clean != NSNull.null) [out addObject:clean];
        }
        return out;
    }
    if ([obj isKindOfClass:NSDictionary.class]) {
        NSMutableDictionary *out = [NSMutableDictionary dictionary];
        for (id key in (NSDictionary *)obj) {
            if (![key isKindOfClass:NSString.class]) continue;
            if (DKIsSensitiveKeyName(key)) continue;
            out[key] = DKSanitizeRecursive(((NSDictionary *)obj)[key], key, depth + 1);
        }
        return out;
    }
    return NSNull.null;
}

id DKMediaWorkInfoSanitizeObject(id object, NSString *keyHint) {
    return DKSanitizeRecursive(object, keyHint, 0);
}

#pragma mark - 媒体与作品结构构建

static NSString *DKCodecDisplayFromProfile(DKVideoQualityProfile *p) {
    if (!p) return nil;
    if (p.codecName.length && ![p.codecName isEqualToString:@"unknown"]) return p.codecName;
    if (p.codec == 0) return @"avc1 (H.264)";
    if (p.codec == 1) return @"hvc1 (HEVC)";
    if (p.codec == 2) return @"bytevc2";
    return nil;
}

static id DKHDRValue(NSInteger hdr) {
    if (hdr == 1) return @YES;
    if (hdr == 0) return @NO;
    return NSNull.null;
}

static NSDictionary *DKProfileSummaryDict(DKVideoQualityProfile *p, NSString *source, NSString *gearName, NSString *container) {
    if (!p) return nil;
    NSString *resolution = (p.width > 0 && p.height > 0)
        ? [NSString stringWithFormat:@"%ldx%ld", (long)p.width, (long)p.height] : nil;
    return @{
        @"width": p.width > 0 ? @(p.width) : NSNull.null,
        @"height": p.height > 0 ? @(p.height) : NSNull.null,
        @"resolution": DKNullIfNil(resolution),
        @"fps": (isfinite(p.fps) && p.fps > 0) ? @(round(p.fps * 100.0) / 100.0) : NSNull.null,
        @"codec": DKNullIfNil(DKCodecDisplayFromProfile(p)),
        @"video_bitrate_bps": p.bitrate > 0 ? @(p.bitrate) : NSNull.null,
        @"hdr": DKHDRValue(p.hdr),
        @"color_space": DKNullIfNil(p.colorSpace),
        @"pixel_format": DKNullIfNil(p.pixelFormat),
        @"duration_ms": (isfinite(p.duration) && p.duration > 0) ? @((long long)llround(p.duration * 1000.0)) : NSNull.null,
        @"file_size_bytes": p.bytes > 0 ? @(p.bytes) : NSNull.null,
        @"container": DKNullIfNil(p.containerFormat.length ? p.containerFormat : container),
        @"audio_codec": (p.audioCodecName.length && ![p.audioCodecName isEqualToString:@"unknown"]) ? p.audioCodecName : NSNull.null,
        @"audio_sample_rate_hz": (isfinite(p.audioSampleRate) && p.audioSampleRate > 0) ? @(p.audioSampleRate) : NSNull.null,
        @"audio_channels": p.audioChannels > 0 ? @(p.audioChannels) : NSNull.null,
        @"audio_bitrate_bps": p.audioBitrate > 0 ? @(p.audioBitrate) : NSNull.null,
        @"audio_duration_ms": (isfinite(p.audioDuration) && p.audioDuration > 0) ? @((long long)llround(p.audioDuration * 1000.0)) : NSNull.null,
        @"measured": @(p.measured),
        @"complete_file_scanned": @(p.complete),
        @"source_type": DKNullIfNil(source),
        @"selected_quality": DKNullIfNil(gearName),
    };
}

static NSDictionary *DKBuildWorkDict(DKWorkInfoRecord *work) {
    NSString *awemeID = [work.awemeID isKindOfClass:NSString.class] ? work.awemeID : @"";
    NSString *canonicalShare = (work.shareURL.length && awemeID.length)
        ? DKOriginalCanonicalShareURL(work.shareURL, awemeID)
        : (DKIsAllowedPublicShareURL(work.shareURL) ? work.shareURL : nil);

    NSNumber *createUnix = (work.createTimeUnix && work.createTimeUnix.doubleValue > 0) ? work.createTimeUnix : nil;
    NSString *createISO = createUnix ? DKFormatISO8601(createUnix.doubleValue) : nil;

    NSDictionary *author = @{
        @"nickname": DKNullIfNil(work.authorNickname),
        @"uid": DKNullIfNil(work.authorUID),
        @"sec_uid": DKNullIfNil(work.authorSecUID),
        @"unique_id": DKNullIfNil(work.authorUniqueID),
    };
    NSDictionary *stats = @{
        @"play_count": (work.playCount && work.playCount.longLongValue > 0) ? work.playCount : NSNull.null,
        @"digg_count": work.diggCount ?: NSNull.null,
        @"comment_count": work.commentCount ?: NSNull.null,
        @"collect_count": work.collectCount ?: NSNull.null,
        @"share_count": work.shareCount ?: NSNull.null,
    };
    NSDictionary *music = @{
        @"title": DKNullIfNil(work.musicTitle),
        @"author": DKNullIfNil(work.musicAuthor),
    };
    id mixInfo = (work.mixID.length || work.mixName.length) ? @{
        @"mix_id": DKNullIfNil(work.mixID),
        @"mix_name": DKNullIfNil(work.mixName),
        @"current_episode": work.mixCurrentEpisode ?: NSNull.null,
        @"total_episode": work.mixTotalEpisode ?: NSNull.null,
    } : NSNull.null;

    return @{
        @"aweme_id": awemeID,
        @"share_url": DKNullIfNil(canonicalShare),
        @"description": work.descriptionText ?: @"",
        @"work_type": DKNullIfNil(work.workType ?: @"unknown"),
        @"author": author,
        @"create_time": createUnix ?: NSNull.null,
        @"create_time_iso": DKNullIfNil(createISO),
        @"duration_ms": (work.durationMs && work.durationMs.longLongValue > 0) ? work.durationMs : NSNull.null,
        @"statistics": stats,
        @"hashtags": work.hashtags ?: @[],
        @"music": music,
        @"mix_info": mixInfo,
    };
}

static NSDictionary *DKBuildMediaDict(DKMediaInfoRecord *media) {
    DKVideoQualityProfile *completeProfile = [media.completeFileProbe[@"profile"] isKindOfClass:DKVideoQualityProfile.class]
        ? media.completeFileProbe[@"profile"] : nil;
    DKVideoQualityProfile *remoteProfile = (media.remoteProbedCandidate.profile.measured)
        ? media.remoteProbedCandidate.profile : nil;
    NSDictionary *playerObs = [media.playerObservation isKindOfClass:NSDictionary.class] ? media.playerObservation : nil;
    BOOL hasPlayerMetrics = [playerObs[@"engine_reported_width"] doubleValue] > 0
        && [playerObs[@"engine_reported_height"] doubleValue] > 0;
    DKVideoQualityProfile *declaredProfile = media.declaredProfile;

    // 严格区分三种数据来源，按证据强度选定主展示层，绝不将声明/原画标签伪装成实测。
    NSString *tier = @"server_declared";
    BOOL realProbed = NO;
    NSString *sourceType = media.declaredSourceType ?: @"unknown";
    NSString *selectedQuality = media.declaredGearName ?: @"unknown";
    NSTimeInterval measuredAt = media.collectedAt > 0 ? media.collectedAt : NSDate.date.timeIntervalSince1970;
    DKVideoQualityProfile *primary = declaredProfile;
    NSString *containerFmt = media.declaredContainerFormat;

    if (completeProfile && completeProfile.measured && completeProfile.complete) {
        tier = @"complete_file_probed";
        realProbed = YES;
        primary = completeProfile;
        sourceType = media.completeFileProbe[@"source"] ?: sourceType;
        selectedQuality = media.completeFileProbe[@"gear_name"] ?: selectedQuality;
        if (completeProfile.probedAt > 0) measuredAt = completeProfile.probedAt;
        if (completeProfile.containerFormat.length) containerFmt = completeProfile.containerFormat;
    } else if (remoteProfile && remoteProfile.measured) {
        tier = @"remote_track_probed";
        realProbed = YES;
        primary = remoteProfile;
        sourceType = media.remoteProbedCandidate.source ?: @"third_party";
        selectedQuality = media.remoteProbedCandidate.gearName ?: selectedQuality;
        if (remoteProfile.probedAt > 0) measuredAt = remoteProfile.probedAt;
        if (remoteProfile.containerFormat.length) containerFmt = remoteProfile.containerFormat;
    } else if (hasPlayerMetrics) {
        tier = @"player_observed";
        realProbed = YES;
        sourceType = playerObs[@"selected_source"] ?: sourceType;
        selectedQuality = playerObs[@"selected_gear"] ?: selectedQuality;
        if ([playerObs[@"observed_at"] doubleValue] > 0) measuredAt = [playerObs[@"observed_at"] doubleValue];
    }

    // 播放器实测分辨率/FPS/码率覆盖未实测声明值（若无完整文件/远端实测）。
    NSInteger width = primary.width;
    NSInteger height = primary.height;
    double fps = primary.fps;
    long long videoBitrate = primary.bitrate;
    if ([tier isEqualToString:@"player_observed"]) {
        NSInteger pw = [playerObs[@"engine_reported_width"] integerValue];
        NSInteger ph = [playerObs[@"engine_reported_height"] integerValue];
        double pfps = [playerObs[@"engine_reported_fps"] doubleValue];
        long long pbr = [playerObs[@"engine_reported_bitrate"] longLongValue];
        if (pw > 0 && ph > 0) { width = pw; height = ph; }
        if (isfinite(pfps) && pfps > 0) fps = pfps;
        if (pbr > 0) videoBitrate = pbr;
    }

    NSString *resolution = (width > 0 && height > 0)
        ? [NSString stringWithFormat:@"%ldx%ld", (long)width, (long)height] : nil;
    NSString *videoID = media.videoID.length ? media.videoID : media.remoteProbedCandidate.videoID;

    NSDictionary *videoDict = @{
        @"video_id": DKNullIfNil(videoID),
        @"width": width > 0 ? @(width) : NSNull.null,
        @"height": height > 0 ? @(height) : NSNull.null,
        @"resolution": DKNullIfNil(resolution),
        @"fps": (isfinite(fps) && fps > 0) ? @(round(fps * 100.0) / 100.0) : NSNull.null,
        @"codec": DKNullIfNil(DKCodecDisplayFromProfile(primary)),
        @"video_bitrate_bps": videoBitrate > 0 ? @(videoBitrate) : NSNull.null,
        @"hdr": primary ? DKHDRValue(primary.hdr) : NSNull.null,
        @"color_space": DKNullIfNil(primary.colorSpace),
        @"color_primaries": DKNullIfNil(primary.colorPrimaries),
        @"transfer_function": DKNullIfNil(primary.transferFunction),
        @"ycbcr_matrix": DKNullIfNil(primary.ycbcrMatrix),
        @"pixel_format": DKNullIfNil(primary.pixelFormat),
        @"duration_ms": (primary && isfinite(primary.duration) && primary.duration > 0)
            ? @((long long)llround(primary.duration * 1000.0)) : NSNull.null,
    };

    NSDictionary *audioDict = @{
        @"codec": (primary.audioCodecName.length && ![primary.audioCodecName isEqualToString:@"unknown"])
            ? primary.audioCodecName : NSNull.null,
        @"sample_rate_hz": (primary && isfinite(primary.audioSampleRate) && primary.audioSampleRate > 0)
            ? @(primary.audioSampleRate) : NSNull.null,
        @"channels": (primary && primary.audioChannels > 0) ? @(primary.audioChannels) : NSNull.null,
        @"bitrate_bps": (primary && primary.audioBitrate > 0) ? @(primary.audioBitrate) : NSNull.null,
        @"duration_ms": (primary && isfinite(primary.audioDuration) && primary.audioDuration > 0)
            ? @((long long)llround(primary.audioDuration * 1000.0)) : NSNull.null,
    };

    NSDictionary *containerDict = @{
        @"format": DKNullIfNil(containerFmt),
        @"file_size_bytes": (primary && primary.bytes > 0) ? @(primary.bytes) : NSNull.null,
    };

    NSDictionary *playerTierDict = hasPlayerMetrics ? @{
        @"width": playerObs[@"engine_reported_width"] ?: NSNull.null,
        @"height": playerObs[@"engine_reported_height"] ?: NSNull.null,
        @"fps": playerObs[@"engine_reported_fps"] ?: NSNull.null,
        @"bitrate_bps": playerObs[@"engine_reported_bitrate"] ?: NSNull.null,
        @"source_matched": playerObs[@"engine_source_matches_selection"] ?: NSNull.null,
        @"selected_source": DKNullIfNil(playerObs[@"selected_source"]),
        @"selected_gear": DKNullIfNil(playerObs[@"selected_gear"]),
        @"observed_at": playerObs[@"observed_at"] ?: NSNull.null,
    } : nil;

    NSDictionary *measurementDict = @{
        @"evidence_tier": tier,
        @"source_type": DKNullIfNil(sourceType),
        @"selected_quality": DKNullIfNil(selectedQuality),
        @"real_probed": @(realProbed),
        @"author_original_proven": @NO, // 标签绝不等同于作者未转码原文件证据
        @"measured_at": @((long long)llround(measuredAt)),
        @"measured_at_iso": DKNullIfNil(DKFormatISO8601(measuredAt)),
        @"tiers": @{
            @"server_declared": DKProfileSummaryDict(declaredProfile, media.declaredSourceType, media.declaredGearName, media.declaredContainerFormat) ?: NSNull.null,
            @"player_observed": playerTierDict ?: NSNull.null,
            @"remote_track_probed": remoteProfile ? DKProfileSummaryDict(remoteProfile, media.remoteProbedCandidate.source, media.remoteProbedCandidate.gearName, remoteProfile.containerFormat) : NSNull.null,
            @"complete_file_probed": completeProfile ? DKProfileSummaryDict(completeProfile, media.completeFileProbe[@"source"], media.completeFileProbe[@"gear_name"], completeProfile.containerFormat) : NSNull.null,
        },
    };

    return @{
        @"video": videoDict,
        @"audio": audioDict,
        @"container": containerDict,
        @"measurement": measurementDict,
    };
}

NSDictionary *DKMediaWorkInfoBuildPayload(DKWorkInfoRecord *work,
                                          DKMediaInfoRecord *media,
                                          DKMediaWorkInfoScope scope) {
    NSMutableDictionary *payload = [NSMutableDictionary dictionary];
    payload[@"schema_version"] = @(1);
    payload[@"source"] = @"DYe";
    if (scope == DKMediaWorkInfoScopeVideoInfoOnly) {
        payload[@"export_type"] = @"media_info";
        payload[@"aweme_id"] = DKNullIfNil(media.awemeID.length ? media.awemeID : work.awemeID);
        payload[@"media"] = DKBuildMediaDict(media);
    } else if (scope == DKMediaWorkInfoScopeWorkDataOnly) {
        payload[@"export_type"] = @"work_info";
        payload[@"work"] = DKBuildWorkDict(work);
    } else {
        payload[@"export_type"] = @"full_info";
        payload[@"work"] = DKBuildWorkDict(work);
        payload[@"media"] = DKBuildMediaDict(media);
    }
    return DKMediaWorkInfoSanitizeObject(payload, nil);
}

#pragma mark - 纯文本格式化

static NSString *DKValStr(id val, NSString *suffix) {
    if (!val || val == NSNull.null) return @"未知";
    if ([val isKindOfClass:NSString.class]) return [(NSString *)val length] ? [NSString stringWithFormat:@"%@%@", val, suffix ?: @""] : @"未知";
    if ([val isKindOfClass:NSNumber.class]) return [NSString stringWithFormat:@"%@%@", val, suffix ?: @""];
    return @"未知";
}

static NSString *DKBoolStr(id val, NSString *yesStr, NSString *noStr) {
    if (!val || val == NSNull.null) return @"未知";
    return [val boolValue] ? yesStr : noStr;
}

static NSString *DKTierTitle(NSString *tier) {
    if ([tier isEqualToString:@"complete_file_probed"]) return @"完整下载文件实测 (complete_file_probed)";
    if ([tier isEqualToString:@"remote_track_probed"]) return @"远端轨道实测 (remote_track_probed)";
    if ([tier isEqualToString:@"player_observed"]) return @"实际播放器轨道观测 (player_observed)";
    return @"服务端模型声明·未实测 (server_declared)";
}

static NSString *DKFormatBitrate(id bpsVal) {
    if (!bpsVal || bpsVal == NSNull.null) return @"未知";
    long long bps = [bpsVal longLongValue];
    if (bps <= 0) return @"未知";
    return [NSString stringWithFormat:@"%lld bps (%.2f Mbps)", bps, (double)bps / 1000000.0];
}

static NSString *DKFormatBytes(id bytesVal) {
    if (!bytesVal || bytesVal == NSNull.null) return @"未知";
    long long bytes = [bytesVal longLongValue];
    if (bytes <= 0) return @"未知";
    return [NSString stringWithFormat:@"%lld B (%.2f MB)", bytes, (double)bytes / (1024.0 * 1024.0)];
}

static NSString *DKFormatDurationMs(id msVal) {
    if (!msVal || msVal == NSNull.null) return @"未知";
    long long ms = [msVal longLongValue];
    if (ms <= 0) return @"未知";
    return [NSString stringWithFormat:@"%lld ms (%.2f s)", ms, (double)ms / 1000.0];
}

static void DKAppendWorkPlainText(NSMutableString *out, NSDictionary *work) {
    [out appendString:@"=== 作品数据 (DYe) ===\n"];
    [out appendFormat:@"作品 ID：%@\n", DKValStr(work[@"aweme_id"], nil)];
    [out appendFormat:@"作品类型：%@\n", DKValStr(work[@"work_type"], nil)];
    [out appendFormat:@"分享链接：%@\n", DKValStr(work[@"share_url"], nil)];
    NSDictionary *author = work[@"author"];
    [out appendFormat:@"作者昵称：%@\n", DKValStr(author[@"nickname"], nil)];
    [out appendFormat:@"作者 UID：%@ (sec_uid: %@)\n", DKValStr(author[@"uid"], nil), DKValStr(author[@"sec_uid"], nil)];
    [out appendFormat:@"发布时间：%@ (Unix: %@)\n", DKValStr(work[@"create_time_iso"], nil), DKValStr(work[@"create_time"], @" s")];
    [out appendFormat:@"视频时长：%@\n", DKFormatDurationMs(work[@"duration_ms"])];
    NSDictionary *stats = work[@"statistics"];
    [out appendFormat:@"数据统计：播放=%@  点赞=%@  评论=%@  收藏=%@  分享=%@\n",
     DKValStr(stats[@"play_count"], nil),
     DKValStr(stats[@"digg_count"], nil),
     DKValStr(stats[@"comment_count"], nil),
     DKValStr(stats[@"collect_count"], nil),
     DKValStr(stats[@"share_count"], nil)];
    NSArray *tags = [work[@"hashtags"] isKindOfClass:NSArray.class] ? work[@"hashtags"] : @[];
    [out appendFormat:@"话题标签：%@\n", tags.count ? [tags componentsJoinedByString:@" #"] : @"无"];
    NSDictionary *music = work[@"music"];
    [out appendFormat:@"背景音乐：%@ - %@\n", DKValStr(music[@"title"], nil), DKValStr(music[@"author"], nil)];
    if ([work[@"mix_info"] isKindOfClass:NSDictionary.class]) {
        NSDictionary *mix = work[@"mix_info"];
        [out appendFormat:@"所属合集：%@ (ID: %@, 第%@/%@集)\n",
         DKValStr(mix[@"mix_name"], nil), DKValStr(mix[@"mix_id"], nil),
         DKValStr(mix[@"current_episode"], nil), DKValStr(mix[@"total_episode"], nil)];
    } else {
        [out appendString:@"所属合集：无\n"];
    }
    [out appendFormat:@"作品描述：%@\n", DKValStr(work[@"description"], nil)];
}

static void DKAppendMediaPlainText(NSMutableString *out, NSString *awemeID, NSDictionary *media) {
    NSDictionary *video = media[@"video"];
    NSDictionary *audio = media[@"audio"];
    NSDictionary *container = media[@"container"];
    NSDictionary *measure = media[@"measurement"];

    [out appendString:@"=== 视频媒体技术信息 (DYe) ===\n"];
    if (awemeID.length) [out appendFormat:@"作品 ID：%@\n", awemeID];
    [out appendFormat:@"数据来源层级：%@\n", DKTierTitle(measure[@"evidence_tier"])];
    [out appendFormat:@"是否真实探测：%@  媒体来源：%@  选中画质：%@\n",
     DKBoolStr(measure[@"real_probed"], @"是", @"否（仅模型声明）"),
     DKValStr(measure[@"source_type"], nil),
     DKValStr(measure[@"selected_quality"], nil)];
    [out appendFormat:@"采集时间：%@\n", DKValStr(measure[@"measured_at_iso"], nil)];
    [out appendFormat:@"视频 ID：%@\n", DKValStr(video[@"video_id"], nil)];
    [out appendFormat:@"分辨率：%@  帧率：%@\n", DKValStr(video[@"resolution"], nil), DKValStr(video[@"fps"], @" fps")];
    [out appendFormat:@"视频编码：%@  实际/声明视频码率：%@\n", DKValStr(video[@"codec"], nil), DKFormatBitrate(video[@"video_bitrate_bps"])];
    [out appendFormat:@"HDR：%@  色彩空间：%@  像素格式：%@\n",
     DKBoolStr(video[@"hdr"], @"HDR", @"SDR"),
     DKValStr(video[@"color_space"], nil),
     DKValStr(video[@"pixel_format"], nil)];
    [out appendFormat:@"视频时长：%@  容器：%@  文件大小：%@\n",
     DKFormatDurationMs(video[@"duration_ms"]),
     DKValStr(container[@"format"], nil),
     DKFormatBytes(container[@"file_size_bytes"])];
    [out appendFormat:@"音频编码：%@  采样率：%@  声道：%@  音频码率：%@  音频时长：%@\n",
     DKValStr(audio[@"codec"], nil),
     DKValStr(audio[@"sample_rate_hz"], @" Hz"),
     DKValStr(audio[@"channels"], @" ch"),
     DKFormatBitrate(audio[@"bitrate_bps"]),
     DKFormatDurationMs(audio[@"duration_ms"])];
}

NSString *DKMediaWorkInfoRender(DKWorkInfoRecord *work,
                                DKMediaInfoRecord *media,
                                DKMediaWorkInfoScope scope,
                                DKMediaWorkInfoFormat format) {
    NSDictionary *payload = DKMediaWorkInfoBuildPayload(work, media, scope);
    if (format == DKMediaWorkInfoFormatJSON) {
        NSJSONWritingOptions opts = NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys;
        if (@available(iOS 13.0, macOS 10.15, *)) {
            opts |= NSJSONWritingWithoutEscapingSlashes;
        }
        NSError *err = nil;
        NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:opts error:&err];
        if (!data || err) return nil;
        return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    }

    NSMutableString *out = [NSMutableString string];
    if (scope == DKMediaWorkInfoScopeWorkDataOnly) {
        DKAppendWorkPlainText(out, payload[@"work"]);
    } else if (scope == DKMediaWorkInfoScopeVideoInfoOnly) {
        NSString *aid = [payload[@"aweme_id"] isKindOfClass:NSString.class] ? payload[@"aweme_id"] : nil;
        DKAppendMediaPlainText(out, aid, payload[@"media"]);
    } else {
        DKAppendWorkPlainText(out, payload[@"work"]);
        [out appendString:@"\n"];
        NSString *aid = [payload[@"work"][@"aweme_id"] isKindOfClass:NSString.class] ? payload[@"work"][@"aweme_id"] : nil;
        DKAppendMediaPlainText(out, aid, payload[@"media"]);
    }
    return [out copy];
}
