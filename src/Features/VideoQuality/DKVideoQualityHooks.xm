//
//  DKVideoQualityHooks.xm
//  默认播放画质（跟随抖音 / 抖音最高档 / 原画直链）、原画仅 Wi-Fi 与下载视频编码格式设置注册。
//
//  零加载秒播核心设计（适配抖音 41.x C++ StrategyPreload + StrategyPrerender）：
//  1. 彻底摒弃未签名的 aweme/v1/play 冷存储跳转与异步延迟换链——在 AWEVideoModel 生成瞬间（t = 0）即 100% 同步锁定下发列表中的最优热边缘 CDN 流，
//     保留原生 URLKey、fileCs 校验、sizeByte 与多 CDN 容灾列表，零竞争、零冷源 TTFB；
//  2. 全链路同步对齐 AWEVideoModel（bitrateModels / manualBitrateModels / bitrateRawData / dashVideoModel / playURL / playLowBitURL）
//     与 AWEPlayVideoViewController（_bitrateRawDataWithVideoModel: / selectPlayVideoBSModel...），
//     确保 C++ 预加载（MDL）、预解码首帧（StrategyPrerender）与滑入起播 100% 命中同一档位，消除缓冲转圈；
//  3. 识别 4K（adapt_lowest_4_1 / 2160p）、2K（1440p）、60/120fps 高帧率、HDR 与透传原画档（original_* / q=10000），剔除无音轨单轨 dash；
//     「抖音最高档」同规格优先主力热缓存 ByteVC1 硬件解码，「原画直链」优先透传原画与最高码率母流，并在偶发冷节点卡顿时秒级无缝切回 ByteVC1。
//

#import "DouyinHeaders.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKVideoQualityLogic.h"
#import "DKVideoQualityRuntime.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <string.h>

static char kDKResolvedSelectionKey;
static char kDKVideoForceHighestKey;
static char kDKVCStallTokenKey;

@interface DKResolvedVideoQuality : NSObject
@property (nonatomic, assign) DKVideoQualityMode mode;
@property (nonatomic, assign) BOOL forcedHighest;
@property (nonatomic, assign) NSUInteger sourceCount;
@property (nonatomic, strong) id selectedGear;
@property (nonatomic, copy) NSArray *singleGearArray;
@property (nonatomic, copy) NSArray *singleRawArray;
@property (nonatomic, strong) id selectedPlayAddr;
@end

@implementation DKResolvedVideoQuality
@end

@interface AWEVideoModel (DKVideoQuality)
- (NSArray *)bitrateModels;
- (NSArray *)manualBitrateModels;
- (NSArray *)bitrateRawData;
- (id)dashVideoModel;
- (id)playURL;
- (id)playLowBitURL;
- (void)setBitrateModels:(NSArray *)models;
- (void)setBitrateRawData:(NSArray *)rawData;
- (void)setPlayURL:(id)playURL;
@end

@interface AWEPlayVideoViewController (DKVideoQualitySync)
- (void)setModel:(id)model;
- (id)_bitrateRawDataWithVideoModel:(id)videoModel;
- (id)selectPlayVideoBSModelWithCurrentBSModel:(id)currentBSModel
                               currentGearType:(unsigned long long)currentGearType
                                      enableSR:(BOOL)enableSR;
- (void)player:(id)player playbackFailedForURL:(id)url error:(id)error;
- (void)player:(id)player playbackFailedWithError:(id)error;
- (void)player:(id)player didChangeStallState:(long long)state actionType:(long long)actionType reason:(unsigned long long)reason;
- (void)player:(id)player didChangeStallState:(long long)state;
- (void)restartPlayVideoWithPrepare:(BOOL)prepare;
@end

