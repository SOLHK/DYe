//
//  DKProgressOffset.xm
//  DYKiller
//
//  功能：进度条上移、图片指示器上移。
//
//  实现：
//   - 进度条：feed 布局策略按「容器高 − posAdjustY + sliderYOffset」算常态 / 唤醒 frame 的底边，拖动手势区也按常态 frame 换算。
//     Hook posAdjustY 加上上移量，抖音按新位置写 frame、判手势，时长读数随进度条 frame 摆放；底部背景只用 sliderYOffset，留在原位。
//     本次加上的量记在策略的 edc 上（与总控共用），实测底边时扣掉。
//     改值后对已见进度条的状态机 reapplyCurrentStateAppearance 重新取 frame，当前视频即时生效。
//   - 图片指示器：AWEStoryProgressContainerView 由 Masonry 约束在左侧栈下方，在播放交互层内叠 transform 上移，
//     点按与拖动换图随之移动。清屏页里的剧集分段条由清屏让位管理，这里不处理。
//   - 「位置同图片指示器」：两者都按线条底边到交互层底边的原生距离实测——进度条只取常态 / 唤醒态（两态底边相同）并扣掉
//     本插件的上移，图片指示器取不含 transform 的位置并扣掉底部栈导流条的高度；结果存本机、不进备份。
//     两者最终底边取整后重合时提示。
//   - 左下昵称文案与右侧互动区不跟随。
//   - 设置项登记在本文件 %ctor，布局见 DKSettingsLayout.m「外观定制 › 视频播放」。
//

#import "DKProgressOffset.h"
#import <objc/runtime.h>
#import "DouyinHeaders.h"
#import "DKAdjustRange.h"
#import "DKKeys.h"
#import "DKPlaybackOverlay.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import "DKRelatedBarOffset.h"
#import "DKRelatedBarBackground.h"
#import "DKGlassTabBar.h"
#import <math.h>

static const long long DKProgressStateStable = 1;  // 状态机常态
static const long long DKProgressStateWakeup = 2;  // 状态机唤醒态（暂停、拖动）

// 记在进度条的 edc 上：抖音最近一次取 posAdjustY 时本插件加上的量。
static const void *DKProgressOffsetAppliedKey = &DKProgressOffsetAppliedKey;
static char kDKProgressFrameOffsetKey;
static char kDKProgressFrameDockLiftKey;
static char kDKProgressDockLiftKey;
static char kDKProgressApplyingDockKey;
static char kDKStoryManagedHeightKey;
static const CGFloat DKProgressDockGap = 18.0;
static NSHashTable<UIView *> *gDKProgressOffsetContainers;
static NSHashTable<UIView *> *gDKStoryIndicators;

#pragma mark - 本机实测

static BOOL DKProgressOffsetStoredBase(NSString *key, CGFloat *out) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:key];
    if (![value isKindOfClass:NSNumber.class]) return NO;
    if (out) *out = [value doubleValue];
    return YES;
}

static void DKProgressOffsetStoreBase(NSString *key, CGFloat base) {
    CGFloat stored = 0;
    if (DKProgressOffsetStoredBase(key, &stored) && fabs(stored - base) < 0.01) return;
    [NSUserDefaults.standardUserDefaults setDouble:base forKey:key];
}

#pragma mark - 进度条

static AWEFeedProgressSlider *DKProgressOffsetSliderIn(UIView *container) {
    Class sliderClass = NSClassFromString(@"AWEFeedProgressSlider");
    for (UIView *subview in container.subviews) {
        if ([subview isKindOfClass:sliderClass]) return (AWEFeedProgressSlider *)subview;
    }
    return nil;
}

static AWEDProgressCoreContainer *DKProgressOffsetCore(AWEFeedProgressSlider *slider) {
    id delegate = slider.progressSliderDelegate;
    return [delegate isKindOfClass:NSClassFromString(@"AWEDProgressCoreContainer")] ? delegate : nil;
}

static AWEDProgressStateChangeContainer *DKProgressOffsetStateOf(AWEDProgressCoreContainer *core) {
    return [core respondsToSelector:@selector(stateChangeContainer)] ? [core stateChangeContainer] : nil;
}

