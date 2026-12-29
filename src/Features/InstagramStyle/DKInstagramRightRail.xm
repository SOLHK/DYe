//
//  DKInstagramRightRail.xm
//  DYKiller / Dye
//
//  第四阶段：右侧五键 Instagram Reels 互动栏（严格顺序：Like → Comment → Repost → Share → Save）：
//   - 保留原生 Like / Comment / Share / Save 的 AWEFeedVideoButton 真实点击、网络请求与错误回滚；
//   - 在 Comment 与 Share 之间插入真实 Repost（推荐给朋友）行，复用抖音原生 AFDRecommendToFriendEntranceLabel /
//     AFDFriendRecommendTagView 真实操作与真实状态同步（绝不拿分享面板冒充，绝不假改状态）；
//   - 动态重排 Share 到 Save 之前，关闭 Instagram风 后瞬时还原抖音原生顺序与移除转发槽位；
//   - 统一使用等宽数字格式（196 / 2,555 / 1.2万 / 18.7万），避免数字变化造成横向抖动。
//

#import "DKFeedLifecycle.h"
#import "DKHDRControls.h"
#import "DKInstagramStyle.h"
#import "DKInstagramIconView.h"
#import "DKInstagramMoreSheetView.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKInteractionAppearance.h"
#import "DKUtils.h"
#import "DKKeys.h"
#import "DKVideoFeedTable.h"
#import "DKVideoSwitchSpeed.h"
#import "DKViewAdjust.h"
#import "DouyinHeaders.h"

#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>

static char kDKInsRightMovedShareKey;
static char kDKInsRepostRowKey;
static char kDKInsMoreRowKey;
static char kDKInsRightSyncingKey;
static char kDKInsRightHiddenByUsKey;

static NSHashTable<AWEElementStackView *> *gInsRightStacks;

#pragma mark - Repost 行视图（与原生 AWEFeedVideoButton 像素级对齐）

@interface DKInsRepostRowView : UIView
@property (nonatomic, weak) UIViewController *interactionVC;
@property (nonatomic, strong, readonly) UIButton *hitButton;
@property (nonatomic, strong, readonly) DKInstagramIconView *iconView;
@property (nonatomic, strong, readonly) UILabel *countLabel;
- (void)syncWithInteractionVC:(UIViewController *)vc animated:(BOOL)animated;
@end

