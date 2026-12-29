#import "DKDiagnosticRecorder.h"
#import "DKHDRTargets.h"
#import "DKKeys.h"
#import "DKMediaSaveRuntime.h"
#import "DKSmartClean.h"
#import "DKVideoFeedTable.h"
#import "DKVideoSwitchSpeed.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <Metal/MTLPixelFormat.h>
#import <QuartzCore/CAMetalLayer.h>
#import <objc/message.h>
#import <objc/runtime.h>

static __weak UIViewController *sPage;
static __weak id sModel;
static NSTimer *sTimer;
static unsigned sMask;
static NSHashTable<UIWindowScene *> *sObservedTraitScenes;

// 最近一次判定诊断快照（供调试探针 probe/tabbar.txt 及 hdr.json 只读输出）。
static CGFloat sLastFactor = 1.0;
static CGFloat sLastCurHeadroom = 1.0;
static CGFloat sLastPotHeadroom = 1.0;
static BOOL sLastVisible = NO;
static BOOL sLastPlayingHDR = NO;
static BOOL sLastOutputActive = NO;
static NSString *sLastHDRSource = @"无";
static NSString *sLastOutputKind = @"无";
static NSString *sLastReason = @"未初始化";

// 诊断时间线去重缓存（避免 0.30s 定时器无变化刷屏）。
static NSString *sLastTimelineSig = nil;
static CGFloat sLastTimelineHeadroom = -1.0;

static id DKObject(id owner, SEL sel) {
    if (!owner || !sel) return nil;
    return DKMediaMethod([owner class], sel, "@") ? ((id (*)(id, SEL))objc_msgSend)(owner, sel) : nil;
}

static BOOL DKFlag(id owner, SEL sel) {
    if (!owner || !sel) return NO;
    Class cls = [owner class];
    if (DKMediaMethod(cls, sel, "B")) return ((BOOL (*)(id, SEL))objc_msgSend)(owner, sel);
    if (DKMediaMethod(cls, sel, "c")) return ((signed char (*)(id, SEL))objc_msgSend)(owner, sel) != 0;
    return NO;
}

static id DKSafeValue(id obj, NSString *key) {
    if (!obj || !key.length) return nil;
    if ([obj isKindOfClass:NSDictionary.class]) return [obj objectForKey:key];
    SEL sel = NSSelectorFromString(key);
    Class cls = [obj class];
    if (DKMediaMethod(cls, sel, "@")) {
        return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
    }
    // Player and bitrate model variants only implement some of these keys.
    // Keep KVC boxing for scalars and backing ivars without throwing on every miss.
    if (!class_getInstanceMethod(cls, sel)
        && !class_getInstanceVariable(cls, key.UTF8String)
        && !class_getInstanceVariable(cls, [@"_" stringByAppendingString:key].UTF8String)) return nil;
    @try {
        return [obj valueForKey:key];
    } @catch (__unused NSException *e) {
        return nil;
    }
}

static BOOL DKOnscreen(UIView *v, UIWindow *window) {
    if (!v || !window || v.window != window || CGRectIsEmpty(v.bounds)) return NO;
    CGRect frame = [v convertRect:v.bounds toView:window];
    CGRect visible = CGRectIntersection(window.bounds, frame);
    for (UIView *p = v; p; p = p.superview) {
        if (p.hidden || p.alpha <= 0.01) return NO;
        if (p.clipsToBounds) visible = CGRectIntersection(visible, [p convertRect:p.bounds toView:window]);
    }
    return !CGRectIsEmpty(visible) && CGRectGetWidth(visible) >= 40.0 && CGRectGetHeight(visible) >= 40.0;
}

static BOOL DKSameVideo(id a, id b) {
    if (!a || !b) return NO;
    if (a == b) return YES;
    NSString *keyA = DKObject(a, @selector(itemID));
    NSString *keyB = DKObject(b, @selector(itemID));
    return [keyA isKindOfClass:NSString.class] && keyA.length && [keyA isEqual:keyB];
}

static BOOL DKIsFeedContainerVC(UIViewController *vc) {
    if (!vc) return YES;
    if ([vc isKindOfClass:UINavigationController.class] || [vc isKindOfClass:UITabBarController.class]
        || [vc isKindOfClass:UISplitViewController.class]) return YES;
    NSString *name = NSStringFromClass(vc.class);
    return [name containsString:@"TableViewController"] || [name containsString:@"CollectionViewController"]
        || [name containsString:@"FeedContainerViewController"] || [name containsString:@"FeedRootViewController"];
}

