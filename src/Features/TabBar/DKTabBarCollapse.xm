//
//  DKTabBarCollapse.xm
//  功能：底栏动态收缩 —— 上下滑判定、收缩后的点击穿透与设置项。
//  系统圆键和两种视频流动效的尺寸由 DKGlassTabBar.xm 应用。
//

#import "DKTabBarCollapse.h"
#import "DKTabBarAppleNative.h"
#import "DKHDRControls.h"
#import "DKContentFilter.h"
#import "DKTabBarAppearance.h"
#import "DKFeedHorizontalWake.h"
#import "DKInstagramStyle.h"
#import "DKInstagramPlayerControls.h"
#import "DKProfileSwipeWorks.h"
#import "DKSmartCleanChrome.h"
#import "DKVideoFullscreen.h"
#import "DKTabBarPagePan.h"
#import "DKGlassTabBar.h"
#import "DKSiriaiDockMotion.h"
#import "DKTikTokSpring.h"
#import "DKGlassGuard.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DKVideoFeedTable.h"
#import "DKVideoSwitchSpeed.h"
#import "DKProgressOffset.h"
#import "DKTopBarMotionController.h"
#import "DouyinHeaders.h"
#import <objc/runtime.h>

@interface _TtC5UIKit20_UITabBarPlatterView : UIView
@end

// 系统圆键档位阈值：上滑累计到这个距离收缩，下滑累计到这个距离展开。
static const CGFloat kDKCollapseDistance = 48.0;
static BOOL gDKFirstFeedDragSeen = NO;
static char kDKFeedHasDragged;
static NSUInteger gDKColdDisabledHits;
static BOOL gDKColdScrollRecovered;

NSString *DKFeedFirstDragStats(void) {
    return [NSString stringWithFormat:@"首滑已开始=%d 冷启动未启用滚动命中=%lu 恢复滚动=%d",
        gDKFirstFeedDragSeen, (unsigned long)gDKColdDisabledHits, gDKColdScrollRecovered];
}
static const CGFloat kDKExpandDistance = 12.0;
static const CGFloat kDKFlickProjection = 0.1;

static BOOL DKCollapseSupported(void) {
    return DKGlassOSAvailable() && UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone;
}

DKTabBarCollapseSide DKTabBarCollapseCurrentSide(void) {
    if (!DKCollapseSupported()) return DKTabBarCollapseSideOff;
    NSInteger value = DKPrefInteger(DKKeyGlassTabBarCollapse);
    if (value >= DKTabBarCollapseSideLeft && value <= DKTabBarCollapseSideAppleNative) {
        return (DKTabBarCollapseSide)value;
    }
    return DKTabBarCollapseSideOff;
}

static UIView *DKCollapseActiveDockView(BOOL *isInsOut) {
    if (DKInstagramBottomDockActive()) {
        UIView *insDock = DKInstagramDockViewCurrent();
        if (insDock) {
            if (isInsOut) *isInsOut = YES;
            return insDock;
        }
    }
    if (isInsOut) *isInsOut = NO;
    return DKGlassBarHostCurrent();
}

static BOOL DKCollapseDockFeedReady(BOOL isIns) {
    return isIns ? DKInstagramDockFeedReady() : DKGlassTabBarFeedReady();
}

static BOOL DKCollapseDockIsCompact(BOOL isIns) {
    return isIns ? DKInstagramDockIsCompact() : DKGlassTabBarFeedCompact();
}

static CGFloat DKCollapseDockCurrentShown(BOOL isIns) {
    return isIns ? DKInstagramDockCurrentShown() : DKGlassTabBarCurrentFeedShown();
}

static BOOL DKCollapseDockBeginFeedDrag(BOOL isIns, CGPoint origin, BOOL *caught) {
    return isIns ? DKInstagramDockBeginFeedDrag(origin, caught)
                 : DKGlassTabBarBeginFeedDrag(origin, caught);
}

static void DKCollapseDockUpdateFeedDrag2D(BOOL isIns, CGFloat target, CGFloat translationX, CGFloat translationY,
                                           CGFloat velocityX, CGFloat velocityY, CGPoint windowPoint, NSTimeInterval timestamp) {
    if (isIns) {
        DKInstagramDockUpdateFeedDragMotion2D(target, translationX, translationY, velocityX, velocityY, windowPoint, timestamp);
    } else {
        DKGlassTabBarUpdateFeedDragMotion2D(target, translationX, translationY, velocityX, velocityY, windowPoint, timestamp);
    }
}

static void DKCollapseDockUpdateFeedDrag(BOOL isIns, CGFloat target, CGFloat translationY,
                                         CGFloat velocityY, CGFloat windowX, NSTimeInterval timestamp) {
    if (isIns) {
        DKInstagramDockUpdateFeedDragMotion(target, translationY, velocityY, windowX, timestamp);
    } else {
        DKGlassTabBarUpdateFeedDragMotion(target, translationY, velocityY, windowX, timestamp);
    }
}

static void DKCollapseDockEndFeedDrag(BOOL isIns, BOOL compact, CGFloat velocityY, BOOL cancelReturn) {
    if (isIns) {
        DKInstagramDockEndFeedDrag(compact, velocityY, cancelReturn);
    } else {
        DKGlassTabBarEndFeedDrag(compact, velocityY, cancelReturn);
    }
}

static void DKCollapseDockSetCompact(BOOL isIns, BOOL compact, BOOL animated) {
    if (isIns) {
        DKInstagramDockSetCompact(compact, animated);
    } else {
        DKGlassTabBarSetFeedCompact(compact, animated);
    }
}

static void DKCollapseDockTriggerTikTok(BOOL isIns, BOOL compact, CGFloat speedY, BOOL animated) {
    if (isIns) {
        DKInstagramDockTriggerTikTokCompact(compact, speedY, animated);
    } else {
        DKGlassTabBarTriggerTikTokCompact(compact, speedY, animated);
    }
}

static BOOL DKCollapseDockBeginTikTokDrag(BOOL isIns, CGFloat startY) {
    return isIns ? DKInstagramDockBeginTikTokDrag(startY)
                 : DKGlassTabBarBeginTikTokDrag(startY);
}

static void DKCollapseDockUpdateTikTokDrag(BOOL isIns, CGFloat dx, CGFloat y, CGFloat velocityY,
                                           CGFloat scrollDeltaY, NSTimeInterval timestamp) {
    if (isIns) {
        DKInstagramDockUpdateTikTokDrag(dx, y, velocityY, scrollDeltaY, timestamp);
    } else {
        DKGlassTabBarUpdateTikTokDrag(dx, y, velocityY, scrollDeltaY, timestamp);
    }
}

static void DKCollapseDockUpdateTikTokHorizontalWake(BOOL isIns, CGFloat expandFraction, CGFloat strokePts,
                                                     CGFloat speedPts, NSTimeInterval timestamp) {
    if (isIns) {
        DKInstagramDockUpdateTikTokHorizontalWake(expandFraction, strokePts, speedPts, timestamp);
    } else {
        DKGlassTabBarUpdateTikTokHorizontalWake(expandFraction, strokePts, speedPts, timestamp);
    }
}

static void DKCollapseDockEndTikTokDrag(BOOL isIns, CGFloat velocityY, NSInteger forcedCompact, BOOL forcedCancel) {
    if (isIns) {
        DKInstagramDockEndTikTokDrag(velocityY, forcedCompact, forcedCancel);
    } else {
        DKGlassTabBarEndTikTokDrag(velocityY, forcedCompact, forcedCancel);
    }
}

#pragma mark - 上下滑判定

static BOOL DKFeedCanTrackTable(UITableView *table, BOOL wantDock, BOOL wantTop,
                                BOOL *dockReadyOut, BOOL *dockIsInsOut, BOOL *topReadyOut, BOOL *waitingForMount) {
    *waitingForMount = NO;
    if (dockReadyOut) *dockReadyOut = NO;
    if (dockIsInsOut) *dockIsInsOut = NO;
    if (topReadyOut) *topReadyOut = NO;
    if (!table.window || !table.isScrollEnabled) return NO;
    if (!DKVideoFeedTableIsSelectedRoot(table, waitingForMount)) return NO;

    BOOL dockReady = NO;
    BOOL dockIsIns = NO;
    if (wantDock) {
        UIView *host = DKCollapseActiveDockView(&dockIsIns);
        if (host && !host.isHidden && host.window == table.window && DKCollapseDockFeedReady(dockIsIns)) {
            // 关键修复：SiriAI 收缩到短线或「收缩后隐藏短线」时会主动将 gBar(host).alpha 置为 0.0；
            // 此处仅检查宿主父容器链（AWENormalModeTabBar 及上层）是否被抖音隐藏，绝不因 host 自身 alpha=0 误判不可用，
            // 确保顶栏与底栏同时开启 SiriAI 时上下滑动与横拉始终 100% 同步收放、底栏隐藏后随时可滑出！
            BOOL visible = YES;
            for (UIView *view = host.superview; view; view = view.superview) {
                if (view.isHidden || view.alpha <= 0.01) { visible = NO; break; }
            }
            dockReady = visible;
        }
    }
    BOOL topReady = NO;
    if (wantTop) {
        UIView *top = DKTopBarMotionContainerCurrent();
        if (top && !top.isHidden && top.window == table.window && DKTopBarMotionFeedReady()) {
            BOOL visible = YES;
            for (UIView *view = top.superview; view; view = view.superview) {
                if (view.isHidden || view.alpha <= 0.01) { visible = NO; break; }
            }
            topReady = visible;
        }
    }
    if (dockReadyOut) *dockReadyOut = dockReady;
    if (dockIsInsOut) *dockIsInsOut = dockIsIns;
    if (topReadyOut) *topReadyOut = topReady;
    *waitingForMount = !(dockReady || topReady);
    return (dockReady || topReady);
}

