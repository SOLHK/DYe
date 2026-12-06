//
//  DKInstagramDockHooks.xm
//  DYKiller / Dye
//
//  第六阶段：Instagram Reels 深色磨砂玻璃五栏底栏挂载、全真实页面路由、实时未读角标镜像，
//  以及 120Hz TikTok / SiriAI 动态收缩与左右横拉/微横拉展开联动。
//

#import "DKInstagramStyle.h"
#import "DKInstagramDockView.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKDockMotion.h"
#import "DKGlassTabBar.h"
#import "DKProgressOffset.h"
#import "DKRefreshRateCoordinator.h"
#import "DKSmartCleanChrome.h"
#import "DKTabBarBackdrop.h"
#import "DKTabBarCollapse.h"
#import "DKTabBarNativeCover.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>

static __weak AWENormalModeTabBar *gInsDouyinBar = nil;
static DKInstagramDockView *gInsDockView = nil;
static NSHashTable<UIView *> *gInsSuppressedNativeViews = nil;
static BOOL gInsDockNativeCover = NO;
static BOOL gInsBadgeSyncScheduled = NO;

// TikTok / SiriAI 120Hz 动态收缩物理状态
static DKDockMotion gInsDockMotion;
static BOOL gInsDockMotionInit = NO;
static BOOL gInsDockCompact = NO;
static BOOL gInsDockFollowing = NO;
static double gInsDockProgress = 0.0;
static double gInsDockShellY = 0.0;
static double gInsDockLastFrame = 0.0;
static CADisplayLink *gInsDockDisplayLink = nil;
static id gInsDockDisplayTarget = nil;

static BOOL DKInsDockMotionEnabled(void) {
    return DKInstagramBottomDockActive() && DKTabBarCollapseUsesFeedMotion(DKTabBarCollapseCurrentSide());
}

static BOOL DKInsDockUsesSiriai(void) {
    return DKTabBarCollapseCurrentSide() == DKTabBarCollapseSideSiriai;
}

static void DKInsDockEnsureMotionInit(void) {
    if (gInsDockMotionInit) return;
    gInsDockMotionInit = YES;
    DKDockMotionReset(&gInsDockMotion, DKInsDockUsesSiriai(), 0.0);
}

static void DKInsDockPauseDisplayLink(void) {
    BOOL wasRunning = gInsDockDisplayLink && !gInsDockDisplayLink.paused;
    if (wasRunning) gInsDockDisplayLink.paused = YES;
    gInsDockLastFrame = 0.0;
    if (wasRunning) DKRefreshRateResetUIAnimationClock();
}

static void DKInsDockApplyPose(double progress, double shellY) {
    gInsDockProgress = progress;
    gInsDockShellY = shellY;
    if (!gInsDockView) return;
    [gInsDockView applyCollapseProgress:(CGFloat)progress
                                 siriai:DKInsDockUsesSiriai()
                                 shellY:(CGFloat)shellY];
    DKProgressOffsetRefreshDock();
}

// 复用与 DKGlassTabBar 一致的宿主底栏文字明暗采样：宿主用黑字 → 浅色页面 → 浅色液态玻璃+深色图标；
// 宿主用白字 → 深色视频/暗黑页面 → 液态玻璃黑+白色图标。
static BOOL DKInsHostColorIsDarkInk(UIColor *color, UITraitCollection *traits) {
    if (!color) return NO;
    UIColor *resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if ([resolved getRed:&r green:&g blue:&b alpha:&a]) {
        if (a < 0.25) return NO;
        CGFloat lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        return lum < 0.45;
    }
    CGFloat w = 0;
    if ([resolved getWhite:&w alpha:&a]) {
        if (a < 0.25) return NO;
        return w < 0.45;
    }
    return NO;
}

