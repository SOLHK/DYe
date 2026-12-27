// 原画播放：后台首选第三方解析，实测后与原生最高档比较。
// 每个视频在首次预加载读取时发布一个不可变 bundle；异步完成只缓存，绝不重启正在播放的播放器。
// 请求/选档与引擎实际信息分别记录；没有引擎证据时实际画质保持 unknown。

#import "DKAwemeMedia.h"
#import "DKDiagnosticRecorder.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKVideoQualityLogic.h"
#import "DKVideoQualityRuntime.h"
#import "DKVideoQualityPlaybackState.h"
#import "DKOriginalVideoService.h"
#import "DKMediaResolver.h"
#import "DKMediaSelect.h"
#import <objc/runtime.h>
#import <string.h>

static char kDKResolvedSelectionKey;
static char kDKOriginalPlaybackContextKey;
static char kDKEngineObservationKey;
static char kDKPhotoVideoKey;

@interface DKResolvedVideoQuality : NSObject
@property (nonatomic, assign) DKVideoQualityMode mode;
@property (nonatomic, assign) BOOL preserveNativeDASH;
@property (nonatomic, assign) BOOL passthroughNative;
@property (nonatomic, strong) DKOriginalVideoCandidate *candidate;
@property (nonatomic, copy) NSString *awemeID;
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
- (void)setManualBitrateModels:(NSArray *)models;
- (void)setDashVideoModel:(id)dashVideoModel;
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

static int DKQInferHDR(id hdrTypeObj, __unused id hdrBitObj) {
    NSString *type = DKQString(hdrTypeObj).lowercaseString;
    if ([type isEqualToString:@"0"] || [type isEqualToString:@"sdr"]) return 0;
    if ([type containsString:@"hdr"] || [type containsString:@"hlg"] || [type containsString:@"pq"] || [type containsString:@"dolby"]) return 1;
    if ([hdrTypeObj respondsToSelector:@selector(longLongValue)] && [hdrTypeObj longLongValue] > 0) return 1;
    // Ten-bit storage alone is not HDR evidence.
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
            if (rg && [rg isEqualToString:targetGear] && DKQRawBitrate(raw) == targetBitrate) {
                NSDictionary *dict = DKQDict(raw);
                NSDictionary *addr = DKQDict(dict[@"play_addr"]) ?: DKQDict(dict[@"playAddr"]);
                NSArray *urls = addr[@"url_list"] ?: addr[@"originURLList"];
                if ([urls isEqual:DKQValue(playAddr, @"originURLList")]) return raw;
            }
        }
    }
    // Missing exact stream identity is not permission to substitute a different raw gear.
    // URLs are the final equality check when the native model omitted URLKey.
    NSArray *targetURLs = DKQValue(playAddr, @"originURLList");
    if (targetURLs.count) {
        for (id raw in origRaw) {
            NSDictionary *dict = DKQDict(raw);
            NSDictionary *addr = DKQDict(dict[@"play_addr"]) ?: DKQDict(dict[@"playAddr"]);
            NSArray *urls = addr[@"url_list"] ?: addr[@"originURLList"];
            if ([urls isEqual:targetURLs] && DKQRawBitrate(raw) == targetBitrate) return raw;
        }
    }
    return nil;
}

static DKVideoGearMetric DKQMetricForGearAndRaw(id model, id rawItem) {
    DKVideoGearMetric metric = {0, 0, -1, 0, 0, 0, 0, 0, 0};
    if (!model) return metric;
    id playAddr = DKQValue(model, @"playAddr");
    // DASH gear metadata is meaningful even when its manifest/audio lives elsewhere.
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

    NSString *modelFormat = DKQString(DKQValue(model, @"format")).lowercaseString;
    NSString *rawFormat = DKQString(rawDict[@"format"]).lowercaseString;
    // An empty/default model field must not conceal the matched raw stream's DASH format.
    metric.isDashOnly = [modelFormat isEqualToString:@"dash"] || [rawFormat isEqualToString:@"dash"];
    return metric;
}

// Reads only fields already used by the native model/raw pipeline. A gear-name short
// side is a lower bound, not a fabricated width/height pair.
static DKPlaybackDASHFloor DKQFloorForNativeGear(id gear, id rawItem) {
    DKPlaybackDASHFloor floor = {0};
    NSDictionary *raw = DKQDict(rawItem);
    NSDictionary *rawAddr = DKQDict(raw[@"play_addr"]) ?: DKQDict(raw[@"playAddr"]);
    id addr = DKQValue(gear, @"playAddr");
    NSString *name = DKQString(DKQValue(gear, @"gearName")) ?: DKQString(raw[@"gear_name"]) ?: DKQString(raw[@"gearName"]);
    long long width = DKQInteger(DKQValue(addr, @"imageWidth"));
    long long height = DKQInteger(DKQValue(addr, @"imageHeight"));
    if (width <= 0 || height <= 0) {
        width = DKQInteger(rawAddr[@"width"] ?: rawAddr[@"imageWidth"]);
        height = DKQInteger(rawAddr[@"height"] ?: rawAddr[@"imageHeight"]);
    }
    floor.shortSideFloor = width > 0 && height > 0 ? MIN(width, height) : DKVideoParseGearResolution(name.UTF8String);
    if (gear) floor.metric = DKQMetricForGearAndRaw(gear, rawItem);
    else {
        DKQInspectURLList(rawAddr[@"url_list"] ?: rawAddr[@"originURLList"], &floor.metric.hasValidURL, &floor.metric.isColdCDN);
        floor.metric.area = width > 0 && height > 0 ? width * height : floor.shortSideFloor * floor.shortSideFloor;
        floor.metric.bitrate = DKQInteger(raw[@"bit_rate"] ?: raw[@"bitrate"]);
        floor.metric.fps = (int)DKQInteger(raw[@"FPS"] ?: raw[@"fps"]);
        floor.metric.isHDR = DKQInferHDR(raw[@"HDR_type"] ?: raw[@"hdrType"], raw[@"HDR_bit"]);
        floor.metric.codec = DKQInferCodec(raw[@"is_h265"], raw[@"is_bytevc1"], rawAddr[@"url_key"] ?: rawAddr[@"URLKey"], name);
        NSString *format = DKQString(raw[@"format"]);
        floor.metric.isDashOnly = [format caseInsensitiveCompare:@"dash"] == NSOrderedSame && format.length > 0;
    }
    return floor;
}

@interface DKOriginalPlaybackContext : NSObject
@property (nonatomic, weak) id aweme;
@property (nonatomic, copy) NSString *awemeID;
@property (nonatomic, copy) NSString *shareURL;
@property (nonatomic, copy) NSArray<DKOriginalVideoCandidate *> *nativeCandidates;
@property (nonatomic, strong) DKOriginalVideoCandidate *approvedCandidate;
@property (nonatomic, strong) DKOriginalVideoCandidate *measuredBaseline;
@property (nonatomic, strong) DKOriginalVideoRequest *request;
@property (nonatomic, assign) NSUInteger generation;
@property (nonatomic, assign) BOOL rejected;
@property (nonatomic, assign) BOOL finished;
@property (nonatomic, assign) BOOL policyAllowed;
@property (nonatomic, assign) NSTimeInterval finishedAt;
@property (nonatomic, assign) NSTimeInterval retryDelay;
@property (nonatomic, strong) NSHashTable *owners;
@property (nonatomic, strong) NSHashTable *consumers;
@end
@implementation DKOriginalPlaybackContext
- (instancetype)init { if ((self = [super init])) { _owners = [NSHashTable weakObjectsHashTable]; _consumers = [NSHashTable weakObjectsHashTable]; } return self; }
- (void)dealloc { [_request cancel]; }
@end

