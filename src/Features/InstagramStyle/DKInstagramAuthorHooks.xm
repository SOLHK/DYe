//
//  DKInstagramAuthorHooks.xm
//  DYKiller / Dye
//
//  第五阶段：Instagram Reels 风格左下角作者信息区挂载与真实数据/交互绑定：
//   - 实时读取真实作者头像、用户名、关注状态（0/1/2）、当前视频真实音乐与视频文案；
//   - 真实接入点击头像/作者名跳转原生主页、点击关注/取消关注执行真实原生关注链路并回读同步、
//     点击音乐跳转真实原生音乐详情页、点击文案两行折叠/展开；
//   - 仅通过合成层加法透明抑制（DYe.insAuthorLeftHold）与穿透标记静默原生左栈，不改原生逻辑 alpha，
//     彻底杜绝二倍速文案重叠与打开/关闭评论区时原生昵称/文案一闪而过；
//   - 底部直接对齐 DKProgressOffset 的对称间距基准（与进度条上下等距 8pt）；
//   - 关闭开关或切回「原生」后彻底移除叠加视图并无损还原原生左栈，零残留约束。
//

#import "DKInstagramStyle.h"
#import "DKInstagramAuthorView.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKProgressDockGeometry.h"
#import "DKProgressOffset.h"
#import "DKSmartCleanChrome.h"
#import "DKViewAdjust.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"

#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <math.h>

static NSString *const kDKInsAuthorOwner = @"ins.author";
static NSString *const kDKInsLeftStackOpacityHoldKey = @"DYe.insAuthorLeftHold";
static char kDKInsAuthorViewKey;
static char kDKInsLeftStackOwnerVCKey;

@interface DKInsWeakAuthorOwnerBox : NSObject
@property (nonatomic, weak) AWEPlayInteractionViewController *vc;
@end

@implementation DKInsWeakAuthorOwnerBox
@end

static NSHashTable<AWEPlayInteractionViewController *> *gInsAuthorVCs;
static NSHashTable<UIView *> *gInsSuppressedLeftStacks;

static UIView *DKInsAuthorLeftStack(AWEPlayInteractionViewController *vc) {
    if (!vc) return nil;
    @try {
        id v = [vc valueForKey:@"leftContainerView"];
        if ([v isKindOfClass:UIView.class]) return v;
    } @catch (__unused NSException *e) {}
    return nil;
}

static UIView *DKInsAuthorRightStack(AWEPlayInteractionViewController *vc) {
    if (!vc) return nil;
    @try {
        id v = [vc valueForKey:@"rightContainerView"];
        if ([v isKindOfClass:UIView.class]) return v;
    } @catch (__unused NSException *e) {}
    return nil;
}

static UIView *DKInsAuthorBottomStack(AWEPlayInteractionViewController *vc) {
    if (!vc) return nil;
    @try {
        id v = [vc valueForKey:@"bottomContainerView"];
        if ([v isKindOfClass:UIView.class]) return v;
    } @catch (__unused NSException *e) {}
    return nil;
}

static BOOL DKInsStackHasVisibleContent(UIView *stack) {
    if (!stack || stack.isHidden || stack.alpha <= 0.05 || CGRectGetHeight(stack.frame) <= 4.0) return NO;
    if ([stack isKindOfClass:UIStackView.class]) {
        for (UIView *row in ((UIStackView *)stack).arrangedSubviews) {
            if (!row.isHidden && row.alpha > 0.05 && CGRectGetHeight(row.frame) > 4.0
                && !DKAdjustLeafIsHeldHidden(row)) {
                return YES;
            }
        }
        return NO;
    }
    return stack.subviews.count > 0;
}

static void DKInsApplyLeftStackOpacityHold(UIView *leftStack, BOOL hold) {
    if (!leftStack) return;
    CALayer *layer = leftStack.layer;
    if (!layer) return;
    if (hold) {
        if (![layer animationForKey:kDKInsLeftStackOpacityHoldKey]) {
            CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"opacity"];
            anim.fromValue = @(-1.0);
            anim.toValue = @(-1.0);
            anim.additive = YES;
            anim.duration = 0.0;
            anim.fillMode = kCAFillModeBoth;
            anim.removedOnCompletion = NO;
            [layer addAnimation:anim forKey:kDKInsLeftStackOpacityHoldKey];
        }
    } else {
        [layer removeAnimationForKey:kDKInsLeftStackOpacityHoldKey];
    }
}

