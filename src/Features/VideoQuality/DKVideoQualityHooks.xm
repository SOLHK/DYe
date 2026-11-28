//
//  DKVideoQualityHooks.xm
//  默认播放画质（跟随抖音 / 抖音最高档 / 原画直链）、原画仅 Wi-Fi 与下载视频编码格式设置注册。
//  只读原模型属性并用关联对象在 AWEURLModel 上无侵入置顶原画直链，保留全部签名 CDN 镜像作为自动回退链，
//  确保 403/失效时不黑屏，并通过线程重入绕过保持媒体保存侧完整读取全部原始档位。
//

#import "DouyinHeaders.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKVideoQualityLogic.h"
#import "DKVideoQualityRuntime.h"
#import <objc/runtime.h>

static char kDKOriginalDirectURLKey;

@interface AWEURLModel : NSObject
- (NSArray *)originURLList;
- (NSArray *)urlList;
@end

@interface AWEVideoModel (DKVideoQuality)
- (NSArray *)bitrateModels;
- (NSArray *)manualBitrateModels;
- (id)playURL;
- (id)playLowBitURL;
- (id)h264URL;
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
static id DKQPickBestGear(NSArray *models) {
    if (![models isKindOfClass:NSArray.class] || models.count == 0) return nil;
    id best = nil;
    DKVideoGearMetric bestMetric = {0, 0, -1, 0};
    for (id model in models) {
        DKVideoGearMetric current = DKQMetricForGear(model);
        if (!current.hasValidURL) continue;
        if (!best || DKVideoGearCompareForPlayback(current, bestMetric) < 0) {
            best = model;
            bestMetric = current;
        }
    }
    return best;
}

static NSString *DKQResolveVideoID(AWEVideoModel *video, id bestGear, id fallbackPlayURL) {
    id bestAddr = bestGear ? DKQValue(bestGear, @"playAddr") : nil;
    NSString *vid = DKVideoQualityExtractVideoIDFromURLModel(bestAddr);
    if (!vid.length && fallbackPlayURL) vid = DKVideoQualityExtractVideoIDFromURLModel(fallbackPlayURL);
    if (!vid.length && video) vid = DKVideoQualityExtractVideoIDFromURLModel(DKQValue(video, @"h264URL"));
    return vid;
}

static void DKQTagDirectURL(id urlModel, NSString *vid) {
    if (!urlModel || !vid.length) return;
    NSString *directURL = DKVideoQualityOriginalPlayURLForVideoID(vid);
    if (!directURL.length) return;
    NSString *existing = objc_getAssociatedObject(urlModel, &kDKOriginalDirectURLKey);
    if (![existing isEqualToString:directURL]) {
        objc_setAssociatedObject(urlModel, &kDKOriginalDirectURLKey, directURL, OBJC_ASSOCIATION_COPY_NONATOMIC);
    }
}

static NSArray *DKQPrependDirectURL(id urlModel, NSArray *orig) {
    if (DKVideoQualityIsBypassed() || DKVideoQualityEffectiveMode() != DKVideoQualityOriginalDirect) return orig;
    NSString *directURL = objc_getAssociatedObject(urlModel, &kDKOriginalDirectURLKey);
    if (!directURL.length) return orig;
    if (![orig isKindOfClass:NSArray.class] || orig.count == 0) return @[ directURL ];
    if ([orig.firstObject isKindOfClass:NSString.class] && [orig.firstObject isEqualToString:directURL]) return orig;
    NSMutableArray *merged = [NSMutableArray arrayWithCapacity:orig.count + 1];
    [merged addObject:directURL];
    for (id item in orig) {
        if ([item isKindOfClass:NSString.class] && [item isEqualToString:directURL]) continue;
        [merged addObject:item];
    }
    return [merged copy];
}

%group DKVideoQualityModelHooks

%hook AWEVideoModel

