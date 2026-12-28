//
//  DKPlaybackClean.xm
//  DYKiller
//
//  播放页精简：显示 / 隐藏 / 移除。
//  昵称上方标签与底部相关栏目由动态目录管理，统一档位覆盖未知类型，独立选择保持不变。
//
//  实现：
//   - 隐藏：对目标挂透明 mask（DKAdjustFade 系数 0），不改 alpha / hidden，命中与位置不变。整行项淡出行的直接子视图，
//     与「昵称文案」挂在行上的透明度 mask 叠乘。
//   - 移除（整行）：行显隐交给 DKElementRowHiding，行隐藏后由抖音的 UIStackView 原生收拢。
//   - 移除（子视图）：标签元素的三个子视图在各自 -setHidden: 汇聚点写入「抖音请求值 || 移除」；昵称右侧标签在标签管理器
//     更新后写隐藏，横向标签栈原生收窄。标签行只剩被移除的内容时整行一并移除。
//   - 全屏观看：入口不在元素栈里。移除时让控制器不显示入口（不再为入口上移视频），并在入口 -setHidden: 处保持隐藏。
//

#import "DKPlaybackClean.h"
#import "DKInstagramStyle.h"
#import "DKPlaybackCleanRules.h"
#import "DKPlaybackCatalog.h"
#import "DKElementRowHiding.h"
#import "DKRelatedBarBackground.h"
#import "DouyinHeaders.h"
#import "DKKeys.h"
#import "DKSmartClean.h"
#import "DKSmartCleanChrome.h"
#import "DKSmartCleanPolicy.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import <objc/runtime.h>

static char kDKCleanHostHiddenKey;      // 子视图 / 全屏入口：抖音最近一次请求的 hidden
static char kDKCleanRemovedKey;         // 子视图：当前由本模块保持隐藏
static char kDKCleanTagOriginalKey;     // 昵称右侧标签：移除前的 hidden
static char kDKCleanRowFadedKey;        // 行：直接子视图已挂淡出
static char kDKCleanSmartHiddenKey;
static char kDKCleanSmartCollapsedKey;
static char kDKCleanSmartTagsKey;
static char kDKCleanMixedBadgesKey;
static char kDKCleanPersistentRowKey;

static NSHashTable<AWEElementStackView *> *gDKCleanStacks;
static NSHashTable<UIView *> *gDKCleanEntries;

// Labels inside a verified TagsElementV2 can be populated after their parent
// stack has finished layout. Observe only the bound row's labels while Light is active.
static char kDKBadgeTextWatchKey;
@interface DKCleanBadgeTextWatch : NSObject
@property (nonatomic, weak) UIView *row;
@property (nonatomic, strong) NSHashTable<UILabel *> *labels;
@end
@implementation DKCleanBadgeTextWatch
- (instancetype)init {
    if ((self = [super init])) _labels = [NSHashTable weakObjectsHashTable];
    return self;
}
- (void)bindLabelsIn:(UIView *)node {
    if ([node isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)node;
        if (![_labels containsObject:label]) {
            [_labels addObject:label];
            [label addObserver:self forKeyPath:@"text" options:0 context:&kDKBadgeTextWatchKey];
            [label addObserver:self forKeyPath:@"attributedText" options:0 context:&kDKBadgeTextWatchKey];
        }
    }
    for (UIView *child in node.subviews) [self bindLabelsIn:child];
}
- (void)stopObserving:(UILabel *)label {
    [label removeObserver:self forKeyPath:@"text" context:&kDKBadgeTextWatchKey];
    [label removeObserver:self forKeyPath:@"attributedText" context:&kDKBadgeTextWatchKey];
}
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context != &kDKBadgeTextWatchKey) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    UIView *row = self.row;
    if (row.window && [object isDescendantOfView:row]) DKPlaybackCleanRowDidLayout(row);
    else {
        [self stopObserving:object];
        [_labels removeObject:object];
    }
}
- (void)dealloc {
    for (UILabel *label in _labels) [self stopObserving:label];
}
@end

