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
//   - 动态 Dock 的文字基准按交互页记录，进度条与上方三栏复用同帧的 Dock 几何。
//   - 设置项登记在本文件 %ctor，布局见 DKSettingsLayout.m「外观定制 › 视频播放」。
//

#import "DKFeedLifecycle.h"
#import "DKProgressOffset.h"
#import "DKProgressTime.h"
#import <objc/runtime.h>
#import "DouyinHeaders.h"
#import "DKAdjustRange.h"
#import "DKKeys.h"
#import "DKPlaybackOverlay.h"
#import "DKSettings.h"
#import "DKSmartClean.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import "DKInfoAppearance.h"
#import "DKInteractionAppearance.h"
#import "DKRelatedBarOffset.h"
#import "DKGlassTabBar.h"
#import "DKInstagramStyle.h"
#import "DKTabBarCollapse.h"
#import "DKVideoFeedTable.h"
#import "DKVideoSwitchSpeed.h"
#import "DKFeedImmersionGeometry.h"
#import "DKVideoFullscreen.h"
#import "DKProgressDockGeometry.h"
#import "DKFeedDockTextLayout.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

static const long long DKProgressStateStable = 1;  // 状态机常态
static const long long DKProgressStateWakeup = 2;  // 状态机唤醒态（暂停、拖动）

// 记在进度条的 edc 上：抖音最近一次取 posAdjustY 时本插件加上的量。
static const void *DKProgressOffsetAppliedKey = &DKProgressOffsetAppliedKey;
static NSHashTable<UIView *> *gDKProgressOffsetContainers;
static NSHashTable<UIView *> *gDKProgressDockRoots;
static NSHashTable<UIView *> *gDKStoryIndicators;
static char kDKProgressFrameOffsetKey;
static char kDKProgressDockLiftKey;
static char kDKProgressDockRecordKey;
static char kDKStoryDockOwnerKey;
static char kDKProgressTrackReadyKey;
static char kDKProgressDetailCachedAnchorKey;
static BOOL gDKProgressDockRefreshing;

struct DKProgressDockLayoutScope {
    DKProgressDockLayoutScope() { gDKProgressDockRefreshing = YES; }
    ~DKProgressDockLayoutScope() { gDKProgressDockRefreshing = NO; }
};
static BOOL gDKProgressDockRefreshScheduled;
static CFRunLoopObserverRef gDKProgressIdlePrewarmObserver;
static NSMutableArray<void (^)(UIViewController *)> *gDKProgressSyncObservers;
static CGFloat gDKLastKnownVideoTrackHeight = 3.0;

void DKProgressOffsetRegisterSyncObserver(void (^observer)(UIViewController *page)) {
    if (!observer) return;
    if (!gDKProgressSyncObservers) gDKProgressSyncObservers = [NSMutableArray array];
    [gDKProgressSyncObservers addObject:[observer copy]];
}

static CGFloat gDKProgressActiveSyncDockTop = NAN;

CGFloat DKProgressOffsetActiveSyncDockTop(void) {
    return gDKProgressActiveSyncDockTop;
}

static void DKProgressOffsetNotifySyncObservers(UIViewController *page, CGFloat dockTop) {
    if (!page) return;
    NSUInteger count = gDKProgressSyncObservers.count;
    if (count == 0) return;
    CGFloat prevTop = gDKProgressActiveSyncDockTop;
    gDKProgressActiveSyncDockTop = dockTop;
    for (NSUInteger i = 0; i < count; i++) {
        void (^observer)(UIViewController *) = gDKProgressSyncObservers[i];
        if (observer) observer(page);
    }
    gDKProgressActiveSyncDockTop = prevTop;
}

// 单次测量原生左侧栏内可见作者头像的未平移顶边（root 坐标），供 120Hz 运动帧 O(1) 直接扣减 leftLift，彻底消除每帧 36 节点 BFS 与字符串分配。
static CGFloat DKProgressOffsetMeasureUntranslatedLeftAvatarTop(UIView *root, UIView *leftStack) {
    if (!root || !leftStack || leftStack.hidden || leftStack.alpha <= 0.01) return NAN;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:leftStack];
    NSUInteger idx = 0;
    CGFloat bestTop = NAN;
    CGFloat stackTy = DKAdjustDockTranslation(leftStack);
    while (idx < queue.count && idx < 36) {
        UIView *cur = queue[idx++];
        if (cur.hidden || cur.alpha <= 0.01) continue;
        NSString *cls = NSStringFromClass(cur.class);
        if ([cls containsString:@"Avatar"] || [cls containsString:@"ProfilePicture"]) {
            CGSize sz = cur.bounds.size;
            if (sz.width >= 24.0 && sz.width <= 64.0 && sz.height >= 24.0 && sz.height <= 64.0) {
                CGRect r = [cur convertRect:cur.bounds toView:root];
                CGFloat untranslatedTop = CGRectGetMinY(r) - stackTy;
                if (!isfinite(bestTop) || untranslatedTop < bestTop) bestTop = untranslatedTop;
            }
        }
        for (UIView *sub in cur.subviews) [queue addObject:sub];
    }
    return bestTop;
}

static CGFloat DKProgressOffsetFindNativeLeftAvatarTop(UIView *root, UIView *leftStack, CGFloat leftLift) {
    CGFloat untranslatedTop = DKProgressOffsetMeasureUntranslatedLeftAvatarTop(root, leftStack);
    return isfinite(untranslatedTop) ? (untranslatedTop - leftLift) : NAN;
}

// 图五硬性几何约束：无论普通底栏、SiriAI 收缩短线还是 TikTok 动态胶囊，右侧最低控件底边绝不低于左下角头像最上方那条线。
static CGFloat DKProgressOffsetResolveRightBottomLimitCached(AWEPlayInteractionViewController *page,
                                                             UIView *root,
                                                             UIView *unmaskedLeft,
                                                             BOOL hasCachedAvatarTop,
                                                             CGFloat cachedUntranslatedAvatarTop,
                                                             CGFloat dockTop,
                                                             CGFloat baseTarget,
                                                             CGFloat textLift) {
    CGFloat limit = baseTarget;
    if (DKInstagramAuthorOverlayActive()) {
        CGFloat insAvatarTop = DKInstagramAuthorTargetAvatarTopForPage(page, dockTop);
        if (isfinite(insAvatarTop)) {
            limit = isfinite(limit) ? MIN(limit, insAvatarTop) : insAvatarTop;
        }
    } else if (unmaskedLeft) {
        CGFloat nativeAvatarTop = hasCachedAvatarTop
            ? (isfinite(cachedUntranslatedAvatarTop) ? (cachedUntranslatedAvatarTop - textLift) : NAN)
            : DKProgressOffsetFindNativeLeftAvatarTop(root, unmaskedLeft, textLift);
        if (isfinite(nativeAvatarTop)) {
            limit = isfinite(limit) ? MIN(limit, nativeAvatarTop) : nativeAvatarTop;
        }
    }
    return limit;
}

@interface DKProgressDockRecord : NSObject
@property (nonatomic, weak) AWEPlayInteractionViewController *page;
@property (nonatomic, weak) UITableView *table;
@property (nonatomic, weak) UIView *progressContainer;
@property (nonatomic) BOOL trackingProgressGesture;
@property (nonatomic, weak) UIView *anchoredTrackContainer;
@property (nonatomic, weak) AWEStoryProgressContainerView *storyIndicator;
@property (nonatomic, weak) UICollectionView *storyCollection;
@property (nonatomic, copy) NSString *storyWorkID;
@property (nonatomic) CGRect storyLine;
@property (nonatomic) CGFloat storyLayoutTop;
@property (nonatomic) BOOL usesStory;
@property (nonatomic, strong) NSHashTable<UIView *> *tracks;
@property (nonatomic, weak) UIView *relatedStack;
@property (nonatomic, weak) UIView *leftStack;
@property (nonatomic, weak) UIView *rightStack;
@property (nonatomic, strong) DKFeedDockTextLayout *text;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSDictionary *> *samples;
@property (nonatomic, copy) NSString *itemID;
@property (nonatomic) DKFeedDockLaneMask dirtyLanes;
@property (nonatomic) BOOL hasMeasuredGeometry;
@property (nonatomic) BOOL prewarmed;
@property (nonatomic) BOOL needsTextMeasurement;
@property (nonatomic) BOOL deferredTextMeasurement;
@property (nonatomic) BOOL deferredDockSync;
@property (nonatomic) BOOL deferredAuthorSync;
@property (nonatomic) BOOL inHostTemporaryOffset;
@property (nonatomic) BOOL managed;
@property (nonatomic) BOOL hasNativeTrackBottom;
@property (nonatomic) CGFloat nativeTrackBottom;
@property (nonatomic) CGFloat anchoredContainerBottom;
@property (nonatomic, weak) UIView *cellView;
@property (nonatomic, weak) AWEFeedProgressSlider *cachedSlider;
@property (nonatomic) CGSize measuredRootSize;
@property (nonatomic) CGFloat measuredLeftHeight;
@property (nonatomic) CGFloat measuredRightHeight;
@property (nonatomic) CGFloat measuredRelatedHeight;
@property (nonatomic) CGFloat measuredLeftOriginY;
@property (nonatomic) CGFloat measuredRightOriginY;
@property (nonatomic) CGFloat measuredRelatedOriginY;
@property (nonatomic) CGFloat measuredNativeAvatarTop;
@property (nonatomic) BOOL hasMeasuredNativeAvatarTop;
@property (nonatomic) CGFloat dockTop;
@property (nonatomic) CGFloat progressHeight;
@property (nonatomic) CGFloat trackManualOffset;
@property (nonatomic) CGFloat upperBottom;
@property (nonatomic) CGFloat nativeUpperBottom;
@property (nonatomic) CGFloat textClearance;
@property (nonatomic) CGFloat rightClearance;
@property (nonatomic) CGFloat nativeRightBottom;
@property (nonatomic, copy) NSString *normalizedOverhangItemID;
@property (nonatomic) CGSize normalizedOverhangRootSize;
@property (nonatomic) CGFloat normalizedLeftHeight;
@property (nonatomic) CGFloat normalizedRightHeight;
@property (nonatomic) CGFloat normalizedRelatedHeight;
@property (nonatomic) BOOL hasNormalizedOverhangStamp;
@end
@implementation DKProgressDockRecord
@end

static void DKProgressOffsetScheduleIdlePrewarm(void);

static CGRect DKStoryIndicatorLine(AWEStoryProgressContainerView *view, UIView *bindingCell, UICollectionView **collectionOut);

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

