#import "DKDiagnosticRecorder.h"
#import "DKHDRTargets.h"
#import "DKKeys.h"
#import "DKMediaSaveRuntime.h"
#import "DKSmartClean.h"
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/CAMetalLayer.h>
#import <Metal/MTLPixelFormat.h>
#import <objc/message.h>

static __weak UIViewController *sPage;
static __weak id sModel;
static NSTimer *sTimer;
static unsigned sMask;

// 最近一次判定诊断快照（供调试探针 probe/tabbar.txt 只读输出）。
static CGFloat sLastFactor = 1.0;
static CGFloat sLastCurHeadroom = 1.0;
static CGFloat sLastPotHeadroom = 1.0;
static BOOL sLastVisible = NO;
static BOOL sLastPlayingHDR = NO;
static BOOL sLastOutputActive = NO;
static NSString *sLastHDRSource = @"无";
static NSString *sLastOutputKind = @"无";
static NSString *sLastReason = @"未初始化";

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
    SEL sel = NSSelectorFromString(key);
    if (DKMediaMethod([obj class], sel, "@")) {
        return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
    }
    @try {
        return [obj valueForKey:key];
    } @catch (__unused NSException *e) {
        return nil;
    }
}

static BOOL DKOnscreen(UIView *v, UIWindow *window) {
    if (!v || v.window != window || CGRectIsEmpty(v.bounds)) return NO;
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
        if (!s.length || [s isEqualToString:@"0"] || [s isEqualToString:@"sdr"] || [s isEqualToString:@"none"] || [s isEqualToString:@"false"]) {
            return NO;
        }
        if ([s containsString:@"hdr"] || [s containsString:@"hlg"] || [s containsString:@"pq"]
            || [s containsString:@"dolby"] || [s containsString:@"vivid"]) {
            return YES;
        }
        return [s longLongValue] > 0;
    }
    if ([val isKindOfClass:NSNumber.class]) {
        return [(NSNumber *)val longLongValue] > 0;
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
    id hdrType = DKSafeValue(video, @"HDRType") ?: DKSafeValue(video, @"hdrType");
    if (DKValueIndicatesHDR(hdrType)) {
        if (sourceOut) *sourceOut = [NSString stringWithFormat:@"video.HDRType(%@)", hdrType];
        return YES;
    }
    id metaObj = DKSafeValue(video, @"meta");
    if ([metaObj isKindOfClass:NSString.class] && [(NSString *)metaObj length] > 2) {
        NSString *low = [(NSString *)metaObj lowercaseString];
        if ([low containsString:@"smpte2084"] || [low containsString:@"arib-std-b67"]
            || [low containsString:@"dolby_vision"] || [low containsString:@"hdr10"]
            || [low containsString:@"\"hdr_type\":\"1"] || [low containsString:@"\"hdr_type\":1"]
            || [low containsString:@"\"hdr_type\":\"2"] || [low containsString:@"\"hdr_type\":2"]) {
            if (sourceOut) *sourceOut = @"video.meta";
            return YES;
        }
    }
    id bitRates = DKSafeValue(video, @"bitRateModels");
    if ([bitRates isKindOfClass:NSArray.class]) {
        for (id gear in (NSArray *)bitRates) {
            id gHdr = DKSafeValue(gear, @"HDRType") ?: DKSafeValue(gear, @"hdrType");
            if (DKValueIndicatesHDR(gHdr)) {
                if (sourceOut) *sourceOut = [NSString stringWithFormat:@"bitRate.HDRType(%@)", gHdr];
                return YES;
            }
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
        "isHDR",
    };
    for (size_t i = 0; i < sizeof(kSelectors) / sizeof(kSelectors[0]); i++) {
        SEL sel = sel_registerName(kSelectors[i]);
        if (DKFlag(obj, sel)) {
            if (sourceOut) *sourceOut = [NSString stringWithFormat:@"%@.%s", NSStringFromClass([obj class]), kSelectors[i]];
            return YES;
        }
    }
    return NO;
}

typedef struct {
    BOOL hasOutput;
    BOOL hasMetalHDR;
    __unsafe_unretained NSString *kind;
} DKHDRVideoOutputProbe;

static BOOL DKIsHDRMetalLayer(CAMetalLayer *layer) API_AVAILABLE(ios(26.0)) {
    if (!layer || !layer.device) return NO;
    BOOL wantsEDR = layer.wantsExtendedDynamicRangeContent;
    if (!wantsEDR) {
        NSString *dyn = layer.preferredDynamicRange;
        if (dyn && ![dyn isEqualToString:CADynamicRangeStandard] && ![dyn isEqualToString:CADynamicRangeAutomatic]) {
            wantsEDR = YES;
        }
    }
    if (!wantsEDR) return NO;
    CGColorSpaceRef cs = layer.colorspace;
    if (cs) {
        if (CGColorSpaceIsHDR(cs) || CGColorSpaceIsPQBased(cs) || CGColorSpaceIsHLGBased(cs)
            || CGColorSpaceUsesExtendedRange(cs)) {
            return YES;
        }
    }
    if (layer.EDRMetadata != nil) return YES;
    switch (layer.pixelFormat) {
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
            if (!probe->kind) probe->kind = @"AVPlayerLayer";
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
        // 兼容 TTSampleBufferDisplayLayerView 的 displayLayer 属性与直接图层挂载。
        id displayLayer = DKObject(view, @selector(displayLayer));
        if ([displayLayer isKindOfClass:CALayer.class]) {
            DKInspectLayerForVideo((CALayer *)displayLayer, 0, probe);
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

static CGFloat DKCurrentExposure(UIViewController *page) {
    if (@available(iOS 26.0, *)) {
        UIView *view = page.viewIfLoaded;
        UIWindow *window = view.window;
        BOOL displaying = DKFlag(page, @selector(isDisplaying));
        BOOL preload = DKFlag(page, @selector(isPreload));
        BOOL visible = window && window.windowScene.activationState == UISceneActivationStateForegroundActive
            && DKOnscreen(view, window) && displaying && !preload;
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

        // 同步收集互动页/cell 关联的播放器委托与子控制器对象。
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

        // 扫描本 cell 内的活跃视频输出图层（跳过互动 HUD 子树）。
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
            // 兜底：若播放器直接挂在同 cell 的视图层而非兄弟 VC 下，限定在本 UITableViewCell/UICollectionViewCell 内查找。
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
            hdrSource = @"CAMetalLayer(HDR)";
        }
        if (!playingHDR) {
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

static void DKRecoverActivePageIfNeeded(void) {
    if (sPage && sPage.viewIfLoaded.window && DKFlag(sPage, @selector(isDisplaying))) return;
    UIViewController *active = DKSmartCleanActivePlaybackPage();
    if (active && active.viewIfLoaded.window && DKFlag(active, @selector(isDisplaying))
        && !DKFlag(active, @selector(isPreload))) {
        id model = DKObject(active, @selector(model));
        if (model) {
            sPage = active;
            sModel = model;
        }
    }
}

static void DKRefresh(void) {
    if (sMask != 0) DKRecoverActivePageIfNeeded();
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
        DKHDRRestoreColors();
        return;
    }
    CGFloat factor = DKCurrentExposure(page);
    sLastFactor = factor;
    if (factor <= 1.0) DKHDRRestoreColors();
    else DKHDRUpdateColors(page, sMask, factor);
    DKDiagnosticRecordHDREvent(@"hdr_refresh", DKHDRDiagnosticSnapshot());
}

// 控件切换在一次布局中可能连续触发，合并同轮刷新。执行时重新取当前页面和模型。
void DKHDRRebind(void) {
    static BOOL pending;
    if (pending || !sMask) return;
    pending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        pending = NO;
        if (sMask) DKRefresh();
    });
}

static void DKEnsureLifecycleObserver(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *note) {
            if (sMask) DKRefresh();
        }];
    });
}