static BOOL DKInsDetectHostLightPage(AWENormalModeTabBar *bar) {
    if (!bar) return NO;
    // 在 Reels / 好友 视频页一律保持深色液态玻璃黑（绝不被视频瞬态采样误切浅色）
    DKInsBottomTab curTab = DKInsCurrentActiveBottomTab();
    if (curTab == DKInsBottomTabReels) return NO;

    id buttons = nil;
    @try { buttons = [bar valueForKey:@"tabBarButtons"]; } @catch (__unused NSException *e) {}
    if (![buttons isKindOfClass:NSArray.class]) return NO;
    UITraitCollection *traits = bar.traitCollection;
    for (id btn in (NSArray *)buttons) {
        if (![btn isKindOfClass:UIView.class]) continue;
        UIView *v = (UIView *)btn;
        for (UIView *sub in v.subviews) {
            for (UIView *leaf in sub.subviews) {
                if ([leaf isKindOfClass:UILabel.class]) {
                    UILabel *lbl = (UILabel *)leaf;
                    if (lbl.text.length > 0 && lbl.textColor) {
                        return DKInsHostColorIsDarkInk(lbl.textColor, traits);
                    }
                }
            }
            if ([sub isKindOfClass:UILabel.class]) {
                UILabel *lbl = (UILabel *)sub;
                if (lbl.text.length > 0 && lbl.textColor) {
                    return DKInsHostColorIsDarkInk(lbl.textColor, traits);
                }
            }
        }
    }
    return NO;
}

@interface DKInsDockDisplayTarget : NSObject
- (void)step:(CADisplayLink *)link;
@end

@implementation DKInsDockDisplayTarget
- (void)step:(CADisplayLink *)link {
    if (link != gInsDockDisplayLink || !gInsDockView.window || !DKInsDockMotionEnabled() || gInsDockNativeCover) {
        DKInsDockPauseDisplayLink();
        return;
    }
    DKRefreshRateRecordUIAnimationTimestamp(link.timestamp,
        DKRefreshRateHardwareMaxFPS(gInsDockView.window.windowScene.screen));
    double dt = DKDockFrameDelta(&gInsDockLastFrame, link.timestamp, link.targetTimestamp);
    DKDockFrame frame = DKDockMotionStepTimed(&gInsDockMotion, dt, link.targetTimestamp);
    DKInsDockApplyPose(frame.progress, frame.shellY);
    if (frame.settled && !gInsDockFollowing) {
        DKInsDockPauseDisplayLink();
        DKProgressOffsetFlushDeferredLayout();
    }
}
@end

