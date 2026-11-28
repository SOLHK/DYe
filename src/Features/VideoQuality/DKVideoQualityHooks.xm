//
//  DKVideoQualityHooks.xm
//  默认播放画质（跟随抖音 / 抖音最高档 / 原画直链）、原画仅 Wi-Fi 与下载视频编码格式设置注册。
//
//  防卡顿核心设计：
//  1. 绝不在同一 AWEURLModel 内混拼「原画直链」与「原转码 CDN 地址」，避免 MDL 多源分片拼接导致 1~2s 处流损坏死锁；
//  2. 原画直链先经后台 4KB Range 异步 302 预解析 + MP4 头/大小校验，未就绪或慢节点/失效时 0ms 回退抖音最高档热节点 CDN；
//  3. 命中已验证原画直链时同步隔离 URLKey、清空旧 fileCs、修正 sizeByte 与 H.264 编码标识，并统一覆写 originURLList / URLList / playURLList / prefetchURL；
//  4. 监听 AWEPlayVideoViewController 报错与持续卡顿（>2.2s），自动熔断该 vid 并无缝重启回退至抖音最高档热节点继续播放。
//

#import "DouyinHeaders.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKVideoQualityLogic.h"
#import "DKVideoQualityRuntime.h"
#import <objc/message.h>
#import <objc/runtime.h>

static char kDKOriginalVidKey;
static char kDKVCStallTokenKey;
static char kDKVCRecoveredVidKey;

@interface AWEURLModel : NSObject
- (NSArray *)originURLList;
- (NSArray *)URLList;
- (NSArray *)urlList;
- (NSString *)URLKey;
- (NSString *)fileCs;
- (double)sizeByte;
@end

@interface AWEVideoBSModel : NSObject
- (NSArray *)playURLList;
- (NSString *)prefetchURL;
- (id)isH265;
- (BOOL)isBytevc1;
@end

@interface AWEVideoModel (DKVideoQuality)
- (NSArray *)bitrateModels;
- (NSArray *)manualBitrateModels;
- (id)playURL;
- (id)playLowBitURL;
- (id)h264URL;
- (void)setBitrateModels:(NSArray *)models;
- (void)setPlayURL:(id)playURL;
@end

@interface AWEPlayVideoViewController (DKVideoQualityStallRecovery)
- (void)setModel:(id)model;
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

static long long DKQInteger(id value) {
    return [value respondsToSelector:@selector(longLongValue)] ? [value longLongValue] : 0;
}

static BOOL DKQHasCleanURL(id urlModel) {
    id urls = DKQValue(urlModel, @"originURLList");
    if (![urls isKindOfClass:NSArray.class]) return NO;
    for (id entry in urls) {
        if ([entry isKindOfClass:NSString.class]
            && ((NSString *)entry).length > 0
            && ![(NSString *)entry containsString:@"watermark=1"]) {
            return YES;
        }
    }
    return NO;
}

static DKVideoGearMetric DKQMetricForGear(id model) {
    DKVideoGearMetric metric = {0, 0, -1, 0};
    if (!model) return metric;
    id playAddr = DKQValue(model, @"playAddr");
    if (!playAddr) return metric;
    metric.hasValidURL = DKQHasCleanURL(playAddr) ? 1 : 0;
    long long w = DKQInteger(DKQValue(playAddr, @"imageWidth"));
    long long h = DKQInteger(DKQValue(playAddr, @"imageHeight"));
    if (w > 0 && h > 0) {
        metric.area = w * h;
    } else {
        NSString *gearName = DKQValue(model, @"gearName");
        long long res = [gearName isKindOfClass:NSString.class]
            ? DKVideoParseGearResolution(gearName.UTF8String) : 0;
        metric.area = res * res;
    }
    metric.bitrate = DKQInteger(DKQValue(model, @"bitrate"));
    id codecVal = DKQValue(model, @"isH265");
    metric.codec = codecVal ? (int)DKQInteger(codecVal) : -1;
    return metric;
}