static BOOL DKProgressDockGestureActive(UIView *slider, UIView *root, AWEPlayInteractionViewController *page) {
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

// Valid only for one synchronous layout or hit-test pass. Adjacent cells of
// the same feed share a viewport and a published Dock outline.
typedef struct {
    __unsafe_unretained UITableView *table;
    __unsafe_unretained UITabBarController *tabs;
    CGRect dock;
    CGRect viewport;
} DKDockViewport;

// 使用 cell 在 viewport 的标准原点，不用正在翻页的 window y；相邻预加载页
// 得到同一布局，而不会在手势中被错误拉到当前屏幕底部。
static CGFloat DKProgressDockTop(AWEPlayInteractionViewController *page, DKDockViewport *shared) {
    UIView *root = page.viewIfLoaded;
    UIWindow *window = root.window;
    if (!window || DKPlaybackOverlayIsPureControl(root)
        || !CGAffineTransformIsIdentity(root.transform)
        || CGRectGetWidth(window.bounds) >= CGRectGetHeight(window.bounds)
        || ([page respondsToSelector:@selector(isCommentVCShowing)] && [page isCommentVCShowing])) return NAN;
    UITableView *table = (id)DKFeedTableForView(root);
    if (!table) return NAN;
    UITabBarController *tabs = page.tabBarController;
    if (shared->table != table || shared->tabs != tabs) {
        BOOL waiting = NO;
        if (!DKVideoFeedTableIsSelectedRoot(table, &waiting)) return NAN;
        shared->table = table;
        shared->tabs = tabs;
        shared->dock = DKGlassTabBarFeedDockFrame(page);
        if (!CGRectIsNull(shared->dock)) shared->viewport = [table convertRect:table.bounds toView:window];
    }
    CGRect dock = shared->dock;
    if (CGRectIsNull(dock) || CGRectIsEmpty(dock)) return NAN;
    UIView *cell = nil;
    for (UIView *view = root.superview; view && view != table; view = view.superview) {
        if ([view isKindOfClass:UITableViewCell.class]) { cell = view; break; }
    }
    if (!cell) return NAN;
    CGRect viewport = shared->viewport;
    CGRect inCell = [root convertRect:root.bounds toView:cell];
    if (CGRectGetWidth(viewport) <= 0.0 || fabs(CGRectGetWidth(inCell) - CGRectGetWidth(root.bounds)) > 0.5) return NAN;
    return DKProgressDockPageTop(CGRectGetMinY(dock), CGRectGetMinY(viewport), CGRectGetMinY(inCell),
                                 CGRectGetMinY(cell.bounds), CGRectGetMinY(root.bounds));
}

static BOOL DKProgressDockInsMasksLeftStack(UIView *left) {
    return left.layer.mask && CGRectIsEmpty(left.layer.mask.bounds) && DKInstagramAuthorOverlayActive();
}

static BOOL DKProgressDockCommitTrack(UIView *container, CGFloat lift) {
    AWEFeedProgressSlider *slider = DKProgressOffsetSliderIn(container);
    AWEDProgressCoreContainer *core = DKProgressOffsetCore(slider);
    AWEArchEventDataController *edc = [core respondsToSelector:@selector(edc)] ? [core edc] : nil;
    AWEDProgressStateChangeContainer *state = DKProgressOffsetStateOf(core);
    if (!edc || ![state respondsToSelector:@selector(reapplyCurrentStateAppearance)]) return NO;
    CGFloat committed = [objc_getAssociatedObject(edc, &kDKProgressDockLiftKey) doubleValue];
    // 保留 lift==0 的精确还原，同时为稳态重提交设置大于 @3x 1px(0.333pt) 的死区，避免像素取整引发重排抖动。
    if (lift != 0.0 && fabs(committed - lift) < 0.35) return NO;
    if (lift == 0.0 && fabs(committed) < 0.001) return NO;
    objc_setAssociatedObject(edc, &kDKProgressDockLiftKey, lift != 0 ? @(lift) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [state reapplyCurrentStateAppearance];
    return YES;
}

static void DKProgressDockRestoreTrack(UIView *container) {
    DKAdjustSetDockTranslation(container, 0.0);
    DKProgressDockCommitTrack(container, 0.0);
}

static void DKProgressDockPlaceTrack(UIView *container, CGRect measured, CGFloat targetBottom, CGFloat lift, BOOL commit) {
    if (commit && DKProgressDockCommitTrack(container, lift)) {
        UIView *slider = DKProgressOffsetSliderIn(container);
        if (!slider) return;
        measured = [slider convertRect:slider.bounds toView:container.superview];
    }
    if (!CGRectIsEmpty(measured)) {
        CGFloat translation = DKProgressDockTrackTranslation(targetBottom, CGRectGetMaxY(measured),
                                                             DKAdjustDockTranslation(container));
        DKAdjustSetDockTranslation(container, fabs(translation) < 0.00001 ? 0 : translation);
    }
}

static DKProgressDockRecord *DKProgressDockRegister(AWEPlayInteractionViewController *page) {
    if (!NSThread.isMainThread) return nil;
    UIView *root = page.viewIfLoaded;
    if (!root) return nil;
    DKProgressDockRecord *record = objc_getAssociatedObject(root, &kDKProgressDockRecordKey);
    if (!record) {
        record = [DKProgressDockRecord new];
        if (!gDKProgressDockRoots) gDKProgressDockRoots = [NSHashTable weakObjectsHashTable];
        [gDKProgressDockRoots addObject:root];
        objc_setAssociatedObject(root, &kDKProgressDockRecordKey, record, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    record.page = page;
    UITableView *table = (id)DKFeedTableForView(root);
    if (record.table != table) {
        record.table = table;
        record.cellView = nil;
        record.deferredDockSync = YES;
    }
    return record;
}

CGFloat DKProgressHUDOverflow(UIView *child, CGFloat bottom) {
    UIView *root = child.superview;
    CGFloat height = CGRectGetHeight(root.bounds);
    if (!root || bottom <= height + 1 || ![root.nextResponder isKindOfClass:%c(AWEPlayInteractionViewController)]
        || !CGAffineTransformIsIdentity(root.transform)) return 0;
    UIView *table = DKFeedTableForView(root);
    CGFloat original = DKVideoFeedTableOriginalHeight(table).doubleValue;
    if (!original || fabs(original - height) > 1 || CGRectGetWidth(root.bounds) >= height) return 0;
    AWEPlayInteractionViewController *page = (id)root.nextResponder;
    if ([page respondsToSelector:@selector(isCommentVCShowing)] && page.isCommentVCShowing) return 0;
    return DKFeedHUDOverflow(bottom, height, CGRectGetHeight(table.bounds));
}

// Handles constraints committed before attachment or before the HUD was pinned.
static void DKProgressRepairHUDChildren(AWEPlayInteractionViewController *page) {
    UIView *root = page.viewIfLoaded;
    UIView *table = DKFeedTableForView(root);
    if (!root || !table || !DKVideoFeedTableOriginalHeight(table)) return;
    for (UIView *view in root.subviews) {
        if (![view isKindOfClass:%c(AWEElementStackView)] && ![view isKindOfClass:%c(AWEDPlayerProgressContainerView)]) continue;
        CGFloat correction = DKProgressHUDOverflow(view, CGRectGetMaxY(DKAdjustLayoutFrame(view)));
        if (correction > 0) {
            [UIView performWithoutAnimation:^{ view.center = CGPointMake(view.center.x, view.center.y - correction); }];
        }
    }
}

static BOOL DKProgressTableInMotion(UITableView *table) {
    return table != nil && (table.dragging || table.decelerating || DKVideoSwitchSpeedIsAnimatingTable(table));
}

static BOOL DKProgressPageIsDetail(UIView *root, DKProgressDockRecord *record) {
    UITableView *table = record.table ?: (UITableView *)DKFeedTableForView(root);
    return [table isKindOfClass:%c(AWEAwemeDetailTableView)];
}

static BOOL DKProgressDockSpacingActive(void) {
    return DKTabBarCollapseUsesFeedMotion(DKTabBarCollapseCurrentSide())
        || DKInstagramBottomDockActive()
        || DKGlassTabBarActive();
}

static BOOL DKProgressDockInMotion(DKProgressDockRecord *record) {
    return DKGlassTabBarFeedMotionBusy()
        || (DKInstagramBottomDockActive() && DKInstagramDockMotionBusy())
        || DKProgressTableInMotion(record.table);
}

static CGFloat DKProgressDockStackOriginY(UIView *stack) {
    return stack ? CGRectGetMinY(DKAdjustLayoutFrame(stack)) : 0.0;
}

static BOOL DKProgressDockOriginsChanged(DKProgressDockRecord *record, UIView *left, UIView *right, UIView *related) {
    return fabs(DKProgressDockStackOriginY(left) - record.measuredLeftOriginY) > 0.5
        || fabs(DKProgressDockStackOriginY(right) - record.measuredRightOriginY) > 0.5
        || fabs(DKProgressDockStackOriginY(related) - record.measuredRelatedOriginY) > 0.5;
}

static CGFloat DKProgressDockMaxStackBottomInRoot(UIView *root, UIView *left, UIView *right, UIView *related) {
    if (!root) return 0.0;
    CGFloat maxBottom = 0.0;
    UIView *stacks[3] = { left, right, related };
    for (NSUInteger i = 0; i < 3; i++) {
        UIView *s = stacks[i];
        if (!s || s.superview != root || s.hidden) continue;
        CGRect layoutRect = DKAdjustLayoutFrame(s);
        if (CGRectIsEmpty(layoutRect)) continue;
        CGFloat maxY = CGRectGetMaxY(layoutRect);
        if (isfinite(maxY) && maxY > maxBottom) maxBottom = maxY;
    }
    return maxBottom;
}

static UIView *DKProgressDockActiveTrack(UIView *root, NSHashTable<UIView *> *containers,
                                         CGRect *trackRect, NSNumber **appliedOffset, CGFloat *mountedHeight) {
    for (UIView *container in containers.allObjects) {
        if (container.superview != root) continue;
        AWEFeedProgressSlider *slider = DKProgressOffsetSliderIn(container);
        if (CGRectIsEmpty(slider.bounds)) continue;
        CGFloat height = CGRectGetHeight(slider.bounds);
        if (isfinite(height)) *mountedHeight = MAX(*mountedHeight, height);
        AWEDProgressCoreContainer *core = DKProgressOffsetCore(slider);
        NSNumber *applied = DKProgressOffsetFrameApplied(slider);
        long long phase = DKProgressOffsetState(core);
        if (!applied || (phase != DKProgressStateStable && phase != DKProgressStateWakeup)) continue;
        CGPoint zero = [container convertPoint:CGPointZero toView:root];
        CGPoint unit = [container convertPoint:CGPointMake(0, 1) toView:root];
        if (fabs(unit.y - zero.y - 1.0) > 0.001) continue;
        CGRect line = [slider convertRect:slider.bounds toView:root];
        if (!isfinite(CGRectGetMaxY(line)) || CGRectIsEmpty(line)) continue;
        *trackRect = line;
        *mountedHeight = CGRectGetHeight(line);
        if (phase == DKProgressStateStable && *mountedHeight > 0.5 && *mountedHeight <= 16.0) {
            gDKLastKnownVideoTrackHeight = *mountedHeight;
        }
        *appliedOffset = applied;
        return container;
    }
    return nil;
}

static void DKProgressOffsetClearDock(DKProgressDockRecord *record, UIView *root) {
    if (!record || (!record.managed && !record.prewarmed && !record.text && !record.hasMeasuredGeometry)) return;
    [record.text restore];
    if (record.leftStack.superview == root) DKAdjustSetDockTranslation(record.leftStack, 0.0);
    if (record.rightStack.superview == root) DKAdjustSetDockTranslation(record.rightStack, 0.0);
    if (record.relatedStack.superview == root) DKAdjustSetDockTranslation(record.relatedStack, 0.0);
    if (record.storyIndicator.superview == root) DKAdjustSetDockTranslation(record.storyIndicator, 0);
    if (record.progressContainer.superview == root) DKProgressDockRestoreTrack(record.progressContainer);
    record.trackingProgressGesture = NO;
    record.progressContainer = nil;
    record.anchoredTrackContainer = nil;
    record.hasNativeTrackBottom = NO;
    record.nativeTrackBottom = 0;
    record.anchoredContainerBottom = 0;
    record.cellView = nil;
    record.cachedSlider = nil;
    record.measuredRootSize = CGSizeZero;
    record.measuredLeftHeight = 0;
    record.measuredRightHeight = 0;
    record.measuredRelatedHeight = 0;
    record.measuredLeftOriginY = 0;
    record.measuredRightOriginY = 0;
    record.measuredRelatedOriginY = 0;
    record.measuredNativeAvatarTop = NAN;
    record.hasMeasuredNativeAvatarTop = NO;
    record.leftStack = nil;
    record.rightStack = nil;
    record.relatedStack = nil;
    record.progressHeight = 0;
    record.upperBottom = NAN;
    record.nativeUpperBottom = NAN;
    record.textClearance = 0;
    record.rightClearance = 0;
    record.nativeRightBottom = NAN;
    record.normalizedOverhangItemID = nil;
    record.normalizedOverhangRootSize = CGSizeZero;
    record.normalizedLeftHeight = 0;
    record.normalizedRightHeight = 0;
    record.normalizedRelatedHeight = 0;
    record.hasNormalizedOverhangStamp = NO;
    record.dirtyLanes = DKFeedDockLaneAll;
    record.hasMeasuredGeometry = NO;
    record.prewarmed = NO;
    record.needsTextMeasurement = YES;
    record.deferredTextMeasurement = NO;
    record.inHostTemporaryOffset = NO;
    record.managed = NO;
    record.usesStory = NO;
}

@protocol DKProgressDockPageModel
- (AWEAwemeModel *)model;
@end

static NSString *DKProgressDockItemID(AWEPlayInteractionViewController *page) {
    if (![page respondsToSelector:@selector(model)]) return nil;
    id model = [(id<DKProgressDockPageModel>)page model];
    return [model respondsToSelector:@selector(itemID)] ? [model itemID] : nil;
}

static BOOL DKProgressDockPageExpectsVideoTrack(AWEPlayInteractionViewController *page, BOOL hasStory) {
    if (hasStory || ![page respondsToSelector:@selector(model)]) return NO;
    id model = [(id<DKProgressDockPageModel>)page model];
    if (!model) return NO;
    @try {
        id awemeType = [model valueForKey:@"awemeType"];
        if ([awemeType respondsToSelector:@selector(integerValue)] && [awemeType integerValue] == 68) return NO;
        return [model valueForKey:@"video"] != nil;
    } @catch (__unused NSException *e) {
        return NO;
    }
}

static void DKProgressDockSample(DKProgressDockRecord *record) {
    CGFloat progress = DKGlassTabBarCurrentFeedShown();
    NSInteger checkpoint = lround(progress * 4);
    CGFloat distance = fabs(progress - checkpoint * 0.25);
    if (distance > 0.08) return;
    DKTabBarCollapseSide side = DKTabBarCollapseCurrentSide();
    BOOL hidden = DKGlassTabBarFeedLineIsHidden();
    NSString *mode = side == DKTabBarCollapseSideSiriai ? @"SiriAI" : @"TikTok";
    NSNumber *key = @(side * 10 + checkpoint * 2 + hidden);
    NSNumber *prior = record.samples[key][@"distance"];
    if (prior && distance >= prior.doubleValue - 0.002) return;
    if (!record.samples) record.samples = [NSMutableDictionary dictionary];
    CGFloat top = record.dockTop, bottom = record.upperBottom, height = record.progressHeight;
    NSString *track = record.usesStory ? @"photo" : (height > 0 ? @"video" : @"none");
    NSString *(^rows)(void) = [record.text geometryDescriptionSnapshot];
    // Only materialize the human-readable row dump when the inspector asks.
    record.samples[key] = @{@"distance": @(distance), @"geometry": ^{
        return [NSString stringWithFormat:@"    %@ %ld%%%@ actual=%.3f dockTop=%.3f contentBottom=%.3f trackHeight=%.3f track=%@%@",
            mode, (long)(checkpoint * 25), hidden ? @" 短线隐藏" : @"", progress, top, bottom, height, track, rows()];
    }};
}

static BOOL gDKColdStartVerifyScheduled = NO;

static void DKProgressOffsetScheduleColdStartVerify(void) {
    if (gDKColdStartVerifyScheduled) return;
    gDKColdStartVerifyScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.06 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DKProgressOffsetRequestDockResync();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DKProgressOffsetRequestDockResync();
    });
}

// 递归测量节点内真实可见光学内容（UILabel/YYLabel/UITextView 字形绘制框、有图 UIImageView、带实底/毛玻璃圆角胶囊）
// 在 root 下的未平移底边，彻底剔除 AWEPlayInteractionDescriptionElement / TimestampElement 底部的 12pt 透明空内边距，
// 杜绝将透明容器空框计入防重叠护栏导致文案与进度条之间间距被多顶高 12~16pt。
static CGFloat DKProgressOffsetMeasureNodeOpticalBottomInRoot(UIView *node, UIView *root,
                                                              CGFloat accumDockTy, NSUInteger depth) {
    if (!node || !root || depth > 6 || node.hidden || node.alpha <= 0.01
        || DKAdjustIsSmartCollapsed(node) || DKAdjustIsRowRemoved(node) || DKAdjustFadeFactor(node) <= 0.01
        || CGRectIsEmpty(node.bounds)) {
        return NAN;
    }
    CGFloat totalTy = accumDockTy + DKAdjustDockTranslation(node);

    CGRect textRect = DKFeedDockTextDrawingRect(node);
    if (!CGRectIsNull(textRect) && !CGRectIsEmpty(textRect)) {
        CGRect inRoot = [node convertRect:textRect toView:root];
        return CGRectGetMaxY(inRoot) - totalTy;
    }

    if ([node isKindOfClass:UIImageView.class]) {
        UIImageView *iv = (UIImageView *)node;
        if (!iv.image) return NAN;
        CGRect inRoot = [node convertRect:node.bounds toView:root];
        return CGRectGetMaxY(inRoot) - totalTy;
    }

    BOOL hasVisibleChrome = [node isKindOfClass:UIVisualEffectView.class];
    if (!hasVisibleChrome && node.layer.cornerRadius >= 3.5) {
        if (node.backgroundColor && CGColorGetAlpha(node.backgroundColor.CGColor) > 0.04) {
            hasVisibleChrome = YES;
        } else if (node.layer.backgroundColor && CGColorGetAlpha(node.layer.backgroundColor) > 0.04) {
            hasVisibleChrome = YES;
        } else if (node.layer.borderWidth > 0.2 && node.layer.borderColor
                   && CGColorGetAlpha(node.layer.borderColor) > 0.05) {
            hasVisibleChrome = YES;
        }
    }

    CGFloat maxBottom = NAN;
    if (hasVisibleChrome) {
        CGRect chromeInRoot = [node convertRect:node.bounds toView:root];
        maxBottom = CGRectGetMaxY(chromeInRoot) - totalTy;
    }

    NSArray<UIView *> *children = [node isKindOfClass:UIStackView.class]
        ? ((UIStackView *)node).arrangedSubviews : node.subviews;
    for (UIView *child in children) {
        CGFloat childB = DKProgressOffsetMeasureNodeOpticalBottomInRoot(child, root, totalTy, depth + 1);
        if (isfinite(childB) && (!isfinite(maxBottom) || childB > maxBottom)) {
            maxBottom = childB;
        }
    }

    // 叶子自绘控件（无子视图且非纯透明 UIView 容器，如自定义进度圆环/音乐碟片视图）兜底取自身边界
    if (!isfinite(maxBottom) && children.count == 0 && ![node isMemberOfClass:UIView.class]) {
        CGRect leafInRoot = [node convertRect:node.bounds toView:root];
        maxBottom = CGRectGetMaxY(leafInRoot) - totalTy;
    }
    return maxBottom;
}

// 测量栈内真实可见行（非隐藏、非0尺寸）在 root 下的未平移视觉底边（排除透明空内边距，兼容 85% 缩放与多行 Emoji 文案）
static CGFloat DKProgressOffsetMeasureUntranslatedVisibleStackBottom(UIView *root, UIView *stack) {
    if (!root || !stack || stack.superview != root || stack.hidden || stack.alpha <= 0.01) return NAN;
    CGFloat stackTy = DKAdjustDockTranslation(stack);
    NSArray<UIView *> *rows = [stack isKindOfClass:UIStackView.class]
        ? ((UIStackView *)stack).arrangedSubviews : stack.subviews;
    CGFloat maxBottom = NAN;
    for (UIView *row in rows) {
        CGFloat candidateBottom = DKProgressOffsetMeasureNodeOpticalBottomInRoot(row, root, stackTy, 0);
        if (isfinite(candidateBottom) && (!isfinite(maxBottom) || candidateBottom > maxBottom)) {
            maxBottom = candidateBottom;
        }
    }
    return maxBottom;
}

// Use the actual author row, not the stack's top (danmaku and links can
// precede it). A record or listen entry below Share is not an action row.
static CGFloat DKProgressAlignNativeActions(DKProgressDockRecord *record, CGFloat textLift,
                                             CGFloat rightLift, CGFloat manualLift) {
    UIStackView *left = (UIStackView *)record.leftStack;
    UIStackView *right = (UIStackView *)record.rightStack;
    if (![left isKindOfClass:UIStackView.class] || ![right isKindOfClass:UIStackView.class]
        || left.hidden || right.hidden) return rightLift;
    CGRect name = CGRectNull;
    for (UIView *row in left.arrangedSubviews) {
        if (row.hidden || DKAdjustFadeFactor(row) <= 0.01 || !DKInfoRowIsNickname(row)) continue;
        name = [record.text drawingBeforeLiftForRow:row];
        if (!CGRectIsEmpty(name)) break;
    }
    if (CGRectIsEmpty(name)) return rightLift;
    for (UIView *row in right.arrangedSubviews.reverseObjectEnumerator) {
        if (!DKInteractionRowHasVisibleAction(row)) continue;
        CGRect action = [record.text drawingBeforeLiftForRow:row];
        if (!CGRectIsEmpty(action)) {
            return DKProgressActionLift(textLift, CGRectGetMinY(name), CGRectGetMaxY(action), manualLift, rightLift);
        }
    }
    return rightLift;
}

// Preloaded, returning and visible cells share the same text clearance.
// Only the moving Dock path uses the cached result between measurements.
static void DKProgressApplyMeasuredText(DKProgressDockRecord *record, CGFloat dockTop,
                                        CGFloat target, CGFloat timeReserve) {
    AWEPlayInteractionViewController *page = record.page;
    UIView *root = page.viewIfLoaded;
    UIView *left = record.leftStack, *right = record.rightStack, *related = record.relatedStack;
    CGFloat upper = record.nativeUpperBottom;
    CGFloat textTarget = target - timeReserve;
    BOOL hasVisibleRelated = (related != nil && !related.hidden && related.alpha > 0.01
        && CGRectGetHeight(related.bounds) > 1.0);
    CGFloat relatedVisualBottom = hasVisibleRelated ? DKProgressOffsetMeasureUntranslatedVisibleStackBottom(root, related) : NAN;
    hasVisibleRelated = isfinite(relatedVisualBottom);
    CGFloat textLift = isfinite(upper) ? upper - target : 0;
    if (!hasVisibleRelated && timeReserve > 0.0 && left && !DKInstagramAuthorOverlayActive()) {
        CGFloat curLeftAppLift = -(left.transform.ty - DKAdjustDockTranslation(left));
        CGFloat missingLeftTime = MAX(0.0, timeReserve - MAX(0.0, curLeftAppLift - DKAdjustValue(DKKeyInfoOffset)));
        textLift += missingLeftTime;
    }
    // 防重叠硬护栏：底部「相关搜索」栏、多行文案及「显示视频时长（上方）」读数（0:02 / 4:40）全路径净空保护。
    // 注意 MeasureUntranslatedVisibleStackBottom 仅扣除了 Dock 平移（已包含 appearance.ty），此处只加回用户手动负向微调，绝不二次相减。
    if (hasVisibleRelated && isfinite(target)) {
        CGFloat relatedManual = DKAdjustValue(DKKeyRelatedBarOffset);
        if (relatedVisualBottom <= CGRectGetHeight(root.bounds) + 52.0) {
            textLift = (CGFloat)DKProgressDockEnforceBottomClearance(
                textLift, relatedVisualBottom + relatedManual, textTarget);
        }
    }
    if (left && !DKInstagramAuthorOverlayActive() && isfinite(textTarget)) {
        CGFloat leftUserManual = DKAdjustValue(DKKeyInfoOffset);
        CGFloat leftVisualBottom = DKProgressOffsetMeasureUntranslatedVisibleStackBottom(root, left);
        if (isfinite(leftVisualBottom) && leftVisualBottom <= CGRectGetHeight(root.bounds) + 6.0) {
            // applyWithLift 对左栈实际写入 (-textLift + leftGapCorrection)，必须将 leftGapCorrection 一并计入底边净空护栏，
            // 严禁诸如朋友页「私信 xxx」快捷回复胶囊（AFDNewFastReplyView）因正值 gap 补偿被反向下压贴住图片指示器或底栏！
            CGFloat gapCorr = isfinite(record.text.leftGapCorrection) ? MAX(0.0, record.text.leftGapCorrection) : 0.0;
            // Without a footer, pin the caption to the track independently
            // of the music row and of the previous cell's bottom inset.
            CGFloat captionLift = leftVisualBottom + leftUserManual + gapCorr - textTarget;
            textLift = hasVisibleRelated ? MAX(textLift, captionLift) : captionLift;
        }
    }
    CGFloat rightLift = textLift;
    if (timeReserve > 0.0 && right) {
        CGFloat curRightAppLift = -(right.transform.ty - DKAdjustDockTranslation(right));
        CGFloat missingRightTime = MAX(0.0, timeReserve - MAX(0.0, curRightAppLift - DKAdjustValue(DKKeyInteractionOffset)));
        rightLift = MAX(rightLift, (isfinite(upper) ? (upper - target) : 0.0) + missingRightTime);
    }
    if (right && isfinite(record.nativeRightBottom)) {
        CGFloat rightLimit = DKProgressOffsetResolveRightBottomLimitCached(
            page, root, left, record.hasMeasuredNativeAvatarTop, record.measuredNativeAvatarTop, dockTop, textTarget, textLift);
        if (DKInstagramAuthorOverlayActive()) {
            rightLift = MAX(rightLift, record.nativeRightBottom - rightLimit);
        } else if (isfinite(rightLimit) && rightLimit < textTarget) {
            rightLift = MAX(rightLift, record.nativeRightBottom - rightLimit);
        }
    }
    if (right && isfinite(textTarget)) {
        CGFloat rightUserManual = DKAdjustValue(DKKeyInteractionOffset);
        if (!DKInstagramAuthorOverlayActive()) {
            rightLift = DKProgressAlignNativeActions(record, textLift, rightLift, rightUserManual);
        }
        CGFloat rightVisualBottom = DKProgressOffsetMeasureUntranslatedVisibleStackBottom(root, right);
        if (isfinite(rightVisualBottom) && rightVisualBottom <= CGRectGetHeight(root.bounds) + 6.0) {
            rightLift = (CGFloat)DKProgressDockEnforceBottomClearance(
                rightLift, rightVisualBottom + rightUserManual, textTarget);
        }
    }
    // The live Dock path must retain the same time/related-row clearance as
    // the measured frame, including when a swipe reverses before settling.
    record.textClearance = isfinite(upper) ? textLift - (upper - target) : 0;
    record.rightClearance = rightLift - textLift;
    record.upperBottom = record.text.contentBottom - textLift;
    [record.text applyWithLift:textLift rightLift:rightLift];
}

static void DKProgressPlacePreloadedText(DKProgressDockRecord *record, CGFloat dockTop) {
    AWEPlayInteractionViewController *page = record.page;
    BOOL story = record.storyIndicator && record.storyIndicator.superview == page.viewIfLoaded
        && [record.storyWorkID isEqualToString:record.itemID] && !CGRectIsEmpty(record.storyLine)
        && !record.storyIndicator.hidden;
    CGFloat height = story ? CGRectGetHeight(record.storyLine) : 0;
    if (!story && DKProgressDockPageExpectsVideoTrack(page, NO)) {
        height = record.progressHeight > 0 && !record.usesStory ? record.progressHeight : gDKLastKnownVideoTrackHeight;
    }
    CGFloat target = dockTop - DKProgressDockGap;
    if (height > 0) target -= height + DKProgressDockGap;
    CGFloat reserve = !story && height > 0 ? DKProgressTimeLift(record.leftStack ?: record.rightStack) : 0;
    DKProgressApplyMeasuredText(record, dockTop, target, reserve);
    if (DKInstagramAuthorOverlayActive()) DKInstagramAuthorSyncLayoutForPageWithDockTop(page, dockTop);
}

static UIView *DKProgressFindVisibleChatGlassInView(UIView *view, NSUInteger depth) {
    if (!view || depth > 3 || view.hidden || view.alpha <= 0.01) return nil;
    static Class glassCls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ glassCls = NSClassFromString(@"DKChatGlassView"); });
    if (glassCls && [view isKindOfClass:glassCls]) {
        CGFloat h = CGRectGetHeight(view.bounds);
        if (h >= 24.0 && h <= 88.0) return view;
    }
    for (UIView *sub in view.subviews) {
        UIView *hit = DKProgressFindVisibleChatGlassInView(sub, depth + 1);
        if (hit) return hit;
    }
    return nil;
}

static AWECommentInputBackgroundView *DKProgressFindRestingDetailInputBar(UITableView *table,
                                                                          UITableViewCell *cell,
                                                                          UIWindow *window,
                                                                          CGRect vpWin,
                                                                          BOOL *cellHostedOut) {
    static Class barCls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ barCls = NSClassFromString(@"AWECommentInputBackgroundView"); });
    if (!barCls || !table || !window) return nil;
    UIView *hosts[3] = { table.superview, cell.contentView, cell };
    for (NSUInteger i = 0; i < 3; i++) {
        UIView *host = hosts[i];
        if (!host) continue;
        for (UIView *sub in host.subviews) {
            if (![sub isKindOfClass:barCls] || sub.hidden || sub.alpha <= 0.01
                || !CGAffineTransformIsIdentity(sub.transform)) continue;
            CGRect barWin = [sub convertRect:sub.bounds toView:window];
            CGFloat bh = CGRectGetHeight(barWin);
            if (bh < 24.0 || bh >= 120.0) continue;
            if (i == 0 && fabs(CGRectGetMaxY(barWin) - CGRectGetMaxY(vpWin)) > 2.5) continue;
            if (i > 0 && fabs(CGRectGetMaxY(sub.frame) - CGRectGetHeight(host.bounds)) > 2.5) continue;
            if (cellHostedOut) *cellHostedOut = (i > 0);
            return (AWECommentInputBackgroundView *)sub;
        }
    }
    return nil;
}

