//
//  DKTabBarCollapse.xm
//  功能：底栏动态收缩 —— 上下滑判定、收缩后的点击穿透与设置项。
//  系统圆键和两种视频流动效的尺寸由 DKGlassTabBar.xm 应用。
//

#import "DKTabBarCollapse.h"
#import "DKGlassTabBar.h"
#import "DKSiriaiDockMotion.h"
#import "DKGlassGuard.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DKVideoFeedTable.h"
#import "DouyinHeaders.h"

@interface _TtC5UIKit20_UITabBarPlatterView : UIView
@end

// 系统圆键档位阈值：上滑累计到这个距离收缩，下滑累计到这个距离展开。
static const CGFloat kDKCollapseDistance = 48.0;
static const CGFloat kDKExpandDistance = 12.0;
static const CGFloat kDKFlickProjection = 0.1;
static const CGFloat kDKFeedFlickProjection = 0.08;
static const CGFloat kDKFeedReverseFlickProjection = 0.045;
static const CGFloat kDKFeedVerticalRatio = 1.2;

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
    *waitingForMount = !host.window;
    return !*waitingForMount;
}

// 圆键档位沿用旁听手势。视频流档位直接读取当前视频表的原生拖动。
@interface DKTabBarCollapsePanTarget : NSObject <UIGestureRecognizerDelegate>
- (void)resetFeedGesture;
- (void)handleFeedPan:(UIPanGestureRecognizer *)pan;
- (void)cancelFeedPan:(UIPanGestureRecognizer *)pan;
@end

@implementation DKTabBarCollapsePanTarget {
    BOOL _fired;
    __weak UIPanGestureRecognizer *_feedPan;
    __weak UIPanGestureRecognizer *_feedPendingPan;
    __weak UIWindow *_feedPendingWindow;
    DKTabBarCollapseSide _feedSide;
    NSInteger _feedDirection;
    CGFloat _feedLastY;
    CGFloat _feedExtremeY;
    CGFloat _feedAnchorY;
    double _feedAnchorProgress;
    BOOL _feedReversed;
    BOOL _feedCaughtMotion;
    CGPoint _feedPanOrigin;
    BOOL _feedStartedCompact;
    BOOL _feedTargetCompact;
}

- (void)resetFeedGesture {
    _feedPan = nil;
    _feedPendingPan = nil;
    _feedPendingWindow = nil;
}

- (void)finishFeedPanCompact:(BOOL)compact cancelReturn:(BOOL)cancelReturn velocity:(CGFloat)velocityY {
    [self resetFeedGesture];
    DKGlassTabBarEndFeedDrag(compact, velocityY, cancelReturn);
}

- (void)cancelFeedPan:(UIPanGestureRecognizer *)pan {
    if (_feedPendingPan == pan) [self resetFeedGesture];
    if (_feedPan != pan) return;
    [self finishFeedPanCompact:_feedStartedCompact cancelReturn:YES velocity:0.0];
}