static BOOL DKFeedHorizontalTouchIsExcluded(UIView *touchView, UIWindow *window) {
    if (!touchView || !window || window.windowLevel != UIWindowLevelNormal) return YES;
    if (DKCommentFullPanelOnScreen() || DKInsPlayerControlsOwnsView(touchView)) return YES;
    UIViewController *rootPresented = window.rootViewController.presentedViewController;
    if (rootPresented && !rootPresented.isBeingDismissed) return YES;

    // 若根 Tab 控制器正弹出 Modal 或已压入子页面（如作者主页/商品详情/设置页），严禁触发视频流横向唤醒。
    UITabBarController *tabController = DKTabBarControllerForView(touchView);
    if (tabController) {
        if (tabController.presentedViewController && !tabController.presentedViewController.isBeingDismissed) {
            return YES;
        }
        UIViewController *sel = tabController.selectedViewController;
        if ([sel isKindOfClass:UINavigationController.class]
            && ((UINavigationController *)sel).viewControllers.count > 1) {
            return YES;
        }
    }

    UIView *dockHost = DKGlassBarHostCurrent();
    UIView *insDock = DKInstagramDockViewCurrent();
    UIView *dockBar = dockHost.superview ?: insDock.superview;
    UIView *plusKey = DKGlassPlusKeyCurrent();
    UIView *topBar = DKTopBarMotionContainerCurrent() ?: DKInstagramTopBarContainerCurrent();

    static Class topBarClass, progressSliderClass, progressContainerClass, storyProgressClass;
    static Class commentContainerClass, commentInnerClass, shareContainerClass, shareVCClass, longPressClass, contentSheetClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        topBarClass = NSClassFromString(@"AWEFeedTopBarContainer");
        progressSliderClass = NSClassFromString(@"AWEFeedProgressSlider");
        progressContainerClass = NSClassFromString(@"AWEDPlayerProgressContainerView");
        storyProgressClass = NSClassFromString(@"AWEStoryProgressContainerView");
        commentContainerClass = NSClassFromString(@"AWECommentContainerViewController");
        commentInnerClass = NSClassFromString(@"AWECommentPanelContainerSwiftImpl.CommentContainerInnerViewController");
        shareContainerClass = NSClassFromString(@"AWESharePanelContainerViewController");
        shareVCClass = NSClassFromString(@"AWESharePanelViewController");
        longPressClass = NSClassFromString(@"AWEVideoLongPressPanelViewController");
        contentSheetClass = NSClassFromString(@"DUXContentSheet");
    });

    for (UIView *v = touchView; v && v != window; v = v.superview) {
        if (v == dockBar || v == insDock || v == plusKey || v == topBar) return YES;
        if ((topBarClass && [v isKindOfClass:topBarClass])
            || (progressSliderClass && [v isKindOfClass:progressSliderClass])
            || (progressContainerClass && [v isKindOfClass:progressContainerClass])
            || (storyProgressClass && [v isKindOfClass:storyProgressClass])
            || [v isKindOfClass:UIControl.class]
            || [v isKindOfClass:UISlider.class]
            || [v isKindOfClass:UISwitch.class]
            || [v isKindOfClass:UITextField.class]
            || [v isKindOfClass:UITextView.class]
            || [v isKindOfClass:UIPickerView.class]) {
            return YES;
        }
        if ([v isKindOfClass:UIScrollView.class] && CGRectGetHeight(v.bounds) < 120.0) {
            return YES;
        }
    }

    for (UIResponder *r = touchView; r; r = r.nextResponder) {
        if ((commentContainerClass && [r isKindOfClass:commentContainerClass])
            || (commentInnerClass && [r isKindOfClass:commentInnerClass])
            || (shareContainerClass && [r isKindOfClass:shareContainerClass])
            || (shareVCClass && [r isKindOfClass:shareVCClass])
            || (longPressClass && [r isKindOfClass:longPressClass])
            || (contentSheetClass && [r isKindOfClass:contentSheetClass])) {
            return YES;
        }
    }
    return NO;
}

static void DKFeedSubmitPanSample(DKFeedPanState *state, DKFeedPanDecision decision, DKTabBarCollapseSide side,
                                  BOOL dockIsIns, CGPoint translation, CGFloat velocity, UIPanGestureRecognizer *pan,
                                  UIWindow *window, UITouch *touch) {
    BOOL macro = decision.action == DKFeedPanActionUpdate;
    if (!macro && !DKFeedVerticalContact(translation.x, translation.y)
        && (fabs(translation.x) >= 0.12 || fabs(translation.y) >= 0.12)) return;
    CGFloat target = macro ? DKFeedDockTrackingTarget(state, side == DKTabBarCollapseSideSiriai) : state->anchorProgress;
    NSTimeInterval sampledAt = touch.window == window && touch.timestamp > 0 ? touch.timestamp : CACurrentMediaTime();
    CGPoint loc = [pan locationInView:window];
    CGFloat rawVelX = [pan velocityInView:window].x;
    DKCollapseDockUpdateFeedDrag2D(dockIsIns, target, translation.x * 0.16, translation.y,
                                   rawVelX * 0.16, velocity, loc, sampledAt);
}

static void DKTopFeedSubmitPanSample(DKFeedPanState *state, DKFeedPanDecision decision, DKTopBarCollapseMode mode,
                                     CGPoint translation, CGFloat velocity, UIPanGestureRecognizer *pan,
                                     UIWindow *window, UITouch *touch) {
    BOOL macro = decision.action == DKFeedPanActionUpdate;
    if (!macro && !DKFeedVerticalContact(translation.x, translation.y)
        && (fabs(translation.x) >= 0.12 || fabs(translation.y) >= 0.12)) return;
    CGFloat target = macro ? DKFeedDockTrackingTarget(state, mode == DKTopBarCollapseModeSiriai) : state->anchorProgress;
    NSTimeInterval sampledAt = touch.window == window && touch.timestamp > 0 ? touch.timestamp : CACurrentMediaTime();
    DKTopBarMotionUpdateFeedDrag(target, translation.y, velocity, [pan locationInView:window].x, sampledAt);
}

// 圆键档位与非视频流根页（消息、个人主页、商城、双列流等）使用旁听手势；
// 首页/朋友原生视频流直接读取 AWEFeedTableView 原生拖动，两者严格互斥避免双触发。
@interface DKTabBarCollapsePanTarget : NSObject <UIGestureRecognizerDelegate>
- (void)resetFeedGesture;
- (void)reconcileStaleFeedPan;
- (BOOL)hasActiveFeedPan;
- (void)handleFeedPan:(UIPanGestureRecognizer *)pan;
- (void)cancelFeedPan:(UIPanGestureRecognizer *)pan;
- (void)observeContactInWindow:(UIWindow *)window touches:(NSSet<UITouch *> *)windowTouches;
@end

@implementation DKTabBarCollapsePanTarget {
    BOOL _fired;
    __weak UIPanGestureRecognizer *_feedPan;
    __weak UIPanGestureRecognizer *_feedPendingPan;
    __weak UIPanGestureRecognizer *_invalidatedFeedPan;
    __weak UIWindow *_feedPendingWindow;
    __weak UIScrollView *_pageScrollView;
    __weak UIScrollView *_pageOuterScrollView;
    DKTabBarCollapseSide _feedSide;
    DKTopBarCollapseMode _feedTopMode;
    BOOL _feedDrivingDock;
    BOOL _feedDockIsIns;
    BOOL _feedDrivingTop;
    DKFeedPanState _feedState;
    DKFeedPanState _topFeedState;
    CGPoint _feedPanOrigin;
    CGFloat _feedStartOffsetY;
    CGFloat _pageOuterStartOffsetY;
    BOOL _pageTouchAllowed;
    BOOL _feedPendingFromChanged;
    CGFloat _feedHandoffVelY;
    BOOL _feedHasHandoffVel;
    __weak UITouch *_contact;
    __weak UITouch *_panTouch;
    __weak UITableView *_contactTable;
    CGPoint _contactOrigin;
    NSTimeInterval _contactLastSampleTime;
    CGFloat _contactProgress;
    CGFloat _contactTopProgress;
    CGFloat _contactVelY;
    DKFeedPanState _contactPanState;
    DKFeedPanState _contactTopPanState;
    BOOL _contactHasPanState, _contactHasTopPanState;
    BOOL _contactDriving, _contactCaught, _contactDockIsIns;
    BOOL _contactDrivingTop, _contactTopCaught;
    BOOL _ttContactDriving;
    BOOL _ttContactDockIsIns;
    BOOL _ttFeedUsesTikTok;
    // 横向拉动 / 微横拉唤醒状态（TikTok / SiriAI 底栏与顶栏 + Instagram 顶栏统一驱动）
    __weak UITouch *_hTouch;
    __weak UITableView *_hTable;
    CGPoint _hOrigin;
    CGPoint _hLastPoint;
    NSTimeInterval _hLastTime;
    CGFloat _hVelX;
    CGFloat _hLastStroke;
    CGFloat _hStrokeRate;
    BOOL _hHasVel;
    CGFloat _hStartOffsetY;
    DKFeedHorizontalWakeState _hState;
    BOOL _hDrivingDock;
    BOOL _hDrivingDockTT;
    BOOL _hDockIsIns;
    BOOL _hDrivingTop;
    BOOL _hDrivingInsTop;
    CGFloat _hDockAnchor;
    CGFloat _hTopAnchor;
    CGFloat _hInsAnchor;
}

- (void)cancelHorizontalWake {
    BOOL dDock = _hDrivingDock;
    BOOL dDockTT = _hDrivingDockTT;
    BOOL dDockIns = _hDockIsIns;
    BOOL dTop = _hDrivingTop;
    BOOL dIns = _hDrivingInsTop;
    _hTouch = nil;
    _hTable = nil;
    _hDrivingDock = _hDrivingDockTT = _hDockIsIns = _hDrivingTop = _hDrivingInsTop = NO;
    _hHasVel = NO;
    _hVelX = 0.0;
    DKFeedHorizontalWakeReset(&_hState);
    if (dDockTT) DKCollapseDockEndTikTokDrag(dDockIns, 0.0, DKCollapseDockIsCompact(dDockIns) ? 1 : 0, YES);
    if (dDock) DKCollapseDockEndFeedDrag(dDockIns, DKCollapseDockIsCompact(dDockIns), 0.0, YES);
    if (dTop) DKTopBarMotionEndFeedDrag(DKTopBarMotionIsCompact(), 0.0, YES);
    if (dIns) DKInstagramTopBarEndDrag(DKInstagramTopBarIsHidden(), 0.0, YES);
}