static void DKInsDockStartDisplayLink(void) {
    if (!gInsDockView.window || !DKInsDockMotionEnabled() || gInsDockNativeCover) return;
    if (!gInsDockDisplayLink) {
        if (!gInsDockDisplayTarget) gInsDockDisplayTarget = [DKInsDockDisplayTarget new];
        gInsDockDisplayLink = [CADisplayLink displayLinkWithTarget:gInsDockDisplayTarget selector:@selector(step:)];
        gInsDockDisplayLink.paused = YES;
        DKRefreshRateConfigureDisplayLink(gInsDockDisplayLink, DKRefreshRateClientDock,
                                          gInsDockView.window.windowScene.screen);
        [gInsDockDisplayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
    if (gInsDockDisplayLink.paused) {
        gInsDockLastFrame = 0.0;
        gInsDockDisplayLink.paused = NO;
    }
}

#pragma mark - 原生覆盖与子视图托管

static UIView *DKInsDockCustomCoverRootInBar(UIView *bar) {
    if (!bar) return nil;
    SEL sel = NSSelectorFromString(@"customCoverView");
    if (![bar respondsToSelector:sel]) return nil;
    id cover = ((id (*)(id, SEL))objc_msgSend)(bar, sel);
    if (![cover isKindOfClass:UIView.class] || cover == bar) return nil;
    UIView *v = cover;
    while (v.superview && v.superview != bar) v = v.superview;
    return (v.superview == bar) ? v : nil;
}

static void DKInsDockRestoreSuppressedNativeViews(void) {
    for (UIView *v in gInsSuppressedNativeViews.allObjects) {
        DKTabBarNativeContentSetSuppressed(v, NO, YES);
    }
    [gInsSuppressedNativeViews removeAllObjects];
}

static void DKInsDockSuppressNativeViewsInBar(AWENormalModeTabBar *bar) {
    if (!bar) return;
    if (!gInsSuppressedNativeViews) gInsSuppressedNativeViews = [NSHashTable weakObjectsHashTable];
    UIView *coverRoot = DKInsDockCustomCoverRootInBar(bar);
    UIView *glassHost = DKGlassBarHostCurrent();
    UIView *plusKey = DKGlassPlusKeyCurrent();
    for (UIView *sub in bar.subviews) {
        if (sub == gInsDockView || sub == coverRoot || sub == glassHost || sub == plusKey) continue;
        [gInsSuppressedNativeViews addObject:sub];
        DKTabBarNativeContentSetSuppressed(sub, YES, YES);
    }
    if (coverRoot) {
        DKTabBarNativeContentSetSuppressed(coverRoot, NO, YES);
        [gInsSuppressedNativeViews removeObject:coverRoot];
    }
}

static void DKInsDockSyncNativeCover(AWENormalModeTabBar *bar) {
    if (!gInsDockView || bar != gInsDouyinBar) return;
    BOOL active = DKTabBarNativeCoverApply(bar, gInsDockView, nil, NO);
    BOOL changed = (gInsDockNativeCover != active);
    gInsDockNativeCover = active;

    UIView *coverRoot = DKInsDockCustomCoverRootInBar(bar);
    if (coverRoot && gInsDockView.superview == bar) {
        NSUInteger coverIdx = [bar.subviews indexOfObjectIdenticalTo:coverRoot];
        NSUInteger dockIdx = [bar.subviews indexOfObjectIdenticalTo:gInsDockView];
        if (dockIdx != NSNotFound && coverIdx != NSNotFound && dockIdx > coverIdx) {
            [bar insertSubview:gInsDockView belowSubview:coverRoot];
        }
    } else if (gInsDockView.superview == bar && bar.subviews.lastObject != gInsDockView) {
        [bar bringSubviewToFront:gInsDockView];
    }

    if (changed && DKInsDockMotionEnabled()) {
        DKInsDockEnsureMotionInit();
        if (active) {
            gInsDockFollowing = NO;
            DKInsDockPauseDisplayLink();
            DKDockMotionReset(&gInsDockMotion, DKInsDockUsesSiriai(), gInsDockProgress);
        } else {
            DKInstagramDockSetCompact(NO, YES);
        }
    }
}

static void DKInsDockSyncBadgeNow(void) {
    if (!gInsDockView || !DKInstagramBottomDockActive()) return;
    [gInsDockView setDirectBadgeValue:DKInsDirectUnreadBadgeValue()];
}

static void DKInsDockScheduleBadgeSync(void) {
    if (gInsBadgeSyncScheduled || !gInsDockView) return;
    gInsBadgeSyncScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        gInsBadgeSyncScheduled = NO;
        DKInsDockSyncBadgeNow();
    });
}

static void DKInsDockTeardown(void) {
    DKInsDockPauseDisplayLink();
    gInsDockFollowing = NO;
    gInsDockCompact = NO;
    gInsDockProgress = 0.0;
    gInsDockShellY = 0.0;
    gInsDockNativeCover = NO;
    if (gInsDockMotionInit) {
        DKDockMotionReset(&gInsDockMotion, DKInsDockUsesSiriai(), 0.0);
    }
    if (gInsDockView) {
        [gInsDockView removeFromSuperview];
        gInsDockView = nil;
    }
    DKInsDockRestoreSuppressedNativeViews();
}

