//
//  DKTabBarCollapse.xm
//  功能：底栏动态收缩 —— 上下滑判定、收缩后的点击穿透与设置项。
//  系统圆键和两种视频流动效的尺寸由 DKGlassTabBar.xm 应用。
//

#import "DKTabBarCollapse.h"
#import "DKSmartCleanChrome.h"
#import "DKTabBarPagePan.h"
#import "DKGlassTabBar.h"
#import "DKSiriaiDockMotion.h"
#import "DKGlassGuard.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DKVideoFeedTable.h"
#import "DKProgressOffset.h"
#import "DouyinHeaders.h"
#import <objc/runtime.h>

@interface _TtC5UIKit20_UITabBarPlatterView : UIView
@end

// 系统圆键档位阈值：上滑累计到这个距离收缩，下滑累计到这个距离展开。
static const CGFloat kDKCollapseDistance = 48.0;
static const CGFloat kDKExpandDistance = 12.0;
static const CGFloat kDKFlickProjection = 0.1;

static BOOL DKCollapseSupported(void) {
    return DKGlassOSAvailable() && UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone;
}

DKTabBarCollapseSide DKTabBarCollapseCurrentSide(void) {
    if (!DKCollapseSupported()) return DKTabBarCollapseSideOff;
    NSInteger value = DKPrefInteger(DKKeyGlassTabBarCollapse);
    if (value >= DKTabBarCollapseSideLeft && value <= DKTabBarCollapseSideSiriai) {
        return (DKTabBarCollapseSide)value;
    }
    return DKTabBarCollapseSideOff;
}

#pragma mark - 上下滑判定

static BOOL DKFeedCanTrackTable(UITableView *table, BOOL *waitingForMount) {
    UIView *host = DKGlassBarHostCurrent();
    *waitingForMount = NO;
    if (!table.window || !table.isScrollEnabled
        || (host.window && table.window != host.window)) return NO;
    for (UIView *view = host.window ? host : nil; view; view = view.superview) {
        if (view.isHidden || view.alpha <= 0.01) return NO;
    }
    if (!DKVideoFeedTableIsSelectedRoot(table, waitingForMount)) return NO;
    *waitingForMount = !host.window || !DKGlassTabBarFeedReady();
    return !*waitingForMount;
}

static void DKFeedSubmitPanSample(DKFeedPanState *state, DKFeedPanDecision decision, DKTabBarCollapseSide side,
                                  CGPoint translation, CGFloat velocity, UIPanGestureRecognizer *pan, UIWindow *window,
                                  UITouch *touch) {
    BOOL macro = decision.action == DKFeedPanActionUpdate;
    if (!macro && !DKFeedVerticalContact(translation.x, translation.y)
        && (fabs(translation.x) >= 0.12 || fabs(translation.y) >= 0.12)) return;
    CGFloat target = macro ? DKFeedDockTrackingTarget(state, side == DKTabBarCollapseSideSiriai) : state->anchorProgress;
    NSTimeInterval sampledAt = touch.window == window && touch.timestamp > 0 ? touch.timestamp : CACurrentMediaTime();
    DKGlassTabBarUpdateFeedDragMotion(target, translation.y, velocity, [pan locationInView:window].x, sampledAt);
}

// 圆键档位与非视频流根页（消息、个人主页、商城、双列流等）使用旁听手势；
// 首页/朋友原生视频流直接读取 AWEFeedTableView 原生拖动，两者严格互斥避免双触发。
@interface DKTabBarCollapsePanTarget : NSObject <UIGestureRecognizerDelegate>
- (void)resetFeedGesture;
- (void)reconcileStaleFeedPan;
- (BOOL)hasActiveFeedPan;
- (void)handleFeedPan:(UIPanGestureRecognizer *)pan;
- (void)cancelFeedPan:(UIPanGestureRecognizer *)pan;
- (void)observeContactInWindow:(UIWindow *)window event:(UIEvent *)event;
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
    DKFeedPanState _feedState;
    CGPoint _feedPanOrigin;
    CGFloat _feedStartOffsetY;
    CGFloat _pageOuterStartOffsetY;
    BOOL _pageTouchAllowed;
    BOOL _feedPendingFromChanged;
    __weak UITouch *_contact;
    __weak UITouch *_panTouch;
    __weak UITableView *_contactTable;
    CGPoint _contactOrigin;
    NSTimeInterval _contactTime;
    CGFloat _contactProgress;
    BOOL _contactDriving, _contactCaught;
}