static Class DKQAWEVideoModelClass(void) {
    static Class cls = Nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cls = NSClassFromString(@"AWEVideoModel"); });
    return cls;
}

// 在模型解析和播放器换绑时确定归属，所有地址、码率与 DASH getter 共用同一结论。
// 不改写宿主字段。模型换绑回普通视频时清除图文标记，过期回调由 context 身份隔离。
static BOOL DKQBindPhotoKind(AWEVideoModel *video, BOOL photo) {
    if (video && (objc_getAssociatedObject(video, &kDKPhotoVideoKey) != nil) != photo) {
        DKOriginalVideoRequest *reqToCancel = nil;
        @synchronized (video) {
            DKOriginalPlaybackContext *context = objc_getAssociatedObject(video, &kDKOriginalPlaybackContextKey);
            reqToCancel = context.request;
            context.request = nil;
            objc_setAssociatedObject(video, &kDKOriginalPlaybackContextKey, nil, OBJC_ASSOCIATION_RETAIN);
            objc_setAssociatedObject(video, &kDKResolvedSelectionKey, nil, OBJC_ASSOCIATION_RETAIN);
            objc_setAssociatedObject(video, &kDKPhotoVideoKey, photo ? @YES : nil, OBJC_ASSOCIATION_RETAIN);
        }
        [reqToCancel cancel];
    }
    return photo;
}

static void DKQStartAwemeResolutionWithVideo(id aweme, AWEVideoModel *knownVideo, BOOL allowTrackingDefer);

@interface DKQDeferredPrefetchDrainer : NSObject
- (void)drain;
@end

static NSHashTable *gDKQDeferredAwemes = nil;
static BOOL gDKQDrainScheduled = NO;
static DKQDeferredPrefetchDrainer *gDKQDrainer = nil;

@implementation DKQDeferredPrefetchDrainer
- (void)drain {
    gDKQDrainScheduled = NO;
    if (!gDKQDeferredAwemes.count) return;
    // 若用户在排空前再次开始滑动（重新进入 UITrackingRunLoopMode），继续推迟到默认主循环空闲帧。
    if ([NSRunLoop.currentRunLoop.currentMode isEqualToString:UITrackingRunLoopMode]) {
        gDKQDrainScheduled = YES;
        [self performSelector:@selector(drain) withObject:nil afterDelay:0.06 inModes:@[ NSDefaultRunLoopMode ]];
        return;
    }
    NSArray *all = gDKQDeferredAwemes.allObjects;
    if (all.count > 4) {
        // 连续快滑跨过多条视频后仅保留少量待消费条目，避免停手瞬间并发发起大批量 HTTP + AVURLAsset 探测造成掉帧。
        [gDKQDeferredAwemes removeAllObjects];
        for (NSUInteger i = all.count - 4; i < all.count; i++) {
            [gDKQDeferredAwemes addObject:all[i]];
        }
        all = gDKQDeferredAwemes.allObjects;
    }
    NSUInteger limit = MIN((NSUInteger)2, all.count);
    for (NSUInteger i = 0; i < limit; i++) {
        id item = all[i];
        [gDKQDeferredAwemes removeObject:item];
        DKQStartAwemeResolutionWithVideo(item, nil, YES);
    }
    if (gDKQDeferredAwemes.count > 0 && !gDKQDrainScheduled) {
        gDKQDrainScheduled = YES;
        [self performSelector:@selector(drain) withObject:nil afterDelay:0.05 inModes:@[ NSDefaultRunLoopMode ]];
    }
}
@end

static BOOL DKQFastCanSkipResolution(AWEVideoModel *video, id aweme) {
    @synchronized (video) {
        DKOriginalPlaybackContext *context = objc_getAssociatedObject(video, &kDKOriginalPlaybackContextKey);
        if (context.aweme != aweme) return NO;
        BOOL allowed = DKVideoQualityEffectiveMode() == DKVideoQualityOriginalDirect && context.shareURL.length > 0;
        if (context.policyAllowed != allowed) return NO;
        if (context.request) return YES;
        return context.finished && NSDate.date.timeIntervalSince1970 - context.finishedAt < MAX(1.0, context.retryDelay);
    }
}