// 找到与当前互动页属于同一个 feed cell 的根容器 VC（绝不越界到整个 feed 列表）。
static UIViewController *DKCellScopeRoot(UIViewController *page) {
    UIViewController *root = page.parentViewController;
    if (!root || DKIsFeedContainerVC(root)) return page;
    for (int up = 0; up < 2; up++) {
        UIViewController *parent = root.parentViewController;
        if (!parent || DKIsFeedContainerVC(parent)) break;
        root = parent;
    }
    return root;
}

static void DKCollectVideoVCs(UIViewController *owner, UIViewController *skipPage,
                              NSMutableArray<UIViewController *> *out, NSInteger depth) {
    if (!owner || depth > 5 || out.count >= 12) return;
    if (owner != skipPage) {
        NSString *name = NSStringFromClass(owner.class);
        if ([name containsString:@"PlayVideo"] || [name containsString:@"DPlayer"]
            || [name containsString:@"VideoPlayer"] || [name containsString:@"PlayerViewController"]) {
            if (![out containsObject:owner]) [out addObject:owner];
        }
    }
    for (UIViewController *child in owner.childViewControllers) {
        if (child == skipPage || !child.viewIfLoaded.window) continue;
        DKCollectVideoVCs(child, skipPage, out, depth + 1);
    }
}