- (void)observeHorizontalWakeInWindow:(UIWindow *)window touches:(NSSet<UITouch *> *)allTouches {

    // 1. 正在追踪一次横向唤醒接触。
    if (_hTouch) {
        UITouch *touch = _hTouch;
        if (touch.window != window && ![allTouches containsObject:touch]) return;
        if (allTouches.count > 1 || _feedDrivingDock || _feedDrivingTop
            || _contactDriving || _contactDrivingTop || _ttContactDriving) {
            [self cancelHorizontalWake];
            return;
        }
        UITouchPhase phase = touch.phase;
        if (phase == UITouchPhaseStationary) return;

        CGPoint point = [touch locationInView:window];
        CGFloat dx = point.x - _hOrigin.x;
        CGFloat dy = point.y - _hOrigin.y;
        NSTimeInterval dt = touch.timestamp - _hLastTime;
        if (dt > 0.0) {
            CGFloat sample = fmax(-2500.0, fmin(2500.0, (point.x - _hLastPoint.x) / dt));
            if (!_hHasVel) {
                _hVelX = sample;
                _hHasVel = YES;
            } else {
                _hVelX += (sample - _hVelX) * (-expm1(-dt / 0.014));
            }
            _hLastPoint = point;
            _hLastTime = touch.timestamp;
        }
        CGFloat scrollDeltaY = (_hTable && _hTable.window == window)
            ? (_hTable.contentOffset.y - _hStartOffsetY) : 0.0;
        BOOL ended = (phase == UITouchPhaseEnded || phase == UITouchPhaseCancelled);
        BOOL cancelled = (phase == UITouchPhaseCancelled);

        DKFeedHorizontalWakeDecision hDec = DKFeedHorizontalWakeStep(
            &_hState, dx, dy, _hVelX, scrollDeltaY, ended ? 1 : 0, cancelled ? 1 : 0);

        if (ended) {
            BOOL dDock = _hDrivingDock;
            BOOL dDockTT = _hDrivingDockTT;
            BOOL dDockIns = _hDockIsIns;
            BOOL dTop = _hDrivingTop;
            BOOL dIns = _hDrivingInsTop;
            // 仅在明确的大幅/高速左滑切入作者主页转场（dx < -54pt 或高速横甩）时才退让，
            // 确保最小化状态下轻微左滑或右滑（8..50pt）都能自然、无中断地唤醒底栏至最大化！
            BOOL profileLeftSwipeTakeover = cancelled
                && (dx < -54.0 || (dx < -32.0 && _hVelX < -760.0))
                && DKProfileSwipeIsActiveFeedLeftSwipe();
            _hTouch = nil;
            _hTable = nil;
            _hDrivingDock = _hDrivingDockTT = _hDockIsIns = _hDrivingTop = _hDrivingInsTop = NO;
            _hHasVel = NO;
            CGFloat endVelX = _hVelX;
            _hVelX = 0.0;
            _hLastStroke = 0.0;
            _hStrokeRate = 0.0;
            DKFeedHorizontalWakeReset(&_hState);

            if (hDec.action == DKHorizontalWakeActionCommit && !profileLeftSwipeTakeover) {
                // 负向纵向速度（向上舒展）与胶囊展开方向同向，消除原先正速度向下猛压再上弹的突兀折返感
                CGFloat vel = (CGFloat)hDec.releaseSpeed;
                CGFloat expandVelY = -vel * 0.52;
                if (dDockTT) {
                    DKCollapseDockEndTikTokDrag(dDockIns, fabs(vel) * 0.65, 0, NO);
                } else if (dDock) {
                    DKCollapseDockEndFeedDrag(dDockIns, NO, expandVelY, NO);
                } else {
                    BOOL activeIsIns = NO;
                    UIView *activeDock = DKCollapseActiveDockView(&activeIsIns);
                    if (activeDock.window == window && DKCollapseDockFeedReady(activeIsIns)
                        && DKCollapseDockIsCompact(activeIsIns)) {
                        if (DKTabBarCollapseCurrentSide() == DKTabBarCollapseSideFeed) {
                            DKCollapseDockTriggerTikTok(activeIsIns, NO, fabs(endVelX), YES);
                        } else {
                            DKCollapseDockSetCompact(activeIsIns, NO, YES);
                        }
                    }
                }

                if (dTop) DKTopBarMotionEndFeedDrag(NO, vel * 0.55, NO);
                else if (DKTopBarMotionContainerCurrent().window == window && DKTopBarMotionFeedReady() && DKTopBarMotionIsCompact()) {
                    DKTopBarMotionSetCompact(NO, YES);
                }

                if (dIns) DKInstagramTopBarEndDrag(NO, vel, NO);
                else if (DKInstagramTopBarContainerCurrent().window == window && DKInstagramTopBarCanHorizontalReveal()) {
                    DKInstagramTopBarSetHidden(NO, YES);
                }
            } else {
                if (dDockTT) DKCollapseDockEndTikTokDrag(dDockIns, 0.0, 1, YES);
                if (dDock) DKCollapseDockEndFeedDrag(dDockIns, YES, 0.0, YES);
                if (dTop) DKTopBarMotionEndFeedDrag(YES, 0.0, YES);
                if (dIns) DKInstagramTopBarEndDrag(YES, 0.0, YES);
            }
            return;
        }

        if (hDec.action == DKHorizontalWakeActionDisqualified || hDec.action == DKHorizontalWakeActionCancel) {
            [self cancelHorizontalWake];
            return;
        }

        if (hDec.action == DKHorizontalWakeActionUpdate) {
            BOOL dockUsesTT = (DKTabBarCollapseCurrentSide() == DKTabBarCollapseSideFeed);
            BOOL activeIsIns = NO;
            UIView *activeDock = DKCollapseActiveDockView(&activeIsIns);

            if (!_hDrivingDock && !_hDrivingDockTT && !_hDrivingTop && !_hDrivingInsTop) {
                if (_contact == touch) [self endContact];
                BOOL caught = NO;
                if (activeDock.window == window && DKCollapseDockFeedReady(activeIsIns)
                    && DKCollapseDockIsCompact(activeIsIns)) {
                    if (dockUsesTT) {
                        if ((dx > 0.0 || !DKProfileSwipeIsActiveFeedLeftSwipe())
                            && DKCollapseDockBeginTikTokDrag(activeIsIns, _hOrigin.y)) {
                            _hDrivingDockTT = YES;
                            _hDockIsIns = activeIsIns;
                        }
                    } else if (DKCollapseDockBeginFeedDrag(activeIsIns, _hOrigin, &caught)) {
                        _hDrivingDock = YES;
                        _hDockIsIns = activeIsIns;
                        _hDockAnchor = DKCollapseDockCurrentShown(activeIsIns);
                    }
                }
                if (DKTopBarMotionContainerCurrent().window == window && DKTopBarMotionFeedReady() && DKTopBarMotionIsCompact()
                    && DKTopBarMotionBeginFeedDrag(_hOrigin, &caught)) {
                    _hDrivingTop = YES;
                    _hTopAnchor = DKTopBarMotionCurrentShown();
                }
                // 顶栏横向唤醒与底栏共用 DKFeedHorizontalWakeStep 的防误触水平裁决（|scrollDeltaY|<2pt 且水平主导），
                // 使在本视频左右横拉或左右微横拉时都能平滑唤醒「+ · Reels · 好友」。
                if (DKInstagramTopBarContainerCurrent().window == window && DKInstagramTopBarCanHorizontalReveal()) {
                    DKInstagramTopBarBeginDrag();
                    _hDrivingInsTop = YES;
                    _hInsAnchor = DKInstagramTopBarCurrentHideProgress();
                }
                if (!_hDrivingDock && !_hDrivingDockTT && !_hDrivingTop && !_hDrivingInsTop) {
                    _hTouch = nil;
                    _hTable = nil;
                    return;
                }
            }
            double frac = hDec.expandFraction;
            CGFloat curStroke = (CGFloat)hDec.horizontalStroke;
            if (dt > 0.0005) {
                CGFloat instRate = (CGFloat)DKDockLimit((curStroke - _hLastStroke) / dt, -1200.0, 1200.0);
                _hStrokeRate += (instRate - _hStrokeRate) * (CGFloat)(-expm1(-dt / 0.016));
            }
            _hLastStroke = curStroke;
            // 向上展开对应 UIKit 负 Y 轴轻微上浮（-0.34x），与进度 1->0 放大方向同相协同，彻底消除原先 +1.15x 下压打架
            CGFloat dockSyntheticY = -curStroke * 0.34;
            CGFloat dockSyntheticVelY = -_hStrokeRate * 0.34;
            CGFloat topSyntheticY = curStroke * 0.34;
            CGFloat topSyntheticVelY = _hStrokeRate * 0.34;
            if (_hDrivingDockTT) {
                DKCollapseDockUpdateTikTokHorizontalWake(_hDockIsIns, (CGFloat)frac, curStroke,
                                                         fabs(_hVelX), touch.timestamp);
            }
            if (_hDrivingDock) {
                CGFloat target = (CGFloat)DKFeedHorizontalWakeTarget(_hDockAnchor, frac);
                DKCollapseDockUpdateFeedDrag2D(_hDockIsIns, target, dx * 0.22, dockSyntheticY,
                                               _hVelX * 0.22, dockSyntheticVelY, point, touch.timestamp);
            }
            if (_hDrivingTop) {
                CGFloat target = (CGFloat)DKFeedHorizontalWakeTarget(_hTopAnchor, frac);
                DKTopBarMotionUpdateFeedDrag(target, topSyntheticY, topSyntheticVelY, point.x, touch.timestamp);
            }
            if (_hDrivingInsTop) {
                CGFloat target = (CGFloat)DKFeedHorizontalWakeTarget(_hInsAnchor, frac);
                DKInstagramTopBarUpdateDragProgress(target);
            }
        }
        return;
    }

    // 2. 起手：仅当至少有一个目标处于最小化/隐藏态时才挂起单指横向唤醒监听。
    if (allTouches.count != 1) return;
    UITouch *touch = allTouches.anyObject;
    if (touch.phase != UITouchPhaseBegan || touch.type != UITouchTypeDirect) return;
    if (_feedPan || _feedPendingPan) return;

    BOOL activeIsIns = NO;
    UIView *activeDock = DKCollapseActiveDockView(&activeIsIns);
    BOOL canDock = activeDock.window == window && DKCollapseDockFeedReady(activeIsIns) && DKCollapseDockIsCompact(activeIsIns);
    BOOL canTop = DKTopBarMotionContainerCurrent().window == window && DKTopBarMotionFeedReady() && DKTopBarMotionIsCompact();
    BOOL canIns = DKInstagramTopBarContainerCurrent().window == window && DKInstagramTopBarCanHorizontalReveal();
    if (!canDock && !canTop && !canIns) return;
    if (DKFeedHorizontalTouchIsExcluded(touch.view, window)) return;

    _hTouch = touch;
    _hOrigin = _hLastPoint = [touch locationInView:window];
    _hLastTime = touch.timestamp;
    _hVelX = 0.0;
    _hLastStroke = 0.0;
    _hStrokeRate = 0.0;
    _hHasVel = NO;
    _hDrivingDockTT = NO;
    _hTable = (UITableView *)DKFeedTableForView(touch.view);
    _hStartOffsetY = (_hTable && _hTable.window == window) ? _hTable.contentOffset.y : 0.0;
    DKFeedHorizontalWakeReset(&_hState);
}