// 抖音最近一次取 posAdjustY 时加上的量；未经 feed 布局策略取过时为 nil。
static NSNumber *DKProgressOffsetApplied(AWEDProgressCoreContainer *core) {
    AWEArchEventDataController *edc = [core respondsToSelector:@selector(edc)] ? [core edc] : nil;
    return edc ? objc_getAssociatedObject(edc, DKProgressOffsetAppliedKey) : nil;
}

static long long DKProgressOffsetState(AWEDProgressCoreContainer *core) {
    AWEDProgressStateChangeContainer *state = DKProgressOffsetStateOf(core);
    return [state respondsToSelector:@selector(currentState)] ? [state currentState] : 0;
}

// 只在原生真正写入 frame 后记下对应偏移；getter 可能先于布局被查询，不能把新值配给旧 frame。
static NSNumber *DKProgressOffsetFrameApplied(AWEFeedProgressSlider *slider) {
    return objc_getAssociatedObject(slider, &kDKProgressFrameOffsetKey)
        ?: DKProgressOffsetApplied(DKProgressOffsetCore(slider));
}

CGFloat DKProgressOffsetAutomaticLift(UIView *container) {
    return [objc_getAssociatedObject(DKProgressOffsetSliderIn(container), &kDKProgressFrameDockLiftKey) doubleValue];
}

typedef NS_ENUM(NSInteger, DKProgressDockReference) {
    DKProgressDockAbsent,
    DKProgressDockMoving,
    DKProgressDockReady,
};

static BOOL DKProgressOffsetGestureActive(UIView *view, UIView *root) {
    for (UIView *node = view; node; node = node.superview) {
        for (UIGestureRecognizer *gesture in node.gestureRecognizers) {
            if (gesture.state == UIGestureRecognizerStateBegan
                || gesture.state == UIGestureRecognizerStateChanged) return YES;
        }
        if (node == root) break;
    }
    return NO;
}

static DKProgressDockReference DKProgressOffsetDockReference(UIViewController *page, CGFloat *bottom, BOOL resting,
                                                             BOOL feedStory = NO) {
    UIView *root = page.viewIfLoaded;
    UIWindow *window = root.window;
    if (!DKGlassTabBarActive() || !window || DKPlaybackOverlayIsPureControl(root)
        || CGRectGetWidth(window.bounds) >= CGRectGetHeight(window.bounds)) return DKProgressDockAbsent;
    if (feedStory) {
        CGRect rest = DKGlassTabBarMainRestFrame(page);
        if (CGRectIsNull(rest) || CGRectIsEmpty(rest)) return DKProgressDockAbsent;
    }
    CGRect dock = resting ? DKGlassTabBarMainRestFrame(page) : DKGlassTabBarMainCapsuleFrame(page);
    BOOL hasDock = !CGRectIsNull(dock) && !CGRectIsEmpty(dock);
    if (!hasDock && !feedStory) return DKProgressDockAbsent;

    // 拍摄圆键可以单独加高；进度线要同时避开两块玻璃。
    if (!resting && hasDock) {
        UIView *camera = DKGlassPlusKeyCurrent();
        BOOL cameraVisible = camera.window == window && !CGRectIsEmpty(camera.bounds);
        for (UIView *node = camera; cameraVisible && node && node != window; node = node.superview) {
            if (node.hidden || node.alpha <= 0.01) cameraVisible = NO;
        }
        if (cameraVisible) {
            CGRect frame = [window convertRect:camera.bounds fromView:camera];
            if (CGRectIntersectsRect(frame, window.bounds)) dock = CGRectUnion(dock, frame);
        }
    }

    // 相邻 cell 也属于同一个 tab controller。翻页中保留缓存，不能用屏外一整页的位移算额外上移。
    UIView *cell = nil;
    UIScrollView *viewport = nil;
    for (UIView *node = root.superview; node && node != window; node = node.superview) {
        if (!cell && ([node isKindOfClass:UITableViewCell.class] || [node isKindOfClass:UICollectionViewCell.class])) cell = node;
        if ([node isKindOfClass:UIScrollView.class]) {
            UIScrollView *scroll = (id)node;
            if (!resting && (scroll.tracking || scroll.dragging || scroll.decelerating)) return DKProgressDockMoving;
            if (!viewport) viewport = scroll;
        }
    }
    CGRect viewportFrame = viewport ? [window convertRect:viewport.bounds fromView:viewport] : window.bounds;
    CGFloat normalTop = CGRectGetMinY(viewportFrame);
    if (cell) normalTop += CGRectGetMinY([cell convertRect:root.bounds fromView:root]) - CGRectGetMinY(cell.bounds);
    CGFloat pageTop = normalTop;
    if (!resting) {
        CGRect pageFrame = [window convertRect:root.bounds fromView:root];
        pageTop = CGRectGetMinY(pageFrame);
        if (fabs(pageTop - normalTop) > 2.0
            || fabs(CGRectGetMinX(pageFrame) - CGRectGetMinX(viewportFrame)) > 2.0) return DKProgressDockMoving;
    }
    if (bottom) *bottom = hasDock ? CGRectGetMinY(root.bounds) + CGRectGetMinY(dock) - pageTop - DKProgressDockGap
                                 : CGRectGetMaxY(root.bounds);
    return DKProgressDockReady;
}