static BOOL DKValueIndicatesHDR(id val) {
    if (!val || val == NSNull.null) return NO;
    if ([val isKindOfClass:NSString.class]) {
        NSString *s = [[(NSString *)val stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
        if (!s.length || [s isEqualToString:@"0"] || [s isEqualToString:@"sdr"]
            || [s isEqualToString:@"none"] || [s isEqualToString:@"false"]
            || [s isEqualToString:@"normal"] || [s isEqualToString:@"unknown"]) {
            return NO;
        }
        if ([s containsString:@"hdr"] || [s containsString:@"hlg"] || [s containsString:@"pq"]
            || [s containsString:@"dolby"] || [s containsString:@"vivid"]
            || [s containsString:@"2084"] || [s containsString:@"std-b67"] || [s containsString:@"bt2020"]) {
            return YES;
        }
        return [s longLongValue] > 0;
    }
    if ([val isKindOfClass:NSNumber.class]) {
        return [(NSNumber *)val longLongValue] > 0;
    }
    return NO;
}

static BOOL DKGearIndicatesHDR(id gear, NSString **sourceOut, NSString *prefix) {
    if (!gear) return NO;
    id hdrType = DKSafeValue(gear, @"HDRType") ?: DKSafeValue(gear, @"hdrType") ?: DKSafeValue(gear, @"HDR_type");
    if (DKValueIndicatesHDR(hdrType)) {
        if (sourceOut) *sourceOut = [NSString stringWithFormat:@"%@.HDRType(%@)", prefix, hdrType];
        return YES;
    }
    id dyn = DKSafeValue(gear, @"dynamicRange") ?: DKSafeValue(gear, @"colorTransfer");
    if (DKValueIndicatesHDR(dyn)) {
        if (sourceOut) *sourceOut = [NSString stringWithFormat:@"%@.dynamicRange(%@)", prefix, dyn];
        return YES;
    }
    return NO;
}

// 依据抖音原生作品模型元数据核对 HDR（与 DKVideoQualityHooks 同源规则：仅 10-bit 不构成 HDR 证据）。
static BOOL DKModelIndicatesHDR(id model, NSString **sourceOut) {
    if (!model) return NO;
    if (DKFlag(model, NSSelectorFromString(@"isHDR")) || DKFlag(model, NSSelectorFromString(@"isHDRVideo"))) {
        if (sourceOut) *sourceOut = @"model.isHDR";
        return YES;
    }
    id video = DKObject(model, @selector(video));
    if (!video) return NO;
    if (DKFlag(video, NSSelectorFromString(@"isHDR")) || DKFlag(video, NSSelectorFromString(@"isHDRVideo"))) {
        if (sourceOut) *sourceOut = @"video.isHDR";
        return YES;
    }
    id hdrType = DKSafeValue(video, @"HDRType") ?: DKSafeValue(video, @"hdrType") ?: DKSafeValue(video, @"HDR_type");
    if (DKValueIndicatesHDR(hdrType)) {
        if (sourceOut) *sourceOut = [NSString stringWithFormat:@"video.HDRType(%@)", hdrType];
        return YES;
    }
    id dyn = DKSafeValue(video, @"dynamicRange") ?: DKSafeValue(video, @"colorTransfer");
    if (DKValueIndicatesHDR(dyn)) {
        if (sourceOut) *sourceOut = [NSString stringWithFormat:@"video.dynamicRange(%@)", dyn];
        return YES;
    }
    id metaObj = DKSafeValue(video, @"meta");
    if ([metaObj isKindOfClass:NSString.class] && [(NSString *)metaObj length] > 2) {
        NSString *low = [(NSString *)metaObj lowercaseString];
        if ([low containsString:@"smpte2084"] || [low containsString:@"arib-std-b67"]
            || [low containsString:@"dolby_vision"] || [low containsString:@"hdr10"]
            || [low containsString:@"\"hlg\""] || [low containsString:@"bt2020"]
            || [low containsString:@"\"hdr_type\":\"1"] || [low containsString:@"\"hdr_type\":1"]
            || [low containsString:@"\"hdr_type\":\"2"] || [low containsString:@"\"hdr_type\":2"]
            || [low containsString:@"\"hdr_type\":\"3"] || [low containsString:@"\"hdr_type\":3"]) {
            if (sourceOut) *sourceOut = @"video.meta";
            return YES;
        }
    }
    id bitRates = DKSafeValue(video, @"bitRateModels");
    if ([bitRates isKindOfClass:NSArray.class]) {
        for (id gear in (NSArray *)bitRates) {
            if (DKGearIndicatesHDR(gear, sourceOut, @"bitRate")) return YES;
        }
    }
    return NO;
}

static BOOL DKPlayerObjectIndicatesHDR(id obj, id expectedModel, NSString **sourceOut) {
    if (!obj) return NO;
    id objModel = DKObject(obj, @selector(model));
    if (objModel && expectedModel && !DKSameVideo(expectedModel, objModel)) return NO;

    static const char *const kSelectors[] = {
        "awe_isCurrentVideoHDR",
        "isCurrentVideoHDR",
        "isHDRVideo",
        "isPlayingHDR",
        "hadAdjustedWithHDR",
        "isHDR",
    };
    for (size_t i = 0; i < sizeof(kSelectors) / sizeof(kSelectors[0]); i++) {
        SEL sel = sel_registerName(kSelectors[i]);
        if (DKFlag(obj, sel)) {
            if (sourceOut) *sourceOut = [NSString stringWithFormat:@"%@.%s", NSStringFromClass([obj class]), kSelectors[i]];
            return YES;
        }
    }
    // 核查抖音 41.x AWEPlayVideoViewController.HDRVideoMode 与当前实际选中挡位 bsModel / manualBSModel
    id hdrMode = DKSafeValue(obj, @"HDRVideoMode");
    if (DKValueIndicatesHDR(hdrMode)) {
        if (sourceOut) *sourceOut = [NSString stringWithFormat:@"%@.HDRVideoMode(%@)", NSStringFromClass([obj class]), hdrMode];
        return YES;
    }
    id manualBS = DKSafeValue(obj, @"manualBSModel");
    if (DKGearIndicatesHDR(manualBS, sourceOut, @"manualBSModel")) return YES;
    id bsModel = DKSafeValue(obj, @"bsModel");
    if (DKGearIndicatesHDR(bsModel, sourceOut, @"bsModel")) return YES;
    return NO;
}

typedef struct {
    BOOL hasOutput;
    BOOL hasMetalHDR;
    __unsafe_unretained NSString *kind;
} DKHDRVideoOutputProbe;

static BOOL DKMetalPixelFormatIsHDRCapable(MTLPixelFormat fmt) {
    switch (fmt) {
        case MTLPixelFormatRGBA16Float:
        case MTLPixelFormatBGRA10_XR:
        case MTLPixelFormatBGRA10_XR_sRGB:
        case MTLPixelFormatBGR10_XR:
        case MTLPixelFormatBGR10_XR_sRGB:
        case MTLPixelFormatRGB10A2Unorm:
        case MTLPixelFormatBGR10A2Unorm:
            return YES;
        default:
            return NO;
    }
}

static BOOL DKIsHDRMetalLayer(CAMetalLayer *layer) API_AVAILABLE(ios(26.0)) {
    if (!layer || !layer.device) return NO;
    // 真机实测（TTMetalViewVP）：HDR 播放时 CAMetalLayer.preferredDynamicRange 可能维持 "standard"，
    // 必须直接核查 colorspace（PQ/HLG/ExtendedRange）与 EDRMetadata，避免误判漏检！
    CGColorSpaceRef cs = layer.colorspace;
    if (cs) {
        if (CGColorSpaceIsHDR(cs) || CGColorSpaceIsPQBased(cs) || CGColorSpaceIsHLGBased(cs)
            || CGColorSpaceUsesExtendedRange(cs)) {
            return YES;
        }
    }
    if (layer.EDRMetadata != nil) return YES;

    BOOL wantsEDR = layer.wantsExtendedDynamicRangeContent;
    if (!wantsEDR) {
        NSString *dyn = layer.preferredDynamicRange;
        if (dyn && ![dyn isEqualToString:CADynamicRangeStandard] && ![dyn isEqualToString:CADynamicRangeAutomatic]) {
            wantsEDR = YES;
        }
    }
    return wantsEDR && DKMetalPixelFormatIsHDRCapable(layer.pixelFormat);
}

static BOOL DKAVPlayerLayerIndicatesHDR(AVPlayerLayer *pl) {
    AVPlayerItem *item = pl.player.currentItem;
    if (!item) return NO;
    for (AVPlayerItemTrack *track in item.tracks) {
        AVAssetTrack *assetTrack = track.assetTrack;
        if (![assetTrack.mediaType isEqualToString:AVMediaTypeVideo]) continue;
        for (id fmtObj in assetTrack.formatDescriptions) {
            CMFormatDescriptionRef desc = (__bridge CMFormatDescriptionRef)fmtObj;
            CFTypeRef transfer = CMFormatDescriptionGetExtension(desc, kCMFormatDescriptionExtension_TransferFunction);
            if (transfer && (CFEqual(transfer, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ)
                             || CFEqual(transfer, kCVImageBufferTransferFunction_ITU_R_2100_HLG))) {
                return YES;
            }
        }
    }
    return NO;
}

static void DKInspectLayerForVideo(CALayer *layer, int depth, DKHDRVideoOutputProbe *probe) API_AVAILABLE(ios(26.0)) {
    if (!layer || depth > 2 || layer.hidden || layer.opacity <= 0.01f || CGRectIsEmpty(layer.bounds)) return;
    if ([layer isKindOfClass:AVSampleBufferDisplayLayer.class]) {
        AVSampleBufferDisplayLayer *sb = (AVSampleBufferDisplayLayer *)layer;
        AVSampleBufferVideoRenderer *renderer = sb.sampleBufferRenderer;
        BOOL usable = DKHDRSampleBufferUsable(renderer.status != AVQueuedSampleBufferRenderingStatusFailed,
                                              renderer.requiresFlushToResumeDecoding);
        if (usable) {
            probe->hasOutput = YES;
            if (!probe->kind) probe->kind = @"AVSampleBufferDisplayLayer";
        }
        return;
    }
    if ([layer isKindOfClass:CAMetalLayer.class]) {
        CAMetalLayer *ml = (CAMetalLayer *)layer;
        if (ml.device && ml.drawableSize.width > 0 && ml.drawableSize.height > 0) {
            probe->hasOutput = YES;
            if (DKIsHDRMetalLayer(ml)) {
                probe->hasMetalHDR = YES;
                probe->kind = @"CAMetalLayer(HDR)";
            } else if (!probe->kind) {
                probe->kind = @"CAMetalLayer";
            }
        }
        return;
    }
    if ([layer isKindOfClass:AVPlayerLayer.class]) {
        AVPlayerLayer *pl = (AVPlayerLayer *)layer;
        if (pl.player) {
            probe->hasOutput = YES;
            if (DKAVPlayerLayerIndicatesHDR(pl)) {
                probe->hasMetalHDR = YES;
                probe->kind = @"AVPlayerLayer(HDR)";
            } else if (!probe->kind) {
                probe->kind = @"AVPlayerLayer";
            }
        }
        return;
    }
    for (CALayer *sub in layer.sublayers) {
        DKInspectLayerForVideo(sub, depth + 1, probe);
        if (probe->hasMetalHDR) return;
    }
}

static void DKInspectViewSubtreeForVideo(UIView *view, UIView *skipView, UIWindow *window,
                                         int depth, int *visitedCount, DKHDRVideoOutputProbe *probe) API_AVAILABLE(ios(26.0)) {
    if (!view || view == skipView || depth > 10 || *visitedCount >= 96 || probe->hasMetalHDR) return;
    if (view.hidden || view.alpha <= 0.01 || CGRectIsEmpty(view.bounds)) return;
    (*visitedCount)++;

    if (DKOnscreen(view, window)) {
        // 兼容 TTSampleBufferDisplayLayerView 的 displayLayer 与 TTMetalViewVP 的 getMetalLayer。
        id displayLayer = DKObject(view, @selector(displayLayer));
        if ([displayLayer isKindOfClass:CALayer.class]) {
            DKInspectLayerForVideo((CALayer *)displayLayer, 0, probe);
        }
        if (!probe->hasMetalHDR) {
            id metalLayer = DKObject(view, NSSelectorFromString(@"getMetalLayer"));
            if ([metalLayer isKindOfClass:CALayer.class]) {
                DKInspectLayerForVideo((CALayer *)metalLayer, 0, probe);
            }
        }
        if (!probe->hasMetalHDR) {
            DKInspectLayerForVideo(view.layer, 0, probe);
        }
    }
    if (probe->hasMetalHDR) return;
    for (UIView *sub in view.subviews) {
        DKInspectViewSubtreeForVideo(sub, skipView, window, depth + 1, visitedCount, probe);
        if (probe->hasMetalHDR) return;
    }
}

static CGFloat DKCurrentExposure(UIViewController *page, BOOL confirmedOnscreen) {
    if (@available(iOS 26.0, *)) {
        UIView *view = page.viewIfLoaded;
        UIWindow *window = view.window;
        BOOL displaying = confirmedOnscreen || DKFlag(page, @selector(isDisplaying));
        BOOL preload = !confirmedOnscreen && DKFlag(page, @selector(isPreload));
        BOOL visible = window && window.windowScene.activationState == UISceneActivationStateForegroundActive
            && displaying && !preload && (confirmedOnscreen || DKOnscreen(view, window));
        sLastVisible = visible;
        sLastCurHeadroom = window.screen ? window.screen.currentEDRHeadroom : 1.0;
        sLastPotHeadroom = window.screen ? window.screen.potentialEDRHeadroom : 1.0;

        if (!visible) {
            sLastPlayingHDR = NO;
            sLastOutputActive = NO;
            sLastHDRSource = @"无";
            sLastOutputKind = @"无";
            sLastReason = !window ? @"无窗口" : (!displaying ? @"未展示" : (preload ? @"预加载" : @"不在屏"));
            return 1.0;
        }
        id pageModel = DKObject(page, @selector(model));
        if (pageModel && pageModel != sModel) sModel = pageModel;
        if (!sModel) {
            sLastReason = @"无模型";
            return 1.0;
        }
        for (UIViewController *p = page; p; p = p.parentViewController) {
            if (p.presentedViewController && !p.presentedViewController.isBeingDismissed) {
                sLastReason = @"有模态弹窗遮挡";
                return 1.0;
            }
            if ([p.parentViewController isKindOfClass:UINavigationController.class]
                && ((UINavigationController *)p.parentViewController).topViewController != p) {
                sLastReason = @"非导航栈顶";
                return 1.0;
            }
        }

        UIViewController *cellRoot = DKCellScopeRoot(page);
        NSMutableArray<UIViewController *> *videoVCs = [NSMutableArray array];
        DKCollectVideoVCs(cellRoot, page, videoVCs, 0);

        DKHDRVideoOutputProbe output = { NO, NO, nil };
        int visited = 0;
        for (UIViewController *vc in videoVCs) {
            DKInspectViewSubtreeForVideo(vc.viewIfLoaded, view, window, 0, &visited, &output);
            if (output.hasMetalHDR) break;
        }
        if (!output.hasOutput && cellRoot.viewIfLoaded && cellRoot.viewIfLoaded != view) {
            DKInspectViewSubtreeForVideo(cellRoot.viewIfLoaded, view, window, 0, &visited, &output);
        }
        if (!output.hasOutput) {
            UIView *cellView = nil;
            for (UIView *sv = view.superview; sv && sv != window; sv = sv.superview) {
                if ([sv isKindOfClass:UITableView.class] || [sv isKindOfClass:UICollectionView.class]) break;
                if ([sv isKindOfClass:UITableViewCell.class] || [sv isKindOfClass:UICollectionViewCell.class]) {
                    cellView = sv;
                    break;
                }
            }
            if (cellView && cellView != cellRoot.viewIfLoaded) {
                visited = 0;
                DKInspectViewSubtreeForVideo(cellView, view, window, 0, &visited, &output);
            }
        }

        NSString *hdrSource = nil;
        BOOL playingHDR = NO;
        if (output.hasMetalHDR) {
            playingHDR = YES;
            hdrSource = output.kind ?: @"CAMetalLayer(HDR)";
        }
        if (!playingHDR) {
            NSMutableArray *playerCandidates = [NSMutableArray arrayWithArray:videoVCs];
            NSArray<NSString *> *relKeys = @[@"videoDelegate", @"playerDelegate", @"playVideoViewController",
                                             @"playerController", @"videoController", @"videoEngine"];
            for (NSString *key in relKeys) {
                id rel = DKSafeValue(page, key);
                if (rel && ![playerCandidates containsObject:rel]) [playerCandidates addObject:rel];
                if (cellRoot && cellRoot != page) {
                    id rootRel = DKSafeValue(cellRoot, key);
                    if (rootRel && ![playerCandidates containsObject:rootRel]) [playerCandidates addObject:rootRel];
                }
            }
            for (UIViewController *vc in videoVCs) {
                for (NSString *key in @[@"playerController", @"videoController", @"videoEngine", @"player"]) {
                    id sub = DKSafeValue(vc, key);
                    if (sub && ![playerCandidates containsObject:sub]) [playerCandidates addObject:sub];
                }
            }

            for (id cand in playerCandidates) {
                if (DKPlayerObjectIndicatesHDR(cand, sModel, &hdrSource)) {
                    playingHDR = YES;
                    break;
                }
            }
        }
        if (!playingHDR && output.hasOutput) {
            if (DKModelIndicatesHDR(sModel, &hdrSource)) {
                playingHDR = YES;
            }
        }

        sLastPlayingHDR = playingHDR;
        sLastOutputActive = output.hasOutput;
        sLastHDRSource = hdrSource ?: @"SDR";
        sLastOutputKind = output.kind ?: @"无";

        CGFloat factor = (CGFloat)DKHDRAutoExposureWithPotential(
            sMask != 0, visible, playingHDR, output.hasOutput,
            sLastCurHeadroom, sLastPotHeadroom);
        if (factor > 1.0) {
            sLastReason = @"已生效";
        } else if (!playingHDR) {
            sLastReason = @"当前为SDR视频";
        } else if (!output.hasOutput) {
            sLastReason = @"未检出活跃视频渲染层";
        } else if (MAX(sLastCurHeadroom, sLastPotHeadroom) <= 1.05) {
            sLastReason = @"屏幕不支持EDR";
        } else {
            sLastReason = @"曝光系数为1";
        }
        return factor;
    }
    sLastReason = @"系统版本低于iOS26";
    return 1.0;
}

static UIWindow *DKFindActiveKeyWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *w in ws.windows) {
            if (w.isKeyWindow && w.windowLevel == UIWindowLevelNormal) return w;
        }
        for (UIWindow *w in ws.windows) {
            if (!w.hidden && w.windowLevel == UIWindowLevelNormal) return w;
        }
    }
    return nil;
}