- (void)endContact {
    BOOL releaseDock = _contactDriving;
    BOOL releaseDockIns = _contactDockIsIns;
    BOOL releaseTop = _contactDrivingTop;
    BOOL releaseTT = _ttContactDriving;
    BOOL releaseTTIns = _ttContactDockIsIns;
    BOOL contactEnded = (_contact && _contact.phase == UITouchPhaseEnded && _contact.window != nil);
    CGFloat rawContactVelY = _contactVelY;
    CGFloat relVel = _contactVelY * 0.45;

    if (releaseTT && contactEnded) {
        CGPoint pt = [_contact locationInView:_contact.window];
        CGFloat dx = pt.x - _contactOrigin.x;
        DKCollapseDockUpdateTikTokDrag(releaseTTIns, dx, pt.y, rawContactVelY, 0.0, _contact.timestamp);
    }
    _ttContactDriving = NO;
    _ttContactDockIsIns = NO;

    BOOL dockTargetCompact = releaseDock ? DKCollapseDockIsCompact(releaseDockIns) : NO;
    BOOL dockCancel = YES;
    if (releaseDock && _contactHasPanState && contactEnded) {
        CGPoint pt = [_contact locationInView:_contact.window];
        CGFloat dx = pt.x - _contactOrigin.x;
        CGFloat dy = pt.y - _contactOrigin.y;
        CGFloat shown = DKCollapseDockCurrentShown(releaseDockIns);
        BOOL siri = (DKTabBarCollapseCurrentSide() == DKTabBarCollapseSideSiriai);
        DKFeedPanDecision d = DKFeedPanStep(&_contactPanState, dx, dy, _contactVelY, -dy, shown, 1);
        d = DKFeedDockEndDecision(&_contactPanState, d, shown, siri ? 1 : 0);
        if (d.action == DKFeedPanActionCommit) {
            dockTargetCompact = (d.targetCompact != 0);
            dockCancel = NO;
            relVel = (CGFloat)d.releaseVelocityY;
        }
    }
    BOOL topTargetCompact = releaseTop ? DKTopBarMotionIsCompact() : NO;
    BOOL topCancel = YES;
    if (releaseTop && _contactHasTopPanState && contactEnded) {
        CGPoint pt = [_contact locationInView:_contact.window];
        CGFloat dx = pt.x - _contactOrigin.x;
        CGFloat dy = pt.y - _contactOrigin.y;
        CGFloat shown = DKTopBarMotionCurrentShown();
        BOOL topSiri = (DKTopBarCollapseResolvedMode() == DKTopBarCollapseModeSiriai);
        DKFeedPanDecision td = DKFeedPanStep(&_contactTopPanState, dx, dy, _contactVelY, -dy, shown, 1);
        td = DKFeedDockEndDecision(&_contactTopPanState, td, shown, topSiri ? 1 : 0);
        if (td.action == DKFeedPanActionCommit) {
            topTargetCompact = (td.targetCompact != 0);
            topCancel = NO;
        }
    }
    _contactDriving = _contactCaught = _contactDockIsIns = NO;
    _contactHasPanState = NO;
    _contactDrivingTop = _contactTopCaught = NO;
    _contactHasTopPanState = NO;
    _contactVelY = 0.0;
    _contact = nil;
    _contactTable = nil;
    if (releaseTT) {
        DKCollapseDockEndTikTokDrag(releaseTTIns, contactEnded ? rawContactVelY : 0.0,
                                    contactEnded ? -1 : (DKCollapseDockIsCompact(releaseTTIns) ? 1 : 0),
                                    !contactEnded);
    }
    if (releaseDock) DKCollapseDockEndFeedDrag(releaseDockIns, dockTargetCompact, relVel, dockCancel);
    if (releaseTop) DKTopBarMotionEndFeedDrag(topTargetCompact, relVel, topCancel);
}

- (void)observeContactInWindow:(UIWindow *)window touches:(NSSet<UITouch *> *)windowTouches {
    // 纵向 UIPanGestureRecognizer 已正式接管且无残留预接触/横拉接触时，O(1) 短路 120~240Hz 触摸采样，省去每帧集合提取与响应者链遍历。
    if (_feedPan && !_hTouch && !_contact) {
        if (_contactDriving || _contactDrivingTop || _ttContactDriving) [self endContact];
        return;
    }
    [self observeHorizontalWakeInWindow:window touches:windowTouches];

    // 起手预接触捕获：不依赖旁听 UIPanGestureRecognizer，保证视频流起手滑动零延迟响应。
    if (!_contact && !_feedPan && !_feedPendingPan && windowTouches.count == 1) {
        UITouch *cand = windowTouches.anyObject;
        if (cand.phase == UITouchPhaseBegan && cand.type == UITouchTypeDirect
            && !DKFeedHorizontalTouchIsExcluded(cand.view, window)) {
            UITableView *candTable = (UITableView *)DKFeedTableForView(cand.view);
            BOOL waiting = NO;
            BOOL activeIsIns = NO;
            DKCollapseActiveDockView(&activeIsIns);
            if (candTable && candTable.scrollEnabled
                && (DKVideoFeedTableIsSelectedRoot(candTable, &waiting) || waiting)
                && (DKCollapseDockFeedReady(activeIsIns) || DKTopBarMotionFeedReady())) {
                _contact = cand;
                _panTouch = cand;
                _contactTable = candTable;
                _contactOrigin = [cand locationInView:window];
                _contactLastSampleTime = cand.timestamp;
            }
        }
    }

    UITouch *touch = _contact;
    if (!touch) {
        if (_contactDriving || _contactDrivingTop || _ttContactDriving) [self endContact];
        return;
    }
    if (touch.window != window && _contactTable.window != window) return;
    UITableView *table = _contactTable;
    BOOL activeIsIns = NO;
    DKCollapseActiveDockView(&activeIsIns);
    BOOL anyReady = DKCollapseDockFeedReady(activeIsIns) || DKTopBarMotionFeedReady();
    if (touch.phase == UITouchPhaseEnded || touch.phase == UITouchPhaseCancelled
        || table.window != window || windowTouches.count != 1 || !anyReady) {
        [self endContact];
        return;
    }
    UIGestureRecognizerState state = table.panGestureRecognizer.state;
    // 当原生 table.panGestureRecognizer 进入 Began/Changed 时保留 _contact 状态供 handleFeedPan 无缝接管（绝不提前取消复位）！
    if (state == UIGestureRecognizerStateBegan || state == UIGestureRecognizerStateChanged) return;
    if (state != UIGestureRecognizerStatePossible) { [self endContact]; return; }
    if (touch.phase != UITouchPhaseMoved || touch.timestamp <= _contactLastSampleTime) return;
    CGPoint point = [touch locationInView:window];
    CGFloat dx = point.x - _contactOrigin.x, dy = point.y - _contactOrigin.y;
    if (fabs(dx) > 3 && !DKFeedVerticalContact(dx, dy)) { [self endContact]; return; }
    BOOL anyContactActive = _contactDriving || _contactDrivingTop || _ttContactDriving;
    if (!anyContactActive && !DKFeedVerticalContact(dx, dy)) return;
    if (!anyContactActive) {
        BOOL dockUsesTT = (DKTabBarCollapseCurrentSide() == DKTabBarCollapseSideFeed);
        if (DKCollapseDockFeedReady(activeIsIns)) {
            if (dockUsesTT) {
                if (DKCollapseDockBeginTikTokDrag(activeIsIns, _contactOrigin.y)) {
                    _ttContactDriving = YES;
                    _ttContactDockIsIns = activeIsIns;
                }
            } else if (DKCollapseDockBeginFeedDrag(activeIsIns, _contactOrigin, &_contactCaught)) {
                _contactDriving = YES;
                _contactDockIsIns = activeIsIns;
                _contactProgress = DKCollapseDockCurrentShown(activeIsIns);
                DKFeedPanReset(&_contactPanState, DKCollapseDockIsCompact(activeIsIns) ? 1 : 0,
                               _contactCaught ? 1 : 0, _contactProgress);
                _contactHasPanState = YES;
            }
        }
        if (DKTopBarMotionFeedReady() && DKTopBarMotionBeginFeedDrag(_contactOrigin, &_contactTopCaught)) {
            _contactDrivingTop = YES;
            _contactTopProgress = DKTopBarMotionCurrentShown();
            DKFeedPanReset(&_contactTopPanState, DKTopBarMotionIsCompact() ? 1 : 0,
                           _contactTopCaught ? 1 : 0, _contactTopProgress);
            _contactHasTopPanState = YES;
        }
        if (!_contactDriving && !_contactDrivingTop && !_ttContactDriving) return;
    }
    NSTimeInterval dt = touch.timestamp - _contactLastSampleTime;
    CGFloat instVel = (dt > 0.0004)
        ? (CGFloat)DKDockLimit((point.y - [touch previousLocationInView:window].y) / dt, -2500.0, 2500.0)
        : _contactVelY;
    _contactVelY += (instVel - _contactVelY) * (CGFloat)(-expm1(-MAX(0.001, dt) / 0.012));
    _contactLastSampleTime = touch.timestamp;

    if (_ttContactDriving) {
        DKCollapseDockUpdateTikTokDrag(_ttContactDockIsIns, dx, point.y, _contactVelY, 0.0, touch.timestamp);
    }
    if (_contactDriving) {
        CGFloat liveTarget = _contactProgress;
        if (_contactHasPanState) {
            CGFloat curShown = DKCollapseDockCurrentShown(_contactDockIsIns);
            DKFeedPanDecision cd = DKFeedPanStep(&_contactPanState, dx, dy, _contactVelY, -dy, curShown, 0);
            if (cd.action == DKFeedPanActionUpdate) {
                BOOL siri = DKTabBarCollapseCurrentSide() == DKTabBarCollapseSideSiriai;
                liveTarget = (CGFloat)DKFeedDockTrackingTarget(&_contactPanState, siri ? 1 : 0);
            }
        }
        DKCollapseDockUpdateFeedDrag2D(_contactDockIsIns, liveTarget, dx * 0.16, dy,
                                       0.0, _contactVelY, point, touch.timestamp);
    }
    if (_contactDrivingTop) {
        CGFloat liveTopTarget = _contactTopProgress;
        if (_contactHasTopPanState) {
            CGFloat curTopShown = DKTopBarMotionCurrentShown();
            DKFeedPanDecision td = DKFeedPanStep(&_contactTopPanState, dx, dy, _contactVelY, -dy, curTopShown, 0);
            if (td.action == DKFeedPanActionUpdate) {
                BOOL topSiri = (DKTopBarCollapseResolvedMode() == DKTopBarCollapseModeSiriai);
                liveTopTarget = (CGFloat)DKFeedDockTrackingTarget(&_contactTopPanState, topSiri ? 1 : 0);
            }
        }
        DKTopBarMotionUpdateFeedDrag(liveTopTarget, dy, _contactVelY, point.x, touch.timestamp);
    }
}

- (void)resetFeedGesture {
    [self endContact];
    [self cancelHorizontalWake];
    _panTouch = nil;
    UIPanGestureRecognizer *pan = _feedPan ?: _feedPendingPan;
    if (pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged) {
        _invalidatedFeedPan = pan;
    }
    _feedPan = nil;
    _feedPendingPan = nil;
    _feedPendingWindow = nil;
    _pageScrollView = nil;
    _pageOuterScrollView = nil;
    _pageTouchAllowed = NO;
    _feedPendingFromChanged = NO;
    _feedSide = DKTabBarCollapseSideOff;
    _feedTopMode = DKTopBarCollapseModeOff;
    _feedDrivingDock = NO;
    _feedDockIsIns = NO;
    _feedDrivingTop = NO;
    _ttFeedUsesTikTok = NO;
    _feedState = (DKFeedPanState){0};
    _topFeedState = (DKFeedPanState){0};
    _feedPanOrigin = CGPointZero;
    _feedStartOffsetY = 0;
    _pageOuterStartOffsetY = 0;
    _feedHandoffVelY = 0.0;
    _feedHasHandoffVel = NO;
}

- (BOOL)ignoreInvalidatedFeedPan:(UIPanGestureRecognizer *)pan {
    if (_invalidatedFeedPan != pan) return NO;
    if (pan.state != UIGestureRecognizerStateBegan) return YES;
    _invalidatedFeedPan = nil;
    return NO;
}

- (BOOL)hasActiveFeedPan {
    if ((_contactDriving || _contactDrivingTop || _ttContactDriving) && _contact) return YES;
    if ((_hDrivingDock || _hDrivingDockTT || _hDrivingTop || _hDrivingInsTop) && _hTouch) return YES;
    UIPanGestureRecognizer *pan = _feedPan;
    if (!pan) return NO;
    UIGestureRecognizerState state = pan.state;
    return state == UIGestureRecognizerStateBegan || state == UIGestureRecognizerStateChanged;
}

