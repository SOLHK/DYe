//
//  DKInstagramAuthorHooks.xm
//  DYKiller / Dye
//
//  第五阶段：Instagram Reels 风格左下角作者信息区挂载与真实数据/交互绑定：
//   - 实时读取真实作者头像、用户名、关注状态（0/1/2）、当前视频真实音乐与视频文案；
//   - 真实接入点击头像/作者名跳转原生主页、点击关注/取消关注执行真实原生关注链路并回读同步、
//     点击音乐跳转真实原生音乐详情页、点击文案两行折叠/展开；
//   - 仅通过所有者独立透明度通道与穿透标记静默原生左栈，不破坏原生数据绑定与 SmartClean / 清屏模式；
//   - 关闭开关或切回「原生」后彻底移除叠加视图并无损还原原生左栈，零残留约束。
//

#import "DKInstagramStyle.h"
#import "DKInstagramAuthorView.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKProgressOffset.h"
#import "DKSmartCleanChrome.h"
#import "DKViewAdjust.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"

#import <objc/runtime.h>
#import <math.h>

static NSString *const kDKInsAuthorOwner = @"ins.author";
static char kDKInsAuthorViewKey;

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

static void DKInsRestoreLeftStack(UIView *leftStack) {
    if (!leftStack) return;
    DKAdjustPresentationAlphaForOwner(leftStack, kDKInsAuthorOwner, 1.0);
    DKSmartCleanSetPassthroughForOwner(leftStack, kDKInsAuthorOwner, NO);
}

static void DKInsLayoutAuthorView(AWEPlayInteractionViewController *vc, DKInstagramAuthorView *card) {
    if (!vc || !vc.isViewLoaded || !card) return;
    UIView *root = vc.view;
    CGFloat w = CGRectGetWidth(root.bounds);
    CGFloat h = CGRectGetHeight(root.bounds);
    if (w <= 40.0 || h <= 80.0) return;

    UIView *leftStack = DKInsAuthorLeftStack(vc);
    UIView *rightStack = DKInsAuthorRightStack(vc);

    CGFloat leftX = 14.0;
    CGFloat rightEdge = w - 88.0;
    if (rightStack && !rightStack.isHidden && CGRectGetMinX(rightStack.frame) > w * 0.5) {
        rightEdge = MIN(rightEdge, CGRectGetMinX(rightStack.frame) - 8.0);
    }
    CGFloat maxW = MAX(180.0, rightEdge - leftX);

    // 底部基准与原生左栈贴齐（自动避让进度条与底部相关栏目），若左栈尚未布局则贴近容器底边。
    // 注意：leftStack.frame 已包含 DKProgressOffset 施加的 Dock 位移，因此作者卡可随动态 Dock 同步平移。
    CGFloat bottomY = h - 18.0;
    if (leftStack && !leftStack.isHidden && CGRectGetHeight(leftStack.bounds) > 4.0
        && CGRectGetMaxY(leftStack.frame) > h * 0.35 && CGRectGetMaxY(leftStack.frame) <= h + 40.0) {
        bottomY = CGRectGetMaxY(leftStack.frame) - 4.0;
    } else if (root.window && h >= CGRectGetHeight(root.window.bounds) - 2.0) {
        CGFloat safeBot = root.safeAreaInsets.bottom;
        if (safeBot < 1.0) safeBot = root.window.safeAreaInsets.bottom;
        bottomY = h - safeBot - 78.0;
    }

    // 与智能纯净模式 / 清屏模式保持完全同步：
    // 必须读取 DKAdjustLayoutAlpha(leftStack)（原生逻辑透明度），绝不能读原始 leftStack.alpha，
    // 因为本模块自身通过 DKAdjustPresentationAlphaForOwner(leftStack, kDKInsAuthorOwner, 0.0) 将其置零！
    BOOL hostHidden = root.isHidden || root.alpha < 0.05;
    BOOL leftHidden = (leftStack && (leftStack.isHidden
                                     || DKAdjustLayoutAlpha(leftStack) < 0.05
                                     || DKSmartCleanChromeIsHidden(leftStack)));
    card.hidden = hostHidden || leftHidden;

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
        DKAdjustPresentationAlphaForOwner(leftStack, kDKInsAuthorOwner, 0.0);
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

%hook AWEPlayInteractionViewController

- (void)setModel:(id)model {
    %orig;
    DKInsSyncAuthorOverlay(self, YES);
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

// 监听取消关注全局回调，确保任何来源的取关操作都能即时回写作者区按钮状态。
%group DKInsFollowSyncHooks
%hook AWEFeedTableViewController

- (void)didFinishUnFollowUser:(id)user status:(long long)status error:(id)error {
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
}