static UIViewController *DKScanOnscreenInteractionPage(UIWindow *window) {
    if (!window) return nil;
    Class interactionCls = NSClassFromString(@"AWEPlayInteractionViewController");
    if (!interactionCls) return nil;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:window];
    for (NSUInteger index = 0; index < queue.count && index < 480; index++) {
        UIView *node = queue[index];
        if (node.hidden || node.alpha <= 0.01) continue;
        UIResponder *owner = node.nextResponder;
        if ([owner isKindOfClass:interactionCls]) {
            UIViewController *vc = (UIViewController *)owner;
            if (DKOnscreen(node, window) && DKFlag(vc, @selector(isDisplaying))
                && !DKFlag(vc, @selector(isPreload)) && DKObject(vc, @selector(model))) {
                return vc;
            }
            continue;
        }
        [queue addObjectsFromArray:node.subviews];
    }
    return nil;
}

// 必须同步校验 DKOnscreen，防止旧 sPage 滑出屏幕但 isDisplaying 仍为 YES 时死锁在「不在屏」。
static BOOL DKRecoverActivePageIfNeeded(BOOL allowWindowScan) {
    UIView *curView = sPage.viewIfLoaded;
    if (sPage && curView.window && DKFlag(sPage, @selector(isDisplaying))
        && !DKFlag(sPage, @selector(isPreload)) && DKOnscreen(curView, curView.window)) {
        return YES;
    }
    UIViewController *active = DKSmartCleanActivePlaybackPage();
    UIView *actView = active.viewIfLoaded;
    if (active && actView.window && DKFlag(active, @selector(isDisplaying))
        && !DKFlag(active, @selector(isPreload)) && DKOnscreen(actView, actView.window)) {
        id model = DKObject(active, @selector(model));
        if (model) {
            sPage = active;
            sModel = model;
            return YES;
        }
    }
    // 展示、换片和落位有各自的页面回调。设置变更、回前台或丢失旧页时才需要整窗查找。
    if (!allowWindowScan && !sPage) return NO;
    UIWindow *win = DKFindActiveKeyWindow();
    UIViewController *scanned = DKScanOnscreenInteractionPage(win);
    if (scanned) {
        id model = DKObject(scanned, @selector(model));
        if (model) {
            sPage = scanned;
            sModel = model;
        }
    }
    return NO;
}