static void DKInsDockSyncBar(AWENormalModeTabBar *bar) {
    if (!bar) return;
    gInsDouyinBar = bar;

    if (!DKInstagramBottomDockActive()) {
        if (gInsDockView || gInsSuppressedNativeViews.count > 0) {
            DKInsDockTeardown();
            DKTabBarBackdropSetNeedsUpdate();
        }
        return;
    }

    if (!gInsDockView) {
        gInsDockView = [[DKInstagramDockView alloc] initWithFrame:bar.bounds];
        gInsDockView.onSelectTab = ^(DKInsBottomTab tab) {
            // 切换到非视频流标签时自动展开 Dock
            if (tab != DKInsBottomTabReels && tab != DKInsBottomTabHome && gInsDockCompact) {
                DKInstagramDockSetCompact(NO, YES);
            }
            switch (tab) {
                case DKInsBottomTabHome:    DKInsRouteToHome(); break;
                case DKInsBottomTabReels:   DKInsRouteToReels(YES); break;
                case DKInsBottomTabDirect:  DKInsRouteToDirect(); break;
                case DKInsBottomTabSearch:  DKInsRouteToSearch(); break;
                case DKInsBottomTabProfile: DKInsRouteToProfile(); break;
            }
        };
    }

    if (gInsDockView.superview != bar) {
        [bar addSubview:gInsDockView];
    }
    if (!CGRectEqualToRect(gInsDockView.frame, bar.bounds)) {
        gInsDockView.frame = bar.bounds;
    }

    DKInsDockSuppressNativeViewsInBar(bar);
    DKInsDockSyncNativeCover(bar);
    DKInsDockSyncBadgeNow();
    [gInsDockView setLightAppearance:DKInsDetectHostLightPage(bar) animated:NO];
    [gInsDockView setSelectedTab:DKInsCurrentActiveBottomTab() animated:NO];

    if (bar.window && DKTabBarCollapseCurrentSide() != DKTabBarCollapseSideOff) {
        DKTabBarCollapseAttach(bar.window);
    }

    DKInsDockEnsureMotionInit();
    BOOL wantSiriai = DKInsDockUsesSiriai();
    if (!DKInsDockMotionEnabled()) {
        if (gInsDockCompact || fabs(gInsDockProgress) > 0.001 || fabs(gInsDockShellY) > 0.05) {
            DKInsDockPauseDisplayLink();
            gInsDockFollowing = NO;
            gInsDockCompact = NO;
            DKDockMotionReset(&gInsDockMotion, wantSiriai, 0.0);
            DKInsDockApplyPose(0.0, 0.0);
        }
    } else if (gInsDockMotion.siriai != (wantSiriai ? 1 : 0)) {
        DKInsDockPauseDisplayLink();
        gInsDockFollowing = NO;
        DKDockMotionReset(&gInsDockMotion, wantSiriai, gInsDockCompact ? 1.0 : 0.0);
        DKInsDockApplyPose(gInsDockCompact ? 1.0 : 0.0, 0.0);
    }
}

#pragma mark - 对外接口实现（声明于 DKInstagramStyle.h）

void DKInstagramDockRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInstagramDockRefresh(); });
        return;
    }
    AWENormalModeTabBar *bar = gInsDouyinBar;
    if (!bar) {
        UIView *found = DKInsFindActiveDouyinTabBar();
        if ([found isKindOfClass:%c(AWENormalModeTabBar)]) bar = (AWENormalModeTabBar *)found;
    }
    if (!DKInstagramBottomDockActive()) {
        DKInsDockTeardown();
        DKTabBarBackdropSetNeedsUpdate();
        [bar setNeedsLayout];
        return;
    }
    if (bar) {
        DKInsDockSyncBar(bar);
        DKTabBarBackdropSetNeedsUpdate();
        [bar setNeedsLayout];
    }
}

void DKInstagramDockSyncSelection(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInstagramDockSyncSelection(); });
        return;
    }
    if (!gInsDockView || !DKInstagramBottomDockActive()) return;
    [gInsDockView setSelectedTab:DKInsCurrentActiveBottomTab() animated:YES];
    if (gInsDouyinBar) {
        [gInsDockView setLightAppearance:DKInsDetectHostLightPage(gInsDouyinBar) animated:YES];
    }
    DKInsDockSyncBadgeNow();
}

CGRect DKInstagramDockFeedDockFrame(UIViewController *page) {
    UIWindow *window = gInsDouyinBar.window;
    UIView *root = page.viewIfLoaded;
    if (!DKInstagramBottomDockActive() || !DKInsDockMotionEnabled() || gInsDockNativeCover
        || !window || !root || root.window != window || !gInsDockView || gInsDockView.window != window
        || gInsDockView.isHidden || gInsDockView.alpha <= 0.01) {
        return CGRectNull;
    }
    CGRect cap = [gInsDockView capsuleFrameInSelf];
    if (CGRectIsEmpty(cap)) return CGRectNull;
    return [gInsDockView convertRect:cap toView:window];
}