static void DKQStartAwemeResolutionWithVideo(id aweme, AWEVideoModel *knownVideo, BOOL allowTrackingDefer) {
    if (!aweme || DKVideoQualityConfiguredMode() != DKVideoQualityOriginalDirect) return;
    if (!NSThread.isMainThread) {
        __weak id weakAweme = aweme;
        dispatch_async(dispatch_get_main_queue(), ^{ DKQStartAwemeResolutionWithVideo(weakAweme, nil, YES); });
        return;
    }
    AWEVideoModel *video = knownVideo;
    if (!video) {
        DKVideoQualityBypassBegin();
        video = DKQValue(aweme, @"video");
        DKVideoQualityBypassEnd();
    }
    Class videoCls = DKQAWEVideoModelClass();
    if (!video || (videoCls && ![video isKindOfClass:videoCls])) return;
    if (objc_getAssociatedObject(video, &kDKPhotoVideoKey)) return;
    if (allowTrackingDefer && DKQFastCanSkipResolution(video, aweme)) return;
    if (allowTrackingDefer && DKQBindPhotoKind(video, DKAwemeIsPhotoPost(aweme))) return;
    // 120Hz 手指滑动/惯性滚动期间（UITrackingRunLoopMode）推迟启动新视频的网络原画探测与 AVURLAsset 轨道采样，
    // 滑动停稳切回 NSDefaultRunLoopMode 后立即批量执行，彻底消除切视频时主线程 KVC 反射与解码带宽争抢。
    if (allowTrackingDefer && [NSRunLoop.currentRunLoop.currentMode isEqualToString:UITrackingRunLoopMode]) {
        // 宿主的 -hash 可重新读取 video，调用它会递归进入本预取分支。
        if (!gDKQDeferredAwemes) gDKQDeferredAwemes = DKVideoQualityCreateDeferredAwemeTable();
        [gDKQDeferredAwemes addObject:aweme];
        if (!gDKQDrainScheduled) {
            gDKQDrainScheduled = YES;
            if (!gDKQDrainer) gDKQDrainer = [DKQDeferredPrefetchDrainer new];
            [gDKQDrainer performSelector:@selector(drain) withObject:nil afterDelay:0.04 inModes:@[ NSDefaultRunLoopMode ]];
        }
        return;
    }
    NSString *awemeID = DKVideoQualityAwemeID(aweme);
    if (!awemeID.length) return;
    NSString *shareURL = DKVideoQualityPublicShareURL(aweme);
    BOOL allowed = DKVideoQualityEffectiveMode() == DKVideoQualityOriginalDirect && shareURL.length > 0;
    DKOriginalPlaybackContext *context;
    DKOriginalVideoRequest *staleReqToCancel = nil;
    BOOL earlyReturn = NO;
    @synchronized (video) {
        context = objc_getAssociatedObject(video, &kDKOriginalPlaybackContextKey);
        BOOL sameIdentity = context && [context.awemeID isEqualToString:awemeID]
            && [context.shareURL isEqualToString:shareURL ?: @""];
        DKOriginalVideoCandidate *liveCache = allowed && context.approvedCandidate
            ? [[DKOriginalVideoService shared] cachedCandidateForAwemeID:awemeID] : nil;
        BOOL validApprovalCache = liveCache.videoID.length && [liveCache.videoID isEqualToString:context.approvedCandidate.videoID];
        DKPlaybackResolutionState state = {sameIdentity, context.policyAllowed, context.request != nil,
            context.finished, context.approvedCandidate != nil, context.finishedAt, context.retryDelay};
        if (DKPlaybackResolutionCanReuse(state, allowed, validApprovalCache, NSDate.date.timeIntervalSince1970)) {
            context.aweme = aweme;
            return;
        }
        staleReqToCancel = context.request;
        context.request = nil;
        NSArray *owners = context.owners.allObjects;
        NSArray *consumers = context.consumers.allObjects;
        context = [DKOriginalPlaybackContext new];
        for (id owner in owners) [context.owners addObject:owner];
        for (id owner in consumers) [context.consumers addObject:owner];
        context.aweme = aweme;
        context.awemeID = awemeID;
        context.shareURL = shareURL ?: @"";
        context.policyAllowed = allowed;
        context.retryDelay = 10;
        context.nativeCandidates = DKSelectNativeQualityCandidates(DKResolveVideo(video));
        context.generation = 1;
        objc_setAssociatedObject(video, &kDKOriginalPlaybackContextKey, context, OBJC_ASSOCIATION_RETAIN);
        if (!allowed) {
            context.finished = YES;
            context.finishedAt = NSDate.date.timeIntervalSince1970;
            DKVideoQualityLog(@"playback_native_policy", awemeID,
                             @{@"reason": shareURL.length ? @"wifi_only_policy" : @"public_share_link_missing",
                               @"fallback": @YES, @"player_actual": @"unknown"});
            earlyReturn = YES;
        } else {
            DKOriginalVideoCandidate *cached = [[DKOriginalVideoService shared] cachedCandidateForAwemeID:awemeID];
            if (cached && cached.videoID.length && context.nativeCandidates.count) {
                BOOL acceptable = YES;
                for (DKOriginalVideoCandidate *baseline in context.nativeCandidates) {
                    if (!baseline.videoID.length || ![cached.videoID isEqualToString:baseline.videoID]
                        || DKOriginalQualityRejection(cached.profile, baseline.profile, NO)) { acceptable = NO; break; }
                }
                if (acceptable) context.approvedCandidate = cached;
            }
        }
    }
    [staleReqToCancel cancel];
    if (earlyReturn) return;
    __weak AWEVideoModel *weakVideo = video;
    __weak DKOriginalPlaybackContext *weakContext = context;
    NSUInteger generation = context.generation;
    DKOriginalVideoRequest *request = [[DKOriginalVideoService shared] resolveAwemeID:awemeID shareURL:shareURL
        nativeCandidates:context.nativeCandidates purpose:@"playback_prefetch" completion:^(DKOriginalVideoResult *result) {
            AWEVideoModel *currentVideo = weakVideo;
            if (!currentVideo) return;
            BOOL alreadyPrepared = NO;
            @synchronized (currentVideo) {
                DKOriginalPlaybackContext *current = objc_getAssociatedObject(currentVideo, &kDKOriginalPlaybackContextKey);
                if (!current || current != weakContext || current.generation != generation || ![current.awemeID isEqualToString:awemeID]) return;
                current.request = nil;
                current.finished = YES;
                current.finishedAt = NSDate.date.timeIntervalSince1970;
                current.retryDelay = 10;
                current.approvedCandidate = result.candidate;
                current.measuredBaseline = result.nativeBaseline;
                // A published selection belongs to native preloading. Never replace it after async completion.
                alreadyPrepared = objc_getAssociatedObject(currentVideo, &kDKResolvedSelectionKey) != nil;
            }
            NSDictionary *readyFields = @{
                @"accepted": @(result.candidate != nil), @"cache_hit": @(result.cacheHit),
                @"deferred_until_new_prepare": @(alreadyPrepared), @"reason": result.reason ?: @"unknown",
                @"player_actual": @"unknown"
            };
            DKVideoQualityLog(@"playback_resolution_ready", awemeID, readyFields);
            DKDiagnosticRecordVideoEvent(@"playback_resolution_ready", awemeID, readyFields);
        }];
    BOOL cancelNewReq = NO;
    @synchronized (video) {
        if (objc_getAssociatedObject(video, &kDKOriginalPlaybackContextKey) == context && context.generation == generation) context.request = request;
        else cancelNewReq = YES;
    }
    if (cancelNewReq) [request cancel];
    // The context is owned only by its video. Dead/reused models cancel immediately; a bounded
    // lease also removes hidden prefetch consumers that never reach a visible controller.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        AWEVideoModel *leasedVideo = weakVideo;
        DKOriginalPlaybackContext *leasedContext = weakContext;
        if (!leasedVideo || !leasedContext) return;
        DKOriginalVideoRequest *expiredReq = nil;
        @synchronized (leasedVideo) {
            if (objc_getAssociatedObject(leasedVideo, &kDKOriginalPlaybackContextKey) != leasedContext
                || leasedContext.generation != generation || !leasedContext.request) return;
            leasedContext.generation++;
            expiredReq = leasedContext.request;
            leasedContext.request = nil;
            leasedContext.finished = YES;
            leasedContext.finishedAt = NSDate.date.timeIntervalSince1970;
            leasedContext.retryDelay = 3;
        }
        [expiredReq cancel];
        DKVideoQualityLog(@"playback_prefetch_expired", awemeID, @{@"reason": @"consumer_lease_elapsed", @"player_actual": @"unknown"});
    });
}