static void DKEnsureTraitObserverForWindow(UIWindow *window) {
    if (!window) return;
    if (@available(iOS 17.0, *)) {
        UIWindowScene *scene = window.windowScene;
        if (!scene) return;
        if (!sObservedTraitScenes) sObservedTraitScenes = [NSHashTable weakObjectsHashTable];
        if ([sObservedTraitScenes containsObject:scene]) return;
        [sObservedTraitScenes addObject:scene];
        [scene registerForTraitChanges:@[ UITraitUserInterfaceStyle.class ]
                           withHandler:^(__unused UIWindowScene *changed, __unused UITraitCollection *prev) {
            if (sMask) DKHDRRebind();
        }];
    }
}

static void DKRecordHDRTimelineIfChanged(void) {
    if (!DKDiagnosticRecorderIsEnabled()) return;
    NSUInteger count = DKHDRBoundTargetCount();
    NSString *sig = [NSString stringWithFormat:@"%02X|%@|%d|%d|%@|%lu|%.2f",
                     sMask, sLastReason ?: @"-", sLastPlayingHDR ? 1 : 0, sLastOutputActive ? 1 : 0,
                     sLastHDRSource ?: @"-", (unsigned long)count, (double)sLastFactor];
    BOOL headroomShifted = fabs(sLastCurHeadroom - sLastTimelineHeadroom) >= 0.15;
    if ([sig isEqualToString:sLastTimelineSig] && !headroomShifted) return;
    sLastTimelineSig = sig;
    sLastTimelineHeadroom = sLastCurHeadroom;
    DKDiagnosticRecordHDREvent(@"hdr_state_change", DKHDRDiagnosticSnapshot());
}