// 必须在调用方已进入 DKVideoQualityBypassBegin() 的上下文里执行。
static id DKQPickBestGear(NSArray *models, BOOL preferH264Only) {
    if (![models isKindOfClass:NSArray.class] || models.count == 0) return nil;
    id best = nil;
    DKVideoGearMetric bestMetric = {0, 0, -1, 0};
    for (id model in models) {
        DKVideoGearMetric current = DKQMetricForGear(model);
        if (!current.hasValidURL) continue;
        if (preferH264Only && current.codec != 0) continue;
        if (!best || DKVideoGearCompareForPlayback(current, bestMetric) < 0) {
            best = model;
            bestMetric = current;
        }
    }
    return best;
}

static long long DKQSizeBytesForURLModel(id urlModel) {
    if (!urlModel) return 0;
    long long bytes = DKQInteger(DKQValue(urlModel, @"sizeByte"));
    if (bytes <= 0) bytes = DKQInteger(DKQValue(urlModel, @"dataSize"));
    return bytes > 0 ? bytes : 0;
}

static NSString *DKQResolveVideoID(AWEVideoModel *video, id bestGear, id fallbackPlayURL) {
    id bestAddr = bestGear ? DKQValue(bestGear, @"playAddr") : nil;
    NSString *vid = DKVideoQualityExtractVideoIDFromURLModel(bestAddr);
    if (!vid.length && fallbackPlayURL) vid = DKVideoQualityExtractVideoIDFromURLModel(fallbackPlayURL);
    if (!vid.length && video) vid = DKVideoQualityExtractVideoIDFromURLModel(DKQValue(video, @"h264URL"));
    return vid;
}

static void DKQTagObjectVid(id object, NSString *vid) {
    if (!object || !vid.length) return;
    NSString *existing = objc_getAssociatedObject(object, &kDKOriginalVidKey);
    if (![existing isEqualToString:vid]) {
        objc_setAssociatedObject(object, &kDKOriginalVidKey, vid, OBJC_ASSOCIATION_COPY_NONATOMIC);
    }
}

static NSString *DKQActiveOriginalURLForObject(id object, NSString **outVid, long long *outTotalBytes) {
    if (outVid) *outVid = nil;
    if (outTotalBytes) *outTotalBytes = 0;
    if (!object || DKVideoQualityIsBypassed() || DKVideoQualityEffectiveMode() != DKVideoQualityOriginalDirect) {
        return nil;
    }
    NSString *vid = objc_getAssociatedObject(object, &kDKOriginalVidKey);
    if (!vid.length) return nil;
    NSString *resolved = DKVideoQualityCachedOriginalURL(vid, outTotalBytes);
    if (!resolved.length) return nil;
    if (outVid) *outVid = vid;
    return resolved;
}

// 在模型反序列化完成或首次读取时后台异步预解析，确保滑到下一个视频前 302 与 4KB MP4 校验已完成。
static void DKQPrewarmVideoModel(AWEVideoModel *video) {
    if (!video || DKVideoQualityIsBypassed() || DKVideoQualityEffectiveMode() != DKVideoQualityOriginalDirect) return;
    DKVideoQualityBypassBegin();
    NSArray *models = DKQValue(video, @"bitrateModels");
    id best = DKQPickBestGear(models, NO);
    id fallbackPlay = DKQValue(video, @"playURL");
    NSString *vid = DKQResolveVideoID(video, best, fallbackPlay);
    long long bestBytes = DKQSizeBytesForURLModel(best ? DKQValue(best, @"playAddr") : fallbackPlay);
    DKVideoQualityBypassEnd();
    if (vid.length) {
        (void)DKVideoQualityLookupOrProbeOriginalURL(vid, bestBytes, NULL);
    }
}