// The association publishes a coherent bundle once. A short model lock avoids two preload threads
// observing different sources; network and probing are never performed while resolving this bundle.
static DKResolvedVideoQuality *DKQResolveSelection(AWEVideoModel *video, NSArray *knownOrigModels, DKVideoQualityMode mode) {
    if (!video || mode == DKVideoQualityFollowDouyin) return nil;
    @synchronized (video) {
        if (objc_getAssociatedObject(video, &kDKPhotoVideoKey)) return nil;
        DKResolvedVideoQuality *cached = objc_getAssociatedObject(video, &kDKResolvedSelectionKey);
        if (cached && !(cached.candidate && mode != DKVideoQualityOriginalDirect)) {
            return (cached.preserveNativeDASH || cached.passthroughNative) ? nil : cached;
        }
        if (cached) objc_setAssociatedObject(video, &kDKResolvedSelectionKey, nil, OBJC_ASSOCIATION_RETAIN);
        DKVideoQualityBypassBegin();
        @try {
            NSArray *normal = [knownOrigModels isKindOfClass:NSArray.class] ? knownOrigModels : DKQValue(video, @"bitrateModels");
            NSMutableArray *origModels = [NSMutableArray array];
            if ([normal isKindOfClass:NSArray.class]) [origModels addObjectsFromArray:normal];
            NSArray *manual = DKQValue(video, @"manualBitrateModels");
            if ([manual isKindOfClass:NSArray.class]) for (id model in manual) if (![origModels containsObject:model]) [origModels addObject:model];
            NSArray *origRaw = DKQValue(video, @"bitrateRawData");
            if (![origRaw isKindOfClass:NSArray.class]) origRaw = nil;
            BOOL nativeDASHModel = DKQValue(video, @"dashVideoModel") != nil;
            NSMutableArray<NSValue *> *dashFloors = [NSMutableArray array];
            id bestModel = nil, bestRaw = nil, templateModel = nil;
            DKVideoGearMetric bestMetric = {0, 0, -1, 0, 0, 0, 0, 0, 0};
            for (NSUInteger i = 0; i < origModels.count; i++) {
                id model = origModels[i];
                id raw = DKQMatchRawItemForGear(model, i, origModels.count, origRaw);
                DKPlaybackDASHFloor floor = DKQFloorForNativeGear(model, raw);
                DKVideoGearMetric metric = floor.metric;
                if (metric.isDashOnly) [dashFloors addObject:[NSValue valueWithBytes:&floor objCType:@encode(DKPlaybackDASHFloor)]];
                if (!templateModel && DKQValue(model, @"playAddr")) templateModel = model;
                if (!metric.hasValidURL || metric.isDashOnly) continue;
                // Do not publish mismatched model/raw streams to MDL and the player.
                if (origRaw.count && !raw) continue;
                if (!bestModel || DKVideoGearCompareForPlaybackMode(metric, bestMetric, mode) < 0) {
                    bestModel = model; bestRaw = raw; bestMetric = metric;
                }
            }
            // Raw-only DASH declarations may contain a higher gear missing from bitrateModels.
            for (id item in origRaw) {
                DKPlaybackDASHFloor floor = DKQFloorForNativeGear(DKQDict(item) ? nil : item, item);
                if (floor.metric.isDashOnly) [dashFloors addObject:[NSValue valueWithBytes:&floor objCType:@encode(DKPlaybackDASHFloor)]];
            }
            DKPlaybackDASHFloor nativeComplete = DKQFloorForNativeGear(bestModel, bestRaw);
            BOOL preserveDASH = nativeDASHModel && !dashFloors.count;
            for (NSValue *value in dashFloors) {
                DKPlaybackDASHFloor floor; [value getValue:&floor];
                if (DKPlaybackDASHNeedsNative(floor, nativeComplete)) preserveDASH = YES;
            }
            DKOriginalPlaybackContext *context = objc_getAssociatedObject(video, &kDKOriginalPlaybackContextKey);
            DKResolvedVideoQuality *resolved = [DKResolvedVideoQuality new];
            resolved.mode = mode;
            resolved.awemeID = context.awemeID;
            if (bestModel) {
                resolved.selectedGear = bestModel;
                resolved.selectedPlayAddr = DKQValue(bestModel, @"playAddr");
                resolved.singleGearArray = @[bestModel];
                resolved.singleRawArray = bestRaw ? @[bestRaw] : nil;
            }
            NSString *reason = @"native_first_frame_without_wait";
            BOOL freshApproval = context.awemeID.length && [[DKOriginalVideoService shared] cachedCandidateForAwemeID:context.awemeID] != nil;
            if (mode == DKVideoQualityOriginalDirect && context.approvedCandidate && !context.rejected && freshApproval) {
                DKVideoQualityProfile *actual = context.approvedCandidate.profile;
                DKPlaybackDASHFloor proposed = {{(long long)actual.width * actual.height, actual.bitrate,
                    (int)actual.codec, context.approvedCandidate.urls.count > 0, (int)llround(actual.fps), actual.hdr == 1, 0, 0, 0}, MIN(actual.width, actual.height)};
                BOOL preservesDASHFloor = !(nativeDASHModel && !dashFloors.count);
                for (NSValue *value in dashFloors) {
                    DKPlaybackDASHFloor floor; [value getValue:&floor];
                    if (DKPlaybackDASHNeedsNative(floor, proposed)) { preservesDASHFloor = NO; break; }
                }
                // Recheck local declarations, including gear-name-only lower bounds that cannot
                // be represented as exact AVAsset dimensions in the shared service profile.
                NSDictionary *bundle = preservesDASHFloor
                    ? DKVideoQualityCreatePlaybackBundle(context.approvedCandidate, bestModel ?: templateModel, context.awemeID, &reason) : nil;
                if (!preservesDASHFloor) reason = @"native_dash_floor_unpreserved";
                if (bundle && !bestModel && ![DKQString(DKQValue(bundle[@"gear"], @"format")) isEqualToString:@"mp4"]) {
                    bundle = nil; reason = @"playback_complete_format_unverified";
                }
                if (bundle) {
                    resolved.candidate = context.approvedCandidate;
                    resolved.selectedGear = bundle[@"gear"];
                    resolved.selectedPlayAddr = bundle[@"addr"];
                    resolved.singleGearArray = @[bundle[@"gear"]];
                    resolved.singleRawArray = @[bundle[@"raw"]];
                    reason = @"verified_candidate_ready_before_prepare";
                } else if (preservesDASHFloor) {
                    // 锁定当前视频的模型构建失败状态（如 playback_model_roundtrip_failed），
                    // 杜绝后续每次访问 bitrateModels/playURL/dashVideoModel 时在主线程重复几十遍反射构建与日志刷屏。
                    context.rejected = YES;
                }
            }
            if (!resolved.candidate && preserveDASH) {
                // Publish a passthrough sentinel so every getter retains the SAME original
                // DASH pipeline. A late async approval cannot replace it mid-play; only the
                // existing explicit new-player prepare boundary may start a new bundle epoch.
                resolved.preserveNativeDASH = YES;
                resolved.selectedGear = nil; resolved.selectedPlayAddr = nil;
                resolved.singleGearArray = nil; resolved.singleRawArray = nil;
                objc_setAssociatedObject(video, &kDKResolvedSelectionKey, resolved, OBJC_ASSOCIATION_RETAIN);
                DKVideoQualityLog(@"playback_preserve_native_dash", context.awemeID,
                    @{@"reason": [reason isEqualToString:@"native_first_frame_without_wait"] ? @"higher_or_unverified_native_dash_floor" : reason,
                      @"source": @"native_dash", @"raw_model_passthrough": @YES, @"player_actual": @"unknown"});
                return nil;
            }
            if (!resolved.selectedGear) {
                // 图集/直播或无有效直链档位的模型同样写入透传哨兵，直至 setBitrateModels:/setPlayURL: 触发新周期，消除每次 getter KVC 全量重扫。
                resolved.passthroughNative = YES;
                objc_setAssociatedObject(video, &kDKResolvedSelectionKey, resolved, OBJC_ASSOCIATION_RETAIN);
                return nil;
            }
            objc_setAssociatedObject(video, &kDKResolvedSelectionKey, resolved, OBJC_ASSOCIATION_RETAIN);
            DKVideoQualityLog(@"playback_prepare_selection", context.awemeID,
                @{@"source": resolved.candidate ? @"third_party" : @"native",
                  @"requested_mode": @(mode), @"reason": reason,
                  @"gear": DKQString(DKQValue(resolved.selectedGear, @"gearName")) ?: @"unknown",
                  @"requested_quality": resolved.candidate ? resolved.candidate.profile.diagnosticFields : (context.nativeCandidates.firstObject.profile.diagnosticFields ?: @{}),
                  @"player_actual": @"unknown"});
            return resolved;
        } @finally { DKVideoQualityBypassEnd(); }
    }
}