- (void)reconcileStaleFeedPan {
    if ((_contactDriving || _contactDrivingTop || _ttContactDriving) && !_contact) [self endContact];
    if ((_hDrivingDock || _hDrivingDockTT || _hDrivingTop || _hDrivingInsTop) && !_hTouch) [self cancelHorizontalWake];
    UIPanGestureRecognizer *active = _feedPan;
    if (active) {
        UIGestureRecognizerState state = active.state;
        if (state != UIGestureRecognizerStateBegan && state != UIGestureRecognizerStateChanged) {
            [self cancelFeedPan:active];
        }
    }
    UIPanGestureRecognizer *pending = _feedPendingPan;
    if (pending) {
        UIGestureRecognizerState state = pending.state;
        if (state != UIGestureRecognizerStateBegan && state != UIGestureRecognizerStateChanged) {
            _feedPendingPan = nil;
            _feedPendingWindow = nil;
        }
    }
}

- (void)finishFeedPanDockCompact:(BOOL)dockCompact dockCancel:(BOOL)dockCancel dockVelocity:(CGFloat)dockVel
                      topCompact:(BOOL)topCompact topCancel:(BOOL)topCancel topVelocity:(CGFloat)topVel {
    BOOL driveDock = _feedDrivingDock;
    BOOL dockIsIns = _feedDockIsIns;
    BOOL wasTT = _ttFeedUsesTikTok;
    BOOL driveTop = _feedDrivingTop;
    [self resetFeedGesture];
    if (driveDock) {
        if (wasTT) {
            DKCollapseDockEndTikTokDrag(dockIsIns, dockCancel ? 0.0 : dockVel,
                                        dockCancel ? (DKCollapseDockIsCompact(dockIsIns) ? 1 : 0) : -1,
                                        dockCancel);
        } else {
            DKCollapseDockEndFeedDrag(dockIsIns, dockCompact, dockVel, dockCancel);
        }
    }
    if (driveTop) DKTopBarMotionEndFeedDrag(topCompact, topVel, topCancel);
}

- (void)cancelFeedPan:(UIPanGestureRecognizer *)pan {
    if (pan == _contactTable.panGestureRecognizer) [self endContact];
    if (_feedPendingPan == pan) [self resetFeedGesture];
    if (_feedPan != pan) return;
    [self finishFeedPanDockCompact:(_feedState.startedCompact != 0) dockCancel:YES dockVelocity:0.0
                        topCompact:(_topFeedState.startedCompact != 0) topCancel:YES topVelocity:0.0];
}

