//
//  DKTabBarCollapse.xm
//  功能：底栏动态收缩 —— 上下滑判定、收缩后的点击穿透与设置项。
//  系统圆键和跟随刷视频的胶囊尺寸由 DKGlassTabBar.xm 应用。
//

#import "DKTabBarCollapse.h"
#import "DKGlassTabBar.h"
#import "DKGlassGuard.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DKVideoFeedTable.h"
#import "DouyinHeaders.h"
#import <QuartzCore/QuartzCore.h>

@interface _TtC5UIKit20_UITabBarPlatterView : UIView
@end

// 上滑累计到这个距离收缩，下滑累计到这个距离展开。
static const CGFloat kDKCollapseDistance = 48.0;
static const CGFloat kDKExpandDistance = 12.0;
static const CGFloat kDKFlickProjection = 0.1;
static const CGFloat kDKFeedPullDistance = 14.0;
static const CGFloat kDKFeedCompactDistance = 32.0;
static const CGFloat kDKFeedVerticalRatio = 1.2;
static const CGFloat kDKFeedOffsetTolerance = 0.5;
static const CFTimeInterval kDKFeedSettleGrace = 0.12;
static const CFTimeInterval kDKFeedSettleTimeout = 1.0;

static BOOL DKCollapseSupported(void) {
    return DKGlassOSAvailable() && UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone;
}

DKTabBarCollapseSide DKTabBarCollapseCurrentSide(void) {
    if (!DKCollapseSupported()) return DKTabBarCollapseSideOff;
    NSInteger value = DKPrefInteger(DKKeyGlassTabBarCollapse);
    if (value >= DKTabBarCollapseSideLeft && value <= DKTabBarCollapseSideFeed) {
        return (DKTabBarCollapseSide)value;
    }
    return DKTabBarCollapseSideOff;
}

#pragma mark - 上下滑判定

static BOOL DKFeedCanTrackTable(UITableView *table) {
    UIView *host = DKGlassBarHostCurrent();
    if (DKTabBarCollapseCurrentSide() != DKTabBarCollapseSideFeed
        || !table.window || table.window != host.window || !table.isScrollEnabled
        || !CGAffineTransformIsIdentity(table.transform) || !DKVideoFeedTableIsSelectedRoot(table)) return NO;
    for (UIView *view = host; view; view = view.superview) {
        if (view.isHidden || view.alpha <= 0.01) return NO;
    }
    return YES;
}

static NSIndexPath *DKFeedPageAtCenter(UITableView *table) {
    return [table indexPathForRowAtPoint:CGPointMake(CGRectGetMidX(table.bounds), CGRectGetMidY(table.bounds))];
}

// 与原生滚动同时识别，不取消或延迟触摸。
@interface DKTabBarCollapsePanTarget : NSObject <UIGestureRecognizerDelegate>
- (void)resetFeedGesture;
@end

@implementation DKTabBarCollapsePanTarget {
    BOOL _fired;
    __weak UITableView *_candidateTable;
    NSIndexPath *_candidatePage;
    CGFloat _candidateOffset;
    __weak UITableView *_feedTable;
    NSIndexPath *_feedStartPage;
    CGFloat _feedStartOffset;
    BOOL _feedStartedCompact;
    BOOL _feedNativePanSeen;
    CGFloat _feedPeakForward;
    CGFloat _feedForwardY;
    CGFloat _feedBackwardY;
    BOOL _feedRevealedOnReverse;
    BOOL _feedSmallPull;
    CADisplayLink *_feedSettleLink;
    CFTimeInterval _feedReleasedAt;
    CGFloat _feedLastOffset;
    NSUInteger _feedStableFrames;
}

- (void)stopTrackingFeed {
    [_feedSettleLink invalidate];
    _feedSettleLink = nil;
    _feedTable = nil;
    _feedStartPage = nil;
}

- (void)resetFeedGesture {
    [self stopTrackingFeed];
    _candidateTable = nil;
    _candidatePage = nil;
}