static void DKQInvalidateVideoSelection(id video) {
    if (!video) return;
    DKOriginalVideoRequest *reqToCancel = nil;
    @synchronized (video) {
        DKResolvedVideoQuality *resolved = objc_getAssociatedObject(video, &kDKResolvedSelectionKey);
        DKOriginalPlaybackContext *context = objc_getAssociatedObject(video, &kDKOriginalPlaybackContextKey);
        if (!resolved && !context) return;
        NSTimeInterval now = NSDate.date.timeIntervalSince1970;
        BOOL hasActiveOwner = context && (context.owners.allObjects.count > 0);
        BOOL recentAttempt = context && ((context.finished && (now - context.finishedAt) < 15.0) || context.request != nil);
        // 正在播放的视频被抖音周期性刷写 setBitrateModels:/setPlayURL: 时，严禁清零冷却计时引发每秒无限重拉三方 API 与百兆 AVURLAsset 重采样。
        if (context) {
            context.generation++;
            reqToCancel = context.request;
            context.request = nil;
            if (hasActiveOwner || recentAttempt) {
                context.finished = YES;
                if (context.finishedAt <= 0.0) context.finishedAt = now;
                context.retryDelay = MAX(context.retryDelay, 15.0);
            } else {
                context.approvedCandidate = nil;
                context.finished = NO;
                context.finishedAt = 0;
                context.retryDelay = 0;
            }
        }
        if (!hasActiveOwner) {
            objc_setAssociatedObject(video, &kDKResolvedSelectionKey, nil, OBJC_ASSOCIATION_RETAIN);
            DKVideoQualityLog(@"playback_native_model_updated", context.awemeID ?: resolved.awemeID,
                             @{@"reason": @"native_model_new_epoch", @"player_actual": @"unknown"});
        }
    }
    [reqToCancel cancel];
}

static AWEVideoModel *DKQVideoModelForPlayerVC(id vc) {
    DKVideoQualityBypassBegin();
    id aweme = DKQValue(vc, @"model");
    id video = DKQValue(aweme, @"video");
    DKVideoQualityBypassEnd();
    return [video isKindOfClass:NSClassFromString(@"AWEVideoModel")] ? video : nil;
}

static void DKQCancelVideoRequest(AWEVideoModel *video) {
    if (!video) return;
    if (!NSThread.isMainThread) {
        __weak AWEVideoModel *weakVideo = video;
        dispatch_async(dispatch_get_main_queue(), ^{ DKQCancelVideoRequest(weakVideo); });
        return;
    }
    DKOriginalVideoRequest *reqToCancel = nil;
    NSString *cancelledAwemeID = nil;
    @synchronized (video) {
        DKOriginalPlaybackContext *context = objc_getAssociatedObject(video, &kDKOriginalPlaybackContextKey);
        if (!context.request) return;
        context.generation++;
        reqToCancel = context.request;
        context.request = nil;
        context.finished = YES;
        context.finishedAt = NSDate.date.timeIntervalSince1970;
        context.retryDelay = 1;
        cancelledAwemeID = context.awemeID;
    }
    [reqToCancel cancel];
    DKVideoQualityLog(@"playback_consumer_cancelled", cancelledAwemeID,
                     @{@"reason": @"controller_left_or_reused", @"player_actual": @"unknown"});
}

static void DKQBindAtPrepareBoundary(id vc, id aweme) {
    DKVideoQualityBypassBegin();
    AWEVideoModel *video = DKQValue(aweme, @"video");
    DKVideoQualityBypassEnd();
    AWEVideoModel *previous = DKQVideoModelForPlayerVC(vc);
    if (previous && previous != video) {
        BOOL shouldCancelPrevious = NO;
        @synchronized (previous) {
            DKOriginalPlaybackContext *old = objc_getAssociatedObject(previous, &kDKOriginalPlaybackContextKey);
            [old.owners removeObject:vc];
            [old.consumers removeObject:vc];
            shouldCancelPrevious = (old != nil && old.consumers.allObjects.count == 0);
        }
        if (shouldCancelPrevious) DKQCancelVideoRequest(previous);
    }
    if (![video isKindOfClass:DKQAWEVideoModelClass()]) return;
    if (DKQBindPhotoKind(video, DKAwemeIsPhotoPost(aweme))) {
#if DK_ENABLE_DIAGNOSTICS
        if (previous != video) DKVideoQualityLog(@"playback_photo_native", DKVideoQualityAwemeID(aweme),
            @{@"reason": @"album_music_passthrough", @"video_prefetch": @NO});
#endif
        return;
    }
    DKQStartAwemeResolutionWithVideo(aweme, video, NO);
    @synchronized (video) {
        DKOriginalPlaybackContext *context = objc_getAssociatedObject(video, &kDKOriginalPlaybackContextKey);
        if (!context) {
            context = [DKOriginalPlaybackContext new];
            objc_setAssociatedObject(video, &kDKOriginalPlaybackContextKey, context, OBJC_ASSOCIATION_RETAIN);
        }
        DKResolvedVideoQuality *prepared = objc_getAssociatedObject(video, &kDKResolvedSelectionKey);
        BOOL unowned = context.owners.allObjects.count == 0;
        BOOL fresh = context.awemeID.length && [[DKOriginalVideoService shared] cachedCandidateForAwemeID:context.awemeID] != nil;
        // This is an explicit new player binding BEFORE %orig, not an async mid-play switch.
        // A new URLKey isolates any old native MDL preload. All following raw/model getters
        // agree on the new bundle, and an already active controller can never be changed here.
        if (previous != video && unowned && prepared &&
            ((!prepared.candidate && context.approvedCandidate && fresh && !context.rejected
                && DKVideoQualityEffectiveMode() == DKVideoQualityOriginalDirect)
             || (prepared.candidate && (!fresh || DKVideoQualityEffectiveMode() != DKVideoQualityOriginalDirect)))) {
            objc_setAssociatedObject(video, &kDKResolvedSelectionKey, nil, OBJC_ASSOCIATION_RETAIN);
            prepared = DKQResolveSelection(video, nil, DKVideoQualityEffectiveMode());
            DKVideoQualityLog(@"playback_prepare_boundary", context.awemeID,
                             @{@"source": prepared.candidate ? @"third_party" : @"native",
                               @"reason": prepared.candidate ? @"verified_before_first_player_bind" : @"native_retained_after_prepare_validation",
                               @"player_actual": @"unknown"});
        }
        [context.owners addObject:vc];
        [context.consumers addObject:vc];
    }
}

