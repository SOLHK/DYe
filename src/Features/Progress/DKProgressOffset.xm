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
#import "DKInfoAppearance.h"
#import "DKInteractionAppearance.h"
#import "DKRelatedBarOffset.h"
#import "DKGlassTabBar.h"
#import "DKVideoFeedTable.h"
#import "DKProgressDockGeometry.h"
#import <math.h>

static const long long DKProgressStateStable = 1;  // 状态机常态
static const long long DKProgressStateWakeup = 2;  // 状态机唤醒态（暂停、拖动）

// 记在进度条的 edc 上：抖音最近一次取 posAdjustY 时本插件加上的量。
static const void *DKProgressOffsetAppliedKey = &DKProgressOffsetAppliedKey;
static NSHashTable<UIView *> *gDKProgressOffsetContainers;
static NSHashTable<UIView *> *gDKStoryIndicators;
static char kDKProgressFrameOffsetKey;
static char kDKProgressDockLiftKey;
static char kDKProgressDockRecordKey;
static BOOL gDKProgressDockRefreshing;

@interface DKProgressDockRecord : NSObject
@property (nonatomic, weak) UIView *relatedStack;
@property (nonatomic, weak) UIView *leftStack;
@property (nonatomic, weak) UIView *rightStack;
@property (nonatomic) BOOL managed;
@property (nonatomic) CGFloat dockTop;
@end
@implementation DKProgressDockRecord
@end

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

// posAdjustY 可以先被手势查询；只在 slider 真正写 frame 时快照配套偏移。
static NSNumber *DKProgressOffsetFrameApplied(AWEFeedProgressSlider *slider) {
    return objc_getAssociatedObject(slider, &kDKProgressFrameOffsetKey)
        ?: DKProgressOffsetApplied(DKProgressOffsetCore(slider));
}

static BOOL DKProgressDockGestureActive(UIView *slider, UIView *root) {
    AWEPlayInteractionViewController *page = (id)DKPlayInteractionControllerForView(slider);
    if ([page respondsToSelector:@selector(isSlidingPorgressSlider)] && [page isSlidingPorgressSlider]) return YES;
    // HUD 自身还有视频 pan/pinch；只检查进度条及它的容器，不能冻结正常刷视频。
    for (UIView *view = slider; view && view != root; view = view.superview) {
        for (UIGestureRecognizer *gesture in view.gestureRecognizers) {
            if (gesture.state == UIGestureRecognizerStateBegan
                || gesture.state == UIGestureRecognizerStateChanged) return YES;
        }
    }
    return NO;
}

// 使用 cell 在 viewport 的标准原点，不用正在翻页的 window y；相邻预加载页
// 得到同一布局，而不会在手势中被错误拉到当前屏幕底部。
static CGFloat DKProgressDockTop(AWEPlayInteractionViewController *page) {
    UIView *root = page.viewIfLoaded;
    UIWindow *window = root.window;
    if (!window || DKPlaybackOverlayIsPureControl(root)
        || !CGAffineTransformIsIdentity(root.transform)
        || CGRectGetWidth(window.bounds) >= CGRectGetHeight(window.bounds)
        || ([page respondsToSelector:@selector(isCommentVCShowing)] && [page isCommentVCShowing])) return NAN;
    UITableView *table = (id)DKFeedTableForView(root);
    BOOL waiting = NO;
    if (!table || !DKVideoFeedTableIsSelectedRoot(table, &waiting)) return NAN;
    CGRect dock = DKGlassTabBarFeedDockFrame(page);
    if (CGRectIsNull(dock) || CGRectIsEmpty(dock)) return NAN;
    UIView *cell = nil;
    for (UIView *view = root.superview; view && view != table; view = view.superview) {
        if ([view isKindOfClass:UITableViewCell.class]) { cell = view; break; }
    }
    if (!cell) return NAN;
    CGRect viewport = [table convertRect:table.bounds toView:window];
    CGRect inCell = [root convertRect:root.bounds toView:cell];
    if (CGRectGetWidth(viewport) <= 0.0 || fabs(CGRectGetWidth(inCell) - CGRectGetWidth(root.bounds)) > 0.5) return NAN;
    CGFloat pageTop = CGRectGetMinY(viewport) + CGRectGetMinY(inCell) - CGRectGetMinY(cell.bounds);
    return CGRectGetMinY(root.bounds) + CGRectGetMinY(dock) - pageTop;
}