- (void)feedDidSettle:(CADisplayLink *)link {
    UITableView *table = _feedTable;
    if (!DKFeedCanTrackTable(table)) {
        [self stopTrackingFeed];
        return;
    }

    CFTimeInterval elapsed = link.timestamp - _feedReleasedAt;
    // 下一次触摸可能先进入原生跟踪，再被旁听手势识别。前一次结算不能在这段间隔改变底栏。
    if (_candidateTable.isTracking) {
        if (elapsed >= kDKFeedSettleTimeout) [self stopTrackingFeed];
        return;
    }

    CGFloat offset = table.contentOffset.y;
    if (table.isTracking || table.isDragging || table.isDecelerating
        || fabs(offset - _feedLastOffset) > kDKFeedOffsetTolerance) {
        _feedStableFrames = 0;
        _feedLastOffset = offset;
    } else {
        _feedStableFrames++;
    }
    BOOL settled = elapsed >= kDKFeedSettleGrace && _feedStableFrames >= 3;
    if (!settled && elapsed < kDKFeedSettleTimeout) return;

    BOOL compact = _feedStartedCompact;
    NSIndexPath *page = settled ? DKFeedPageAtCenter(table) : nil;
    NSComparisonResult advance = page ? [page compare:_feedStartPage] : NSOrderedSame;
    CGFloat delta = offset - _feedStartOffset;
    if (advance == NSOrderedDescending && delta > kDKFeedOffsetTolerance) {
        compact = YES;
    } else if (advance == NSOrderedAscending && delta < -kDKFeedOffsetTolerance) {
        compact = NO;
    } else if (_feedRevealedOnReverse || (page && advance == NSOrderedSame && _feedSmallPull)) {
        compact = NO;
    }
    [self stopTrackingFeed];
    DKGlassTabBarSetFeedCompact(compact, YES);
}