static void DKInsRestoreLeftStack(UIView *leftStack) {
    if (!leftStack) return;
    DKInsApplyLeftStackOpacityHold(leftStack, NO);
    DKAdjustPresentationAlphaForOwner(leftStack, kDKInsAuthorOwner, 1.0);
    DKSmartCleanSetPassthroughForOwner(leftStack, kDKInsAuthorOwner, NO);
    objc_setAssociatedObject(leftStack, &kDKInsLeftStackOwnerVCKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void DKInsSyncCardHostVisibility(AWEPlayInteractionViewController *vc,
                                        DKInstagramAuthorView *card,
                                        UIView *leftStack) {
    if (!vc || !vc.isViewLoaded || !card) return;
    UIView *root = vc.view;
    BOOL hostHidden = root.isHidden || root.alpha < 0.05;
    CGFloat logicalAlpha = leftStack ? DKAdjustLayoutAlpha(leftStack) : 1.0;
    if (leftStack && leftStack.alpha < logicalAlpha) logicalAlpha = leftStack.alpha;
    BOOL leftHidden = (leftStack && (leftStack.isHidden
                                     || logicalAlpha < 0.01
                                     || DKSmartCleanChromeIsHidden(leftStack)));
    card.hidden = hostHidden || leftHidden;
    CGFloat targetAlpha = hostHidden ? 0.0 : MIN(1.0, MAX(0.0, logicalAlpha));
    if (fabs(card.alpha - targetAlpha) > 0.005) {
        card.alpha = targetAlpha;
    }
}

static void DKInsLayoutAuthorView(AWEPlayInteractionViewController *vc, DKInstagramAuthorView *card) {
    if (!vc || !vc.isViewLoaded || !card) return;
    UIView *root = vc.view;
    CGFloat w = CGRectGetWidth(root.bounds);
    CGFloat h = CGRectGetHeight(root.bounds);
    if (w <= 40.0 || h <= 80.0) return;

    UIView *leftStack = DKInsAuthorLeftStack(vc);
    UIView *rightStack = DKInsAuthorRightStack(vc);
    UIView *bottomStack = DKInsAuthorBottomStack(vc);

    CGFloat leftX = 14.0;
    CGFloat rightEdge = w - 88.0;
    if (rightStack && !rightStack.isHidden && CGRectGetMinX(rightStack.frame) > w * 0.5) {
        rightEdge = MIN(rightEdge, CGRectGetMinX(rightStack.frame) - 8.0);
    }
    CGFloat maxW = MAX(180.0, rightEdge - leftX);

    // 底部对齐策略：
    // 1. 若存在可见底部相关栏目（related），作者卡底边与相关栏目顶边保持精确 DKProgressDockGap（8pt）；
    // 2. 否则直接对齐 DKProgressOffset 计算出的进度条正上方对称基准（progressTop - 8pt），
    //    确保进度条上方与下方间距严格一致（均为 8pt），随动态 Dock 120Hz 同步平移；
    // 3. 非首页详情流未接入 DKProgressOffset 时回落到左栈底边或安全区。
    CGFloat bottomY = h - 18.0;
    CGFloat targetBottom = NAN;
    if (bottomStack && CGRectGetMinY(bottomStack.frame) > h * 0.4 && DKInsStackHasVisibleContent(bottomStack)) {
        bottomY = CGRectGetMinY(bottomStack.frame) - (CGFloat)DKProgressDockGap;
    } else if (DKProgressOffsetAuthorTargetBottomForPage(vc, &targetBottom)
               && targetBottom > h * 0.35 && targetBottom <= h + 40.0) {
        bottomY = targetBottom;
    } else if (leftStack && !leftStack.isHidden && CGRectGetHeight(leftStack.bounds) > 4.0
               && CGRectGetMaxY(leftStack.frame) > h * 0.35 && CGRectGetMaxY(leftStack.frame) <= h + 40.0) {
        bottomY = CGRectGetMaxY(leftStack.frame);
    } else if (root.window && h >= CGRectGetHeight(root.window.bounds) - 2.0) {
        CGFloat safeBot = root.safeAreaInsets.bottom;
        if (safeBot < 1.0) safeBot = root.window.safeAreaInsets.bottom;
        bottomY = h - safeBot - 78.0;
    }

    DKInsSyncCardHostVisibility(vc, card, leftStack);

    CGFloat cardH = [card preferredHeightForWidth:maxW];
    CGFloat y = MAX(120.0, bottomY - cardH);
    CGRect target = CGRectMake(leftX, floor(y), floor(maxW), ceil(cardH));
    if (!CGRectEqualToRect(card.frame, target)) {
        card.frame = target;
    }
}

void DKInstagramAuthorSyncLayoutForPage(UIViewController *page) {
    if (!DKInstagramAuthorOverlayActive() || ![page isKindOfClass:%c(AWEPlayInteractionViewController)]) return;
    AWEPlayInteractionViewController *vc = (AWEPlayInteractionViewController *)page;
    DKInstagramAuthorView *card = objc_getAssociatedObject(vc, &kDKInsAuthorViewKey);
    if (card) DKInsLayoutAuthorView(vc, card);
}

static void DKInsPopulateAuthorView(AWEPlayInteractionViewController *vc, DKInstagramAuthorView *card) {
    if (!vc || !card) return;
    DKInsAuthorSnapshot *snap = DKInsReadAuthorSnapshot(vc);
    card.showFollowButton = DKInstagramShowsFollowButton();
    [card configureWithAwemeID:snap.awemeID
                    authorName:snap.authorName
                   avatarImage:snap.liveAvatarImage
                     avatarURL:snap.avatarURL
                  followStatus:snap.followStatus
                  isSelfAuthor:snap.isSelfAuthor
                    musicTitle:snap.musicTitle
                   captionText:snap.captionText];
}

static void DKInsSyncAuthorOverlay(AWEPlayInteractionViewController *vc, BOOL reloadData) {
    if (!vc || !vc.isViewLoaded) return;
    UIView *root = vc.view;
    if (root.window && root.window.windowLevel != UIWindowLevelNormal) return;

    if (!gInsAuthorVCs) gInsAuthorVCs = [NSHashTable weakObjectsHashTable];
    [gInsAuthorVCs addObject:vc];

    UIView *leftStack = DKInsAuthorLeftStack(vc);
    DKInstagramAuthorView *card = objc_getAssociatedObject(vc, &kDKInsAuthorViewKey);
    BOOL active = DKInstagramAuthorOverlayActive();

    if (!active) {
        if (leftStack) {
            DKInsRestoreLeftStack(leftStack);
            [gInsSuppressedLeftStacks removeObject:leftStack];
        }
        if (card) {
            [card removeFromSuperview];
            objc_setAssociatedObject(vc, &kDKInsAuthorViewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    if (leftStack) {
        if (!gInsSuppressedLeftStacks) gInsSuppressedLeftStacks = [NSHashTable weakObjectsHashTable];
        [gInsSuppressedLeftStacks addObject:leftStack];
        DKInsWeakAuthorOwnerBox *box = objc_getAssociatedObject(leftStack, &kDKInsLeftStackOwnerVCKey);
        if (!box || box.vc != vc) {
            box = [DKInsWeakAuthorOwnerBox new];
            box.vc = vc;
            objc_setAssociatedObject(leftStack, &kDKInsLeftStackOwnerVCKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        // 使用合成层加法透明持稳，完全不修改 leftStack.alpha，杜绝二倍速/评论关合时的原生字闪现，
        // 同时让 leftStack.alpha 真实反映宿主自身的淡入淡出（二倍速、评论、清屏）以便作者卡同频同步。
        DKAdjustPresentationAlphaForOwner(leftStack, kDKInsAuthorOwner, 1.0);
        DKInsApplyLeftStackOpacityHold(leftStack, YES);
        DKSmartCleanSetPassthroughForOwner(leftStack, kDKInsAuthorOwner, YES);
    }

    BOOL created = NO;
    if (!card) {
        card = [[DKInstagramAuthorView alloc] initWithFrame:CGRectZero];
        __weak AWEPlayInteractionViewController *weakVC = vc;
        __weak DKInstagramAuthorView *weakCard = card;
        card.onTapAuthor = ^{
            AWEPlayInteractionViewController *sVC = weakVC;
            if (sVC) DKInsOpenAuthorProfile(sVC);
        };
        card.onTapMusic = ^{
            AWEPlayInteractionViewController *sVC = weakVC;
            if (sVC) DKInsOpenMusicDetail(sVC);
        };
        card.onTapFollow = ^(BOOL currentlyFollowed) {
            AWEPlayInteractionViewController *sVC = weakVC;
            if (!sVC) return;
            BOOL ok = DKInsTriggerFollowToggle(sVC, currentlyFollowed);
            if (!ok) return;
            // 延迟从真实作者模型回读最新关注状态（绝不只假改按钮文字；若网络失败则自然保持真实原状态）
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                AWEPlayInteractionViewController *rVC = weakVC;
                DKInstagramAuthorView *rCard = weakCard;
                if (!rVC || !rCard) return;
                DKInsAuthorSnapshot *s = DKInsReadAuthorSnapshot(rVC);
                [rCard updateFollowStatus:s.followStatus isSelfAuthor:s.isSelfAuthor];
            });
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.80 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                AWEPlayInteractionViewController *rVC = weakVC;
                DKInstagramAuthorView *rCard = weakCard;
                if (!rVC || !rCard) return;
                DKInsAuthorSnapshot *s = DKInsReadAuthorSnapshot(rVC);
                [rCard updateFollowStatus:s.followStatus isSelfAuthor:s.isSelfAuthor];
            });
        };
        card.onToggleExpanded = ^(__unused BOOL expanded) {
            AWEPlayInteractionViewController *sVC = weakVC;
            DKInstagramAuthorView *sCard = weakCard;
            if (sVC && sCard) DKInsLayoutAuthorView(sVC, sCard);
        };
        objc_setAssociatedObject(vc, &kDKInsAuthorViewKey, card, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        created = YES;
    }

    card.showFollowButton = DKInstagramShowsFollowButton();

    if (card.superview != root) {
        [root addSubview:card];
    } else if (root.subviews.lastObject != card) {
        // 保持位于原生进度条容器之上（作者区底部始终在进度条之上，不会阻挡进度条拖动）
        [root bringSubviewToFront:card];
    }

    if (created || reloadData) {
        DKInsPopulateAuthorView(vc, card);
    } else {
        // 晚到的原生头像解码完成后立即补充注入
        DKInsAuthorSnapshot *snap = DKInsReadAuthorSnapshot(vc);
        if (snap.liveAvatarImage) [card updateAvatarImage:snap.liveAvatarImage];
        if (snap.followStatus != card.followStatus) {
            [card updateFollowStatus:snap.followStatus isSelfAuthor:snap.isSelfAuthor];
        }
    }
    DKInsLayoutAuthorView(vc, card);
}

void DKInstagramAuthorOverlayRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInstagramAuthorOverlayRefresh(); });
        return;
    }
    if (!DKInstagramAuthorOverlayActive()) {
        for (UIView *stack in gInsSuppressedLeftStacks.allObjects) {
            DKInsRestoreLeftStack(stack);
        }
        [gInsSuppressedLeftStacks removeAllObjects];
    }
    for (AWEPlayInteractionViewController *vc in gInsAuthorVCs.allObjects) {
        DKInsSyncAuthorOverlay(vc, YES);
    }
}

