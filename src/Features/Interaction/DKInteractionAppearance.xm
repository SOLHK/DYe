#import "DKInstagramRuntimeBridge.h"
#import "DKElementRowHiding.h"
#import "DKMediaSaveRuntime.h"
#import <objc/runtime.h>
//
//  DKInteractionAppearance.xm
//  DYKiller
//
//  视频右侧互动按钮、头像和听音乐组件的外观定制。
//

#import "DKInteractionAppearance.h"
#import "DKInstagramStyle.h"
#import "DKInteractionIconRules.h"
#import "DKInteractionIcons.h"
#import "DouyinHeaders.h"
#import "DKAdjustRange.h"
#import "DKKeys.h"
#import "DKProgressOffset.h"
#import "DKProgressTime.h"
#import "DKSmartClean.h"
#import "DKSmartCleanChrome.h"
#import "DKSmartCleanPolicy.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import <math.h>

static NSHashTable<AWEElementStackView *> *gDKInteractionStacks;
static NSHashTable<UIView *> *gDKInteractionSmartHiddenViews;

#pragma mark - 取值

static id DKInteractionValue(id object, NSString *key) {
    if (!object || key.length == 0) return nil;
    @try {
        return [object valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static NSInteger DKInteractionStoredInteger(NSString *key, NSInteger defaultValue) {
    id raw = [NSUserDefaults.standardUserDefaults objectForKey:key];
    return raw ? [raw integerValue] : defaultValue;
}

static CGFloat DKInteractionAlpha(NSString *key) {
    return DKPrefFraction(key, 100);
}

static CGFloat DKInteractionScale(NSString *key) {
    return DKAdjustValue(key) / 100.0;
}

// 设置的上移量；视频时长显示在进度条上方时至少为它要的让位高度。view 为右侧栈或进度条容器。
CGFloat DKInteractionAppearanceOffset(UIView *view) {
    return DKAdjustValue(DKKeyInteractionOffset) + DKProgressTimeLift(view);
}

static BOOL DKInteractionGeometryActive(UIView *view) {
    return DKInteractionAppearanceOffset(view) != 0 || DKAdjustDockTranslation(view) != 0
        || DKInteractionScale(DKKeyInteractionScale) != 1.0
        || DKInteractionScale(DKKeyAvatarScale) != 1.0
        || DKInteractionScale(DKKeyMusicScale) != 1.0;
}

#pragma mark - 视图识别

static BOOL DKInteractionIsClass(UIView *view, NSString *className) {
    Class cls = NSClassFromString(className);
    return cls && [view isKindOfClass:cls];
}

static BOOL DKInteractionContainsClass(UIView *view, NSString *className) {
    if (!view) return NO;
    if (DKInteractionIsClass(view, className)) return YES;
    for (UIView *subview in view.subviews) {
        if (DKInteractionContainsClass(subview, className)) return YES;
    }
    return NO;
}

static NSUInteger DKInteractionCountClass(UIView *view, NSString *className) {
    if (!view) return 0;
    NSUInteger count = DKInteractionIsClass(view, className) ? 1 : 0;
    for (UIView *subview in view.subviews) count += DKInteractionCountClass(subview, className);
    return count;
}

static void DKInteractionCollectViews(UIView *root, NSString *className, NSMutableArray<UIView *> *result) {
    if (!root) return;
    if (DKInteractionIsClass(root, className)) [result addObject:root];
    for (UIView *subview in root.subviews) DKInteractionCollectViews(subview, className, result);
}

static BOOL DKInteractionIsRightStack(AWEElementStackView *stack) {
    AWEPlayInteractionViewController *page = (id)DKPlayInteractionControllerForView(stack);
    if (!stack || !page) return NO;
    if ([page respondsToSelector:@selector(rightContainerView)] && page.rightContainerView == stack) return YES;
    if (([page respondsToSelector:@selector(leftContainerView)] && page.leftContainerView == stack)
        || ([page respondsToSelector:@selector(bottomContainerView)] && page.bottomContainerView == stack)) return NO;
    if ([stack.accessibilityLabel isEqualToString:@"right"]) return YES;
    if (DKInteractionContainsClass(stack, @"AWEPlayInteractionUserProfileContainerView")) return YES;
    if (DKInteractionContainsClass(stack, @"AWEPlayInteractionListenFeedView")) return YES;

    NSUInteger buttons = DKInteractionCountClass(stack, @"AWEFeedVideoButton");
    BOOL hasLeftAnchor = DKInteractionContainsClass(stack, @"AWEFeedAnchorContainerView");
    return buttons >= 2 && !hasLeftAnchor;
}

static BOOL DKInteractionContainsVisibleClass(UIView *view, NSString *className) {
    if (!view || view.hidden || view.alpha <= 0.01) return NO;
    if (DKInteractionIsClass(view, className)) return YES;
    for (UIView *subview in view.subviews) {
        if (DKInteractionContainsVisibleClass(subview, className)) return YES;
    }
    return NO;
}

BOOL DKInteractionRowHasVisibleAction(UIView *row) {
    return DKInteractionContainsVisibleClass(row, @"AWEFeedVideoButton");
}

// 听音乐组件：AWEMusicCoverButton 的父视图，覆盖听抖音、拍同款、音乐详情唱片、玩同款等样式。
// 容器内若同时展示「取消静音」按钮，跳过该容器以免误伤取消静音入口。
static char kDKListenBinding, kDKRailPlate;

// The native listen view also owns an AWEMusicCoverButton. A cover alone
// (record, template or shoot-same) does not establish listen eligibility.
static BOOL DKInteractionTextIsListenDouyin(NSString *text) {
    return [text isKindOfClass:NSString.class] && [text containsString:@"听抖音"];
}

static BOOL DKInteractionClassNameIsListenFeed(UIView *view) {
    if (!view) return NO;
    NSString *clsName = NSStringFromClass(view.class);
    return [clsName isEqualToString:@"AWEPlayInteractionListenFeedView"]
        || [clsName containsString:@"ListenFeed"]
        || [clsName containsString:@"ListenDouyin"];
}

static BOOL DKInteractionSubtreeHasListenFeedClass(UIView *view, NSUInteger depth) {
    if (!view || depth > 5) return NO;
    if (DKInteractionClassNameIsListenFeed(view)) return YES;
    for (UIView *sub in view.subviews) {
        if (DKInteractionSubtreeHasListenFeedClass(sub, depth + 1)) return YES;
    }
    return NO;
}

static BOOL DKInteractionContainsListenLabel(UIView *view, NSUInteger depth) {
    if (!view || depth > 7) return NO;
    if (depth > 0 && (view.hidden || view.alpha < .01)) return NO;
    if (DKInteractionClassNameIsListenFeed(view)) return YES;
    if (DKInteractionTextIsListenDouyin(view.accessibilityLabel)) return YES;
    if ([view isKindOfClass:UILabel.class]) {
        UILabel *lbl = (UILabel *)view;
        if (DKInteractionTextIsListenDouyin(lbl.text)
            || DKInteractionTextIsListenDouyin(lbl.attributedText.string)) {
            return YES;
        }
    } else if ([view isKindOfClass:UIButton.class]) {
        UIButton *btn = (UIButton *)view;
        if (DKInteractionTextIsListenDouyin(btn.currentTitle)
            || DKInteractionTextIsListenDouyin(btn.titleLabel.text)) {
            return YES;
        }
    } else {
        if ([view respondsToSelector:@selector(text)]) {
            id rawText = [(id)view text];
            if (DKInteractionTextIsListenDouyin(rawText)) return YES;
        }
        if ([view respondsToSelector:@selector(attributedText)]) {
            id attr = [(id)view attributedText];
            if ([attr isKindOfClass:NSAttributedString.class]
                && DKInteractionTextIsListenDouyin(((NSAttributedString *)attr).string)) {
                return YES;
            }
        }
    }
    if ([view isKindOfClass:UIVisualEffectView.class]) {
        UIView *content = ((UIVisualEffectView *)view).contentView;
        if (content && DKInteractionContainsListenLabel(content, depth + 1)) return YES;
    }
    for (UIView *child in view.subviews) {
        if (DKInteractionContainsListenLabel(child, depth + 1)) return YES;
    }
    return NO;
}

static BOOL DKListenSurface(UIView *view) {
    if (!view) return NO;
    if (DKInteractionClassNameIsListenFeed(view)) return YES;
    if (DKInteractionContainsVisibleClass(view, @"AFDCancelMuteAwemeView")) return NO;
    if (DKInteractionIsClass(view, @"AWEPlayInteractionSingleSongMusicStyleView")) {
        id listenTitle = DKInteractionValue(view, @"listenTitleLabel");
        if ([listenTitle isKindOfClass:UILabel.class] && !((UILabel *)listenTitle).hidden
            && DKInteractionTextIsListenDouyin(((UILabel *)listenTitle).text)) {
            return YES;
        }
        id playLabel = DKInteractionValue(view, @"playInteractionLabel");
        if ([playLabel isKindOfClass:UILabel.class] && !((UILabel *)playLabel).hidden
            && DKInteractionTextIsListenDouyin(((UILabel *)playLabel).text)) {
            return YES;
        }
        return DKInteractionContainsListenLabel(view, 0);
    }
    if (DKInteractionIsClass(view, @"AWEPlayInteractionMusicView")
        || DKInteractionContainsClass(view, @"AWEMusicCoverButton")) {
        return DKInteractionContainsListenLabel(view, 0);
    }
    return NO;
}

static BOOL gDKListenSyncInProgress = NO;

static void DKListenSyncParentElementRow(UIView *view) {
    if (gDKListenSyncInProgress) return;
    UIView *row = view.superview;
    while (row && ![row isKindOfClass:%c(AWEBaseElementView)]) row = row.superview;
    if (!row) return;
    gDKListenSyncInProgress = YES;
    BOOL wasHidden = row.isHidden;
    DKElementRowSync(row);
    UIView *stack = row.superview;
    if (row.isHidden != wasHidden && [stack isKindOfClass:%c(AWEElementStackView)]) {
        [stack setNeedsLayout];
        DKProgressOffsetRowDidLayout(stack);
    }
    gDKListenSyncInProgress = NO;
}

UIView *DKActiveListenEntry(UIViewController *page) {
    AWEPlayInteractionViewController *vc = (id)page;
    if (![vc respondsToSelector:@selector(rightContainerView)] || !vc.viewIfLoaded.window) return nil;
    id model = DKInsEffectiveModelForInteraction(page);
    if (!model) return nil;
    NSMutableArray *covers = [NSMutableArray array];
    DKInteractionCollectViews(vc.rightContainerView, @"AWEMusicCoverButton", covers);
    for (UIControl *cover in covers) {
        UIView *entry = cover.superview;
        if (!DKListenSurface(entry) || entry.hidden || cover.hidden || !cover.enabled || !cover.window) continue;
        NSHashTable *bound = objc_getAssociatedObject(entry, &kDKListenBinding);
        if (bound && ![bound containsObject:model]) continue;
        if ((cover.allControlEvents & UIControlEventTouchUpInside) && cover.allTargets.count) return cover;
        for (UIGestureRecognizer *tap in entry.gestureRecognizers)
            if ([tap isKindOfClass:UITapGestureRecognizer.class] && tap.enabled) return entry;
    }
    return nil;
}

%group DKListenBinding
%hook AWEPlayInteractionListenFeedView
- (void)updateLayoutWithModel:(id)model context:(id)context {
    %orig;
    NSHashTable *bound = [NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory | NSPointerFunctionsObjectPointerPersonality];
    if (model) [bound addObject:model];
    objc_setAssociatedObject(self, &kDKListenBinding, bound, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKListenSyncParentElementRow(self);
}
%end
%end

%group DKListenViewLifecycle
%hook AWEPlayInteractionListenFeedView
- (void)didMoveToWindow {
    %orig;
    if (self.window && DKPrefBool(DKKeyRightListenButton)) DKListenSyncParentElementRow(self);
}
- (void)layoutSubviews {
    %orig;
    if (self.window && DKPrefBool(DKKeyRightListenButton)) DKListenSyncParentElementRow(self);
}
%end
%end

%group DKSingleSongListenLifecycle
%hook AWEPlayInteractionSingleSongMusicStyleView
- (void)didMoveToWindow {
    %orig;
    if (self.window && DKPrefBool(DKKeyRightListenButton)) DKListenSyncParentElementRow(self);
}
- (void)layoutSubviews {
    %orig;
    if (self.window && DKPrefBool(DKKeyRightListenButton)) DKListenSyncParentElementRow(self);
}
%end
%end

%group DKSingleSongListenBinding
%hook AWEPlayInteractionSingleSongMusicStyleView
- (void)updatePlayInteractionTitle:(id)title {
    %orig;
    if (DKPrefBool(DKKeyRightListenButton)) DKListenSyncParentElementRow(self);
}
%end
%end

%group DKMusicListenLifecycle
%hook AWEPlayInteractionMusicView
- (void)didMoveToWindow {
    %orig;
    if (self.window && DKPrefBool(DKKeyRightListenButton)) DKListenSyncParentElementRow(self);
}
- (void)layoutSubviews {
    %orig;
    if (self.window && DKPrefBool(DKKeyRightListenButton)) DKListenSyncParentElementRow(self);
}
%end
%end

static void DKInteractionCollectMusic(UIView *stack, NSMutableArray<UIView *> *result) {
    NSMutableArray<UIView *> *covers = [NSMutableArray array];
    DKInteractionCollectViews(stack, @"AWEMusicCoverButton", covers);
    for (UIView *cover in covers) {
        UIView *music = cover.superview;
        if (!music || music == stack || [result containsObject:music]) continue;
        if (DKInteractionContainsVisibleClass(music, @"AFDCancelMuteAwemeView")) continue;
        [result addObject:music];
    }
}

// 冷启动静音播放时，音乐组件位置显示「取消静音」按钮；它跟随听音乐的缩放与透明度，不受显示方式影响。
static void DKInteractionCollectMute(UIView *stack, NSMutableArray<UIView *> *result) {
    DKInteractionCollectViews(stack, @"AFDCancelMuteAwemeView", result);
}

// 仍可点击（显示或隐藏）的目标：互动按钮、头像容器（头像本体与关注加号、私信小圆标）、音乐组件。
static void DKInteractionCollectClickTargets(UIView *stack, NSMutableArray<UIView *> *result) {
    if (DKPrefDisplayMode(DKKeyInteractionDisplay) != DKDisplayModeRemove) {
        DKInteractionCollectViews(stack, @"AWEFeedVideoButton", result);
        DKInteractionCollectViews(stack, @"DKInsRepostRowView", result);
        DKInteractionCollectViews(stack, @"DKInsMoreRowView", result);
    }
    if (DKPrefDisplayMode(DKKeyAvatarDisplay) != DKDisplayModeRemove && !DKInstagramCleansRightAvatarMusic()) {
        DKInteractionCollectViews(stack, @"AWEPlayInteractionUserProfileContainerView", result);
    }
    if (DKPrefDisplayMode(DKKeyMusicDisplay) != DKDisplayModeRemove) {
        DKInteractionCollectMusic(stack, result);
    }
}

#pragma mark - 目标应用

static void DKInteractionApplySmartHidden(UIView *view, BOOL hidden, BOOL inheritFade) {
    BOOL previous = [gDKInteractionSmartHiddenViews containsObject:view];
    if (!hidden && !previous) return;
    if (!hidden) DKSmartCleanHoldPresetLeaf(view, NO, NO);
    DKAdjustPresentationAlphaForOwner(view, @"feed.interaction", hidden && !inheritFade ? 0.0 : 1.0);
    DKSmartCleanSetPassthroughForOwner(view, @"feed.interaction", hidden);
    if (hidden && !previous) {
        if (!gDKInteractionSmartHiddenViews) gDKInteractionSmartHiddenViews = [NSHashTable weakObjectsHashTable];
        [gDKInteractionSmartHiddenViews addObject:view];
    } else if (!hidden) {
        [gDKInteractionSmartHiddenViews removeObject:view];
    }
}

static NSString *DKInteractionSmartComponent(AWEFeedVideoButton *button) {
    switch (DKInteractionIconSlotForName(button.imageNameString)) {
        case DKInteractionIconLikeBefore:
        case DKInteractionIconLikeAfter: return @"feed.like";
        case DKInteractionIconFavoriteBefore:
        case DKInteractionIconFavoriteAfter: return @"feed.favorite";
        case DKInteractionIconComment: return @"feed.comment";
        case DKInteractionIconShare: return @"feed.share";
        default: return nil;
    }
}

void DKInteractionAppearanceApplySmartButton(AWEFeedVideoButton *button) {
    if (!button) return;
    NSString *component = nil;
    if (button.window && DKSmartCleanEnabled()) {
        AWEPlayInteractionViewController *page = (id)DKPlayInteractionControllerForView(button);
        UIView *stack = [page respondsToSelector:@selector(rightContainerView)] ? page.rightContainerView : nil;
        if (stack && [button isDescendantOfView:stack] && [button respondsToSelector:@selector(imageNameString)]) {
            component = DKInteractionSmartComponent(button);
        }
    }
    DKSmartCleanRule rule = component ? DKSmartCleanRuleForView(button, component)
        : (DKSmartCleanRule){DKSmartCleanVisibilityInherit, 1.0, DKSmartCleanRuleSourceNone, NO};
    BOOL smartHide = (rule.visibility == DKSmartCleanVisibilityHide);
    // 在整个按钮上应用。原有图标替换、Lottie、标签透明度均继续由各自所有者处理。
    DKInteractionApplySmartHidden(button, smartHide, DKSmartCleanInheritsChromeFade(button, rule, component));

    if (component && button.window) {
        BOOL alreadyHidden = button.isHidden || DKPrefDisplayMode(DKKeyInteractionDisplay) != DKDisplayModeShow;
        DKSmartCleanOutcomeKind outcome = DKSmartCleanOutcomeRestored;
        if (smartHide) {
            outcome = alreadyHidden ? DKSmartCleanOutcomeAlreadyHiddenByHostOrIndependent
                                    : DKSmartCleanOutcomeHiddenBySmart;
        } else if (DKSmartCleanCurrentMode() == DKSmartCleanModeImmersive
                   && DKSmartCleanComponentIsImmersiveCore(DKSmartCleanCurrentScene(), component)
                   && !DKSmartCleanIsImmersiveCoreActiveForView(button)) {
            outcome = DKSmartCleanOutcomeDeferredByGuard;
        }
        DKSmartCleanReportOutcome(button, DKSmartCleanSceneUnknown, component, @"feed.interaction",
                                  outcome, NSStringFromClass(button.class), component, @"");
    }
}

static UIImageView *DKInteractionButtonImage(AWEFeedVideoButton *button) {
    id image = DKInteractionValue(button, @"buttonImageView");
    if ([image isKindOfClass:UIImageView.class]) return image;
    image = DKInteractionValue(button, @"aweImageView");
    if ([image isKindOfClass:UIImageView.class]) return image;
    NSMutableArray<UIView *> *images = [NSMutableArray array];
    DKInteractionCollectViews(button, @"UIImageView", images);
    return (UIImageView *)images.firstObject;
}

static UILabel *DKInteractionButtonLabel(AWEFeedVideoButton *button) {
    id label = DKInteractionValue(button, @"label");
    if ([label isKindOfClass:UILabel.class]) return label;
    label = DKInteractionValue(button, @"buttonLabel");
    if ([label isKindOfClass:UILabel.class]) return label;
    for (UIView *subview in button.subviews) {
        if ([subview isKindOfClass:UILabel.class] && !subview.hidden) return (UILabel *)subview;
    }
    return nil;
}

static UIView *DKInteractionButtonIconHost(AWEFeedVideoButton *button) {
    Class containerCls = NSClassFromString(@"AWEFeedVideoButtonContainerView");
    if (containerCls) {
        for (UIView *subview in button.subviews) {
            if ([subview isKindOfClass:containerCls] && !subview.hidden && !CGRectIsEmpty(subview.bounds)) {
                return subview;
            }
        }
    }
    return DKInteractionButtonImage(button);
}

static BOOL DKInteractionSeparateGlassActive(void) {
    return DKPrefBool(DKKeyRightRailGlass)
        && DKPrefBool(DKKeyRightRailSeparateGlass)
        && DKPrefDisplayMode(DKKeyInteractionDisplay) == DKDisplayModeShow
        && (DKInteractionAlpha(DKKeyInteractionIconAlpha) > .01 || DKInteractionAlpha(DKKeyInteractionLabelAlpha) > .01);
}

static void DKInteractionApplyButton(AWEFeedVideoButton *button) {
    if (!button) return;
    DKDisplayMode display = DKPrefDisplayMode(DKKeyInteractionDisplay);
    CGFloat visibleFactor = display == DKDisplayModeShow ? DKInteractionAlpha(DKKeyInteractionIconAlpha) : 0.0;
    CGFloat labelFactor = display == DKDisplayModeShow ? DKInteractionAlpha(DKKeyInteractionLabelAlpha) : 0.0;
    UIImageView *img = DKInteractionButtonImage(button);
    UILabel *lbl = DKInteractionButtonLabel(button);
    DKAdjustAlpha(img, visibleFactor);
    DKAdjustAlpha(lbl, labelFactor);
    BOOL separate = DKInteractionSeparateGlassActive();
    UIView *iconHost = DKInteractionButtonIconHost(button);
    if (iconHost) {
        DKAdjustTransform(iconHost, separate ? CGAffineTransformMakeTranslation(0.0, -2.0) : CGAffineTransformIdentity);
    }
    if (lbl) {
        DKAdjustTransform(lbl, separate ? CGAffineTransformMakeTranslation(0.0, 4.0) : CGAffineTransformIdentity);
    }
    DKInteractionAppearanceApplySmartButton(button);
}

static void DKInteractionApplyAvatar(AWEPlayInteractionUserProfileContainerView *avatar, CGSize outset) {
    if (!avatar) return;
    DKDisplayMode display = DKPrefDisplayMode(DKKeyAvatarDisplay);
    CGFloat factor = display == DKDisplayModeShow ? DKInteractionAlpha(DKKeyAvatarAlpha) : 0.0;
    DKAdjustFade(avatar, factor, outset);
}

static void DKInteractionApplyMusic(UIView *music, CGSize outset) {
    if (!music) return;
    DKDisplayMode display = DKPrefDisplayMode(DKKeyMusicDisplay);
    CGFloat factor = display == DKDisplayModeShow ? DKInteractionAlpha(DKKeyMusicAlpha) : 0.0;
    DKAdjustFade(music, factor, outset);
    DKSmartCleanRule rule = DKSmartCleanRuleForView(music, @"feed.music");
    BOOL smartHide = rule.visibility == DKSmartCleanVisibilityHide;
    BOOL inheritFade = DKSmartCleanInheritsChromeFade(music, rule, @"feed.music");
    DKSmartCleanHoldPresetLeaf(music, smartHide && !inheritFade, NO);
    DKInteractionApplySmartHidden(music, smartHide, inheritFade);
    if (music.window && DKSmartCleanEnabled()) {
        BOOL alreadyHidden = music.isHidden || display != DKDisplayModeShow;
        DKSmartCleanOutcomeKind outcome = smartHide
            ? (alreadyHidden ? DKSmartCleanOutcomeAlreadyHiddenByHostOrIndependent
                             : DKSmartCleanOutcomeHiddenBySmart)
            : DKSmartCleanOutcomeRestored;
        DKSmartCleanReportOutcome(music, DKSmartCleanSceneUnknown, @"feed.music", @"feed.interaction",
                                  outcome, NSStringFromClass(music.class), @"AWEMusicCoverButton", @"");
    }
}

static void DKInteractionApplyMute(UIView *mute, CGSize outset) {
    DKAdjustFade(mute, DKInteractionAlpha(DKKeyMusicAlpha), outset);
}

static void DKInteractionApplyCustomRow(UIView *row) {
    if (!row) return;
    DKDisplayMode display = DKPrefDisplayMode(DKKeyInteractionDisplay);
    CGFloat visibleFactor = display == DKDisplayModeShow ? DKInteractionAlpha(DKKeyInteractionIconAlpha) : 0.0;
    CGFloat labelFactor = display == DKDisplayModeShow ? DKInteractionAlpha(DKKeyInteractionLabelAlpha) : 0.0;
    id iconView = DKInteractionValue(row, @"iconView");
    if ([iconView isKindOfClass:UIView.class]) DKAdjustAlpha((UIView *)iconView, visibleFactor);
    id countLabel = DKInteractionValue(row, @"countLabel");
    if ([countLabel isKindOfClass:UIView.class]) DKAdjustAlpha((UIView *)countLabel, labelFactor);
}

static CGFloat DKInteractionRowScale(UIView *row) {
    if (DKInteractionContainsClass(row, @"AWEPlayInteractionUserProfileContainerView")) return DKInteractionScale(DKKeyAvatarScale);
    if (DKInteractionContainsClass(row, @"AWEMusicCoverButton")
        || DKInteractionContainsClass(row, @"AFDCancelMuteAwemeView")) return DKInteractionScale(DKKeyMusicScale);
    if (DKInteractionContainsClass(row, @"AWEFeedVideoButton")
        || DKInteractionIsClass(row, @"DKInsRepostRowView")
        || DKInteractionIsClass(row, @"DKInsMoreRowView")) return DKInteractionScale(DKKeyInteractionScale);
    return 1.0;
}

// 行内容底边（行坐标）：未隐藏的直接子视图底边最大值；没有可见子视图时取行底。
static CGFloat DKInteractionRowContentBottom(UIView *row) {
    CGFloat bottom = CGRectGetMinY(row.bounds);
    BOOL found = NO;
    for (UIView *subview in row.subviews) {
        if (subview.hidden || CGRectIsEmpty(subview.bounds)) continue;
        bottom = MAX(bottom, CGRectGetMaxY(subview.frame));
        found = YES;
    }
    return found ? MIN(bottom, CGRectGetMaxY(row.bounds)) : CGRectGetMaxY(row.bounds);
}

void DKInteractionAppearanceRestoreSmartStack(AWEElementStackView *stack) {
    for (UIView *target in gDKInteractionSmartHiddenViews.allObjects) {
        if ([target isDescendantOfView:stack]) DKInteractionApplySmartHidden(target, NO, NO);
    }
}

// A non-arranged subview keeps the host's hit testing, row order and animations intact.
// In separate mode, each glass backdrop is a clean circle behind the icon only, leaving
// the count label outside below it with generous vertical breathing room.
static void DKSyncRailGlass(AWEElementStackView *stack, NSArray *buttons, NSArray *custom) {
    NSMutableArray<UIVisualEffectView *> *plates = objc_getAssociatedObject(stack, &kDKRailPlate);
    BOOL separate = buttons && DKPrefBool(DKKeyRightRailSeparateGlass);
    NSMutableArray<NSValue *> *rows = separate ? [NSMutableArray array] : nil;
    CGRect span = CGRectNull;
    CGFloat interactionScale = DKInteractionScale(DKKeyInteractionScale);
    if (buttons && DKPrefBool(DKKeyRightRailGlass) && DKPrefDisplayMode(DKKeyInteractionDisplay) == DKDisplayModeShow
        && (DKInteractionAlpha(DKKeyInteractionIconAlpha) > .01 || DKInteractionAlpha(DKKeyInteractionLabelAlpha) > .01)) {
        for (UIView *view in [buttons arrayByAddingObjectsFromArray:custom]) {
            UIView *v = view;
            while (v && v != stack && !v.hidden && v.alpha > .01 && ![gDKInteractionSmartHiddenViews containsObject:v]) v = v.superview;
            if (v != stack || CGRectIsEmpty(view.bounds)) continue;
            BOOL isCustom = [custom containsObject:view];
            CGRect r;
            if (separate) {
                UIView *iconTarget = nil;
                if (isCustom) {
                    id iv = DKInteractionValue(view, @"iconView");
                    if ([iv isKindOfClass:UIView.class] && !((UIView *)iv).hidden && !CGRectIsEmpty(((UIView *)iv).bounds)) {
                        iconTarget = (UIView *)iv;
                    } else {
                        id hit = DKInteractionValue(view, @"hitButton");
                        if ([hit isKindOfClass:UIView.class] && !CGRectIsEmpty(((UIView *)hit).bounds)) iconTarget = (UIView *)hit;
                    }
                } else {
                    iconTarget = DKInteractionButtonImage((AWEFeedVideoButton *)view) ?: DKInteractionButtonIconHost((AWEFeedVideoButton *)view);
                }
                if (!iconTarget || CGRectIsEmpty(iconTarget.bounds)) iconTarget = view;
                r = [iconTarget convertRect:iconTarget.bounds toView:stack];
                if (CGRectIsEmpty(r)) continue;
                [rows addObject:[NSValue valueWithCGRect:r]];
                span = CGRectUnion(span, r);
            } else {
                r = [view convertRect:view.bounds toView:stack];
                if (isCustom) {
                    CGFloat cx = CGRectIsNull(span) ? CGRectGetMaxX(r) - MIN(r.size.width, 58.) * .5 : CGRectGetMidX(span);
                    r.origin.x = cx - 20.;
                    r.size.width = 40.;
                }
                span = CGRectUnion(span, r);
            }
        }
    }
    NSUInteger count = CGRectIsNull(span) ? 0 : separate ? rows.count : 1;
    while (plates.count > count) {
        [plates.lastObject removeFromSuperview];
        [plates removeLastObject];
    }
    if (!count) {
        if (plates) objc_setAssociatedObject(stack, &kDKRailPlate, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (!plates) {
        plates = [NSMutableArray arrayWithCapacity:count];
        objc_setAssociatedObject(stack, &kDKRailPlate, plates, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGFloat maxX = CGRectGetMaxX(stack.bounds);
    CGFloat connectedWidth = MIN(span.size.width, MAX(0., 2. * (maxX - CGRectGetMidX(span)) - 6.));
    for (NSUInteger i = 0; i < count; i++) {
        if (i >= plates.count) {
            UIVisualEffect *effect;
            if (@available(iOS 26.0, *)) effect = [UIGlassEffect effectWithStyle:UIGlassEffectStyleClear];
            else effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark];
            UIVisualEffectView *plate = [[UIVisualEffectView alloc] initWithEffect:effect];
            plate.userInteractionEnabled = NO;
            plate.accessibilityElementsHidden = YES;
            plate.clipsToBounds = YES;
            plate.layer.cornerCurve = kCACornerCurveContinuous;
            if (@available(iOS 26.0, *)) plate.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
            [plates addObject:plate];
        }
        UIVisualEffectView *plate = plates[i];
        if (plate.superview != stack || stack.subviews[i] != plate) [stack insertSubview:plate atIndex:i];
        CGRect frame;
        if (separate) {
            CGRect iconRect = rows[i].CGRectValue;
            CGFloat cx = CGRectGetMidX(iconRect);
            CGFloat cy = CGRectGetMidY(iconRect);
            CGFloat maxDiameter = MAX(32.0, 2.0 * (maxX - cx) - 6.0);
            CGFloat iconMax = MAX(iconRect.size.width, iconRect.size.height);
            CGFloat targetDiameter = MAX(44.0 * interactionScale, iconMax + 8.0);
            CGFloat d = MIN(targetDiameter, maxDiameter);
            frame = CGRectMake(cx - d * 0.5, cy - d * 0.5, d, d);
        } else {
            CGFloat pad = 6.0;
            frame = CGRectMake(CGRectGetMidX(span) - connectedWidth * 0.5, span.origin.y - pad,
                               connectedWidth, span.size.height + 2.0 * pad);
        }
        if (!CGRectEqualToRect(plate.frame, frame)) plate.frame = frame;
        CGFloat radius = MIN(frame.size.width, frame.size.height) * 0.5;
        if (plate.layer.cornerRadius != radius) plate.layer.cornerRadius = radius;
    }
}

void DKInteractionAppearancePrepareStack(AWEElementStackView *stack) {
    if (!stack || !DKInteractionIsRightStack(stack)) return;
    for (UIView *row in stack.arrangedSubviews) {
        DKElementRowSync(row);
    }
}

void DKInteractionAppearanceApplyStack(AWEElementStackView *stack) {
    if (!DKInteractionIsRightStack(stack)) {
        DKSyncRailGlass(stack, nil, nil);
        DKInteractionAppearanceRestoreSmartStack(stack);
        return;
    }
    if (!gDKInteractionStacks) gDKInteractionStacks = [NSHashTable weakObjectsHashTable];
    [gDKInteractionStacks addObject:stack];

    if (DKPrefBool(DKKeyRightListenButton)) {
        for (UIView *row in stack.arrangedSubviews) {
            DKElementRowSync(row);
        }
    }

    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    DKInteractionCollectViews(stack, @"AWEFeedVideoButton", buttons);
    for (UIView *button in buttons) DKInteractionApplyButton((AWEFeedVideoButton *)button);

    NSMutableArray<UIView *> *customRows = [NSMutableArray array];
    DKInteractionCollectViews(stack, @"DKInsRepostRowView", customRows);
    DKInteractionCollectViews(stack, @"DKInsMoreRowView", customRows);
    for (UIView *row in customRows) DKInteractionApplyCustomRow(row);

    NSMutableArray<UIView *> *avatars = [NSMutableArray array];
    DKInteractionCollectViews(stack, @"AWEPlayInteractionUserProfileContainerView", avatars);
    for (UIView *avatar in avatars) {
        DKInteractionApplyAvatar((AWEPlayInteractionUserProfileContainerView *)avatar, stack.bounds.size);
    }

    NSMutableArray<UIView *> *music = [NSMutableArray array];
    DKInteractionCollectMusic(stack, music);
    for (UIView *view in music) DKInteractionApplyMusic(view, stack.bounds.size);
    // 冷启动取消静音组件和音乐卡片可共用容器；复用后恢复已失去目标身份的容器。
    for (UIView *target in gDKInteractionSmartHiddenViews.allObjects) {
        if ([target isDescendantOfView:stack] && ![buttons containsObject:target] && ![music containsObject:target]) {
            DKInteractionApplySmartHidden(target, NO, NO);
        }
    }

    NSMutableArray<UIView *> *mutes = [NSMutableArray array];
    DKInteractionCollectMute(stack, mutes);
    for (UIView *view in mutes) DKInteractionApplyMute(view, stack.bounds.size);

    // 每行按所含元素的比例贴右缘缩放，最底行以内容底边为锚，内容底边与进度条的间距保持 100% 时的值。
    BOOL nativeScale = DKInteractionScale(DKKeyInteractionScale) == 1.0
        && DKInteractionScale(DKKeyAvatarScale) == 1.0 && DKInteractionScale(DKKeyMusicScale) == 1.0;
    DKAdjustStackRows(stack, DKStackEdgeRight,
                      ^CGFloat(UIView *row) { return nativeScale ? 1.0 : DKInteractionRowScale(row); },
                      ^CGFloat(UIView *row) { return DKInteractionRowContentBottom(row); });
    if (DKInteractionSeparateGlassActive()) {
        // 拉开独立圆形液态玻璃按钮之间的纵向间距（底行锚定不动，上方行依次上提）。
        CGFloat extraGap = 7.0 * DKInteractionScale(DKKeyInteractionScale);
        CGFloat extraShift = 0.0;
        BOOL seenBottom = NO;
        for (UIView *row in stack.arrangedSubviews.reverseObjectEnumerator) {
            if (row.hidden) continue;
            if (seenBottom) {
                extraShift -= extraGap;
                CGAffineTransform t = row.transform;
                t.ty += extraShift;
                DKAdjustTransform(row, t);
            } else {
                seenBottom = YES;
            }
        }
    }
    // 上移整栈：栈的 bounds 随之上移，命中范围与显示一致；父视图不裁剪且高度覆盖上移范围。
    DKAdjustTransform(stack, CGAffineTransformMakeTranslation(0, -DKInteractionAppearanceOffset(stack)));
    DKSyncRailGlass(stack, buttons, customRows);
}

#pragma mark - 移除

static BOOL DKInteractionRowIsListenDouyin(UIView *row) {
    if (!row) return NO;
    if (DKInteractionSubtreeHasListenFeedClass(row, 0)) return YES;
    if (DKInteractionContainsVisibleClass(row, @"AFDCancelMuteAwemeView")) return NO;
    NSMutableArray<UIView *> *music = [NSMutableArray array];
    DKInteractionCollectMusic(row, music);
    for (UIView *view in music) {
        if (DKListenSurface(view)) return YES;
    }
    return DKInteractionContainsListenLabel(row, 0);
}

// 「移除」由行隐藏实现（见 DKElementRowHiding）：隐藏行不参与命中，右侧栈按抖音原生排布收拢。
BOOL DKInteractionRowRemoved(UIView *row) {
    BOOL buttons = DKPrefDisplayMode(DKKeyInteractionDisplay) == DKDisplayModeRemove;
    BOOL insClean = DKInstagramCleansRightAvatarMusic();
    BOOL avatar = DKPrefDisplayMode(DKKeyAvatarDisplay) == DKDisplayModeRemove || insClean;
    BOOL music = DKPrefDisplayMode(DKKeyMusicDisplay) == DKDisplayModeRemove || insClean;
    BOOL hideListen = DKPrefBool(DKKeyRightListenButton);
    if (!buttons && !avatar && !music && !hideListen) return NO;

    Class stackClass = NSClassFromString(@"AWEElementStackView");
    UIView *stack = row.superview;
    if (!stackClass || ![stack isKindOfClass:stackClass] || !DKInteractionIsRightStack((AWEElementStackView *)stack)) return NO;
    if (buttons && (DKInteractionContainsClass(row, @"AWEFeedVideoButton")
                    || DKInteractionIsClass(row, @"DKInsRepostRowView")
                    || DKInteractionIsClass(row, @"DKInsMoreRowView"))) return YES;
    if (avatar && DKInteractionContainsClass(row, @"AWEPlayInteractionUserProfileContainerView")) return YES;
    if (hideListen && DKInteractionRowIsListenDouyin(row)) return YES;
    if (!music || !DKInteractionContainsClass(row, @"AWEMusicCoverButton")) return NO;
    if (insClean && DKPrefDisplayMode(DKKeyMusicDisplay) != DKDisplayModeRemove) {
        NSMutableArray *views = [NSMutableArray array];
        DKInteractionCollectMusic(row, views);
        for (UIView *view in views) if (DKListenSurface(view) && !view.hidden) return NO;
    }
    return YES;
}

#pragma mark - 命中让位

// 进度条容器与右侧栈同属一个父视图且层级更高，其扩展触控区会盖住右侧栈底部。
// 缩放或上移生效时按 UIKit 的顺序问容器下方的兄弟：第一个接收该点的兄弟就是容器放手后的去处，
// 只有它是右侧栈、命中可点目标且点位在该目标自身范围内时容器才放手；目标 bounds 外的扩展触控区仍归进度条。
static BOOL DKInteractionStackClaimsPoint(UIView *container, CGPoint point, UIEvent *event) {
    BOOL containerActive = DKInteractionGeometryActive(container);
    NSArray<UIView *> *siblings = container.superview.subviews;
    NSUInteger index = [siblings indexOfObjectIdenticalTo:container];
    if (!siblings || index == NSNotFound) return NO;

    Class stackClass = NSClassFromString(@"AWEElementStackView");
    while (index > 0) {
        UIView *sibling = siblings[--index];
        UIView *hit = [sibling hitTest:[sibling convertPoint:point fromView:container] withEvent:event];
        if (!hit) continue;
        if (![sibling isKindOfClass:stackClass] || !DKInteractionIsRightStack((AWEElementStackView *)sibling)) return NO;
        if (!containerActive && DKAdjustDockTranslation(sibling) == 0.0) return NO;
        NSMutableArray<UIView *> *targets = [NSMutableArray array];
        DKInteractionCollectClickTargets(sibling, targets);
        DKInteractionCollectMute(sibling, targets);
        for (UIView *target in targets) {
            if (![hit isDescendantOfView:target]) continue;
            return CGRectContainsPoint(target.bounds, [target convertPoint:point fromView:container]);
        }
        return NO;
    }
    return NO;
}

#pragma mark - 刷新与诊断

void DKInteractionAppearanceRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInteractionAppearanceRefresh(); });
        return;
    }
    DKInteractionIconsRefresh();
    for (AWEElementStackView *stack in gDKInteractionStacks.allObjects) {
        for (UIView *row in stack.arrangedSubviews) {
            DKElementRowSync(row);
        }
        [stack setNeedsLayout];
        [stack layoutIfNeeded];
        DKProgressOffsetStackDidLayout(stack);
    }
}

static NSString *DKInteractionDisplayText(DKDisplayMode value) {
    switch (value) {
        case DKDisplayModeHide: return @"隐藏";
        case DKDisplayModeRemove: return @"移除";
        default: return @"显示";
    }
}

NSString *DKInteractionAppearanceStatus(void) {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"互动按钮图标=%ld%% 数字=%ld%% 缩放=%ld%% 显示=%@\n",
        (long)DKInteractionStoredInteger(DKKeyInteractionIconAlpha, 100),
        (long)DKInteractionStoredInteger(DKKeyInteractionLabelAlpha, 100),
        (long)DKAdjustValue(DKKeyInteractionScale),
        DKInteractionDisplayText(DKPrefDisplayMode(DKKeyInteractionDisplay))];
    [out appendFormat:@"头像透明度=%ld%% 缩放=%ld%% 显示=%@ · 听音乐透明度=%ld%% 缩放=%ld%% 显示=%@\n",
        (long)DKInteractionStoredInteger(DKKeyAvatarAlpha, 100),
        (long)DKAdjustValue(DKKeyAvatarScale),
        DKInteractionDisplayText(DKPrefDisplayMode(DKKeyAvatarDisplay)),
        (long)DKInteractionStoredInteger(DKKeyMusicAlpha, 100),
        (long)DKAdjustValue(DKKeyMusicScale),
        DKInteractionDisplayText(DKPrefDisplayMode(DKKeyMusicDisplay))];
    [out appendFormat:@"上移=%ldpt\n", (long)DKAdjustValue(DKKeyInteractionOffset)];
    [out appendFormat:@"可见交互栈=%lu\n", (unsigned long)gDKInteractionStacks.allObjects.count];
    for (AWEElementStackView *stack in gDKInteractionStacks.allObjects) {
        NSMutableArray<UIView *> *music = [NSMutableArray array];
        DKInteractionCollectMusic(stack, music);
        [out appendFormat:@"  %@ frame=%@ 按钮=%lu 头像=%@ 音乐=%@\n",
            NSStringFromClass(stack.class), NSStringFromCGRect(stack.frame),
            (unsigned long)DKInteractionCountClass(stack, @"AWEFeedVideoButton"),
            DKInteractionContainsClass(stack, @"AWEPlayInteractionUserProfileContainerView") ? @"有" : @"无",
            music.count ? NSStringFromClass(music.firstObject.class) : @"无"];
    }
    return out;
}

#pragma mark - Hook

%hook AWEDPlayerProgressContainerView

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = %orig(point, event);
    if (hit && DKInteractionStackClaimsPoint(self, point, event)) return nil;
    return hit;
}

%end

__attribute__((constructor)) static void DKInteractionRegisterSmartRefresh(void) {
    DKSmartCleanRegisterRefresh(@"feed.interaction", ^{
        for (AWEElementStackView *stack in gDKInteractionStacks.allObjects) {
            if (!stack.window) {
                DKInteractionAppearanceRestoreSmartStack(stack);
                continue;
            }
            DKSmartCleanBeginAdapterPass(@"feed.interaction", stack.window);
            DKInteractionAppearanceApplyStack(stack);
        }
    });
}

%ctor {
    if (DKMediaMethod(NSClassFromString(@"AWEPlayInteractionListenFeedView"), @selector(updateLayoutWithModel:context:), "v@@")) {
        %init(DKListenBinding);
    }
    if (NSClassFromString(@"AWEPlayInteractionListenFeedView")) {
        %init(DKListenViewLifecycle);
    }
    if (NSClassFromString(@"AWEPlayInteractionSingleSongMusicStyleView")) {
        %init(DKSingleSongListenLifecycle);
    }
    if (DKMediaMethod(NSClassFromString(@"AWEPlayInteractionSingleSongMusicStyleView"), @selector(updatePlayInteractionTitle:), "v@")) {
        %init(DKSingleSongListenBinding);
    }
    if (NSClassFromString(@"AWEPlayInteractionMusicView")) {
        %init(DKMusicListenLifecycle);
    }
    %init;
}