@implementation DKInsRepostRowView {
    NSLayoutConstraint *_heightConstraint;
    NSString *_lastAwemeID;
    BOOL _repostActive;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (CGRectIsEmpty(frame)) frame = CGRectMake(0.0, 0.0, 58.0, 67.0);
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;
        self.translatesAutoresizingMaskIntoConstraints = NO;
        _heightConstraint = [self.heightAnchor constraintEqualToConstant:67.0];
        _heightConstraint.priority = UILayoutPriorityRequired - 1;
        _heightConstraint.active = YES;

        _hitButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _hitButton.backgroundColor = UIColor.clearColor;
        _hitButton.accessibilityLabel = @"转发推荐";
        [_hitButton addTarget:self action:@selector(handleDown)
             forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
        [_hitButton addTarget:self action:@selector(handleCancel)
             forControlEvents:UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
        [_hitButton addTarget:self action:@selector(handleTap)
             forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_hitButton];

        _iconView = [[DKInstagramIconView alloc] initWithKind:DKInstagramIconKindRepost];
        [_hitButton addSubview:_iconView];

        _countLabel = [[UILabel alloc] init];
        _countLabel.font = [UIFont monospacedDigitSystemFontOfSize:12.5 weight:UIFontWeightSemibold];
        _countLabel.textColor = UIColor.whiteColor;
        _countLabel.textAlignment = NSTextAlignmentCenter;
        _countLabel.userInteractionEnabled = NO;
        _countLabel.layer.shadowColor = UIColor.blackColor.CGColor;
        _countLabel.layer.shadowOffset = CGSizeMake(0.0, 1.0);
        _countLabel.layer.shadowRadius = 2.0;
        _countLabel.layer.shadowOpacity = 0.38f;
        [_hitButton addSubview:_countLabel];
        [self layoutSubviews];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 1.0 || h <= 1.0) return;

    // 与抖音原生右侧 AWEFeedVideoButton（frame={{22, 7}, {58, 53}}，容器 80×67）逐像素对齐
    CGFloat btnW = MIN(w, 58.0);
    CGFloat btnX = MAX(0.0, w - btnW);
    CGFloat btnH = MIN(53.0, MAX(48.0, h - 10.0));
    CGFloat btnY = (h >= 60.0) ? 7.0 : MAX(0.0, (h - btnH) * 0.5);
    _hitButton.frame = CGRectMake(btnX, btnY, btnW, btnH);
    _iconView.frame = CGRectMake((btnW - 36.0) * 0.5, 0.0, 36.0, 36.0);
    _countLabel.frame = CGRectMake(0.0, 37.0, btnW, 16.0);
}

- (void)syncWithInteractionVC:(UIViewController *)vc animated:(BOOL)animated {
    _interactionVC = vc;
    if (!vc) return;

    NSString *awemeID = nil;
    @try {
        id m = [vc valueForKey:@"model"];
        awemeID = [m valueForKey:@"itemID"];
    } @catch (__unused NSException *e) {}

    BOOL sameModel = (awemeID.length && [awemeID isEqualToString:_lastAwemeID]);
    if (!animated && sameModel && _countLabel.text.length > 0) {
        return;
    }
    if (!sameModel && _lastAwemeID.length) [_iconView stopAnimationsAndRestoreStatic];
    _lastAwemeID = [awemeID copy];

    BOOL active = NO;
    long long count = 0;
    BOOL supported = NO;
    DKInsQueryRepostState(vc, &active, &count, &supported);
    if (!active && awemeID.length && DKInstagramIsLocallyReposted(awemeID)) {
        active = YES;
        count += 1;
    }

    _repostActive = active;
    [_iconView setActive:active animated:(animated && sameModel)];

    NSString *formatted = DKInsFormatCountString(count);
    _countLabel.text = formatted.length ? formatted : @"转发";
    DKHDRRebind();
}

- (void)dk_visitHDRControls:(DKHDRVisitor)visit {
    if (_iconView && !_iconView.hidden) {
        [_iconView dk_visitHDRControls:visit];
    }
    if (_countLabel && !_countLabel.hidden) {
        visit(_countLabel, nil, DKHDRCounts);
    }
}

- (void)handleDown {
    [_iconView setPressed:YES];
}

- (void)handleCancel {
    [_iconView setPressed:NO];
}

- (void)handleTap {
    [_iconView setPressed:NO];
    UIViewController *vc = _interactionVC;
    if (!vc) return;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    BOOL invoked = DKInsTriggerRepostAction(vc);
    if (invoked) {
        // 触发真实原生动作后延迟回读模型与视图真实状态（绝不假造激活态）
        __weak typeof(self) weakSelf = self;
        __weak UIViewController *weakVC = vc;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf syncWithInteractionVC:weakVC animated:YES];
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.65 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf syncWithInteractionVC:weakVC animated:YES];
        });
    }
}

@end

#pragma mark - 第六键 More（=）行视图（点击弹出 Instagram 风格三段卡片操作面板）

@interface DKInsMoreRowView : UIView
@property (nonatomic, weak) UIViewController *interactionVC;
@property (nonatomic, strong, readonly) UIButton *hitButton;
@property (nonatomic, strong, readonly) DKInstagramIconView *iconView;
@end