#pragma mark - Hooks

// 拦截原生左栈透明度/显隐变化：无论抖音在二倍速、评论区开合或清屏时怎么重设 leftContainerView.alpha，
// 合成层抑制动画始终保持挂载（零一闪而过、零叠字），同时将宿主动画同步镜像给 INS 作者卡。
%hook AWEElementStackView

- (void)setAlpha:(CGFloat)alpha {
    %orig;
    if (!DKInstagramAuthorOverlayActive()) return;
    DKInsWeakAuthorOwnerBox *box = objc_getAssociatedObject(self, &kDKInsLeftStackOwnerVCKey);
    AWEPlayInteractionViewController *vc = box.vc;
    if (!vc) return;
    DKInsApplyLeftStackOpacityHold(self, YES);
    DKInstagramAuthorView *card = objc_getAssociatedObject(vc, &kDKInsAuthorViewKey);
    if (card) DKInsSyncCardHostVisibility(vc, card, self);
}

- (void)setHidden:(BOOL)hidden {
    %orig;
    if (!DKInstagramAuthorOverlayActive()) return;
    DKInsWeakAuthorOwnerBox *box = objc_getAssociatedObject(self, &kDKInsLeftStackOwnerVCKey);
    AWEPlayInteractionViewController *vc = box.vc;
    if (!vc) return;
    DKInsApplyLeftStackOpacityHold(self, YES);
    DKInstagramAuthorView *card = objc_getAssociatedObject(vc, &kDKInsAuthorViewKey);
    if (card) DKInsSyncCardHostVisibility(vc, card, self);
}