CGFloat DKProgressOffsetDockBottom(UIViewController *page) {
    CGFloat bottom = NAN;
    return DKProgressOffsetDockReference(page, &bottom, NO) == DKProgressDockReady ? bottom : NAN;
}

CGFloat DKProgressOffsetRestingDockBottom(UIViewController *page) {
    CGFloat bottom = NAN;
    return DKProgressOffsetDockReference(page, &bottom, YES) == DKProgressDockReady ? bottom : NAN;
}

static void DKProgressOffsetSyncDock(UIView *container) {
    if (objc_getAssociatedObject(container, &kDKProgressApplyingDockKey)) return;
    AWEFeedProgressSlider *slider = DKProgressOffsetSliderIn(container);
    AWEDProgressCoreContainer *core = DKProgressOffsetCore(slider);
    AWEArchEventDataController *edc = [core respondsToSelector:@selector(edc)] ? [core edc] : nil;
    NSNumber *applied = DKProgressOffsetFrameApplied(slider);
    AWEDProgressStateChangeContainer *state = DKProgressOffsetStateOf(core);
    long long phase = DKProgressOffsetState(core);
    if (!edc || !applied || !slider.superview || CGRectIsEmpty(slider.bounds)
        || (phase != DKProgressStateStable && phase != DKProgressStateWakeup)
        || ![state respondsToSelector:@selector(reapplyCurrentStateAppearance)]) return;

    UIViewController *page = DKPlayInteractionControllerForView(container);
    UIView *root = page.viewIfLoaded;
    CGFloat bottom = NAN;
    DKProgressDockReference reference = DKProgressOffsetDockReference(page, &bottom, NO);
    if (reference == DKProgressDockMoving || DKProgressOffsetGestureActive(slider, root)) return;
    CGFloat lift = 0.0;
    if (reference == DKProgressDockReady) {
        CGRect line = [root convertRect:slider.bounds fromView:slider];
        CGPoint zero = [root convertPoint:CGPointZero fromView:container];
        CGPoint unit = [root convertPoint:CGPointMake(0, 1) fromView:container];
        CGFloat scaleY = unit.y - zero.y;
        if (!isfinite(scaleY) || scaleY <= 0.0 || !isfinite(CGRectGetMaxY(line))) return;
        CGFloat nativeBottom = CGRectGetMaxY(line) + applied.doubleValue * scaleY;
        lift = MAX(0.0, (nativeBottom - bottom) / scaleY - DKAdjustValue(DKKeyProgressOffset));
        CGFloat pixels = MAX(1.0, root.window.screen.scale);
        lift = ceil(lift * pixels - 0.001) / pixels;
    }
    NSNumber *requested = objc_getAssociatedObject(edc, &kDKProgressDockLiftKey);
    if (requested && fabs(requested.doubleValue - lift) < 0.05) return;
    objc_setAssociatedObject(edc, &kDKProgressDockLiftKey, @(lift), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (fabs(applied.doubleValue - DKAdjustValue(DKKeyProgressOffset) - lift) < 0.05) return;
    objc_setAssociatedObject(container, &kDKProgressApplyingDockKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // 同一原生策略生成常态、暂停、拖动热区和提示位置；不单独搬动画线。
    [state reapplyCurrentStateAppearance];
    objc_setAssociatedObject(container, &kDKProgressApplyingDockKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// 进度条底边到交互层底边的原生距离。初始 frame 的底边与常态不同，只在常态 / 唤醒态取。
static BOOL DKProgressOffsetMeasureBar(UIView *container, CGFloat *out) {
    AWEFeedProgressSlider *slider = DKProgressOffsetSliderIn(container);
    AWEDProgressCoreContainer *core = DKProgressOffsetCore(slider);
    UIView *parent = container.superview;
    NSNumber *applied = DKProgressOffsetFrameApplied(slider);
    long long state = DKProgressOffsetState(core);
    if (!parent || !applied || (state != DKProgressStateStable && state != DKProgressStateWakeup)) return NO;
    CGFloat containerTop = container.center.y - CGRectGetHeight(container.bounds) / 2;
    *out = CGRectGetHeight(parent.bounds) - containerTop - CGRectGetMaxY(slider.frame) - applied.doubleValue;
    return YES;
}

void DKProgressOffsetLayoutContainer(UIView *container) {
    if (!DKProgressOffsetSliderIn(container)) return;
    if (!gDKProgressOffsetContainers) gDKProgressOffsetContainers = [NSHashTable weakObjectsHashTable];
    [gDKProgressOffsetContainers addObject:container];
    DKProgressOffsetSyncDock(container);
    CGFloat base = 0;
    if (DKProgressOffsetMeasureBar(container, &base)) DKProgressOffsetStoreBase(DKKeyProgressBaseBottom, base);
}

void DKProgressOffsetRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKProgressOffsetRefresh(); });
        return;
    }
    for (UIView *container in gDKProgressOffsetContainers.allObjects) {
        AWEDProgressStateChangeContainer *state =
            DKProgressOffsetStateOf(DKProgressOffsetCore(DKProgressOffsetSliderIn(container)));
        if ([state respondsToSelector:@selector(reapplyCurrentStateAppearance)]) [state reapplyCurrentStateAppearance];
        DKProgressOffsetLayoutContainer(container);
        [container setNeedsLayout];
        DKRelatedBarBackgroundApplyStack(container);
    }
    // 图文作品可以只有分段指示器。Dock 停靠后也要按新位置校准栏目及其点击区。
    for (UIView *view in gDKStoryIndicators.allObjects) {
        if (view.window && !view.hidden && view.alpha > 0.01 && !CGRectIsEmpty(view.bounds))
            DKRelatedBarBackgroundApplyStack(view);
    }
}