CGFloat DKProgressOffsetDetailBottomAnchorTop(UIViewController *page) {
    if (!NSThread.isMainThread || !page || !page.isViewLoaded) return NAN;
    UIView *root = page.view;
    CGFloat rootH = CGRectGetHeight(root.bounds);
    if (rootH <= 80.0 || DKPlaybackOverlayIsPureControl(root)) return NAN;
    UIWindow *window = root.window;
    if (window && CGRectGetWidth(window.bounds) >= CGRectGetHeight(window.bounds)) return NAN;
    UITableView *table = (UITableView *)DKFeedTableForView(root);
    if (!table || ![table isKindOfClass:%c(AWEAwemeDetailTableView)]) return NAN;

    UITableViewCell *cell = nil;
    for (UIView *v = root.superview; v && v != table; v = v.superview) {
        if ([v isKindOfClass:UITableViewCell.class]) { cell = (UITableViewCell *)v; break; }
    }

    BOOL hideBar = DKPrefBool(DKKeyDetailHideBottomBar);
    NSInteger inputStyle = DKPrefInteger(DKKeySearchVideoInputStyle);
    if (hideBar) {
        objc_setAssociatedObject(table, &kDKProgressDetailCachedAnchorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (window && cell) {
        CGRect vpWin = [table convertRect:table.bounds toView:window];
        if (CGRectGetWidth(vpWin) > 0.0) {
            BOOL cellHosted = NO;
            AWECommentInputBackgroundView *bar = DKProgressFindRestingDetailInputBar(table, cell, window, vpWin, &cellHosted);
            if (bar) {
                UIView *glass = DKProgressFindVisibleChatGlassInView(bar, 0);
                UIView *anchorView = glass ?: bar;
                CGRect inCell = [root convertRect:root.bounds toView:cell];
                if (fabs(CGRectGetWidth(inCell) - CGRectGetWidth(root.bounds)) <= 0.5) {
                    CGFloat pageTop = NAN;
                    if (cellHosted) {
                        CGRect anchorInCell = [anchorView convertRect:anchorView.bounds toView:cell];
                        pageTop = CGRectGetMinY(anchorInCell) - CGRectGetMinY(inCell) + CGRectGetMinY(root.bounds);
                    } else {
                        CGRect anchorWin = [anchorView convertRect:anchorView.bounds toView:window];
                        pageTop = DKProgressDockPageTop(CGRectGetMinY(anchorWin), CGRectGetMinY(vpWin),
                                                        CGRectGetMinY(inCell), CGRectGetMinY(cell.bounds),
                                                        CGRectGetMinY(root.bounds));
                    }
                    if (isfinite(pageTop) && pageTop > rootH * 0.5) {
                        CGFloat resolved = MIN(pageTop, rootH + DKDetailProgressGap - 1.5);
                        BOOL pageCommentOpen = ([page respondsToSelector:@selector(isCommentVCShowing)]
                                                && [(AWEPlayInteractionViewController *)page isCommentVCShowing]);
                        if (!hideBar && !pageCommentOpen && !DKCommentFullPanelOnScreen()) {
                            objc_setAssociatedObject(table, &kDKProgressDetailCachedAnchorKey,
                                                     @{ @"h": @(rootH), @"a": @(resolved), @"s": @(inputStyle) },
                                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        }
                        return resolved;
                    }
                }
            }
        }
    }

    // 详情页打开/关闭评论区瞬间，底部评论栏与 DKChatGlassView 会短暂隐藏/变换或重建；
    // 命中同表静息锚点缓存时直接沿用静息底边，杜绝作者区先上跳 4pt、关闭评论后又下坠回位。
    if (!hideBar) {
        NSDictionary *cached = objc_getAssociatedObject(table, &kDKProgressDetailCachedAnchorKey);
        if ([cached isKindOfClass:NSDictionary.class]
            && [cached[@"s"] integerValue] == inputStyle
            && fabs([cached[@"h"] doubleValue] - rootH) <= 2.0) {
            CGFloat cachedAnchor = [cached[@"a"] doubleValue];
            if (isfinite(cachedAnchor) && cachedAnchor > rootH * 0.5) {
                return cachedAnchor;
            }
        }
    }

    NSNumber *orig = DKVideoFeedTableOriginalHeight(table);
    CGFloat base = orig ? MIN(rootH, orig.doubleValue) : rootH;
    if (window && base >= CGRectGetHeight(window.bounds) - 2.0) {
        base -= MAX(root.safeAreaInsets.bottom, window.safeAreaInsets.bottom);
    }
    return isfinite(base) && base > rootH * 0.5 ? base : NAN;
}

static void DKProgressOffsetSyncDetailPage(DKProgressDockRecord *record, UIView *root, BOOL pagingSettled) {
    AWEPlayInteractionViewController *page = record.page;
    DKProgressRepairHUDChildren(page);
    if (record.inHostTemporaryOffset && record.managed) return;
    BOOL comments = [page respondsToSelector:@selector(isCommentVCShowing)] && [page isCommentVCShowing];
    BOOL temporarilyCovered = comments || DKCommentFullPanelOnScreen() || !CGAffineTransformIsIdentity(root.transform);
    if (temporarilyCovered && root.window) {
        record.deferredDockSync = YES;
        return;
    }
    CGFloat bottomAnchorTop = DKProgressOffsetDetailBottomAnchorTop(page);
    if (!isfinite(bottomAnchorTop)) {
        if (record.managed) DKProgressOffsetClearDock(record, root);
        record.deferredDockSync = NO;
        return;
    }

    AWEStoryProgressContainerView *story = record.storyIndicator;
    BOOL hasStory = story && story.superview == root && !story.hidden && DKAdjustLayoutAlpha(story) > 0.01
        && !CGRectIsEmpty(story.bounds) && !CGRectIsEmpty(record.storyLine);
    if (!hasStory) {
        if (!record.tracks) record.tracks = [NSHashTable weakObjectsHashTable];
        BOOL hasRootTrack = NO;
        for (UIView *t in record.tracks.allObjects) {
            if (t.superview == root) { hasRootTrack = YES; break; }
        }
        if (!hasRootTrack) {
            Class progressCls = NSClassFromString(@"AWEDPlayerProgressContainerView");
            for (UIView *sub in root.subviews) {
                if ((progressCls && [sub isKindOfClass:progressCls]) || DKProgressOffsetSliderIn(sub)) {
                    if (DKProgressOffsetSliderIn(sub)) {
                        [record.tracks addObject:sub];
                        break;
                    }
                }
            }
        }
    }

    CGRect track = CGRectNull;
    NSNumber *applied = nil;
    CGFloat mountedHeight = 0.0;
    UIView *container = hasStory ? nil : DKProgressDockActiveTrack(root, record.tracks, &track, &applied, &mountedHeight);
    UIView *activeContainer = container ?: record.progressContainer;
    if (DKProgressDockGestureActive(hasStory ? story : DKProgressOffsetSliderIn(activeContainer), root, page)) {
        if (!record.trackingProgressGesture && !hasStory && activeContainer && fabs(DKAdjustDockTranslation(activeContainer)) > 1e-4) {
            CGFloat pendingDelta = -DKAdjustDockTranslation(activeContainer);
            AWEFeedProgressSlider *activeSlider = DKProgressOffsetSliderIn(activeContainer);
            AWEDProgressCoreContainer *core = DKProgressOffsetCore(activeSlider);
            AWEArchEventDataController *edc = [core respondsToSelector:@selector(edc)] ? [core edc] : nil;
            CGFloat committed = [objc_getAssociatedObject(edc, &kDKProgressDockLiftKey) doubleValue];
            CGRect frozen = [activeSlider convertRect:activeSlider.bounds toView:root];
            DKProgressDockPlaceTrack(activeContainer, frozen, CGRectGetMaxY(frozen), committed + pendingDelta, YES);
        }
        record.trackingProgressGesture = YES;
        return;
    }
    record.trackingProgressGesture = NO;

    NSString *itemID = DKProgressDockItemID(page);
    BOOL itemChanged = (itemID.length && record.itemID.length && ![itemID isEqualToString:record.itemID])
        || (record.managed && itemID.length != record.itemID.length);
    if (itemChanged) {
        record.inHostTemporaryOffset = NO;
        if (record.progressContainer.superview == root) DKAdjustSetDockTranslation(record.progressContainer, 0.0);
        record.progressHeight = 0.0;
        record.hasNativeTrackBottom = NO;
        record.anchoredTrackContainer = nil;
    }
    if (itemID.length) record.itemID = itemID;
    else if (itemChanged) record.itemID = nil;

    BOOL motionBusy = !pagingSettled && DKProgressTableInMotion(record.table);
    CGFloat rootHeight = CGRectGetHeight(root.bounds);
    record.managed = YES;
    record.usesStory = hasStory;
    record.dockTop = bottomAnchorTop;
    record.measuredRootSize = root.bounds.size;
    if (record.progressContainer.superview != root) record.progressContainer = nil;
    CGFloat effectiveTrackHeight = DKVideoHUDTrackReserve(mountedHeight, record.progressHeight,
        container && record.progressContainer == container && !itemChanged);
    if (effectiveTrackHeight <= 0.0 && DKProgressDockPageExpectsVideoTrack(page, hasStory)) {
        effectiveTrackHeight = gDKLastKnownVideoTrackHeight;
    }
    record.progressHeight = effectiveTrackHeight;

    CGFloat upperCeiling = bottomAnchorTop - DKDetailProgressGap;
    if (effectiveTrackHeight > 0.0) upperCeiling -= effectiveTrackHeight + DKDetailProgressGap;

    if (!hasStory && container) {
        CGFloat containerDockTy = DKAdjustDockTranslation(container);
        CGFloat containerBottomInRoot = CGRectGetMaxY(DKAdjustLayoutFrame(container));
        BOOL containerAligned = DKProgressDockContainerMatchesRoot(containerBottomInRoot, rootHeight) != 0;
        BOOL trackAnchorValid = containerAligned
            && record.hasNativeTrackBottom
            && record.anchoredTrackContainer == container
            && fabs(record.anchoredContainerBottom - containerBottomInRoot) < 0.5
            && DKProgressDockNativeBottomPlausible(record.nativeTrackBottom, rootHeight) != 0;
        CGFloat effectiveNativeBottom = record.nativeTrackBottom;
        if (!trackAnchorValid) {
            CGFloat untranslatedMaxY = CGRectGetMaxY(track) - containerDockTy;
            CGFloat rawNativeBottom = untranslatedMaxY + applied.doubleValue;
            effectiveNativeBottom = DKProgressDockNormalizeUnlaidOutBottom(rawNativeBottom, containerBottomInRoot, rootHeight);
            if (containerAligned && DKProgressDockNativeBottomPlausible(effectiveNativeBottom, rootHeight)) {
                record.nativeTrackBottom = effectiveNativeBottom;
                record.anchoredTrackContainer = container;
                record.anchoredContainerBottom = containerBottomInRoot;
                record.hasNativeTrackBottom = YES;
            } else {
                record.hasNativeTrackBottom = NO;
                record.anchoredTrackContainer = nil;
                record.deferredDockSync = YES;
            }
        }
        CGFloat progressLift = DKAdjustValue(DKKeyProgressOffset);
        DKProgressDockGeometry geometry = DKDetailProgressSolve(
            effectiveNativeBottom, CGRectGetHeight(track), bottomAnchorTop, NAN, progressLift, 0.0);
        if (geometry.valid) {
            if (record.progressContainer != container && record.progressContainer.superview == root) {
                DKProgressDockRestoreTrack(record.progressContainer);
            }
            record.progressContainer = container;
            BOOL canCommit = !motionBusy && containerAligned && record.hasNativeTrackBottom;
            DKProgressDockPlaceTrack(container, track, geometry.progressBottom, geometry.automaticProgressLift, canCommit);
        }
    }

    UIView *related = [page respondsToSelector:@selector(bottomContainerView)] ? page.bottomContainerView : nil;
    UIView *left = [page respondsToSelector:@selector(leftContainerView)] ? page.leftContainerView : nil;
    if (DKProgressDockInsMasksLeftStack(left)) left = nil;
    UIView *right = [page respondsToSelector:@selector(rightContainerView)] ? page.rightContainerView : nil;
    BOOL insAuthor = DKInstagramAuthorOverlayActive();
    if (insAuthor && !DKInstagramShowsRelatedBar()) related = nil;
    record.leftStack = left;
    record.rightStack = right;
    record.relatedStack = related;

    CGFloat timeReserve = (!hasStory && (container != nil || record.progressHeight > 0.0))
        ? DKProgressTimeLift(container ?: (left ?: right)) : 0.0;
    CGFloat contentCeiling = upperCeiling - timeReserve;
    BOOL detailVideo = !hasStory && !insAuthor && !DKPrefBool(DKKeyDetailHideBottomBar)
        && effectiveTrackHeight > 0;
    BOOL searchVideo = detailVideo && DKVideoUsesNativeSearchGeometry(root, page);
    BOOL alignDetailBottom = searchVideo
        || (detailVideo && (DKPrefBool(DKKeyRightListenButton)
                            || DKPrefDisplayMode(DKKeyMusicDisplay) == DKDisplayModeRemove));
    CGFloat captionCeiling = contentCeiling;
    CGFloat rightCeiling = contentCeiling;

    if (related && related.superview == root && !related.hidden && related.alpha > 0.01 && CGRectGetHeight(related.bounds) > 1.0) {
        CGFloat relVisualBottom = DKProgressOffsetMeasureUntranslatedVisibleStackBottom(root, related);
        if (isfinite(relVisualBottom) && relVisualBottom <= rootHeight + 52.0) {
            CGFloat manual = DKAdjustValue(DKKeyRelatedBarOffset);
            CGFloat relLift = alignDetailBottom ? DKSearchDetailLift(relVisualBottom, manual, contentCeiling)
                : DKProgressDockEnforceBottomClearance(0.0, relVisualBottom + manual, contentCeiling);
            DKAdjustSetDockTranslation(related, -relLift);
            CGFloat relatedTop = CGRectGetMinY(related.frame) - DKDetailProgressGap;
            if (alignDetailBottom) {
                // 仅为真正可见的合集/相关搜索行留位，隐藏或空行不再占用高度。
                captionCeiling = MIN(contentCeiling, relatedTop);
            }
            if (right && right.superview == root
                && CGRectGetMaxX(related.frame) > CGRectGetMinX(right.frame) + 4.0) {
                rightCeiling = MIN(contentCeiling, relatedTop);
            }
        } else if (alignDetailBottom) {
            DKAdjustSetDockTranslation(related, 0);
        }
    }
    CGFloat observedUpperBottom = insAuthor ? (CGFloat)DKDetailAuthorBottom(bottomAnchorTop) : NAN;
    CGFloat appliedLeftLift = 0.0;
    if (left && !insAuthor && left.superview == root) {
        CGFloat leftVisualBottom = DKProgressOffsetMeasureUntranslatedVisibleStackBottom(root, left);
        if (isfinite(leftVisualBottom) && leftVisualBottom <= rootHeight + 6.0) {
            CGFloat manual = DKAdjustValue(DKKeyInfoOffset);
            appliedLeftLift = alignDetailBottom ? DKSearchDetailLift(leftVisualBottom, manual, captionCeiling)
                : DKProgressDockEnforceBottomClearance(0.0, leftVisualBottom + manual, contentCeiling);
            DKAdjustSetDockTranslation(left, -appliedLeftLift);
            observedUpperBottom = leftVisualBottom - appliedLeftLift;
        }
    }
    if (right && right.superview == root) {
        CGFloat rightVisualBottom = DKProgressOffsetMeasureUntranslatedVisibleStackBottom(root, right);
        if (isfinite(rightVisualBottom) && rightVisualBottom <= rootHeight + 6.0) {
            CGFloat rightManual = DKAdjustValue(DKKeyInteractionOffset);
            CGFloat rightLift = 0.0;
            if (alignDetailBottom) {
                CGFloat leftAvatarTop = (!insAuthor && left)
                    ? DKProgressOffsetFindNativeLeftAvatarTop(root, left, appliedLeftLift) : NAN;
                rightLift = (CGFloat)DKDetailRightRailLift(rightVisualBottom, rightManual, rightCeiling, leftAvatarTop);
            } else {
                rightLift = (CGFloat)DKProgressDockEnforceBottomClearance(
                    0.0, rightVisualBottom + rightManual, rightCeiling);
            }
            DKAdjustSetDockTranslation(right, -rightLift);
        }
    }
    record.upperBottom = observedUpperBottom;
    record.nativeUpperBottom = isfinite(observedUpperBottom) ? observedUpperBottom : contentCeiling;
    record.measuredLeftHeight = left ? CGRectGetHeight(left.bounds) : 0.0;
    record.measuredRightHeight = right ? CGRectGetHeight(right.bounds) : 0.0;
    record.measuredRelatedHeight = related ? CGRectGetHeight(related.bounds) : 0.0;
    record.measuredLeftOriginY = DKProgressDockStackOriginY(left);
    record.measuredRightOriginY = DKProgressDockStackOriginY(right);
    record.measuredRelatedOriginY = DKProgressDockStackOriginY(related);
    record.hasMeasuredGeometry = YES;
    record.needsTextMeasurement = NO;
    record.deferredTextMeasurement = NO;
    record.dirtyLanes = DKFeedDockLaneNone;
    DKProgressOffsetNotifySyncObservers(page, NAN);
}

static void DKProgressOffsetSyncDock(UIView *root, BOOL entering, BOOL pagingSettled, DKDockViewport *shared) {
    DKProgressDockRecord *record = objc_getAssociatedObject(root, &kDKProgressDockRecordKey);
    AWEPlayInteractionViewController *page = record.page;
    if (page.viewIfLoaded != root) {
        DKProgressOffsetClearDock(record, root);
        return;
    }
    if ([record.table isKindOfClass:%c(AWEAwemeDetailTableView)]) {
        // Detail pages (search / profile / direct) have their own stationary bottom input bar.
        // Solve progress & caption spacing directly against that bar without touching the main-tab Dock.
        DKProgressOffsetSyncDetailPage(record, root, pagingSettled);
        return;
    }
    if (DKVideoSearchViewportActive(record.table)) {
        if (record.managed) DKProgressOffsetClearDock(record, root);
        record.deferredDockSync = NO;
        DKProgressRepairHUDChildren(page);
        return;
    }
    if (record.inHostTemporaryOffset && record.managed && record.hasMeasuredGeometry) return;
    if (record.deferredAuthorSync) {
        record.deferredAuthorSync = NO;
        // 只读当前绑定的作品，先刷新作者再用它的实际高度解算右栏。
        DKInsSyncAuthorOverlay(page, YES);
    }
    // 原生评论会覆盖 Dock、变换交互页。原生转场继续使用当前摆位，返回后从同一进度重新接管。
    BOOL comments = [page respondsToSelector:@selector(isCommentVCShowing)] && [page isCommentVCShowing];
    BOOL temporarilyCovered = comments || DKGlassTabBarFeedIsCovered(page)
        || !CGAffineTransformIsIdentity(root.transform);
    if (temporarilyCovered && root.window) {
        record.deferredDockSync = YES;
        if (record.managed) return;
    }
    // Pin the incoming HUD before converting Dock coordinates, including
    // preloaded cells whose interaction root still has the old height.
    if (!temporarilyCovered && (entering || !record.hasMeasuredGeometry || record.needsTextMeasurement
                                || !CGSizeEqualToSize(record.measuredRootSize, root.bounds.size)))
        DKVideoFeedTablePinHUDViewIfNeeded(root);
    CGFloat dockTop = DKProgressDockTop(page, shared);
    BOOL usedColdStartFallback = NO;
    if (!isfinite(dockTop) && root.window && !DKPlaybackOverlayIsPureControl(root)
        && !temporarilyCovered && DKProgressDockSpacingActive()) {
        // 冷启动首批视频挂载期（waiting==YES 或 gBar 尚未走完首次 layoutSubviews）以及评论/分享半屏退场瞬态，
        // 统一启用确定性宏观 Dock 顶边回退，确保无后台刚打开抖音前几个视频首帧即精确抬升避让底栏，并在挂载就绪后自动二次校准！
        UITableView *fallbackTable = record.table ?: (UITableView *)DKFeedTableForView(root);
        BOOL waiting = NO;
        BOOL isRootTable = fallbackTable && DKVideoFeedTableIsSelectedRoot(fallbackTable, &waiting);
        if (isRootTable || (fallbackTable && waiting && root.window.windowLevel == UIWindowLevelNormal)) {
            dockTop = DKProgressOffsetFallbackAuthorDockTopForView(root);
            if (isfinite(dockTop)) {
                usedColdStartFallback = YES;
            }
        }
    }
    if (!isfinite(dockTop)) {
        // A static glass bar without a real or fallback anchor must not retain
        // the previous TikTok/SiriAI lift. Only the active moving bar can defer.
        if (root.window && !DKPlaybackOverlayIsPureControl(root)
            && ((DKGlassTabBarActive() && DKTabBarCollapseUsesFeedMotion(DKTabBarCollapseCurrentSide()))
                || DKInstagramBottomDockActive())
            && CGRectGetWidth(root.window.bounds) < CGRectGetHeight(root.window.bounds)) {
            record.deferredDockSync = YES;
            DKProgressOffsetScheduleColdStartVerify();
            if (record.managed && isfinite(record.dockTop)) {
                return;
            }
        }
        DKProgressOffsetClearDock(record, root);
        return;
    }
    if (usedColdStartFallback) {
        record.deferredDockSync = YES;
        DKProgressOffsetScheduleColdStartVerify();
    }
    CGRect track = CGRectNull;
    NSNumber *applied = nil;
    CGFloat mountedHeight = 0;
    NSString *itemID = DKProgressDockItemID(page);
    AWEStoryProgressContainerView *story = record.storyIndicator;
    // 首帧入屏时若图片指示器已挂载但尚未触发自身 layoutSubviews，主动扫描绑定，避免首帧漏留 15pt 后再跳动。
    if (!story || story.superview != root) {
        Class storyCls = NSClassFromString(@"AWEStoryProgressContainerView");
        if (storyCls) {
            for (UIView *sub in root.subviews) {
                if (![sub isKindOfClass:storyCls] || sub.hidden || DKAdjustLayoutAlpha(sub) <= 0.01
                    || CGRectIsEmpty(sub.bounds) || DKPlaybackOverlayIsPureControl(sub)) continue;
                UICollectionView *discoveredCollection = nil;
                CGRect discoveredLine = DKStoryIndicatorLine((AWEStoryProgressContainerView *)sub, nil, &discoveredCollection);
                if (!CGRectIsEmpty(discoveredLine)) {
                    story = (AWEStoryProgressContainerView *)sub;
                    record.storyIndicator = story;
                    record.storyCollection = discoveredCollection;
                    record.storyLine = discoveredLine;
                    record.storyWorkID = itemID;
                    record.storyLayoutTop = CGRectGetMinY(DKAdjustLayoutFrame(sub));
                    objc_setAssociatedObject(sub, &kDKStoryDockOwnerKey, record, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    break;
                }
            }
        }
    }
    BOOL newRailWork = record.storyWorkID.length && itemID.length && ![record.storyWorkID isEqual:itemID];
    if (record.storyCollection && story.superview == root && !story.hidden && DKAdjustLayoutAlpha(story) > 0.01
        && (newRailWork || CGRectIsEmpty(record.storyLine)) && !CGRectIsEmpty(story.bounds)) {
        record.storyLine = DKStoryIndicatorLine(story, nil, NULL);
        record.storyWorkID = CGRectIsEmpty(record.storyLine) ? nil : itemID;
    }
    BOOL hasStory = story && story.superview == root && !story.hidden && DKAdjustLayoutAlpha(story) > 0.01
        && !CGRectIsEmpty(story.bounds) && !CGRectIsEmpty(record.storyLine);
    // 同理，首帧入屏时若进度条容器已挂载但尚未走完布局回调，主动登记以提前预留轨道高度，避免首帧文案先落低再上跳 14pt。
    if (!hasStory) {
        if (!record.tracks) record.tracks = [NSHashTable weakObjectsHashTable];
        BOOL hasRootTrack = NO;
        for (UIView *t in record.tracks.allObjects) {
            if (t.superview == root) { hasRootTrack = YES; break; }
        }
        if (!hasRootTrack) {
            Class progressCls = NSClassFromString(@"AWEDPlayerProgressContainerView");
            for (UIView *sub in root.subviews) {
                if ((progressCls && [sub isKindOfClass:progressCls]) || DKProgressOffsetSliderIn(sub)) {
                    if (DKProgressOffsetSliderIn(sub)) {
                        [record.tracks addObject:sub];
                        break;
                    }
                }
            }
        }
    }
    UIView *container = hasStory ? nil : DKProgressDockActiveTrack(root, record.tracks, &track, &applied, &mountedHeight);
    if (!hasStory && story.superview == root) DKAdjustSetDockTranslation(story, 0);
    // 原生拖动进度时锁定轨道和上方文字，结束回调按 Dock 的当前帧对齐。
    UIView *activeContainer = container ?: record.progressContainer;
    if (DKProgressDockGestureActive(hasStory ? story : DKProgressOffsetSliderIn(activeContainer), root, page)) {
        if (!record.trackingProgressGesture && !hasStory && activeContainer && fabs(DKAdjustDockTranslation(activeContainer)) > 1e-4) {
            CGFloat pendingDelta = -DKAdjustDockTranslation(activeContainer);
            AWEFeedProgressSlider *activeSlider = DKProgressOffsetSliderIn(activeContainer);
            AWEDProgressCoreContainer *core = DKProgressOffsetCore(activeSlider);
            AWEArchEventDataController *edc = [core respondsToSelector:@selector(edc)] ? [core edc] : nil;
            CGFloat committed = [objc_getAssociatedObject(edc, &kDKProgressDockLiftKey) doubleValue];
            CGRect frozen = [activeSlider convertRect:activeSlider.bounds toView:root];
            DKProgressDockPlaceTrack(activeContainer, frozen, CGRectGetMaxY(frozen), committed + pendingDelta, YES);
        }
        record.trackingProgressGesture = YES;
        return;
    }
    record.trackingProgressGesture = NO;
    UIView *related = [page respondsToSelector:@selector(bottomContainerView)] ? page.bottomContainerView : nil;
    UIView *left = [page respondsToSelector:@selector(leftContainerView)] ? page.leftContainerView : nil;
    if (DKProgressDockInsMasksLeftStack(left)) left = nil;
    UIView *right = [page respondsToSelector:@selector(rightContainerView)] ? page.rightContainerView : nil;
    if (!record.text) record.text = [DKFeedDockTextLayout new];
    BOOL motionBusy = DKGlassTabBarFeedMotionBusy()
        || (DKInstagramBottomDockActive() && DKInstagramDockMotionBusy())
        || (!pagingSettled && DKProgressTableInMotion(record.table));
    if (!motionBusy && (record.deferredTextMeasurement || record.text.isConservative)) {
        record.needsTextMeasurement = YES;
        if (record.text.isConservative || record.dirtyLanes == DKFeedDockLaneNone) {
            record.dirtyLanes = DKFeedDockLaneAll;
        }
        record.deferredTextMeasurement = NO;
    }
    BOOL itemChanged = (itemID.length && record.itemID.length && ![itemID isEqualToString:record.itemID])
        || (record.hasMeasuredGeometry && itemID.length != record.itemID.length);
    BOOL stacksChanged = record.hasMeasuredGeometry && (
        fabs(CGRectGetHeight(left.bounds) - record.measuredLeftHeight) > 0.5
        || fabs(CGRectGetHeight(right.bounds) - record.measuredRightHeight) > 0.5
        || fabs(CGRectGetHeight(related.bounds) - record.measuredRelatedHeight) > 0.5
        || DKProgressDockOriginsChanged(record, left, right, related));
    BOOL structureChanged = !record.hasMeasuredGeometry || itemChanged || stacksChanged
        || record.leftStack != left || record.rightStack != right || record.relatedStack != related
        || !CGSizeEqualToSize(record.measuredRootSize, root.bounds.size)
        || !DKProgressDockUpperBottomPlausibleWithRelated(record.nativeUpperBottom, CGRectGetHeight(root.bounds),
                                                         related && !related.hidden && CGRectGetHeight(related.bounds) > 1.0);
    BOOL rapidTableMotion = !pagingSettled && DKProgressTableInMotion(record.table);
    if (rapidTableMotion && !entering && !structureChanged && !record.needsTextMeasurement
        && record.managed && record.usesStory == hasStory && record.progressContainer == container
        && fabs(record.progressHeight - mountedHeight) < 0.01
        && isfinite(record.dockTop) && fabs(dockTop - record.dockTop) < 0.75) {
        return;
    }
    if (record.inHostTemporaryOffset && record.hasMeasuredGeometry && !itemChanged
        && isfinite(record.nativeUpperBottom)) {
        // 长按倍速临时偏移/隐藏期间锁定已有测量基线，严禁把宿主临时位移烧入 nativeUpperBottom。
    } else if (entering && !structureChanged && !record.needsTextMeasurement && record.dirtyLanes == DKFeedDockLaneNone && record.prewarmed) {
        DKFeedDockTextLayoutRecordPrewarm(YES);
        record.prewarmed = NO;
    } else if (structureChanged || (record.needsTextMeasurement && (entering || !motionBusy || !isfinite(record.nativeUpperBottom)))) {
        if (itemChanged) {
            record.inHostTemporaryOffset = NO;
            if (record.progressContainer.superview == root) DKAdjustSetDockTranslation(record.progressContainer, 0);
            [record.text restore];
            [record.samples removeAllObjects];
            record.progressHeight = 0;
            record.hasNativeTrackBottom = NO;
            record.anchoredTrackContainer = nil;
        }
        if (itemID.length) record.itemID = itemID;
        else if (itemChanged) record.itemID = nil;
        if (!motionBusy) {
            if ([right isKindOfClass:UIStackView.class]) {
                UIView *lastRow = ((UIStackView *)right).arrangedSubviews.lastObject;
                if (lastRow && !lastRow.hidden && CGRectIsEmpty(lastRow.bounds)) {
                    [right setNeedsLayout];
                    [right layoutIfNeeded];
                }
            }
            if ([left isKindOfClass:UIStackView.class]) {
                UIView *lastLeftRow = ((UIStackView *)left).arrangedSubviews.lastObject;
                if (lastLeftRow && !lastLeftRow.hidden && CGRectIsEmpty(lastLeftRow.bounds)) {
                    [left setNeedsLayout];
                    [left layoutIfNeeded];
                }
            }
        }
        BOOL skipRepeatedMotionOverhang = motionBusy
            && record.hasNormalizedOverhangStamp
            && isfinite(record.nativeUpperBottom)
            && ((itemID.length && [itemID isEqualToString:record.normalizedOverhangItemID])
                || (!itemID.length && !record.normalizedOverhangItemID.length))
            && CGSizeEqualToSize(root.bounds.size, record.normalizedOverhangRootSize)
            && !DKProgressDockOriginsChanged(record, left, right, related)
            && fabs((left ? CGRectGetHeight(left.bounds) : 0.0) - record.normalizedLeftHeight) <= 0.5
            && fabs((right ? CGRectGetHeight(right.bounds) : 0.0) - record.normalizedRightHeight) <= 0.5
            && fabs((related ? CGRectGetHeight(related.bounds) : 0.0) - record.normalizedRelatedHeight) <= 0.5;
        if (!skipRepeatedMotionOverhang) {
            // 统一使用带标签缓存的精确字形测量（单次 ~0.11ms），彻底废除偏高 12~20pt 的保守外框兜底，根除上滑停稳瞬间控件下坠（图一）。
            DKFeedDockLaneMask lanes = (structureChanged || record.text.isConservative || record.dirtyLanes == DKFeedDockLaneNone)
                ? DKFeedDockLaneAll : record.dirtyLanes;
            [record.text measureInRoot:root left:left right:right related:related dirtyLanes:lanes
                      allowStackLayout:!rapidTableMotion];
            record.deferredTextMeasurement = NO;
            CGFloat rootH = CGRectGetHeight(root.bounds);
            CGFloat primaryMaxY = DKProgressDockMaxStackBottomInRoot(root, left, right, nil);
            if (!motionBusy && DKProgressDockStackOverhangsRoot(primaryMaxY, rootH)) {
                [root layoutIfNeeded];
                [record.text measureInRoot:root left:left right:right related:related dirtyLanes:DKFeedDockLaneAll];
                primaryMaxY = DKProgressDockMaxStackBottomInRoot(root, left, right, nil);
            }
            CGFloat relatedMaxY = related ? DKProgressDockMaxStackBottomInRoot(root, nil, nil, related) : 0.0;
            BOOL hasRelatedVisible = (related != nil && !related.hidden && CGRectGetHeight(related.bounds) > 1.0);
            CGFloat appliedLeftLift = left ? -(left.transform.ty - DKAdjustDockTranslation(left)) : 0.0;
            CGFloat appliedRightLift = right ? -(right.transform.ty - DKAdjustDockTranslation(right)) : 0.0;
            CGFloat appliedRelatedLift = related ? -(related.transform.ty - DKAdjustDockTranslation(related)) : 0.0;
            CGFloat rawUpper = [record.text contentBottomBeforeLeftLift:appliedLeftLift
                rightLift:appliedRightLift relatedLift:appliedRelatedLift];
            CGFloat rawRight = [record.text rightContentBottomBeforeRightLift:appliedRightLift];
            BOOL primaryOverhang = DKProgressDockStackOverhangsRoot(primaryMaxY, rootH) != 0;
            BOOL relatedOverhang = hasRelatedVisible && (DKProgressDockRelatedOverhangsRoot(relatedMaxY, rootH) != 0);
            CGFloat overhangRefY = primaryOverhang ? primaryMaxY : relatedMaxY;
            if (primaryOverhang || relatedOverhang
                || !DKProgressDockUpperBottomPlausibleWithRelated(rawUpper, rootH, hasRelatedVisible ? 1 : 0)) {
                record.nativeUpperBottom = DKProgressDockNormalizeUnlaidOutUpperBottom(rawUpper, overhangRefY, rootH);
                record.nativeRightBottom = DKProgressDockNormalizeUnlaidOutUpperBottom(rawRight, primaryMaxY, rootH);
                record.measuredRootSize = root.bounds.size;
                record.measuredNativeAvatarTop = NAN;
                record.hasMeasuredNativeAvatarTop = NO;
                record.hasMeasuredGeometry = NO;
                record.prewarmed = NO;
                record.normalizedOverhangItemID = itemID;
                record.normalizedOverhangRootSize = root.bounds.size;
                record.normalizedLeftHeight = left ? CGRectGetHeight(left.bounds) : 0.0;
                record.normalizedRightHeight = right ? CGRectGetHeight(right.bounds) : 0.0;
                record.normalizedRelatedHeight = related ? CGRectGetHeight(related.bounds) : 0.0;
                record.measuredLeftOriginY = DKProgressDockStackOriginY(left);
                record.measuredRightOriginY = DKProgressDockStackOriginY(right);
                record.measuredRelatedOriginY = DKProgressDockStackOriginY(related);
                record.hasNormalizedOverhangStamp = YES;
                record.dirtyLanes = DKFeedDockLaneAll;
                record.needsTextMeasurement = YES;
                // 滑动中绝不回置 deferredDockSync=YES，防止每 120Hz scrollViewDidScroll 帧反复触发全量 TextKit 重测造成明显顿挫；
                // 改为置位 deferredTextMeasurement=YES，等滚动停稳后单次精确收敛。
                record.deferredTextMeasurement = YES;
                record.deferredDockSync = !motionBusy;
            } else {
                record.nativeUpperBottom = rawUpper;
                record.nativeRightBottom = rawRight;
                record.measuredRootSize = root.bounds.size;
                record.measuredLeftHeight = left ? CGRectGetHeight(left.bounds) : 0.0;
                record.measuredRightHeight = right ? CGRectGetHeight(right.bounds) : 0.0;
                record.measuredRelatedHeight = related ? CGRectGetHeight(related.bounds) : 0.0;
                record.measuredLeftOriginY = DKProgressDockStackOriginY(left);
                record.measuredRightOriginY = DKProgressDockStackOriginY(right);
                record.measuredRelatedOriginY = DKProgressDockStackOriginY(related);
                record.measuredNativeAvatarTop = left ? DKProgressOffsetMeasureUntranslatedLeftAvatarTop(root, left) : NAN;
                record.hasMeasuredNativeAvatarTop = YES;
                record.hasMeasuredGeometry = YES;
                record.prewarmed = NO;
                record.hasNormalizedOverhangStamp = NO;
                record.dirtyLanes = DKFeedDockLaneNone;
                record.needsTextMeasurement = NO;
            }
        }
    }
    record.relatedStack = related;
    record.leftStack = left;
    record.rightStack = right;
    record.managed = YES;
    if (record.usesStory != hasStory) [record.samples removeAllObjects];
    record.usesStory = hasStory;
    record.dockTop = dockTop;
    CGFloat upper = record.nativeUpperBottom;
    if (record.progressContainer.superview != root) record.progressContainer = nil;
    CGFloat effectiveTrackHeight = DKVideoHUDTrackReserve(mountedHeight, record.progressHeight,
        container && record.progressContainer == container && !itemChanged);
    if (effectiveTrackHeight <= 0.0 && DKProgressDockPageExpectsVideoTrack(page, hasStory)) {
        // 新视频 Cell 首帧入屏尚未进入进度条 Stable 态时，预先按已知轨道高度留位，消除起播后二次上下跳动。
        effectiveTrackHeight = gDKLastKnownVideoTrackHeight;
    }
    record.progressHeight = effectiveTrackHeight;
    CGFloat target = dockTop - DKProgressDockGap;
    if (record.progressHeight > 0) target -= record.progressHeight + DKProgressDockGap;
    if (hasStory) {
        if (record.progressContainer.superview == root) DKProgressDockRestoreTrack(record.progressContainer);
        record.progressContainer = nil;
        record.anchoredTrackContainer = nil;
        record.hasNativeTrackBottom = NO;
        // The native photo strip is 23 pt tall for touches; only the track
        // inside it (3 pt on the captured device) sets visual clearance.
        CGRect visibleLine = [story convertRect:record.storyLine toView:root];
        CGFloat manual = DKAdjustValue(DKKeyStoryIndicatorOffset);
        record.trackManualOffset = manual;
        CGFloat nativeBottom = CGRectGetMaxY(visibleLine) - DKAdjustDockTranslation(story) + manual;
        DKProgressDockGeometry geometry = DKProgressDockSolve(nativeBottom, visibleLine.size.height,
            dockTop, upper, manual, 0);
        if (geometry.valid) {
            record.progressHeight = visibleLine.size.height;
            target = geometry.progressTop + manual - DKProgressDockGap;
            DKAdjustSetDockTranslation(story, -geometry.automaticProgressLift);
        }
    } else if (container) {
        // 锚定单个稳定进度容器的原生底边基准，并严格校验容器是否已与钉位后的 HUD 根高度 (873pt) 完成对齐：
        // 若离屏复用容器仍处于 956pt 未重排态（+83pt 悬垂），先归一化本次底边且拒绝锁死 nativeTrackBottom / 拒绝写入 edc，
        // 彻底根除进度条被多抬 83pt 卡在左下角作者头像上方（y≈785pt）的偶发竞态 Bug！
        CGFloat rootHeight = CGRectGetHeight(root.bounds);
        CGFloat containerDockTy = DKAdjustDockTranslation(container);
        CGFloat containerBottomInRoot = CGRectGetMaxY(DKAdjustLayoutFrame(container));
        BOOL containerAligned = DKProgressDockContainerMatchesRoot(containerBottomInRoot, rootHeight) != 0;
        BOOL trackAnchorValid = containerAligned
            && record.hasNativeTrackBottom
            && record.anchoredTrackContainer == container
            && fabs(record.anchoredContainerBottom - containerBottomInRoot) < 0.5
            && CGSizeEqualToSize(record.measuredRootSize, root.bounds.size)
            && DKProgressDockNativeBottomPlausible(record.nativeTrackBottom, rootHeight) != 0;
        CGFloat effectiveNativeBottom = record.nativeTrackBottom;
        if (!trackAnchorValid) {
            CGFloat untranslatedMaxY = CGRectGetMaxY(track) - containerDockTy;
            CGFloat rawNativeBottom = untranslatedMaxY + applied.doubleValue;
            effectiveNativeBottom = DKProgressDockNormalizeUnlaidOutBottom(rawNativeBottom, containerBottomInRoot, rootHeight);
            if (containerAligned && DKProgressDockNativeBottomPlausible(effectiveNativeBottom, rootHeight)) {
                record.nativeTrackBottom = effectiveNativeBottom;
                record.anchoredTrackContainer = container;
                record.anchoredContainerBottom = containerBottomInRoot;
                record.hasNativeTrackBottom = YES;
            } else {
                record.hasNativeTrackBottom = NO;
                record.anchoredTrackContainer = nil;
                // 未贴底的轨道等容器布局或翻页落位再校正。滚动本身不会改变其页内尺寸。
                if (!motionBusy) record.deferredDockSync = YES;
            }
        }
        CGFloat progressLift = DKAdjustValue(DKKeyProgressOffset);
        record.trackManualOffset = progressLift;
        DKProgressDockGeometry geometry = DKProgressDockSolve(
            effectiveNativeBottom, CGRectGetHeight(track), dockTop, upper,
            progressLift, 0);
        if (geometry.valid) {
            if (record.progressContainer != container && record.progressContainer.superview == root) {
                DKProgressDockRestoreTrack(record.progressContainer);
            }
            record.progressContainer = container;
            BOOL canCommit = !motionBusy && containerAligned && record.hasNativeTrackBottom;
            DKProgressDockPlaceTrack(container, track, geometry.progressBottom, geometry.automaticProgressLift, canCommit);
        }
    } else if (itemID.length && [itemID isEqualToString:record.itemID] && record.hasNativeTrackBottom && record.anchoredTrackContainer.superview == root
               && record.progressContainer == record.anchoredTrackContainer && mountedHeight > 0) {
        // A previously measured slider can temporarily return to phase 0 as
        // its cell crosses the viewport. Move only its already-drawn container;
        // the native state machine commits once a stable appearance is available.
        UIView *provisional = record.anchoredTrackContainer;
        AWEFeedProgressSlider *slider = DKProgressOffsetSliderIn(provisional);
        if (!provisional.hidden && !slider.hidden && DKAdjustLayoutAlpha(slider) > 0.01 && !CGRectIsEmpty(slider.bounds)) {
            CGRect line = [slider convertRect:slider.bounds toView:root];
            CGFloat bottom = dockTop - DKProgressDockGap - DKAdjustValue(DKKeyProgressOffset);
            DKProgressDockPlaceTrack(provisional, line, bottom, 0, NO);
        }
    }
    CGFloat timeReserve = (!hasStory && (container != nil || record.progressHeight > 0.0))
        ? DKProgressTimeLift(container ?: (left ?: right)) : 0.0;
    DKProgressApplyMeasuredText(record, dockTop, target, timeReserve);
    DKProgressOffsetNotifySyncObservers(page, dockTop);
    if (page.isDisplaying && !motionBusy) DKProgressDockSample(record);
}

static UIWindow *DKProgressOffsetResolveActiveWindow(UIView *rootView) {
    if (rootView.window) return rootView.window;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.activationState != UISceneActivationStateForegroundActive
            && ws.activationState != UISceneActivationStateForegroundInactive) continue;
        for (UIWindow *w in ws.windows) {
            if (!w.isHidden && w.windowLevel == UIWindowLevelNormal && CGRectGetHeight(w.bounds) > 80.0) {
                return w;
            }
        }
    }
    return UIApplication.sharedApplication.keyWindow;
}

CGFloat DKProgressOffsetFallbackAuthorDockTopForView(UIView *rootView) {
    UIWindow *win = DKProgressOffsetResolveActiveWindow(rootView);
    if (!win) return NAN;
    CGFloat winDockTop = DKGlassTabBarCurrentMacroDockTopInWindow(win);
    if (!isfinite(winDockTop)) {
        winDockTop = DKGlassTabBarFallbackMacroDockTopInWindow(win);
    }
    if (!isfinite(winDockTop)) return NAN;
    if (rootView) {
        CGFloat rootH = CGRectGetHeight(rootView.bounds);
        CGFloat winH = CGRectGetHeight(win.bounds);
        if (rootH > 80.0 && winH > 80.0) {
            UIView *cellHost = nil;
            for (UIView *cur = rootView; cur && ![cur isKindOfClass:UITableView.class]; cur = cur.superview) {
                if ([cur isKindOfClass:UITableViewCell.class]) {
                    cellHost = cur;
                    break;
                }
            }
            if (cellHost && CGRectGetHeight(cellHost.bounds) > 80.0) {
                CGFloat cellDockTop = CGRectGetHeight(cellHost.bounds) - (winH - winDockTop);
                return [cellHost convertPoint:CGPointMake(0.0, cellDockTop) toView:rootView].y;
            }
            // AWEPlayInteractionViewController.view 在细胞内顶对齐 (origin.y = 0, height = winH - 83)，
            // 直接使用窗口宏观 Dock 顶边，避免误减 83pt 造成离屏预排偏高。
            if (fabs(CGRectGetMinY(rootView.frame)) < 1.0 && rootH <= winH + 1.0) {
                return winDockTop;
            }
            return rootH - (winH - winDockTop);
        }
    }
    return winDockTop;
}

CGFloat DKProgressOffsetAuthorDockTopForPage(UIViewController *page) {
    DKDockViewport viewport = {};
    CGFloat top = DKProgressDockTop((AWEPlayInteractionViewController *)page, &viewport);
    if (isfinite(top)) return top;
    return DKProgressOffsetFallbackAuthorDockTopForView(page.viewIfLoaded);
}

// 相邻页刚露出视频顶部时，按实际按钮栈位置提前准备布局。
// 高栈、上移后的控件和从上方进入的上一页仍能在首个可见帧前完成定位。
static BOOL DKProgressIncomingHUDClipped(UIView *root, DKProgressDockRecord *record, CGFloat exposed) {
    CGFloat height = CGRectGetHeight(root.bounds);
    if (exposed >= height * 0.25 || ![record.table isKindOfClass:%c(AWEFeedTableView)]
        || [record.table isKindOfClass:%c(AWEAwemeDetailTableView)] || !DKProgressTableInMotion(record.table)
        || !CGAffineTransformIsIdentity(root.transform)) return NO;
    AWEPlayInteractionViewController *page = record.page;
    UIView *right = page.rightContainerView;
    if (right.superview != root || CGRectIsEmpty(right.bounds)) return NO;
    CGFloat first = CGRectGetMinY(right.frame);
    UIView *left = page.leftContainerView;
    UIView *related = page.bottomContainerView;
    if (left.superview == root && !CGRectIsEmpty(left.bounds)) first = MIN(first, CGRectGetMinY(left.frame));
    if (related.superview == root && !CGRectIsEmpty(related.bounds)) first = MIN(first, CGRectGetMinY(related.frame));
    return DKProgressDockClippedBelow(exposed, height, first - CGRectGetMinY(root.bounds));
}

static BOOL DKProgressOffsetRootActiveOnScreen(UIView *root, DKProgressDockRecord *record) {
    UIWindow *window = root.window;
    if (!window) return NO;
    AWEPlayInteractionViewController *page = record.page;
    if (page.viewIfLoaded != root) return NO;
    if (root.hidden || root.alpha <= 0.01 || CGRectIsEmpty(root.bounds)) return NO;
    CGRect inWindow = [root convertRect:root.bounds toView:window];
    if (!CGRectIsEmpty(CGRectIntersection(inWindow, window.bounds))) {
        return !DKProgressIncomingHUDClipped(root, record, CGRectGetMaxY(window.bounds) - CGRectGetMinY(inWindow));
    }
    // 首页临界点会反复切换相邻 cell，完全离屏的 HUD 留给空闲预热。
    return ![record.table isKindOfClass:%c(AWEFeedTableView)]
        && !DKVideoSwitchSpeedIsAnimatingTable(record.table)
        && !CGRectIsEmpty(CGRectIntersection(inWindow, CGRectInset(window.bounds, 0.0, -32.0)));
}

static BOOL DKProgressDeferMovingHUD(UIView *root, DKProgressDockRecord *record) {
    if (!DKProgressTableInMotion(record.table) || ![record.table isKindOfClass:%c(AWEFeedTableView)]
        || [record.table isKindOfClass:%c(AWEAwemeDetailTableView)]
        || DKProgressOffsetRootActiveOnScreen(root, record)) return NO;
    record.deferredDockSync = YES;
    return YES;
}

BOOL DKProgressDeferClippedAuthor(AWEPlayInteractionViewController *page) {
    if (gDKProgressDockRefreshing || !page.viewIfLoaded.window || !DKInstagramDockMotionBusy()) return NO;
    DKProgressDockRecord *record = DKProgressDockRegister(page);
    if (DKVideoSearchViewportActive(record.table)) return NO;
    record.deferredAuthorSync = DKProgressDeferMovingHUD(page.viewIfLoaded, record);
    return record.deferredAuthorSync;
}

static void DKProgressOffsetRefreshRecords(UITableView *scrollingTable, BOOL settled) {
    if (!NSThread.isMainThread || gDKProgressDockRefreshing) return;
    DKProgressDockLayoutScope layoutScope;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    @try {
        [UIView performWithoutAnimation:^{
            DKDockViewport shared = {};
            for (UIView *root in gDKProgressDockRoots.allObjects) {
                DKProgressDockRecord *record = objc_getAssociatedObject(root, &kDKProgressDockRecordKey);
                if (!record) continue;
                if (scrollingTable && record.table != scrollingTable) continue;
                if (scrollingTable && !settled && !record.deferredDockSync && record.managed) continue;
                if (!settled && record.table && DKVideoFeedSmoothScrollIsCoastingFlyBy(record.table)) {
                    record.deferredDockSync = YES;
                    continue;
                }
                if (!root.window || record.page.viewIfLoaded != root) {
                    // 快速反向拖动时，刚离窗的相邻页还会挂回原表。
                    // 避免在滚动回调里还原滑块状态并清空已有的测量。
                    if (!settled && !root.window && record.page.viewIfLoaded == root
                        && [record.table isKindOfClass:%c(AWEFeedTableView)] && DKProgressTableInMotion(record.table)) {
                        record.deferredDockSync = YES;
                        continue;
                    }
                    if (record.managed) DKProgressOffsetClearDock(record, root);
                    record.deferredDockSync = NO;
                    continue;
                }
                if (!DKProgressOffsetRootActiveOnScreen(root, record)) {
                    if (!record.hasMeasuredGeometry) {
                        record.needsTextMeasurement = YES;
                        record.dirtyLanes = DKFeedDockLaneAll;
                    }
                    record.deferredDockSync = YES;
                    continue;
                }
                // Once admitted, the HUD travels natively in the cell. The
                // Dock's publisher owns moving-anchor updates, so don't remeasure
                // every text row on every contentOffset callback.
                BOOL entering = record.deferredDockSync;
                record.deferredDockSync = NO;
                DKProgressOffsetSyncDock(root, entering, settled, &shared);
            }
        }];
    } @finally {
        [CATransaction commit];
    }
}

void DKProgressOffsetRefreshDock(void) {
    // A synchronous Dock frame also satisfies a pending native layout refresh.
    if (!gDKProgressDockRefreshing) gDKProgressDockRefreshScheduled = NO;
    DKProgressOffsetRefreshRecords(nil, NO);
    if (!DKGlassTabBarFeedMotionBusy() && !(DKInstagramBottomDockActive() && DKInstagramDockMotionBusy())) {
        DKProgressOffsetScheduleIdlePrewarm();
    }
}

static void DKProgressOffsetScheduleDockRefresh(void);

void DKProgressOffsetFollowLiveDockTop(UIWindow *window, CGFloat windowDockTop, BOOL exact) {
    if (!NSThread.isMainThread || gDKProgressDockRefreshing || !window || !isfinite(windowDockTop)) return;
    // The Dock spring can finish while the custom page glide is still moving.
    // Leave exact measurement to the table's actual completion in that case.
    if (exact) {
        for (UIView *root in gDKProgressDockRoots) {
            if (root.window != window) continue;
            DKProgressDockRecord *record = objc_getAssociatedObject(root, &kDKProgressDockRecordKey);
            if (DKProgressTableInMotion(record.table)) {
                exact = NO;
                break;
            }
        }
        // Use cached geometry even on the last display-link tick. Merge the
        // final measurement with pending host layout after this callback.
        if (exact) DKProgressOffsetScheduleDockRefresh();
    }
    if (!gDKProgressDockRoots.count || !DKProgressDockSpacingActive()) return;
    if (CGRectGetWidth(window.bounds) >= CGRectGetHeight(window.bounds)) return;

    DKProgressDockLayoutScope layoutScope;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    @try {
        [UIView performWithoutAnimation:^{
            UITableView *cachedTable = nil;
            CGRect cachedViewport = CGRectZero;
            CGRect cachedActiveBand = CGRectZero;
            BOOL cachedTableValid = NO;
            BOOL insAuthorActive = DKInstagramAuthorOverlayActive();

            for (UIView *root in gDKProgressDockRoots) {
                DKProgressDockRecord *record = objc_getAssociatedObject(root, &kDKProgressDockRecordKey);
                if (!record || !record.managed || !record.hasMeasuredGeometry || record.trackingProgressGesture || record.inHostTemporaryOffset) continue;
                // Reject the host's attached preload cells before walking up
                // their hierarchy or converting any root coordinates.
                UIView *cell = record.cellView;
                if (cell && cachedTable && cell.superview == cachedTable && record.table == cachedTable &&
                    cachedTableValid && (cell.hidden || !CGRectIntersectsRect(cell.frame, cachedActiveBand))) {
                    record.deferredDockSync = YES;
                    continue;
                }
                if (root.window != window || root.hidden || root.alpha <= 0.01) continue;
                AWEPlayInteractionViewController *page = record.page;
                if (page.viewIfLoaded != root || !CGAffineTransformIsIdentity(root.transform)) continue;

                UITableView *table = record.table;
                if (!table) {
                    table = (UITableView *)DKFeedTableForView(root);
                    record.table = table;
                }
                if (!table || table.window != window) continue;
                if (table != cachedTable) {
                    cachedTable = table;
                    static __weak UITableView *sLiveRootTable = nil;
                    static __weak UIWindow *sLiveRootWindow = nil;
                    static BOOL sLiveRootValid = NO;
                    static CFTimeInterval sLiveRootAt = 0.0;
                    CFTimeInterval now = CACurrentMediaTime();
                    if (table == sLiveRootTable && window == sLiveRootWindow && (now - sLiveRootAt) < 0.10) {
                        cachedTableValid = sLiveRootValid;
                    } else {
                        BOOL waiting = NO;
                        cachedTableValid = DKVideoFeedTableIsSelectedRoot(table, &waiting);
                        sLiveRootTable = table;
                        sLiveRootWindow = window;
                        sLiveRootValid = cachedTableValid;
                        sLiveRootAt = now;
                    }
                    if (cachedTableValid) {
                        cachedViewport = [table convertRect:table.bounds toView:window];
                        cachedActiveBand = table.bounds;
                    }
                }
                if (!cachedTableValid || CGRectGetWidth(cachedViewport) <= 0.0) continue;

                if (!cell || ![root isDescendantOfView:cell]) {
                    cell = nil;
                    for (UIView *v = root.superview; v && v != table; v = v.superview) {
                        if ([v isKindOfClass:UITableViewCell.class]) { cell = v; break; }
                    }
                    record.cellView = cell;
                }
                if (!cell) continue;
                // AWEFeedNodeTableView keeps hidden rows attached to the table.
                // Direct children already have their frame in table coordinates.
                CGRect cellInTable = cell.superview == table ? cell.frame : [cell convertRect:cell.bounds toView:table];
                if (cell.hidden || !CGRectIntersectsRect(cellInTable, cachedActiveBand)) {
                    record.deferredDockSync = YES;
                    continue;
                }
                if (DKPlaybackOverlayIsPureControl(root)) continue;
                if ([page respondsToSelector:@selector(isCommentVCShowing)] && [page isCommentVCShowing]) continue;

                CGRect inCell = [root convertRect:root.bounds toView:cell];
                CGFloat exposed = CGRectGetMaxY(cachedActiveBand) - CGRectGetMinY(cellInTable)
                    - CGRectGetMinY(inCell) + CGRectGetMinY(cell.bounds);
                if (DKProgressIncomingHUDClipped(root, record, exposed)) {
                    record.deferredDockSync = YES;
                    continue;
                }
                CGFloat dockTop = DKProgressDockPageTop(windowDockTop, CGRectGetMinY(cachedViewport),
                                                        CGRectGetMinY(inCell), CGRectGetMinY(cell.bounds),
                                                        CGRectGetMinY(root.bounds));
                if (!isfinite(dockTop) || fabs(dockTop - record.dockTop) < 0.002) continue;

                record.dockTop = dockTop;
                CGFloat upper = record.nativeUpperBottom;
                CGFloat target = dockTop - DKProgressDockGap;
                if (record.progressHeight > 0.0) target -= record.progressHeight + DKProgressDockGap;

                if (record.usesStory) {
                    AWEStoryProgressContainerView *story = record.storyIndicator;
                    if (story && story.superview == root && !CGRectIsEmpty(record.storyLine)) {
                        CGRect visibleLine = [story convertRect:record.storyLine toView:root];
                        CGFloat storyManual = record.trackManualOffset;
                        CGFloat nativeBottom = CGRectGetMaxY(visibleLine) - DKAdjustDockTranslation(story) + storyManual;
                        DKProgressDockGeometry geometry = DKProgressDockSolve(
                            nativeBottom, visibleLine.size.height, dockTop, upper, storyManual, 0.0);
                        if (geometry.valid) {
                            target = geometry.progressTop + storyManual - DKProgressDockGap;
                            DKAdjustSetDockTranslation(story, -geometry.automaticProgressLift);
                        }
                    }
                } else if (record.progressContainer.superview == root && record.hasNativeTrackBottom) {
                    UIView *container = record.progressContainer;
                    AWEFeedProgressSlider *slider = record.cachedSlider;
                    if (!slider || slider.superview != container) {
                        slider = DKProgressOffsetSliderIn(container);
                        record.cachedSlider = slider;
                    }
                    if (slider && !CGRectIsEmpty(slider.bounds)) {
                        CGRect track = [slider convertRect:slider.bounds toView:root];
                        CGFloat progressManual = record.trackManualOffset;
                        DKProgressDockGeometry geometry = DKProgressDockSolve(
                            record.nativeTrackBottom, CGRectGetHeight(track), dockTop, upper, progressManual, 0.0);
                        if (geometry.valid) {
                            DKProgressDockPlaceTrack(container, track, geometry.progressBottom,
                                                     geometry.automaticProgressLift, NO);
                        }
                    }
                }

                CGFloat textLift = isfinite(upper) ? (upper - target + record.textClearance) : 0.0;
                // Carry the measured right-column clearance through the first live Dock tick.
                CGFloat rightLift = textLift + (insAuthorActive ? 0 : record.rightClearance);
                if (record.rightStack && isfinite(record.nativeRightBottom)) {
                    if (insAuthorActive) {
                        CGFloat liveAvatarTop = DKInstagramAuthorSyncLiveDockTopForPage(page, dockTop);
                        CGFloat rightLimit = isfinite(liveAvatarTop)
                            ? (isfinite(target) ? MIN(target, liveAvatarTop) : liveAvatarTop)
                            : DKProgressOffsetResolveRightBottomLimitCached(
                                page, root, record.leftStack, record.hasMeasuredNativeAvatarTop,
                                record.measuredNativeAvatarTop, dockTop, target, textLift);
                        rightLift = MAX(textLift, record.nativeRightBottom - rightLimit);
                    } else {
                        CGFloat rightLimit = DKProgressOffsetResolveRightBottomLimitCached(
                            page, root, record.leftStack, record.hasMeasuredNativeAvatarTop,
                            record.measuredNativeAvatarTop, dockTop, target, textLift);
                        if (isfinite(rightLimit) && rightLimit < target) {
                            rightLift = MAX(rightLift, record.nativeRightBottom - rightLimit);
                        }
                    }
                } else if (insAuthorActive) {
                    (void)DKInstagramAuthorSyncLiveDockTopForPage(page, dockTop);
                }
                record.upperBottom = record.text.contentBottom - textLift;
                [record.text applyWithLift:textLift rightLift:rightLift];
            }
        }];
    } @finally {
        [CATransaction commit];
    }
}

static BOOL DKProgressOffsetPageSupportsOffscreenDock(AWEPlayInteractionViewController *page, UIView *root) {
    if (!page || !root) return NO;
    if (DKVideoUsesNativeSearchGeometry(root, page)) return NO;
    NSUInteger depth = 0;
    for (UIViewController *vc = page.parentViewController; vc && depth < 10; vc = vc.parentViewController, depth++) {
        NSString *clsName = NSStringFromClass(vc.class);
        if ([clsName containsString:@"AwemeDetailTable"]
            || [clsName containsString:@"Search"]
            || [clsName containsString:@"DetailViewController"]) {
            return NO;
        }
    }
    UITableView *table = (UITableView *)DKFeedTableForView(root);
    if (table && !DKVideoFeedTableImmersionActive(table) && !DKVideoFullscreenOn()) {
        return NO;
    }
    return YES;
}

static BOOL DKProgressOffsetRootInPrewarmBand(UIView *root, DKProgressDockRecord *record) {
    UIWindow *window = root.window;
    if (!window || record.page.viewIfLoaded != root) return NO;
    if (root.hidden || root.alpha <= 0.01 || CGRectIsEmpty(root.bounds)) return NO;
    if (DKProgressOffsetRootActiveOnScreen(root, record)) return NO;
    CGRect inWindow = [root convertRect:root.bounds toView:window];
    CGFloat margin = MAX(CGRectGetHeight(window.bounds) * 1.5, 480.0);
    return !CGRectIsEmpty(CGRectIntersection(inWindow, CGRectInset(window.bounds, 0.0, -margin)));
}

NSUInteger DKProgressOffsetPrewarmIdleNow(NSUInteger maxCount) {
    if (!NSThread.isMainThread || gDKProgressDockRefreshing || maxCount == 0) return 0;
    if (DKGlassTabBarFeedMotionBusy() || !DKProgressDockSpacingActive()) return 0;
    if (!gDKProgressDockRoots.count) return 0;
    DKProgressDockLayoutScope layoutScope;
    NSUInteger warmed = 0;
    for (UIView *root in gDKProgressDockRoots.allObjects) {
        if (warmed >= maxCount) break;
        DKProgressDockRecord *record = objc_getAssociatedObject(root, &kDKProgressDockRecordKey);
        if (!record) continue;
        UITableView *table = record.table;
        if (table && (table.tracking || DKProgressTableInMotion(table))) continue;
        if ([table isKindOfClass:%c(AWEAwemeDetailTableView)]) continue;
        if (!DKProgressOffsetRootInPrewarmBand(root, record)) continue;
        AWEPlayInteractionViewController *page = record.page;
        if (!DKProgressOffsetPageSupportsOffscreenDock(page, root)) {
            DKProgressOffsetClearDock(record, root);
            continue;
        }
        DKVideoFeedTablePinHUDViewIfNeeded(root);
        UIView *related = [page respondsToSelector:@selector(bottomContainerView)] ? page.bottomContainerView : nil;
        UIView *left = [page respondsToSelector:@selector(leftContainerView)] ? page.leftContainerView : nil;
        if (DKProgressDockInsMasksLeftStack(left)) left = nil;
        UIView *right = [page respondsToSelector:@selector(rightContainerView)] ? page.rightContainerView : nil;
        if (!related && !left && !right) continue;
        NSString *itemID = DKProgressDockItemID(page);
        BOOL itemChanged = (itemID.length && record.itemID.length && ![itemID isEqualToString:record.itemID])
            || (record.hasMeasuredGeometry && itemID.length != record.itemID.length);
        CGFloat curLeftH = left ? CGRectGetHeight(left.bounds) : 0.0;
        CGFloat curRightH = right ? CGRectGetHeight(right.bounds) : 0.0;
        CGFloat curRelH = related ? CGRectGetHeight(related.bounds) : 0.0;
        // 离屏预加载 Cell 在进入视口前常保持 956pt 悬垂态；已做过一次悬垂归一化落位后若尺寸与作品 ID 未变，
        // 立即跳过而不再反复占用 kCFRunLoopBeforeWaiting 造成主线程空闲死循环重测！
        if (!itemChanged
            && record.hasNormalizedOverhangStamp
            && ((itemID.length == 0 && record.normalizedOverhangItemID.length == 0)
                || [itemID isEqualToString:record.normalizedOverhangItemID])
            && CGSizeEqualToSize(root.bounds.size, record.normalizedOverhangRootSize)
            && !DKProgressDockOriginsChanged(record, left, right, related)
            && fabs(curLeftH - record.normalizedLeftHeight) <= 0.5
            && fabs(curRightH - record.normalizedRightHeight) <= 0.5
            && fabs(curRelH - record.normalizedRelatedHeight) <= 0.5) {
            continue;
        }
        BOOL originsShifted = record.hasMeasuredGeometry && DKProgressDockOriginsChanged(record, left, right, related);
        BOOL hasRelPrewarm = (related != nil && !related.hidden && CGRectGetHeight(related.bounds) > 1.0);
        BOOL structureChanged = !record.hasMeasuredGeometry || itemChanged || originsShifted
            || record.leftStack != left || record.rightStack != right || record.relatedStack != related
            || !CGSizeEqualToSize(record.measuredRootSize, root.bounds.size)
            || !DKProgressDockUpperBottomPlausibleWithRelated(record.nativeUpperBottom, CGRectGetHeight(root.bounds), hasRelPrewarm ? 1 : 0);
        if (!structureChanged && !record.needsTextMeasurement && record.dirtyLanes == DKFeedDockLaneNone) continue;
        if (!record.text) record.text = [DKFeedDockTextLayout new];
        if (itemChanged) {
            [record.text restore];
            [record.samples removeAllObjects];
            record.progressHeight = 0;
            record.hasNativeTrackBottom = NO;
            record.anchoredTrackContainer = nil;
        }
        if (itemID.length) record.itemID = itemID;
        else if (itemChanged) record.itemID = nil;
        DKFeedDockLaneMask lanes = (structureChanged || record.text.isConservative || record.dirtyLanes == DKFeedDockLaneNone)
            ? DKFeedDockLaneAll : record.dirtyLanes;
        [record.text measureInRoot:root left:left right:right related:related dirtyLanes:lanes];
        CGFloat rootH = CGRectGetHeight(root.bounds);
        CGFloat primaryMaxY = DKProgressDockMaxStackBottomInRoot(root, left, right, nil);
        CGFloat relatedMaxY = related ? DKProgressDockMaxStackBottomInRoot(root, nil, nil, related) : 0.0;
        CGFloat appliedLeftLift = left ? -(left.transform.ty - DKAdjustDockTranslation(left)) : 0.0;
        CGFloat appliedRightLift = right ? -(right.transform.ty - DKAdjustDockTranslation(right)) : 0.0;
        CGFloat appliedRelatedLift = related ? -(related.transform.ty - DKAdjustDockTranslation(related)) : 0.0;
        CGFloat rawUpper = [record.text contentBottomBeforeLeftLift:appliedLeftLift
            rightLift:appliedRightLift relatedLift:appliedRelatedLift];
        CGFloat rawRight = [record.text rightContentBottomBeforeRightLift:appliedRightLift];
        record.relatedStack = related;
        record.leftStack = left;
        record.rightStack = right;
        BOOL primaryOverhang = DKProgressDockStackOverhangsRoot(primaryMaxY, rootH) != 0;
        BOOL relatedOverhang = hasRelPrewarm && (DKProgressDockRelatedOverhangsRoot(relatedMaxY, rootH) != 0);
        CGFloat overhangRefY = primaryOverhang ? primaryMaxY : relatedMaxY;
        if (primaryOverhang || relatedOverhang
            || !DKProgressDockUpperBottomPlausibleWithRelated(rawUpper, rootH, hasRelPrewarm ? 1 : 0)) {
            record.nativeUpperBottom = DKProgressDockNormalizeUnlaidOutUpperBottom(rawUpper, overhangRefY, rootH);
            record.nativeRightBottom = DKProgressDockNormalizeUnlaidOutUpperBottom(rawRight, primaryMaxY, rootH);
            record.measuredNativeAvatarTop = NAN;
            record.hasMeasuredNativeAvatarTop = NO;
            record.hasMeasuredGeometry = NO;
            record.prewarmed = NO;
            record.normalizedOverhangItemID = itemID;
            record.normalizedOverhangRootSize = root.bounds.size;
            record.normalizedLeftHeight = curLeftH;
            record.normalizedRightHeight = curRightH;
            record.normalizedRelatedHeight = curRelH;
            record.measuredLeftOriginY = DKProgressDockStackOriginY(left);
            record.measuredRightOriginY = DKProgressDockStackOriginY(right);
            record.measuredRelatedOriginY = DKProgressDockStackOriginY(related);
            record.hasNormalizedOverhangStamp = YES;
            record.dirtyLanes = DKFeedDockLaneAll;
            record.needsTextMeasurement = YES;
            record.deferredDockSync = YES;
        } else {
            record.nativeUpperBottom = rawUpper;
            record.nativeRightBottom = rawRight;
            record.measuredRootSize = root.bounds.size;
            record.measuredLeftHeight = curLeftH;
            record.measuredRightHeight = curRightH;
            record.measuredRelatedHeight = curRelH;
            record.measuredLeftOriginY = DKProgressDockStackOriginY(left);
            record.measuredRightOriginY = DKProgressDockStackOriginY(right);
            record.measuredRelatedOriginY = DKProgressDockStackOriginY(related);
            record.measuredNativeAvatarTop = left ? DKProgressOffsetMeasureUntranslatedLeftAvatarTop(root, left) : NAN;
            record.hasMeasuredNativeAvatarTop = YES;
            record.hasMeasuredGeometry = YES;
            record.prewarmed = YES;
            record.hasNormalizedOverhangStamp = NO;
            record.dirtyLanes = DKFeedDockLaneNone;
            record.needsTextMeasurement = NO;
            record.deferredTextMeasurement = NO;
        }
        CGFloat prewarmDockTop = DKProgressOffsetAuthorDockTopForPage(page);
        if (isfinite(prewarmDockTop)) {
            DKProgressPlacePreloadedText(record, prewarmDockTop);
        }
        DKFeedDockTextLayoutRecordPrewarm(NO);
        warmed++;
    }
    return warmed;
}

static void DKProgressOffsetStopIdlePrewarmObserver(void) {
    if (!gDKProgressIdlePrewarmObserver) return;
    CFRunLoopRemoveObserver(CFRunLoopGetMain(), gDKProgressIdlePrewarmObserver, kCFRunLoopCommonModes);
    CFRelease(gDKProgressIdlePrewarmObserver);
    gDKProgressIdlePrewarmObserver = NULL;
}

static void DKProgressOffsetScheduleIdlePrewarm(void) {
    if (!NSThread.isMainThread || gDKProgressIdlePrewarmObserver) return;
    if (!gDKProgressDockRoots.count || !DKProgressDockSpacingActive()) return;
    gDKProgressIdlePrewarmObserver = CFRunLoopObserverCreateWithHandler(
        kCFAllocatorDefault, kCFRunLoopBeforeWaiting, true, 2000000,
        ^(__unused CFRunLoopObserverRef observer, __unused CFRunLoopActivity activity) {
            if (DKGlassTabBarFeedMotionBusy() || DKInstagramDockMotionBusy()) return;
            if (!DKProgressOffsetPrewarmIdleNow(1)) DKProgressOffsetStopIdlePrewarmObserver();
        });
    if (gDKProgressIdlePrewarmObserver) {
        CFRunLoopAddObserver(CFRunLoopGetMain(), gDKProgressIdlePrewarmObserver, kCFRunLoopCommonModes);
    }
}

void DKProgressOffsetFlushDeferredLayout(void) {
    if (!NSThread.isMainThread || gDKProgressDockRefreshing
        || DKGlassTabBarFeedMotionBusy() || DKInstagramDockMotionBusy()) return;
    BOOL hasDeferred = NO;
    for (UIView *root in gDKProgressDockRoots.allObjects) {
        DKProgressDockRecord *record = objc_getAssociatedObject(root, &kDKProgressDockRecordKey);
        if (!record) continue;
        if (record.table && DKProgressTableInMotion(record.table)) continue;
        if ((record.deferredTextMeasurement || record.deferredDockSync || record.text.isConservative)
            && DKProgressOffsetRootActiveOnScreen(root, record)) {
            hasDeferred = YES;
            break;
        }
    }
    if (hasDeferred) DKProgressOffsetRefreshDock();
    else DKProgressOffsetScheduleIdlePrewarm();
}

void DKProgressOffsetFeedDidScroll(UITableView *table, BOOL settled) {
    if (settled && DKVideoSwitchSpeedIsAnimatingTable(table)) return;
    if (settled) DKGlassTabBarSetFeedPaging(table, NO);
    if (!table.window || gDKProgressDockRefreshing || !gDKProgressDockRoots.count) return;
    // A compositor-driven switch also advances the model at cell boundaries.
    // Admit pending pages there so the landing callback doesn't move their HUD.
    if (!settled && DKVideoFeedSmoothScrollIsCoastingFlyBy(table)) return;
    // 先做 O(1) 指针与布尔位短路，绝不在每像素 scrollViewDidScroll: 中无条件调用 convertRect: 遍历窗口矩阵。
    BOOL needsPass = NO;
    for (UIView *root in gDKProgressDockRoots) {
        DKProgressDockRecord *record = objc_getAssociatedObject(root, &kDKProgressDockRecordKey);
        if (!record || record.table != table) continue;
        if (!settled && !record.deferredDockSync) continue;
        UIView *cell = record.cellView;
        if (cell.superview == table && (cell.hidden || !CGRectIntersectsRect(cell.frame, CGRectInset(table.bounds, 0, -32)))) continue;
        if (DKProgressOffsetRootActiveOnScreen(root, record)) {
            needsPass = YES;
            break;
        }
    }
    if (needsPass && (DKProgressDockSpacingActive() || [table isKindOfClass:%c(AWEAwemeDetailTableView)])) {
        DKProgressOffsetRefreshRecords(table, settled);
    }
    if (settled && ![table isKindOfClass:%c(AWEAwemeDetailTableView)]) DKProgressOffsetScheduleIdlePrewarm();
}

static void DKProgressOffsetSyncSinglePageNow(AWEPlayInteractionViewController *page, BOOL entering) {
    if (!NSThread.isMainThread || gDKProgressDockRefreshing || !page) return;
    UIView *root = page.viewIfLoaded;
    if (!root || !root.window) return;
    DKProgressDockRecord *record = DKProgressDockRegister(page);
    if (!record) return;
    if (!DKProgressDockSpacingActive() && !DKProgressPageIsDetail(root, record)) return;
    if (DKProgressDeferMovingHUD(root, record)) return;
    DKProgressDockLayoutScope layoutScope;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    @try {
        [UIView performWithoutAnimation:^{
            DKDockViewport shared = {};
            record.deferredDockSync = NO;
            DKProgressOffsetSyncDock(root, entering, NO, &shared);
        }];
    } @finally {
        [CATransaction commit];
    }
}

// The same row can enter through viewWillAppear, willDisplay and the
// table delegate during one swipe. Reuse a completed, clean layout (or an already
// normalized moving overhang stamp) instead of re-measuring 5-6 times in one frame.
static BOOL DKProgressCanReuseMovingPage(DKProgressDockRecord *record, UIView *root, NSString *itemID) {
    if (!record.managed || record.inHostTemporaryOffset || record.deferredDockSync) return NO;
    if (!itemID.length || !CGSizeEqualToSize(root.bounds.size, record.measuredRootSize)) return NO;
    AWEPlayInteractionViewController *page = record.page;
    UIView *left = [page respondsToSelector:@selector(leftContainerView)] ? page.leftContainerView : nil;
    UIView *right = [page respondsToSelector:@selector(rightContainerView)] ? page.rightContainerView : nil;
    UIView *related = [page respondsToSelector:@selector(bottomContainerView)] ? page.bottomContainerView : nil;
    if (DKProgressDockInsMasksLeftStack(left)) left = nil;
    if (left != record.leftStack || right != record.rightStack || related != record.relatedStack
        || DKProgressDockOriginsChanged(record, left, right, related)) return NO;
    if (record.hasMeasuredGeometry
        && fabs(CGRectGetHeight(left.bounds) - record.measuredLeftHeight) <= 0.5
        && fabs(CGRectGetHeight(right.bounds) - record.measuredRightHeight) <= 0.5
        && fabs(CGRectGetHeight(related.bounds) - record.measuredRelatedHeight) <= 0.5
        && !record.needsTextMeasurement && !record.deferredTextMeasurement
        && record.dirtyLanes == DKFeedDockLaneNone
        && [itemID isEqualToString:record.itemID]) {
        return YES;
    }
    if (DKProgressTableInMotion(record.table)
        && record.hasNormalizedOverhangStamp
        && isfinite(record.nativeUpperBottom)
        && [itemID isEqualToString:record.normalizedOverhangItemID]
        && fabs(CGRectGetHeight(left.bounds) - record.normalizedLeftHeight) <= 0.5
        && fabs(CGRectGetHeight(right.bounds) - record.normalizedRightHeight) <= 0.5
        && fabs(CGRectGetHeight(related.bounds) - record.normalizedRelatedHeight) <= 0.5) {
        return YES;
    }
    return NO;
}

void DKProgressOffsetPreparePageBeforeDisplay(UIViewController *page) {
    if (!NSThread.isMainThread || gDKProgressDockRefreshing) return;
    if (!page || ![page isKindOfClass:NSClassFromString(@"AWEPlayInteractionViewController")]) return;
    AWEPlayInteractionViewController *interaction = (AWEPlayInteractionViewController *)page;
    UIView *root = interaction.viewIfLoaded;
    if (!root || !root.window) return;
    DKProgressRepairHUDChildren(interaction);
    DKProgressDockRecord *record = DKProgressDockRegister(interaction);
    if (!record) return;
    if (!DKProgressDockSpacingActive() && !DKProgressPageIsDetail(root, record)) return;
    if (DKVideoFeedSmoothScrollIsCoastingFlyBy(record.table)
        || DKProgressDeferMovingHUD(root, record)) {
        record.deferredDockSync = YES;
        return;
    }
    NSString *curID = DKProgressDockItemID(interaction);
    if (DKProgressTableInMotion(record.table) && DKProgressCanReuseMovingPage(record, root, curID)) return;
    BOOL idChanged = (curID.length && record.itemID.length && ![curID isEqualToString:record.itemID]);
    if (!record.hasMeasuredGeometry || idChanged || record.dirtyLanes != DKFeedDockLaneNone
        || !CGSizeEqualToSize(root.bounds.size, record.measuredRootSize)) {
        record.needsTextMeasurement = YES;
        if (!record.hasMeasuredGeometry || idChanged || !CGSizeEqualToSize(root.bounds.size, record.measuredRootSize)) {
            record.dirtyLanes = DKFeedDockLaneAll;
        }
    }
    DKProgressOffsetSyncSinglePageNow(interaction, YES);
}

static void DKProgressOffsetScheduleDockRefresh(void) {
    if (gDKProgressDockRefreshScheduled) return;
    gDKProgressDockRefreshScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!gDKProgressDockRefreshScheduled) return;
        // 合并原生布局通知，执行时只取最新的一帧。
        DKProgressOffsetRefreshDock();
    });
}

void DKProgressOffsetScheduleDetailRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKProgressOffsetScheduleDetailRefresh(); });
        return;
    }
    DKProgressOffsetScheduleDockRefresh();
}

void DKProgressOffsetRequestDockResync(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKProgressOffsetRequestDockResync(); });
        return;
    }
    BOOL hasDetail = NO;
    for (UIView *root in gDKProgressDockRoots.allObjects) {
        DKProgressDockRecord *record = objc_getAssociatedObject(root, &kDKProgressDockRecordKey);
        if (!record) continue;
        if (DKProgressPageIsDetail(root, record)) hasDetail = YES;
        record.deferredDockSync = YES;
        record.needsTextMeasurement = YES;
        record.dirtyLanes = DKFeedDockLaneAll;
    }
    if (!DKProgressDockSpacingActive() && !hasDetail) return;
    DKProgressOffsetScheduleDockRefresh();
}

void DKProgressOffsetRequestPageResync(UIViewController *page) {
    if (!NSThread.isMainThread || gDKProgressDockRefreshing || !page) return;
    if (![page isKindOfClass:NSClassFromString(@"AWEPlayInteractionViewController")]) return;
    AWEPlayInteractionViewController *interaction = (AWEPlayInteractionViewController *)page;
    UIView *root = interaction.viewIfLoaded;
    if (!root || !root.window) return;
    DKProgressDockRecord *record = DKProgressDockRegister(interaction);
    if (!record) return;
    if (!DKProgressDockSpacingActive() && !DKProgressPageIsDetail(root, record)) return;
    if (record.rightStack && !isfinite(record.nativeRightBottom)) {
        record.dirtyLanes = (DKFeedDockLaneMask)(record.dirtyLanes | DKFeedDockLaneRight);
        record.needsTextMeasurement = YES;
    }
    if (record.managed && isfinite(record.nativeUpperBottom) && DKProgressTableInMotion(record.table)) {
        record.deferredDockSync = YES;
        return;
    }
    if (DKProgressOffsetRootActiveOnScreen(root, record)) {
        DKProgressOffsetSyncSinglePageNow(interaction, NO);
    } else {
        record.deferredDockSync = YES;
    }
}