static void DKRefresh(BOOL allowWindowScan) {
    BOOL confirmedOnscreen = NO;
    if (sMask) {
        // Keep the last table across the gap between outgoing and incoming cells.
        // Landing and the existing playback timer both re-read the current page.
        static __weak UITableView *lastTable;
        UIView *view = sPage.viewIfLoaded;
        if (view.window) lastTable = (UITableView *)DKFeedTableForView(view);
        UITableView *table = lastTable;
        if (table.window && (table.dragging || table.decelerating || DKVideoSwitchSpeedIsAnimatingTable(table))) return;
        confirmedOnscreen = DKRecoverActivePageIfNeeded(allowWindowScan);
    }
    UIViewController *page = sPage;
    if (!page || !sMask || !page.viewIfLoaded.window || !sModel) {
        if (!sMask) {
            [sTimer invalidate];
            sTimer = nil;
            sLastReason = @"总开关或全部子项关闭";
        } else {
            sLastReason = @"等待活跃播放页";
        }
        sLastFactor = 1.0;
        sLastVisible = sLastPlayingHDR = sLastOutputActive = NO;
        sLastHDRSource = sLastOutputKind = @"无";
        DKHDRRestoreColors();
        DKRecordHDRTimelineIfChanged();
        return;
    }
    DKEnsureTraitObserverForWindow(page.viewIfLoaded.window);
    CGFloat factor = DKCurrentExposure(page, confirmedOnscreen);
    sLastFactor = factor;
    if (factor <= 1.0) DKHDRRestoreColors();
    else DKHDRUpdateColors(page, sMask, factor);
    DKRecordHDRTimelineIfChanged();
}