static id DKQValue(id object, NSString *key) {
    if (!object || !key.length) return nil;
    @try {
        id value = [object valueForKey:key];
        return value == NSNull.null ? nil : value;
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static NSString *DKQString(id value) {
    return [value isKindOfClass:NSString.class] ? (NSString *)value : nil;
}

static NSDictionary *DKQDict(id value) {
    return [value isKindOfClass:NSDictionary.class] ? (NSDictionary *)value : nil;
}

static long long DKQInteger(id value) {
    return [value respondsToSelector:@selector(longLongValue)] ? [value longLongValue] : 0;
}

static void DKQInspectURLList(NSArray *urls, int *outHasValid, int *outIsColdOnly) {
    int hasValid = 0;
    int hasHot = 0;
    if ([urls isKindOfClass:NSArray.class]) {
        for (id entry in urls) {
            NSString *u = DKQString(entry);
            if (!u.length || [u containsString:@"watermark=1"]) continue;
            hasValid = 1;
            NSString *host = [NSURL URLWithString:u].host.lowercaseString ?: u.lowercaseString;
            BOOL isCold = [host containsString:@"-cold"]
                || [host containsString:@"cold-src"]
                || [u containsString:@"/aweme/v1/play/"];
            if (!isCold) {
                hasHot = 1;
            }
        }
    }
    if (outHasValid) *outHasValid = hasValid;
    if (outIsColdOnly) *outIsColdOnly = (hasValid && !hasHot) ? 1 : 0;
}

static int DKQInferCodec(id codecObj, id bytevc1Obj, NSString *urlKey, NSString *gearName) {
    NSString *keyLower = urlKey.lowercaseString;
    if ([keyLower containsString:@"_bytevc2_"]) return 2;
    if (codecObj != nil) {
        int c = (int)DKQInteger(codecObj);
        if (c >= 0 && c <= 2) return c;
    }
    if (bytevc1Obj != nil && DKQInteger(bytevc1Obj) == 1) return 1;
    if ([keyLower containsString:@"_bytevc1_"] || [keyLower containsString:@"_h265_"]) return 1;
    if ([keyLower containsString:@"_h264_"]) return 0;
    if ([gearName hasSuffix:@"_1"]) return 1;
    if ([gearName hasSuffix:@"_2"]) return 2;
    if ([gearName hasSuffix:@"_0"]) return 0;
    return -1;
}

static int DKQInferHDR(id hdrTypeObj, id hdrBitObj) {
    NSString *hdrType = DKQString(hdrTypeObj);
    if (hdrType.length > 0 && ![hdrType isEqualToString:@"0"]) return 1;
    if ([hdrTypeObj isKindOfClass:NSNumber.class] && DKQInteger(hdrTypeObj) > 0) return 1;
    if (DKQInteger(hdrBitObj) > 8) return 1;
    return 0;
}

static NSString *DKQRawURLKey(id rawItem) {
    NSDictionary *dict = DKQDict(rawItem);
    if (dict) {
        NSDictionary *playAddr = DKQDict(dict[@"play_addr"]) ?: DKQDict(dict[@"playAddr"]);
        return DKQString(playAddr[@"url_key"]) ?: DKQString(playAddr[@"URLKey"]);
    }
    id playAddr = DKQValue(rawItem, @"playAddr");
    return DKQString(DKQValue(playAddr, @"URLKey"));
}

static NSString *DKQRawGearName(id rawItem) {
    NSDictionary *dict = DKQDict(rawItem);
    if (dict) {
        return DKQString(dict[@"gear_name"]) ?: DKQString(dict[@"gearName"]);
    }
    return DKQString(DKQValue(rawItem, @"gearName"));
}

static long long DKQRawBitrate(id rawItem) {
    NSDictionary *dict = DKQDict(rawItem);
    if (dict) {
        return DKQInteger(dict[@"bit_rate"] ?: dict[@"bitrate"]);
    }
    return DKQInteger(DKQValue(rawItem, @"bitrate"));
}

static id DKQMatchRawItemForGear(id gearModel, NSUInteger gearIndex, NSUInteger totalGears, NSArray *origRaw) {
    if (!gearModel || ![origRaw isKindOfClass:NSArray.class] || origRaw.count == 0) return nil;
    id playAddr = DKQValue(gearModel, @"playAddr");
    NSString *targetKey = DKQString(DKQValue(playAddr, @"URLKey"));
    NSString *targetGear = DKQString(DKQValue(gearModel, @"gearName"));
    long long targetBitrate = DKQInteger(DKQValue(gearModel, @"bitrate"));

    // 1. 优先精确匹配唯一流标识 url_key（区分同名不同码率的 adapt_lowest_1080_1 等多档）。
    if (targetKey.length > 0) {
        for (id raw in origRaw) {
            NSString *rk = DKQRawURLKey(raw);
            if (rk.length > 0 && [rk isEqualToString:targetKey]) return raw;
        }
    }
    // 2. 匹配 gear_name + bit_rate。
    if (targetGear.length > 0 && targetBitrate > 0) {
        for (id raw in origRaw) {
            NSString *rg = DKQRawGearName(raw);
            if (rg && [rg isEqualToString:targetGear] && DKQRawBitrate(raw) == targetBitrate) return raw;
        }
    }
    // 3. 等长一一对应下标且 gear_name 一致。
    if (origRaw.count == totalGears && gearIndex < origRaw.count) {
        id candidate = origRaw[gearIndex];
        NSString *rg = DKQRawGearName(candidate);
        if (!targetGear.length || !rg.length || [rg isEqualToString:targetGear]) return candidate;
    }
    // 4. 兜底按 gear_name 匹配。
    if (targetGear.length > 0) {
        for (id raw in origRaw) {
            NSString *rg = DKQRawGearName(raw);
            if (rg && [rg isEqualToString:targetGear]) return raw;
        }
    }
    return nil;
}

static DKVideoGearMetric DKQMetricForRawItem(id rawItem) {
    DKVideoGearMetric metric = {0, 0, -1, 0, 0, 0, 0, 0, 0};
    NSDictionary *dict = DKQDict(rawItem);
    if (!dict) return metric;
    NSDictionary *playAddr = DKQDict(dict[@"play_addr"]) ?: DKQDict(dict[@"playAddr"]);
    NSArray *urls = [playAddr[@"url_list"] isKindOfClass:NSArray.class] ? playAddr[@"url_list"]
                  : ([playAddr[@"originURLList"] isKindOfClass:NSArray.class] ? playAddr[@"originURLList"] : nil);
    DKQInspectURLList(urls, &metric.hasValidURL, &metric.isColdCDN);

    NSString *gearName = DKQString(dict[@"gear_name"]) ?: DKQString(dict[@"gearName"]);
    long long w = DKQInteger(playAddr[@"width"] ?: playAddr[@"imageWidth"]);
    long long h = DKQInteger(playAddr[@"height"] ?: playAddr[@"imageHeight"]);
    if (w > 0 && h > 0) {
        metric.area = w * h;
    } else {
        long long res = gearName.length ? DKVideoParseGearResolution(gearName.UTF8String) : 0;
        metric.area = res * res;
    }
    metric.bitrate = DKQInteger(dict[@"bit_rate"] ?: dict[@"bitrate"]);
    NSString *urlKey = DKQString(playAddr[@"url_key"]) ?: DKQString(playAddr[@"URLKey"]);
    metric.codec = DKQInferCodec(dict[@"is_h265"], dict[@"is_bytevc1"], urlKey, gearName);
    metric.fps = (int)DKQInteger(dict[@"FPS"] ?: dict[@"fps"]);
    metric.isHDR = DKQInferHDR(dict[@"HDR_type"] ?: dict[@"hdrType"], dict[@"HDR_bit"] ?: dict[@"hdrBit"]);
    long long qType = DKQInteger(dict[@"quality_type"] ?: dict[@"qualityType"]);
    metric.isOriginal = DKVideoGearIsOriginal(gearName.UTF8String, qType);
    NSString *fmt = DKQString(dict[@"format"]);
    metric.isDashOnly = (fmt.length > 0 && [fmt caseInsensitiveCompare:@"dash"] == NSOrderedSame) ? 1 : 0;
    return metric;
}

static DKVideoGearMetric DKQMetricForGearAndRaw(id model, id rawItem) {
    DKVideoGearMetric metric = {0, 0, -1, 0, 0, 0, 0, 0, 0};
    if (!model) return metric;
    id playAddr = DKQValue(model, @"playAddr");
    if (!playAddr) return metric;

    NSArray *urls = DKQValue(playAddr, @"originURLList");
    DKQInspectURLList(urls, &metric.hasValidURL, &metric.isColdCDN);

    NSDictionary *rawDict = DKQDict(rawItem);
    NSDictionary *rawPlayAddr = rawDict ? (DKQDict(rawDict[@"play_addr"]) ?: DKQDict(rawDict[@"playAddr"])) : nil;

    NSString *gearName = DKQString(DKQValue(model, @"gearName"))
        ?: (rawDict ? DKQString(rawDict[@"gear_name"]) : nil);
    long long w = DKQInteger(DKQValue(playAddr, @"imageWidth"));
    long long h = DKQInteger(DKQValue(playAddr, @"imageHeight"));
    if ((w <= 0 || h <= 0) && rawPlayAddr) {
        w = DKQInteger(rawPlayAddr[@"width"]);
        h = DKQInteger(rawPlayAddr[@"height"]);
    }
    if (w > 0 && h > 0) {
        metric.area = w * h;
    } else {
        long long res = gearName.length ? DKVideoParseGearResolution(gearName.UTF8String) : 0;
        metric.area = res * res;
    }

    metric.bitrate = DKQInteger(DKQValue(model, @"bitrate"));
    if (metric.bitrate <= 0 && rawDict) {
        metric.bitrate = DKQInteger(rawDict[@"bit_rate"]);
    }

    NSString *urlKey = DKQString(DKQValue(playAddr, @"URLKey"))
        ?: (rawPlayAddr ? DKQString(rawPlayAddr[@"url_key"]) : nil);
    id codecObj = DKQValue(model, @"isH265") ?: (rawDict ? rawDict[@"is_h265"] : nil);
    id bvc1Obj = DKQValue(model, @"isBytevc1") ?: (rawDict ? rawDict[@"is_bytevc1"] : nil);
    metric.codec = DKQInferCodec(codecObj, bvc1Obj, urlKey, gearName);

    long long fps = DKQInteger(DKQValue(model, @"FPS") ?: DKQValue(model, @"fps"));
    if (fps <= 0 && rawDict) fps = DKQInteger(rawDict[@"FPS"] ?: rawDict[@"fps"]);
    metric.fps = fps > 0 ? (int)fps : 0;

    id hdrType = DKQValue(model, @"HDRType") ?: DKQValue(model, @"hdrType") ?: (rawDict ? rawDict[@"HDR_type"] : nil);
    id hdrBit = DKQValue(model, @"HDRBit") ?: DKQValue(model, @"hdrBit") ?: (rawDict ? rawDict[@"HDR_bit"] : nil);
    metric.isHDR = DKQInferHDR(hdrType, hdrBit);

    long long qType = DKQInteger(DKQValue(model, @"qualityType"));
    if (qType <= 0 && rawDict) qType = DKQInteger(rawDict[@"quality_type"]);
    metric.isOriginal = DKVideoGearIsOriginal(gearName.UTF8String, qType);

    NSString *fmt = DKQString(DKQValue(model, @"format")) ?: (rawDict ? DKQString(rawDict[@"format"]) : nil);
    metric.isDashOnly = (fmt.length > 0 && [fmt caseInsensitiveCompare:@"dash"] == NSOrderedSame) ? 1 : 0;
    return metric;
}

static NSArray *DKQFilterRawBitrateArray(NSArray *rawArray, DKVideoQualityMode mode) {
    if (![rawArray isKindOfClass:NSArray.class] || rawArray.count <= 1) return rawArray;
    id best = nil;
    DKVideoGearMetric bestMetric = {0, 0, -1, 0, 0, 0, 0, 0, 0};
    for (id item in rawArray) {
        DKVideoGearMetric cur = DKQMetricForRawItem(item);
        if (!cur.hasValidURL) continue;
        if (!best || DKVideoGearCompareForPlaybackMode(cur, bestMetric, mode) < 0) {
            best = item;
            bestMetric = cur;
        }
    }
    return best ? @[ best ] : rawArray;
}

// 必须在非重入路径或受控状态下调用；内部统一开启 Bypass 读取原始字段并缓存到 AWEVideoModel（原子关联保证跨预加载线程安全）。
static DKResolvedVideoQuality *DKQResolveSelection(AWEVideoModel *video, NSArray *knownOrigModels, DKVideoQualityMode mode) {
    if (!video || mode == DKVideoQualityFollowDouyin) return nil;

    BOOL forcedHighest = [objc_getAssociatedObject(video, &kDKVideoForceHighestKey) boolValue];
    DKVideoQualityMode targetMode = (mode == DKVideoQualityOriginalDirect && forcedHighest)
        ? DKVideoQualityDouyinHighest : mode;

    DKResolvedVideoQuality *cached = objc_getAssociatedObject(video, &kDKResolvedSelectionKey);
    if (cached && cached.mode == targetMode && cached.forcedHighest == forcedHighest
        && (!knownOrigModels || cached.sourceCount == knownOrigModels.count)) {
        return cached;
    }

    DKVideoQualityBypassBegin();
    NSArray *origModels = [knownOrigModels isKindOfClass:NSArray.class] ? knownOrigModels : DKQValue(video, @"bitrateModels");
    NSArray *origRaw = DKQValue(video, @"bitrateRawData");
    if (![origRaw isKindOfClass:NSArray.class]) origRaw = nil;

    id bestModel = nil;
    NSUInteger bestIndex = 0;
    DKVideoGearMetric bestMetric = {0, 0, -1, 0, 0, 0, 0, 0, 0};

    if ([origModels isKindOfClass:NSArray.class] && origModels.count > 0) {
        NSUInteger count = origModels.count;
        for (NSUInteger i = 0; i < count; i++) {
            id model = origModels[i];
            id matchedRaw = DKQMatchRawItemForGear(model, i, count, origRaw);
            DKVideoGearMetric cur = DKQMetricForGearAndRaw(model, matchedRaw);
            if (!cur.hasValidURL) continue;
            if (!bestModel || DKVideoGearCompareForPlaybackMode(cur, bestMetric, targetMode) < 0) {
                bestModel = model;
                bestIndex = i;
                bestMetric = cur;
            }
        }
    }

    DKResolvedVideoQuality *resolved = nil;
    if (bestModel) {
        resolved = [[DKResolvedVideoQuality alloc] init];
        resolved.mode = targetMode;
        resolved.forcedHighest = forcedHighest;
        resolved.sourceCount = origModels.count;
        resolved.selectedGear = bestModel;
        resolved.singleGearArray = @[ bestModel ];
        resolved.selectedPlayAddr = DKQValue(bestModel, @"playAddr");
        // 若选中的是最优完整 MP4 档，同步匹配其在 bitrateRawData 中的唯一字典，保证 C++ StrategyPreload/Prerender 1:1 对齐。
        id matchedRaw = DKQMatchRawItemForGear(bestModel, bestIndex, origModels.count, origRaw);
        if (matchedRaw) {
            resolved.singleRawArray = @[ matchedRaw ];
        } else if (origRaw.count > 0) {
            resolved.singleRawArray = DKQFilterRawBitrateArray(origRaw, targetMode);
        }
        objc_setAssociatedObject(video, &kDKResolvedSelectionKey, resolved, OBJC_ASSOCIATION_RETAIN);
    }
    DKVideoQualityBypassEnd();
    return resolved;
}

static void DKQInvalidateVideoSelection(id video) {
    if (!video) return;
    objc_setAssociatedObject(video, &kDKResolvedSelectionKey, nil, OBJC_ASSOCIATION_RETAIN);
}

#pragma mark - 原画直链冷节点卡顿秒级切回热缓存 ByteVC1

static AWEVideoModel *DKQVideoModelForPlayerVC(id vc) {
    if (!vc) return nil;
    DKVideoQualityBypassBegin();
    id aweme = DKQValue(vc, @"model");
    AWEVideoModel *video = DKQValue(aweme, @"video");
    DKVideoQualityBypassEnd();
    return [video isKindOfClass:NSClassFromString(@"AWEVideoModel")] ? video : nil;
}

static BOOL DKQCanFallbackOriginalToFasterGear(AWEVideoModel *video) {
    if (!video || DKVideoQualityEffectiveMode() != DKVideoQualityOriginalDirect) return NO;
    if ([objc_getAssociatedObject(video, &kDKVideoForceHighestKey) boolValue]) return NO;
    DKResolvedVideoQuality *origSel = DKQResolveSelection(video, nil, DKVideoQualityOriginalDirect);
    if (!origSel.selectedGear) return NO;

    // 检查切到「抖音最高档（主力热缓存 ByteVC1）」是否会命中另一条更快的热流；若本来就是同一条流则无需无意义重播。
    DKVideoQualityBypassBegin();
    NSArray *origModels = DKQValue(video, @"bitrateModels");
    NSArray *origRaw = DKQValue(video, @"bitrateRawData");
    id highestGear = nil;
    DKVideoGearMetric highestMetric = {0, 0, -1, 0, 0, 0, 0, 0, 0};
    if ([origModels isKindOfClass:NSArray.class]) {
        NSUInteger count = origModels.count;
        for (NSUInteger i = 0; i < count; i++) {
            id model = origModels[i];
            id matchedRaw = DKQMatchRawItemForGear(model, i, count, origRaw);
            DKVideoGearMetric cur = DKQMetricForGearAndRaw(model, matchedRaw);
            if (!cur.hasValidURL) continue;
            if (!highestGear || DKVideoGearCompareForPlaybackMode(cur, highestMetric, DKVideoQualityDouyinHighest) < 0) {
                highestGear = model;
                highestMetric = cur;
            }
        }
    }
    DKVideoQualityBypassEnd();
    return (highestGear != nil && highestGear != origSel.selectedGear);
}

static void DKQFallbackVideoToHighestOnVC(id vc, AWEVideoModel *expectedVideo) {
    if (!vc || !expectedVideo) return;
    if (!NSThread.isMainThread) {
        __weak id weakVC = vc;
        __weak AWEVideoModel *weakVideo = expectedVideo;
        dispatch_async(dispatch_get_main_queue(), ^{
            DKQFallbackVideoToHighestOnVC(weakVC, weakVideo);
        });
        return;
    }
    if ([DKQValue(vc, @"isPausedVideoByHand") boolValue]) return;
    AWEVideoModel *currentVideo = DKQVideoModelForPlayerVC(vc);
    if (currentVideo != expectedVideo || !DKQCanFallbackOriginalToFasterGear(currentVideo)) return;

    objc_setAssociatedObject(currentVideo, &kDKVideoForceHighestKey, @YES, OBJC_ASSOCIATION_RETAIN);
    DKQInvalidateVideoSelection(currentVideo);

    SEL restartSel = @selector(restartPlayVideoWithPrepare:);
    if ([vc respondsToSelector:restartSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(vc, restartSel, YES);
    }
}

static void DKQHandlePlayerStallChange(id vc, long long state) {
    if (!vc || DKVideoQualityEffectiveMode() != DKVideoQualityOriginalDirect) return;
    NSUInteger nextToken = [objc_getAssociatedObject(vc, &kDKVCStallTokenKey) unsignedIntegerValue] + 1;
    objc_setAssociatedObject(vc, &kDKVCStallTokenKey, @(nextToken), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    BOOL inStall = [DKQValue(vc, @"isPlayerInStall") boolValue] || (state == 1);
    if (!inStall) return;
    AWEVideoModel *video = DKQVideoModelForPlayerVC(vc);
    if (!DKQCanFallbackOriginalToFasterGear(video)) return;

    double playbackTime = [DKQValue(vc, @"currentPlaybackTime") doubleValue];
    double waitSec = (playbackTime < 0.08) ? 0.9 : 1.8;

    __weak id weakVC = vc;
    __weak AWEVideoModel *weakVideo = video;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(waitSec * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        id strongVC = weakVC;
        AWEVideoModel *strongVideo = weakVideo;
        if (!strongVC || !strongVideo) return;
        NSUInteger token = [objc_getAssociatedObject(strongVC, &kDKVCStallTokenKey) unsignedIntegerValue];
        if (token != nextToken) return;
        if (![DKQValue(strongVC, @"isPlayerInStall") boolValue]) return;
        DKQFallbackVideoToHighestOnVC(strongVC, strongVideo);
    });
}

#pragma mark - AWEVideoModel Hooks（同步锁定预加载、预渲染与播放档位）

%group DKVideoQualityModelHooks

%hook AWEVideoModel

- (void)setBitrateModels:(NSArray *)models {
    %orig;
    DKQInvalidateVideoSelection(self);
}

- (void)setPlayURL:(id)playURL {
    %orig;
    DKQInvalidateVideoSelection(self);
}

- (NSArray *)bitrateModels {
    if (DKVideoQualityIsBypassed()) return %orig;
    DKVideoQualityMode mode = DKVideoQualityEffectiveMode();
    if (mode == DKVideoQualityFollowDouyin) return %orig;

    DKVideoQualityBypassBegin();
    NSArray *orig = %orig;
    DKVideoQualityBypassEnd();
    if (![orig isKindOfClass:NSArray.class] || orig.count == 0) return orig;

    DKResolvedVideoQuality *resolved = DKQResolveSelection(self, orig, mode);
    return resolved.singleGearArray ?: orig;
}

- (NSArray *)manualBitrateModels {
    if (DKVideoQualityIsBypassed()) return %orig;
    DKVideoQualityMode mode = DKVideoQualityEffectiveMode();
    if (mode == DKVideoQualityFollowDouyin) return %orig;

    DKVideoQualityBypassBegin();
    NSArray *orig = %orig;
    DKVideoQualityBypassEnd();
    if (![orig isKindOfClass:NSArray.class] || orig.count == 0) return orig;

    DKResolvedVideoQuality *resolved = DKQResolveSelection(self, orig, mode);
    return resolved.singleGearArray ?: orig;
}

- (id)playURL {
    if (DKVideoQualityIsBypassed()) return %orig;
    DKVideoQualityMode mode = DKVideoQualityEffectiveMode();
    if (mode == DKVideoQualityFollowDouyin) return %orig;

    DKVideoQualityBypassBegin();
    id orig = %orig;
    DKVideoQualityBypassEnd();

    DKResolvedVideoQuality *resolved = DKQResolveSelection(self, nil, mode);
    return resolved.selectedPlayAddr ?: orig;
}

- (id)playLowBitURL {
    if (DKVideoQualityIsBypassed()) return %orig;
    DKVideoQualityMode mode = DKVideoQualityEffectiveMode();
    if (mode == DKVideoQualityFollowDouyin) return %orig;

    DKVideoQualityBypassBegin();
    id orig = %orig;
    DKVideoQualityBypassEnd();

    DKResolvedVideoQuality *resolved = DKQResolveSelection(self, nil, mode);
    return resolved.selectedPlayAddr ?: orig;
}

%end

%end

%group DKVideoModelRawDataHooks
%hook AWEVideoModel
- (void)setBitrateRawData:(NSArray *)rawData {
    %orig;
    DKQInvalidateVideoSelection(self);
}

- (NSArray *)bitrateRawData {
    if (DKVideoQualityIsBypassed()) return %orig;
    DKVideoQualityMode mode = DKVideoQualityEffectiveMode();
    if (mode == DKVideoQualityFollowDouyin) return %orig;

    DKVideoQualityBypassBegin();
    NSArray *origRaw = %orig;
    NSArray *origModels = DKQValue(self, @"bitrateModels");
    DKVideoQualityBypassEnd();
    if (![origRaw isKindOfClass:NSArray.class] || origRaw.count <= 1) return origRaw;

    if ([origModels isKindOfClass:NSArray.class] && origModels.count > 0) {
        DKResolvedVideoQuality *resolved = DKQResolveSelection(self, origModels, mode);
        if (resolved.singleRawArray.count > 0) return resolved.singleRawArray;
    }
    return DKQFilterRawBitrateArray(origRaw, mode) ?: origRaw;
}
%end
%end

%group DKVideoModelDashHooks
%hook AWEVideoModel
- (id)dashVideoModel {
    if (DKVideoQualityIsBypassed()) return %orig;
    DKVideoQualityMode mode = DKVideoQualityEffectiveMode();
    if (mode == DKVideoQualityFollowDouyin) return %orig;

    DKResolvedVideoQuality *resolved = DKQResolveSelection(self, nil, mode);
    // 当存在有效完整封装 MP4 最高画质档位时屏蔽 DASH 自适应分片表，避免 C++ 预加载 DASH 而播放器选 MP4（或 ABR 动态降回 540P）。
    if (resolved.selectedGear != nil) {
        DKVideoGearMetric metric = DKQMetricForGearAndRaw(resolved.selectedGear, resolved.singleRawArray.firstObject);
        if (!metric.isDashOnly) return nil;
    }
    return %orig;
}
%end
%end

#pragma mark - AWEPlayVideoViewController 预渲染与选档对齐 Hooks

%group DKPlayerVCBitrateRawHooks
%hook AWEPlayVideoViewController
- (id)_bitrateRawDataWithVideoModel:(id)videoModel {
    id orig = %orig;
    if (DKVideoQualityIsBypassed() || ![orig isKindOfClass:NSArray.class] || ((NSArray *)orig).count <= 1) return orig;
    DKVideoQualityMode mode = DKVideoQualityEffectiveMode();
    if (mode == DKVideoQualityFollowDouyin) return orig;

    if ([videoModel isKindOfClass:NSClassFromString(@"AWEVideoModel")]) {
        DKResolvedVideoQuality *resolved = DKQResolveSelection((AWEVideoModel *)videoModel, nil, mode);
        if (resolved.singleRawArray.count > 0) return resolved.singleRawArray;
    }
    return DKQFilterRawBitrateArray((NSArray *)orig, mode) ?: orig;
}
%end
%end

%group DKPlayerVCSelectBSModelHooks
%hook AWEPlayVideoViewController
- (id)selectPlayVideoBSModelWithCurrentBSModel:(id)currentBSModel
                               currentGearType:(unsigned long long)currentGearType
                                      enableSR:(BOOL)enableSR {
    id orig = %orig;
    if (DKVideoQualityIsBypassed()) return orig;
    DKVideoQualityMode mode = DKVideoQualityEffectiveMode();
    if (mode == DKVideoQualityFollowDouyin) return orig;
    // 若用户在横屏/长视频面板内主动手动切换了特定清晰度，尊重当次手动选择。
    if (DKQValue(self, @"manualBSModel") != nil) return orig;

    AWEVideoModel *video = DKQVideoModelForPlayerVC(self);
    if (!video) return orig;
    DKResolvedVideoQuality *resolved = DKQResolveSelection(video, nil, mode);
    return resolved.selectedGear ?: orig;
}
%end
%end

%group DKVideoPlayerRecoveryHooks
%hook AWEPlayVideoViewController

- (void)setModel:(id)model {
    NSUInteger nextToken = [objc_getAssociatedObject(self, &kDKVCStallTokenKey) unsignedIntegerValue] + 1;
    objc_setAssociatedObject(self, &kDKVCStallTokenKey, @(nextToken), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
}

- (void)player:(id)player playbackFailedForURL:(id)url error:(id)error {
    %orig;
    AWEVideoModel *video = DKQVideoModelForPlayerVC(self);
    if (DKQCanFallbackOriginalToFasterGear(video)) {
        DKQFallbackVideoToHighestOnVC(self, video);
    }
}

- (void)player:(id)player playbackFailedWithError:(id)error {
    %orig;
    AWEVideoModel *video = DKQVideoModelForPlayerVC(self);
    if (DKQCanFallbackOriginalToFasterGear(video)) {
        DKQFallbackVideoToHighestOnVC(self, video);
    }
}

%end
%end

%group DKVideoPlayerStall3Hooks
%hook AWEPlayVideoViewController
- (void)player:(id)player didChangeStallState:(long long)state actionType:(long long)actionType reason:(unsigned long long)reason {
    %orig;
    DKQHandlePlayerStallChange(self, state);
}
%end
%end

%group DKVideoPlayerStall1Hooks
%hook AWEPlayVideoViewController
- (void)player:(id)player didChangeStallState:(long long)state {
    %orig;
    DKQHandlePlayerStallChange(self, state);
}
%end
%end

static char DKMethodReturnTypeChar(Class cls, SEL sel) {
    Method m = cls ? class_getInstanceMethod(cls, sel) : NULL;
    if (!m) return 0;
    const char *enc = method_getTypeEncoding(m);
    return (enc && enc[0]) ? enc[0] : 0;
}

%ctor {
    DKVideoQualityStartNetworkMonitor();

    DKSettingsRegister(DKKeyVideoDefaultQuality, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyVideoDefaultQuality, @"默认播放画质",
                                                 @[ @"跟随抖音", @"抖音最高档", @"原画直链" ]);
        return DKSettingsNeedsRestart(DKSettingsWithInfo(item,
            @"重启抖音或刷新尚未预加载的新视频后生效。\n"
            @"· 抖音最高档：全链路同步锁定 4K/2K/1080P 最高分辨率与 60fps 高帧率，同规格优先主力热缓存 ByteVC1 硬件解码，100% 命中预加载秒开。\n"
            @"· 原画直链：优先锁定作者免转码透传原画（original 档）与热节点最高码率母流（qs=0），同步预加载与首帧预解码；冷节点卡顿时自动切回热缓存。"));
    });

    DKSettingsRegister(DKKeyVideoOriginalWifiOnly, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyVideoOriginalWifiOnly, @"原画仅 Wi-Fi",
            @"默认关闭（移动网络不限制）。开启后，默认播放画质为「原画直链」时仅在非计费 Wi-Fi 下启用（个人热点与低数据模式视为计费网络），移动/计费网络自动回退「抖音最高档」。");
    });

    DKSettingsRegister(DKKeyMediaSaveVideoCodec, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyMediaSaveVideoCodec, @"下载视频编码格式",
                                                 @[ @"默认", @"H264", @"H265", @"原画直链" ]);
        return DKSettingsWithInfo(item,
            @"设置长按无水印保存视频时的首选地址与编码档：\n"
            @"· 默认：自动选取透传原画或最高分辨率/高帧率/最高码率的相册可播档位（跳过 iOS 相册不可解码的 ByteVC2）。\n"
            @"· H264 / H265：按所选编码优先下载最高清档位，缺失时自动回退其他可播编码。\n"
            @"· 原画直链：优先走透传原画、4K/2K 高清档与服务端 vid 直链下载，失败或相册不兼容时自动回退。");
    });

    Class videoClass = NSClassFromString(@"AWEVideoModel");
    if (videoClass) {
        %init(DKVideoQualityModelHooks);
        if (DKMethodReturnTypeChar(videoClass, @selector(bitrateRawData)) == '@') {
            %init(DKVideoModelRawDataHooks);
        }
        if (DKMethodReturnTypeChar(videoClass, @selector(dashVideoModel)) == '@') {
            %init(DKVideoModelDashHooks);
        }
    }

    Class playerVC = NSClassFromString(@"AWEPlayVideoViewController");
    if (playerVC) {
        if (DKMethodReturnTypeChar(playerVC, @selector(_bitrateRawDataWithVideoModel:)) == '@') {
            %init(DKPlayerVCBitrateRawHooks);
        }
        if (DKMethodReturnTypeChar(playerVC, @selector(selectPlayVideoBSModelWithCurrentBSModel:currentGearType:enableSR:)) == '@') {
            %init(DKPlayerVCSelectBSModelHooks);
        }
        if (class_getInstanceMethod(playerVC, @selector(restartPlayVideoWithPrepare:))) {
            %init(DKVideoPlayerRecoveryHooks);
            if (class_getInstanceMethod(playerVC, @selector(player:didChangeStallState:actionType:reason:))) {
                %init(DKVideoPlayerStall3Hooks);
            } else if (class_getInstanceMethod(playerVC, @selector(player:didChangeStallState:))) {
                %init(DKVideoPlayerStall1Hooks);
            }
        }
    }
}