- (void)handleFeedPan:(UIPanGestureRecognizer *)pan {
    UITableView *table = (UITableView *)pan.view;
    UIGestureRecognizerState state = pan.state;
    DKTabBarCollapseSide side = DKTabBarCollapseCurrentSide();
    if (state == UIGestureRecognizerStateBegan) {
        if (!DKTabBarCollapseUsesFeedMotion(side) || (_feedPan && _feedPan != pan)) return;
        _feedPendingPan = pan;
        _feedPendingWindow = table.window;
        _feedSide = side;
    }
    if (_feedPendingPan == pan) {
        if ((state != UIGestureRecognizerStateBegan && state != UIGestureRecognizerStateChanged && state != UIGestureRecognizerStateEnded)
            || side != _feedSide || table.window != _feedPendingWindow) {
            [self resetFeedGesture];
            return;
        }
        BOOL waitingForMount;
        if (!DKFeedCanTrackTable(table, &waitingForMount)) {
            if (!waitingForMount || state == UIGestureRecognizerStateEnded) [self resetFeedGesture];
            return;
        }
        // 起手时页面或玻璃尚未挂好，可由同一原生拖动的 Changed 接续；接手正在运行的弹簧时不断帧。
        _feedPendingPan = nil;
        _feedPendingWindow = nil;
        _feedPan = pan;
        _feedDirection = 0;
        _feedLastY = 0.0;
        _feedExtremeY = 0.0;
        _feedAnchorY = 0.0;
        _feedReversed = NO;
        _feedStartedCompact = DKGlassTabBarFeedCompact();
        _feedTargetCompact = _feedStartedCompact;
        _feedCaughtMotion = DKGlassTabBarBeginFeedDrag();
        _feedAnchorProgress = _feedCaughtMotion ? DKGlassTabBarCurrentFeedShown() : (_feedStartedCompact ? 1.0 : 0.0);
        _feedPanOrigin = _feedCaughtMotion && state == UIGestureRecognizerStateBegan
            ? [pan translationInView:table.window] : CGPointZero;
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
    if (!isfinite(translation.x) || !isfinite(translation.y)) return;
    translation.x -= _feedPanOrigin.x;
    translation.y -= _feedPanOrigin.y;
    CGFloat y = (ended && _feedDirection != 0) ? _feedLastY : translation.y;
    CGFloat rawVelY = [pan velocityInView:window].y;
    CGFloat velocityY = isfinite(rawVelY) ? rawVelY : 0.0;

    if (_feedDirection == 0) {
        // 横滑进主页或侧栏时不误触底栏形变。
        if (fabs(translation.x) > 1.0 && fabs(y) <= kDKFeedVerticalRatio * fabs(translation.x)) {
            if (ended) [self finishFeedPanCompact:_feedStartedCompact cancelReturn:YES velocity:0.0];
            return;
        }
        if (fabs(y) <= DKFeedDeadZone) {
            if (ended) [self finishFeedPanCompact:_feedStartedCompact cancelReturn:YES velocity:0.0];
            return;
        }
        _feedDirection = y < 0.0 ? -1 : 1;
        _feedAnchorY = _feedDirection * DKFeedDeadZone;
        _feedAnchorProgress = _feedCaughtMotion ? DKGlassTabBarCurrentFeedShown() : (_feedStartedCompact ? 1.0 : 0.0);
        _feedLastY = y;
        _feedExtremeY = y;
        _feedTargetCompact = (_feedDirection < 0);
        if (!ended) {
            double stroke = (y - _feedAnchorY) * _feedDirection;
            DKGlassTabBarUpdateFeedDragTarget(DKFeedContinuousDragTarget(_feedAnchorProgress, (int)_feedDirection, stroke));
            return;
        }
    } else {
        _feedLastY = y;
        CGFloat movement = (y - _feedExtremeY) * _feedDirection;
        if (movement <= -DKFeedReversalDistance) {
            // 灵敏跟手换向：以当前实时画面姿态为新锚点连续平滑过渡，零档位跳变、零速度清零。
            _feedDirection = -_feedDirection;
            _feedReversed = YES;
            _feedAnchorY = _feedExtremeY;
            _feedAnchorProgress = DKGlassTabBarCurrentFeedShown();
            _feedExtremeY = y;
            _feedTargetCompact = (_feedDirection < 0);
        } else if (movement > 0.0) {
            _feedExtremeY = y;
        }
        if (!ended) {
            double stroke = (y - _feedAnchorY) * _feedDirection;
            DKGlassTabBarUpdateFeedDragTarget(DKFeedContinuousDragTarget(_feedAnchorProgress, (int)_feedDirection, stroke));
            return;
        }
    }

    // 松手收尾：轻拉取消走柔顺漂浮回落，轻柔提交走优雅缓动，快速快拨走灵动弹性。
    if (velocityY * _feedDirection < -180.0) {
        CGFloat reverseProjected = (y + velocityY * kDKFeedReverseFlickProjection - _feedExtremeY) * _feedDirection;
        if (reverseProjected <= -DKFeedReversalDistance) {
            _feedTargetCompact = (velocityY < 0.0);
            [self finishFeedPanCompact:_feedTargetCompact cancelReturn:NO velocity:velocityY];
            return;
        }
    }
    if (!_feedReversed && !_feedCaughtMotion) {
        double stroke = (y - _feedAnchorY) * _feedDirection;
        double projected = stroke + MAX(0.0, velocityY * _feedDirection * kDKFeedFlickProjection);
        if (projected < (DKFeedCommitDistance - DKFeedDeadZone)) {
            [self finishFeedPanCompact:_feedStartedCompact cancelReturn:YES velocity:0.0];
            return;
        }
    }
    [self finishFeedPanCompact:_feedTargetCompact cancelReturn:NO velocity:velocityY];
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
    }
}
