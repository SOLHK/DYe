//
//  DKTabBarCollapse.xm
//  功能：底栏动态收缩 —— 上下滑判定、收缩后的点击穿透与设置项。
//  系统圆键和两种视频流动效的尺寸由 DKGlassTabBar.xm 应用。
//

#import "DKTabBarCollapse.h"
#import "DKGlassTabBar.h"
#import "DKGlassGuard.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DKVideoFeedTable.h"
#import "DouyinHeaders.h"
#import <objc/runtime.h>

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
static const CGFloat kDKFeedFlickProjection = 0.08;
static const CGFloat kDKFeedVerticalRatio = 1.2;
static const NSTimeInterval kDKSiriaiPageFallbackDelay = 0.50;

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

static BOOL DKFeedCanTrackTable(UITableView *table, DKTabBarCollapseSide side) {
    UIView *host = DKGlassBarHostCurrent();
    if (!DKTabBarCollapseUsesFeedMotion(side)
        || !table.window || table.window != host.window || !table.isScrollEnabled
        || !DKVideoFeedTableIsSelectedRoot(table)) return NO;
    for (UIView *view = host; view; view = view.superview) {
        if (view.isHidden || view.alpha <= 0.01) return NO;
    }
    return YES;
}

static NSIndexPath *DKFeedPageAtOffset(UITableView *table, CGPoint offset) {
    CGSize size = table.bounds.size;
    return [table indexPathForRowAtPoint:CGPointMake(offset.x + size.width * 0.5, offset.y + size.height * 0.5)];
}

static CGFloat DKFeedMotionTravel(CGFloat height, BOOL siriai) {
    return siriai ? MIN(300.0, MAX(120.0, height * 0.32))
                  : MIN(200.0, MAX(84.0, height * 0.22));
}

// 圆键档位沿用旁听手势。视频流档位直接读取当前视频表的原生拖动。
@interface DKTabBarCollapsePanTarget : NSObject <UIGestureRecognizerDelegate>
- (void)resetFeedGesture;
- (void)handleFeedPan:(UIPanGestureRecognizer *)pan;
- (void)cancelFeedPan:(UIPanGestureRecognizer *)pan;
- (void)recordSiriaiPageAtOffset:(CGPoint)offset table:(UITableView *)table;
- (void)recordSiriaiSettledPage:(UITableView *)table;
@end

@implementation DKTabBarCollapsePanTarget {
    BOOL _fired;
    __weak UIPanGestureRecognizer *_feedPan;
    DKTabBarCollapseSide _feedSide;
    NSIndexPath *_feedStartPage;
    NSIndexPath *_feedTargetPage;
    NSUInteger _feedGeneration;
    NSInteger _feedDirection;
    CGFloat _feedLastY;
    CGFloat _feedExtremeY;
    CGFloat _feedTravel;
    CGFloat _feedMotionTravel;
    CGFloat _feedProgress;
    BOOL _feedStartedCompact;
    BOOL _feedTargetCompact;
    BOOL _feedRevealed;
    BOOL _feedWaitingForPage;
}

- (void)resetFeedGesture {
    _feedGeneration++;
    _feedPan = nil;
    _feedStartPage = nil;
    _feedTargetPage = nil;
    _feedWaitingForPage = NO;
}

- (void)finishFeedPanCompact:(BOOL)compact {
    [self resetFeedGesture];
    DKGlassTabBarSetFeedCompact(compact, YES);
}

- (void)cancelFeedPan:(UIPanGestureRecognizer *)pan {
    if (_feedPan != pan) return;
    if (_feedWaitingForPage) {
        [self resetFeedGesture];
        return;
    }
    [self finishFeedPanCompact:_feedStartedCompact];
}

- (void)recordSiriaiPageAtOffset:(CGPoint)offset table:(UITableView *)table {
    if (_feedSide != DKTabBarCollapseSideSiriai || _feedPan.view != table || !_feedStartPage) return;
    NSIndexPath *page = DKFeedPageAtOffset(table, offset);
    if (!page) return;
    _feedTargetPage = page;
    if (_feedWaitingForPage) {
        BOOL next = [page compare:_feedStartPage] == NSOrderedDescending;
        DKTabBarCollapseSide side = DKTabBarCollapseCurrentSide();
        if (next && side == DKTabBarCollapseSideSiriai && DKFeedCanTrackTable(table, side)) {
            [self finishFeedPanCompact:YES];
        } else {
            [self resetFeedGesture];
        }
    }
}

- (void)recordSiriaiSettledPage:(UITableView *)table {
    if (_feedWaitingForPage) [self recordSiriaiPageAtOffset:table.contentOffset table:table];
}

