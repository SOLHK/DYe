#import "DKHDRTargets.h"
#import "DKKeys.h"
#import "DKMediaSaveRuntime.h"
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/CAMetalLayer.h>
#import <Metal/MTLPixelFormat.h>
#import <objc/message.h>

static __weak UIViewController *sPage;
static __weak id sModel;
static NSTimer *sTimer;
static unsigned sMask;

static id DKObject(id owner, SEL sel) {
    return DKMediaMethod([owner class], sel, "@") ? ((id (*)(id, SEL))objc_msgSend)(owner, sel) : nil;
}

static BOOL DKFlag(id owner, SEL sel) {
    return DKMediaMethod([owner class], sel, "B") && ((BOOL (*)(id, SEL))objc_msgSend)(owner, sel);
}

static BOOL DKOnscreen(UIView *v, UIWindow *window) {
    if (!v || v.window != window || CGRectIsEmpty(v.bounds)) return NO;
    CGRect frame = [v convertRect:v.bounds toView:window];
    CGRect visible = CGRectIntersection(window.bounds, frame);
    for (UIView *p = v; p; p = p.superview) {
        if (p.hidden || p.alpha <= 0.01) return NO;
        if (p.clipsToBounds) visible = CGRectIntersection(visible, [p convertRect:p.bounds toView:window]);
    }
    return !CGRectIsEmpty(visible) && CGRectContainsPoint(visible, CGPointMake(CGRectGetMidX(window.bounds), CGRectGetMidY(window.bounds)));
}

static BOOL DKSameVideo(id a, id b) {
    if (!a || !b) return NO;
    if (a == b) return YES;
    NSString *key = DKObject(a, @selector(itemID));
    return [key isKindOfClass:NSString.class] && key.length && [key isEqual:DKObject(b, @selector(itemID))];
}

// 41.6 的互动层与视频 VC 是同一个 feed cell 的两个分支。只从本 cell 的播放器取证。
static UIViewController *DKVideoChild(UIViewController *owner, NSInteger depth) {
    if (!owner || depth > 2) return nil;
    if ([owner isKindOfClass:NSClassFromString(@"AWEPlayVideoViewController")]) return owner;
    for (UIViewController *child in owner.childViewControllers) {
        if (!child.viewIfLoaded.window || child == sPage) continue;
        UIViewController *video = DKVideoChild(child, depth + 1);
        if (video) return video;
    }
    return nil;
}

// 41.6 的 TTSampleBufferDisplayLayerView 自身是普通 CALayer，视频由 displayLayer 子层输出。
// 这里只检查输出是否活跃，HDR 仍由同一作品的播放器确认。
static BOOL DKSampleBufferOutput(UIView *view) API_AVAILABLE(ios(26.0)) {
    AVSampleBufferDisplayLayer *layer = DKObject(view, @selector(displayLayer));
    if (![layer isKindOfClass:AVSampleBufferDisplayLayer.class] || layer.superlayer != view.layer ||
        layer.hidden || layer.opacity <= 0.01 || CGRectIsEmpty(layer.bounds)) return NO;
    AVSampleBufferVideoRenderer *renderer = layer.sampleBufferRenderer;
    return DKHDRSampleBufferActive(layer.readyForDisplay, renderer.status == AVQueuedSampleBufferRenderingStatusRendering,
                                   renderer.requiresFlushToResumeDecoding);
}