- (void)endContact {
    BOOL release = _contactDriving;
    _contactDriving = _contactCaught = NO;
    _contact = nil;
    _contactTable = nil;
    if (release) DKGlassTabBarEndFeedDrag(DKGlassTabBarFeedCompact(), 0, YES);
}

- (void)observeContactInWindow:(UIWindow *)window event:(UIEvent *)event {
    UITouch *touch = _contact;
    if (!touch) {
        if (_contactDriving) [self endContact];
        return;
    }
    if (event.type != UIEventTypeTouches || (touch.window != window && _contactTable.window != window)) return;
    UITableView *table = _contactTable;
    if (touch.phase == UITouchPhaseEnded || touch.phase == UITouchPhaseCancelled
        || table.window != window || [event touchesForWindow:window].count != 1 || !DKGlassTabBarFeedReady()) {
        [self endContact];
        return;
    }
    UIGestureRecognizerState state = table.panGestureRecognizer.state;
    if (state == UIGestureRecognizerStateBegan || state == UIGestureRecognizerStateChanged) return;
    if (state != UIGestureRecognizerStatePossible) { [self endContact]; return; }
    if (touch.phase != UITouchPhaseMoved || touch.timestamp <= _contactTime) return;
    CGPoint point = [touch locationInView:window];
    CGFloat dx = point.x - _contactOrigin.x, dy = point.y - _contactOrigin.y;
    if (fabs(dx) > 3 && !DKFeedVerticalContact(dx, dy)) { [self endContact]; return; }
    if (!_contactDriving && !DKFeedVerticalContact(dx, dy)) return;
    for (UIGestureRecognizer *gesture in touch.gestureRecognizers) {
        if (gesture.state == UIGestureRecognizerStateBegan || gesture.state == UIGestureRecognizerStateChanged) {
            [self endContact];
            return;
        }
    }
    if (!_contactDriving) {
        if (!DKGlassTabBarBeginFeedDrag(_contactOrigin, &_contactCaught)) return;
        _contactDriving = YES;
        _contactProgress = DKGlassTabBarCurrentFeedShown();
    }
    CGFloat velocity = (point.y - [touch previousLocationInView:window].y) / (touch.timestamp - _contactTime);
    _contactTime = touch.timestamp;
    // Only load the material here. The table's pan owns paging, release
    // intent and any permanent change of Dock endpoint.
    DKGlassTabBarUpdateFeedDragMotion(_contactProgress, dy, velocity, point.x, touch.timestamp);
}

- (void)resetFeedGesture {
    [self endContact];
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
    _feedState = (DKFeedPanState){0};
    _feedPanOrigin = CGPointZero;
    _feedStartOffsetY = 0;
    _pageOuterStartOffsetY = 0;
}

- (BOOL)ignoreInvalidatedFeedPan:(UIPanGestureRecognizer *)pan {
    if (_invalidatedFeedPan != pan) return NO;
    if (pan.state != UIGestureRecognizerStateBegan) return YES;
    _invalidatedFeedPan = nil;
    return NO;
}

- (BOOL)hasActiveFeedPan {
    if (_contactDriving && _contact) return YES;
    UIPanGestureRecognizer *pan = _feedPan;
    if (!pan) return NO;
    UIGestureRecognizerState state = pan.state;
    return state == UIGestureRecognizerStateBegan || state == UIGestureRecognizerStateChanged;
}