// 控件切换在一次布局中可能连续触发，合并同轮刷新。执行时重新取当前页面和模型。
void DKHDRRebind(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKHDRRebind(); });
        return;
    }
    static BOOL pending;
    if (pending || !sMask) return;
    pending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (sMask) DKRefresh(NO);
        pending = NO;
    });
}

static void DKEnsureLifecycleObserver(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidEnterBackgroundNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *note) {
            sLastFactor = 1.0;
            DKHDRRestoreColors();
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *note) {
            if (sMask) DKRefresh(YES);
        }];
    });
}

static void DKApplyOptions(void) {
    DKEnsureLifecycleObserver();
    DKHDRRestoreColors();
    DKRefresh(YES);
    if (sMask && !sTimer) {
        // 低频兜底状态巡检（不逐帧刷屏），及时捕获播放中 EDR headroom 爬升与弹层关闭。
        sTimer = [NSTimer timerWithTimeInterval:0.35 repeats:YES block:^(NSTimer *timer) {
            if (timer == sTimer && (sPage || DKHDRBoundTargetCount())) DKRefresh(NO);
        }];
        sTimer.tolerance = 0.05;
        [NSRunLoop.mainRunLoop addTimer:sTimer forMode:NSRunLoopCommonModes];
    }
}

void DKHDROptionsChanged(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKHDROptionsChanged(); });
        return;
    }
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    sMask = 0;
    if (@available(iOS 26.0, *)) {
        if ([prefs boolForKey:DKKeyHDRMaster]) {
            NSArray *keys = @[DKKeyHDRActions, DKKeyHDRCounts, DKKeyHDRInfo,
                              DKKeyHDRFollow, DKKeyHDRProgress, DKKeyHDRTop, DKKeyHDRDockIcons, DKKeyHDRDockText];
            for (unsigned i = 0; i < DKHDRCount; i++) {
                if ([prefs boolForKey:keys[i]]) sMask |= 1u << i;
            }
        }
    }
    DKApplyOptions();
}