BOOL DKInstagramDockFeedReady(void) {
    return DKInsDockMotionEnabled()
        && gInsDockView != nil
        && gInsDockView.window != nil
        && !gInsDockView.isHidden
        && !gInsDockNativeCover;
}

BOOL DKInstagramDockIsCompact(void) {
    return gInsDockCompact;
}

CGFloat DKInstagramDockCurrentShown(void) {
    return (CGFloat)fmax(0.0, fmin(1.0, gInsDockProgress));
}

UIView *DKInstagramDockViewCurrent(void) {
    return gInsDockView;
}

BOOL DKInstagramDockBeginFeedDrag(CGPoint originInWindow, BOOL *caughtMotion) {
    if (caughtMotion) *caughtMotion = NO;
    if (!DKInstagramDockFeedReady()) return NO;
    DKInsDockEnsureMotionInit();
    BOOL active = gInsDockDisplayLink && !gInsDockDisplayLink.paused;
    if (caughtMotion) *caughtMotion = active;

    CGFloat w = MAX(1.0, CGRectGetWidth(gInsDockView.window.bounds));
    double grip01 = fmax(0.0, fmin(1.0, originInWindow.x / w));
    gInsDockFollowing = YES;
    DKDockMotionBegin(&gInsDockMotion, gInsDockProgress, gInsDockShellY, grip01);
    DKInsDockStartDisplayLink();
    return YES;
}

void DKInstagramDockUpdateFeedDragMotion(CGFloat target, CGFloat translationY, CGFloat velocityY,
                                         CGFloat windowX, NSTimeInterval timestamp) {
    if (!gInsDockFollowing || !DKInstagramDockFeedReady()) return;
    CGFloat w = MAX(1.0, CGRectGetWidth(gInsDockView.window.bounds));
    double grip01 = fmax(0.0, fmin(1.0, windowX / w));
    DKDockMotionInput(&gInsDockMotion, target, translationY, velocityY, grip01, timestamp);
    DKInsDockStartDisplayLink();
}

void DKInstagramDockEndFeedDrag(BOOL compact, CGFloat velocityY, BOOL cancelReturn) {
    if (!gInsDockFollowing) return;
    gInsDockFollowing = NO;
    gInsDockCompact = compact;
    double endpoint = compact ? 1.0 : 0.0;
    if (!DKInstagramDockFeedReady() || UIAccessibilityIsReduceMotionEnabled()) {
        DKInsDockPauseDisplayLink();
        DKDockMotionReset(&gInsDockMotion, DKInsDockUsesSiriai(), endpoint);
        DKInsDockApplyPose(endpoint, 0.0);
        return;
    }
    DKDockMotionRelease(&gInsDockMotion, endpoint, velocityY, cancelReturn ? 1 : 0);
    DKInsDockStartDisplayLink();
}

void DKInstagramDockSetCompact(BOOL compact, BOOL animated) {
    DKInsDockEnsureMotionInit();
    gInsDockFollowing = NO;
    gInsDockCompact = compact;
    double endpoint = compact ? 1.0 : 0.0;
    if (!animated || !DKInstagramDockFeedReady() || UIAccessibilityIsReduceMotionEnabled()) {
        DKInsDockPauseDisplayLink();
        DKDockMotionReset(&gInsDockMotion, DKInsDockUsesSiriai(), endpoint);
        DKInsDockApplyPose(endpoint, 0.0);
        return;
    }
    DKDockMotionRelease(&gInsDockMotion, endpoint, 0.0, 0);
    DKInsDockStartDisplayLink();
}

void DKInstagramDockReconcileIdle(BOOL hasActivePan) {
    gInsDockLastFrame = 0.0;
    if (hasActivePan || !DKInstagramBottomDockActive()) return;
    if (gInsDockFollowing) {
        DKInstagramDockEndFeedDrag(gInsDockCompact, 0.0, YES);
    }
}