static CGFloat DKProgressDockStackBaselineBottom(UIView *stack, UIView *root, CGFloat contentBottom) {
    if (!stack || !root || stack.superview != root || !isfinite(contentBottom)) return NAN;
    if (fabs(stack.transform.a - 1.0) >= 0.001 || fabs(stack.transform.d - 1.0) >= 0.001) return NAN;
    return CGRectGetMinY(DKAdjustLayoutFrame(stack)) + contentBottom - CGRectGetMinY(stack.bounds);
}

static void DKProgressOffsetSyncDock(UIView *container) {
    AWEFeedProgressSlider *slider = DKProgressOffsetSliderIn(container);
    AWEDProgressCoreContainer *core = DKProgressOffsetCore(slider);
    AWEArchEventDataController *edc = [core respondsToSelector:@selector(edc)] ? [core edc] : nil;
    AWEDProgressStateChangeContainer *state = DKProgressOffsetStateOf(core);
    NSNumber *applied = DKProgressOffsetFrameApplied(slider);
    if (!edc || !applied || !slider.superview
        || ![state respondsToSelector:@selector(reapplyCurrentStateAppearance)]) return;
    DKProgressDockRecord *record = objc_getAssociatedObject(container, &kDKProgressDockRecordKey);
    AWEPlayInteractionViewController *page = (id)DKPlayInteractionControllerForView(container);
    UIView *root = page.viewIfLoaded;
    CGFloat dockTop = DKProgressDockTop(page);
    long long phase = DKProgressOffsetState(core);
    // 拖动进度期间锁定已有位置，松手后的原生 frame/layout 回调再同步。
    if (isfinite(dockTop) && ((phase != DKProgressStateStable && phase != DKProgressStateWakeup)
        || DKProgressDockGestureActive(slider, root))) return;

    CGFloat lift = 0.0, relatedLift = 0.0, contentLift = 0.0;
    UIView *stack = nil, *leftStack = nil, *rightStack = nil;
    BOOL managed = NO;
    if (isfinite(dockTop) && !CGRectIsEmpty(slider.bounds)) {
        CGRect line = [slider convertRect:slider.bounds toView:root];
        CGPoint origin = [container convertPoint:CGPointZero toView:root];
        CGPoint unit = [container convertPoint:CGPointMake(0, 1) toView:root];
        CGFloat scaleY = unit.y - origin.y;
        if (!isfinite(scaleY) || fabs(scaleY - 1.0) > 0.001) return;
        stack = [page respondsToSelector:@selector(bottomContainerView)] ? page.bottomContainerView : nil;
        leftStack = [page respondsToSelector:@selector(leftContainerView)] ? page.leftContainerView : nil;
        rightStack = [page respondsToSelector:@selector(rightContainerView)] ? page.rightContainerView : nil;

        CGFloat relatedUpper = DKProgressDockStackBaselineBottom(stack, root, DKRelatedBarOffsetContentBottom(stack));
        BOOL hasRelated = isfinite(relatedUpper);
        CGFloat upper = relatedUpper;
        if (!hasRelated) {
            CGFloat leftUpper = DKProgressDockStackBaselineBottom(leftStack, root, DKInfoAppearanceContentBottom(leftStack));
            CGFloat rightUpper = DKProgressDockStackBaselineBottom(rightStack, root, DKInteractionAppearanceContentBottom(rightStack));
            if (isfinite(leftUpper)) upper = leftUpper;
            if (isfinite(rightUpper)) upper = isfinite(upper) ? MAX(upper, rightUpper) : rightUpper;
        }
        DKProgressDockGeometry geometry = DKProgressDockSolve(
            CGRectGetMaxY(line) + applied.doubleValue, CGRectGetHeight(line), dockTop, upper,
            DKAdjustValue(DKKeyProgressOffset), DKAdjustValue(DKKeyRelatedBarOffset));
        if (geometry.valid) {
            lift = geometry.automaticProgressLift;
            relatedLift = hasRelated ? geometry.automaticRelatedLift : 0.0;
            contentLift = geometry.hasUpper ? geometry.automaticRelatedLift : 0.0;
            managed = YES;
        }
    }
    if (!record && !managed) return;
    if (!record) {
        record = [DKProgressDockRecord new];
        objc_setAssociatedObject(container, &kDKProgressDockRecordKey, record, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (record.relatedStack != stack) DKRelatedBarOffsetSetAutomaticLift(record.relatedStack, 0.0);
    if (record.leftStack != leftStack) DKInfoAppearanceSetAutomaticLift(record.leftStack, 0.0);
    if (record.rightStack != rightStack) DKInteractionAppearanceSetAutomaticLift(record.rightStack, 0.0);
    record.relatedStack = managed ? stack : nil;
    record.leftStack = managed ? leftStack : nil;
    record.rightStack = managed ? rightStack : nil;
    record.managed = managed;
    record.dockTop = dockTop;
    DKRelatedBarOffsetSetAutomaticLift(stack, relatedLift);
    DKInfoAppearanceSetAutomaticLift(leftStack, contentLift);
    DKInteractionAppearanceSetAutomaticLift(rightStack, contentLift);
    CGFloat previous = [objc_getAssociatedObject(edc, &kDKProgressDockLiftKey) doubleValue];
    if (fabs(previous - lift) < 0.001) return;
    objc_setAssociatedObject(edc, &kDKProgressDockLiftKey, lift != 0 ? @(lift) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // 原生策略一起更新轨道、章节点、拖动热区和读数。没有独立视觉位移。
    [UIView performWithoutAnimation:^{ [state reapplyCurrentStateAppearance]; }];
}

void DKProgressOffsetRefreshDock(void) {
    if (gDKProgressDockRefreshing || !NSThread.isMainThread) return;
    gDKProgressDockRefreshing = YES;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    @try {
        [UIView performWithoutAnimation:^{
            for (UIView *container in gDKProgressOffsetContainers.allObjects) DKProgressOffsetSyncDock(container);
        }];
    } @finally {
        [CATransaction commit];
        gDKProgressDockRefreshing = NO;
    }
}

static BOOL DKProgressDockCanHit(UIView *view, UIWindow *window) {
    if (!view || view.window != window) return NO;
    for (UIView *node = view; node; node = node.superview) {
        if (node.hidden || node.alpha <= 0.01 || !node.userInteractionEnabled
            || DKAdjustFadeFactor(node) <= 0.01) return NO;
    }
    return YES;
}

UIView *DKProgressOffsetDockHitTest(UIView *bar, CGPoint point, UIEvent *event) {
    UIWindow *window = bar.window;
    if (!window || !CGRectContainsPoint(bar.bounds, point)) return nil;
    for (UIView *container in gDKProgressOffsetContainers.allObjects) {
        DKProgressDockRecord *record = objc_getAssociatedObject(container, &kDKProgressDockRecordKey);
        if (!record.managed) continue;
        AWEPlayInteractionViewController *page = (id)DKPlayInteractionControllerForView(container);
        if (!isfinite(DKProgressDockTop(page))) continue;
        CGRect dock = DKGlassTabBarFeedDockFrame(page);
        CGPoint inWindow = [bar convertPoint:point toView:window];
        if (inWindow.y >= CGRectGetMinY(dock)) continue;
        // 相邻 cell 可能也已注册；只转发当前屏内控件本身的命中。
        AWEFeedProgressSlider *slider = DKProgressOffsetSliderIn(container);
        if (DKProgressDockCanHit(slider, window)) {
            CGPoint local = [bar convertPoint:point toView:slider];
            // 在可见内容之间划分热区，先问原生 slider，避免搜索容器透明末尾抢走拖动。
            CGRect track = [slider convertRect:slider.bounds toView:window];
            CGRect lane = CGRectInset(track, 0.0, -DKProgressDockGap * 0.5);
            if (CGRectContainsPoint(lane, inWindow)) {
                UIView *hit = [slider hitTest:local withEvent:event];
                if (hit) return hit;
            }
        }
        UIView *stacks[3] = { record.relatedStack, record.leftStack, record.rightStack };
        for (NSUInteger i = 0; i < 3; i++) {
            UIView *stack = stacks[i];
            if (!DKProgressDockCanHit(stack, window)) continue;
            CGPoint local = [bar convertPoint:point toView:stack];
            if (CGRectContainsPoint(stack.bounds, local)) {
                UIView *hit = [stack hitTest:local withEvent:event];
                if (hit) return hit;
            }
        }
    }
    return nil;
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
    DKProgressOffsetRefreshDock();
    CGFloat base = 0;
    if (DKProgressOffsetMeasureBar(container, &base)) DKProgressOffsetStoreBase(DKKeyProgressBaseBottom, base);
}

static void DKProgressOffsetRefresh(void) {
    for (UIView *container in gDKProgressOffsetContainers.allObjects) {
        AWEDProgressStateChangeContainer *state =
            DKProgressOffsetStateOf(DKProgressOffsetCore(DKProgressOffsetSliderIn(container)));
        if ([state respondsToSelector:@selector(reapplyCurrentStateAppearance)]) [state reapplyCurrentStateAppearance];
    }
    DKProgressOffsetRefreshDock();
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

static void DKStoryIndicatorApply(UIView *view) {
    DKAdjustTransform(view, CGAffineTransformMakeTranslation(0, -DKAdjustValue(DKKeyStoryIndicatorOffset)));
}

void DKStoryIndicatorLayout(UIView *view) {
    if (!DKPlayInteractionControllerForView(view) || DKPlaybackOverlayIsPureControl(view)) return;
    if (!gDKStoryIndicators) gDKStoryIndicators = [NSHashTable weakObjectsHashTable];
    [gDKStoryIndicators addObject:view];
    DKStoryIndicatorApply(view);
    CGFloat base = 0;
    if (view.window && DKStoryIndicatorMeasure((AWEStoryProgressContainerView *)view, &base)) {
        DKProgressOffsetStoreBase(DKKeyStoryIndicatorBaseBottom, base);
    }
}

static void DKStoryIndicatorRefresh(void) {
    for (UIView *view in gDKStoryIndicators.allObjects) DKStoryIndicatorApply(view);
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
        [out appendFormat:@"  进度条 窗口frame=%@ 状态=%lld 已加上移=%@ 原生底边=%@\n",
            NSStringFromCGRect([slider convertRect:slider.bounds toView:nil]), DKProgressOffsetState(core),
            DKProgressOffsetApplied(core) ?: @"—", ok ? [NSString stringWithFormat:@"%.2fpt", base] : @"—"];
        DKProgressDockRecord *record = objc_getAssociatedObject(container, &kDKProgressDockRecordKey);
        if (record.managed) {
            UIView *root = DKPlayInteractionControllerForView(container).viewIfLoaded;
            CGRect line = [slider convertRect:slider.bounds toView:root];
            CGFloat contentBottom = DKRelatedBarOffsetContentBottom(record.relatedStack);
            CGFloat upper = isfinite(contentBottom) ? [record.relatedStack convertPoint:CGPointMake(0, contentBottom) toView:root].y : NAN;
            if (!isfinite(upper)) {
                CGFloat leftBottom = DKInfoAppearanceContentBottom(record.leftStack);
                CGFloat rightBottom = DKInteractionAppearanceContentBottom(record.rightStack);
                if (isfinite(leftBottom)) upper = [record.leftStack convertPoint:CGPointMake(0, leftBottom) toView:root].y;
                if (isfinite(rightBottom)) {
                    CGFloat rightY = [record.rightStack convertPoint:CGPointMake(0, rightBottom) toView:root].y;
                    upper = isfinite(upper) ? MAX(upper, rightY) : rightY;
                }
            }
            AWEArchEventDataController *edc = [core respondsToSelector:@selector(edc)] ? [core edc] : nil;
            [out appendFormat:@"    动态留白=%.0fpt 自动上移=%.2fpt 上间距=%.2fpt 下间距=%.2fpt\n",
                DKProgressDockGap, [objc_getAssociatedObject(edc, &kDKProgressDockLiftKey) doubleValue],
                CGRectGetMinY(line) - upper, record.dockTop - CGRectGetMaxY(line)];
        }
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
    offset += [objc_getAssociatedObject(edc, &kDKProgressDockLiftKey) doubleValue];
    if (edc) objc_setAssociatedObject(edc, DKProgressOffsetAppliedKey, @(offset), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return %orig + offset;
}

%end
%end

%hook AWEFeedProgressSlider
- (void)setFrame:(CGRect)frame {
    CGRect previous = self.frame;
    %orig;
    NSNumber *applied = DKProgressOffsetApplied(DKProgressOffsetCore(self));
    if (applied) objc_setAssociatedObject(self, &kDKProgressFrameOffsetKey, applied, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // 原生 layout 可以反复写同一个 frame；同值不能把容器再次置脏造成重排循环。
    if (!CGRectEqualToRect(previous, self.frame)) [self.superview setNeedsLayout];
}
%end

%group DKProgressDockGestureHooks
%hook AWEFeedProgressSlider
- (void)handleProgressGesture:(UIGestureRecognizer *)gesture {
    %orig;
    if (gesture.state == UIGestureRecognizerStateEnded || gesture.state == UIGestureRecognizerStateCancelled
        || gesture.state == UIGestureRecognizerStateFailed) {
        // 等原生拖动状态和手势状态一起退出，即使 Dock 已停帧也完成最后一次对齐。
        dispatch_async(dispatch_get_main_queue(), ^{ DKProgressOffsetRefreshDock(); });
    }
}
%end
%end

%group DKProgressDockAnimationHooks
%hook AWEFeedProgressSlider
- (BOOL)shouldUseAnimation {
    return gDKProgressDockRefreshing ? NO : %orig;
}
%end
%end

%ctor {
    %init;
    Class sliderClass = NSClassFromString(@"AWEFeedProgressSlider");
    if ([sliderClass instancesRespondToSelector:@selector(handleProgressGesture:)]) {
        %init(DKProgressDockGestureHooks);
    }
    if ([sliderClass instancesRespondToSelector:@selector(shouldUseAnimation)]) {
        %init(DKProgressDockAnimationHooks);
    }
    if ([NSClassFromString(@"AWEDProgressLayoutFeedStrategy") instancesRespondToSelector:@selector(posAdjustY)]) {
        %init(DKProgressOffsetFeedHooks);
    }

    DKSettingsRegister(DKKeyProgressOffset, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeAdjustSliderWithNote(DKKeyProgressOffset, @"进度条上移",
            @"上移：0 pt 为抖音原位。", ^NSString *(NSInteger value) { return DKProgressOffsetNote(value); },
            ^(__unused NSInteger value) { DKProgressOffsetRefresh(); });
        return DKSettingsWithInfo(item,
            @"整体上移视频底部的进度条，拖动与暂停加粗随之移动；左下昵称文案与右侧互动区不跟随。");
    });

    DKSettingsRegister(DKKeyStoryIndicatorOffset, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeAdjustSlider(DKKeyStoryIndicatorOffset, @"图片指示器上移",
            @"上移：0 pt 为抖音原位。", ^(__unused NSInteger value) { DKStoryIndicatorRefresh(); });
        return DKSettingsWithInfo(item,
            @"整体上移图文作品底部的图片指示器，点按与拖动切换图片随之移动；左下昵称文案与右侧互动区不跟随。");
    });
}