static char kDKPendingRowLayout;

void DKProgressOffsetRowDidLayout(UIView *stack) {
    if (!NSThread.isMainThread || gDKProgressDockRefreshing) return;
    UIView *root = stack.superview;
    if (![root.nextResponder isKindOfClass:%c(AWEPlayInteractionViewController)]) return;
    if (objc_getAssociatedObject(stack, &kDKPendingRowLayout)) return;
    DKProgressDockRecord *record = objc_getAssociatedObject(root, &kDKProgressDockRecordKey);
    if (!DKProgressTableInMotion(record.table)
        || ((!record.managed || !record.hasMeasuredGeometry) && ![record.table isKindOfClass:%c(AWEFeedTableView)])) {
        DKProgressOffsetStackDidLayout(stack);
        return;
    }
    // 子行可单独重排。保留最后一次几何变化，但不让每个子行都扫描整栈。
    objc_setAssociatedObject(stack, &kDKPendingRowLayout, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakStack = stack;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *current = weakStack;
        if (!current || !objc_getAssociatedObject(current, &kDKPendingRowLayout)) return;
        DKProgressOffsetStackDidLayout(current);
    });
}

void DKProgressOffsetStackDidLayout(UIView *stack) {
    if (!NSThread.isMainThread || gDKProgressDockRefreshing) return;
    if (objc_getAssociatedObject(stack, &kDKPendingRowLayout))
        objc_setAssociatedObject(stack, &kDKPendingRowLayout, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    AWEPlayInteractionViewController *page = (id)DKPlayInteractionControllerForView(stack);
    if (!page || stack.superview != page.viewIfLoaded) return;
    BOOL info = [page respondsToSelector:@selector(leftContainerView)] && page.leftContainerView == stack;
    BOOL interaction = [page respondsToSelector:@selector(rightContainerView)] && page.rightContainerView == stack;
    BOOL related = [page respondsToSelector:@selector(bottomContainerView)] && page.bottomContainerView == stack;
    if (!info && !interaction && !related) return;
    if (info && DKProgressDockInsMasksLeftStack(stack)) return;
    if (related && DKInstagramAuthorOverlayActive() && !DKInstagramShowsRelatedBar()) return;
    DKProgressDockRecord *record = DKProgressDockRegister(page);
    if (record.inHostTemporaryOffset && record.hasMeasuredGeometry) return;
    // Every child layout also notifies its stack. Carry a single dirty
    // measurement across intermediate cells until the landing enters range.
    DKFeedDockLaneMask laneBit = related ? DKFeedDockLaneRelated : (info ? DKFeedDockLaneLeft : DKFeedDockLaneRight);
    if (DKVideoFeedSmoothScrollIsCoastingFlyBy(record.table)) {
        record.needsTextMeasurement = YES;
        record.dirtyLanes = DKFeedDockLaneAll;
        record.deferredDockSync = YES;
        return;
    }
    BOOL movingFeed = DKProgressTableInMotion(record.table) && [record.table isKindOfClass:%c(AWEFeedTableView)];
    if (movingFeed && !DKProgressOffsetRootActiveOnScreen(page.viewIfLoaded, record)) {
        // 离屏复用会逐行更新内容。保留变动的栈，入屏时按最终状态测量一次。
        record.dirtyLanes = (DKFeedDockLaneMask)(record.dirtyLanes | laneBit);
        record.needsTextMeasurement = YES;
        record.deferredDockSync = YES;
        return;
    }
    CGFloat curStackOriginY = DKProgressDockStackOriginY(stack);
    CGFloat prevOriginY = related ? record.measuredRelatedOriginY : (info ? record.measuredLeftOriginY : record.measuredRightOriginY);
    BOOL originChanged = record.hasMeasuredGeometry && fabs(curStackOriginY - prevOriginY) > 0.5;
    static char kDKStackVisibleContentSigKey;
    NSArray<UIView *> *stackRows = [stack isKindOfClass:UIStackView.class]
        ? ((UIStackView *)stack).arrangedSubviews : stack.subviews;
    uint64_t rowSig = 1469598103934665603ULL;
    for (UIView *r in stackRows) {
        if (!r || r.hidden || r.alpha <= 0.01 || DKAdjustIsSmartCollapsed(r) || DKAdjustIsRowRemoved(r) || CGRectIsEmpty(r.bounds)) continue;
        CGFloat subMax = 0.0;
        for (UIView *s in r.subviews) {
            if (!s.hidden && s.alpha > 0.01 && !CGRectIsEmpty(s.bounds)) {
                CGFloat m = CGRectGetMaxY(s.frame) - DKAdjustDockTranslation(s);
                if (m > subMax) subMax = m;
            }
        }
        uint64_t tok = ((uint64_t)llround(CGRectGetHeight(r.bounds) * 2.0) & 0xFFF)
                     ^ (((uint64_t)llround(subMax * 2.0) & 0xFFF) << 12);
        rowSig = (rowSig ^ tok) * 1099511628211ULL;
    }
    NSNumber *prevSigNum = objc_getAssociatedObject(stack, &kDKStackVisibleContentSigKey);
    BOOL contentSigChanged = (prevSigNum == nil || prevSigNum.unsignedLongLongValue != rowSig);
    if (contentSigChanged)
        objc_setAssociatedObject(stack, &kDKStackVisibleContentSigKey, @(rowSig), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if (!originChanged && !contentSigChanged && record.hasMeasuredGeometry
        && CGSizeEqualToSize(page.viewIfLoaded.bounds.size, record.measuredRootSize)) {
        NSString *curID = DKProgressDockItemID(page);
        if ((!curID.length || [curID isEqualToString:record.itemID])) {
            CGFloat prevH = related ? record.measuredRelatedHeight : (info ? record.measuredLeftHeight : record.measuredRightHeight);
            if (fabs(CGRectGetHeight(stack.bounds) - prevH) <= 0.5 && (record.prewarmed || DKProgressDockInMotion(record))) {
                return;
            }
        }
    }
    record.dirtyLanes = (DKFeedDockLaneMask)(record.dirtyLanes | laneBit);
    if (!movingFeed && record.table && !DKProgressOffsetRootActiveOnScreen(page.viewIfLoaded, record)) {
        record.needsTextMeasurement = YES;
        record.deferredDockSync = YES;
        DKProgressOffsetScheduleIdlePrewarm();
        return;
    }
    NSString *itemID = DKProgressDockItemID(page);
    BOOL itemChanged = (itemID.length && record.itemID.length && ![itemID isEqualToString:record.itemID])
        || (record.hasMeasuredGeometry && itemID.length != record.itemID.length);
    CGFloat prevHeight = related ? record.measuredRelatedHeight : (info ? record.measuredLeftHeight : record.measuredRightHeight);
    BOOL heightChanged = record.hasMeasuredGeometry
        && (fabs(CGRectGetHeight(stack.bounds) - prevHeight) > 0.5 || originChanged || contentSigChanged);
    if (!itemChanged && !heightChanged && DKProgressDockInMotion(record) && record.managed && isfinite(record.nativeUpperBottom)
        && CGSizeEqualToSize(page.viewIfLoaded.bounds.size, record.measuredRootSize)) {
        record.deferredTextMeasurement = YES;
        return;
    }
    record.needsTextMeasurement = YES;
    if (!record.managed || !isfinite(record.nativeUpperBottom) || itemChanged || heightChanged) {
        DKProgressOffsetSyncSinglePageNow(page, !record.managed || itemChanged || heightChanged);
        return;
    }
    DKProgressOffsetScheduleDockRefresh();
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
    DKDockViewport shared = {};
    CGPoint inWindow = [bar convertPoint:point toView:window];
    for (UIView *root in gDKProgressDockRoots.allObjects) {
        DKProgressDockRecord *record = objc_getAssociatedObject(root, &kDKProgressDockRecordKey);
        if (!record.managed) continue;
        AWEPlayInteractionViewController *page = record.page;
        if (root.window != window || page.viewIfLoaded != root) continue;
        if (!isfinite(DKProgressDockTop(page, &shared)) || inWindow.y >= CGRectGetMinY(shared.dock)) continue;
        UIView *story = record.storyIndicator;
        if (story.superview == root && !CGRectIsEmpty(record.storyLine) && DKProgressDockCanHit(story, window)) {
            CGPoint local = [bar convertPoint:point toView:story];
            if (CGRectContainsPoint(story.bounds, local)) {
                UIView *hit = [story hitTest:local withEvent:event];
                if (hit) return hit;
            }
        }
        // 相邻 cell 可能也已注册；只转发当前屏内控件本身的命中。
        AWEFeedProgressSlider *slider = DKProgressOffsetSliderIn(record.progressContainer);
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
        // 兼容 INS 左下角作者信息卡：底栏紧凑态时允许点击落入原底栏区域内的作者卡按钮。
        Class insAuthorCls = NSClassFromString(@"DKInstagramAuthorView");
        if (insAuthorCls) {
            for (UIView *sub in root.subviews) {
                if (![sub isKindOfClass:insAuthorCls] || !DKProgressDockCanHit(sub, window)) continue;
                CGPoint local = [bar convertPoint:point toView:sub];
                if (CGRectContainsPoint(sub.bounds, local)) {
                    UIView *hit = [sub hitTest:local withEvent:event];
                    if (hit) return hit;
                }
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
    if (!NSThread.isMainThread || !DKProgressOffsetSliderIn(container)) return;
    if (!gDKProgressOffsetContainers) gDKProgressOffsetContainers = [NSHashTable weakObjectsHashTable];
    [gDKProgressOffsetContainers addObject:container];
    DKProgressDockRecord *record = DKProgressDockRegister((id)DKPlayInteractionControllerForView(container));
    if (!record.tracks) record.tracks = [NSHashTable weakObjectsHashTable];
    BOOL isNewTrack = ![record.tracks containsObject:container];
    if (isNewTrack) [record.tracks addObject:container];
    CGFloat base = 0;
    BOOL ready = DKProgressOffsetMeasureBar(container, &base);
    BOOL wasReady = objc_getAssociatedObject(container, &kDKProgressTrackReadyKey) != nil;
    if (ready != wasReady) objc_setAssociatedObject(container, &kDKProgressTrackReadyKey, ready ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (record.table && !DKProgressOffsetRootActiveOnScreen(record.page.viewIfLoaded, record)) {
        record.deferredDockSync = YES;
        return;
    }
    BOOL containerDrifted = NO;
    UIView *root = record.page.viewIfLoaded;
    if (record.managed && root && container.superview == root) {
        CGFloat curContainerBottom = CGRectGetMaxY(DKAdjustLayoutFrame(container));
        if (DKProgressDockContainerMatchesRoot(curContainerBottom, CGRectGetHeight(root.bounds))
            && (!record.hasNativeTrackBottom
                || (record.anchoredTrackContainer == container && fabs(curContainerBottom - record.anchoredContainerBottom) > 1.0))) {
            containerDrifted = YES;
        } else if (ready && isfinite(record.dockTop)) {
            AWEFeedProgressSlider *slider = DKProgressOffsetSliderIn(container);
            if (slider && !CGRectIsEmpty(slider.bounds)) {
                CGFloat actualBottom = CGRectGetMaxY([slider convertRect:slider.bounds toView:root]);
                CGFloat gap = DKProgressPageIsDetail(root, record) ? DKDetailProgressGap : DKProgressDockGap;
                CGFloat expectedBottom = record.dockTop - gap - DKAdjustValue(DKKeyProgressOffset);
                if (fabs(actualBottom - expectedBottom) > 1.5) {
                    containerDrifted = YES;
                }
            }
        }
    }
    if (!gDKProgressDockRefreshing && (isNewTrack || ready != wasReady || containerDrifted || !DKProgressDockInMotion(record) || !record.managed)) {
        if ((containerDrifted || (record.managed && ready && !wasReady)) && DKProgressOffsetRootActiveOnScreen(root, record)) {
            DKProgressOffsetSyncSinglePageNow(record.page, NO);
        } else {
            DKProgressOffsetScheduleDockRefresh();
        }
    }
    if (ready && container.window && (!record.page || record.page.isDisplaying) && !DKProgressDockInMotion(record))
        DKProgressOffsetStoreBase(DKKeyProgressBaseBottom, base);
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
static CGRect DKStoryIndicatorLine(AWEStoryProgressContainerView *view, UIView *bindingCell,
                                   UICollectionView **collectionOut) {
    CGRect current = [view respondsToSelector:@selector(currentProgressViewFrame)]
        ? CGRectIntersection([view currentProgressViewFrame], view.bounds) : CGRectNull;
    AWEStoryProgressSlideView *slide = [view respondsToSelector:@selector(slideView)] ? view.slideView : nil;
    UICollectionView *collection = [slide respondsToSelector:@selector(collectionView)] ? slide.collectionView : nil;
    if (!collection || ![collection isDescendantOfView:slide] || ![slide isDescendantOfView:view]
        || collection.hidden || slide.hidden || collection.alpha <= 0.01 || slide.alpha <= 0.01
        || CGRectIsEmpty(collection.bounds)) {
        if (CGRectIsEmpty(current) && !view.hidden && view.alpha > 0.01
            && CGRectGetHeight(view.bounds) >= 1.5 && CGRectGetHeight(view.bounds) <= 6.0
            && CGRectGetWidth(view.bounds) > 80.0) {
            return view.bounds;
        }
        return current;
    }
    if (collectionOut) *collectionOut = collection;
    CGRect segments = CGRectNull;
    Class segmentClass = NSClassFromString(@"AWEStoryProgressCell");
    if ([bindingCell isKindOfClass:segmentClass] && [bindingCell isDescendantOfView:collection]
        && !bindingCell.hidden && bindingCell.alpha > 0.01) {
        segments = CGRectIntersection([bindingCell convertRect:bindingCell.bounds toView:collection], collection.bounds);
    }
    if (CGRectIsEmpty(segments)) {
        for (UICollectionViewCell *cell in collection.visibleCells) {
            if (![cell isKindOfClass:segmentClass] || cell.hidden || cell.alpha <= 0.01) continue;
            CGRect rect = CGRectIntersection([cell convertRect:cell.bounds toView:collection], collection.bounds);
            if (!CGRectIsEmpty(rect)) segments = CGRectUnion(segments, rect);
        }
    }
    // The selected cell can be nil while the collection rebinds index 0/1.
    // The owner still specifies the actual item size even on the first bind.
    if (CGRectIsEmpty(segments) && CGRectIsEmpty(current) && collection.numberOfSections > 0
        && [collection numberOfItemsInSection:0] > 0) {
        id<UICollectionViewDelegateFlowLayout> provider = (id)slide;
        if ([provider respondsToSelector:@selector(collectionView:layout:sizeForItemAtIndexPath:)]) {
            CGSize size = [provider collectionView:collection layout:collection.collectionViewLayout
                           sizeForItemAtIndexPath:[NSIndexPath indexPathForItem:0 inSection:0]];
            if (size.width > 0 && DKProgressDockSameRailHeight(CGRectGetHeight(collection.bounds), size.height))
                segments = collection.bounds;
        }
    }
    if (CGRectIsEmpty(segments)) return current;
    // 6037: the UICollectionView's own visible band is 420x3; its parent
    // is a 440x23 hit area. Include both filled and unfilled segment cells.
    if (DKProgressDockSameRailHeight(CGRectGetHeight(collection.bounds), CGRectGetHeight(segments))) segments = collection.bounds;
    return CGRectIntersection([collection convertRect:segments toView:view], view.bounds);
}

static BOOL DKStoryIndicatorMeasureLine(AWEStoryProgressContainerView *view, CGRect line, CGFloat *out) {
    UIView *parent = view.superview;
    if (!parent || view.hidden || view.alpha < 0.01 || CGRectIsEmpty(line)) return NO;
    CGFloat top = view.center.y - CGRectGetHeight(view.bounds) / 2;
    CGFloat rows = CGRectGetHeight(DKStoryIndicatorBottomStack(parent).bounds);
    *out = CGRectGetHeight(parent.bounds) - top - CGRectGetMaxY(line) - rows;
    return YES;
}

static BOOL DKStoryIndicatorMeasure(AWEStoryProgressContainerView *view, CGFloat *out) {
    return DKStoryIndicatorMeasureLine(view, DKStoryIndicatorLine(view, nil, NULL), out);
}

static void DKStoryIndicatorApply(UIView *view) {
    DKAdjustTransform(view, CGAffineTransformMakeTranslation(0, -DKAdjustValue(DKKeyStoryIndicatorOffset)));
}

// Detail pages have no feed Dock. A hidden 40pt search suggestion still
// participates in Masonry, so place the whole hit area from the measured
// rail, not from the native stack reservation or the current transform.
CGFloat DKDetailStoryAuthorBottom(UIView *root, CGFloat limit, BOOL apply) {
    DKProgressDockRecord *record = objc_getAssociatedObject(root, &kDKProgressDockRecordKey);
    UIView *story = record.storyIndicator;
    if (apply && !isfinite(limit)) {
        if (story.superview == root) DKAdjustSetDockTranslation(story, 0);
        return NAN;
    }
    CGRect line = record.storyLine;
    if (!story || story.superview != root || story.hidden || story.alpha <= 0.01
        || CGRectIsEmpty(line) || CGRectGetHeight(line) > 6.0) return NAN;
    CGFloat lowerPadding = CGRectGetMaxY(story.bounds) - CGRectGetMaxY(line);
    CGFloat nativeBottom = CGRectGetMinY(DKAdjustLayoutFrame(story)) + CGRectGetMaxY(line) - CGRectGetMinY(story.bounds);
    DKProgressDockGeometry geometry = DKProgressDockSolve(nativeBottom, CGRectGetHeight(line),
        limit - MAX(0.0, lowerPadding - DKProgressDockGap), NAN, DKAdjustValue(DKKeyStoryIndicatorOffset), 0);
    if (!geometry.valid) return NAN;
    if (apply) DKAdjustSetDockTranslation(story, -geometry.automaticProgressLift);
    return geometry.progressTop - DKDetailProgressGap;
}

static void DKStoryIndicatorUpdate(UIView *view, UIView *bindingCell) {
    AWEPlayInteractionViewController *page = (id)DKPlayInteractionControllerForView(view);
    DKProgressDockRecord *prior = objc_getAssociatedObject(view, &kDKStoryDockOwnerKey);
    BOOL inPage = page && view.window && view.superview == page.viewIfLoaded && !DKPlaybackOverlayIsPureControl(view);
    if (prior && (!inPage || prior.page != page)) {
        DKAdjustSetDockTranslation(view, 0);
        if (prior.storyIndicator == view) { prior.storyIndicator = nil; prior.storyLine = CGRectZero; }
        objc_setAssociatedObject(view, &kDKStoryDockOwnerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKProgressOffsetScheduleDockRefresh();
    }
    if (!page || DKPlaybackOverlayIsPureControl(view)) return;
    if (!gDKStoryIndicators) gDKStoryIndicators = [NSHashTable weakObjectsHashTable];
    [gDKStoryIndicators addObject:view];
    DKStoryIndicatorApply(view);
    AWEStoryProgressContainerView *indicator = (id)view;
    UICollectionView *collection = nil;
    CGRect line = DKStoryIndicatorLine(indicator, bindingCell, &collection);
    if (inPage) {
        DKProgressDockRecord *record = DKProgressDockRegister(page);
        BOOL visible = !view.hidden && DKAdjustLayoutAlpha(view) > 0.01 && !CGRectIsEmpty(view.bounds);
        if (visible && collection && !record.storyIndicator) {
            record.storyIndicator = indicator;
            record.storyCollection = collection;
            objc_setAssociatedObject(view, &kDKStoryDockOwnerKey, record, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        NSString *workID = collection ? DKProgressDockItemID(page) : nil;
        if (visible && CGRectIsEmpty(line) && record.storyIndicator == indicator && record.storyCollection == collection
            && collection && [workID isEqual:record.storyWorkID] && workID.length
            && [indicator.slideView respondsToSelector:@selector(progressTotalCount)] && indicator.slideView.progressTotalCount > 0
            && DKProgressDockSameRailHeight(CGRectGetHeight(collection.bounds), CGRectGetHeight(record.storyLine))) {
            // During reload the data source can briefly expose no visible
            // cell. Reuse only the same work's previously measured rail band.
            line = CGRectIntersection([collection convertRect:collection.bounds toView:indicator], indicator.bounds);
        }
        if (!CGRectIsEmpty(line) && visible) {
            CGFloat layoutTop = CGRectGetMinY(DKAdjustLayoutFrame(view));
            BOOL changed = record.storyIndicator != indicator || record.storyCollection != collection || record.storyLayoutTop != layoutTop
                || CGRectGetMinY(record.storyLine) != CGRectGetMinY(line)
                || CGRectGetHeight(record.storyLine) != CGRectGetHeight(line);
            if (record.storyIndicator != indicator) {
                DKAdjustSetDockTranslation(record.storyIndicator, 0);
                record.storyIndicator = indicator;
                objc_setAssociatedObject(view, &kDKStoryDockOwnerKey, record, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            record.storyLine = line;
            record.storyCollection = collection;
            if (record.storyWorkID != workID && ![record.storyWorkID isEqual:workID]) record.storyWorkID = workID;
            record.storyLayoutTop = layoutTop;
            if ([record.table isKindOfClass:%c(AWEAwemeDetailTableView)]) {
                if (DKInstagramAuthorOverlayActive()) {
                    if (changed || !bindingCell || [bindingCell isKindOfClass:%c(AWEStoryProgressSlideView)]) DKInstagramAuthorSyncLayoutForPage(page);
                } else {
                    DKAdjustSetDockTranslation(view, 0);
                }
            } else {
                BOOL lostPlacement = NO;
                if (!changed && record.managed && record.usesStory) {
                    CGFloat desiredBottom = record.dockTop - DKProgressDockGap - DKAdjustValue(DKKeyStoryIndicatorOffset);
                    lostPlacement = fabs(CGRectGetMaxY([view convertRect:line toView:page.viewIfLoaded]) - desiredBottom) > 0.34;
                }
                if ((changed || lostPlacement) && !gDKProgressDockRefreshing) DKProgressOffsetScheduleDockRefresh();
            }
        } else if (record.storyIndicator == indicator && !CGRectIsEmpty(record.storyLine)) {
            record.storyLine = CGRectZero;
            DKAdjustSetDockTranslation(view, 0);
            DKProgressOffsetScheduleDockRefresh();
        }
    }
    CGFloat base = 0;
    DKProgressDockRecord *owner = objc_getAssociatedObject(view, &kDKStoryDockOwnerKey);
    if (view.window && page.isDisplaying && !DKProgressDockInMotion(owner) && DKStoryIndicatorMeasureLine(indicator, line, &base)) {
        DKProgressOffsetStoreBase(DKKeyStoryIndicatorBaseBottom, base);
    }
}

void DKStoryIndicatorLayout(UIView *view) {
    DKStoryIndicatorUpdate(view, nil);
}

void DKStorySegmentDidBind(UIView *view) {
    Class ownerClass = NSClassFromString(@"AWEStoryProgressContainerView");
    for (UIView *owner = view.superview; owner; owner = owner.superview) {
        if (![owner isKindOfClass:ownerClass]) continue;
        DKStoryIndicatorUpdate(owner, view);
        return;
    }
}

static void DKStoryIndicatorRefresh(void) {
    for (UIView *view in gDKStoryIndicators.allObjects) {
        DKStoryIndicatorApply(view);
        DKProgressDockRecord *record = objc_getAssociatedObject(view, &kDKStoryDockOwnerKey);
        if ([record.table isKindOfClass:%c(AWEAwemeDetailTableView)])
            DKInstagramAuthorSyncLayoutForPage(record.page);
    }
    DKProgressOffsetRefreshDock();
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
    [out appendFormat:@"文字测量统计：%@\n", DKFeedDockTextLayoutMetricsSummary()];
    for (UIView *container in gDKProgressOffsetContainers.allObjects) {
        if (!container.window) continue;
        AWEFeedProgressSlider *slider = DKProgressOffsetSliderIn(container);
        AWEDProgressCoreContainer *core = DKProgressOffsetCore(slider);
        CGFloat base = 0;
        BOOL ok = DKProgressOffsetMeasureBar(container, &base);
        [out appendFormat:@"  进度条 窗口frame=%@ 状态=%lld 已加上移=%@ 原生底边=%@\n",
            NSStringFromCGRect([slider convertRect:slider.bounds toView:nil]), DKProgressOffsetState(core),
            DKProgressOffsetApplied(core) ?: @"—", ok ? [NSString stringWithFormat:@"%.2fpt", base] : @"—"];
        UIView *root = DKPlayInteractionControllerForView(container).viewIfLoaded;
        DKProgressDockRecord *record = objc_getAssociatedObject(root, &kDKProgressDockRecordKey);
        if (record.managed && record.progressContainer == container) {
            CGRect line = [slider convertRect:slider.bounds toView:root];
            AWEArchEventDataController *edc = [core respondsToSelector:@selector(edc)] ? [core edc] : nil;
            CGFloat gap = DKProgressPageIsDetail(root, record) ? DKDetailProgressGap : DKProgressDockGap;
            [out appendFormat:@"    动态留白=%.0fpt 自动上移=%.2fpt 上间距=%.2fpt 下间距=%.2fpt\n",
                gap, [objc_getAssociatedObject(edc, &kDKProgressDockLiftKey) doubleValue],
                CGRectGetMinY(line) - record.upperBottom, record.dockTop - CGRectGetMaxY(line)];
        }
    }
    for (UIView *root in gDKProgressDockRoots.allObjects) {
        DKProgressDockRecord *record = objc_getAssociatedObject(root, &kDKProgressDockRecordKey);
        if (!root.window || !record.managed || !record.page.isDisplaying) continue;
        [out appendFormat:@"  Dock 文字当前框%@\n", [record.text geometryDescription]];
        for (NSNumber *key in [record.samples.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            NSString *(^describe)(void) = record.samples[key][@"geometry"];
            [out appendFormat:@"%@\n", describe()];
        }
    }
    for (UIView *view in gDKStoryIndicators.allObjects) {
        if (!view.window) continue;
        CGFloat base = 0;
        BOOL ok = DKStoryIndicatorMeasure((AWEStoryProgressContainerView *)view, &base);
        [out appendFormat:@"  图片指示器 窗口frame=%@ ty=%.1f 原生底边=%@",
            NSStringFromCGRect([view convertRect:view.bounds toView:nil]), view.transform.ty,
            ok ? [NSString stringWithFormat:@"%.2fpt", base] : @"—"];
        DKProgressDockRecord *owner = objc_getAssociatedObject(view, &kDKStoryDockOwnerKey);
        if (owner.usesStory && owner.storyIndicator == view) {
            [out appendFormat:@" 实际分段线=%@ Dock自动平移=%.3f",
                NSStringFromCGRect([view convertRect:owner.storyLine toView:nil]), DKAdjustDockTranslation(view)];
        }
        [out appendString:@"\n"];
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
    objc_setAssociatedObject(self, &kDKProgressFrameOffsetKey, applied, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // 原生 layout 可以反复写同一个 frame；同值不能把容器再次置脏造成重排循环。
    if (!gDKProgressDockRefreshing && !CGRectEqualToRect(previous, self.frame)) [self.superview setNeedsLayout];
}
%end

// 离屏预钉位与精确预排（原生风格与 Instagram 风格全覆盖）：
// Cell 入屏前先把 HUD 钉到 873pt 并完成精确字形排版，使入屏第一帧与停稳帧 0.0pt 完全重合，彻底消除上滑下坠与下滑上跳。
static void DKProgressOffsetPreplaceOffscreenPage(AWEPlayInteractionViewController *page, DKProgressDockRecord *record) {
    if (!NSThread.isMainThread || gDKProgressDockRefreshing || !page || !page.isViewLoaded
        || !record || !DKProgressDockSpacingActive()) return;
    if (record.table && DKVideoFeedSmoothScrollIsCoastingFlyBy(record.table)) return;
    UIView *root = page.view;
    if (CGRectIsEmpty(root.bounds)) return;
    if ([record.table isKindOfClass:%c(AWEAwemeDetailTableView)]) return;
    if (!DKProgressOffsetPageSupportsOffscreenDock(page, root)) {
        DKProgressOffsetClearDock(record, root);
        return;
    }
    DKProgressDockLayoutScope layoutScope;
    DKVideoFeedTablePinHUDViewIfNeeded(root);
    UIView *related = [page respondsToSelector:@selector(bottomContainerView)] ? page.bottomContainerView : nil;
    UIView *left = [page respondsToSelector:@selector(leftContainerView)] ? page.leftContainerView : nil;
    if (DKProgressDockInsMasksLeftStack(left)) left = nil;
    UIView *right = [page respondsToSelector:@selector(rightContainerView)] ? page.rightContainerView : nil;
    if (!left && !right && !related) return;
    CGFloat dockTop = DKProgressOffsetAuthorDockTopForPage(page);
    if (!isfinite(dockTop)) return;
    if (right && [right isKindOfClass:UIStackView.class]) {
        UIView *lastRow = ((UIStackView *)right).arrangedSubviews.lastObject;
        if (lastRow && !lastRow.hidden && CGRectIsEmpty(lastRow.bounds)) {
            [right setNeedsLayout];
            [right layoutIfNeeded];
        }
    }
    if (left && [left isKindOfClass:UIStackView.class]) {
        UIView *lastLeftRow = ((UIStackView *)left).arrangedSubviews.lastObject;
        if (lastLeftRow && !lastLeftRow.hidden && CGRectIsEmpty(lastLeftRow.bounds)) {
            [left setNeedsLayout];
            [left layoutIfNeeded];
        }
    }
    if (!record.text) record.text = [DKFeedDockTextLayout new];
    NSString *itemID = DKProgressDockItemID(page);
    BOOL itemChanged = (itemID.length && record.itemID.length && ![itemID isEqualToString:record.itemID])
        || (record.hasMeasuredGeometry && itemID.length != record.itemID.length);
    if (itemChanged) {
        record.inHostTemporaryOffset = NO;
        [record.text restore];
        [record.samples removeAllObjects];
        record.progressHeight = 0;
        record.hasNativeTrackBottom = NO;
        record.anchoredTrackContainer = nil;
    }
    if (itemID.length) record.itemID = itemID;
    [record.text measureInRoot:root left:left right:right related:related dirtyLanes:DKFeedDockLaneAll];
    CGFloat rootH = CGRectGetHeight(root.bounds);
    CGFloat primaryMaxY = DKProgressDockMaxStackBottomInRoot(root, left, right, nil);
    CGFloat relatedMaxY = related ? DKProgressDockMaxStackBottomInRoot(root, nil, nil, related) : 0.0;
    BOOL hasRelVisible = (related != nil && !related.hidden && CGRectGetHeight(related.bounds) > 1.0);
    CGFloat appliedLeftLift = left ? -(left.transform.ty - DKAdjustDockTranslation(left)) : 0.0;
    CGFloat appliedRightLift = right ? -(right.transform.ty - DKAdjustDockTranslation(right)) : 0.0;
    CGFloat appliedRelatedLift = related ? -(related.transform.ty - DKAdjustDockTranslation(related)) : 0.0;
    CGFloat rawUpper = [record.text contentBottomBeforeLeftLift:appliedLeftLift
        rightLift:appliedRightLift relatedLift:appliedRelatedLift];
    CGFloat rawRight = [record.text rightContentBottomBeforeRightLift:appliedRightLift];
    record.relatedStack = related;
    record.leftStack = left;
    record.rightStack = right;
    BOOL primaryOverhang = DKProgressDockStackOverhangsRoot(primaryMaxY, rootH) != 0;
    BOOL relatedOverhang = hasRelVisible && (DKProgressDockRelatedOverhangsRoot(relatedMaxY, rootH) != 0);
    CGFloat overhangRefY = primaryOverhang ? primaryMaxY : relatedMaxY;
    if (primaryOverhang || relatedOverhang
        || !DKProgressDockUpperBottomPlausibleWithRelated(rawUpper, rootH, hasRelVisible ? 1 : 0)) {
        record.nativeUpperBottom = DKProgressDockNormalizeUnlaidOutUpperBottom(rawUpper, overhangRefY, rootH);
        record.nativeRightBottom = DKProgressDockNormalizeUnlaidOutUpperBottom(rawRight, primaryMaxY, rootH);
        record.measuredNativeAvatarTop = NAN;
        record.hasMeasuredNativeAvatarTop = NO;
        record.hasMeasuredGeometry = NO;
        record.prewarmed = NO;
        record.dirtyLanes = DKFeedDockLaneAll;
        record.needsTextMeasurement = YES;
        record.deferredDockSync = YES;
    } else {
        record.nativeUpperBottom = rawUpper;
        record.nativeRightBottom = rawRight;
        record.measuredRootSize = root.bounds.size;
        record.measuredLeftHeight = left ? CGRectGetHeight(left.bounds) : 0.0;
        record.measuredRightHeight = right ? CGRectGetHeight(right.bounds) : 0.0;
        record.measuredRelatedHeight = related ? CGRectGetHeight(related.bounds) : 0.0;
        record.measuredLeftOriginY = DKProgressDockStackOriginY(left);
        record.measuredRightOriginY = DKProgressDockStackOriginY(right);
        record.measuredRelatedOriginY = DKProgressDockStackOriginY(related);
        record.measuredNativeAvatarTop = left ? DKProgressOffsetMeasureUntranslatedLeftAvatarTop(root, left) : NAN;
        record.hasMeasuredNativeAvatarTop = YES;
        record.hasMeasuredGeometry = YES;
        record.prewarmed = YES;
        record.dirtyLanes = DKFeedDockLaneNone;
        record.needsTextMeasurement = NO;
        record.deferredTextMeasurement = NO;
    }
    DKProgressPlacePreloadedText(record, dockTop);
}

void DKProgressOffsetHandlePageContentBind(AWEPlayInteractionViewController *page, BOOL forceRemeasure) {
    if (!NSThread.isMainThread) {
        __weak AWEPlayInteractionViewController *weakPage = page;
        dispatch_async(dispatch_get_main_queue(), ^{ DKProgressOffsetHandlePageContentBind(weakPage, forceRemeasure); });
        return;
    }
    if (!page || !page.isViewLoaded || gDKProgressDockRefreshing) return;
    UIView *root = page.view;
    // willDisplay 只按宿主更新后的布局同步一次。setModel 仍负责使旧作品缓存失效。
    if (!forceRemeasure && root.window) {
        DKProgressOffsetPreparePageBeforeDisplay(page);
        return;
    }
    DKProgressDockRecord *record = DKProgressDockRegister(page);
    if (!record) return;
    if (!DKProgressDockSpacingActive() && !DKProgressPageIsDetail(root, record)) return;
    if (forceRemeasure) record.inHostTemporaryOffset = NO;
    if (record.table && DKVideoFeedSmoothScrollIsCoastingFlyBy(record.table)) {
        record.deferredDockSync = YES;
        return;
    }
    NSString *itemID = DKProgressDockItemID(page);
    BOOL sameAlreadyMeasured = (record.managed || record.prewarmed) && record.hasMeasuredGeometry
        && itemID.length > 0 && [itemID isEqualToString:record.itemID]
        && CGSizeEqualToSize(root.bounds.size, record.measuredRootSize)
        && record.dirtyLanes == DKFeedDockLaneNone && !record.needsTextMeasurement;
    if (sameAlreadyMeasured && DKProgressTableInMotion(record.table)) {
        // A repeated setModel: for the visible work must not invalidate both
        // stacks mid-gesture. Real layout changes are tracked per stack.
        if (forceRemeasure) record.deferredTextMeasurement = YES;
        return;
    }
    BOOL itemChanged = (itemID.length && record.itemID.length && ![itemID isEqualToString:record.itemID])
        || (record.hasMeasuredGeometry && itemID.length != record.itemID.length);
    if (forceRemeasure || !record.hasMeasuredGeometry || itemChanged) {
        record.dirtyLanes = DKFeedDockLaneAll;
        record.needsTextMeasurement = YES;
        record.prewarmed = NO;
        if (itemChanged) {
            record.hasMeasuredGeometry = NO;
        }
    }
    if (forceRemeasure) {
        BOOL activeOnScreen = root.window && (!record.table || DKProgressOffsetRootActiveOnScreen(root, record));
        // setModel: 在列表预取与滑动复用路径中同步触发，此时 AutoLayout 尚未落定；
        // 离屏或正在滑动时不立即同步 layoutIfNeeded + 全量 TextKit 测量，避免切视频途中卡顿顿挫，
        // 离屏交由空闲 RunLoop 预热，在屏待 willDisplay / 停稳后单次精确测量。
        if (!activeOnScreen) {
            record.deferredDockSync = YES;
            DKProgressOffsetScheduleIdlePrewarm();
            return;
        }
        if (DKProgressTableInMotion(record.table)) {
            record.deferredDockSync = YES;
            record.deferredTextMeasurement = YES;
            return;
        }
        DKProgressOffsetSyncSinglePageNow(page, YES);
        return;
    }
    record.deferredDockSync = YES;
    if (DKProgressDockInMotion(record)) {
        DKProgressOffsetScheduleIdlePrewarm();
        return;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        DKProgressOffsetPreplaceOffscreenPage(page, record);
    }];
    [CATransaction commit];
}

void DKProgressOffsetLayoutPage(AWEPlayInteractionViewController *page) {
    if (!NSThread.isMainThread || gDKProgressDockRefreshing) return;
    DKProgressRepairHUDChildren(page);
    UIView *root = page.viewIfLoaded;
    DKProgressDockRecord *record = root ? objc_getAssociatedObject(root, &kDKProgressDockRecordKey) : nil;
    if (!record && root.window && (DKProgressDockSpacingActive() || DKProgressPageIsDetail(root, nil))) {
        record = DKProgressDockRegister(page);
        record.deferredDockSync = YES;
        record.needsTextMeasurement = YES;
        record.dirtyLanes = DKFeedDockLaneAll;
    }
    if (DKVideoFeedSmoothScrollIsCoastingFlyBy(record.table)) {
        record.deferredDockSync = YES;
        return;
    }
    if (DKProgressDeferMovingHUD(root, record)) return;
    // 评论退场或离屏页重新入屏时，重取当前进度并重测原生行位；
    // 若离屏预热已完成且容器/各栈尺寸未变，直接保留 prewarmed 测量缓存（将预热命中率从 0% 提升至接近 100%，消除切页瞬间 TextKit 卡顿）。
    if (record.managed || record.deferredDockSync) {
        if (record.inHostTemporaryOffset && record.hasMeasuredGeometry) {
            return;
        }
        UIView *related = [page respondsToSelector:@selector(bottomContainerView)] ? page.bottomContainerView : nil;
        UIView *left = [page respondsToSelector:@selector(leftContainerView)] ? page.leftContainerView : nil;
        if (DKProgressDockInsMasksLeftStack(left)) left = nil;
        UIView *right = [page respondsToSelector:@selector(rightContainerView)] ? page.rightContainerView : nil;
        NSString *curID = DKProgressDockItemID(page);
        BOOL hasRelNow = (related != nil && !related.hidden && CGRectGetHeight(related.bounds) > 1.0);
        BOOL geometryUnchanged = record.hasMeasuredGeometry
            && isfinite(record.nativeUpperBottom)
            && DKProgressDockUpperBottomPlausibleWithRelated(record.nativeUpperBottom, CGRectGetHeight(root.bounds), hasRelNow ? 1 : 0)
            && CGSizeEqualToSize(root.bounds.size, record.measuredRootSize)
            && (!curID.length || [curID isEqualToString:record.itemID])
            && record.leftStack == left && record.rightStack == right && record.relatedStack == related
            && fabs((left ? CGRectGetHeight(left.bounds) : 0.0) - record.measuredLeftHeight) <= 0.5
            && fabs((right ? CGRectGetHeight(right.bounds) : 0.0) - record.measuredRightHeight) <= 0.5
            && fabs((related ? CGRectGetHeight(related.bounds) : 0.0) - record.measuredRelatedHeight) <= 0.5
            && !DKProgressDockOriginsChanged(record, left, right, related);
        if (geometryUnchanged && record.prewarmed && !record.needsTextMeasurement && record.dirtyLanes == DKFeedDockLaneNone) {
            if (!record.managed && root.window && DKProgressOffsetRootActiveOnScreen(root, record)) {
                DKProgressOffsetSyncSinglePageNow(page, YES);
            }
            return;
        }
        if (geometryUnchanged && record.managed && !record.needsTextMeasurement && record.dirtyLanes == DKFeedDockLaneNone) {
            if (!DKProgressDockInMotion(record)) {
                DKProgressOffsetScheduleDockRefresh();
            }
            return;
        }
        record.dirtyLanes = DKFeedDockLaneAll;
        if (!geometryUnchanged && record.managed && record.hasMeasuredGeometry
            && DKProgressTableInMotion(record.table) && !DKProgressPageIsDetail(root, record)
            && DKProgressOffsetRootActiveOnScreen(root, record)) {
            // UIKit can move both stack origins without relaying out either
            // stack. Resolve the new anchors before the frame is committed.
            record.needsTextMeasurement = YES;
            DKProgressOffsetSyncSinglePageNow(page, YES);
            return;
        }
        if (DKProgressDockInMotion(record) && record.managed && isfinite(record.nativeUpperBottom)
            && CGSizeEqualToSize(root.bounds.size, record.measuredRootSize)) {
            record.deferredTextMeasurement = YES;
            return;
        }
        BOOL uninitialized = !record.managed || !isfinite(record.nativeUpperBottom)
            || !CGSizeEqualToSize(root.bounds.size, record.measuredRootSize);
        if (uninitialized && root.window && DKProgressOffsetRootActiveOnScreen(root, record)) {
            record.needsTextMeasurement = YES;
            DKProgressOffsetSyncSinglePageNow(page, YES);
            return;
        }
        record.needsTextMeasurement = YES;
        DKProgressOffsetScheduleDockRefresh();
    }
}

%group DKProgressInteractionAnimHooks
%hook AWEPlayInteractionViewController
- (void)animateLeftBottomByXOffset:(double)x yOffset:(double)y alpha:(double)alpha {
    UIView *left = [self respondsToSelector:@selector(leftContainerView)] ? self.leftContainerView : nil;
    UIView *right = [self respondsToSelector:@selector(rightContainerView)] ? self.rightContainerView : nil;
    UIView *bottom = [self respondsToSelector:@selector(bottomContainerView)] ? self.bottomContainerView : nil;
    BOOL returningToRest = (fabs(x) <= 0.01 && fabs(y) <= 0.01 && alpha >= 0.99);
    DKProgressDockRecord *record = self.isViewLoaded ? objc_getAssociatedObject(self.view, &kDKProgressDockRecordKey) : nil;
    BOOL comments = [self respondsToSelector:@selector(isCommentVCShowing)] && self.isCommentVCShowing;
    BOOL holdPaging = (record.managed || record.prewarmed)
        && DKProgressHoldPagingHUD(x, y, DKProgressTableInMotion(record.table), comments);
    BOOL holdCaption = holdPaging || (DKProgressHoldCaptionOnFade(x, y, alpha) && !comments);
    BOOL wasDisplaced = record && record.inHostTemporaryOffset;
    if (record && !returningToRest) {
        record.inHostTemporaryOffset = YES;
    }
    DKAdjustBeginHostTransformWrite(left);
    DKAdjustBeginHostTransformWrite(right);
    DKAdjustBeginHostTransformWrite(bottom);
    if (holdCaption) {
        %orig(x, 0.0, alpha);
    } else if (returningToRest && !wasDisplaced && (DKCommentFreezeOn() || DKVideoFullscreenOn())) {
        // 关闭半屏评论区时宿主此前并未发生倍速位移（!wasDisplaced），却会在动画块内调用 (0,0,1)：
        // 直接禁动画执行 %orig，彻底阻止 UIKit 给左侧栏/底部栏挂上 transform/opacity 过渡补间造成闪一下！
        [UIView performWithoutAnimation:^{ %orig; }];
    } else {
        %orig;
    }
    DKAdjustEndHostTransformWrite(left, returningToRest || holdCaption);
    DKAdjustEndHostTransformWrite(right, returningToRest || holdPaging);
    DKAdjustEndHostTransformWrite(bottom, returningToRest || holdCaption);
    if (record) {
        record.inHostTemporaryOffset = !returningToRest && !holdPaging;
        if (returningToRest && wasDisplaced && self.view.window && DKProgressDockSpacingActive()) {
            // 仅在真正退出长按倍速等宿主临时位移（wasDisplaced==YES）时强制全量重测重同步；
            // 关闭评论区（wasDisplaced==NO）保持现有精确位姿零扰动、零延迟二次跳闪。
            record.needsTextMeasurement = YES;
            record.dirtyLanes = DKFeedDockLaneAll;
            DKProgressOffsetSyncSinglePageNow(self, NO);
            NSTimeInterval animDur = UIView.inheritedAnimationDuration;
            if (animDur > 0.01) {
                __weak AWEPlayInteractionViewController *weakSelf = self;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((animDur + 0.03) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    AWEPlayInteractionViewController *strongSelf = weakSelf;
                    if (!strongSelf || !strongSelf.isViewLoaded || !strongSelf.view.window) return;
                    DKProgressDockRecord *rec = objc_getAssociatedObject(strongSelf.view, &kDKProgressDockRecordKey);
                    if (!rec || rec.inHostTemporaryOffset) return;
                    rec.needsTextMeasurement = YES;
                    rec.dirtyLanes = DKFeedDockLaneAll;
                    DKProgressOffsetSyncSinglePageNow(strongSelf, NO);
                });
            }
        } else if ((!record.managed || !isfinite(record.nativeUpperBottom)) && self.view.window) {
            DKProgressOffsetSyncSinglePageNow(self, YES);
        }
    }
}
%end
%end

%group DKProgressDockGestureHooks
%hook AWEFeedProgressSlider
- (void)handleProgressGesture:(UIGestureRecognizer *)gesture {
    %orig;
    UIViewController *page = DKPlayInteractionControllerForView(self);
    if (gesture.state == UIGestureRecognizerStateBegan || gesture.state == UIGestureRecognizerStateChanged) {
        DKSmartCleanPageSetProgressSliding(page, YES);
        if ([page isKindOfClass:%c(AWEPlayInteractionViewController)]) DKProgressRepairHUDChildren((id)page);
    } else if (gesture.state == UIGestureRecognizerStateEnded || gesture.state == UIGestureRecognizerStateCancelled
               || gesture.state == UIGestureRecognizerStateFailed) {
        DKSmartCleanPageSetProgressSliding(page, NO);
        if ([page isKindOfClass:%c(AWEPlayInteractionViewController)]) {
            DKProgressRepairHUDChildren((id)page);
            __weak AWEPlayInteractionViewController *weakPage = (id)page;
            dispatch_async(dispatch_get_main_queue(), ^{
                AWEPlayInteractionViewController *strongPage = weakPage;
                if (strongPage) DKProgressRepairHUDChildren(strongPage);
            });
        }
        // 等原生拖动状态和手势状态一起退出，即使 Dock 已停帧也完成最后一次对齐。
        DKProgressOffsetScheduleDockRefresh();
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

%group DKProgressFeedPagingHooks
%hook AWEFeedTableViewController
- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    %orig;
    if (!NSThread.isMainThread || gDKProgressDockRefreshing || table != self.tableView) return;
    BOOL flyBy = DKVideoFeedSmoothScrollIsCoastingFlyBy(table);
    for (UIView *root in gDKProgressDockRoots.allObjects) {
        if (![root isDescendantOfView:cell]) continue;
        DKProgressDockRecord *record = objc_getAssociatedObject(root, &kDKProgressDockRecordKey);
        record.cellView = cell;
        if (!flyBy && record.table == table && record.page
            && DKProgressCanReuseMovingPage(record, root, DKProgressDockItemID(record.page))) continue;
        record.table = table;
        record.deferredDockSync = YES;
        if (flyBy) continue;
        if (!record.hasMeasuredGeometry || record.dirtyLanes != DKFeedDockLaneNone) {
            record.needsTextMeasurement = YES;
            if (!record.hasMeasuredGeometry) record.dirtyLanes = DKFeedDockLaneAll;
        }
        // 未挂窗的 cell 交给 didMoveToWindow，已挂窗的离屏页在首个可见滚动帧处理。
        if (DKProgressTableInMotion(table) && !DKProgressOffsetRootActiveOnScreen(root, record)) continue;
        if (record.page && DKProgressDockSpacingActive()) {
            if (root.window) {
                DKProgressOffsetSyncSinglePageNow(record.page, YES);
            } else {
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                [UIView performWithoutAnimation:^{
                    DKProgressOffsetPreplaceOffscreenPage(record.page, record);
                }];
                [CATransaction commit];
                // PreplaceOffscreenPage already synchronizes the author with the measured Dock top.
            }
        }
    }
    if (!flyBy) DKProgressOffsetFeedDidScroll(table, NO);
}
%end
%end

%group DKProgressDetailPagingHooks
%hook AWEAwemeDetailTableViewController
- (void)scrollViewDidEndDragging:(UIScrollView *)scroll willDecelerate:(BOOL)decelerate {
    %orig;
    if (!decelerate && scroll == self.tableView) DKProgressOffsetFeedDidScroll(self.tableView, YES);
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scroll {
    %orig;
    if (scroll == self.tableView) DKProgressOffsetFeedDidScroll(self.tableView, YES);
}
- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scroll {
    %orig;
    if (scroll == self.tableView) DKProgressOffsetFeedDidScroll(self.tableView, YES);
}
%end
%end

@interface AWEFeedViewCell : UITableViewCell
@end

static void DKProgressOffsetSyncMountedFeedCell(UITableViewCell *cell) {
    if (!NSThread.isMainThread || !cell || cell.hidden || !cell.window
        || gDKProgressDockRefreshing || !DKProgressDockSpacingActive()) return;
    for (UIView *root in gDKProgressDockRoots.allObjects) {
        if (!root.window || ![root isDescendantOfView:cell]) continue;
        DKProgressDockRecord *record = objc_getAssociatedObject(root, &kDKProgressDockRecordKey);
        if (!record || !record.page) continue;
        record.cellView = cell;
        if (record.table && DKVideoFeedSmoothScrollIsCoastingFlyBy(record.table)) {
            record.deferredDockSync = YES;
            continue;
        }
        if (DKProgressOffsetRootActiveOnScreen(root, record)) {
            if (!record.managed || record.deferredDockSync || !isfinite(record.nativeUpperBottom)
                || !CGSizeEqualToSize(root.bounds.size, record.measuredRootSize)) {
                DKProgressOffsetSyncSinglePageNow(record.page, YES);
            }
        } else if (DKProgressTableInMotion(record.table)) {
            record.deferredDockSync = YES;
        } else if (!record.hasMeasuredGeometry || record.needsTextMeasurement || !record.prewarmed) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            [UIView performWithoutAnimation:^{
                DKProgressOffsetPreplaceOffscreenPage(record.page, record);
            }];
            [CATransaction commit];
        }
    }
}

%group DKProgressFeedCellHooks
%hook AWEFeedViewCell
- (void)didMoveToWindow {
    %orig;
    DKProgressOffsetSyncMountedFeedCell(self);
}
- (void)setHidden:(BOOL)hidden {
    BOOL wasHidden = self.hidden;
    %orig;
    if (wasHidden && !hidden) {
        DKProgressOffsetSyncMountedFeedCell(self);
    }
}
%end
%end

@interface AWEPlayInteractionDescriptionLabel : UIView
@end

static void DKProgressOffsetNotifyDescriptionLabelChanged(UIView *label, CGSize prevSize) {
    if (!NSThread.isMainThread || gDKProgressDockRefreshing || !label || !label.window) return;
    if (fabs(CGRectGetHeight(label.bounds) - prevSize.height) <= 0.5 && prevSize.height > 0.0) return;
    if (!DKProgressDockSpacingActive()) return;
    AWEPlayInteractionViewController *page = (id)DKPlayInteractionControllerForView(label);
    UIView *root = page.viewIfLoaded;
    if (!page || !root || root.window != label.window) return;
    DKProgressDockRecord *record = objc_getAssociatedObject(root, &kDKProgressDockRecordKey);
    if (!record || record.inHostTemporaryOffset) return;
    record.dirtyLanes = (DKFeedDockLaneMask)(record.dirtyLanes | DKFeedDockLaneLeft);
    record.needsTextMeasurement = YES;
    if (DKProgressOffsetRootActiveOnScreen(root, record) && !DKProgressDockInMotion(record)) {
        DKProgressOffsetScheduleDockRefresh();
    } else {
        record.deferredDockSync = YES;
    }
}

%group DKProgressDescriptionLabelHooks
%hook AWEPlayInteractionDescriptionLabel
- (void)setFrame:(CGRect)frame {
    CGSize prev = self.bounds.size;
    %orig;
    DKProgressOffsetNotifyDescriptionLabelChanged(self, prev);
}
- (void)setBounds:(CGRect)bounds {
    CGSize prev = self.bounds.size;
    %orig;
    DKProgressOffsetNotifyDescriptionLabelChanged(self, prev);
}
- (void)setTextLayout:(id)textLayout {
    %orig;
    DKProgressOffsetNotifyDescriptionLabelChanged(self, CGSizeZero);
}
%end
%end

@interface AWEPlayInteractionSearchAnchorView : UIView
@end

static void DKProgressOffsetNotifyRelatedAnchorChanged(UIView *anchorView, CGSize prevSize) {
    if (!NSThread.isMainThread || gDKProgressDockRefreshing || !anchorView || !anchorView.window) return;
    if (fabs(CGRectGetHeight(anchorView.bounds) - prevSize.height) <= 0.5 && prevSize.height > 0.0) return;
    if (!DKProgressDockSpacingActive()) return;
    AWEPlayInteractionViewController *page = (id)DKPlayInteractionControllerForView(anchorView);
    UIView *root = page.viewIfLoaded;
    if (!page || !root || root.window != anchorView.window) return;
    DKProgressDockRecord *record = objc_getAssociatedObject(root, &kDKProgressDockRecordKey);
    if (!record || record.inHostTemporaryOffset) return;
    record.dirtyLanes = (DKFeedDockLaneMask)(record.dirtyLanes | DKFeedDockLaneRelated);
    record.needsTextMeasurement = YES;
    if (DKProgressOffsetRootActiveOnScreen(root, record) && !DKProgressDockInMotion(record)) {
        DKProgressOffsetScheduleDockRefresh();
    } else {
        record.deferredDockSync = YES;
    }
}

%group DKProgressSearchAnchorHooks
%hook AWEPlayInteractionSearchAnchorView
- (void)setFrame:(CGRect)frame {
    CGSize prev = self.bounds.size;
    %orig;
    DKProgressOffsetNotifyRelatedAnchorChanged(self, prev);
}
- (void)setBounds:(CGRect)bounds {
    CGSize prev = self.bounds.size;
    %orig;
    DKProgressOffsetNotifyRelatedAnchorChanged(self, prev);
}
- (void)didMoveToWindow {
    %orig;
    if (self.window) DKProgressOffsetNotifyRelatedAnchorChanged(self, CGSizeZero);
}
%end
%end

%ctor {
    %init;
    if (NSClassFromString(@"AWEFeedViewCell")) {
        %init(DKProgressFeedCellHooks);
    }
    Class descLabelCls = NSClassFromString(@"AWEPlayInteractionDescriptionLabel");
    if (descLabelCls && [descLabelCls instancesRespondToSelector:NSSelectorFromString(@"setTextLayout:")]) {
        %init(DKProgressDescriptionLabelHooks);
    }
    if (NSClassFromString(@"AWEPlayInteractionSearchAnchorView")) {
        %init(DKProgressSearchAnchorHooks);
    }
    Class feed = NSClassFromString(@"AWEFeedTableViewController");
    if ([feed instancesRespondToSelector:@selector(tableView:willDisplayCell:forRowAtIndexPath:)]) {
        %init(DKProgressFeedPagingHooks);
    }
    Class detailFeed = NSClassFromString(@"AWEAwemeDetailTableViewController");
    if ([detailFeed instancesRespondToSelector:@selector(scrollViewDidEndDragging:willDecelerate:)]
        && [detailFeed instancesRespondToSelector:@selector(scrollViewDidEndDecelerating:)]
        && [detailFeed instancesRespondToSelector:@selector(scrollViewDidEndScrollingAnimation:)]) {
        %init(DKProgressDetailPagingHooks);
    }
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
    if ([NSClassFromString(@"AWEPlayInteractionViewController")
            instancesRespondToSelector:@selector(animateLeftBottomByXOffset:yOffset:alpha:)]) {
        %init(DKProgressInteractionAnimHooks);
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