// 选择当前播放用 BSModel：
// - 抖音最高档：返回分辨率与码率最高且优先硬件解码的档位；
// - 原画直链：若后台 302 预解析已就绪，优先挂在 H.264 载体上（原生 isH265=0，杜绝编解码错配）；
//   若仍在探测中或已熔断，立刻返回抖音最高档热节点，零卡顿。
static id DKQSelectPlaybackGear(AWEVideoModel *video, NSArray *origModels, DKVideoQualityMode mode) {
    DKVideoQualityBypassBegin();
    id best = DKQPickBestGear(origModels, NO);
    id selected = best;
    if (best && mode == DKVideoQualityOriginalDirect) {
        id bestAddr = DKQValue(best, @"playAddr");
        id fallbackPlay = DKQValue(video, @"playURL");
        NSString *vid = DKQResolveVideoID(video, best, fallbackPlay);
        long long bestBytes = DKQSizeBytesForURLModel(bestAddr ?: fallbackPlay);
        NSString *readyURL = vid.length ? DKVideoQualityLookupOrProbeOriginalURL(vid, bestBytes, NULL) : nil;
        if (readyURL.length) {
            id carrier = DKQPickBestGear(origModels, YES) ?: best;
            id carrierAddr = DKQValue(carrier, @"playAddr");
            DKQTagObjectVid(carrier, vid);
            DKQTagObjectVid(carrierAddr, vid);
            selected = carrier;
        }
    }
    DKVideoQualityBypassEnd();
    return selected;
}

#pragma mark - 播放器卡顿/报错自动熔断回退

static NSString *DKQActiveOriginalVidForPlayerVC(id vc) {
    if (!vc || DKVideoQualityEffectiveMode() != DKVideoQualityOriginalDirect) return nil;
    DKVideoQualityBypassBegin();
    id aweme = DKQValue(vc, @"model");
    id video = DKQValue(aweme, @"video");
    NSArray *models = video ? DKQValue(video, @"bitrateModels") : nil;
    id best = DKQPickBestGear(models, NO);
    NSString *vid = video ? DKQResolveVideoID(video, best, DKQValue(video, @"playURL")) : nil;
    DKVideoQualityBypassEnd();
    if (!vid.length) return nil;
    return DKVideoQualityCachedOriginalURL(vid, NULL).length > 0 ? vid : nil;
}

static void DKQTriggerOriginalFallbackOnVC(id vc, NSString *vid) {
    if (!vc || !vid.length) return;
    if (!NSThread.isMainThread) {
        __weak id weakVC = vc;
        NSString *vidCopy = [vid copy];
        dispatch_async(dispatch_get_main_queue(), ^{
            DKQTriggerOriginalFallbackOnVC(weakVC, vidCopy);
        });
        return;
    }
    NSString *already = objc_getAssociatedObject(vc, &kDKVCRecoveredVidKey);
    if ([already isEqualToString:vid]) return;
    if ([DKQValue(vc, @"isPausedVideoByHand") boolValue]) return;
    NSString *currentVid = DKQActiveOriginalVidForPlayerVC(vc);
    if (![currentVid isEqualToString:vid]) return;

    objc_setAssociatedObject(vc, &kDKVCRecoveredVidKey, vid, OBJC_ASSOCIATION_COPY_NONATOMIC);
    // 立刻熔断该 vid，使后续读取全部无缝回到抖音最高档热节点 CDN，并重建播放一次。
    DKVideoQualityMarkOriginalFailed(vid);
    SEL restartSel = @selector(restartPlayVideoWithPrepare:);
    if ([vc respondsToSelector:restartSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(vc, restartSel, YES);
    }
}

static void DKQHandlePlayerStallChange(id vc, long long state) {
    if (!vc) return;
    NSUInteger nextToken = [objc_getAssociatedObject(vc, &kDKVCStallTokenKey) unsignedIntegerValue] + 1;
    objc_setAssociatedObject(vc, &kDKVCStallTokenKey, @(nextToken), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    BOOL inStall = [DKQValue(vc, @"isPlayerInStall") boolValue] || (state == 1);
    if (!inStall) return;
    NSString *vid = DKQActiveOriginalVidForPlayerVC(vc);
    if (!vid.length) return;

    // 仅在原画直链持续卡顿满 2.2 秒且未手动暂停时自动切回抖音最高档，不影响正常短缓冲。
    __weak id weakVC = vc;
    NSString *vidCopy = [vid copy];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        id strongVC = weakVC;
        if (!strongVC) return;
        NSUInteger token = [objc_getAssociatedObject(strongVC, &kDKVCStallTokenKey) unsignedIntegerValue];
        if (token != nextToken) return;
        if (![DKQValue(strongVC, @"isPlayerInStall") boolValue]) return;
        DKQTriggerOriginalFallbackOnVC(strongVC, vidCopy);
    });
}

