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
#import "DKInstagramCommentCaptionHeaderView.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKProgressDockGeometry.h"
#import "DKProgressOffset.h"
#import "DKSmartCleanChrome.h"
#import "DKViewAdjust.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"

#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>

static NSString *const kDKInsAuthorOwner = @"ins.author";
static NSString *const kDKInsRelatedOwner = @"ins.related";
static NSString *const kDKInsLeftStackOpacityHoldKey = @"DYe.insAuthorLeftHold";
static NSString *const kDKInsRelatedOpacityHoldKey = @"DYe.insRelatedHold";
static char kDKInsAuthorViewKey;
static char kDKInsAuthorBaseBottomKey;
static char kDKInsLeftStackOwnerVCKey;
static char kDKInsLeftStackMaskKey;
static char kDKInsBottomStackOwnerVCKey;
static char kDKInsRelatedBarMaskKey;
static char kDKInsRelatedCollapsedByUsKey;

@interface DKInsWeakAuthorOwnerBox : NSObject
@property (nonatomic, weak) AWEPlayInteractionViewController *vc;
@end

@implementation DKInsWeakAuthorOwnerBox
@end

static NSHashTable<AWEPlayInteractionViewController *> *gInsAuthorVCs;
static NSHashTable<UIView *> *gInsSuppressedLeftStacks;
static NSHashTable<UIView *> *gInsSuppressedBottomStacks;
static CGFloat gInsLastStableAuthorBottom = NAN;
static CGFloat gInsLastStableRootHeight = 0.0;

#pragma mark - 图四统一展开文案 + 发布日期评论区头视图会话管理

@interface DKInsCommentCaptionSession : NSObject
@property (nonatomic, copy) NSString *awemeID;
@property (nonatomic, strong) DKInsAuthorSnapshot *snapshot;
@property (nonatomic, weak) AWEPlayInteractionViewController *interactionVC;
@property (nonatomic, weak) UIScrollView *scrollView;
@property (nonatomic, assign) CFTimeInterval armedAt;
@property (nonatomic, assign) BOOL mounted;
@property (nonatomic, assign) BOOL scrolledToHeader;
@end

@implementation DKInsCommentCaptionSession
@end

static DKInsCommentCaptionSession *gInsPendingCommentSession = nil;
static char kDKInsCommentSessionKey;
static char kDKInsCommentHeaderViewKey;
static char kDKInsCommentAddedTopInsetKey;
static char kDKInsCommentNativeTopInsetKey;
static char kDKInsCommentApplyingInsetKey;

static BOOL DKInsCommentPanelUsesLightAppearance(UIView *view) {
    if (!view) return NO;
    // 检查评论容器或其父视图的真实非透明底色明度，精确适配暗黑/浅色/液态玻璃评论区。
    for (UIView *v = view; v; v = v.superview) {
        UIColor *bg = v.backgroundColor;
        if (!bg) continue;
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if ([bg getRed:&r green:&g blue:&b alpha:&a] && a >= 0.45) {
            return (0.2126 * r + 0.7152 * g + 0.0722 * b) > 0.55;
        }
        CGFloat w = 0;
        if ([bg getWhite:&w alpha:&a] && a >= 0.45) {
            return w > 0.55;
        }
    }
    UIUserInterfaceStyle st = view.window.windowScene.traitCollection.userInterfaceStyle;
    if (st == UIUserInterfaceStyleUnspecified) st = view.traitCollection.userInterfaceStyle;
    return st == UIUserInterfaceStyleLight;
}

static UIScrollView *DKInsFindPrimaryCommentScrollView(UIView *root, NSUInteger depth) {
    if (!root || depth > 10) return nil;
    Class magicCls = NSClassFromString(@"AWEListKitMagicCollectionView");
    UIScrollView *best = nil;
    CGFloat bestArea = 0.0;

    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    NSMutableArray<NSNumber *> *depths = [NSMutableArray arrayWithObject:@0];
    while (queue.count > 0) {
        UIView *cur = queue.firstObject;
        NSUInteger d = depths.firstObject.unsignedIntegerValue;
        [queue removeObjectAtIndex:0];
        [depths removeObjectAtIndex:0];

        if ([cur isKindOfClass:UIScrollView.class] && !cur.isHidden && cur.alpha > 0.01) {
            CGSize sz = cur.bounds.size;
            BOOL looksVertical = YES;
            if ([cur isKindOfClass:UICollectionView.class]) {
                UICollectionViewLayout *layout = ((UICollectionView *)cur).collectionViewLayout;
                if ([layout isKindOfClass:UICollectionViewFlowLayout.class]
                    && ((UICollectionViewFlowLayout *)layout).scrollDirection == UICollectionViewScrollDirectionHorizontal) {
                    looksVertical = NO;
                }
            }
            if (looksVertical && sz.width >= 200.0 && sz.height >= 120.0) {
                BOOL isMagic = (magicCls && [cur isKindOfClass:magicCls]);
                CGFloat score = sz.width * sz.height + (isMagic ? 1000000.0 : 0.0);
                if (score > bestArea) {
                    bestArea = score;
                    best = (UIScrollView *)cur;
                }
            }
        }
        if (d < depth) {
            for (UIView *sub in cur.subviews) {
                [queue addObject:sub];
                [depths addObject:@(d + 1)];
            }
        }
    }
    return best;
}