static BOOL DKVideoOutput(UIViewController *video, UIWindow *window) API_AVAILABLE(ios(26.0)) {
    for (UIView *player in video.viewIfLoaded.subviews) {
        if (![player isKindOfClass:NSClassFromString(@"TTPlayerView")] || !DKOnscreen(player, window)) continue;
        for (UIView *view in player.subviews) {
            if ([view isKindOfClass:NSClassFromString(@"TTSampleBufferDisplayLayerView")]) {
                if (DKOnscreen(view, window) && DKSampleBufferOutput(view)) return YES;
                continue;
            }
            if (![view isKindOfClass:NSClassFromString(@"TTMetalViewVP")] || !DKOnscreen(view, window)) continue;
            CAMetalLayer *layer = (CAMetalLayer *)view.layer;
            if (![layer isKindOfClass:CAMetalLayer.class] || !layer.device || !layer.wantsExtendedDynamicRangeContent ||
                layer.drawableSize.width <= 0 || layer.drawableSize.height <= 0 || !layer.colorspace) continue;
            if (DKFlag(view, @selector(renderPaused))) continue;
            switch (layer.pixelFormat) {
                case MTLPixelFormatRGBA16Float:
                case MTLPixelFormatBGRA10_XR:
                case MTLPixelFormatBGRA10_XR_sRGB:
                case MTLPixelFormatBGR10_XR:
                case MTLPixelFormatBGR10_XR_sRGB:
                case MTLPixelFormatRGB10A2Unorm:
                case MTLPixelFormatBGR10A2Unorm: break;
                default: continue;
            }
            if (CGColorSpaceIsHDR(layer.colorspace) || CGColorSpaceIsPQBased(layer.colorspace)
                || CGColorSpaceIsHLGBased(layer.colorspace)
                || (CGColorSpaceUsesExtendedRange(layer.colorspace) && layer.EDRMetadata != nil)) return YES;
        }
    }
    return NO;
}

static CGFloat DKCurrentExposure(UIViewController *page) {
    if (@available(iOS 26.0, *)) {
        UIView *view = page.viewIfLoaded;
        UIWindow *window = view.window;
        BOOL visible = window && window.windowScene.activationState == UISceneActivationStateForegroundActive
            && DKOnscreen(view, window) && DKFlag(page, @selector(isDisplaying)) && !DKFlag(page, @selector(isPreload));
        if (!visible || !sModel || sModel != DKObject(page, @selector(model))) return 1;
        for (UIViewController *p = page; p; p = p.parentViewController) {
            if (p.presentedViewController && !p.presentedViewController.isBeingDismissed) return 1;
            if ([p.parentViewController isKindOfClass:UINavigationController.class]
                && ((UINavigationController *)p.parentViewController).topViewController != p) return 1;
        }
        UIViewController *video = DKVideoChild(page.parentViewController, 0);
        BOOL playingHDR = DKSameVideo(sModel, DKObject(video, @selector(model))) && DKFlag(video, @selector(isPlaying))
            && DKFlag(video, @selector(awe_isCurrentVideoHDR));
        return DKHDRAutoExposure(sMask != 0, visible, playingHDR, playingHDR && DKVideoOutput(video, window),
                                 window.screen.currentEDRHeadroom);
    }
    return 1;
}

static void DKRefresh(void) {
    UIViewController *page = sPage;
    if (!page || !sMask || !page.viewIfLoaded.window || !sModel) {
        [sTimer invalidate];
        sTimer = nil;
        DKHDRRestoreColors();
        return;
    }
    CGFloat factor = DKCurrentExposure(page);
    if (factor <= 1) DKHDRRestoreColors();
    else DKHDRUpdateColors(page, sMask, factor);
}

// 控件切换在一次布局中可能连续触发，合并同轮刷新。执行时重新取当前页面和模型。
void DKHDRRebind(void) {
    static BOOL pending;
    if (pending || !sPage || !sMask) return;
    pending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        pending = NO;
        if (sPage && sMask) DKRefresh();
    });
}

static void DKApplyOptions(void) {
    DKHDRRestoreColors();
    DKRefresh();
    if (sPage.viewIfLoaded.window && sModel && sMask && !sTimer) {
        // 无逐帧采样。播放中降级和屏幕余量没有统一通知，低频重读当前对象。
        sTimer = [NSTimer timerWithTimeInterval:0.30 repeats:YES block:^(NSTimer *timer) {
            if (timer == sTimer) DKRefresh();
        }];
        sTimer.tolerance = 0.04;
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
    if (sPage == page && sModel == model && (sTimer || !sMask)) return;
    sPage = page;
    sModel = model;
    DKHDROptionsChanged();
}

void DKHDREnd(UIViewController *page) {
    if (page != sPage) return;
    sPage = nil;
    sModel = nil;
    DKRefresh();
}