static NSString *DKQURLString(id value) {
    if ([value isKindOfClass:NSURL.class]) return [value absoluteString];
    return DKQString(value);
}

static void DKQObservePlayer(id vc, id player, NSString *event) {
    AWEVideoModel *video = DKQVideoModelForPlayerVC(vc);
    if (!video) return;
    DKResolvedVideoQuality *selected = nil;
    @synchronized (video) {
        selected = objc_getAssociatedObject(video, &kDKResolvedSelectionKey);
    }
    if (!selected) return;
    NSMutableDictionary *fields = [@{@"player_actual": @"unknown", @"selected_source": selected.candidate ? @"third_party" : @"native",
                                    @"selected_gear": DKQString(DKQValue(selected.selectedGear, @"gearName")) ?: @"unknown"} mutableCopy];
    // Read only values actually exposed by the callback's engine. Never label the selected model as actual playback.
    id engine = DKQValue(player, @"videoEngine") ?: player;
    id width = DKQValue(engine, @"videoWidth"), height = DKQValue(engine, @"videoHeight");
    id fps = DKQValue(engine, @"videoFps"), bitrate = DKQValue(engine, @"currentBitrate");
    NSString *URL = DKQURLString(DKQValue(engine, @"currentURL"));
    BOOL sourceMatched = URL.length && [[DKQValue(selected.selectedPlayAddr, @"originURLList") copy] containsObject:URL];
    fields[@"engine_source_matches_selection"] = @(sourceMatched);
    if ([width respondsToSelector:@selector(doubleValue)] && [height respondsToSelector:@selector(doubleValue)]
        && [width doubleValue] > 0 && [height doubleValue] > 0) {
        fields[@"engine_reported_width"] = width;
        fields[@"engine_reported_height"] = height;
        fields[@"player_actual"] = sourceMatched ? @"engine_reported" : @"engine_reported_source_unconfirmed";
    }
    if ([fps respondsToSelector:@selector(doubleValue)] && [fps doubleValue] > 0) fields[@"engine_reported_fps"] = fps;
    if ([bitrate respondsToSelector:@selector(longLongValue)] && [bitrate longLongValue] > 0) fields[@"engine_reported_bitrate"] = bitrate;
    NSMutableDictionary *snapshot = [fields mutableCopy];
    snapshot[@"observed_at"] = @(NSDate.date.timeIntervalSince1970);
    DKVideoQualityRecordPlayerObservation(selected.awemeID, snapshot);
    NSString *signature = fields.description;
    NSString *last = objc_getAssociatedObject(vc, &kDKEngineObservationKey);
    if ([last isEqualToString:signature]) return;
    objc_setAssociatedObject(vc, &kDKEngineObservationKey, signature, OBJC_ASSOCIATION_COPY_NONATOMIC);
    DKVideoQualityLog(event, selected.awemeID, fields);
}

static void DKQHandlePlaybackFailure(id vc, id player, id failedURL, id error) {
    AWEVideoModel *video = DKQVideoModelForPlayerVC(vc);
    NSString *awemeIDForLog = DKVideoQualityAwemeID(DKQValue(vc, @"model"));
    NSError *failure = [error isKindOfClass:NSError.class] ? error : nil;
    NSDictionary *failFields = @{
        @"error_code": @(failure ? failure.code : 0),
        @"error_domain": failure.domain ?: @"unknown",
        @"photo": @(video && objc_getAssociatedObject(video, &kDKPhotoVideoKey) != nil)
    };
#if DK_ENABLE_DIAGNOSTICS
    DKVideoQualityLog(@"player_failure", awemeIDForLog, failFields);
#endif
    DKDiagnosticRecordVideoEvent(@"player_failure", awemeIDForLog, failFields);
    if (!video) return;
    // 在获取 @synchronized(video) 前先读取 TTVideoEngine 当前流地址，严禁持锁跨调引擎内部锁引发 AB-BA 死锁！
    NSString *URL = DKQURLString(failedURL);
    if (!URL.length && player) {
        id engine = DKQValue(player, @"videoEngine") ?: player;
        URL = DKQURLString(DKQValue(engine, @"currentURL"));
    }
    DKOriginalVideoRequest *reqToCancel = nil;
    NSString *invalidateID = nil;
    BOOL needsNativeFallback = NO;
    @synchronized (video) {
        DKResolvedVideoQuality *selected = objc_getAssociatedObject(video, &kDKResolvedSelectionKey);
        if (!selected.candidate) return;
        // A late failure for the previous video must not change the current video's selection.
        if (!URL.length || ![selected.candidate.urls containsObject:URL]) {
            DKVideoQualityLog(@"playback_failure_unconfirmed", selected.awemeID,
                              @{@"reason": @"failed_stream_identity_unknown", @"player_actual": @"unknown"});
            return;
        }
        DKOriginalPlaybackContext *context = objc_getAssociatedObject(video, &kDKOriginalPlaybackContextKey);
        context.generation++;
        reqToCancel = context.request;
        context.request = nil;
        context.rejected = YES;
        context.approvedCandidate = nil;
        context.finished = YES;
        context.finishedAt = NSDate.date.timeIntervalSince1970;
        context.retryDelay = 10;
        invalidateID = [context.awemeID copy];
        objc_setAssociatedObject(video, &kDKResolvedSelectionKey, nil, OBJC_ASSOCIATION_RETAIN);
        needsNativeFallback = YES;
    }
    [reqToCancel cancel];
    if (invalidateID.length) {
        [[DKOriginalVideoService shared] invalidateAwemeID:invalidateID];
    }
    if (needsNativeFallback) {
        (void)DKQResolveSelection(video, nil, DKVideoQualityDouyinHighest);
        DKVideoQualityLog(@"playback_native_recovery", invalidateID,
                          @{@"reason": @"verified_stream_playback_failure", @"fallback": @YES,
                            @"recovery_owner": @"native_player", @"player_actual": @"unknown"});
        DKDiagnosticRecordVideoEvent(@"playback_native_recovery", invalidateID,
                                     @{@"reason": @"verified_stream_playback_failure", @"fallback": @YES});
    }
    // The caller then invokes %orig, letting the existing recovery path read the native bundle.
    // No restartPlayVideoWithPrepare:, seek, pause/play or new player is issued here.
}