- (void)handleFeedPan:(UIPanGestureRecognizer *)pan {
    UITableView *table = (UITableView *)pan.view;
    DKTabBarCollapseSide side = DKTabBarCollapseCurrentSide();
    if (pan.state == UIGestureRecognizerStateBegan) {
        if (!DKFeedCanTrackTable(table, side)) return;
        [self resetFeedGesture];
        _feedPan = pan;
        _feedSide = side;
        _feedStartPage = DKFeedPageAtOffset(table, table.contentOffset);
        _feedDirection = 0;
        _feedMotionTravel = DKFeedMotionTravel(CGRectGetHeight(table.bounds), side == DKTabBarCollapseSideSiriai);
        _feedStartedCompact = DKGlassTabBarFeedCompact();
        _feedTargetCompact = _feedStartedCompact;
        _feedRevealed = NO;
        // 新拖动从屏幕上正在显示的宽度起步，停下上一段收尾弹簧。
        _feedProgress = DKGlassTabBarFeedProgress();
        DKGlassTabBarSetFeedProgress(_feedProgress);
    }

    if (_feedPan != pan) return;
    if (pan.state == UIGestureRecognizerStateCancelled || pan.state == UIGestureRecognizerStateFailed
        || side != _feedSide || !DKFeedCanTrackTable(table, side)) {
        [self cancelFeedPan:pan];
        return;
    }

    BOOL ended = pan.state == UIGestureRecognizerStateEnded;
    CGPoint translation = [pan translationInView:table.window];
    CGFloat y = translation.y;
    if (_feedDirection == 0) {
        if (fabs(y) < kDKFeedJitter || fabs(y) <= kDKFeedVerticalRatio * fabs(translation.x)) {
            if (ended) [self finishFeedPanCompact:_feedStartedCompact];
            return;
        }
        _feedDirection = y < 0.0 ? -1 : 1;
        _feedLastY = _feedExtremeY = _feedDirection * kDKFeedJitter;
        _feedTravel = kDKFeedJitter;
    }

    // 用屏幕坐标的有符号增量驱动宽度。锁定纵向后，小幅反向也立即反映在画面上。
    BOOL siriai = side == DKTabBarCollapseSideSiriai;
    CGFloat delta = y - _feedLastY;
    _feedLastY = y;
    CGFloat progress = MIN(1.0, MAX(0.0, _feedProgress + (siriai ? delta : -delta) / _feedMotionTravel));
    if (progress != _feedProgress) {
        _feedProgress = progress;
        DKGlassTabBarSetFeedProgress(progress);
    }

    // 方向滞后只用于松手端点，避免细小抖动改变收尾；不参与上面的跟手宽度。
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
    }

    BOOL towardCompact = siriai ? _feedDirection > 0 : _feedDirection < 0;
    CGFloat distance = !siriai && towardCompact ? kDKFeedCompactDistance : kDKFeedPullDistance;
    CGFloat velocity = ended ? [pan velocityInView:table.window].y : 0.0;
    CGFloat projected = _feedTravel + MAX(0.0, _feedDirection * velocity * kDKFeedFlickProjection);
    if (projected >= distance) {
        _feedTargetCompact = towardCompact;
        if (!_feedTargetCompact) _feedRevealed = YES;
    }
    if (!ended) return;

    if (siriai && !towardCompact && _feedStartPage) {
        // 上拉仍停在原视频时展开。原生确认翻到下一个视频时，松手后收起成线。
        if (_feedTargetPage) {
            BOOL next = [_feedTargetPage compare:_feedStartPage] == NSOrderedDescending;
            [self finishFeedPanCompact:_feedTargetCompact || next];
            return;
        }
        // 未拿到原生锚点时按手势立即收尾。只有实际翻到后续页才反向修正。
        _feedWaitingForPage = YES;
        NSUInteger generation = _feedGeneration;
        DKGlassTabBarSetFeedCompact(_feedTargetCompact, YES);
        __weak UITableView *weakTable = table;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kDKSiriaiPageFallbackDelay * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (generation != self->_feedGeneration) return;
            UITableView *current = weakTable;
            if (current && !current.isTracking && !current.isDragging && !current.isDecelerating) {
                [self recordSiriaiPageAtOffset:current.contentOffset table:current];
            }
            if (generation == self->_feedGeneration) [self resetFeedGesture];
        });
        return;
    }

    // TikTok 档位保留原页短上提展开。
    if (!siriai && _feedDirection < 0 && projected < distance && _feedTravel >= kDKFeedShortUpDistance) {
        NSIndexPath *page = DKFeedPageAtOffset(table, table.contentOffset);
        BOOL advanced = _feedStartPage && page && [page compare:_feedStartPage] == NSOrderedDescending;
        if (advanced && !_feedRevealed) _feedTargetCompact = YES;
        if (!advanced && _feedStartedCompact) _feedTargetCompact = NO;
    }
    [self finishFeedPanCompact:_feedTargetCompact];
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    if (DKTabBarCollapseUsesFeedMotion(DKTabBarCollapseCurrentSide())) return;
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

    if (DKTabBarCollapseUsesFeedMotion(DKTabBarCollapseCurrentSide())) return NO;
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
    if (DKTabBarCollapseUsesFeedMotion(DKTabBarCollapseCurrentSide()) || gPan.view == view) return;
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

%group DKSiriaiTargetPageHook

%hook AWEFeedTableViewController

- (void)scrollViewWillEndDragging:(UIScrollView *)scrollView
                    withVelocity:(CGPoint)velocity
             targetContentOffset:(CGPoint *)targetContentOffset {
    %orig;
    if (targetContentOffset && self.tableView == scrollView) {
        [gPanTarget recordSiriaiPageAtOffset:*targetContentOffset table:self.tableView];
    }
}

%end
%end

%group DKSiriaiSettledPageHook

%hook AWEFeedTableViewController

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    %orig;
    if (self.tableView == scrollView) [gPanTarget recordSiriaiSettledPage:self.tableView];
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
            @"tiktok交互跟随手指缩放底栏，向上翻页收缩，下拉或短促上提当前页展开。"
            @"Siriai交互上提当前页展开，下拉或翻到下一个视频后收起。"
            @"需开启「悬浮玻璃底栏」，仅 iPhone 可用。");
    });

    if (DKCollapseSupported()) {
        %init(DKTabBarCollapseHooks);
        Class feedController = NSClassFromString(@"AWEFeedTableViewController");
        if (class_getInstanceMethod(feedController, @selector(scrollViewWillEndDragging:withVelocity:targetContentOffset:))) {
            %init(DKSiriaiTargetPageHook);
        }
        if (class_getInstanceMethod(feedController, @selector(scrollViewDidEndDecelerating:))) {
            %init(DKSiriaiSettledPageHook);
        }
    }
}