- (void)reconcileStaleFeedPan {
    if (_contactDriving && !_contact) [self endContact];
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

- (void)finishFeedPanCompact:(BOOL)compact cancelReturn:(BOOL)cancelReturn velocity:(CGFloat)velocityY {
    [self resetFeedGesture];
    DKGlassTabBarEndFeedDrag(compact, velocityY, cancelReturn);
}

- (void)cancelFeedPan:(UIPanGestureRecognizer *)pan {
    if (pan == _contactTable.panGestureRecognizer) [self endContact];
    if (_feedPendingPan == pan) [self resetFeedGesture];
    if (_feedPan != pan) return;
    [self finishFeedPanCompact:(_feedState.startedCompact != 0) cancelReturn:YES velocity:0.0];
}

- (void)handleFeedPan:(UIPanGestureRecognizer *)pan {
    if ([self ignoreInvalidatedFeedPan:pan]) return;
    UITableView *table = (UITableView *)pan.view;
    UIGestureRecognizerState state = pan.state;
    DKTabBarCollapseSide side = DKTabBarCollapseCurrentSide();
    // 清理陈旧的跨页/后台挂起残留手势，防止阻塞当前视频表的首次滑动。
    if (_feedPan && _feedPan != pan) {
        UIGestureRecognizerState activeState = _feedPan.state;
        if (activeState != UIGestureRecognizerStateBegan && activeState != UIGestureRecognizerStateChanged) {
            [self cancelFeedPan:_feedPan];
        }
    }
    if (state == UIGestureRecognizerStateBegan) {
        if (!DKTabBarCollapseUsesFeedMotion(side) || (_feedPan && _feedPan != pan)) return;
        if (_feedPan == pan) {
            [self finishFeedPanCompact:(_feedState.startedCompact != 0) cancelReturn:YES velocity:0.0];
        }
        _feedPendingPan = pan;
        _feedPendingWindow = table.window;
        _feedSide = side;
        _feedStartOffsetY = table.contentOffset.y;
        _feedPendingFromChanged = NO;
    } else if (state == UIGestureRecognizerStateChanged
               && !_feedPan && !_feedPendingPan
               && DKTabBarCollapseUsesFeedMotion(side) && table.window) {
        // 起手事件被冷启动挂载或瞬态重置打断时，在同一次拖动的 Changed 帧自动接续。
        _feedPendingPan = pan;
        _feedPendingWindow = table.window;
        _feedSide = side;
        _feedStartOffsetY = table.contentOffset.y;
        _feedPendingFromChanged = YES;
    }
    if (_feedPendingPan == pan) {
        if ((state != UIGestureRecognizerStateBegan && state != UIGestureRecognizerStateChanged && state != UIGestureRecognizerStateEnded)
            || side != _feedSide || table.window != _feedPendingWindow) {
            [self resetFeedGesture];
            return;
        }
        BOOL waitingForMount = NO;
        if (!DKFeedCanTrackTable(table, &waitingForMount)) {
            if (state == UIGestureRecognizerStateEnded) [self resetFeedGesture];
            return;
        }
        // 起手时页面或玻璃尚未挂好，可由同一原生拖动的 Changed/Ended 接续；接手正在运行的弹簧时不断帧。
        BOOL handoff = _contactDriving && _contactTable == table;
        if (!handoff) [self endContact];
        BOOL caughtMotion = handoff && _contactCaught;
        CGPoint currentTranslation = [pan translationInView:table.window];
        CGPoint location = [pan locationInView:table.window];
        CGPoint origin = location;
        origin.x -= currentTranslation.x;
        origin.y -= currentTranslation.y;
        if (!handoff && !DKGlassTabBarBeginFeedDrag(origin, &caughtMotion)) {
            if (state == UIGestureRecognizerStateEnded) [self resetFeedGesture];
            return;
        }
        BOOL anchorOrigin = (state != UIGestureRecognizerStateEnded)
            && (caughtMotion || (_feedPendingFromChanged && fabs(currentTranslation.y) > DKFeedDragStroke));
        _feedPendingPan = nil;
        _feedPendingWindow = nil;
        _feedPendingFromChanged = NO;
        _feedPan = pan;
        DKGlassTabBarSetFeedPaging(table, YES);
        BOOL startedCompact = DKGlassTabBarFeedCompact();
        DKFeedPanReset(&_feedState, startedCompact ? 1 : 0, caughtMotion ? 1 : 0,
                       DKGlassTabBarCurrentFeedShown());
        _feedPanOrigin = anchorOrigin ? currentTranslation : CGPointZero;
        if (handoff) {
            _feedPanOrigin = CGPointMake(currentTranslation.x - (location.x - _contactOrigin.x),
                                         currentTranslation.y - (location.y - _contactOrigin.y));
            _contactDriving = NO; // same spring, now owned by the native pan
        }
        [self endContact];
    }

    if (_feedPan != pan) return;
    // 起手已检查当前根表。切页、原生覆盖和视图离窗会走重置入口，不在每帧遍历控制器。
    UIWindow *window = table.window;
    if (state == UIGestureRecognizerStateCancelled || state == UIGestureRecognizerStateFailed
        || side != _feedSide || !window || window != DKGlassBarHostCurrent().window || !table.isScrollEnabled) {
        [self cancelFeedPan:pan];
        return;
    }

    BOOL ended = state == UIGestureRecognizerStateEnded;
    CGPoint translation = [pan translationInView:window];
    translation.x -= _feedPanOrigin.x;
    translation.y -= _feedPanOrigin.y;
    CGFloat rawVelY = [pan velocityInView:window].y;
    CGFloat scrollDeltaY = table.contentOffset.y - _feedStartOffsetY;
    DKFeedPanDecision decision = DKFeedPanStep(&_feedState,
        translation.x, translation.y, rawVelY, scrollDeltaY,
        DKGlassTabBarCurrentFeedShown(), ended ? 1 : 0);
    if (ended) decision = DKFeedDockEndDecision(&_feedState, decision, DKGlassTabBarCurrentFeedShown(),
                                                _feedSide == DKTabBarCollapseSideSiriai);
    switch (decision.action) {
        case DKFeedPanActionNone:
        case DKFeedPanActionUpdate:
            DKFeedSubmitPanSample(&_feedState, decision, _feedSide, translation, rawVelY, pan, window, _panTouch);
            break;
        case DKFeedPanActionCancel:
            [self finishFeedPanCompact:(decision.targetCompact != 0) cancelReturn:YES velocity:(ended ? rawVelY : 0.0)];
            break;
        case DKFeedPanActionCommit:
            [self finishFeedPanCompact:(decision.targetCompact != 0) cancelReturn:NO velocity:(CGFloat)decision.releaseVelocityY];
            break;
    }
}

- (void)handlePageFeedPan:(UIPanGestureRecognizer *)pan side:(DKTabBarCollapseSide)side {
    if ([self ignoreInvalidatedFeedPan:pan]) return;
    UIGestureRecognizerState state = pan.state;
    UIView *hostView = pan.view;
    UIWindow *window = hostView.window;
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
            [self finishFeedPanCompact:(_feedState.startedCompact != 0) cancelReturn:YES velocity:0.0];
        }
        _feedPendingPan = pan;
        _feedPendingWindow = window;
        _feedSide = side;
        _feedStartOffsetY = _pageScrollView ? _pageScrollView.contentOffset.y : 0.0;
        _pageOuterStartOffsetY = _pageOuterScrollView ? _pageOuterScrollView.contentOffset.y : 0.0;
        _feedPendingFromChanged = NO;
    } else if (state == UIGestureRecognizerStateChanged
               && !_feedPan && !_feedPendingPan
               && _pageTouchAllowed && window) {
        _feedPendingPan = pan;
        _feedPendingWindow = window;
        _feedSide = side;
        _feedStartOffsetY = _pageScrollView ? _pageScrollView.contentOffset.y : 0.0;
        _pageOuterStartOffsetY = _pageOuterScrollView ? _pageOuterScrollView.contentOffset.y : 0.0;
        _feedPendingFromChanged = YES;
    }

    if (_feedPendingPan == pan) {
        UIView *host = DKGlassBarHostCurrent();
        UIView *bar = host.superview;
        if ((state != UIGestureRecognizerStateBegan && state != UIGestureRecognizerStateChanged && state != UIGestureRecognizerStateEnded)
            || side != _feedSide || !window || window != _feedPendingWindow
            || !DKTabBarHostIsVisibleOnScreen(host, bar) || bar.window != window) {
            [self resetFeedGesture];
            return;
        }
        BOOL caughtMotion = NO;
        CGPoint currentTranslation = [pan translationInView:window];
        CGPoint origin = [pan locationInView:window];
        origin.x -= currentTranslation.x;
        origin.y -= currentTranslation.y;
        if (!DKGlassTabBarBeginFeedDrag(origin, &caughtMotion)) {
            if (state == UIGestureRecognizerStateEnded) [self resetFeedGesture];
            return;
        }
        BOOL anchorOrigin = (state != UIGestureRecognizerStateEnded)
            && (caughtMotion || (_feedPendingFromChanged && fabs(currentTranslation.y) > DKFeedDragStroke));
        _feedPendingPan = nil;
        _feedPendingWindow = nil;
        _feedPendingFromChanged = NO;
        _feedPan = pan;
        BOOL startedCompact = DKGlassTabBarFeedCompact();
        DKFeedPanReset(&_feedState, startedCompact ? 1 : 0, caughtMotion ? 1 : 0,
                       DKGlassTabBarCurrentFeedShown());
        _feedPanOrigin = anchorOrigin ? currentTranslation : CGPointZero;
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

    UIView *host = DKGlassBarHostCurrent();
    if (state == UIGestureRecognizerStateCancelled || state == UIGestureRecognizerStateFailed
        || side != _feedSide || !window || window != host.window) {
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

    DKFeedPanDecision decision = DKFeedPanStep(&_feedState,
        translation.x, translation.y, rawVelY, scrollDeltaY,
        DKGlassTabBarCurrentFeedShown(), ended ? 1 : 0);
    if (ended) decision = DKFeedDockEndDecision(&_feedState, decision, DKGlassTabBarCurrentFeedShown(),
                                                _feedSide == DKTabBarCollapseSideSiriai);
    switch (decision.action) {
        case DKFeedPanActionNone:
        case DKFeedPanActionUpdate:
            DKFeedSubmitPanSample(&_feedState, decision, _feedSide, translation, rawVelY, pan, window, _panTouch);
            break;
        case DKFeedPanActionCancel:
            [self finishFeedPanCompact:(decision.targetCompact != 0) cancelReturn:YES velocity:(ended ? rawVelY : 0.0)];
            break;
        case DKFeedPanActionCommit:
            [self finishFeedPanCompact:(decision.targetCompact != 0) cancelReturn:NO velocity:(CGFloat)decision.releaseVelocityY];
            break;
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
    if (translation.y <= -kDKCollapseDistance) {
        _fired = YES;
        DKGlassTabBarSetCollapsed(YES);
    } else if (translation.y >= kDKExpandDistance) {
        _fired = YES;
        DKGlassTabBarSetCollapsed(NO);
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    DKTabBarCollapseSide side = DKTabBarCollapseCurrentSide();
    if (side == DKTabBarCollapseSideOff) return NO;
    UIView *host = DKGlassBarHostCurrent();
    UIView *bar = host.superview;
    if (!bar.window || bar.isHidden || bar.alpha < 0.01 || [touch.view isDescendantOfView:bar]) return NO;
    UIView *plusKey = DKGlassPlusKeyCurrent();
    if (plusKey && [touch.view isDescendantOfView:plusKey]) return NO;

    if (!DKTabBarCollapseUsesFeedMotion(side)) {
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
               && ![view isKindOfClass:%c(AWEStoryProgressContainerView)]) view = view.superview;
        if (table && view == table && table.scrollEnabled && DKGlassTabBarFeedReady()) {
            _contact = touch;
            _contactTable = table;
            _contactOrigin = locationInWindow;
            _contactTime = touch.timestamp;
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
    if (!view || DKTabBarCollapseCurrentSide() == DKTabBarCollapseSideOff || gPan.view == view) return;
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

void DKTabBarCollapseObserveContact(UIWindow *window, UIEvent *event) {
    [gPanTarget observeContactInWindow:window event:event];
}

#pragma mark - Hook

static char kDKFeedPanAttachedKey;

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

%group DKTabBarCollapseHooks

%hook AWEFeedTableView

- (void)didMoveToWindow {
    %orig;
    DKTabBarCollapseEnsureFeedPan(self, YES);
}

- (void)layoutSubviews {
    %orig;
    if (self.window) DKTabBarCollapseEnsureFeedPan(self, NO);
}

%end

// 收缩后只有圆键接收触摸，其余位置交给底栏下方的内容。圆键可能在 UITabBar 之外，直接问它。
%hook AWENormalModeTabBar

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (DKSmartCleanChromeIsHidden(self)) return nil;
    UIView *circle = DKGlassTabBarCollapsedHitView();
    if (circle) return [circle hitTest:[self convertPoint:point toView:circle] withEvent:event];
    if (!DKGlassTabBarFeedAllowsHit(self, point)) return DKProgressOffsetDockHitTest(self, point, event);
    return %orig;
}

%end

%hook _TtC5UIKit20_UITabBarPlatterView

// 收缩底板的尺寸与位置由 UIKit 按内部常量写入，这里换成实际值，系统形变以它为终点。
- (void)setBounds:(CGRect)bounds {
    if (self == DKGlassTabBarCollapsePlatter()) bounds.size = DKGlassTabBarCollapseFrame().size;
    %orig(bounds);
}

- (void)setCenter:(CGPoint)center {
    if (self == DKGlassTabBarCollapsePlatter()) {
        CGRect frame = DKGlassTabBarCollapseFrame();
        center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    }
    %orig(center);
}

- (void)setFrame:(CGRect)frame {
    %orig(self == DKGlassTabBarCollapsePlatter() ? DKGlassTabBarCollapseFrame() : frame);
}

// 系统展开时先显示胶囊再开始形变，收缩过程不会显示胶囊。
- (void)setHidden:(BOOL)hidden {
    %orig;
    if (!hidden) DKGlassTabBarPlatterDidShow(self);
}

%end

%end

#pragma mark - 设置项注册

%ctor {
    DKSettingsRegister(DKKeyGlassTabBarCollapse, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyGlassTabBarCollapse, @"动态收缩底栏",
                                                 @[ @"关闭", @"左侧", @"右侧", @"中间", @"tiktok交互", @"Siriai交互" ]);
        DKSettingsOnChange(item, ^{ DKGlassTabBarRefresh(); });
        return DKSettingsWithInfo(item,
            @"左侧、右侧和中间使用系统圆键，略微下滑或点击圆键展开。"
            @"tiktok交互与 Siriai 交互均为上滑收起、下拉展开，拖动时可随时反向。"
            @"需开启「悬浮玻璃底栏」，仅 iPhone 可用。");
    });

    if (DKCollapseSupported()) {
        %init(DKTabBarCollapseHooks);
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *note) {
            if (gPanTarget && [gPanTarget hasActiveFeedPan]) {
                [gPanTarget resetFeedGesture];
            }
            DKGlassTabBarReconcileFeedIdle(NO);
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *note) {
            [gPanTarget reconcileStaleFeedPan];
            DKGlassTabBarReconcileFeedIdle(gPanTarget && [gPanTarget hasActiveFeedPan]);
        }];
    }
}