- (void)handleFeedPan:(UIPanGestureRecognizer *)pan {
    if (pan.state == UIGestureRecognizerStateBegan) {
        [self stopTrackingFeed];
        _feedTable = _candidateTable;
        _feedStartPage = _candidatePage;
        _feedStartOffset = _candidateOffset;
        _candidateTable = nil;
        _candidatePage = nil;
        _feedStartedCompact = DKGlassTabBarFeedCompact();
        _feedNativePanSeen = NO;
        _feedPeakForward = 0.0;
        _feedForwardY = 0.0;
        _feedBackwardY = 0.0;
        _feedRevealedOnReverse = NO;
    }

    UITableView *table = _feedTable;
    if (!_feedStartPage || !DKFeedCanTrackTable(table)) {
        [self stopTrackingFeed];
        return;
    }
    if (pan.state == UIGestureRecognizerStateCancelled || pan.state == UIGestureRecognizerStateFailed) {
        [self stopTrackingFeed];
        DKGlassTabBarSetFeedCompact(_feedStartedCompact, YES);
        return;
    }

    UIGestureRecognizerState nativeState = table.panGestureRecognizer.state;
    _feedNativePanSeen |= nativeState == UIGestureRecognizerStateBegan
        || nativeState == UIGestureRecognizerStateChanged || nativeState == UIGestureRecognizerStateEnded;
    if (!_feedNativePanSeen) {
        if (pan.state == UIGestureRecognizerStateEnded) [self stopTrackingFeed];
        return;
    }

    CGPoint translation = [pan translationInView:pan.view];
    BOOL vertical = fabs(translation.y) > kDKFeedVerticalRatio * fabs(translation.x);
    if (vertical) {
        CGFloat y = translation.y;
        _feedPeakForward = MAX(_feedPeakForward, -y);
        _feedForwardY = MIN(_feedForwardY, y);
        _feedBackwardY = MAX(_feedBackwardY, y);
        if (y - _feedForwardY >= kDKFeedPullDistance) {
            _feedRevealedOnReverse = YES;
            _feedForwardY = y;
            _feedBackwardY = y;
            DKGlassTabBarSetFeedCompact(NO, YES);
        } else if (_feedBackwardY - y >= kDKFeedCompactDistance) {
            _feedRevealedOnReverse = NO;
            _feedBackwardY = y;
            DKGlassTabBarSetFeedCompact(YES, YES);
        }
    }
    if (pan.state != UIGestureRecognizerStateEnded) return;
    if (!vertical) {
        [self stopTrackingFeed];
        DKGlassTabBarSetFeedCompact(_feedStartedCompact, YES);
        return;
    }

    _feedSmallPull = translation.y <= -kDKFeedPullDistance && _feedPeakForward < kDKFeedCompactDistance;
    CGFloat projectedY = translation.y + [pan velocityInView:pan.view].y * kDKFlickProjection;
    if (_feedStartedCompact && _feedSmallPull && fabs(projectedY) < kDKFeedCompactDistance
        && [DKFeedPageAtCenter(table) isEqual:_feedStartPage]) {
        DKGlassTabBarSetFeedCompact(NO, YES);
    }
    _feedReleasedAt = CACurrentMediaTime();
    _feedLastOffset = table.contentOffset.y;
    _feedStableFrames = 0;
    _feedSettleLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(feedDidSettle:)];
    [_feedSettleLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    if (DKTabBarCollapseCurrentSide() == DKTabBarCollapseSideFeed) {
        [self handleFeedPan:pan];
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
    UIView *bar = DKGlassBarHostCurrent().superview;
    if (!bar.window || bar.isHidden || bar.alpha < 0.01 || [touch.view isDescendantOfView:bar]) return NO;

    BOOL feed = DKTabBarCollapseCurrentSide() == DKTabBarCollapseSideFeed;
    for (UIView *view = touch.view; view; view = view.superview) {
        if (feed && [view isKindOfClass:UIControl.class]) return NO;
        if (![view isKindOfClass:UIScrollView.class]) continue;
        UIScrollView *scrollView = (UIScrollView *)view;
        if (scrollView.isScrollEnabled
            && (scrollView.alwaysBounceVertical
                || scrollView.contentSize.height > CGRectGetHeight(scrollView.bounds))) {
            if (!feed) return YES;
            if (![scrollView isKindOfClass:UITableView.class]) return NO;
            UITableView *table = (UITableView *)scrollView;
            if (!DKFeedCanTrackTable(table)) return NO;
            _candidatePage = DKFeedPageAtCenter(table);
            _candidateTable = table;
            _candidateOffset = table.contentOffset.y;
            return _candidatePage != nil;
        }
    }
    return NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}

@end

static DKTabBarCollapsePanTarget *gPanTarget = nil;
static UIPanGestureRecognizer *gPan = nil;

void DKTabBarCollapseAttach(UIView *view) {
    if (gPan.view == view) return;
    if (!gPan) {
        gPanTarget = [[DKTabBarCollapsePanTarget alloc] init];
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

#pragma mark - Hook

%group DKTabBarCollapseHooks

// 收缩后只有圆键接收触摸，其余位置交给底栏下方的内容。圆键可能在 UITabBar 之外，直接问它。
%hook AWENormalModeTabBar

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *circle = DKGlassTabBarCollapsedHitView();
    if (circle) return [circle hitTest:[self convertPoint:point toView:circle] withEvent:event];
    if (!DKGlassTabBarFeedAllowsHit(self, point)) return nil;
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
                                                 @[ @"关闭", @"左侧", @"右侧", @"中间", @"跟随刷视频" ]);
        DKSettingsOnChange(item, ^{ DKGlassTabBarRefresh(); });
        return DKSettingsWithInfo(item,
            @"左侧、右侧和中间使用系统圆键，略微下滑或点击圆键展开。"
            @"跟随刷视频时，向上翻页会缩小整组底栏，向下拉或短促上提当前页可展开。"
            @"需开启「悬浮玻璃底栏」，仅 iPhone 可用。");
    });

    if (DKCollapseSupported()) {
        %init(DKTabBarCollapseHooks);
    }
}