#pragma mark - Hooks

%hook AWENormalModeTabBar

- (void)layoutSubviews {
    %orig;
    DKInsDockSyncBar(self);
}

- (void)didMoveToWindow {
    %orig;
    if (!self.window && self == gInsDouyinBar) {
        DKInsDockPauseDisplayLink();
        return;
    }
    DKInsDockSyncBar(self);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (DKInstagramBottomDockActive() && gInsDockView && gInsDockView.superview == self
        && !gInsDockNativeCover && !gInsDockView.isHidden) {
        if (DKSmartCleanChromeIsHidden(self)) return nil;
        CGPoint inDock = [self convertPoint:point toView:gInsDockView];
        UIView *dockHit = [gInsDockView hitTest:inDock withEvent:event];
        if (dockHit) return dockHit;
        return DKProgressOffsetDockHitTest(self, point, event);
    }
    return %orig;
}

%end

// 原生自定义覆盖层进退场时同步让位
%group DKInsDockNativeCoverHooks
%hook AWENormalModeTabBar

- (void)updateCustomCoverViewWithModel:(id)model {
    %orig;
    DKInsDockSyncNativeCover(self);
    DKTabBarNativeCoverObserveTransitions(self, ^(UIView *cur) {
        DKInsDockSyncNativeCover((AWENormalModeTabBar *)cur);
    });
}

- (void)p_showCustomCoverView:(id)model {
    %orig;
    DKInsDockSyncNativeCover(self);
    DKTabBarNativeCoverObserveTransitions(self, ^(UIView *cur) {
        DKInsDockSyncNativeCover((AWENormalModeTabBar *)cur);
    });
}

- (void)p_hideCustomCoverView {
    %orig;
    DKInsDockSyncNativeCover(self);
    DKTabBarNativeCoverObserveTransitions(self, ^(UIView *cur) {
        DKInsDockSyncNativeCover((AWENormalModeTabBar *)cur);
    });
}

- (void)setCustomCoverView:(UIView *)cover {
    %orig;
    DKInsDockSyncNativeCover(self);
}

%end
%end

// 实时同步 Direct（消息）未读角标
%hook AWENormalModeTabBarGeneralButton

- (id)p_showBadgeWithStyle:(unsigned long long)style count:(long long)count text:(id)text config:(id)config {
    id r = %orig;
    if (DKInstagramBottomDockActive()) DKInsDockScheduleBadgeSync();
    return r;
}

- (void)hideBadge {
    %orig;
    if (DKInstagramBottomDockActive()) DKInsDockScheduleBadgeSync();
}

%end

%hook AWENormalModeTabBarBadgeContainerView

- (void)layoutSubviews {
    %orig;
    if (DKInstagramBottomDockActive()) DKInsDockScheduleBadgeSync();
}

%end

// 监听底栏控制器切页，保证任何原生跳转都会实时同步灰胶囊位置与角标。
%hook AWENormalModeTabBarController

- (void)setSelectedIndex:(NSUInteger)selectedIndex {
    %orig;
    if (DKInstagramBottomDockActive()) {
        dispatch_async(dispatch_get_main_queue(), ^{
            DKInstagramDockSyncSelection();
        });
    }
}

%end

%ctor {
    %init;
    Class barClass = NSClassFromString(@"AWENormalModeTabBar");
    if (barClass
        && class_getInstanceMethod(barClass, NSSelectorFromString(@"isDisplayingCustomCoverView"))
        && class_getInstanceMethod(barClass, NSSelectorFromString(@"updateCustomCoverViewWithModel:"))
        && class_getInstanceMethod(barClass, NSSelectorFromString(@"p_showCustomCoverView:"))
        && class_getInstanceMethod(barClass, NSSelectorFromString(@"p_hideCustomCoverView"))
        && class_getInstanceMethod(barClass, NSSelectorFromString(@"setCustomCoverView:"))) {
        %init(DKInsDockNativeCoverHooks);
    }
}