static void DKApplyOptions(void) {
    DKEnsureLifecycleObserver();
    DKHDRRestoreColors();
    if (sMask) DKRecoverActivePageIfNeeded();
    DKRefresh();
    if (sMask && !sTimer) {
        // 无逐帧采样。播放中降级、弹层关闭与屏幕余量变化没有统一通知，低频重读当前对象。
        sTimer = [NSTimer timerWithTimeInterval:0.30 repeats:YES block:^(NSTimer *timer) {
            if (timer == sTimer) DKRefresh();
        }];
        sTimer.tolerance = 0.04;
        [NSRunLoop.mainRunLoop addTimer:sTimer forMode:NSRunLoopCommonModes];
    } else if (!sMask && sTimer) {
        [sTimer invalidate];
        sTimer = nil;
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
            NSArray *keys = @[DKKeyHDRActions, DKKeyHDRCounts, DKKeyHDRInfo, DKKeyHDRFollow, DKKeyHDRProgress, DKKeyHDRTop];
            for (unsigned i = 0; i < DKHDRCount; i++) if ([prefs boolForKey:keys[i]]) sMask |= 1u << i;
        }
    }
    DKApplyOptions();
}

void DKHDRAppear(UIViewController *page) {
    if (!page.viewIfLoaded.window || !DKFlag(page, @selector(isDisplaying)) || DKFlag(page, @selector(isPreload))) return;
    id model = DKObject(page, @selector(model));
    if (!model) return;
    if (sPage == page && sModel == model && (sTimer || !sMask)) {
        if (sMask) DKHDRRebind();
        return;
    }
    sPage = page;
    sModel = model;
    DKHDROptionsChanged();
}

void DKHDREnd(UIViewController *page) {
    if (page != sPage) return;
    sPage = nil;
    sModel = nil;
    sLastFactor = 1.0;
    DKHDRRestoreColors();
}

NSString *DKHDRDiagnosticSummary(void) {
    BOOL master = [NSUserDefaults.standardUserDefaults boolForKey:DKKeyHDRMaster];
    return [NSString stringWithFormat:
            @"总开关=%d 启用掩码=0x%02X 绑定控件数=%lu 当前曝光=%.2f\n"
            @"  屏幕余量: current=%.2f potential=%.2f\n"
            @"  状态=%@ 可见=%d HDR内容=%d(依据:%@) 视频渲染层=%d(%@)\n",
            master ? 1 : 0, sMask, (unsigned long)DKHDRBoundTargetCount(), (double)sLastFactor,
            (double)sLastCurHeadroom, (double)sLastPotHeadroom,
            sLastReason ?: @"-", sLastVisible ? 1 : 0, sLastPlayingHDR ? 1 : 0,
            sLastHDRSource ?: @"无", sLastOutputActive ? 1 : 0, sLastOutputKind ?: @"无"];
}

NSDictionary *DKHDRDiagnosticSnapshot(void) {
    BOOL master = [NSUserDefaults.standardUserDefaults boolForKey:DKKeyHDRMaster];
    return @{
        @"masterEnabled": @(master),
        @"enabledMask": @(sMask),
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
    };
}