void DKHDRAppear(UIViewController *page) {
    if (!page.viewIfLoaded.window || !DKFlag(page, @selector(isDisplaying)) || DKFlag(page, @selector(isPreload))) return;
    id model = DKObject(page, @selector(model));
    if (!model) return;
    if (sPage != page || sModel != model) {
        DKHDRRestoreColors();
        sLastFactor = 1.0;
        sPage = page;
        sModel = model;
    }
    // Options are installed at startup and refreshed by the settings handlers.
    // setIsDisplaying:, didDisplay and viewDidAppear can all arrive in one turn.
    DKHDRRebind();
}

void DKHDREnd(UIViewController *page) {
    if (page != sPage) return;
    sPage = nil;
    sModel = nil;
    sLastFactor = 1.0;
    sLastVisible = sLastPlayingHDR = sLastOutputActive = NO;
    sLastHDRSource = sLastOutputKind = @"无";
    sLastReason = @"等待活跃播放页";
    DKHDRRestoreColors();
    if (sMask) DKRecordHDRTimelineIfChanged();
}

NSString *DKHDRDiagnosticSummary(void) {
    BOOL master = [NSUserDefaults.standardUserDefaults boolForKey:DKKeyHDRMaster];
    return [NSString stringWithFormat:
            @"总开关=%d 启用掩码=0x%02X 绑定控件数=%lu 当前曝光=%.2f\n"
            @"  屏幕余量: current=%.2f potential=%.2f\n"
            @"  状态=%@ 可见=%d HDR内容=%d(依据:%@) 视频渲染层=%d(%@)\n"
            @"%@",
            master ? 1 : 0, sMask, (unsigned long)DKHDRBoundTargetCount(), (double)sLastFactor,
            (double)sLastCurHeadroom, (double)sLastPotHeadroom,
            sLastReason ?: @"-", sLastVisible ? 1 : 0, sLastPlayingHDR ? 1 : 0,
            sLastHDRSource ?: @"无", sLastOutputActive ? 1 : 0, sLastOutputKind ?: @"无",
            DKHDRColorDiagnosticsText()];
}

NSDictionary *DKHDRDiagnosticSnapshot(void) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    BOOL master = [prefs boolForKey:DKKeyHDRMaster];
    NSDictionary *colorDiag = DKHDRColorDiagnosticsDict();
    return @{
        @"masterEnabled": @(master),
        @"enabledMask": @(sMask),
        @"switches": @{
            @"actions": @([prefs boolForKey:DKKeyHDRActions]),
            @"counts": @([prefs boolForKey:DKKeyHDRCounts]),
            @"info": @([prefs boolForKey:DKKeyHDRInfo]),
            @"follow": @([prefs boolForKey:DKKeyHDRFollow]),
            @"progress": @([prefs boolForKey:DKKeyHDRProgress]),
            @"top": @([prefs boolForKey:DKKeyHDRTop]),
            @"dockIcons": @([prefs boolForKey:DKKeyHDRDockIcons]),
            @"dockText": @([prefs boolForKey:DKKeyHDRDockText]),
        },
        @"boundTargetCount": @(DKHDRBoundTargetCount()),
        @"currentExposure": @(sLastFactor),
        @"currentEDRHeadroom": @(sLastCurHeadroom),
        @"potentialEDRHeadroom": @(sLastPotHeadroom),
        @"visible": @(sLastVisible),
        @"playingHDR": @(sLastPlayingHDR),
        @"hdrSource": sLastHDRSource ?: @"无",
        @"outputActive": @(sLastOutputActive),
        @"outputKind": sLastOutputKind ?: @"无",
        @"reason": sLastReason ?: @"-",
        @"boundByRole": colorDiag[@"boundByRole"] ?: @{},
        @"promotedIntermediateLayers": colorDiag[@"promotedIntermediateLayers"] ?: @0,
        @"overwriteHealCount": colorDiag[@"overwriteHealCount"] ?: @0,
        @"colorSpaces": colorDiag[@"colorSpaces"] ?: @[],
        @"unsupportedControls": colorDiag[@"unsupportedControls"] ?: @{},
    };
}
