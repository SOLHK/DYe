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

@interface _TtC5UIKit20_UITabBarPlatterView : UIView
@end

// 上滑累计到这个距离收缩，下滑累计到这个距离展开。
static const CGFloat kDKCollapseDistance = 48.0;
static const CGFloat kDKExpandDistance = 12.0;
static const CGFloat kDKFlickProjection = 0.1;
static const CGFloat kDKFeedJitter = 4.0;
static const CGFloat kDKFeedPullDistance = 10.0;
static const CGFloat kDKFeedShortUpDistance = 14.0;
static const CGFloat kDKFeedCompactDistance = 32.0;
static const CGFloat kDKFeedCompactTravel = 42.0;
static const CGFloat kDKFeedExpandTravel = 28.0;
static const CGFloat kDKFeedFlickProjection = 0.08;
static const CGFloat kDKFeedVerticalRatio = 1.2;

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
        || !DKVideoFeedTableIsSelectedRoot(table)) return NO;
    for (UIView *view = host; view; view = view.superview) {
        if (view.isHidden || view.alpha <= 0.01) return NO;
    }
    return YES;
}

static NSIndexPath *DKFeedPageAtCenter(UITableView *table) {
    return [table indexPathForRowAtPoint:CGPointMake(CGRectGetMidX(table.bounds), CGRectGetMidY(table.bounds))];
}

// 圆键档位沿用旁听手势。跟随刷视频直接读取当前视频表的原生拖动。
@interface DKTabBarCollapsePanTarget : NSObject <UIGestureRecognizerDelegate>
- (void)resetFeedGesture;
- (void)handleFeedPan:(UIPanGestureRecognizer *)pan;
- (void)cancelFeedPan:(UIPanGestureRecognizer *)pan;
@end

@implementation DKTabBarCollapsePanTarget {
    BOOL _fired;
    __weak UIPanGestureRecognizer *_feedPan;
    NSIndexPath *_feedStartPage;
    NSInteger _feedDirection;
    CGFloat _feedExtremeY;
    CGFloat _feedTravel;
    CGFloat _feedProgress;
    BOOL _feedStartedCompact;
    BOOL _feedTargetCompact;
    BOOL _feedRevealed;
}

- (void)resetFeedGesture {
    _feedPan = nil;
    _feedStartPage = nil;
}

- (void)cancelFeedPan:(UIPanGestureRecognizer *)pan {
    if (_feedPan != pan) return;
    [self resetFeedGesture];
    DKGlassTabBarSetFeedCompact(_feedStartedCompact, YES);
}

- (void)handleFeedPan:(UIPanGestureRecognizer *)pan {
    UITableView *table = (UITableView *)pan.view;
    if (pan.state == UIGestureRecognizerStateBegan) {
        if (!DKFeedCanTrackTable(table)) return;
        [self resetFeedGesture];
        _feedPan = pan;
        _feedStartPage = DKFeedPageAtCenter(table);
        _feedDirection = 0;
        _feedStartedCompact = DKGlassTabBarFeedCompact();
        _feedTargetCompact = _feedStartedCompact;
        _feedRevealed = NO;
    }

    if (_feedPan != pan) return;
    if (pan.state == UIGestureRecognizerStateCancelled || pan.state == UIGestureRecognizerStateFailed
        || !DKFeedCanTrackTable(table)) {
        [self cancelFeedPan:pan];
        return;
    }

    BOOL ended = pan.state == UIGestureRecognizerStateEnded;
    CGPoint translation = [pan translationInView:table.window];
    CGFloat y = translation.y;
    if (_feedDirection == 0) {
        if (fabs(y) < kDKFeedJitter || fabs(y) <= kDKFeedVerticalRatio * fabs(translation.x)) {
            if (ended) [self resetFeedGesture];
            return;
        }
        _feedDirection = y < 0.0 ? -1 : 1;
        _feedExtremeY = _feedDirection * kDKFeedJitter;
        _feedTravel = kDKFeedJitter;
        _feedProgress = DKGlassTabBarFeedProgress();
    }

    // 锁定纵向后，从本段极值判断反手。越过整次拖动的零点时也继续跟手。
    CGFloat movement = (y - _feedExtremeY) * _feedDirection;
    if (movement <= -kDKFeedJitter) {
        _feedDirection = -_feedDirection;
        _feedTravel = kDKFeedJitter;
        movement = -movement - kDKFeedJitter;
        _feedExtremeY = y;
    }
    if (movement > 0.0) {
        _feedExtremeY = y;
        _feedTravel += movement;
        CGFloat travel = _feedDirection < 0 ? kDKFeedCompactTravel : kDKFeedExpandTravel;
        CGFloat progress = MIN(1.0, MAX(0.0, _feedProgress - _feedDirection * movement / travel));
        if (progress != _feedProgress) {
            _feedProgress = progress;
            DKGlassTabBarSetFeedProgress(progress);
        }
    }

    CGFloat distance = _feedDirection < 0 ? kDKFeedCompactDistance : kDKFeedPullDistance;
    CGFloat velocity = ended ? [pan velocityInView:table.window].y : 0.0;
    CGFloat projected = _feedTravel + MAX(0.0, _feedDirection * velocity * kDKFeedFlickProjection);
    if (projected >= distance) {
        _feedTargetCompact = _feedDirection < 0;
        if (!_feedTargetCompact) _feedRevealed = YES;
    }
    if (!ended) return;

    // 短上提停在原页时展开。页索引暂不可用时也接受方向，避免拦掉连续手势。
    if (_feedDirection < 0 && projected < distance && _feedTravel >= kDKFeedShortUpDistance) {
        NSIndexPath *page = DKFeedPageAtCenter(table);
        BOOL advanced = _feedStartPage && page && [page compare:_feedStartPage] == NSOrderedDescending;
        if (advanced && !_feedRevealed) _feedTargetCompact = YES;
        if (!advanced && _feedStartedCompact) _feedTargetCompact = NO;
    }
    [self resetFeedGesture];
    DKGlassTabBarSetFeedCompact(_feedTargetCompact, YES);
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    if (DKTabBarCollapseCurrentSide() == DKTabBarCollapseSideFeed) return;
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

    if (DKTabBarCollapseCurrentSide() == DKTabBarCollapseSideFeed) return NO;
    for (UIView *view = touch.view; view; view = view.superview) {
        if (![view isKindOfClass:UIScrollView.class]) continue;
        UIScrollView *scrollView = (UIScrollView *)view;
        if (scrollView.isScrollEnabled
            && (scrollView.alwaysBounceVertical
                || scrollView.contentSize.height > CGRectGetHeight(scrollView.bounds))) {
            return YES;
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
    if (DKTabBarCollapseCurrentSide() == DKTabBarCollapseSideFeed || gPan.view == view) return;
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

#pragma mark - Hook

%group DKTabBarCollapseHooks

%hook AWEFeedTableView

- (void)didMoveToWindow {
    %orig;
    if (!gPanTarget && self.window) gPanTarget = [[DKTabBarCollapsePanTarget alloc] init];
    if (!gPanTarget) return;
    UIPanGestureRecognizer *pan = self.panGestureRecognizer;
    [pan removeTarget:gPanTarget action:@selector(handleFeedPan:)];
    if (self.window) {
        [pan addTarget:gPanTarget action:@selector(handleFeedPan:)];
    } else {
        [gPanTarget cancelFeedPan:pan];
    }
}

%end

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