@implementation DKInsMoreRowView {
    NSLayoutConstraint *_heightConstraint;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (CGRectIsEmpty(frame)) frame = CGRectMake(0.0, 0.0, 58.0, 34.0);
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;
        self.translatesAutoresizingMaskIntoConstraints = NO;
        // 紧凑 34pt 行高（配合 dk_dockOpticalBounds 字形底边测量），使「=」紧接收藏计数下方并与左下角文案行水平精准对齐
        _heightConstraint = [self.heightAnchor constraintEqualToConstant:34.0];
        _heightConstraint.priority = UILayoutPriorityRequired - 1;
        _heightConstraint.active = YES;

        _hitButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _hitButton.backgroundColor = UIColor.clearColor;
        _hitButton.accessibilityLabel = @"更多选项";
        [_hitButton addTarget:self action:@selector(handleDown)
             forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
        [_hitButton addTarget:self action:@selector(handleCancel)
             forControlEvents:UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
        [_hitButton addTarget:self action:@selector(handleTap)
             forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_hitButton];

        _iconView = [[DKInstagramIconView alloc] initWithKind:DKInstagramIconKindMore];
        _iconView.userInteractionEnabled = NO;
        [_hitButton addSubview:_iconView];
        [self layoutSubviews];
    }
    return self;
}

- (void)dk_visitHDRControls:(DKHDRVisitor)visit {
    if (_iconView && !_iconView.hidden) {
        [_iconView dk_visitHDRControls:visit];
    }
}

- (CGSize)intrinsicContentSize {
    return CGSizeMake(58.0, 34.0);
}

- (CGRect)dk_dockOpticalBounds {
    if (_iconView && !CGRectIsEmpty(_iconView.bounds)) {
        return [_iconView convertRect:[_iconView dk_dockOpticalBounds] toView:self];
    }
    CGFloat w = MAX(58.0, CGRectGetWidth(self.bounds));
    CGFloat h = MAX(34.0, CGRectGetHeight(self.bounds));
    return CGRectMake(w - 41.0, (h - 11.0) * 0.5, 24.0, 11.0);
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.alpha <= 0.01 || !self.userInteractionEnabled) return NO;
    return CGRectContainsPoint(CGRectInset(self.bounds, -4.0, -6.0), point);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (![self pointInside:point withEvent:event]) return nil;
    CGPoint inBtn = [self convertPoint:point toView:_hitButton];
    if (CGRectContainsPoint(CGRectInset(_hitButton.bounds, -4.0, -4.0), inBtn)) {
        return _hitButton;
    }
    return [super hitTest:point withEvent:event];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 1.0 || h <= 1.0) return;

    CGFloat btnW = MIN(w, 58.0);
    CGFloat btnX = MAX(0.0, w - btnW);
    _hitButton.frame = CGRectMake(btnX, -5.0, btnW, h + 10.0);
    _iconView.frame = CGRectMake((btnW - 36.0) * 0.5, (CGRectGetHeight(_hitButton.bounds) - 36.0) * 0.5, 36.0, 36.0);
}

- (void)handleDown {
    [_iconView setPressed:YES];
}

- (void)handleCancel {
    [_iconView setPressed:NO];
}

- (void)handleTap {
    [_iconView setPressed:NO];
    UIViewController *vc = _interactionVC;
    UIWindow *win = self.window ?: vc.viewIfLoaded.window;
    if (!vc || !win) return;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];

    DKInsAuthorSnapshot *snap = DKInsReadAuthorSnapshot(vc);
    NSString *title = snap.musicTitle.length
        ? snap.musicTitle
        : (snap.authorName.length ? [NSString stringWithFormat:@"原创音频 · %@", snap.authorName] : @"原创音频");

    __weak UIViewController *weakVC = vc;
    [DKInstagramMoreSheetView presentInWindow:win
                                        style:DKPrefInteger(DKKeyInsMoreSheetStyle)
                                   audioTitle:title
                                audioSubtitle:@"音频 · 去听音乐"
                                   coverImage:snap.liveMusicCoverImage
                                     coverURL:snap.musicCoverURL
                                    configure:^(DKInstagramMoreSheetView *sheet) {
        sheet.onTapMusic = ^{
            UIViewController *sVC = weakVC;
            if (sVC) DKInsOpenMusicDetail(sVC);
        };
        if (!DKPrefBool(DKKeyPlaybackHidePauseRecognition)) {
            sheet.onTapShootSame = ^{
                UIViewController *sVC = weakVC;
                if (sVC) DKInsTriggerShootSame(sVC);
            };
        }
        sheet.onTapDuet = ^{
            UIViewController *sVC = weakVC;
            if (sVC) DKInsTriggerDuet(sVC);
        };
        if (DKActiveListenEntry(vc)) {
            __weak id work = DKInsEffectiveModelForInteraction(vc);
            sheet.onTapListenDouyin = ^{
                UIViewController *sVC = weakVC;
                if (sVC && work && work == DKInsEffectiveModelForInteraction(sVC)) DKInsTriggerListenDouyin(sVC);
            };
        }
        sheet.onTapSaveMedia = ^{
            UIViewController *sVC = weakVC;
            if (sVC) DKInsTriggerSaveMedia(sVC);
        };
        sheet.onTapMoreNative = ^{
            UIViewController *sVC = weakVC;
            if (sVC) DKInsTriggerNativeLongPressPanel(sVC);
        };
        sheet.onTapDislike = ^{
            UIViewController *sVC = weakVC;
            if (sVC) DKInsTriggerDislike(sVC);
        };
        sheet.onTapReport = ^{
            UIViewController *sVC = weakVC;
            if (sVC) DKInsTriggerReport(sVC);
        };
    }];
}

@end

#pragma mark - 右侧栈识别与 Instagram 六键重排及独立开关