- (void)didMoveToWindow {
    %orig;
    if (!DKInstagramAuthorOverlayActive()) return;
    DKInsWeakAuthorOwnerBox *box = objc_getAssociatedObject(self, &kDKInsLeftStackOwnerVCKey);
    AWEPlayInteractionViewController *vc = box.vc;
    if (!vc) return;
    DKInsApplyLeftStackOpacityHold(self, YES);
    DKInstagramAuthorView *card = objc_getAssociatedObject(vc, &kDKInsAuthorViewKey);
    if (card) DKInsSyncCardHostVisibility(vc, card, self);
}

%end

%hook AWEPlayInteractionViewController

- (void)setModel:(id)model {
    %orig;
    DKInsSyncAuthorOverlay(self, YES);
}

- (void)willDisplay {
    %orig;
    DKInsSyncAuthorOverlay(self, YES);
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKInsSyncAuthorOverlay(self, NO);
}

- (void)viewDidLayoutSubviews {
    %orig;
    DKInsSyncAuthorOverlay(self, NO);
}

- (void)didDisplay {
    %orig;
    DKInsSyncAuthorOverlay(self, YES);
}

- (void)updateFollowStatus {
    %orig;
    if (!DKInstagramAuthorOverlayActive()) return;
    DKInstagramAuthorView *card = objc_getAssociatedObject(self, &kDKInsAuthorViewKey);
    if (!card) return;
    DKInsAuthorSnapshot *snap = DKInsReadAuthorSnapshot(self);
    [card updateFollowStatus:snap.followStatus isSelfAuthor:snap.isSelfAuthor];
}