#pragma mark - Model Hooks

%group DKVideoQualityModelHooks

%hook AWEVideoModel

- (void)setBitrateModels:(NSArray *)models {
    %orig;
    DKQPrewarmVideoModel(self);
}

- (void)setPlayURL:(id)playURL {
    %orig;
    DKQPrewarmVideoModel(self);
}

- (NSArray *)bitrateModels {
    NSArray *orig = %orig;
    if (DKVideoQualityIsBypassed() || ![orig isKindOfClass:NSArray.class] || orig.count == 0) return orig;
    DKVideoQualityMode mode = DKVideoQualityEffectiveMode();
    if (mode == DKVideoQualityFollowDouyin) return orig;

    id selected = DKQSelectPlaybackGear(self, orig, mode);
    return selected ? @[ selected ] : orig;
}

- (NSArray *)manualBitrateModels {
    NSArray *orig = %orig;
    if (DKVideoQualityIsBypassed() || ![orig isKindOfClass:NSArray.class] || orig.count == 0) return orig;
    DKVideoQualityMode mode = DKVideoQualityEffectiveMode();
    if (mode == DKVideoQualityFollowDouyin) return orig;

    id selected = DKQSelectPlaybackGear(self, orig, mode);
    return selected ? @[ selected ] : orig;
}

- (id)playURL {
    id orig = %orig;
    if (DKVideoQualityIsBypassed()) return orig;
    DKVideoQualityMode mode = DKVideoQualityEffectiveMode();
    if (mode == DKVideoQualityFollowDouyin) return orig;

    DKVideoQualityBypassBegin();
    NSArray *models = DKQValue(self, @"bitrateModels");
    id best = DKQPickBestGear(models, NO);
    id target = (best ? DKQValue(best, @"playAddr") : nil) ?: orig;
    if (target && mode == DKVideoQualityOriginalDirect) {
        NSString *vid = DKQResolveVideoID(self, best, orig);
        long long bestBytes = DKQSizeBytesForURLModel(target);
        NSString *readyURL = vid.length ? DKVideoQualityLookupOrProbeOriginalURL(vid, bestBytes, NULL) : nil;
        if (readyURL.length) {
            id h264Gear = DKQPickBestGear(models, YES);
            id carrierAddr = (h264Gear ? DKQValue(h264Gear, @"playAddr") : nil) ?: target;
            DKQTagObjectVid(carrierAddr, vid);
            target = carrierAddr;
        }
    }
    DKVideoQualityBypassEnd();
    return target ?: orig;
}

- (id)playLowBitURL {
    id orig = %orig;
    if (DKVideoQualityIsBypassed() || DKVideoQualityEffectiveMode() == DKVideoQualityFollowDouyin) return orig;
    return [self playURL] ?: orig;
}

%end

%end

#pragma mark - AWEURLModel Hooks（彻底隔离 URLList / originURLList / URLKey / fileCs / sizeByte）

%group DKVideoURLOriginHooks
%hook AWEURLModel
- (NSArray *)originURLList {
    NSString *activeURL = DKQActiveOriginalURLForObject(self, NULL, NULL);
    return activeURL.length ? @[ activeURL ] : %orig;
}
%end
%end