- (void)handleFeedPan:(UIPanGestureRecognizer *)pan {
    if (pan.state == UIGestureRecognizerStateBegan && !objc_getAssociatedObject(pan.view, &kDKFeedHasDragged)) {
        gDKFirstFeedDragSeen = YES;
        objc_setAssociatedObject(pan.view, &kDKFeedHasDragged, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if ([self ignoreInvalidatedFeedPan:pan]) return;
    UITableView *table = (UITableView *)pan.view;
    // Instagram 顶栏方向显隐直接接入原生视频表 Pan（不依赖是否开启底栏收缩，涵盖快滑/微拉/好友流）。
    DKInstagramTopBarHandleFeedPan(pan, table);
    UIGestureRecognizerState state = pan.state;
    DKTabBarCollapseSide side = DKTabBarCollapseCurrentSide();
    DKTopBarCollapseMode topMode = DKTopBarCollapseResolvedMode();
    BOOL wantDock = DKTabBarCollapseUsesFeedMotion(side);
    BOOL wantTop = (topMode != DKTopBarCollapseModeOff);
    BOOL wantAny = wantDock || wantTop;
    // 清理陈旧的跨页/后台挂起残留手势，防止阻塞当前视频表的首次滑动。
    if (_feedPan && _feedPan != pan) {
        UIGestureRecognizerState activeState = _feedPan.state;
        if (activeState != UIGestureRecognizerStateBegan && activeState != UIGestureRecognizerStateChanged) {
            [self cancelFeedPan:_feedPan];
        }
    }
    if (state == UIGestureRecognizerStateBegan) {
        if (!wantAny || (_feedPan && _feedPan != pan)) return;
        if (_feedPan == pan) {
            [self finishFeedPanDockCompact:(_feedState.startedCompact != 0) dockCancel:YES dockVelocity:0.0
                                topCompact:(_topFeedState.startedCompact != 0) topCancel:YES topVelocity:0.0];
        }
        _feedPendingPan = pan;
        _feedPendingWindow = table.window;
        _feedSide = side;
        _feedTopMode = topMode;
        _feedStartOffsetY = table.contentOffset.y;
        _feedPendingFromChanged = NO;
    } else if (state == UIGestureRecognizerStateChanged
               && !_feedPan && !_feedPendingPan
               && wantAny && table.window) {
        // 起手事件被冷启动挂载或瞬态重置打断时，在同一次拖动的 Changed 帧自动接续。
        _feedPendingPan = pan;
        _feedPendingWindow = table.window;
        _feedSide = side;
        _feedTopMode = topMode;
        _feedStartOffsetY = table.contentOffset.y;
        _feedPendingFromChanged = YES;
    }
    if (_feedPendingPan == pan) {
        if ((state != UIGestureRecognizerStateBegan && state != UIGestureRecognizerStateChanged && state != UIGestureRecognizerStateEnded)
            || side != _feedSide || topMode != _feedTopMode || table.window != _feedPendingWindow) {
            [self resetFeedGesture];
            return;
        }
        BOOL waitingForMount = NO;
        BOOL dockReady = NO, dockIsIns = NO, topReady = NO;
        if (!DKFeedCanTrackTable(table, wantDock, wantTop,
                                 &dockReady, &dockIsIns, &topReady, &waitingForMount)) {
            if (state == UIGestureRecognizerStateEnded) [self resetFeedGesture];
            return;
        }
        // 起手时页面或玻璃尚未挂好，可由同一原生拖动的 Changed/Ended 接续；接手正在运行的弹簧时不断帧。
        [self cancelHorizontalWake];
        BOOL dockUsesTT = (side == DKTabBarCollapseSideFeed);
        BOOL handoffTT = dockReady && dockUsesTT && _ttContactDriving && _ttContactDockIsIns == dockIsIns && _contactTable == table;
        BOOL handoffDock = dockReady && !dockUsesTT && _contactDriving && _contactDockIsIns == dockIsIns && _contactTable == table;
        BOOL handoffTop = topReady && _contactDrivingTop && _contactTable == table;
        if (!handoffTT && !handoffDock && !handoffTop) [self endContact];
        BOOL caughtDock = handoffDock && _contactCaught;
        BOOL caughtTop = handoffTop && _contactTopCaught;
        CGPoint currentTranslation = [pan translationInView:table.window];
        CGPoint location = [pan locationInView:table.window];
        CGPoint origin = location;
        origin.x -= currentTranslation.x;
        origin.y -= currentTranslation.y;

        BOOL driveDock = NO;
        if (dockReady) {
            if (dockUsesTT) {
                CGFloat ttStartY = location.y - (CGFloat)DKDockLimit(currentTranslation.y, -36.0, 36.0);
                driveDock = handoffTT ? YES : DKCollapseDockBeginTikTokDrag(dockIsIns, ttStartY);
            } else {
                driveDock = handoffDock ? YES : DKCollapseDockBeginFeedDrag(dockIsIns, origin, &caughtDock);
            }
        }
        BOOL driveTop = handoffTop;
        if (topReady && !handoffTop) {
            driveTop = DKTopBarMotionBeginFeedDrag(origin, &caughtTop);
        }
        if (!driveDock && !driveTop) {
            if (state == UIGestureRecognizerStateEnded) [self resetFeedGesture];
            return;
        }
        BOOL anyCaught = (driveDock && !dockUsesTT && caughtDock) || (driveTop && caughtTop);
        BOOL anchorOrigin = (state != UIGestureRecognizerStateEnded)
            && (anyCaught || (!dockUsesTT && _feedPendingFromChanged && fabs(currentTranslation.y) > DKFeedDragStroke));
        _feedPendingPan = nil;
        _feedPendingWindow = nil;
        _feedPendingFromChanged = NO;
        _feedPan = pan;
        _feedDrivingDock = driveDock;
        _feedDockIsIns = dockIsIns;
        _feedDrivingTop = driveTop;
        _ttFeedUsesTikTok = (driveDock && dockUsesTT);
        if (driveDock) {
            if (!dockIsIns) DKGlassTabBarSetFeedPaging(table, YES);
            if (_ttFeedUsesTikTok) {
                if (handoffTT) {
                    _ttContactDriving = NO;
                    _ttContactDockIsIns = NO;
                }
            } else if (handoffDock && _contactHasPanState) {
                _feedState = _contactPanState;
            } else {
                BOOL startedCompact = DKCollapseDockIsCompact(dockIsIns);
                DKFeedPanReset(&_feedState, startedCompact ? 1 : 0, caughtDock ? 1 : 0,
                               DKCollapseDockCurrentShown(dockIsIns));
            }
        }
        if (driveTop) {
            if (handoffTop && _contactHasTopPanState) {
                _topFeedState = _contactTopPanState;
            } else {
                BOOL topStartedCompact = DKTopBarMotionIsCompact();
                // 当顶栏与底栏同为 SiriAI 且起始收缩态一致时，共用同一锚点进度以确保上下顶底栏收放时刻 100% 同步
                BOOL coupledPair = (_feedSide == DKTabBarCollapseSideSiriai && _feedTopMode == DKTopBarCollapseModeSiriai);
                if (driveDock && !_ttFeedUsesTikTok && coupledPair
                    && topStartedCompact == (_feedState.startedCompact != 0)) {
                    _topFeedState = _feedState;
                } else {
                    DKFeedPanReset(&_topFeedState, topStartedCompact ? 1 : 0, caughtTop ? 1 : 0,
                                   DKTopBarMotionCurrentShown());
                }
            }
        }
        if (anchorOrigin) {
            _feedPanOrigin = currentTranslation;
        } else if (!_ttFeedUsesTikTok && state != UIGestureRecognizerStateEnded && fabs(currentTranslation.y) > (DKFeedDeadZone + 2.0)) {
            CGFloat keepY = copysign(DKFeedDeadZone + 2.0, currentTranslation.y);
            _feedPanOrigin = CGPointMake(0.0, currentTranslation.y - keepY);
        } else {
            _feedPanOrigin = CGPointZero;
        }
        if (handoffTT || handoffDock || handoffTop) {
            _feedPanOrigin = CGPointMake(currentTranslation.x - (location.x - _contactOrigin.x),
                                         currentTranslation.y - (location.y - _contactOrigin.y));
            _feedHandoffVelY = _contactVelY;
            _feedHasHandoffVel = (fabs(_contactVelY) > 12.0);
            if (handoffDock) { _contactDriving = NO; _contactHasPanState = NO; }
            if (handoffTop) { _contactDrivingTop = NO; _contactHasTopPanState = NO; }
        }
        [self endContact];
    }

    if (_feedPan != pan) return;
    // 起手已检查当前根表。切页、原生覆盖和视图离窗会走重置入口，不在每帧遍历控制器。
    UIWindow *window = table.window;
    UIView *dockHost = _feedDockIsIns ? DKInstagramDockViewCurrent() : DKGlassBarHostCurrent();
    BOOL dockInvalid = _feedDrivingDock && (side != _feedSide || window != dockHost.window);
    BOOL topInvalid = _feedDrivingTop && (topMode != _feedTopMode || window != DKTopBarMotionContainerCurrent().window);
    if (state == UIGestureRecognizerStateCancelled || state == UIGestureRecognizerStateFailed
        || !window || !table.isScrollEnabled || dockInvalid || topInvalid) {
        [self cancelFeedPan:pan];
        return;
    }

    BOOL ended = state == UIGestureRecognizerStateEnded;
    CGPoint translation = [pan translationInView:window];
    translation.x -= _feedPanOrigin.x;
    translation.y -= _feedPanOrigin.y;
    CGFloat rawVelY = [pan velocityInView:window].y;
    if (_feedHasHandoffVel) {
        if (!ended && (fabs(rawVelY) < fabs(_feedHandoffVelY) * 0.45 || rawVelY * _feedHandoffVelY < 0.0)) {
            rawVelY = _feedHandoffVelY * 0.72 + rawVelY * 0.28;
        }
        _feedHasHandoffVel = NO;
        _feedHandoffVelY = 0.0;
    }
    CGFloat scrollDeltaY = table.contentOffset.y - _feedStartOffsetY;
    NSTimeInterval sampleTime = (_panTouch.window == window && _panTouch.timestamp > 0)
        ? _panTouch.timestamp : CACurrentMediaTime();

    DKFeedPanDecision dockDec = { DKFeedPanActionNone, _feedState.startedCompact, 0.0, 0.0, 0.0 };
    if (_feedDrivingDock) {
        if (_ttFeedUsesTikTok) {
            CGPoint liveLoc = [pan locationInView:window];
            DKCollapseDockUpdateTikTokDrag(_feedDockIsIns, translation.x, liveLoc.y,
                                           rawVelY, 0.0, sampleTime);
        } else {
            CGFloat dockShown = DKCollapseDockCurrentShown(_feedDockIsIns);
            dockDec = DKFeedPanStep(&_feedState, translation.x, translation.y, rawVelY, scrollDeltaY,
                                    dockShown, ended ? 1 : 0);
            if (ended) {
                dockDec = DKFeedDockEndDecision(&_feedState, dockDec, dockShown,
                                                _feedSide == DKTabBarCollapseSideSiriai);
            }
        }
    }
    DKFeedPanDecision topDec = { DKFeedPanActionNone, _topFeedState.startedCompact, 0.0, 0.0, 0.0 };
    if (_feedDrivingTop) {
        topDec = DKFeedPanStep(&_topFeedState, translation.x, translation.y, rawVelY, scrollDeltaY,
                               DKTopBarMotionCurrentShown(), ended ? 1 : 0);
        if (ended) {
            topDec = DKFeedDockEndDecision(&_topFeedState, topDec, DKTopBarMotionCurrentShown(),
                                           _feedTopMode == DKTopBarCollapseModeSiriai);
        }
    }

    if (ended && _feedDrivingDock && !_ttFeedUsesTikTok && _feedDrivingTop
        && _feedSide == DKTabBarCollapseSideSiriai && _feedTopMode == DKTopBarCollapseModeSiriai
        && _topFeedState.startedCompact == _feedState.startedCompact) {
        topDec = dockDec;
    }

    if (ended) {
        if (_feedDrivingDock && !_ttFeedUsesTikTok
            && (dockDec.action == DKFeedPanActionUpdate || dockDec.action == DKFeedPanActionCommit)) {
            DKFeedSubmitPanSample(&_feedState, (DKFeedPanDecision){ .action = DKFeedPanActionUpdate },
                                  _feedSide, _feedDockIsIns, translation, rawVelY, pan, window, _panTouch);
        }
        if (_feedDrivingTop && (topDec.action == DKFeedPanActionUpdate || topDec.action == DKFeedPanActionCommit)) {
            DKTopFeedSubmitPanSample(&_topFeedState, (DKFeedPanDecision){ .action = DKFeedPanActionUpdate },
                                     _feedTopMode, translation, rawVelY, pan, window, _panTouch);
        }
        BOOL dockCancel = _ttFeedUsesTikTok ? NO : (dockDec.action != DKFeedPanActionCommit);
        CGFloat dockVel = _ttFeedUsesTikTok ? rawVelY : (dockCancel ? rawVelY : (CGFloat)dockDec.releaseVelocityY);
        BOOL topCancel = (topDec.action != DKFeedPanActionCommit);
        CGFloat topVel = topCancel ? rawVelY : (CGFloat)topDec.releaseVelocityY;
        [self finishFeedPanDockCompact:(dockDec.targetCompact != 0) dockCancel:dockCancel dockVelocity:dockVel
                            topCompact:(topDec.targetCompact != 0) topCancel:topCancel topVelocity:topVel];
        return;
    }

    if (_feedDrivingDock && !_ttFeedUsesTikTok) {
        if (dockDec.action == DKFeedPanActionCancel || dockDec.action == DKFeedPanActionCommit) {
            BOOL dockIsIns = _feedDockIsIns;
            _feedDrivingDock = NO;
            DKCollapseDockEndFeedDrag(dockIsIns, dockDec.targetCompact != 0,
                                      dockDec.action == DKFeedPanActionCommit ? (CGFloat)dockDec.releaseVelocityY : 0.0,
                                      dockDec.action != DKFeedPanActionCommit);
        } else {
            DKFeedSubmitPanSample(&_feedState, dockDec, _feedSide, _feedDockIsIns, translation, rawVelY, pan, window, _panTouch);
        }
    }
    if (_feedDrivingTop) {
        if (topDec.action == DKFeedPanActionCancel || topDec.action == DKFeedPanActionCommit) {
            _feedDrivingTop = NO;
            DKTopBarMotionEndFeedDrag(topDec.targetCompact != 0,
                                      topDec.action == DKFeedPanActionCommit ? (CGFloat)topDec.releaseVelocityY : 0.0,
                                      topDec.action != DKFeedPanActionCommit);
        } else {
            DKTopFeedSubmitPanSample(&_topFeedState, topDec, _feedTopMode, translation, rawVelY, pan, window, _panTouch);
        }
    }
    if (!_feedDrivingDock && !_feedDrivingTop) {
        [self resetFeedGesture];
    }
}

- (void)handlePageFeedPan:(UIPanGestureRecognizer *)pan side:(DKTabBarCollapseSide)side {
    if ([self ignoreInvalidatedFeedPan:pan]) return;
    UIGestureRecognizerState state = pan.state;
    UIView *hostView = pan.view;
    UIWindow *window = hostView.window;
    DKTopBarCollapseMode topMode = DKTopBarCollapseResolvedMode();
    if (_feedPan && _feedPan != pan) {
        UIGestureRecognizerState activeState = _feedPan.state;
        if (activeState != UIGestureRecognizerStateBegan && activeState != UIGestureRecognizerStateChanged) {
            [self cancelFeedPan:_feedPan];
        } else {
            return;
        }
    }
    if (state == UIGestureRecognizerStateBegan) {
        if (!_pageTouchAllowed || !window || (_feedPan && _feedPan != pan)) return;
        if (_feedPan == pan) {
            [self finishFeedPanDockCompact:(_feedState.startedCompact != 0) dockCancel:YES dockVelocity:0.0
                                topCompact:(_topFeedState.startedCompact != 0) topCancel:YES topVelocity:0.0];
        }
        _feedPendingPan = pan;
        _feedPendingWindow = window;
        _feedSide = side;
        _feedTopMode = topMode;
        _feedStartOffsetY = _pageScrollView ? _pageScrollView.contentOffset.y : 0.0;
        _pageOuterStartOffsetY = _pageOuterScrollView ? _pageOuterScrollView.contentOffset.y : 0.0;
        _feedPendingFromChanged = NO;
    } else if (state == UIGestureRecognizerStateChanged
               && !_feedPan && !_feedPendingPan
               && _pageTouchAllowed && window) {
        _feedPendingPan = pan;
        _feedPendingWindow = window;
        _feedSide = side;
        _feedTopMode = topMode;
        _feedStartOffsetY = _pageScrollView ? _pageScrollView.contentOffset.y : 0.0;
        _pageOuterStartOffsetY = _pageOuterScrollView ? _pageOuterScrollView.contentOffset.y : 0.0;
        _feedPendingFromChanged = YES;
    }

    if (_feedPendingPan == pan) {
        BOOL dockIsIns = NO;
        UIView *host = DKCollapseActiveDockView(&dockIsIns);
        UIView *bar = host.superview;
        if ((state != UIGestureRecognizerStateBegan && state != UIGestureRecognizerStateChanged && state != UIGestureRecognizerStateEnded)
            || side != _feedSide || !window || window != _feedPendingWindow
            || !DKTabBarHostIsVisibleOnScreen(host, bar) || bar.window != window) {
            [self resetFeedGesture];
            return;
        }
        BOOL dockUsesTT = (side == DKTabBarCollapseSideFeed);
        BOOL caughtDock = NO;
        BOOL caughtTop = NO;
        CGPoint currentTranslation = [pan translationInView:window];
        CGPoint location = [pan locationInView:window];
        CGPoint origin = location;
        origin.x -= currentTranslation.x;
        origin.y -= currentTranslation.y;
        CGFloat ttStartY = location.y - (CGFloat)DKDockLimit(currentTranslation.y, -36.0, 36.0);
        BOOL driveDock = dockUsesTT
            ? DKCollapseDockBeginTikTokDrag(dockIsIns, ttStartY)
            : DKCollapseDockBeginFeedDrag(dockIsIns, origin, &caughtDock);
        BOOL driveTop = (topMode != DKTopBarCollapseModeOff)
            && DKTopBarMotionContainerCurrent().window == window
            && DKTopBarMotionBeginFeedDrag(origin, &caughtTop);
        if (!driveDock && !driveTop) {
            if (state == UIGestureRecognizerStateEnded) [self resetFeedGesture];
            return;
        }
        BOOL anyCaught = (driveDock && !dockUsesTT && caughtDock) || (driveTop && caughtTop);
        BOOL anchorOrigin = (state != UIGestureRecognizerStateEnded)
            && (anyCaught || (!dockUsesTT && _feedPendingFromChanged && fabs(currentTranslation.y) > DKFeedDragStroke));
        _feedPendingPan = nil;
        _feedPendingWindow = nil;
        _feedPendingFromChanged = NO;
        _feedPan = pan;
        _feedDrivingDock = driveDock;
        _feedDockIsIns = dockIsIns;
        _feedDrivingTop = driveTop;
        _ttFeedUsesTikTok = (driveDock && dockUsesTT);
        if (driveDock && !_ttFeedUsesTikTok) {
            BOOL startedCompact = DKCollapseDockIsCompact(dockIsIns);
            DKFeedPanReset(&_feedState, startedCompact ? 1 : 0, caughtDock ? 1 : 0,
                           DKCollapseDockCurrentShown(dockIsIns));
        }
        if (driveTop) {
            BOOL topStartedCompact = DKTopBarMotionIsCompact();
            BOOL coupledPagePair = (_feedSide == DKTabBarCollapseSideSiriai && _feedTopMode == DKTopBarCollapseModeSiriai);
            if (driveDock && !_ttFeedUsesTikTok && coupledPagePair && topStartedCompact == (_feedState.startedCompact != 0)) {
                _topFeedState = _feedState;
            } else {
                DKFeedPanReset(&_topFeedState, topStartedCompact ? 1 : 0, caughtTop ? 1 : 0,
                               DKTopBarMotionCurrentShown());
            }
        }
        if (anchorOrigin) {
            _feedPanOrigin = currentTranslation;
        } else if (state != UIGestureRecognizerStateEnded && fabs(currentTranslation.y) > (DKFeedDeadZone + 2.0)) {
            CGFloat keepY = copysign(DKFeedDeadZone + 2.0, currentTranslation.y);
            _feedPanOrigin = CGPointMake(0.0, currentTranslation.y - keepY);
        } else {
            _feedPanOrigin = CGPointZero;
        }
    }

    if (_feedPan != pan) {
        if (state == UIGestureRecognizerStateEnded
            || state == UIGestureRecognizerStateCancelled
            || state == UIGestureRecognizerStateFailed) {
            _pageTouchAllowed = NO;
            _pageScrollView = nil;
            _pageOuterScrollView = nil;
        }
        return;
    }

    UIView *host = _feedDockIsIns ? DKInstagramDockViewCurrent() : DKGlassBarHostCurrent();
    BOOL topInvalid = _feedDrivingTop && (topMode != _feedTopMode || window != DKTopBarMotionContainerCurrent().window);
    if (state == UIGestureRecognizerStateCancelled || state == UIGestureRecognizerStateFailed
        || side != _feedSide || !window || window != host.window || topInvalid) {
        [self cancelFeedPan:pan];
        return;
    }

    BOOL ended = state == UIGestureRecognizerStateEnded;
    CGPoint translation = [pan translationInView:window];
    translation.x -= _feedPanOrigin.x;
    translation.y -= _feedPanOrigin.y;
    CGFloat rawVelY = [pan velocityInView:window].y;
    CGFloat scrollDeltaY = 0.0;
    UIScrollView *primary = _pageScrollView;
    if (primary && primary.window == window) {
        scrollDeltaY = primary.contentOffset.y - _feedStartOffsetY;
    }
    UIScrollView *outer = _pageOuterScrollView;
    if (outer && outer.window == window) {
        CGFloat outerDelta = outer.contentOffset.y - _pageOuterStartOffsetY;
        if (fabs(outerDelta) > fabs(scrollDeltaY)) scrollDeltaY = outerDelta;
    }
    NSTimeInterval sampleTime = (_panTouch.window == window && _panTouch.timestamp > 0)
        ? _panTouch.timestamp : CACurrentMediaTime();

    DKFeedPanDecision dockDec = { DKFeedPanActionNone, _feedState.startedCompact, 0.0, 0.0, 0.0 };
    if (_feedDrivingDock) {
        if (_ttFeedUsesTikTok) {
            CGPoint liveLoc = [pan locationInView:window];
            DKCollapseDockUpdateTikTokDrag(_feedDockIsIns, translation.x, liveLoc.y,
                                           rawVelY, 0.0, sampleTime);
        } else {
            CGFloat dockShown = DKCollapseDockCurrentShown(_feedDockIsIns);
            dockDec = DKFeedPanStep(&_feedState, translation.x, translation.y, rawVelY, scrollDeltaY,
                                    dockShown, ended ? 1 : 0);
            if (ended) {
                dockDec = DKFeedDockEndDecision(&_feedState, dockDec, dockShown,
                                                _feedSide == DKTabBarCollapseSideSiriai);
            }
        }
    }
    DKFeedPanDecision topDec = { DKFeedPanActionNone, _topFeedState.startedCompact, 0.0, 0.0, 0.0 };
    if (_feedDrivingTop) {
        topDec = DKFeedPanStep(&_topFeedState, translation.x, translation.y, rawVelY, scrollDeltaY,
                               DKTopBarMotionCurrentShown(), ended ? 1 : 0);
        if (ended) {
            topDec = DKFeedDockEndDecision(&_topFeedState, topDec, DKTopBarMotionCurrentShown(),
                                           _feedTopMode == DKTopBarCollapseModeSiriai);
        }
    }

    if (ended && _feedDrivingDock && !_ttFeedUsesTikTok && _feedDrivingTop
        && _feedSide == DKTabBarCollapseSideSiriai && _feedTopMode == DKTopBarCollapseModeSiriai
        && _topFeedState.startedCompact == _feedState.startedCompact) {
        topDec = dockDec;
    }

    if (ended) {
        if (_feedDrivingDock && !_ttFeedUsesTikTok
            && (dockDec.action == DKFeedPanActionUpdate || dockDec.action == DKFeedPanActionCommit)) {
            DKFeedSubmitPanSample(&_feedState, (DKFeedPanDecision){ .action = DKFeedPanActionUpdate },
                                  _feedSide, _feedDockIsIns, translation, rawVelY, pan, window, _panTouch);
        }
        if (_feedDrivingTop && (topDec.action == DKFeedPanActionUpdate || topDec.action == DKFeedPanActionCommit)) {
            DKTopFeedSubmitPanSample(&_topFeedState, (DKFeedPanDecision){ .action = DKFeedPanActionUpdate },
                                     _feedTopMode, translation, rawVelY, pan, window, _panTouch);
        }
        BOOL dockCancel = _ttFeedUsesTikTok ? NO : (dockDec.action != DKFeedPanActionCommit);
        CGFloat dockVel = _ttFeedUsesTikTok ? rawVelY : (dockCancel ? rawVelY : (CGFloat)dockDec.releaseVelocityY);
        BOOL topCancel = (topDec.action != DKFeedPanActionCommit);
        CGFloat topVel = topCancel ? rawVelY : (CGFloat)topDec.releaseVelocityY;
        [self finishFeedPanDockCompact:(dockDec.targetCompact != 0) dockCancel:dockCancel dockVelocity:dockVel
                            topCompact:(topDec.targetCompact != 0) topCancel:topCancel topVelocity:topVel];
        return;
    }

    if (_feedDrivingDock && !_ttFeedUsesTikTok) {
        if (dockDec.action == DKFeedPanActionCancel || dockDec.action == DKFeedPanActionCommit) {
            BOOL dockIsIns = _feedDockIsIns;
            _feedDrivingDock = NO;
            DKCollapseDockEndFeedDrag(dockIsIns, dockDec.targetCompact != 0,
                                      dockDec.action == DKFeedPanActionCommit ? (CGFloat)dockDec.releaseVelocityY : 0.0,
                                      dockDec.action != DKFeedPanActionCommit);
        } else {
            DKFeedSubmitPanSample(&_feedState, dockDec, _feedSide, _feedDockIsIns, translation, rawVelY, pan, window, _panTouch);
        }
    }
    if (_feedDrivingTop) {
        if (topDec.action == DKFeedPanActionCancel || topDec.action == DKFeedPanActionCommit) {
            _feedDrivingTop = NO;
            DKTopBarMotionEndFeedDrag(topDec.targetCompact != 0,
                                      topDec.action == DKFeedPanActionCommit ? (CGFloat)topDec.releaseVelocityY : 0.0,
                                      topDec.action != DKFeedPanActionCommit);
        } else {
            DKTopFeedSubmitPanSample(&_topFeedState, topDec, _feedTopMode, translation, rawVelY, pan, window, _panTouch);
        }
    }
    if (!_feedDrivingDock && !_feedDrivingTop) {
        [self resetFeedGesture];
    }
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    DKTabBarCollapseSide side = DKTabBarCollapseCurrentSide();
    if (side == DKTabBarCollapseSideOff) return;
    if (DKTabBarCollapseUsesFeedMotion(side)) {
        [self handlePageFeedPan:pan side:side];
        return;
    }
    if (pan.state == UIGestureRecognizerStateBegan) _fired = NO;
    BOOL ended = pan.state == UIGestureRecognizerStateEnded;
    if ((pan.state != UIGestureRecognizerStateChanged && !ended) || _fired) return;

    CGPoint translation = [pan translationInView:pan.view];
    if (fabs(translation.y) <= fabs(translation.x)) return;
    // 短促快滑移动距离不够也能翻页，松手时把速度折算成距离。
    if (ended) translation.y += [pan velocityInView:pan.view].y * kDKFlickProjection;
    BOOL isAppleNative = DKTabBarCollapseUsesAppleNative(side);
    CGFloat collapseThreshold = isAppleNative ? 36.0 : kDKCollapseDistance;
    if (translation.y <= -collapseThreshold) {
        _fired = YES;
        if (isAppleNative) DKTabBarAppleNativeSetMinimized(YES);
        else DKGlassTabBarSetCollapsed(YES);
    } else if (translation.y >= kDKExpandDistance) {
        _fired = YES;
        if (isAppleNative) DKTabBarAppleNativeSetMinimized(NO);
        else DKGlassTabBarSetCollapsed(NO);
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    DKTabBarCollapseSide side = DKTabBarCollapseCurrentSide();
    if (side == DKTabBarCollapseSideOff) return NO;
    BOOL dockIsIns = NO;
    UIView *host = DKCollapseActiveDockView(&dockIsIns);
    UIView *bar = host.superview;
    if (!bar.window || bar.isHidden || bar.alpha < 0.01 || [touch.view isDescendantOfView:bar]) return NO;
    UIView *plusKey = DKGlassPlusKeyCurrent();
    if (plusKey && [touch.view isDescendantOfView:plusKey]) return NO;
    UIView *topBar = DKTopBarMotionIsActive() ? DKTopBarMotionContainerCurrent() : nil;
    if (topBar && [touch.view isDescendantOfView:topBar]) return NO;
    UIView *insTopBar = DKInstagramTopBarContainerCurrent();
    if (insTopBar && [touch.view isDescendantOfView:insTopBar]) return NO;
    if (DKInsPlayerControlsOwnsView(touch.view)) return NO;

    if (!DKTabBarCollapseUsesFeedMotion(side)) {
        if (dockIsIns && !DKTabBarCollapseUsesAppleNative(side)) return NO;
        for (UIView *view = touch.view; view; view = view.superview) {
            if (![view isKindOfClass:UIScrollView.class]) continue;
            if (DKTabBarScrollViewIsVerticalCandidate((UIScrollView *)view)) return YES;
        }
        return NO;
    }

    [self reconcileStaleFeedPan];
    if (_feedPan || _feedPendingPan) return NO;

    UITabBarController *tabController = DKTabBarControllerForView(gestureRecognizer.view ?: bar);
    UIScrollView *primary = nil;
    UIScrollView *outer = nil;
    CGPoint locationInWindow = [touch locationInView:bar.window];
    DKTabBarPageTouchRoute route = DKTabBarClassifyPageTouch(
        tabController, host, bar, plusKey, touch.view, locationInWindow,
        ^BOOL(UITableView *table) {
            static Class feedTableClass;
            static dispatch_once_t once;
            dispatch_once(&once, ^{ feedTableClass = NSClassFromString(@"AWEFeedTableView"); });
            if (!feedTableClass || ![table isKindOfClass:feedTableClass]) return NO;
            BOOL waiting = NO;
            return DKVideoFeedTableIsSelectedRoot(table, &waiting) || waiting;
        },
        &primary, &outer);
    if (route != DKTabBarPageTouchRouteIgnore) _panTouch = touch;
    if (route == DKTabBarPageTouchRouteNativeFeedTable && !_contact && touch.type == UITouchTypeDirect) {
        UITableView *table = (id)DKFeedTableForView(touch.view);
        // A progress strip, button or inner carousel keeps its native touch.
        UIView *view = touch.view;
        while (view && view != table && ![view isKindOfClass:UIControl.class]
               && ![view isKindOfClass:UIScrollView.class]
               && ![view isKindOfClass:%c(AWEFeedProgressSlider)]
               && ![view isKindOfClass:%c(AWEDPlayerProgressContainerView)]
               && ![view isKindOfClass:%c(AWEStoryProgressContainerView)]
               && !DKInsPlayerControlsOwnsView(view)) view = view.superview;
        if (table && view == table && table.scrollEnabled
            && (DKCollapseDockFeedReady(dockIsIns) || DKTopBarMotionFeedReady())) {
            _contact = touch;
            _panTouch = touch;
            _contactTable = table;
            _contactOrigin = locationInWindow;
            _contactLastSampleTime = touch.timestamp;
        }
    }
    if (route != DKTabBarPageTouchRoutePageScroll && route != DKTabBarPageTouchRoutePageBody) {
        _pageTouchAllowed = NO;
        _pageScrollView = nil;
        _pageOuterScrollView = nil;
        return NO;
    }
    _pageTouchAllowed = YES;
    _pageScrollView = primary;
    _pageOuterScrollView = outer;
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}

@end

static DKTabBarCollapsePanTarget *gPanTarget = nil;
static UIPanGestureRecognizer *gPan = nil;

void DKTabBarCollapseAttach(UIView *view) {
    DKTabBarCollapseSide side = DKTabBarCollapseCurrentSide();
    if (!view || side == DKTabBarCollapseSideOff || gPan.view == view) return;
    if (!gPan) {
        if (!gPanTarget) gPanTarget = [[DKTabBarCollapsePanTarget alloc] init];
        gPan = [[UIPanGestureRecognizer alloc] initWithTarget:gPanTarget action:@selector(handlePan:)];
        gPan.delegate = gPanTarget;
        gPan.maximumNumberOfTouches = 1;
        gPan.cancelsTouchesInView = NO;
        gPan.delaysTouchesBegan = NO;
        gPan.delaysTouchesEnded = NO;
    }
    [view addGestureRecognizer:gPan];
}

void DKTabBarCollapseDetach(void) {
    DKTabBarCollapseResetFeedGesture();
    [gPan.view removeGestureRecognizer:gPan];
}

void DKTabBarCollapseResetFeedGesture(void) {
    [gPanTarget resetFeedGesture];
}

BOOL DKTabBarCollapseHasActiveFeedPan(void) {
    return gPanTarget && [gPanTarget hasActiveFeedPan];
}

void DKTabBarCollapseObserveContact(UIWindow *window, NSSet<UITouch *> *windowTouches) {
    if (!gPanTarget) {
        if (!DKInstagramTopBarAutoHideActive() && !DKGlassTabBarFeedReady()
            && !DKInstagramDockFeedReady() && !DKTopBarMotionFeedReady()) return;
        gPanTarget = [[DKTabBarCollapsePanTarget alloc] init];
    }
    [gPanTarget observeContactInWindow:window touches:windowTouches];
}

#pragma mark - Hook

static char kDKFeedPanAttachedKey;

@interface AWEFeedTableViewController (DKColdStartScroll)
- (BOOL)isColdStartPlay;
- (void)setScrollEnabled:(BOOL)enabled;
@end

static void DKTabBarCollapseEnsureFeedPan(AWEFeedTableView *table, BOOL forceReattach) {
    UIPanGestureRecognizer *pan = table.panGestureRecognizer;
    if (!pan) return;
    if (table.window) {
        if (!gPanTarget) gPanTarget = [[DKTabBarCollapsePanTarget alloc] init];
        if (!forceReattach && objc_getAssociatedObject(pan, &kDKFeedPanAttachedKey)) return;
        [pan removeTarget:gPanTarget action:@selector(handleFeedPan:)];
        [pan addTarget:gPanTarget action:@selector(handleFeedPan:)];
        objc_setAssociatedObject(pan, &kDKFeedPanAttachedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        objc_setAssociatedObject(pan, &kDKFeedPanAttachedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (gPanTarget) {
            [pan removeTarget:gPanTarget action:@selector(handleFeedPan:)];
            [gPanTarget cancelFeedPan:pan];
        }
    }
}

%group DKTabBarCollapseFeedHooks

%hook AWEFeedTableView

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = %orig;
    // A drag in another feed must not disable the first-touch repair on this table.
    // Once this table has actually scrolled, respect the host's subsequent locks.
    if (!hit || self.scrollEnabled || event.type != UIEventTypeTouches
        || objc_getAssociatedObject(self, &kDKFeedHasDragged)
        || !DKInstagramStyleEnabled() || !DKFilterCurrentConfig().removeAds) return hit;
    AWEFeedTableViewController *owner = (id)self.delegate;
    BOOL waiting = NO;
    if ([owner isKindOfClass:%c(AWEFeedTableViewController)] && owner.tableView == self
        && [owner respondsToSelector:@selector(isColdStartPlay)] && [owner isColdStartPlay]
        && [owner respondsToSelector:@selector(setScrollEnabled:)]
        && self.contentSize.height > CGRectGetHeight(self.bounds) && !self.dragging && !self.decelerating
        && !DKVideoSwitchSpeedIsAnimatingTable(self)
        && DKVideoFeedTableIsSelectedRoot(self, &waiting)
        && !DKFeedHorizontalTouchIsExcluded(hit, self.window)) {
        gDKColdDisabledHits++;
        [owner setScrollEnabled:YES];
        gDKColdScrollRecovered = self.scrollEnabled;
    }
    return hit;
}

- (void)didMoveToWindow {
    %orig;
    DKTabBarCollapseEnsureFeedPan(self, YES);
}

- (void)layoutSubviews {
    %orig;
    if (self.window) DKTabBarCollapseEnsureFeedPan(self, NO);
}

%end

%end

%group DKTabBarCollapseHooks

// 收缩后只有圆键接收触摸，其余位置交给底栏下方的内容。圆键可能在 UITabBar 之外，直接问它。
%hook AWENormalModeTabBar

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.isHidden || !self.userInteractionEnabled || self.alpha < 0.01) return nil;
    for (UIView *ancestor = self.superview; ancestor; ancestor = ancestor.superview) {
        if (ancestor.isHidden || ancestor.alpha < 0.01) return nil;
    }
    if (DKSmartCleanChromeIsHidden(self)) return nil;
    UIView *circle = DKInstagramBottomDockActive()
        ? DKInstagramDockCollapsedHitView() : DKGlassTabBarCollapsedHitView();
    if (circle) return [circle hitTest:[self convertPoint:point toView:circle] withEvent:event];
    if (!DKGlassTabBarFeedAllowsHit(self, point)) return DKProgressOffsetDockHitTest(self, point, event);
    return %orig;
}

%end

%hook _TtC5UIKit20_UITabBarPlatterView

// 收缩底板的尺寸与位置由 UIKit 按内部常量写入，这里换成实际值，系统形变以它为终点。
- (void)setBounds:(CGRect)bounds {
    if (self == DKGlassTabBarCollapsePlatter()) {
        bounds.size = DKGlassTabBarCollapseFrame().size;
    } else if (self == DKInstagramDockCollapsePlatter()) {
        bounds.size = DKInstagramDockCollapseFrame().size;
    }
    %orig(bounds);
}

- (void)setCenter:(CGPoint)center {
    if (self == DKGlassTabBarCollapsePlatter()) {
        CGRect frame = DKGlassTabBarCollapseFrame();
        center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    } else if (self == DKInstagramDockCollapsePlatter()) {
        CGRect frame = DKInstagramDockCollapseFrame();
        center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    }
    %orig(center);
}

- (void)setFrame:(CGRect)frame {
    if (self == DKGlassTabBarCollapsePlatter()) {
        %orig(DKGlassTabBarCollapseFrame());
    } else if (self == DKInstagramDockCollapsePlatter()) {
        %orig(DKInstagramDockCollapseFrame());
    } else {
        %orig(frame);
    }
}

// 系统展开时先显示胶囊再开始形变，收缩过程不会显示胶囊。
- (void)setHidden:(BOOL)hidden {
    %orig;
    if (!hidden) {
        DKGlassTabBarPlatterDidShow(self);
        DKInstagramDockPlatterDidShow(self);
    }
}

%end

%end

#pragma mark - 设置项注册

%ctor {
    DKSettingsRegister(DKKeyGlassTabBarCollapse, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyGlassTabBarCollapse, @"动态收缩底栏",
                                                 @[ @"关闭", @"左侧", @"右侧", @"中间", @"tiktok交互", @"Siriai交互", @"Apple 原生交互" ]);
        DKSettingsOnChange(item, ^{
            if (DKTabBarCollapseCurrentSide() == DKTabBarCollapseSideOff) {
                DKTabBarCollapseDetach();
            }
            DKTabBarAppleNativeRefresh();
            DKGlassTabBarRefresh();
            DKInstagramDockRefresh();
            DKTopBarMotionRefresh();
            DKHDRRebind();
        });
        return DKSettingsWithInfo(item,
            @"左侧、右侧和中间使用系统圆键，略微下滑或点击圆键展开。"
            @"tiktok交互采用无极跟手液态玻璃物理，缩放与文字均随手指上下滑动连续无极调节并即时换向；Siriai 交互上滑收起为细线、下拉或横拉平滑展开。"
            @"Apple 原生交互通过 iOS 26+ 原生 UITabBarController(OnScrollDown) 宿主驱动系统级液态玻璃滚动收缩与点击圆键展开（悬浮玻璃底栏与 Instagram 风格底栏均支持）。"
            @"需开启「悬浮玻璃底栏」或「Instagram风」，仅 iPhone 可用。");
    });

    %init(DKTabBarCollapseFeedHooks);
    if (DKCollapseSupported()) {
        %init(DKTabBarCollapseHooks);
    }
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *note) {
        if (gPanTarget && [gPanTarget hasActiveFeedPan]) {
            [gPanTarget resetFeedGesture];
        }
        DKGlassTabBarReconcileFeedIdle(NO);
        DKInstagramDockReconcileIdle(NO);
        DKTopBarMotionReconcileIdle(NO);
        DKInstagramTopBarReconcileIdle(NO);
    }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *note) {
        [gPanTarget reconcileStaleFeedPan];
        BOOL active = gPanTarget && [gPanTarget hasActiveFeedPan];
        DKGlassTabBarReconcileFeedIdle(active);
        DKInstagramDockReconcileIdle(active);
        DKTopBarMotionReconcileIdle(active);
        DKInstagramTopBarReconcileIdle(active);
    }];
}