static void DKInsSetScrollTopInsetDelta(UIScrollView *scrollView, CGFloat newDelta, BOOL scrollToTopIfNeeded) {
    if (!scrollView) return;
    CGFloat oldDelta = [objc_getAssociatedObject(scrollView, &kDKInsCommentAddedTopInsetKey) doubleValue];
    NSNumber *nativeNum = objc_getAssociatedObject(scrollView, &kDKInsCommentNativeTopInsetKey);
    CGFloat nativeTop = nativeNum ? nativeNum.doubleValue : MAX(0.0, scrollView.contentInset.top - oldDelta);
    if (fabs(oldDelta - newDelta) < 0.25 && !scrollToTopIfNeeded) return;

    UIEdgeInsets inset = scrollView.contentInset;
    inset.top = MAX(0.0, nativeTop + newDelta);

    if (newDelta > 0.25) {
        objc_setAssociatedObject(scrollView, &kDKInsCommentNativeTopInsetKey, @(nativeTop), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(scrollView, &kDKInsCommentAddedTopInsetKey, @(newDelta), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        objc_setAssociatedObject(scrollView, &kDKInsCommentNativeTopInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(scrollView, &kDKInsCommentAddedTopInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(scrollView, &kDKInsCommentApplyingInsetKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    @try {
        scrollView.contentInset = inset;
        if (scrollToTopIfNeeded && newDelta > 0.25) {
            CGFloat targetOffsetY = -scrollView.adjustedContentInset.top;
            if (scrollView.contentOffset.y > targetOffsetY + 2.0) {
                [scrollView setContentOffset:CGPointMake(scrollView.contentOffset.x, targetOffsetY) animated:NO];
            }
        }
    } @finally {
        objc_setAssociatedObject(scrollView, &kDKInsCommentApplyingInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DKInsDetachCommentCaptionHeader(UIViewController *commentVC) {
    if (!commentVC) return;
    DKInsCommentCaptionSession *session = objc_getAssociatedObject(commentVC, &kDKInsCommentSessionKey);
    DKInstagramCommentCaptionHeaderView *header = objc_getAssociatedObject(commentVC, &kDKInsCommentHeaderViewKey);
    UIScrollView *scroll = session.scrollView;
    if (scroll) {
        DKInsSetScrollTopInsetDelta(scroll, 0.0, NO);
    }
    [header removeFromSuperview];
    objc_setAssociatedObject(commentVC, &kDKInsCommentHeaderViewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(commentVC, &kDKInsCommentSessionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static NSString *DKInsCommentVCAwemeID(UIViewController *commentVC) {
    if (!commentVC) return nil;
    @try {
        id model = [commentVC valueForKey:@"model"];
        id iid = [model valueForKey:@"itemID"];
        if ([iid isKindOfClass:NSString.class] && [(NSString *)iid length] > 0) return iid;
    } @catch (__unused NSException *e) {}
    return nil;
}

static void DKInsSyncCommentCaptionHeader(UIViewController *commentVC) {
    if (!commentVC || !commentVC.isViewLoaded || !DKInstagramAuthorOverlayActive()) return;

    DKInsCommentCaptionSession *session = objc_getAssociatedObject(commentVC, &kDKInsCommentSessionKey);
    if (!session && gInsPendingCommentSession) {
        CFTimeInterval age = CACurrentMediaTime() - gInsPendingCommentSession.armedAt;
        NSString *vcItemID = DKInsCommentVCAwemeID(commentVC);
        BOOL idMatch = (!vcItemID.length || !gInsPendingCommentSession.awemeID.length
                        || [vcItemID isEqualToString:gInsPendingCommentSession.awemeID]);
        if (age >= 0.0 && age <= 3.5 && idMatch) {
            session = gInsPendingCommentSession;
            gInsPendingCommentSession = nil;
            objc_setAssociatedObject(commentVC, &kDKInsCommentSessionKey, session, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else if (age > 3.5) {
            gInsPendingCommentSession = nil;
        }
    }
    if (!session || !session.snapshot) return;

    UIScrollView *scroll = session.scrollView;
    if (!scroll || scroll.window != commentVC.view.window || CGRectGetWidth(scroll.bounds) < 200.0) {
        UIScrollView *found = DKInsFindPrimaryCommentScrollView(commentVC.view, 10);
        if (!found) return;
        if (scroll && scroll != found) {
            DKInsSetScrollTopInsetDelta(scroll, 0.0, NO);
        }
        scroll = found;
        session.scrollView = scroll;
    }

    CGFloat w = CGRectGetWidth(scroll.bounds);
    if (w < 160.0) return;

    DKInstagramCommentCaptionHeaderView *header = objc_getAssociatedObject(commentVC, &kDKInsCommentHeaderViewKey);
    if (!header) {
        header = [[DKInstagramCommentCaptionHeaderView alloc] initWithFrame:CGRectZero];
        DKInsAuthorSnapshot *snap = session.snapshot;
        header.showFollowButton = DKInstagramShowsFollowButton();
        [header configureWithAuthorName:snap.authorName
                            avatarImage:snap.liveAvatarImage
                              avatarURL:snap.avatarURL
                           followStatus:snap.followStatus
                           isSelfAuthor:snap.isSelfAuthor
                            captionText:snap.captionText
                        publishDateText:snap.publishDateText];
        __weak AWEPlayInteractionViewController *weakInter = session.interactionVC;
        __weak DKInstagramCommentCaptionHeaderView *weakHeader = header;
        __weak UIViewController *weakCommentVC = commentVC;
        header.onTapAuthor = ^{
            UIViewController *cVC = weakCommentVC;
            AWEPlayInteractionViewController *sVC = weakInter;
            if (cVC && [cVC respondsToSelector:@selector(dismissViewControllerAnimated:completion:)]) {
                [cVC dismissViewControllerAnimated:YES completion:^{
                    if (sVC) DKInsOpenAuthorProfile(sVC);
                }];
            } else if (sVC) {
                DKInsOpenAuthorProfile(sVC);
            }
        };
        header.onTapFollow = ^(BOOL currentlyFollowed) {
            AWEPlayInteractionViewController *sVC = weakInter;
            if (!sVC) return;
            if (!DKInsTriggerFollowToggle(sVC, currentlyFollowed)) return;
            void (^resync)(void) = ^{
                AWEPlayInteractionViewController *rVC = weakInter;
                DKInstagramCommentCaptionHeaderView *rHeader = weakHeader;
                if (!rVC) return;
                DKInsAuthorSnapshot *s = DKInsReadAuthorSnapshot(rVC);
                [rHeader updateFollowStatus:s.followStatus isSelfAuthor:s.isSelfAuthor];
                DKInstagramAuthorOverlayRefresh();
            };
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.24 * NSEC_PER_SEC)), dispatch_get_main_queue(), resync);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.85 * NSEC_PER_SEC)), dispatch_get_main_queue(), resync);
        };
        objc_setAssociatedObject(commentVC, &kDKInsCommentHeaderViewKey, header, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    header.lightAppearance = DKInsCommentPanelUsesLightAppearance(scroll);
    header.showFollowButton = DKInstagramShowsFollowButton();
    if (header.superview != scroll) {
        [scroll addSubview:header];
    }

    CGFloat headerH = ceil([header preferredHeightForWidth:w]);
    CGRect headerFrame = CGRectMake(0.0, -headerH, w, headerH);
    if (!CGRectEqualToRect(header.frame, headerFrame)) {
        header.frame = headerFrame;
    }

    BOOL firstMount = !session.scrolledToHeader;
    session.mounted = YES;
    session.scrolledToHeader = YES;
    DKInsSetScrollTopInsetDelta(scroll, headerH, firstMount);
}

static void DKInsOpenExpandedCaptionWithComments(AWEPlayInteractionViewController *vc) {
    if (!vc) return;
    DKInsAuthorSnapshot *snap = DKInsReadAuthorSnapshot(vc);
    if (!snap || (snap.captionText.length == 0 && snap.authorName.length == 0)) return;

    DKInsCommentCaptionSession *session = [DKInsCommentCaptionSession new];
    session.awemeID = snap.awemeID;
    session.snapshot = snap;
    session.interactionVC = vc;
    session.armedAt = CACurrentMediaTime();
    session.mounted = NO;
    session.scrolledToHeader = NO;
    gInsPendingCommentSession = session;

    BOOL opened = DKInsOpenCommentPanelForInteractionVC(vc);
    if (!opened) {
        gInsPendingCommentSession = nil;
        UIWindow *win = vc.viewIfLoaded.window;
        __weak AWEPlayInteractionViewController *weakVC = vc;
        [DKInstagramCommentCaptionHeaderView presentFallbackSheetInWindow:win
                                                               authorName:snap.authorName
                                                              avatarImage:snap.liveAvatarImage
                                                                avatarURL:snap.avatarURL
                                                             followStatus:snap.followStatus
                                                             isSelfAuthor:snap.isSelfAuthor
                                                         showFollowButton:DKInstagramShowsFollowButton()
                                                              captionText:snap.captionText
                                                          publishDateText:snap.publishDateText
                                                              onTapAuthor:^{
            AWEPlayInteractionViewController *sVC = weakVC;
            if (sVC) DKInsOpenAuthorProfile(sVC);
        } onTapFollow:^(BOOL currentlyFollowed) {
            AWEPlayInteractionViewController *sVC = weakVC;
            if (sVC) DKInsTriggerFollowToggle(sVC, currentlyFollowed);
        }];
        return;
    }

    // 兜底保护：若作品已关闭评论区导致原生评论面板未弹出，自动切换为暗色展开文案 + 日期浮层。
    __weak AWEPlayInteractionViewController *weakVC = vc;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.52 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (gInsPendingCommentSession == session && !session.mounted) {
            gInsPendingCommentSession = nil;
            AWEPlayInteractionViewController *sVC = weakVC;
            UIWindow *win = sVC.viewIfLoaded.window;
            if (!sVC || !win) return;
            [DKInstagramCommentCaptionHeaderView presentFallbackSheetInWindow:win
                                                                   authorName:snap.authorName
                                                                  avatarImage:snap.liveAvatarImage
                                                                    avatarURL:snap.avatarURL
                                                                 followStatus:snap.followStatus
                                                                 isSelfAuthor:snap.isSelfAuthor
                                                             showFollowButton:DKInstagramShowsFollowButton()
                                                                  captionText:snap.captionText
                                                              publishDateText:snap.publishDateText
                                                                  onTapAuthor:^{
                AWEPlayInteractionViewController *inner = weakVC;
                if (inner) DKInsOpenAuthorProfile(inner);
            } onTapFollow:^(BOOL currentlyFollowed) {
                AWEPlayInteractionViewController *inner = weakVC;
                if (inner) DKInsTriggerFollowToggle(inner, currentlyFollowed);
            }];
        }
    });
}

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
    if (!stack || stack.isHidden || stack.alpha <= 0.05 || CGRectGetHeight(stack.bounds) <= 4.0) return NO;
    if (objc_getAssociatedObject(stack, &kDKInsRelatedBarMaskKey) != nil) return NO;
    if ([stack isKindOfClass:UIStackView.class]) {
        for (UIView *row in ((UIStackView *)stack).arrangedSubviews) {
            if (!row.isHidden && row.alpha > 0.05 && CGRectGetHeight(row.bounds) > 4.0
                && !DKAdjustLeafIsHeldHidden(row) && !DKAdjustIsSmartCollapsed(row)) {
                return YES;
            }
        }
        return NO;
    }
    return stack.subviews.count > 0;
}

/// 模型层零透明遮罩 + 合成层加法抑制双保险：
/// 即使抖音在关闭评论区时调用 [layer removeAllAnimations] 或通过 snapshotView / renderInContext 截帧转场，
/// 模型层 0x0 零透明 mask 依然在所有渲染管线里严格保持 0% 可见，彻底杜绝原生昵称/文案/弹幕栏一闪而过！
/// 同时不修改 view.alpha，也不干扰 DKAdjustFade（独立关联键）。
static void DKInsApplyZeroMaskAndHold(UIView *view, const void *maskKey, NSString *animKey, BOOL hold) {
    if (!view) return;
    CALayer *layer = view.layer;
    if (!layer) return;
    if (hold) {
        CALayer *mask = objc_getAssociatedObject(view, maskKey);
        if (!mask) {
            mask = [CALayer layer];
            mask.frame = CGRectZero;
            mask.bounds = CGRectZero;
            mask.opacity = 0.0f;
            mask.backgroundColor = nil;
            objc_setAssociatedObject(view, maskKey, mask, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (layer.mask != mask) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            mask.frame = CGRectZero;
            mask.opacity = 0.0f;
            layer.mask = mask;
            [CATransaction commit];
        }
        if (![layer animationForKey:animKey]) {
            CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"opacity"];
            anim.fromValue = @(-1.0);
            anim.toValue = @(-1.0);
            anim.additive = YES;
            anim.duration = 0.0;
            anim.fillMode = kCAFillModeBoth;
            anim.removedOnCompletion = NO;
            [layer addAnimation:anim forKey:animKey];
        }
    } else {
        CALayer *mask = objc_getAssociatedObject(view, maskKey);
        if (mask) {
            if (layer.mask == mask) {
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                layer.mask = nil;
                [CATransaction commit];
            }
            objc_setAssociatedObject(view, maskKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [layer removeAnimationForKey:animKey];
    }
}

static void DKInsApplyLeftStackOpacityHold(UIView *leftStack, BOOL hold) {
    DKInsApplyZeroMaskAndHold(leftStack, &kDKInsLeftStackMaskKey, kDKInsLeftStackOpacityHoldKey, hold);
}

static void DKInsRestoreLeftStack(UIView *leftStack) {
    if (!leftStack) return;
    DKInsApplyLeftStackOpacityHold(leftStack, NO);
    DKAdjustPresentationAlphaForOwner(leftStack, kDKInsAuthorOwner, 1.0);
    DKSmartCleanSetPassthroughForOwner(leftStack, kDKInsAuthorOwner, NO);
    objc_setAssociatedObject(leftStack, &kDKInsLeftStackOwnerVCKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void DKInsSyncBottomRelatedBar(AWEPlayInteractionViewController *vc, UIView *bottomStack) {
    if (!bottomStack) return;
    BOOL hideRelated = DKInstagramStyleEnabled() && !DKInstagramShowsRelatedBar();
    if (hideRelated) {
        if (!gInsSuppressedBottomStacks) gInsSuppressedBottomStacks = [NSHashTable weakObjectsHashTable];
        [gInsSuppressedBottomStacks addObject:bottomStack];
        if (vc) {
            DKInsWeakAuthorOwnerBox *box = objc_getAssociatedObject(bottomStack, &kDKInsBottomStackOwnerVCKey);
            if (!box || box.vc != vc) {
                box = [DKInsWeakAuthorOwnerBox new];
                box.vc = vc;
                objc_setAssociatedObject(bottomStack, &kDKInsBottomStackOwnerVCKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
        DKInsApplyZeroMaskAndHold(bottomStack, &kDKInsRelatedBarMaskKey, kDKInsRelatedOpacityHoldKey, YES);
        DKSmartCleanSetPassthroughForOwner(bottomStack, kDKInsRelatedOwner, YES);
        NSArray<UIView *> *rows = [bottomStack isKindOfClass:UIStackView.class]
            ? ((UIStackView *)bottomStack).arrangedSubviews : bottomStack.subviews;
        for (UIView *row in rows) {
            if (!DKAdjustIsSmartCollapsed(row)) {
                objc_setAssociatedObject(row, &kDKInsRelatedCollapsedByUsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKAdjustSetSmartCollapsed(row, YES);
            }
        }
    } else {
        DKInsApplyZeroMaskAndHold(bottomStack, &kDKInsRelatedBarMaskKey, kDKInsRelatedOpacityHoldKey, NO);
        DKSmartCleanSetPassthroughForOwner(bottomStack, kDKInsRelatedOwner, NO);
        NSArray<UIView *> *rows = [bottomStack isKindOfClass:UIStackView.class]
            ? ((UIStackView *)bottomStack).arrangedSubviews : bottomStack.subviews;
        for (UIView *row in rows) {
            if ([objc_getAssociatedObject(row, &kDKInsRelatedCollapsedByUsKey) boolValue]) {
                objc_setAssociatedObject(row, &kDKInsRelatedCollapsedByUsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKAdjustSetSmartCollapsed(row, NO);
            }
        }
        objc_setAssociatedObject(bottomStack, &kDKInsBottomStackOwnerVCKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [gInsSuppressedBottomStacks removeObject:bottomStack];
    }
}

static void DKInsRestoreBottomStack(UIView *bottomStack) {
    if (!bottomStack) return;
    DKInsApplyZeroMaskAndHold(bottomStack, &kDKInsRelatedBarMaskKey, kDKInsRelatedOpacityHoldKey, NO);
    DKSmartCleanSetPassthroughForOwner(bottomStack, kDKInsRelatedOwner, NO);
    NSArray<UIView *> *rows = [bottomStack isKindOfClass:UIStackView.class]
        ? ((UIStackView *)bottomStack).arrangedSubviews : bottomStack.subviews;
    for (UIView *row in rows) {
        if ([objc_getAssociatedObject(row, &kDKInsRelatedCollapsedByUsKey) boolValue]) {
            objc_setAssociatedObject(row, &kDKInsRelatedCollapsedByUsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            DKAdjustSetSmartCollapsed(row, NO);
        }
    }
    objc_setAssociatedObject(bottomStack, &kDKInsBottomStackOwnerVCKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void DKInsSyncCardHostVisibility(AWEPlayInteractionViewController *vc,
                                        DKInstagramAuthorView *card,
                                        UIView *leftStack) {
    if (!vc || !vc.isViewLoaded || !card) return;
    UIView *root = vc.view;
    BOOL hostHidden = root.isHidden || root.alpha < 0.05;
    CGFloat logicalAlpha = leftStack ? DKAdjustLayoutAlpha(leftStack) : 1.0;
    if (leftStack && leftStack.alpha < logicalAlpha) logicalAlpha = leftStack.alpha;
    // 切换上下视频时抖音复用池可能短暂将未展示完的 leftStack 置为 hidden/alpha=0 一帧；
    // 仅在宿主主动清屏或根视图不可见时跟随隐藏，避免翻页瞬间整个左下角作者区闪一下！
    BOOL smartHidden = (leftStack && DKSmartCleanChromeIsHidden(leftStack));
    BOOL leftHidden = smartHidden || (leftStack && leftStack.isHidden && logicalAlpha < 0.01);
    card.hidden = hostHidden || leftHidden;
    CGFloat targetAlpha = (hostHidden || smartHidden) ? 0.0 : (logicalAlpha < 0.01 && !leftStack.isHidden ? 1.0 : MIN(1.0, MAX(0.0, logicalAlpha)));
    if (fabs(card.alpha - targetAlpha) > 0.005) {
        card.alpha = targetAlpha;
    }
}

static void DKInsLayoutAuthorView(AWEPlayInteractionViewController *vc,
                                  DKInstagramAuthorView *card,
                                  BOOL allowFrameUpdate) {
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
    if (rightStack && !rightStack.isHidden) {
        CGRect rightRest = DKAdjustLayoutFrame(rightStack);
        if (CGRectGetMinX(rightRest) > w * 0.5) {
            rightEdge = MIN(rightEdge, CGRectGetMinX(rightRest) - 8.0);
        }
    }
    CGFloat maxW = floor(MAX(180.0, rightEdge - leftX));

    // 底部对齐策略（全程亚像素连续，零 floor(y) 1pt 台阶抖动）：
    // 1. 若用户开启底部相关搜索栏且该栏存在可见内容，精确贴合其可视顶边上方 8pt；
    // 2. 否则直接对齐 DKProgressOffset 的对称间距基准（progressTop - 8pt），
    //    与进度条、右侧互动栏消费同一帧 GPU transform 平移，整体丝滑如一；
    // 3. 非首页详情流未接入 DKProgressOffset 时回落到左栈底边或安全区。
    CGFloat bottomY = h - 18.0;
    CGFloat targetBottom = NAN;
    if (DKInstagramShowsRelatedBar() && bottomStack && DKInsStackHasVisibleContent(bottomStack)) {
        CGRect botRest = DKAdjustLayoutFrame(bottomStack);
        CGFloat botVisMinY = CGRectGetMinY(botRest) + DKAdjustDockTranslation(bottomStack);
        if (botVisMinY > h * 0.4) {
            bottomY = botVisMinY - (CGFloat)DKProgressDockGap;
        }
    } else if (DKProgressOffsetAuthorTargetBottomForPage(vc, &targetBottom)
               && targetBottom > h * 0.35 && targetBottom <= h + 40.0) {
        bottomY = targetBottom;
        gInsLastStableAuthorBottom = targetBottom;
        gInsLastStableRootHeight = h;
    } else if (isfinite(gInsLastStableAuthorBottom) && fabs(gInsLastStableRootHeight - h) < 2.0) {
        // 预加载/刚复用 cell 在 DKProgressOffset 完成测量前沿用同屏稳态基准，彻底消除切视频时 1 帧上下跳闪！
        bottomY = gInsLastStableAuthorBottom;
    } else if (leftStack && !leftStack.isHidden && CGRectGetHeight(leftStack.bounds) > 4.0) {
        CGRect leftRest = DKAdjustLayoutFrame(leftStack);
        CGFloat leftVisMaxY = CGRectGetMaxY(leftRest) + DKAdjustDockTranslation(leftStack);
        if (leftVisMaxY > h * 0.35 && leftVisMaxY <= h + 40.0) {
            bottomY = leftVisMaxY;
        }
    } else if (root.window && h >= CGRectGetHeight(root.window.bounds) - 2.0) {
        CGFloat safeBot = root.safeAreaInsets.bottom;
        if (safeBot < 1.0) safeBot = root.window.safeAreaInsets.bottom;
        bottomY = h - safeBot - 78.0;
    }

    DKInsSyncCardHostVisibility(vc, card, leftStack);

    CGFloat cardH = ceil([card preferredHeightForWidth:maxW]);
    CGFloat clampedBottom = MAX(120.0 + cardH, bottomY);

    NSNumber *baseBottomNum = objc_getAssociatedObject(card, &kDKInsAuthorBaseBottomKey);
    CGRect restFrame = DKAdjustLayoutFrame(card);
    BOOL sizeChanged = (!baseBottomNum
                        || fabs(CGRectGetWidth(restFrame) - maxW) > 0.5
                        || fabs(CGRectGetHeight(restFrame) - cardH) > 0.5
                        || fabs(CGRectGetMinX(restFrame) - leftX) > 0.5);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (sizeChanged || (!baseBottomNum && allowFrameUpdate)) {
        DKAdjustSetDockTranslation(card, 0.0);
        CGRect targetFrame = CGRectMake(leftX, clampedBottom - cardH, maxW, cardH);
        card.frame = targetFrame;
        objc_setAssociatedObject(card, &kDKInsAuthorBaseBottomKey, @(clampedBottom), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        // 交互过程与稳态均使用纯 GPU 亚像素 transform 平移，永不触发 layoutSubviews 文本闪烁或松手跳变！
        CGFloat baseBottom = baseBottomNum.doubleValue;
        CGFloat deltaY = clampedBottom - baseBottom;
        DKAdjustSetDockTranslation(card, fabs(deltaY) < 0.001 ? 0.0 : deltaY);
    }
    [CATransaction commit];
}

void DKInstagramAuthorSyncLayoutForPage(UIViewController *page) {
    if (!DKInstagramAuthorOverlayActive() || ![page isKindOfClass:%c(AWEPlayInteractionViewController)]) return;
    AWEPlayInteractionViewController *vc = (AWEPlayInteractionViewController *)page;
    DKInstagramAuthorView *card = objc_getAssociatedObject(vc, &kDKInsAuthorViewKey);
    if (card) DKInsLayoutAuthorView(vc, card, NO);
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
    UIView *bottomStack = DKInsAuthorBottomStack(vc);
    DKInsSyncBottomRelatedBar(vc, bottomStack);

    DKInstagramAuthorView *card = objc_getAssociatedObject(vc, &kDKInsAuthorViewKey);
    BOOL active = DKInstagramAuthorOverlayActive();

    if (!active) {
        if (leftStack) {
            DKInsRestoreLeftStack(leftStack);
            [gInsSuppressedLeftStacks removeObject:leftStack];
        }
        if (card) {
            DKAdjustSetDockTranslation(card, 0.0);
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
        // 模型层零透明 mask + 合成层加法抑制：绝不修改 leftStack.alpha，
        // 彻底杜绝评论区关闭/二倍速/转场截帧时的原生昵称/文案闪现，同时保持宿主淡入淡出同步镜像给作者卡。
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
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                AWEPlayInteractionViewController *rVC = weakVC;
                DKInstagramAuthorView *rCard = weakCard;
                if (!rVC || !rCard) return;
                DKInsAuthorSnapshot *s = DKInsReadAuthorSnapshot(rVC);
                [rCard updateFollowStatus:s.followStatus isSelfAuthor:s.isSelfAuthor];
            });
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.85 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                AWEPlayInteractionViewController *rVC = weakVC;
                DKInstagramAuthorView *rCard = weakCard;
                if (!rVC || !rCard) return;
                DKInsAuthorSnapshot *s = DKInsReadAuthorSnapshot(rVC);
                [rCard updateFollowStatus:s.followStatus isSelfAuthor:s.isSelfAuthor];
            });
        };
        card.onTapExpandCaption = ^{
            AWEPlayInteractionViewController *sVC = weakVC;
            if (sVC) DKInsOpenExpandedCaptionWithComments(sVC);
        };
        card.onToggleExpanded = ^(__unused BOOL expanded) {
            AWEPlayInteractionViewController *sVC = weakVC;
            DKInstagramAuthorView *sCard = weakCard;
            if (sVC && sCard) DKInsLayoutAuthorView(sVC, sCard, YES);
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
    DKInsLayoutAuthorView(vc, card, created || reloadData);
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
    if (DKInstagramShowsRelatedBar()) {
        for (UIView *stack in gInsSuppressedBottomStacks.allObjects) {
            DKInsRestoreBottomStack(stack);
        }
        [gInsSuppressedBottomStacks removeAllObjects];
    }
    for (AWEPlayInteractionViewController *vc in gInsAuthorVCs.allObjects) {
        DKInsSyncAuthorOverlay(vc, YES);
    }
}

#pragma mark - Hooks

static void DKInsReassertStackGuards(UIView *stack) {
    DKInsWeakAuthorOwnerBox *leftBox = objc_getAssociatedObject(stack, &kDKInsLeftStackOwnerVCKey);
    if (leftBox.vc && DKInstagramAuthorOverlayActive()) {
        DKInsApplyLeftStackOpacityHold(stack, YES);
        DKInstagramAuthorView *card = objc_getAssociatedObject(leftBox.vc, &kDKInsAuthorViewKey);
        if (card) DKInsSyncCardHostVisibility(leftBox.vc, card, stack);
    }
    DKInsWeakAuthorOwnerBox *botBox = objc_getAssociatedObject(stack, &kDKInsBottomStackOwnerVCKey);
    if (botBox.vc && DKInstagramStyleEnabled() && !DKInstagramShowsRelatedBar()) {
        DKInsSyncBottomRelatedBar(botBox.vc, stack);
    }
}

// 拦截原生左栈与底部相关搜索栏透明度/显隐/重排：无论抖音在二倍速、评论区开合、重建容器或清屏时怎么重设，
// 模型层零透明 mask 始终牢牢锁定（零帧闪现、零叠字），同时将宿主动画同步镜像给 INS 作者卡。
%hook AWEElementStackView

- (void)setAlpha:(CGFloat)alpha {
    %orig;
    DKInsReassertStackGuards(self);
}

- (void)setHidden:(BOOL)hidden {
    %orig;
    DKInsReassertStackGuards(self);
}

- (void)layoutSubviews {
    %orig;
    DKInsReassertStackGuards(self);
}

- (void)didMoveToWindow {
    %orig;
    DKInsReassertStackGuards(self);
}

- (void)didAddSubview:(UIView *)subview {
    %orig;
    DKInsReassertStackGuards(self);
}

%end

static void DKInsPreMaskStacksBeforeHostUpdate(AWEPlayInteractionViewController *vc) {
    if (!vc || !vc.isViewLoaded || !DKInstagramAuthorOverlayActive()) return;
    UIView *leftStack = DKInsAuthorLeftStack(vc);
    if (leftStack) {
        DKInsApplyLeftStackOpacityHold(leftStack, YES);
    }
    UIView *bottomStack = DKInsAuthorBottomStack(vc);
    if (bottomStack && !DKInstagramShowsRelatedBar()) {
        DKInsApplyZeroMaskAndHold(bottomStack, &kDKInsRelatedBarMaskKey, kDKInsRelatedOpacityHoldKey, YES);
    }
}

%hook AWEPlayInteractionViewController

- (void)setModel:(id)model {
    DKInsPreMaskStacksBeforeHostUpdate(self);
    %orig;
    DKInsSyncAuthorOverlay(self, YES);
}

- (void)willDisplay {
    DKInsPreMaskStacksBeforeHostUpdate(self);
    %orig;
    DKInsSyncAuthorOverlay(self, YES);
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKInsSyncAuthorOverlay(self, NO);
}

- (void)viewDidAppear:(BOOL)animated {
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

// 抖音评论区关闭与容器显隐/重建生命周期专项护航（动态检测 selector 挂载，全版本零崩溃）：
%group DKInsCommentDismissHook
%hook AWEPlayInteractionViewController
- (void)commentVCDidDismiss {
    DKInsSyncAuthorOverlay(self, NO);
    %orig;
    DKInsSyncAuthorOverlay(self, NO);
}
%end
%end

%group DKInsHideLeftHook
%hook AWEPlayInteractionViewController
- (void)hideLeftContainer:(BOOL)hide animated:(BOOL)animated {
    %orig;
    DKInsSyncAuthorOverlay(self, NO);
}
%end
%end

%group DKInsHideBottomHook
%hook AWEPlayInteractionViewController
- (void)hideBottomContainer:(BOOL)hide animated:(BOOL)animated {
    %orig;
    DKInsSyncAuthorOverlay(self, NO);
}
%end
%end

%group DKInsAnimateLeftBottomHook
%hook AWEPlayInteractionViewController
- (void)animateLeftBottomByXOffset:(double)x yOffset:(double)y alpha:(double)alpha {
    %orig;
    DKInsSyncAuthorOverlay(self, NO);
}
%end
%end

%group DKInsRebuildLeftHook
%hook AWEPlayInteractionViewController
- (void)rebuildLeftContainer {
    %orig;
    DKInsSyncAuthorOverlay(self, NO);
}
%end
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

// 图四：Instagram 展开文案 + 发布日期挂载到真实原生评论区列表顶部（随评论流自然滚动，关闭无痕清理）
%group DKInsCommentCaptionHooks
%hook AWECommentContainerViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKInsSyncCommentCaptionHeader(self);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    DKInsSyncCommentCaptionHeader(self);
}

- (void)viewDidLayoutSubviews {
    %orig;
    DKInsSyncCommentCaptionHeader(self);
}

- (void)viewDidDisappear:(BOOL)animated {
    DKInsDetachCommentCaptionHeader(self);
    %orig;
}

%end
%end

%group DKInsCommentListInsetHooks
%hook AWEListKitMagicCollectionView

- (void)setContentInset:(UIEdgeInsets)contentInset {
    if ([objc_getAssociatedObject(self, &kDKInsCommentApplyingInsetKey) boolValue]) {
        %orig;
        return;
    }
    NSNumber *deltaNum = objc_getAssociatedObject(self, &kDKInsCommentAddedTopInsetKey);
    if (deltaNum && deltaNum.doubleValue > 0.25) {
        CGFloat delta = deltaNum.doubleValue;
        NSNumber *nativeNum = objc_getAssociatedObject(self, &kDKInsCommentNativeTopInsetKey);
        CGFloat nativeTop = nativeNum ? nativeNum.doubleValue : 0.0;
        // 避免与 DKCommentBottomBar 等只改 bottom 的兄弟 hook 二次叠加 top；仅在宿主将 top 重置回原值时补回 delta。
        if (contentInset.top < nativeTop + delta - 0.5) {
            objc_setAssociatedObject(self, &kDKInsCommentNativeTopInsetKey, @(contentInset.top), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            contentInset.top += delta;
        }
    }
    %orig(contentInset);
}

%end
%end

%ctor {
    %init;
    DKProgressOffsetRegisterSyncObserver(^(UIViewController *page) {
        DKInstagramAuthorSyncLayoutForPage(page);
    });
    if (NSClassFromString(@"AWECommentContainerViewController")) {
        %init(DKInsCommentCaptionHooks);
    }
    if (NSClassFromString(@"AWEListKitMagicCollectionView")) {
        %init(DKInsCommentListInsetHooks);
    }
    Class interCls = NSClassFromString(@"AWEPlayInteractionViewController");
    if (interCls) {
        if (class_getInstanceMethod(interCls, NSSelectorFromString(@"commentVCDidDismiss"))) {
            %init(DKInsCommentDismissHook);
        }
        if (class_getInstanceMethod(interCls, NSSelectorFromString(@"hideLeftContainer:animated:"))) {
            %init(DKInsHideLeftHook);
        }
        if (class_getInstanceMethod(interCls, NSSelectorFromString(@"hideBottomContainer:animated:"))) {
            %init(DKInsHideBottomHook);
        }
        if (class_getInstanceMethod(interCls, NSSelectorFromString(@"animateLeftBottomByXOffset:yOffset:alpha:"))) {
            %init(DKInsAnimateLeftBottomHook);
        }
        if (class_getInstanceMethod(interCls, NSSelectorFromString(@"rebuildLeftContainer"))) {
            %init(DKInsRebuildLeftHook);
        }
    }
    Class feedCls = NSClassFromString(@"AWEFeedTableViewController");
    if (feedCls && class_getInstanceMethod(feedCls, NSSelectorFromString(@"didFinishUnFollowUser:status:error:"))) {
        %init(DKInsFollowSyncHooks);
    }
    if (feedCls && class_getInstanceMethod(feedCls, NSSelectorFromString(@"didFinishFollowUser:status:error:"))) {
        %init(DKInsFollowDidFollowHooks);
    }
}