%group DKVideoURLUpperListHooks
%hook AWEURLModel
- (NSArray *)URLList {
    NSString *activeURL = DKQActiveOriginalURLForObject(self, NULL, NULL);
    return activeURL.length ? @[ activeURL ] : %orig;
}
%end
%end

%group DKVideoURLLowerListHooks
%hook AWEURLModel
- (NSArray *)urlList {
    NSString *activeURL = DKQActiveOriginalURLForObject(self, NULL, NULL);
    return activeURL.length ? @[ activeURL ] : %orig;
}
%end
%end

%group DKVideoURLKeyHooks
%hook AWEURLModel
- (NSString *)URLKey {
    NSString *vid = nil;
    NSString *activeURL = DKQActiveOriginalURLForObject(self, &vid, NULL);
    if (activeURL.length && vid.length) {
        return [NSString stringWithFormat:@"%@_dye_orig", vid];
    }
    return %orig;
}
%end
%end

%group DKVideoURLFileCsHooks
%hook AWEURLModel
- (NSString *)fileCs {
    if (DKQActiveOriginalURLForObject(self, NULL, NULL).length) return nil;
    return %orig;
}
%end
%end

%group DKVideoURLSizeDoubleHooks
%hook AWEURLModel
- (double)sizeByte {
    long long bytes = 0;
    if (DKQActiveOriginalURLForObject(self, NULL, &bytes).length) {
        return bytes > 0 ? (double)bytes : 0.0;
    }
    return %orig;
}
%end
%end

#pragma mark - AWEVideoBSModel Hooks（同步 playURLList / prefetchURL / 编码标记）

%group DKVideoBSPlayURLListHooks
%hook AWEVideoBSModel
- (NSArray *)playURLList {
    NSString *activeURL = DKQActiveOriginalURLForObject(self, NULL, NULL);
    return activeURL.length ? @[ activeURL ] : %orig;
}
%end
%end

%group DKVideoBSPrefetchURLHooks
%hook AWEVideoBSModel
- (NSString *)prefetchURL {
    NSString *activeURL = DKQActiveOriginalURLForObject(self, NULL, NULL);
    return activeURL.length ? activeURL : %orig;
}
%end
%end

%group DKVideoBSIsH265ObjHooks
%hook AWEVideoBSModel
- (id)isH265 {
    if (DKQActiveOriginalURLForObject(self, NULL, NULL).length) return @0;
    return %orig;
}
%end
%end

%group DKVideoBSIsH265Int64Hooks
%hook AWEVideoBSModel
- (long long)isH265 {
    if (DKQActiveOriginalURLForObject(self, NULL, NULL).length) return 0;
    return %orig;
}
%end
%end

%group DKVideoBSIsH265Int32Hooks
%hook AWEVideoBSModel
- (int)isH265 {
    if (DKQActiveOriginalURLForObject(self, NULL, NULL).length) return 0;
    return %orig;
}
%end
%end

%group DKVideoBSIsH265BoolHooks
%hook AWEVideoBSModel
- (BOOL)isH265 {
    if (DKQActiveOriginalURLForObject(self, NULL, NULL).length) return NO;
    return %orig;
}
%end
%end

%group DKVideoBSIsBytevc1Hooks
%hook AWEVideoBSModel
- (BOOL)isBytevc1 {
    if (DKQActiveOriginalURLForObject(self, NULL, NULL).length) return NO;
    return %orig;
}
%end
%end

#pragma mark - AWEPlayVideoViewController 卡顿熔断 Hook

%group DKVideoPlayerRecoveryHooks
%hook AWEPlayVideoViewController