typedef NS_ENUM(NSInteger, DKInsRightRowRole) {
    DKInsRightRowOther = 0,
    DKInsRightRowLike,
    DKInsRightRowComment,
    DKInsRightRowFavorite,
    DKInsRightRowShare,
    DKInsRightRowMusic,
};

static DKInsRightRowRole DKInsRoleForRightRow(UIView *row) {
    if (!row || [row isKindOfClass:DKInsRepostRowView.class] || [row isKindOfClass:DKInsMoreRowView.class]) {
        return DKInsRightRowOther;
    }
    if (![row respondsToSelector:@selector(element)]) return DKInsRightRowOther;
    id elem = ((id (*)(id, SEL))objc_msgSend)(row, @selector(element));
    if (!elem) return DKInsRightRowOther;
    NSString *clsName = NSStringFromClass([elem class]);
    if ([clsName containsString:@"LikeElement"]) return DKInsRightRowLike;
    if ([clsName containsString:@"CommentElement"]) return DKInsRightRowComment;
    if ([clsName containsString:@"FavoriteElement"]) return DKInsRightRowFavorite;
    if ([clsName containsString:@"ShareElement"]) return DKInsRightRowShare;
    if ([clsName hasSuffix:@"MusicAiRefactorElement"] || [clsName hasSuffix:@"MusicElement"]) return DKInsRightRowMusic;
    return DKInsRightRowOther;
}