#pragma mark - 图片指示器

static UIView *DKStoryIndicatorBottomStack(UIView *parent) {
    Class stackClass = NSClassFromString(@"AWEElementStackView");
    for (UIView *sibling in parent.subviews) {
        if ([sibling isKindOfClass:stackClass] && [sibling.accessibilityLabel isEqualToString:@"bottom"]) return sibling;
    }
    return nil;
}

// 图片指示器线条底边到交互层底边的原生距离：取不含 transform 的位置，扣掉底部栈导流条的高度。
static BOOL DKStoryIndicatorMeasure(AWEStoryProgressContainerView *view, CGFloat *out) {
    UIView *parent = view.superview;
    if (!parent || view.hidden || view.alpha < 0.01
        || ![view respondsToSelector:@selector(currentProgressViewFrame)]) return NO;
    CGRect line = [view currentProgressViewFrame];
    if (CGRectIsEmpty(line)) return NO;
    CGFloat top = view.center.y - CGRectGetHeight(view.bounds) / 2;
    CGFloat rows = CGRectGetHeight(DKStoryIndicatorBottomStack(parent).bounds);
    *out = CGRectGetHeight(parent.bounds) - top - CGRectGetMaxY(line) - rows;
    return YES;
}

static void DKStoryIndicatorApply(UIView *view, UIViewController *page, CGFloat managedHeight) {
    CGFloat shift = -DKAdjustValue(DKKeyStoryIndicatorOffset);
    UIView *root = page.viewIfLoaded;
    if (root && view.superview == root && !view.hidden && view.alpha > 0.01 &&
        [view respondsToSelector:@selector(currentProgressViewFrame)]) {
        CGRect line = [(AWEStoryProgressContainerView *)view currentProgressViewFrame];
        if (!CGRectIsEmpty(line)) {
            CGFloat limit;
            DKProgressDockReference reference = DKProgressOffsetDockReference(page, &limit, NO, YES);
            if (reference == DKProgressDockMoving || DKProgressOffsetGestureActive(view, root)) return;
            if (reference == DKProgressDockReady) {
                // 用原生布局位置计算，避免重复布局累加偏移。仅收回原本确实预留的一整行。
                CGFloat nativeBottom = CGRectGetMinY(DKAdjustLayoutFrame(view)) + CGRectGetMaxY(line) - CGRectGetMinY(view.bounds);
                if (nativeBottom + managedHeight <= CGRectGetMaxY(root.bounds) + 0.5) shift += managedHeight;
                shift = MIN(shift, limit - nativeBottom);
            }
        }
    }
    DKAdjustTransform(view, CGAffineTransformMakeTranslation(0, shift));
}