#pragma mark - Aweme creation prefetch
%group DKOriginalAwemePrefetchHooks
%hook AWEAwemeModel
- (id)initWithDictionary:(id)raw error:(NSError **)error {
    DKVideoQualityMode mode = DKVideoQualityConfiguredMode();
    if (mode == DKVideoQualityFollowDouyin) return %orig;
    // 宿主构造期间可能先填入 video 再填入图集。等模型完整后才允许选档和预取。
    id result;
    BOOL photo = NO;
    DKVideoQualityBypassBegin();
    @try {
        result = %orig;
        photo = DKAwemeIsPhotoPost(result);
        if (photo) DKQBindPhotoKind(DKQValue(result, @"video"), YES);
    } @finally {
        DKVideoQualityBypassEnd();
    }
    if (!photo && mode == DKVideoQualityOriginalDirect) DKQStartAwemeResolutionWithVideo(result, nil, YES);
    return result;
}
%end
%end

%group DKOriginalAwemeVideoHooks
%hook AWEAwemeModel
- (AWEVideoModel *)video {
    AWEVideoModel *video = %orig;
    // 后台 MDL / TTVideoEngine 的高频读取不派发预取任务。
    if (video && NSThread.isMainThread && !DKVideoQualityIsBypassed()
        && DKVideoQualityConfiguredMode() == DKVideoQualityOriginalDirect) {
        DKQStartAwemeResolutionWithVideo(self, video, YES);
    }
    return video;
}
%end
%end

#pragma mark - One bundle for native preload and playback
%group DKVideoQualityModelHooks
%hook AWEVideoModel
- (void)setBitrateModels:(NSArray *)models { %orig; DKQInvalidateVideoSelection(self); }
- (void)setPlayURL:(id)playURL { %orig; DKQInvalidateVideoSelection(self); }
- (NSArray *)bitrateModels {
    if (DKVideoQualityIsBypassed()) return %orig;
    DKVideoQualityMode mode = DKVideoQualityEffectiveMode();
    if (mode == DKVideoQualityFollowDouyin) return %orig;
    DKVideoQualityBypassBegin(); NSArray *orig = %orig; DKVideoQualityBypassEnd();
    return DKQResolveSelection(self, orig, mode).singleGearArray ?: orig;
}
- (NSArray *)manualBitrateModels {
    if (DKVideoQualityIsBypassed()) return %orig;
    DKVideoQualityMode mode = DKVideoQualityEffectiveMode();
    if (mode == DKVideoQualityFollowDouyin) return %orig;
    DKVideoQualityBypassBegin(); NSArray *orig = %orig; DKVideoQualityBypassEnd();
    // Always resolve against the same full source list, not a manual subset.
    return DKQResolveSelection(self, nil, mode).singleGearArray ?: orig;
}
- (id)playURL {
    if (DKVideoQualityIsBypassed()) return %orig;
    DKVideoQualityMode mode = DKVideoQualityEffectiveMode();
    if (mode == DKVideoQualityFollowDouyin) return %orig;
    DKVideoQualityBypassBegin(); id orig = %orig; DKVideoQualityBypassEnd();
    return DKQResolveSelection(self, nil, mode).selectedPlayAddr ?: orig;
}
- (id)playLowBitURL {
    if (DKVideoQualityIsBypassed()) return %orig;
    DKVideoQualityMode mode = DKVideoQualityEffectiveMode();
    if (mode == DKVideoQualityFollowDouyin) return %orig;
    DKVideoQualityBypassBegin(); id orig = %orig; DKVideoQualityBypassEnd();
    return DKQResolveSelection(self, nil, mode).selectedPlayAddr ?: orig;
}
%end
%end

%group DKVideoModelRawDataHooks
%hook AWEVideoModel
- (void)setBitrateRawData:(NSArray *)rawData { %orig; DKQInvalidateVideoSelection(self); }
- (NSArray *)bitrateRawData {
    if (DKVideoQualityIsBypassed()) return %orig;
    DKVideoQualityMode mode = DKVideoQualityEffectiveMode();
    if (mode == DKVideoQualityFollowDouyin) return %orig;
    DKVideoQualityBypassBegin(); NSArray *orig = %orig; DKVideoQualityBypassEnd();
    return DKQResolveSelection(self, nil, mode).singleRawArray ?: orig;
}
%end
%end

%group DKVideoModelManualSetterHooks
%hook AWEVideoModel
- (void)setManualBitrateModels:(NSArray *)models { %orig; DKQInvalidateVideoSelection(self); }
%end
%end

%group DKVideoModelDashSetterHooks
%hook AWEVideoModel
- (void)setDashVideoModel:(id)dashVideoModel { %orig; DKQInvalidateVideoSelection(self); }
%end
%end

%group DKVideoModelDashHooks
%hook AWEVideoModel
- (id)dashVideoModel {
    if (DKVideoQualityIsBypassed()) return %orig;
    DKVideoQualityMode mode = DKVideoQualityEffectiveMode();
    if (mode == DKVideoQualityFollowDouyin) return %orig;
    DKResolvedVideoQuality *resolved = DKQResolveSelection(self, nil, mode);
    if (resolved.selectedGear) return nil;
    return %orig;
}
%end
%end

%group DKPlayerVCBitrateRawHooks
%hook AWEPlayVideoViewController
- (id)_bitrateRawDataWithVideoModel:(id)videoModel {
    id orig = %orig;
    if (DKVideoQualityIsBypassed() || DKVideoQualityEffectiveMode() == DKVideoQualityFollowDouyin) return orig;
    if (![videoModel isKindOfClass:NSClassFromString(@"AWEVideoModel")]) return orig;
    return DKQResolveSelection(videoModel, nil, DKVideoQualityEffectiveMode()).singleRawArray ?: orig;
}
%end
%end

%group DKPlayerVCSelectBSModelHooks
%hook AWEPlayVideoViewController
- (id)selectPlayVideoBSModelWithCurrentBSModel:(id)currentBSModel
                               currentGearType:(unsigned long long)currentGearType enableSR:(BOOL)enableSR {
    id orig = %orig;
    if (DKVideoQualityIsBypassed() || DKVideoQualityEffectiveMode() == DKVideoQualityFollowDouyin) return orig;
    if (DKQValue(self, @"manualBSModel")) return orig;
    DKResolvedVideoQuality *selected = DKQResolveSelection(DKQVideoModelForPlayerVC(self), nil, DKVideoQualityEffectiveMode());
    if (!selected) return orig;
    DKVideoQualityLog(@"player_requested_gear", selected.awemeID,
                     @{@"gear": DKQString(DKQValue(selected.selectedGear, @"gearName")) ?: @"unknown",
                       @"source": selected.candidate ? @"third_party" : @"native", @"player_actual": @"unknown"});
    return selected.selectedGear ?: orig;
}
%end
%end