static void DKInsApplyNativeRightRowVisible(UIView *row, BOOL visible) {
    if (!row) return;
    BOOL hiddenByUs = [objc_getAssociatedObject(row, &kDKInsRightHiddenByUsKey) boolValue];
    if (!visible) {
        if (!hiddenByUs) {
            objc_setAssociatedObject(row, &kDKInsRightHiddenByUsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!row.isHidden) row.hidden = YES;
        DKAdjustSetSmartCollapsed(row, YES);
    } else if (hiddenByUs) {
        objc_setAssociatedObject(row, &kDKInsRightHiddenByUsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKAdjustSetSmartCollapsed(row, NO);
        if (row.isHidden) row.hidden = NO;
    }
}

static void DKInsSyncRightRailStack(AWEElementStackView *stack) {
    if (!stack || objc_getAssociatedObject(stack, &kDKInsRightSyncingKey)) return;
    AWEPlayInteractionViewController *vc = (id)DKPlayInteractionControllerForView(stack);
    if (!vc || vc.rightContainerView != stack) return;
    UIView *likeRow = nil;
    UIView *commentRow = nil;
    UIView *favoriteRow = nil;
    UIView *shareRow = nil;
    UIView *musicRow = nil;
    NSArray<UIView *> *rows = stack.arrangedSubviews;
    for (UIView *r in rows) {
        DKInsRightRowRole role = DKInsRoleForRightRow(r);
        if (role == DKInsRightRowLike) likeRow = r;
        else if (role == DKInsRightRowComment) commentRow = r;
        else if (role == DKInsRightRowFavorite) favoriteRow = r;
        else if (role == DKInsRightRowShare) shareRow = r;
        else if (role == DKInsRightRowMusic) musicRow = r;
    }
    BOOL active = DKInstagramRightIconsActive();
    if (active && (!likeRow || !commentRow)) return;
    NSNumber *movedShare = objc_getAssociatedObject(stack, &kDKInsRightMovedShareKey);
    if (!active && !movedShare && (!favoriteRow || !musicRow
        || [rows indexOfObjectIdenticalTo:favoriteRow] < [rows indexOfObjectIdenticalTo:musicRow])) return;
    objc_setAssociatedObject(stack, &kDKInsRightSyncingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if (!gInsRightStacks) gInsRightStacks = [NSHashTable weakObjectsHashTable];
    [gInsRightStacks addObject:stack];

    DKInsRepostRowView *repostRow = objc_getAssociatedObject(stack, &kDKInsRepostRowKey);
    DKInsMoreRowView *moreRow = objc_getAssociatedObject(stack, &kDKInsMoreRowKey);

    if (active) {
        // 只记录实际挪过的分享行。宿主会在首次布局后再插入收藏或替换音乐行。
        BOOL moveShare = shareRow && favoriteRow
            && [rows indexOfObjectIdenticalTo:shareRow] > [rows indexOfObjectIdenticalTo:favoriteRow];
        if (!movedShare || (moveShare && !movedShare.boolValue)) {
            objc_setAssociatedObject(stack, &kDKInsRightMovedShareKey, @(moveShare), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (moveShare) {
            [stack removeArrangedSubview:shareRow];
            [stack insertArrangedSubview:shareRow atIndex:[rows indexOfObjectIdenticalTo:favoriteRow]];
        }

        // 2. 应用四个原生键独立显隐开关（Like / Comment / Share / Favorite）
        DKInsApplyNativeRightRowVisible(likeRow, DKInstagramShowsRightLike());
        DKInsApplyNativeRightRowVisible(commentRow, DKInstagramShowsRightComment());
        DKInsApplyNativeRightRowVisible(shareRow, DKInstagramShowsRightShare());
        DKInsApplyNativeRightRowVisible(favoriteRow, DKInstagramShowsRightFavorite());

        // 3. 在 Comment 之后、Share 之前按开关挂载真实 Repost（推荐给朋友）行
        BOOL showRepost = DKInstagramShowsRightRepost();
        if (showRepost && commentRow) {
            if (!repostRow) {
                repostRow = [[DKInsRepostRowView alloc] initWithFrame:CGRectZero];
                objc_setAssociatedObject(stack, &kDKInsRepostRowKey, repostRow, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            NSUInteger commentIdx = [stack.arrangedSubviews indexOfObjectIdenticalTo:commentRow];
            NSUInteger curRepostIdx = [stack.arrangedSubviews indexOfObjectIdenticalTo:repostRow];
            NSUInteger targetIdx = (commentIdx != NSNotFound) ? (commentIdx + 1) : stack.arrangedSubviews.count;
            if (curRepostIdx == NSNotFound) {
                [stack insertArrangedSubview:repostRow atIndex:MIN(targetIdx, stack.arrangedSubviews.count)];
            } else if (curRepostIdx != targetIdx && curRepostIdx + 1 != targetIdx) {
                [stack removeArrangedSubview:repostRow];
                NSUInteger cIdx2 = [stack.arrangedSubviews indexOfObjectIdenticalTo:commentRow];
                NSUInteger ins = (cIdx2 != NSNotFound) ? (cIdx2 + 1) : stack.arrangedSubviews.count;
                [stack insertArrangedSubview:repostRow atIndex:MIN(ins, stack.arrangedSubviews.count)];
            }
            if (repostRow.hidden) repostRow.hidden = NO;
            [repostRow syncWithInteractionVC:vc animated:NO];
        } else if (repostRow) {
            [stack removeArrangedSubview:repostRow];
            [repostRow removeFromSuperview];
            objc_setAssociatedObject(stack, &kDKInsRepostRowKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            repostRow = nil;
        }

        // 4. 在 Favorite（Save）下方按开关挂载第六键 More（=）行
        BOOL showMore = DKInstagramShowsRightMore();
        UIView *anchorBeforeMore = favoriteRow ?: shareRow ?: repostRow ?: commentRow ?: likeRow;
        if (showMore && anchorBeforeMore) {
            if (!moreRow) {
                moreRow = [[DKInsMoreRowView alloc] initWithFrame:CGRectZero];
                objc_setAssociatedObject(stack, &kDKInsMoreRowKey, moreRow, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            moreRow.interactionVC = vc;
            NSUInteger anchorIdx = [stack.arrangedSubviews indexOfObjectIdenticalTo:anchorBeforeMore];
            NSUInteger curMoreIdx = [stack.arrangedSubviews indexOfObjectIdenticalTo:moreRow];
            NSUInteger targetIdx = (anchorIdx != NSNotFound) ? (anchorIdx + 1) : stack.arrangedSubviews.count;
            if (curMoreIdx == NSNotFound) {
                [stack insertArrangedSubview:moreRow atIndex:MIN(targetIdx, stack.arrangedSubviews.count)];
            } else if (curMoreIdx != targetIdx && curMoreIdx + 1 != targetIdx) {
                [stack removeArrangedSubview:moreRow];
                NSUInteger aIdx2 = [stack.arrangedSubviews indexOfObjectIdenticalTo:anchorBeforeMore];
                NSUInteger ins = (aIdx2 != NSNotFound) ? (aIdx2 + 1) : stack.arrangedSubviews.count;
                [stack insertArrangedSubview:moreRow atIndex:MIN(ins, stack.arrangedSubviews.count)];
            }
            if (moreRow.hidden) moreRow.hidden = NO;
        } else if (moreRow) {
            [stack removeArrangedSubview:moreRow];
            [moreRow removeFromSuperview];
            objc_setAssociatedObject(stack, &kDKInsMoreRowKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            moreRow = nil;
        }
    } else {
        // 关闭 Instagram风 时彻底拆掉 Repost / More 行、还原被单独隐藏的原生键并无损复原抖音原生顺序
        if (repostRow) {
            [stack removeArrangedSubview:repostRow];
            [repostRow removeFromSuperview];
            objc_setAssociatedObject(stack, &kDKInsRepostRowKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (moreRow) {
            [stack removeArrangedSubview:moreRow];
            [moreRow removeFromSuperview];
            objc_setAssociatedObject(stack, &kDKInsMoreRowKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        for (UIView *r in stack.arrangedSubviews) {
            DKInsApplyNativeRightRowVisible(r, YES);
        }
        // 按当前栈恢复顺序，不重放复用前的整组视图。补挂的收藏也必须在唱片上方。
        rows = stack.arrangedSubviews;
        NSUInteger before = musicRow ? [rows indexOfObjectIdenticalTo:musicRow] : NSNotFound;
        if (movedShare.boolValue && shareRow) before = MIN(before, [rows indexOfObjectIdenticalTo:shareRow]);
        if (favoriteRow && before != NSNotFound && [rows indexOfObjectIdenticalTo:favoriteRow] > before) {
            [stack removeArrangedSubview:favoriteRow];
            [stack insertArrangedSubview:favoriteRow atIndex:before];
        }
        if (movedShare) objc_setAssociatedObject(stack, &kDKInsRightMovedShareKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    objc_setAssociatedObject(stack, &kDKInsRightSyncingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void DKInstagramRightRailRefresh(void) {
    for (AWEElementStackView *stack in gInsRightStacks.allObjects) {
        DKInsSyncRightRailStack(stack);
        [stack setNeedsLayout];
    }
}

#pragma mark - Hooks

%hook AWEElementStackView

- (void)layoutSubviews {
    DKInsSyncRightRailStack(self);
    %orig;
}

%end

// The stack layout hook applies the rail before native layout and
// DKElementStackHooks notifies the progress layer afterwards. Avoid doing
// both twice, and let offscreen model binds share the upcoming display pass.
void DKInsPrepareRightRail(AWEPlayInteractionViewController *page, BOOL entering) {
    if (!DKInstagramRightIconsActive()) return;
    UIView *right = page.rightContainerView;
    if (![right isKindOfClass:%c(AWEElementStackView)]) return;
    UITableView *table = (id)DKFeedTableForView(right);
    BOOL scrolling = table && (table.dragging || table.decelerating || DKVideoSwitchSpeedIsAnimatingTable(table));
    // 反向拖动时宿主会再次展示相邻页。未入屏的右栏随下一次原生布局更新。
    if (entering && (scrolling || (!right.window && DKInstagramDockMotionBusy()))) {
        UIWindow *window = right.window;
        if (!window || (!CGRectIsEmpty(right.bounds)
            && !CGRectIntersectsRect([right convertRect:right.bounds toView:window], window.bounds))) {
            [right setNeedsLayout];
            return;
        }
    }
    // 滑动中的新栈交给本帧原生 layoutSubviews 处理。避免从 willDisplay
    // 强制再进一次 UIStackView 布局及其全部元素回调。
    if (scrolling) {
        if (entering && !CGRectIsEmpty(right.bounds)
            && objc_getAssociatedObject(right, &kDKInsRightMovedShareKey) != nil) {
            DKInsSyncRightRailStack((AWEElementStackView *)right);
        } else {
            [right setNeedsLayout];
        }
        return;
    }
    [right setNeedsLayout];
    if (!entering && !right.window) return;
    [UIView performWithoutAnimation:^{ [right layoutIfNeeded]; }];
}

%group DKInsLongPressDismissHook
%hook AWELongPressPanelManager

- (void)dismissWithAnimation:(BOOL)animated completion:(id)completion {
    if (DKInsIsDirectLongPressVMDispatching()) {
        %orig(NO, nil);
        if (completion) {
            void (^blk)(void) = completion;
            if (NSThread.isMainThread) blk();
            else dispatch_async(dispatch_get_main_queue(), blk);
        }
        return;
    }
    if (DKInsIsHeadlessLongPressDismissInstant()) {
        %orig(NO, completion);
        return;
    }
    %orig;
}

%end
%end

%ctor {
    %init;
    Class mgrCls = NSClassFromString(@"AWELongPressPanelManager");
    if (mgrCls && class_getInstanceMethod(mgrCls, NSSelectorFromString(@"dismissWithAnimation:completion:"))) {
        %init(DKInsLongPressDismissHook);
    }
}