- (void)setModel:(id)model {
    NSUInteger nextToken = [objc_getAssociatedObject(self, &kDKVCStallTokenKey) unsignedIntegerValue] + 1;
    objc_setAssociatedObject(self, &kDKVCStallTokenKey, @(nextToken), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(self, &kDKVCRecoveredVidKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
    %orig;
}

- (void)player:(id)player playbackFailedForURL:(id)url error:(id)error {
    %orig;
    NSString *vid = DKQActiveOriginalVidForPlayerVC(self);
    if (vid.length) DKQTriggerOriginalFallbackOnVC(self, vid);
}

- (void)player:(id)player playbackFailedWithError:(id)error {
    %orig;
    NSString *vid = DKQActiveOriginalVidForPlayerVC(self);
    if (vid.length) DKQTriggerOriginalFallbackOnVC(self, vid);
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
            @"重启抖音或滑动到尚未预加载的新视频后生效。原画直链流量与功耗消耗较大。\n"
            @"· 抖音最高档：自动锁定当前视频最高分辨率与码率档位（同分辨率优先硬件解码），屏蔽自适应降档。\n"
            @"· 原画直链：后台预解析并校验服务端 vid 直链，隔离缓存键防流损坏；若冷节点慢/403/持续卡顿则自动熔断回退抖音最高档。"));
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
            @"· 默认：自动选取最高分辨率与最高码率的相册可播档位（跳过 iOS 相册不可解码的 ByteVC2）。\n"
            @"· H264 / H265：按所选编码优先下载最高清档位，缺失时自动回退其他可播编码。\n"
            @"· 原画直链：优先走服务端 vid 直链下载，若 403/失效或相册不兼容则自动回退最高清可播档位。");
    });

    Class videoClass = NSClassFromString(@"AWEVideoModel");
    if (videoClass) {
        %init(DKVideoQualityModelHooks);
    }

    Class urlClass = NSClassFromString(@"AWEURLModel");
    if (urlClass) {
        if (DKMethodReturnTypeChar(urlClass, @selector(originURLList)) == '@') %init(DKVideoURLOriginHooks);
        if (DKMethodReturnTypeChar(urlClass, @selector(URLList)) == '@') %init(DKVideoURLUpperListHooks);
        if (DKMethodReturnTypeChar(urlClass, @selector(urlList)) == '@') %init(DKVideoURLLowerListHooks);
        if (DKMethodReturnTypeChar(urlClass, @selector(URLKey)) == '@') %init(DKVideoURLKeyHooks);
        if (DKMethodReturnTypeChar(urlClass, @selector(fileCs)) == '@') %init(DKVideoURLFileCsHooks);
        if (DKMethodReturnTypeChar(urlClass, @selector(sizeByte)) == 'd') %init(DKVideoURLSizeDoubleHooks);
    }

    Class bsClass = NSClassFromString(@"AWEVideoBSModel");
    if (bsClass) {
        if (DKMethodReturnTypeChar(bsClass, @selector(playURLList)) == '@') %init(DKVideoBSPlayURLListHooks);
        if (DKMethodReturnTypeChar(bsClass, @selector(prefetchURL)) == '@') %init(DKVideoBSPrefetchURLHooks);
        char h265Type = DKMethodReturnTypeChar(bsClass, @selector(isH265));
        if (h265Type == '@') %init(DKVideoBSIsH265ObjHooks);
        else if (h265Type == 'q' || h265Type == 'Q' || h265Type == 'l' || h265Type == 'L') %init(DKVideoBSIsH265Int64Hooks);
        else if (h265Type == 'i' || h265Type == 'I') %init(DKVideoBSIsH265Int32Hooks);
        else if (h265Type == 'B' || h265Type == 'c') %init(DKVideoBSIsH265BoolHooks);
        char bvc1Type = DKMethodReturnTypeChar(bsClass, @selector(isBytevc1));
        if (bvc1Type == 'B' || bvc1Type == 'c') %init(DKVideoBSIsBytevc1Hooks);
    }

    Class playerVC = NSClassFromString(@"AWEPlayVideoViewController");
    if (playerVC) {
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