%end

// 监听关注与取消关注全局回调，确保任何来源的关注/取关操作都能即时回写作者区按钮状态。
%group DKInsFollowSyncHooks
%hook AWEFeedTableViewController

- (void)didFinishUnFollowUser:(id)user status:(long long)status error:(id)error {
    %orig;
    if (error || !DKInstagramAuthorOverlayActive()) return;
    DKInstagramAuthorOverlayRefresh();
}

%end
%end

%group DKInsFollowDidFollowHooks
%hook AWEFeedTableViewController

- (void)didFinishFollowUser:(id)user status:(long long)status error:(id)error {
    %orig;
    if (error || !DKInstagramAuthorOverlayActive()) return;
    DKInstagramAuthorOverlayRefresh();
}

%end
%end

%ctor {
    %init;
    DKProgressOffsetRegisterSyncObserver(^(UIViewController *page) {
        DKInstagramAuthorSyncLayoutForPage(page);
    });
    Class feedCls = NSClassFromString(@"AWEFeedTableViewController");
    if (feedCls && class_getInstanceMethod(feedCls, NSSelectorFromString(@"didFinishUnFollowUser:status:error:"))) {
        %init(DKInsFollowSyncHooks);
    }
    if (feedCls && class_getInstanceMethod(feedCls, NSSelectorFromString(@"didFinishFollowUser:status:error:"))) {
        %init(DKInsFollowDidFollowHooks);
    }
}