- (NSArray *)bitrateModels {
    NSArray *orig = %orig;
    if (DKVideoQualityIsBypassed() || ![orig isKindOfClass:NSArray.class] || orig.count == 0) return orig;
    DKVideoQualityMode mode = DKVideoQualityEffectiveMode();
    if (mode == DKVideoQualityFollowDouyin) return orig;

    DKVideoQualityBypassBegin();
    id best = DKQPickBestGear(orig);
    if (best && mode == DKVideoQualityOriginalDirect) {
        id bestAddr = DKQValue(best, @"playAddr");
        NSString *vid = DKQResolveVideoID(self, best, DKQValue(self, @"playURL"));
        DKQTagDirectURL(bestAddr, vid);
    }
    DKVideoQualityBypassEnd();
    return best ? @[ best ] : orig;
}

- (NSArray *)manualBitrateModels {
    NSArray *orig = %orig;
    if (DKVideoQualityIsBypassed() || ![orig isKindOfClass:NSArray.class] || orig.count == 0) return orig;
    DKVideoQualityMode mode = DKVideoQualityEffectiveMode();
    if (mode == DKVideoQualityFollowDouyin) return orig;

    DKVideoQualityBypassBegin();
    id best = DKQPickBestGear(orig);
    if (best && mode == DKVideoQualityOriginalDirect) {
        id bestAddr = DKQValue(best, @"playAddr");
        NSString *vid = DKQResolveVideoID(self, best, DKQValue(self, @"playURL"));
        DKQTagDirectURL(bestAddr, vid);
    }
    DKVideoQualityBypassEnd();
    return best ? @[ best ] : orig;
}

- (id)playURL {
    id orig = %orig;
    if (DKVideoQualityIsBypassed()) return orig;
    DKVideoQualityMode mode = DKVideoQualityEffectiveMode();
    if (mode == DKVideoQualityFollowDouyin) return orig;

    DKVideoQualityBypassBegin();
    NSArray *models = DKQValue(self, @"bitrateModels");
    id best = DKQPickBestGear(models);
    id target = (best ? DKQValue(best, @"playAddr") : nil) ?: orig;
    if (target && mode == DKVideoQualityOriginalDirect) {
        NSString *vid = DKQResolveVideoID(self, best, orig);
        DKQTagDirectURL(target, vid);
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

%group DKVideoURLOriginHooks

%hook AWEURLModel

- (NSArray *)originURLList {
    return DKQPrependDirectURL(self, %orig);
}

%end

%end

%group DKVideoURLListHooks

%hook AWEURLModel

- (NSArray *)urlList {
    return DKQPrependDirectURL(self, %orig);
}

%end

%end

%ctor {
    DKVideoQualityStartNetworkMonitor();

    DKSettingsRegister(DKKeyVideoDefaultQuality, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyVideoDefaultQuality, @"默认播放画质",
                                                 @[ @"跟随抖音", @"抖音最高档", @"原画直链" ]);
        return DKSettingsNeedsRestart(DKSettingsWithInfo(item,
            @"重启抖音或滑动到尚未预加载的新视频后生效。原画直链流量与功耗消耗较大。\n"
            @"· 抖音最高档：自动锁定当前视频最高分辨率与码率档位，屏蔽低清晰度自适应降档。\n"
            @"· 原画直链：优先请求抖音服务端 vid 直链并保留签名 CDN 最高档作为自动回退（抖音入库后仍可能做服务端转码，不保证等于作者未压制源文件）。"));
    });

    DKSettingsRegister(DKKeyVideoOriginalWifiOnly, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyVideoOriginalWifiOnly, @"原画仅 Wi-Fi",
            @"开启后，默认播放画质选择「原画直链」时仅在非计费 Wi-Fi 下启用（个人热点与低数据模式视为计费网络），移动/计费网络自动回退「抖音最高档」。");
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
        if (class_getInstanceMethod(urlClass, @selector(originURLList))) {
            %init(DKVideoURLOriginHooks);
        }
        if (class_getInstanceMethod(urlClass, @selector(urlList))) {
            %init(DKVideoURLListHooks);
        }
    }
}