%group DKVideoPlayerModelHooks
%hook AWEPlayVideoViewController
- (void)setModel:(id)model {
    objc_setAssociatedObject(self, &kDKEngineObservationKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
    DKQBindAtPrepareBoundary(self, model);
    %orig;
}
%end
%end

%group DKVideoPlayerVisibilityHooks
%hook AWEPlayVideoViewController
- (void)viewDidDisappear:(BOOL)animated {
    AWEVideoModel *video = DKQVideoModelForPlayerVC(self);
    %orig;
    if (video) {
        BOOL shouldCancel = NO;
        @synchronized (video) {
            DKOriginalPlaybackContext *context = objc_getAssociatedObject(video, &kDKOriginalPlaybackContextKey);
            // Keep bound owners until setModel changes or the weak VC dies. A hidden controller
            // might still own background playback, so visibility alone never authorizes a switch.
            [context.consumers removeObject:self];
            shouldCancel = (context != nil && context.consumers.allObjects.count == 0);
        }
        if (shouldCancel) DKQCancelVideoRequest(video);
    }
}
%end
%end

%group DKVideoNoNetworkEvidence
%hook AWEPlayVideoViewController
- (BOOL)shouldShowNoNetToast {
    BOOL requested = %orig;
    if (requested) {
        id model = DKQValue(self, @"model");
        DKVideoQualityLog(@"native_no_network_decision", DKVideoQualityAwemeID(model),
            @{@"photo": @(DKAwemeIsPhotoPost(model)), @"path": DKVideoQualityPathStatus()});
    }
    return requested;
}
%end
%end

%group DKVideoPlayerFailureURLHooks
%hook AWEPlayVideoViewController
- (void)player:(id)player playbackFailedForURL:(id)url error:(id)error {
    DKQHandlePlaybackFailure(self, player, url, error);
    %orig;
}
%end
%end

%group DKVideoPlayerFailureHooks
%hook AWEPlayVideoViewController
- (void)player:(id)player playbackFailedWithError:(id)error {
    DKQHandlePlaybackFailure(self, player, nil, error);
    %orig;
}
%end
%end

%group DKVideoPlayerStall3Hooks
%hook AWEPlayVideoViewController
- (void)player:(id)player didChangeStallState:(long long)state actionType:(long long)actionType reason:(unsigned long long)reason {
    %orig;
    DKQObservePlayer(self, player, @"player_engine_observation");
}
%end
%end

%group DKVideoPlayerStall1Hooks
%hook AWEPlayVideoViewController
- (void)player:(id)player didChangeStallState:(long long)state {
    %orig;
    DKQObservePlayer(self, player, @"player_engine_observation");
}
%end
%end

%group DKVideoPlayerLoopObservationHooks
%hook AWEPlayVideoViewController
- (void)playerWillLoopPlaying:(id)player {
    DKQObservePlayer(self, player, @"player_engine_loop_observation");
    %orig;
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
        AWESettingItemModel *item = DKMakeChoice(DKKeyVideoDefaultQuality, @"默认播放画质", @[@"跟随抖音", @"抖音最高档", @"原画直链"]);
        return DKSettingsNeedsRestart(DKSettingsWithInfo(item,
            @"刷新尚未预加载的新视频后生效。\n"
            @"· 抖音最高档：根据下发分辨率、帧率与码率选择最高可用完整视频。\n"
            @"· 原画直链：优先后台解析作品分享链接，实测后与原生最高档比较；只有确认不降画质才在预加载前采用。解析未及时完成时直接播放原生最高档，结果供后续加载使用，不中断当前播放。第三方地址不等于作者未转码原文件。"));
    });
    DKSettingsRegister(DKKeyVideoOriginalWifiOnly, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyVideoOriginalWifiOnly, @"原画仅 Wi-Fi",
            @"默认关闭。开启后仅在非计费 Wi-Fi 使用原画解析；个人热点、低数据模式及移动网络回退抖音原生最高档。");
    });
    DKSettingsRegister(DKKeyMediaSaveVideoCodec, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyMediaSaveVideoCodec, @"下载视频编码格式", @[@"默认", @"H264", @"H265", @"原画直链"]);
        return DKSettingsWithInfo(item,
            @"· 默认：选择原生最高可用完整视频。\n"
            @"· H264 / H265：优先选择指定编码的高清档位。\n"
            @"· 原画直链：首选新接口解析，实测画质不低于原生后采用；失败时回退原生最高档。下载后校验完整音视频，原画保存不默认有损压缩。相册不兼容时明确提示处理方式。");
    });
    Class awemeClass = NSClassFromString(@"AWEAwemeModel");
    if (DKMethodReturnTypeChar(awemeClass, @selector(initWithDictionary:error:)) == '@') { %init(DKOriginalAwemePrefetchHooks); }
    if (DKMethodReturnTypeChar(awemeClass, @selector(video)) == '@') { %init(DKOriginalAwemeVideoHooks); }
    Class videoClass = NSClassFromString(@"AWEVideoModel");
    if (videoClass) {
        %init(DKVideoQualityModelHooks);
        if (DKMethodReturnTypeChar(videoClass, @selector(bitrateRawData)) == '@') { %init(DKVideoModelRawDataHooks); }
        if (DKMethodReturnTypeChar(videoClass, @selector(dashVideoModel)) == '@') { %init(DKVideoModelDashHooks); }
        if (DKMethodReturnTypeChar(videoClass, @selector(setDashVideoModel:)) == 'v') { %init(DKVideoModelDashSetterHooks); }
        if (DKMethodReturnTypeChar(videoClass, @selector(setManualBitrateModels:)) == 'v') { %init(DKVideoModelManualSetterHooks); }
    }
    Class playerVC = NSClassFromString(@"AWEPlayVideoViewController");
    if (!playerVC) return;
#if DK_ENABLE_DIAGNOSTICS
    char noNetType = DKMethodReturnTypeChar(playerVC, @selector(shouldShowNoNetToast));
    if (noNetType == 'B' || noNetType == 'c') { %init(DKVideoNoNetworkEvidence); }
#endif
    if (DKMethodReturnTypeChar(playerVC, @selector(_bitrateRawDataWithVideoModel:)) == '@') { %init(DKPlayerVCBitrateRawHooks); }
    if (DKMethodReturnTypeChar(playerVC, @selector(selectPlayVideoBSModelWithCurrentBSModel:currentGearType:enableSR:)) == '@') { %init(DKPlayerVCSelectBSModelHooks); }
    if (DKMethodReturnTypeChar(playerVC, @selector(setModel:)) == 'v') { %init(DKVideoPlayerModelHooks); }
    if (DKMethodReturnTypeChar(playerVC, @selector(viewDidDisappear:)) == 'v') { %init(DKVideoPlayerVisibilityHooks); }
    if (DKMethodReturnTypeChar(playerVC, @selector(player:playbackFailedForURL:error:)) == 'v') { %init(DKVideoPlayerFailureURLHooks); }
    if (DKMethodReturnTypeChar(playerVC, @selector(player:playbackFailedWithError:)) == 'v') { %init(DKVideoPlayerFailureHooks); }
    if (DKMethodReturnTypeChar(playerVC, @selector(player:didChangeStallState:actionType:reason:)) == 'v') { %init(DKVideoPlayerStall3Hooks); }
    else if (DKMethodReturnTypeChar(playerVC, @selector(player:didChangeStallState:)) == 'v') { %init(DKVideoPlayerStall1Hooks); }
    if (DKMethodReturnTypeChar(playerVC, @selector(playerWillLoopPlaying:)) == 'v') { %init(DKVideoPlayerLoopObservationHooks); }
}