void DKStoryIndicatorAlignRows(UIView *view, UIViewController *page, CGFloat managedHeight) {
    if (DKPlaybackOverlayIsPureControl(view)) return;
    NSNumber *old = objc_getAssociatedObject(view, &kDKStoryManagedHeightKey);
    if (old.doubleValue != managedHeight)
        objc_setAssociatedObject(view, &kDKStoryManagedHeightKey, managedHeight > 0.0 ? @(managedHeight) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKStoryIndicatorApply(view, page, managedHeight);
}

void DKStoryIndicatorLayout(UIView *view) {
    UIViewController *page = DKPlayInteractionControllerForView(view);
    if (!page || DKPlaybackOverlayIsPureControl(view)) return;
    if (!gDKStoryIndicators) gDKStoryIndicators = [NSHashTable weakObjectsHashTable];
    [gDKStoryIndicators addObject:view];
    DKStoryIndicatorApply(view, page, [objc_getAssociatedObject(view, &kDKStoryManagedHeightKey) doubleValue]);
    CGFloat base = 0;
    if (view.window && DKStoryIndicatorMeasure((AWEStoryProgressContainerView *)view, &base)) {
        DKProgressOffsetStoreBase(DKKeyStoryIndicatorBaseBottom, base);
    }
}

static void DKStoryIndicatorRefresh(void) {
    for (UIView *view in gDKStoryIndicators.allObjects) {
        DKStoryIndicatorLayout(view);
        DKRelatedBarBackgroundApplyStack(view);
    }
}

#pragma mark - 位置同图片指示器

// 按已见视图补测一次，再比较两者的最终底边：进度条上移取整后等于「指示器原生底边 + 指示器上移 − 进度条原生底边」即重合。
static void DKProgressOffsetRefreshBases(void) {
    CGFloat base = 0;
    for (UIView *container in gDKProgressOffsetContainers.allObjects) {
        if (DKProgressOffsetMeasureBar(container, &base)) DKProgressOffsetStoreBase(DKKeyProgressBaseBottom, base);
    }
    for (UIView *view in gDKStoryIndicators.allObjects) {
        if (DKStoryIndicatorMeasure((AWEStoryProgressContainerView *)view, &base)) {
            DKProgressOffsetStoreBase(DKKeyStoryIndicatorBaseBottom, base);
        }
    }
}

static NSString *DKProgressOffsetNote(NSInteger value) {
    DKProgressOffsetRefreshBases();
    CGFloat bar = 0, indicator = 0;
    if (!DKProgressOffsetStoredBase(DKKeyProgressBaseBottom, &bar)
        || !DKProgressOffsetStoredBase(DKKeyStoryIndicatorBaseBottom, &indicator)) return nil;
    NSInteger aligned = lround(indicator + DKAdjustValue(DKKeyStoryIndicatorOffset) - bar);
    return value == aligned ? @"位置同图片指示器" : nil;
}

NSString *DKRelatedBarOffsetNote(NSInteger value) {
    if (value == (NSInteger)DKAdjustValue(DKKeyProgressOffset)) return @"位置同进度条";
    DKProgressOffsetRefreshBases();
    CGFloat bar = 0, indicator = 0;
    if (!DKProgressOffsetStoredBase(DKKeyProgressBaseBottom, &bar)
        || !DKProgressOffsetStoredBase(DKKeyStoryIndicatorBaseBottom, &indicator)) return nil;
    NSInteger aligned = lround(indicator + DKAdjustValue(DKKeyStoryIndicatorOffset) - bar);
    return value == aligned ? @"位置同图片指示器" : nil;
}

#pragma mark - 诊断

static NSString *DKProgressOffsetBaseText(NSString *key) {
    CGFloat base = 0;
    return DKProgressOffsetStoredBase(key, &base) ? [NSString stringWithFormat:@"%.2fpt", base] : @"未测得";
}

NSString *DKProgressOffsetStatus(void) {
    NSMutableString *out = [NSMutableString string];
    NSInteger barOffset = DKAdjustValue(DKKeyProgressOffset), indicatorOffset = DKAdjustValue(DKKeyStoryIndicatorOffset);
    [out appendFormat:@"进度条上移=%ldpt 图片指示器上移=%ldpt\n", (long)barOffset, (long)indicatorOffset];
    [out appendString:DKRelatedBarOffsetStatus()];
    CGFloat bar = 0, indicator = 0;
    BOOL measured = DKProgressOffsetStoredBase(DKKeyProgressBaseBottom, &bar)
        && DKProgressOffsetStoredBase(DKKeyStoryIndicatorBaseBottom, &indicator);
    [out appendFormat:@"本机实测（底边到交互层底，不含上移）：进度条=%@ 图片指示器=%@ 同位置时进度条上移=%@\n",
        DKProgressOffsetBaseText(DKKeyProgressBaseBottom), DKProgressOffsetBaseText(DKKeyStoryIndicatorBaseBottom),
        measured ? [NSString stringWithFormat:@"%ldpt", lround(indicator + indicatorOffset - bar)] : @"—"];
    [out appendFormat:@"已见进度条容器=%lu 已见图片指示器=%lu\n",
        (unsigned long)gDKProgressOffsetContainers.allObjects.count, (unsigned long)gDKStoryIndicators.allObjects.count];
    for (UIView *container in gDKProgressOffsetContainers.allObjects) {
        if (!container.window) continue;
        AWEFeedProgressSlider *slider = DKProgressOffsetSliderIn(container);
        AWEDProgressCoreContainer *core = DKProgressOffsetCore(slider);
        CGFloat base = 0;
        BOOL ok = DKProgressOffsetMeasureBar(container, &base);
        [out appendFormat:@"  进度条 窗口frame=%@ 状态=%lld 已加上移=%@ 自动避让=%.2fpt 原生底边=%@\n",
            NSStringFromCGRect([slider convertRect:slider.bounds toView:nil]), DKProgressOffsetState(core),
            DKProgressOffsetFrameApplied(slider) ?: @"—", DKProgressOffsetAutomaticLift(container),
            ok ? [NSString stringWithFormat:@"%.2fpt", base] : @"—"];
    }
    for (UIView *view in gDKStoryIndicators.allObjects) {
        if (!view.window) continue;
        CGFloat base = 0;
        BOOL ok = DKStoryIndicatorMeasure((AWEStoryProgressContainerView *)view, &base);
        [out appendFormat:@"  图片指示器 窗口frame=%@ ty=%.1f 原生底边=%@\n",
            NSStringFromCGRect([view convertRect:view.bounds toView:nil]), view.transform.ty,
            ok ? [NSString stringWithFormat:@"%.2fpt", base] : @"—"];
    }
    return out;
}

#pragma mark - Hook

%group DKProgressOffsetFeedHooks
%hook AWEDProgressLayoutFeedStrategy

- (double)posAdjustY {
    CGFloat offset = DKAdjustValue(DKKeyProgressOffset);
    AWEArchEventDataController *edc = [self respondsToSelector:@selector(edc)] ? [self edc] : nil;
    if (DKGlassTabBarActive()) offset += [objc_getAssociatedObject(edc, &kDKProgressDockLiftKey) doubleValue];
    if (edc) objc_setAssociatedObject(edc, DKProgressOffsetAppliedKey, @(offset), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return %orig + offset;
}

%end
%end

%group DKProgressOffsetFrameHooks
%hook AWEFeedProgressSlider
- (void)setFrame:(CGRect)frame {
    CGRect previousFrame = self.frame;
    NSNumber *previousApplied = objc_getAssociatedObject(self, &kDKProgressFrameOffsetKey);
    NSNumber *previousAutomatic = objc_getAssociatedObject(self, &kDKProgressFrameDockLiftKey);
    %orig;
    AWEDProgressCoreContainer *core = DKProgressOffsetCore(self);
    NSNumber *applied = DKProgressOffsetApplied(core);
    if (!applied) return;
    AWEArchEventDataController *edc = [core respondsToSelector:@selector(edc)] ? [core edc] : nil;
    CGFloat automatic = DKGlassTabBarActive() ? [objc_getAssociatedObject(edc, &kDKProgressDockLiftKey) doubleValue] : 0.0;
    objc_setAssociatedObject(self, &kDKProgressFrameOffsetKey, applied, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(self, &kDKProgressFrameDockLiftKey, @(automatic), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!CGRectEqualToRect(previousFrame, self.frame)
        || !previousApplied || fabs(previousApplied.doubleValue - applied.doubleValue) > 0.05
        || !previousAutomatic || fabs(previousAutomatic.doubleValue - automatic) > 0.05) {
        [self.superview setNeedsLayout];
    }
}
%end
%end

%group DKProgressOffsetGestureHooks
%hook AWEFeedProgressSlider
- (void)handleProgressGesture:(UIGestureRecognizer *)gesture {
    %orig;
    if (gesture.state == UIGestureRecognizerStateEnded || gesture.state == UIGestureRecognizerStateCancelled
        || gesture.state == UIGestureRecognizerStateFailed) [self.superview setNeedsLayout];
}
%end
%end

%ctor {
    if ([NSClassFromString(@"AWEDProgressLayoutFeedStrategy") instancesRespondToSelector:@selector(posAdjustY)]) {
        %init(DKProgressOffsetFeedHooks);
    }
    if (NSClassFromString(@"AWEFeedProgressSlider")) { %init(DKProgressOffsetFrameHooks); }
    if ([NSClassFromString(@"AWEFeedProgressSlider") instancesRespondToSelector:@selector(handleProgressGesture:)]) {
        %init(DKProgressOffsetGestureHooks);
    }

    DKSettingsRegister(DKKeyProgressOffset, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeAdjustSliderWithNote(DKKeyProgressOffset, @"进度条上移",
            @"手动上移；悬浮底栏显示时自动保留至少 18 pt 间距。", ^NSString *(NSInteger value) { return DKProgressOffsetNote(value); },
            ^(__unused NSInteger value) { DKProgressOffsetRefresh(); });
        return DKSettingsWithInfo(item,
            @"整体上移视频底部的进度条，拖动与暂停加粗随之移动。悬浮底栏显示时自动补足安全间距，"
            @"相关搜索、合集、热榜与汽水入口跟随进度线，文案和互动区同步避让；关闭悬浮底栏后保留手动设置。");
    });

    DKSettingsRegister(DKKeyStoryIndicatorOffset, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeAdjustSlider(DKKeyStoryIndicatorOffset, @"图片指示器上移",
            @"上移：0 pt 为抖音原位。", ^(__unused NSInteger value) { DKStoryIndicatorRefresh(); });
        return DKSettingsWithInfo(item,
            @"整体上移图文作品底部的图片指示器，点按与拖动切换图片随之移动；左下昵称文案与右侧互动区不跟随。");
    });
}