static void DKCleanUpdateBadgeTextWatch(UIView *row, id element, BOOL enabled) {
    DKCleanBadgeTextWatch *watch = objc_getAssociatedObject(row, &kDKBadgeTextWatchKey);
    if (!enabled || ![element isKindOfClass:%c(AWEPlayInteractionTagsElementV2)]
        || !row.window || (DKSmartCleanCurrentMode() != DKSmartCleanModeLight && DKSmartCleanCurrentMode() != DKSmartCleanModeImmersive)) {
        if (watch) objc_setAssociatedObject(row, &kDKBadgeTextWatchKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (!watch) {
        watch = [DKCleanBadgeTextWatch new];
        watch.row = row;
        objc_setAssociatedObject(row, &kDKBadgeTextWatchKey, watch, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [watch bindLabelsIn:row];
}

static CGFloat DKCleanFadeFactor(DKDisplayMode mode) {
    return mode == DKDisplayModeHide ? 0.0 : 1.0;
}

#pragma mark - 行档位

// 总开关优先于单项档位；未登记的锚点与底部栏目同样受各自总开关管理。
static DKDisplayMode DKCleanRowMode(UIView *row) {
    DKDisplayMode mode;
    if (DKPlaybackCatalogRowMode(row, &mode)) {
        // 特效和模板共用拍同款档位。只覆盖本次显示，不改写原档位。
        if (mode != DKDisplayModeRemove && DKPrefBool(DKKeyPlaybackHidePauseRecognition)
            && [DKCleanKeyForRow(row) isEqualToString:DKKeyPlaybackPropEffectMode]) return DKDisplayModeRemove;
        return mode;
    }
    NSString *key = DKCleanKeyForRow(row);
    if ([key isEqualToString:DKKeyPlaybackHideVideoAIEntrance] || [key isEqualToString:DKKeyPlaybackHidePauseRecognition]) {
        return DKPrefBool(key) ? DKDisplayModeRemove : DKDisplayModeShow;
    }
    return key ? DKPrefDisplayMode(key) : DKDisplayModeShow;
}

#pragma mark - 整行淡出

// 行不再隐藏时（如锚点换成了其他类型、档位改回），已挂的淡出一并摘掉。
static void DKCleanFadeRowContent(UIView *row, DKDisplayMode mode) {
    BOOL hide = mode == DKDisplayModeHide;
    BOOL faded = objc_getAssociatedObject(row, &kDKCleanRowFadedKey) != nil;
    if (!hide && !faded) return;
    for (UIView *subview in row.subviews) DKAdjustFade(subview, DKCleanFadeFactor(mode), CGSizeZero);
    objc_setAssociatedObject(row, &kDKCleanRowFadedKey, hide ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static NSString *DKCleanSmartComponentForRow(UIView *row, NSString **structuredIDOut) {
    if (structuredIDOut) *structuredIDOut = nil;
    NSString *legacy = DKCleanKeyForRow(row);
    if ([legacy isEqualToString:DKKeyPlaybackSelectedMode]) {
        if (structuredIDOut) *structuredIDOut = @"daily_recommend";
        return @"feed.featured-recommendation";
    }
    if ([legacy isEqualToString:DKKeyPlaybackLocationMode]) {
        if (structuredIDOut) *structuredIDOut = @"poi_poi";
        return @"feed.location";
    }
    NSString *tagBadge = !legacy ? DKCleanSmartBadgeComponentForRow(row) : nil;
    if (tagBadge) {
        if (structuredIDOut) *structuredIDOut = @"AWEPlayInteractionTagsElementV2";
        return tagBadge;
    }
    if ([legacy isEqualToString:DKKeyPlaybackDanmakuMode]) {
        if (structuredIDOut) *structuredIDOut = @"danmaku_element";
        return @"feed.danmaku";
    }
    if ([legacy isEqualToString:DKKeyPlaybackMusicInfoMode]) {
        if (structuredIDOut) *structuredIDOut = @"music_info_element";
        return @"feed.music-info";
    }
    if ([legacy isEqualToString:DKKeyPlaybackRelatedSearchMode]) {
        if (structuredIDOut) *structuredIDOut = @"related_search_anchor";
        return @"feed.related-search";
    }
    if ([legacy isEqualToString:DKKeyPlaybackVideoCollectionMode]) {
        if (structuredIDOut) *structuredIDOut = DKPlaybackCatalogRowIdentifier(row) ?: @"collection_bar";
        return @"feed.collection";
    }
    if ([legacy isEqualToString:DKKeyPlaybackStoreMode]
        || [legacy isEqualToString:DKKeyPlaybackAppDownloadMode]
        || DKPlaybackCatalogRowIsPromotion(row)) {
        if (structuredIDOut) *structuredIDOut = DKPlaybackCatalogRowIdentifier(row) ?: legacy;
        return @"feed.promotion";
    }
    // 打通动态目录识别与 SmartClean 语义类别（含 microapp_anchor 如优酷完整版入口、openplatform_anchor:*、ec_shop 等）。
    NSString *catalogID = DKPlaybackCatalogRowIdentifier(row) ?: (DKCleanIsAnchorRow(row) ? DKCleanAnchorName(row) : nil);
    if (structuredIDOut) *structuredIDOut = catalogID;
    return DKPlaybackCatalogSmartCategoryForIdentifier(catalogID);
}

static void DKCleanApplySmartHidden(UIView *view, BOOL hidden, BOOL collapseLayout, BOOL persistentBadge) {
    BOOL previouslyHidden = objc_getAssociatedObject(view, &kDKCleanSmartHiddenKey) != nil;
    BOOL previouslyCollapsed = objc_getAssociatedObject(view, &kDKCleanSmartCollapsedKey) != nil;
    BOOL shouldCollapse = hidden && collapseLayout;
    if (!hidden && !previouslyHidden && !previouslyCollapsed) return;
    DKSmartCleanHoldPresetLeaf(view, hidden && !shouldCollapse, persistentBadge);
    DKAdjustPresentationAlphaForOwner(view, @"feed.playback-stacks", hidden ? 0.0 : 1.0);
    DKSmartCleanSetPassthroughForOwner(view, @"feed.playback-stacks", hidden);
    DKAdjustSetSmartCollapsed(view, shouldCollapse);
    if (hidden != previouslyHidden) {
        objc_setAssociatedObject(view, &kDKCleanSmartHiddenKey, hidden ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (shouldCollapse != previouslyCollapsed) {
        objc_setAssociatedObject(view, &kDKCleanSmartCollapsedKey, shouldCollapse ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

#pragma mark - 标签元素子视图

static NSString *DKCleanKeyForTagsSubview(UIView *view) {
    id element = DKCleanRowElement(DKCleanRowForView(view));
    __block NSString *found = nil;
    DKCleanEnumerateTagsElementViews(element, ^(UIView *candidate, NSString *key) {
        if (candidate == view) found = key;
    });
    return found;
}

static BOOL DKCleanHostHidden(UIView *view) {
    NSNumber *host = objc_getAssociatedObject(view, &kDKCleanHostHiddenKey);
    return host ? host.boolValue : view.hidden;
}

static BOOL DKCleanRemoveTagSubview(UIView *view, NSString *key) {
    if (!key) return NO;
    if (DKPrefDisplayMode(key) == DKDisplayModeRemove) return YES;
    // In mixed native tag rows this property owns just the recommendation
    // chip. Other children (friend share etc.) retain their native visibility.
    return [key isEqualToString:DKKeyPlaybackOtherUserRecommendMode]
        && DKSmartCleanRuleForView(view, @"feed.recommend-count").visibility == DKSmartCleanVisibilityHide;
}

// 子视图 -setHidden: 汇聚点：记下抖音请求值，返回实际应写入的值。
static BOOL DKCleanSubviewHidden(UIView *view, BOOL hostHidden) {
    NSString *key = DKCleanKeyForTagsSubview(view);
    BOOL remove = DKCleanRemoveTagSubview(view, key);
    objc_setAssociatedObject(view, &kDKCleanHostHiddenKey, @(hostHidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kDKCleanRemovedKey, remove ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return hostHidden || remove;
}

// key 为 nil 表示视图已不属于任何设置项，按显示还原。
static void DKCleanSyncSubview(UIView *view, NSString *key) {
    DKDisplayMode mode = key ? DKPrefDisplayMode(key) : DKDisplayModeShow;
    DKAdjustFade(view, DKCleanFadeFactor(mode), CGSizeZero);

    BOOL removed = objc_getAssociatedObject(view, &kDKCleanRemovedKey) != nil;
    BOOL remove = DKCleanRemoveTagSubview(view, key);
    BOOL hostHidden = DKCleanHostHidden(view);
    if (removed != remove || view.hidden != (hostHidden || remove)) view.hidden = hostHidden;
}

// 子视图显隐变化后，行可能只剩被移除的内容（或重新有了内容）。
static void DKCleanSyncRowOfSubview(UIView *view) {
    DKElementRowSync(DKCleanRowForView(view));
}

static BOOL DKCleanViewShowsContent(UIView *view, NSSet<UIView *> *excluded) {
    if (view.hidden || [excluded containsObject:view]) return NO;
    if (![view isKindOfClass:UIStackView.class]) return YES;
    for (UIView *arranged in ((UIStackView *)view).arrangedSubviews) {
        if (DKCleanViewShowsContent(arranged, excluded)) return YES;
    }
    return NO;
}

// 标签行：至少有一项被本模块移除，且除被移除项外没有可见内容。
static BOOL DKCleanTagsRowRemoved(UIView *row, id element) {
    NSMutableSet<UIView *> *removed = [NSMutableSet set];
    DKCleanEnumerateTagsElementViews(element, ^(UIView *view, NSString *key) {
        if (DKCleanRemoveTagSubview(view, key) && !DKCleanHostHidden(view)) [removed addObject:view];
    });
    if (removed.count == 0) return NO;
    for (UIView *subview in row.subviews) {
        if (DKCleanViewShowsContent(subview, removed)) return NO;
    }
    return YES;
}

#pragma mark - 昵称右侧标签

static void DKCleanApplyAuthorTag(UIView *tagView, NSString *key) {
    DKDisplayMode mode = DKPrefDisplayMode(key);
    DKAdjustFade(tagView, DKCleanFadeFactor(mode), CGSizeZero);

    NSNumber *original = objc_getAssociatedObject(tagView, &kDKCleanTagOriginalKey);
    if (mode == DKDisplayModeRemove) {
        if (!original) {
            objc_setAssociatedObject(tagView, &kDKCleanTagOriginalKey, @(tagView.hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!tagView.hidden) tagView.hidden = YES;
    } else if (original) {
        tagView.hidden = original.boolValue;
        objc_setAssociatedObject(tagView, &kDKCleanTagOriginalKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DKCleanApplyRowAuthorTags(UIView *row, id element) {
    NSHashTable<UIView *> *previous = objc_getAssociatedObject(row, &kDKCleanSmartTagsKey);
    __block NSHashTable<UIView *> *current;
    __block BOOL hasSmartRule = NO, hideTags = NO, hideLeaves = NO;
    DKCleanEnumerateAuthorTags(element, ^(UIView *tagView, NSString *key) {
        BOOL hostAlreadyHidden = tagView.hidden || DKPrefDisplayMode(key) != DKDisplayModeShow;
        DKCleanApplyAuthorTag(tagView, key);
        if (!hasSmartRule) {
            DKSmartCleanRule rule = DKSmartCleanRuleForView(row, @"feed.author-tags");
            hideTags = rule.visibility == DKSmartCleanVisibilityHide;
            hideLeaves = hideTags && !DKSmartCleanInheritsChromeFade(row, rule, @"feed.author-tags");
            hasSmartRule = YES;
        }
        // 混合行只隐藏确认的叶子标签视图，绝不收拢父作者行。
        DKCleanApplySmartHidden(tagView, hideLeaves, NO, NO);
        if (row.window) {
            DKSmartCleanReportOutcome(tagView, DKSmartCleanSceneUnknown, @"feed.author-tags",
                                      @"feed.playback-stacks",
                                      hideTags
                                          ? (hostAlreadyHidden ? DKSmartCleanOutcomeAlreadyHiddenByHostOrIndependent
                                                               : DKSmartCleanOutcomeHiddenBySmart)
                                          : DKSmartCleanOutcomeRestored,
                                      NSStringFromClass(tagView.class), key, @"author_right_tag");
        }
        if (hideLeaves) {
            if (!current) current = [NSHashTable weakObjectsHashTable];
            [current addObject:tagView];
        }
    });
    for (UIView *tag in previous) {
        if ([current containsObject:tag]) continue;
        UIView *owner = DKCleanRowForView(tag);
        if (!owner || owner == row) DKCleanApplySmartHidden(tag, NO, NO, NO);
    }
    if (previous || current) objc_setAssociatedObject(row, &kDKCleanSmartTagsKey, current, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void DKCleanSyncMixedBadges(UIView *row, BOOL inspect) {
    NSHashTable<UIControl *> *old = objc_getAssociatedObject(row, &kDKCleanMixedBadgesKey);
    __block NSHashTable<UIControl *> *current = nil;
    if (inspect) DKCleanEnumerateMixedBadgeControls(row, ^(UIControl *chip, NSString *component) {
        if (DKSmartCleanRuleForView(chip, component).visibility != DKSmartCleanVisibilityHide) return;
        if (!current) current = [NSHashTable weakObjectsHashTable];
        [current addObject:chip];
        DKCleanApplySmartHidden(chip, YES, NO, YES);
    });
    for (UIControl *chip in old) {
        if (![current containsObject:chip]) DKCleanApplySmartHidden(chip, NO, NO, NO);
    }
    if (current || old) objc_setAssociatedObject(row, &kDKCleanMixedBadgesKey, current, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void DKPlaybackCleanRestoreStackKeepingBadges(AWEElementStackView *stack, BOOL keepBadges) {
    for (UIView *row in stack.arrangedSubviews) {
        if (!keepBadges) {
            DKCleanUpdateBadgeTextWatch(row, nil, NO);
            DKCleanSyncMixedBadges(row, NO);
        }
        if (!keepBadges || !objc_getAssociatedObject(row, &kDKCleanPersistentRowKey)) {
            DKCleanApplySmartHidden(row, NO, NO, NO);
            objc_setAssociatedObject(row, &kDKCleanPersistentRowKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        DKCleanEnumerateTagsElementViews(DKCleanRowElement(row), ^(UIView *view, NSString *key) {
            DKCleanSyncSubview(view, key);
        });
        DKElementRowSync(row);
        NSHashTable<UIView *> *tags = objc_getAssociatedObject(row, &kDKCleanSmartTagsKey);
        for (UIView *tag in tags) DKCleanApplySmartHidden(tag, NO, NO, NO);
        if (tags) objc_setAssociatedObject(row, &kDKCleanSmartTagsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

void DKPlaybackCleanRestoreSmartStack(AWEElementStackView *stack) {
    DKPlaybackCleanRestoreStackKeepingBadges(stack, NO);
}

#pragma mark - 暂停时的原生识别入口

@interface AWESearchFeedTagView : UIView
@property (nonatomic, readonly) UILabel *titleLabel;
@end
@interface ACCStickerContainerView : UIView
@end

static __weak UIViewController *gRecognitionPage;
static NSHashTable<UIView *> *gRecognitionTags;
static char kDKPauseTagFrameKey, kDKPauseTagRequestedHiddenKey;
static NSHashTable<UIView *> *gRecognitionControls;
static NSString *const kDKRecognitionOwner = @"playback.pauseRecognition";

// 只处理唱片旁的同款遮罩和标题，复用为听抖音等其他用途时还原。保留宿主的 hidden 和点击处理。
static void DKCleanSyncMusicDecorations(UIView *music) {
    UIView *cover = DKCleanMusicCover(music);
    BOOL block = cover && DKPrefBool(DKKeyPlaybackHidePauseRecognition);
    for (UIView *part in music.subviews) {
        if (part == cover) continue;
        BOOL hide = block && DKCleanIsShootDecoration(part);
        DKAdjustPresentationAlphaForOwner(part, kDKRecognitionOwner, hide ? 0 : 1);
        DKSmartCleanSetPassthroughForOwner(part, kDKRecognitionOwner, hide);
    }
}

// 图集和实况照片的贴纸与播放控件同属一张横滑集合。只查到这张集合或当前作品，不跨外层列表。
static UIView *DKRecognitionCellRoot(UIViewController *page) {
    UIView *root = page.viewIfLoaded;
    for (UIView *v = root; v; v = v.superview) {
        if ([v isKindOfClass:%c(AWEStoryContainerCollectionView)]) return v;
        if ([v isKindOfClass:UITableViewCell.class]) return ((UITableViewCell *)v).contentView;
        if ([v isKindOfClass:UIScrollView.class]) break;
    }
    return root;
}

static BOOL DKRecognitionTitle(NSString *title) {
    return [title isEqualToString:@"搜同款"] || [title isEqualToString:@"拍同款"] || [title isEqualToString:@"识别画面"];
}

// 暂停布局和明确的搜同款贴纸可以早于暂停通知。动态商品名只在当前暂停作品内拦截。
static BOOL DKBlockRecognitionTag(UIView *tag) {
    if (!tag.window || !DKPrefBool(DKKeyPlaybackHidePauseRecognition)) return NO;
    if (objc_getAssociatedObject(tag, &kDKPauseTagFrameKey)) return YES;
    UIViewController *page = gRecognitionPage;
    if (page && [tag isDescendantOfView:DKRecognitionCellRoot(page)]) return YES;
    return DKRecognitionTitle(tag.accessibilityLabel)
        || ([tag respondsToSelector:@selector(titleLabel)] && DKRecognitionTitle(((AWESearchFeedTagView *)tag).titleLabel.text));
}

static void DKSyncRecognitionTag(UIView *tag) {
    NSNumber *requested = objc_getAssociatedObject(tag, &kDKPauseTagRequestedHiddenKey);
    BOOL block = DKBlockRecognitionTag(tag);
    if (block == (requested != nil) && (!block || tag.hidden)) return;
    tag.hidden = requested ? requested.boolValue : tag.hidden;
}

static void DKTrackRecognitionTag(UIView *tag) {
    if (!gRecognitionTags) gRecognitionTags = [NSHashTable weakObjectsHashTable];
    if (tag.window) [gRecognitionTags addObject:tag];
    else [gRecognitionTags removeObject:tag];
    DKSyncRecognitionTag(tag);
}

// 搜索框架按需装入，主队列收到加载通知前，首个贴纸就可能已经加入容器。
%hook ACCStickerContainerView
- (void)didAddSubview:(UIView *)view {
    %orig;
    if (![view isKindOfClass:%c(AWESearchFeedTagView)]) return;
    DKPlaybackInstallPauseTagHooks();
    DKTrackRecognitionTag(view);
}
%end

%group DKPauseSearchTags
%hook AWESearchFeedTagView

- (void)setHidden:(BOOL)hidden {
    BOOL blocked = DKBlockRecognitionTag(self);
    objc_setAssociatedObject(self, &kDKPauseTagRequestedHiddenKey, blocked ? @(hidden) : nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig(blocked || hidden);
}

- (void)didMoveToWindow {
    %orig;
    DKTrackRecognitionTag(self);
}

- (void)layoutSubviews {
    %orig;
    DKSyncRecognitionTag(self);
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (objc_getAssociatedObject(self, &kDKPauseTagRequestedHiddenKey)) return NO;
    return %orig;
}

- (void)updateWithModel:(id)model isReverse:(BOOL)reverse {
    objc_setAssociatedObject(self, &kDKPauseTagFrameKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
    DKSyncRecognitionTag(self);
}

- (void)updatePauseTagFrame {
    objc_setAssociatedObject(self, &kDKPauseTagFrameKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
    DKSyncRecognitionTag(self);
}

%end
%end

// 同一作品可能同时出现多个入口。只接管小型可点击控件，文案和评论不参与匹配。
static void DKCollectRecognitionButtons(UIView *node, UIView *root, NSMutableSet<UIView *> *buttons) {
    if (node.hidden || [node isKindOfClass:%c(AWESearchFeedTagView)]
        || ([node isKindOfClass:UIScrollView.class] && ![node isKindOfClass:%c(AWEStoryContainerCollectionView)])
        || [node isKindOfClass:%c(AWEElementStackView)]) return;
    NSString *title = nil;
    if ([node isKindOfClass:UILabel.class]) title = ((UILabel *)node).text;
    else if ([node isKindOfClass:UIButton.class]) title = ((UIButton *)node).currentTitle;
    if (DKRecognitionTitle(title) ||
        (([node isKindOfClass:UIControl.class] || node.isAccessibilityElement || node.gestureRecognizers.count)
         && DKRecognitionTitle(node.accessibilityLabel))) {
        for (UIView *v = node; v && v != root; v = v.superview) {
            if (CGRectGetHeight(v.bounds) > 80 || CGRectGetWidth(v.bounds) > 240) break;
            if ([v isKindOfClass:UIControl.class] || v.gestureRecognizers.count
                || (v.accessibilityTraits & UIAccessibilityTraitButton)) {
                [buttons addObject:v];
                return;
            }
        }
    }
    for (UIView *child in node.subviews) DKCollectRecognitionButtons(child, root, buttons);
}

static void DKRecognitionApply(NSSet<UIView *> *buttons) {
    for (UIView *old in gRecognitionControls.allObjects) {
        if ([buttons containsObject:old]) continue;
        DKAdjustPresentationAlphaForOwner(old, kDKRecognitionOwner, 1);
        DKSmartCleanSetPassthroughForOwner(old, kDKRecognitionOwner, NO);
        [gRecognitionControls removeObject:old];
    }
    for (UIView *control in buttons) {
        if (!gRecognitionControls) gRecognitionControls = [NSHashTable weakObjectsHashTable];
        [gRecognitionControls addObject:control];
        DKAdjustPresentationAlphaForOwner(control, kDKRecognitionOwner, 0);
        DKSmartCleanSetPassthroughForOwner(control, kDKRecognitionOwner, YES);
    }
}

void DKPlaybackRecognitionDidLayout(UIViewController *page) {
    if (!page || page != gRecognitionPage) return;
    UIView *root = page.viewIfLoaded;
    if (!root.window || !DKPrefBool(DKKeyPlaybackHidePauseRecognition)) {
        DKRecognitionApply(nil);
        return;
    }
    root = DKRecognitionCellRoot(page);
    NSMutableSet<UIView *> *buttons = [NSMutableSet set];
    DKCollectRecognitionButtons(root, root, buttons);
    DKRecognitionApply(buttons);
}

void DKPlaybackRecognitionSetPaused(UIViewController *page, BOOL paused) {
    if (!paused && page != gRecognitionPage) return;
    if (!paused || page != gRecognitionPage) DKRecognitionApply(nil);
    BOOL changed = page != gRecognitionPage || !paused;
    gRecognitionPage = paused ? page : nil;
    if (changed) for (UIView *tag in gRecognitionTags.allObjects) DKSyncRecognitionTag(tag);
    if (paused) DKPlaybackRecognitionDidLayout(page);
}

#pragma mark - 全屏观看

static void DKCleanApplyEntry(UIView *entry) {
    DKDisplayMode mode = DKInstagramVideoFullscreenActive()
        ? DKDisplayModeRemove : DKPrefDisplayMode(DKKeyPlaybackFullscreenMode);
    DKAdjustFade(entry, DKCleanFadeFactor(mode), CGSizeZero);
    BOOL hostHidden = DKCleanHostHidden(entry);
    if (entry.hidden != (hostHidden || mode == DKDisplayModeRemove)) entry.hidden = hostHidden;
}

#pragma mark - 应用

BOOL DKPlaybackCleanRowRemoved(UIView *row) {
    if (objc_getAssociatedObject(row, &kDKCleanSmartCollapsedKey) != nil) return YES;
    id element = DKCleanRowElement(row);
    if (!element) return NO;
    if (DKCleanRowMode(row) == DKDisplayModeRemove) return YES;
    if (DKCleanIsAnchorRow(row) || DKCleanIsBottomRow(row) || DKCleanKeyForRow(row)) return NO;
    return DKCleanIsTagsElement(element) && DKCleanTagsRowRemoved(row, element);
}

static void DKCleanApplyRow(UIView *row, BOOL enabled) {
    id element = DKCleanRowElement(row);
    if ([element isKindOfClass:%c(AWEPlayInteractionMusicAiRefactorElement)]) {
        DKCleanSyncMusicDecorations(DKCleanSingleSongView(row));
    }
    DKCleanUpdateBadgeTextWatch(row, element, enabled);
    NSString *structuredID = nil;
    NSString *component = element && enabled ? DKCleanSmartComponentForRow(row, &structuredID) : nil;
    DKSmartCleanRule rule = component ? DKSmartCleanRuleForView(row, component)
        : (DKSmartCleanRule){DKSmartCleanVisibilityInherit, 1.0, DKSmartCleanRuleSourceNone, NO};
    BOOL hide = (component != nil && rule.visibility == DKSmartCleanVisibilityHide);
    DKDisplayMode rowMode = element ? DKCleanRowMode(row) : DKDisplayModeShow;
    BOOL alreadyHidden = DKElementRowHostHidden(row) || rowMode != DKDisplayModeShow;
    BOOL inheritsFade = DKSmartCleanInheritsChromeFade(row, rule, component);
    BOOL persistent = hide && DKSmartCleanIsPersistentFeedBadge(component);
    if (persistent != (objc_getAssociatedObject(row, &kDKCleanPersistentRowKey) != nil))
        objc_setAssociatedObject(row, &kDKCleanPersistentRowKey, persistent ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKCleanApplySmartHidden(row, hide && !inheritsFade, rule.collapsesLayout, persistent);
    DKCleanSyncMixedBadges(row, enabled && element && !component);
    if (row.window) {
        if (hide) {
            DKSmartCleanReportOutcome(row, DKSmartCleanSceneUnknown, component, @"feed.playback-stacks",
                                      alreadyHidden ? DKSmartCleanOutcomeAlreadyHiddenByHostOrIndependent
                                                    : DKSmartCleanOutcomeHiddenBySmart,
                                      element ? NSStringFromClass([element class]) : NSStringFromClass(row.class),
                                      structuredID, rule.collapsesLayout && !inheritsFade ? @"collapsed" : @"faded");
        } else if (!component && enabled && structuredID.length && (DKCleanIsAnchorRow(row) || DKCleanIsBottomRow(row)) && !alreadyHidden) {
            DKSmartCleanReportOutcome(row, DKSmartCleanSceneUnknown, nil, @"feed.playback-stacks",
                                      DKSmartCleanOutcomeUnadapted,
                                      element ? NSStringFromClass([element class]) : NSStringFromClass(row.class),
                                      structuredID, @"unmapped_catalog_row");
        } else {
            DKSmartCleanReportOutcome(row, DKSmartCleanSceneUnknown, component, @"feed.playback-stacks",
                                      DKSmartCleanOutcomeRestored, nil, nil, nil);
        }
    }
    if (element) {
        DKCleanFadeRowContent(row, rowMode);
        DKPlaybackCatalogRecordRow(row);
        DKCleanEnumerateTagsElementViews(element, ^(UIView *view, NSString *key) { DKCleanSyncSubview(view, key); });
    }
    DKCleanApplyRowAuthorTags(row, element);
    DKElementRowSync(row);
}

static void DKCleanTrackStack(AWEElementStackView *stack) {
    if (!gDKCleanStacks) gDKCleanStacks = [NSHashTable weakObjectsHashTable];
    [gDKCleanStacks addObject:stack];
}

void DKPlaybackCleanApplyStack(AWEElementStackView *stack) {
    if (!stack) return;
    if (!DKPlayInteractionControllerForView(stack)) {
        DKPlaybackCleanRestoreSmartStack(stack);
        return;
    }
    DKCleanTrackStack(stack);

    BOOL enabled = DKSmartCleanEnabled();
    for (UIView *row in stack.arrangedSubviews) DKCleanApplyRow(row, enabled);
}

void DKPlaybackCleanRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKPlaybackCleanRefresh(); });
        return;
    }
    for (UIView *tag in gRecognitionTags.allObjects) DKSyncRecognitionTag(tag);
    DKPlaybackRecognitionDidLayout(gRecognitionPage);
    for (UIView *entry in gDKCleanEntries.allObjects) DKCleanApplyEntry(entry);
    for (AWEElementStackView *stack in gDKCleanStacks.allObjects) {
        [stack setNeedsLayout];
        [stack layoutIfNeeded];
    }
}

#pragma mark - 诊断

static NSString *const kDKCleanKeyPrefix = @"DYKillerPlayback";

// 诊断里用键的短名：去掉公共前缀与 Mode 后缀，如 DYKillerPlaybackDanmakuMode → Danmaku。
static NSString *DKCleanShortName(NSString *key) {
    NSString *name = [key hasPrefix:kDKCleanKeyPrefix] ? [key substringFromIndex:kDKCleanKeyPrefix.length] : key;
    return [name hasSuffix:@"Mode"] ? [name substringToIndex:name.length - 4] : name;
}

static NSString *DKCleanModeText(DKDisplayMode mode) {
    switch (mode) {
        case DKDisplayModeHide: return @"隐藏";
        case DKDisplayModeRemove: return @"移除";
        default: return @"显示";
    }
}

NSString *DKPlaybackCleanStatus(void) {
    NSMutableString *out = [NSMutableString string];
    NSMutableArray<NSString *> *changed = [NSMutableArray array];
    NSArray<NSString *> *keys = [NSUserDefaults.standardUserDefaults.dictionaryRepresentation.allKeys
        sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *key in keys) {
        if (![key hasPrefix:kDKCleanKeyPrefix] || ![key hasSuffix:@"Mode"]) continue;
        DKDisplayMode mode = DKPrefDisplayMode(key);
        if (mode != DKDisplayModeShow) [changed addObject:[NSString stringWithFormat:@"%@=%@", DKCleanShortName(key), DKCleanModeText(mode)]];
    }
    [out appendString:DKPlaybackCatalogStatus()];
    [out appendFormat:@"同款及暂停识图拦截=%d 暂停页=%d 搜索贴纸=%lu 拦截按钮=%lu\n",
        DKPrefBool(DKKeyPlaybackHidePauseRecognition), gRecognitionPage != nil,
        (unsigned long)gRecognitionTags.count, (unsigned long)gRecognitionControls.count];
    [out appendFormat:@"非默认存值：%@\n", changed.count ? [changed componentsJoinedByString:@" "] : @"无"];

    for (UIView *entry in gDKCleanEntries.allObjects) {
        [out appendFormat:@"全屏观看入口 frame=%@ hidden=%d 淡出=%.2f\n",
            NSStringFromCGRect(entry.frame), entry.isHidden, DKAdjustFadeFactor(entry)];
    }
    [out appendFormat:@"已见元素栈=%lu\n", (unsigned long)gDKCleanStacks.allObjects.count];
    for (AWEElementStackView *stack in gDKCleanStacks.allObjects) {
        if (!stack.window) continue;
        [out appendFormat:@"  栈 frame=%@ a11y=%@\n", NSStringFromCGRect(stack.frame), stack.accessibilityLabel ?: @""];
        for (UIView *row in stack.arrangedSubviews) {
            id element = DKCleanRowElement(row);
            NSString *key = DKCleanKeyForRow(row);
            NSString *owner = key ? DKCleanShortName(key) : (DKCleanIsAnchorRow(row)
                ? [NSString stringWithFormat:@"未登记锚点 %@", DKCleanAnchorName(row) ?: @"?"]
                : DKCleanIsBottomRow(row) ? @"未登记底部栏目" : nil);
            [out appendFormat:@"    %@ → %@ hidden=%d 移除=%d 高=%.1f\n",
                element ? NSStringFromClass([element class]) : NSStringFromClass(row.class),
                owner ? [NSString stringWithFormat:@"%@(%@)", owner, DKCleanModeText(DKCleanRowMode(row))] : @"-",
                row.isHidden, DKElementRowShouldRemove(row), CGRectGetHeight(row.bounds)];
            if (DKCleanIsBottomRow(row)) [out appendString:DKRelatedBarBackgroundRowStatus(row)];
            DKCleanEnumerateTagsElementViews(element, ^(UIView *view, NSString *subKey) {
                [out appendFormat:@"      子视图 %@ → %@(%@) hidden=%d 淡出=%.2f\n", NSStringFromClass(view.class),
                    DKCleanShortName(subKey), DKCleanModeText(DKPrefDisplayMode(subKey)), view.isHidden, DKAdjustFadeFactor(view)];
            });
            DKCleanEnumerateAuthorTags(element, ^(UIView *tagView, NSString *tagKey) {
                [out appendFormat:@"      标签 %@ → %@(%@) hidden=%d 淡出=%.2f\n", NSStringFromClass(tagView.class),
                    DKCleanShortName(tagKey), DKCleanModeText(DKPrefDisplayMode(tagKey)), tagView.isHidden, DKAdjustFadeFactor(tagView)];
            });
        }
    }
    return out;
}

#pragma mark - Hook

// 原地换标题或先挂装饰、后挂封面时，父栈可能不会再次布局。
static void DKCleanMusicDidChange(UIView *music) {
    UIView *row = DKCleanRowForView(music);
    if (!row) return;
    DKCleanSyncMusicDecorations(music);
    BOOL wasHidden = row.hidden;
    DKElementRowSync(row);
    if (wasHidden != row.hidden) [row.superview setNeedsLayout];
}

%hook AWEPlayInteractionSingleSongMusicStyleView
- (void)didAddSubview:(UIView *)part {
    %orig;
    if (DKPrefBool(DKKeyPlaybackHidePauseRecognition)) DKCleanMusicDidChange(self);
}
- (void)updatePlayInteractionTitle:(id)title {
    %orig;
    DKCleanMusicDidChange(self);
}
- (void)updatePlayInteractionDecorationHidden:(BOOL)hidden {
    %orig;
    DKCleanMusicDidChange(self);
}
%end

%hook AFDRecommendToFriendEntranceLabel

- (void)setHidden:(BOOL)hidden {
    %orig(DKCleanSubviewHidden(self, hidden));
    DKCleanSyncRowOfSubview(self);
}

%end

%hook AWEPlayInteractionGeneralTagView

- (void)setHidden:(BOOL)hidden {
    %orig(DKCleanSubviewHidden(self, hidden));
    DKCleanSyncRowOfSubview(self);
}

%end

// 关系标签换内容时只改子视图，自身 hidden 不一定重写；布局后按当前内容重判是否为好友推荐。
%hook AWEFeedRelationView

- (void)setHidden:(BOOL)hidden {
    %orig(DKCleanSubviewHidden(self, hidden));
    DKCleanSyncRowOfSubview(self);
}

- (void)layoutSubviews {
    %orig;
    NSString *key = DKCleanKeyForTagsSubview(self);
    BOOL managed = objc_getAssociatedObject(self, &kDKCleanRemovedKey) != nil || DKAdjustFadeFactor(self) < 1.0;
    if (!key && !managed) return;
    DKCleanSyncSubview(self, key);
    DKCleanSyncRowOfSubview(self);
}

%end

%hook AWEVideoTagsPriorityManager

- (void)updateWithData:(id)data context:(id)context {
    %orig;
    DKCleanEnumerateManagerTags(self, ^(UIView *tagView, NSString *key) {
        DKCleanApplyAuthorTag(tagView, key);
        if (DKSmartCleanEnabled()) [DKCleanRowForView(tagView).superview setNeedsLayout];
    });
}

%end

%hook AWELandscapeFeedEntryView

- (void)setHidden:(BOOL)hidden {
    objc_setAssociatedObject(self, &kDKCleanHostHiddenKey, @(hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig(hidden || DKPrefDisplayMode(DKKeyPlaybackFullscreenMode) == DKDisplayModeRemove
          || DKInstagramVideoFullscreenActive());
}

- (void)didMoveToWindow {
    %orig;
    if (!self.window) return;
    if (!gDKCleanEntries) gDKCleanEntries = [NSHashTable weakObjectsHashTable];
    [gDKCleanEntries addObject:self];
    DKCleanApplyEntry(self);
}

%end

%hook AWEPlayInteractionLandscapeFeedController

- (BOOL)enableShowEntryView {
    if (DKPrefDisplayMode(DKKeyPlaybackFullscreenMode) == DKDisplayModeRemove
        || DKInstagramVideoFullscreenActive()) return NO;
    return %orig;
}

%end

// Reused tags and anchors can finish binding after their stack was laid out.
%group DKCleanRowBinding
%hook AWEBaseElementView
- (void)setElement:(id)element {
    id previous = DKCleanRowElement(self);
    %orig;
    if (previous != element && self.window && [self.superview isKindOfClass:%c(AWEElementStackView)]) {
        DKPlaybackCleanRowDidBind(self);
        [self.superview setNeedsLayout];
    }
}

%end
%end

void DKPlaybackCleanRowDidBind(UIView *row) {
    if (!row.window) {
        DKCleanUpdateBadgeTextWatch(row, nil, NO);
        return;
    }
    if (![row.superview isKindOfClass:%c(AWEElementStackView)]
        || !DKPlayInteractionControllerForView(row)) return;
    DKCleanTrackStack((AWEElementStackView *)row.superview);
    DKSmartCleanPerformLayoutPass(row, ^{ DKCleanApplyRow(row, DKSmartCleanEnabled()); });
}

void DKPlaybackCleanRowDidLayout(UIView *row) {
    if (!row.window) return;
    BOOL enabled = DKSmartCleanEnabled();
    BOOL applied = objc_getAssociatedObject(row, &kDKCleanSmartHiddenKey) != nil
        || objc_getAssociatedObject(row, &kDKCleanMixedBadgesKey) != nil
        || objc_getAssociatedObject(row, &kDKCleanSmartTagsKey) != nil;
    if (!enabled && !applied && !(DKPrefBool(DKKeyPlaybackHidePauseRecognition) && DKCleanIsAnchorRow(row))) return;
    id element = DKCleanRowElement(row);
    if (applied || [element isKindOfClass:%c(AWEPlayInteractionTagsElementV2)] || DKCleanIsTagsElement(element)
        || DKCleanIsAnchorRow(row)) {
        if (DKPlayInteractionControllerForView(row)) {
            DKCleanTrackStack((AWEElementStackView *)row.superview);
            DKSmartCleanPerformLayoutPass(row, ^{ DKCleanApplyRow(row, enabled); });
        }
    }
}

// AWESearchFramework 按需加载，和搜索页共用框架装载通知。
void DKPlaybackInstallPauseTagHooks(void) {
    static BOOL installed;
    Class tag = NSClassFromString(@"AWESearchFeedTagView");
    if (installed || !class_getInstanceMethod(tag, @selector(updatePauseTagFrame))
        || !class_getInstanceMethod(tag, @selector(updateWithModel:isReverse:))) return;
    %init(DKPauseSearchTags);
    installed = YES;
}

%ctor {
    if (class_getInstanceMethod(%c(AWEBaseElementView), @selector(setElement:))) { %init(DKCleanRowBinding); }
    %init;
    DKSmartCleanRegisterRefresh(@"feed.playback-stacks", ^{ DKPlaybackCleanRefresh(); });
}
