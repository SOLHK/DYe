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

#import "DKFeedLifecycle.h"
#import "DKInstagramStyle.h"
#import "DKCommentGlass.h"
#import "DKCommentHeaderClean.h"
#import "DKInstagramAuthorView.h"
#import "DKInstagramCommentCaptionHeaderView.h"
#import "DKPublishInfo.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKProgressDockGeometry.h"
#import "DKPlaybackCleanRules.h"
#import "DKKeys.h"
#import "DKProgressOffset.h"
#import "DKRefreshRateCoordinator.h"
#import "DKVideoFeedTable.h"
#import "DKVideoSwitchSpeed.h"
#import "DKSmartCleanChrome.h"
#import "DKVideoFullscreen.h"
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
static char kDKInsAuthorProgressAnchorKey;
static char kDKInsLeftStackOwnerVCKey;
static char kDKInsLeftStackMaskKey;
static char kDKInsBottomStackOwnerVCKey;
static char kDKInsRelatedBarMaskKey;
static char kDKInsRelatedCollapsedByUsKey;
static char kDKInsHostTempHiddenKey;
static char kDKInsLastLaidOutRootSizeKey;

@interface DKInsWeakAuthorOwnerBox : NSObject
@property (nonatomic, weak) AWEPlayInteractionViewController *vc;
@end

@implementation DKInsWeakAuthorOwnerBox
@end

static NSHashTable<AWEPlayInteractionViewController *> *gInsAuthorVCs;
static NSHashTable<UIView *> *gInsSuppressedLeftStacks;
static NSHashTable<UIView *> *gInsSuppressedBottomStacks;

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
static NSHashTable<UIViewController *> *gInsActiveCommentVCs = nil;
static char kDKInsCommentSessionKey;
static char kDKInsCommentHeaderViewKey;
static char kDKInsCommentAddedTopInsetKey;
static char kDKInsCommentNativeTopInsetKey;
static char kDKInsCommentApplyingInsetKey;
static char kDKInsCommentApplyingOffsetKey;
static char kDKInsCommentScrollHeaderRefKey;
static char kDKInsCommentScrollOwnerVCKey;
static char kDKInsCommentCachedLightKey;
static char kDKInsCommentCachedStyleKey;
static char kDKInsCommentChromeWidthKey;
static char kDKInsCommentGrabberKey;
static char kDKInsCommentOrigRadiusKey;
static char kDKInsCommentOrigCurveKey;
static char kDKInsCommentOrigMaskedCornersKey;
static char kDKInsCommentOrigMasksToBoundsKey;
static char kDKInsCommentCornerAppliedKey;

static NSString *const kDKInsCommentInnerVCClass =
    @"AWECommentPanelContainerSwiftImpl.CommentContainerInnerViewController";
static NSString *const kDKInsCommentInputContainerClass =
    @"AWECommentInputViewSwiftImpl.CommentInputContainerView";
static NSString *const kDKInsCommentCloseBarClass =
    @"AWECommentPanelContainerSwiftImpl.CommentVCHeaderCloseBar";
static const CGFloat kDKInsCommentSheetCornerRadius = 30.0;

static BOOL DKInsExtractNeutralLuminance(UIColor *color, UITraitCollection *traits, CGFloat *lumOut) {
    if (!color) return NO;
    UIColor *resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if ([resolved getRed:&r green:&g blue:&b alpha:&a]) {
        if (a < 0.45) return NO;
        CGFloat mx = MAX(r, MAX(g, b));
        CGFloat mn = MIN(r, MIN(g, b));
        CGFloat chroma = mx - mn;
        CGFloat sat = (mx > 1e-4) ? (chroma / mx) : 0.0;
        if (chroma > 0.14 && sat > 0.38) return NO; // 跳过彩色高亮徽标/蓝色搜索词，同时正确识别抖音 #161823 主黑墨色
        if (lumOut) *lumOut = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        return YES;
    }
    CGFloat w = 0;
    if ([resolved getWhite:&w alpha:&a]) {
        if (a < 0.45) return NO;
        if (lumOut) *lumOut = w;
        return YES;
    }
    return NO;
}

static BOOL DKInsCommentPanelUsesLightAppearance(UIView *commentRoot, UIView *scroll) {
    // 0. 评论区液态玻璃开启时，玻璃背景直接跟随系统深浅外观，展开文案头必须与玻璃深浅严格反色对齐：
    //    暗色玻璃 → 恒为深色模式（白字），浅色玻璃 → 恒为浅色模式（黑字）。
    UIUserInterfaceStyle glassStyle = DKCommentGlassEffectiveStyle();
    if (glassStyle == UIUserInterfaceStyleDark) return NO;
    if (glassStyle == UIUserInterfaceStyleLight) return YES;

    UIView *scope = commentRoot ?: scroll;
    if (!scope) return YES;

    // 1. 最可靠判据：采样评论面板内抖音原生文字的实际墨色（液态玻璃下背景被清透明，且 windowScene 可能是深色但抖音评论本身是浅色黑字！）
    NSUInteger darkInkCount = 0;
    NSUInteger lightInkCount = 0;
    UITraitCollection *traits = scope.traitCollection;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:scope];
    NSUInteger visited = 0;
    for (NSUInteger cursor = 0; cursor < queue.count && visited < 220 && (darkInkCount + lightInkCount) < 12; ++cursor) {
        UIView *cur = queue[cursor];
        visited++;
        if (!cur || cur.isHidden || cur.alpha < 0.05) continue;
        if ([cur isKindOfClass:DKInstagramCommentCaptionHeaderView.class]) continue;

        UIColor *ink = nil;
        if ([cur isKindOfClass:UILabel.class]) {
            UILabel *lbl = (UILabel *)cur;
            if (lbl.text.length > 0) ink = lbl.textColor;
            else if (lbl.attributedText.length > 0) {
                ink = [lbl.attributedText attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL];
            }
        } else if ([cur respondsToSelector:@selector(attributedText)]) {
            @try {
                id attr = [cur valueForKey:@"attributedText"];
                if ([attr isKindOfClass:NSAttributedString.class] && [(NSAttributedString *)attr length] > 0) {
                    ink = [(NSAttributedString *)attr attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL];
                }
            } @catch (__unused NSException *e) {}
        }
        if (ink) {
            CGFloat lum = 0.5;
            if (DKInsExtractNeutralLuminance(ink, traits, &lum)) {
                if (lum < 0.42) darkInkCount++;
                else if (lum > 0.68) lightInkCount++;
            }
        }
        for (UIView *sub in cur.subviews) {
            [queue addObject:sub];
        }
    }
    if (darkInkCount > 0 || lightInkCount > 0) {
        return darkInkCount >= lightInkCount;
    }

    // 2. 次选：仅在评论面板内部检查不透明底色（止步于 commentRoot，绝不向上爬到暗色视频流）
    for (UIView *v = scroll ?: scope; v; v = v.superview) {
        UIColor *bg = v.backgroundColor;
        if (bg) {
            CGFloat r = 0, g = 0, b = 0, a = 0;
            if ([bg getRed:&r green:&g blue:&b alpha:&a] && a >= 0.45) {
                return (0.2126 * r + 0.7152 * g + 0.0722 * b) > 0.50;
            }
            CGFloat w = 0;
            if ([bg getWhite:&w alpha:&a] && a >= 0.45) {
                return w > 0.50;
            }
        }
        if (v == commentRoot) break;
    }

    // 3. 兜底：统一走全局「深浅色外观跟随」（跟随系统 / 跟随抖音）
    return DKPluginInterfaceStyle(scope) != UIUserInterfaceStyleDark;
}

static UIView *DKInsCommentInnerPanelView(UIViewController *commentVC) {
    if (!commentVC || !commentVC.isViewLoaded) return nil;
    UIViewController *inner = DKChildControllerNamed(commentVC, kDKInsCommentInnerVCClass);
    if (inner.isViewLoaded && inner.view) return inner.view;
    return nil;
}

static UIView *DKInsCommentInputContainerView(UIViewController *commentVC) {
    if (!commentVC || !commentVC.isViewLoaded) return nil;
    Class cls = NSClassFromString(kDKInsCommentInputContainerClass);
    if (!cls) return nil;
    for (UIView *sub in commentVC.view.subviews) {
        if ([sub isKindOfClass:cls]) return sub;
    }
    return nil;
}

static BOOL DKInsDismissNativeCommentPanel(UIViewController *commentVC) {
    if (!commentVC) return NO;
    UIView *root = commentVC.viewIfLoaded;
    // 0. 优先命中抖音 41.2+ 直挂在 CommentContainerInnerViewController.view 上的关闭按钮（CommentInteractionBaseButton）
    UIView *innerPanel = DKInsCommentInnerPanelView(commentVC);
    if (innerPanel) {
        for (UIView *sub in innerPanel.subviews) {
            if (![sub isKindOfClass:UIControl.class]) continue;
            NSString *a11y = (sub.accessibilityLabel ?: @"").lowercaseString;
            if ([a11y containsString:@"关闭"] || [a11y containsString:@"close"]) {
                if (DKInsInvokeNativeTapOnView(sub)) return YES;
            }
        }
    }
    // 1. 兼容旧版：命中抖音原生评论关闭栏 CommentVCHeaderCloseBar 内的关闭按钮（同步触发原生退场与视频恢复）
    Class closeBarCls = NSClassFromString(kDKInsCommentCloseBarClass);
    if (closeBarCls && root) {
        NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:root];
        UIView *closeBar = nil;
        NSUInteger visited = 0;
        for (NSUInteger cursor = 0; cursor < q.count && visited < 180; ++cursor) {
            UIView *cur = q[cursor];
            visited++;
            if ([cur isKindOfClass:closeBarCls]) { closeBar = cur; break; }
            for (UIView *s in cur.subviews) [q addObject:s];
        }
        if (closeBar) {
            UIButton *bestCloseBtn = nil;
            CGFloat bestMaxX = -1.0;
            NSMutableArray<UIView *> *bq = [NSMutableArray arrayWithObject:closeBar];
            for (NSUInteger cursor = 0; cursor < bq.count; ++cursor) {
                UIView *cur = bq[cursor];
                // 即使开启「隐藏评论区关闭按钮」将 × 隐藏，仍允许顶部下拉白条触发该原生关闭按钮！
                if ([cur isKindOfClass:UIButton.class]) {
                    UIButton *b = (UIButton *)cur;
                    NSString *a11y = (b.accessibilityLabel ?: @"").lowercaseString;
                    if ([a11y containsString:@"关闭"] || [a11y containsString:@"close"]) {
                        bestCloseBtn = b;
                        break;
                    }
                    CGRect inBar = [b convertRect:b.bounds toView:closeBar];
                    if (CGRectGetMaxX(inBar) > bestMaxX) {
                        bestMaxX = CGRectGetMaxX(inBar);
                        bestCloseBtn = b;
                    }
                }
                for (UIView *s in cur.subviews) [bq addObject:s];
            }
            if (bestCloseBtn && DKInsInvokeNativeTapOnView(bestCloseBtn)) {
                return YES;
            }
        }
    }

    // 2. 次选：调用评论控制器或内层控制器的原生关闭方法
    UIViewController *inner = DKChildControllerNamed(commentVC, kDKInsCommentInnerVCClass);
    for (id target in (inner ? @[ commentVC, inner ] : @[ commentVC ])) {
        for (NSString *selName in @[
            @"dismissWithAnimated:", @"dismissCommentVCWithAnimated:",
            @"dismiss", @"dismissCommentVC", @"closeCommentPanel", @"hideCommentView",
            @"onCloseButtonClicked:", @"closeButtonClicked:"
        ]) {
            SEL sel = NSSelectorFromString(selName);
            if (![target respondsToSelector:sel]) continue;
            NSMethodSignature *sig = [target methodSignatureForSelector:sel];
            if (!sig) continue;
            @try {
                if (sig.numberOfArguments == 2) {
                    ((void (*)(id, SEL))objc_msgSend)(target, sel);
                    return YES;
                } else if (sig.numberOfArguments == 3) {
                    char t2 = [sig getArgumentTypeAtIndex:2][0];
                    if (t2 == 'B' || t2 == 'c') {
                        ((void (*)(id, SEL, BOOL))objc_msgSend)(target, sel, YES);
                        return YES;
                    } else if (t2 == '@') {
                        ((void (*)(id, SEL, id))objc_msgSend)(target, sel, nil);
                        return YES;
                    }
                }
            } @catch (__unused NSException *e) {}
        }
    }

    // 3. 兜底：若为系统 modal 弹出则直接 dismiss
    if (commentVC.presentingViewController) {
        [commentVC dismissViewControllerAnimated:YES completion:nil];
        return YES;
    }
    return NO;
}

@interface DKInsCommentGrabberView : UIView <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIViewController *commentVC;
@property (nonatomic, weak) UIView *panelView;
@end

@implementation DKInsCommentGrabberView {
    UIView *_pillView;
    UIPanGestureRecognizer *_pan;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;
        self.userInteractionEnabled = YES;
        self.accessibilityLabel = @"下拉关闭评论区";

        _pillView = [[UIView alloc] initWithFrame:CGRectZero];
        _pillView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.90];
        _pillView.layer.cornerRadius = 2.0;
        _pillView.layer.shadowColor = UIColor.blackColor.CGColor;
        _pillView.layer.shadowOpacity = 0.28f;
        _pillView.layer.shadowRadius = 1.6;
        _pillView.layer.shadowOffset = CGSizeMake(0.0, 0.5);
        _pillView.userInteractionEnabled = NO;
        [self addSubview:_pillView];

        _pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        _pan.delegate = self;
        [self addGestureRecognizer:_pan];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    _pillView.backgroundColor = [UIColor colorWithWhite:(dark ? 1.0 : 0.16) alpha:(dark ? 0.42 : 0.26)];
    _pillView.layer.shadowOpacity = 0.0f;
    _pillView.frame = CGRectMake(floor((w - 36.0) * 0.5), 9.0, 36.0, 4.0);
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer == _pan) {
        CGPoint v = [_pan velocityInView:self.superview ?: self];
        return fabs(v.y) >= fabs(v.x) * 0.6;
    }
    return YES;
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIViewController *vc = self.commentVC;
    UIView *panel = self.panelView;
    UIView *host = vc.viewIfLoaded ?: panel.superview;
    if (!vc || !panel || !host) return;
    UIView *inputBar = DKInsCommentInputContainerView(vc);

    CGFloat ty = MAX(0.0, [pan translationInView:host].y);
    if (pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged) {
        CGAffineTransform t = CGAffineTransformMakeTranslation(0.0, ty);
        panel.transform = t;
        if (inputBar && inputBar.superview == vc.viewIfLoaded && !inputBar.isHidden) {
            inputBar.transform = t;
        }
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        CGFloat vy = [pan velocityInView:host].y;
        BOOL shouldClose = (pan.state == UIGestureRecognizerStateEnded) && (ty > 70.0 || vy > 460.0);
        if (shouldClose) {
            CGFloat drop = MAX(220.0, CGRectGetHeight(panel.bounds));
            CGFloat rem = MAX(24.0, drop - ty);
            NSTimeInterval dur = MIN(0.22, MAX(0.11, rem / MAX(780.0, vy)));
            [UIView animateWithDuration:dur delay:0.0
                                options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                             animations:^{
                CGAffineTransform t = CGAffineTransformMakeTranslation(0.0, drop);
                panel.transform = t;
                if (inputBar && inputBar.superview == vc.viewIfLoaded) inputBar.transform = t;
            } completion:^(__unused BOOL finished) {
                panel.transform = CGAffineTransformIdentity;
                if (inputBar) inputBar.transform = CGAffineTransformIdentity;
                DKInsDismissNativeCommentPanel(vc);
            }];
        } else {
            CGFloat initVel = (ty > 1.0 && vy < 0.0) ? MIN(6.0, (-vy) / ty) : 0.0;
            [UIView animateWithDuration:0.30 delay:0.0 usingSpringWithDamping:0.90 initialSpringVelocity:initVel
                                options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                             animations:^{
                panel.transform = CGAffineTransformIdentity;
                if (inputBar) inputBar.transform = CGAffineTransformIdentity;
            } completion:nil];
        }
    }
}

@end

static void DKInsRestoreCommentSheetChrome(UIViewController *commentVC) {
    if (!commentVC) return;
    DKInsCommentGrabberView *grabber = objc_getAssociatedObject(commentVC, &kDKInsCommentGrabberKey);
    if (grabber) {
        [grabber removeFromSuperview];
        objc_setAssociatedObject(commentVC, &kDKInsCommentGrabberKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIView *panel = DKInsCommentInnerPanelView(commentVC);
    if (panel) {
        if (!CGAffineTransformIsIdentity(panel.transform)) {
            panel.transform = CGAffineTransformIdentity;
        }
        objc_setAssociatedObject(panel, &kDKInsCommentCornerAppliedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    DKCommentSyncPanelContinuousTopCorners(commentVC);
    UIView *inputBar = DKInsCommentInputContainerView(commentVC);
    if (inputBar && !CGAffineTransformIsIdentity(inputBar.transform)) {
        inputBar.transform = CGAffineTransformIdentity;
    }
    DKCommentHeaderRefreshChrome();
}

static void DKInsSyncCommentSheetChrome(UIViewController *commentVC) {
    if (!commentVC || !commentVC.isViewLoaded) return;
    if (!gInsActiveCommentVCs) gInsActiveCommentVCs = [NSHashTable weakObjectsHashTable];
    [gInsActiveCommentVCs addObject:commentVC];

    UIView *panel = DKInsCommentInnerPanelView(commentVC);
    if (!panel) return;

    BOOL fullscreen = DKCommentFullPanelOnScreen();
    DKCommentSyncPanelContinuousTopCorners(commentVC);
    if (!DKInstagramStyleEnabled() || fullscreen) {
        DKInsRestoreCommentSheetChrome(commentVC);
        return;
    }

    if (!DKInstagramShowsCommentGrabber()) {
        DKInsCommentGrabberView *oldGrabber = objc_getAssociatedObject(commentVC, &kDKInsCommentGrabberKey);
        if (oldGrabber) {
            [oldGrabber removeFromSuperview];
            objc_setAssociatedObject(commentVC, &kDKInsCommentGrabberKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        DKCommentHeaderRefreshChrome();
        return;
    }

    DKInsCommentGrabberView *grabber = objc_getAssociatedObject(commentVC, &kDKInsCommentGrabberKey);
    if (!grabber) {
        grabber = [[DKInsCommentGrabberView alloc] initWithFrame:CGRectZero];
        objc_setAssociatedObject(commentVC, &kDKInsCommentGrabberKey, grabber, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    grabber.commentVC = commentVC;
    grabber.panelView = panel;
    if (grabber.superview != panel) {
        [panel addSubview:grabber];
    } else if (panel.subviews.lastObject != grabber) {
        [panel bringSubviewToFront:grabber];
    }
    CGFloat panelW = CGRectGetWidth(panel.bounds);
    BOOL widthChanged = fabs([objc_getAssociatedObject(panel, &kDKInsCommentChromeWidthKey) doubleValue] - panelW) > 0.5;
    if (panelW > 120.0) {
        CGFloat grabW = MIN(132.0, panelW * 0.42);
        CGRect target = CGRectMake(floor((panelW - grabW) * 0.5), 0.0, grabW, 20.0);
        if (!CGRectEqualToRect(grabber.frame, target)) {
            grabber.frame = target;
        }
    }
    grabber.hidden = NO;
    if (widthChanged) {
        objc_setAssociatedObject(panel, &kDKInsCommentChromeWidthKey, @(panelW), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKCommentHeaderRefreshChrome();
    }
}

static UIScrollView *DKInsFindPrimaryCommentScrollView(UIView *root, NSUInteger depth) {
    if (!root || depth > 10) return nil;
    Class magicCls = NSClassFromString(@"AWEListKitMagicCollectionView");
    UIScrollView *best = nil;
    CGFloat bestArea = 0.0;

    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    NSUInteger d = 0, levelEnd = queue.count;
    for (NSUInteger cursor = 0; cursor < queue.count; ++cursor) {
        if (cursor == levelEnd) {
            ++d;
            levelEnd = queue.count;
        }
        UIView *cur = queue[cursor];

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
        if (d < depth) [queue addObjectsFromArray:cur.subviews];
    }
    return best;
}

static void DKInsSetScrollTopInsetDelta(UIScrollView *scrollView, CGFloat newDelta, BOOL scrollToTopIfNeeded) {
    if (!scrollView) return;
    CGFloat oldDelta = [objc_getAssociatedObject(scrollView, &kDKInsCommentAddedTopInsetKey) doubleValue];
    NSNumber *nativeNum = objc_getAssociatedObject(scrollView, &kDKInsCommentNativeTopInsetKey);
    CGFloat nativeTop = nativeNum ? nativeNum.doubleValue : MAX(0.0, scrollView.contentInset.top - oldDelta);
    UIEdgeInsets inset = scrollView.contentInset;
    CGFloat targetTop = MAX(0.0, nativeTop + newDelta);
    if (fabs(oldDelta - newDelta) < 0.25 && fabs(inset.top - targetTop) < 0.25
        && !scrollToTopIfNeeded) return;
    inset.top = targetTop;

    if (newDelta > 0.25) {
        objc_setAssociatedObject(scrollView, &kDKInsCommentNativeTopInsetKey, @(nativeTop), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(scrollView, &kDKInsCommentAddedTopInsetKey, @(newDelta), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        objc_setAssociatedObject(scrollView, &kDKInsCommentNativeTopInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(scrollView, &kDKInsCommentAddedTopInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(scrollView, &kDKInsCommentApplyingInsetKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(scrollView, &kDKInsCommentApplyingOffsetKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    @try {
        scrollView.contentInset = inset;
        if (scrollToTopIfNeeded && newDelta > 0.25) {
            CGFloat targetOffsetY = -scrollView.adjustedContentInset.top;
            if (scrollView.contentOffset.y > targetOffsetY + 2.0) {
                [scrollView setContentOffset:CGPointMake(scrollView.contentOffset.x, targetOffsetY) animated:NO];
            }
        }
    } @finally {
        objc_setAssociatedObject(scrollView, &kDKInsCommentApplyingOffsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(scrollView, &kDKInsCommentApplyingInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DKInsDetachCommentCaptionHeader(UIViewController *commentVC) {
    if (!commentVC) return;
    DKInsCommentCaptionSession *session = objc_getAssociatedObject(commentVC, &kDKInsCommentSessionKey);
    DKInstagramCommentCaptionHeaderView *header = objc_getAssociatedObject(commentVC, &kDKInsCommentHeaderViewKey);
    UIScrollView *scroll = session.scrollView;
    if (scroll) {
        objc_setAssociatedObject(scroll, &kDKInsCommentScrollHeaderRefKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(scroll, &kDKInsCommentScrollOwnerVCKey, nil, OBJC_ASSOCIATION_ASSIGN);
        DKInsSetScrollTopInsetDelta(scroll, 0.0, NO);
    }
    [header removeFromSuperview];
    objc_setAssociatedObject(commentVC, &kDKInsCommentCachedLightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(commentVC, &kDKInsCommentCachedStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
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

static NSMapTable<UIView *, AWEAwemeModel *> *gInsPublishRows;

static void DKInsApplyPublishRow(UIView *row, AWEAwemeModel *model) {
    BOOL expanded = [row isKindOfClass:DKInstagramCommentCaptionHeaderView.class];
    DKInstagramCommentCaptionHeaderView *header = expanded ? (DKInstagramCommentCaptionHeaderView *)row : nil;
    UIColor *ink = header.lightAppearance ? [UIColor colorWithWhite:0.17 alpha:0.80]
                                         : [UIColor colorWithWhite:1.0 alpha:0.84];
    static UIFont *font;
    if (!font) font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightMedium];
    NSAttributedString *text = DKPublishInfoInsText(model, expanded, font, ink, row.traitCollection.displayScale);
    if (header) header.publishInfoText = text;
    else ((DKInstagramAuthorView *)row).publishInfoText = text;
}

static void DKInsBindPublishRow(UIView *row, AWEAwemeModel *model) {
    if (!gInsPublishRows) gInsPublishRows = [NSMapTable weakToStrongObjectsMapTable];
    if (model) [gInsPublishRows setObject:model forKey:row];
    else [gInsPublishRows removeObjectForKey:row];
    DKInsApplyPublishRow(row, model);
}

void DKInstagramAuthorPublishInfoRefresh(void) {
    for (UIView *row in gInsPublishRows.keyEnumerator.allObjects) {
        DKInsApplyPublishRow(row, [gInsPublishRows objectForKey:row]);
    }
}

static void DKInsBindFallbackPublishRow(UIView *view, AWEAwemeModel *model) {
    if ([view isKindOfClass:DKInstagramCommentCaptionHeaderView.class]) {
        DKInsBindPublishRow(view, model);
        return;
    }
    for (UIView *child in view.subviews) DKInsBindFallbackPublishRow(child, model);
}

static void DKInsSyncCommentCaptionHeader(UIViewController *commentVC) {
    if (!commentVC || !commentVC.isViewLoaded || !DKInstagramAuthorOverlayActive()) return;

    if (!gInsActiveCommentVCs) gInsActiveCommentVCs = [NSHashTable weakObjectsHashTable];
    [gInsActiveCommentVCs addObject:commentVC];

    DKInsCommentCaptionSession *session = objc_getAssociatedObject(commentVC, &kDKInsCommentSessionKey);
    if (session && session.awemeID.length) {
        NSString *curItemID = DKInsCommentVCAwemeID(commentVC);
        if (curItemID.length && ![curItemID isEqualToString:session.awemeID]) {
            DKInsDetachCommentCaptionHeader(commentVC);
            session = nil;
        }
    }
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
    if (!scroll || scroll.isHidden || scroll.alpha <= 0.01
        || ![scroll isDescendantOfView:commentVC.view] || CGRectGetWidth(scroll.bounds) < 160.0) {
        UIScrollView *found = DKInsFindPrimaryCommentScrollView(commentVC.view, 10);
        if (!found) return;
        if (scroll && scroll != found) {
            objc_setAssociatedObject(scroll, &kDKInsCommentScrollHeaderRefKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(scroll, &kDKInsCommentScrollOwnerVCKey, nil, OBJC_ASSOCIATION_ASSIGN);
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
                             avatarURLs:snap.avatarURLs
                              authorUID:snap.authorUID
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
    } else if (!header.hasRealAvatar) {
        DKInsAuthorSnapshot *snap = session.snapshot;
        UIImage *hit = DKInsCachedAvatarImageForCandidates(snap.avatarURLs, snap.authorUID);
        if (hit) [header updateAvatarImage:hit];
    }

    UIUserInterfaceStyle curTraitStyle = DKPluginInterfaceStyle(commentVC.view);
    NSNumber *cachedLight = objc_getAssociatedObject(commentVC, &kDKInsCommentCachedLightKey);
    NSNumber *cachedStyle = objc_getAssociatedObject(commentVC, &kDKInsCommentCachedStyleKey);
    BOOL isLight = NO;
    if (cachedLight && cachedStyle && cachedStyle.integerValue == (NSInteger)curTraitStyle) {
        isLight = cachedLight.boolValue;
    } else {
        isLight = DKInsCommentPanelUsesLightAppearance(commentVC.view, scroll);
        objc_setAssociatedObject(commentVC, &kDKInsCommentCachedLightKey, @(isLight), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(commentVC, &kDKInsCommentCachedStyleKey, @(curTraitStyle), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    BOOL firstMount = !session.scrolledToHeader;
    BOOL modelUnbound = (!gInsPublishRows || [gInsPublishRows objectForKey:header] != session.snapshot.model);
    BOOL appearanceChanged = (header.lightAppearance != isLight);
    header.lightAppearance = isLight;
    if (firstMount || modelUnbound || appearanceChanged) {
        DKInsBindPublishRow(header, session.snapshot.model);
    }
    header.showFollowButton = DKInstagramShowsFollowButton();
    if (header.superview != scroll) {
        [scroll addSubview:header];
    }
    header.hidden = NO;
    header.alpha = 1.0;
    objc_setAssociatedObject(scroll, &kDKInsCommentScrollHeaderRefKey, header, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKInsWeakAuthorOwnerBox *ownerBox = objc_getAssociatedObject(scroll, &kDKInsCommentScrollOwnerVCKey);
    if (!ownerBox || (UIViewController *)ownerBox.vc != commentVC) {
        ownerBox = [DKInsWeakAuthorOwnerBox new];
        ownerBox.vc = (AWEPlayInteractionViewController *)commentVC;
        objc_setAssociatedObject(scroll, &kDKInsCommentScrollOwnerVCKey, ownerBox, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    CGFloat headerH = ceil([header preferredHeightForWidth:w]);
    CGRect headerFrame = CGRectMake(0.0, -headerH, w, headerH);
    if (!CGRectEqualToRect(header.frame, headerFrame)) {
        header.frame = headerFrame;
    }
    if (scroll.subviews.lastObject != header) {
        [scroll bringSubviewToFront:header];
    }

    session.mounted = YES;
    session.scrolledToHeader = YES;
    DKInsSetScrollTopInsetDelta(scroll, headerH, firstMount);

    if (firstMount) {
        __weak UIViewController *weakCVC = commentVC;
        __weak DKInstagramCommentCaptionHeaderView *weakH = header;
        __weak UIScrollView *weakS = scroll;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.16 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIViewController *cvc = weakCVC;
            DKInstagramCommentCaptionHeaderView *h = weakH;
            UIScrollView *s = weakS;
            if (cvc && h.superview == s && s && objc_getAssociatedObject(cvc, &kDKInsCommentHeaderViewKey) == h) {
                BOOL refreshedLight = DKInsCommentPanelUsesLightAppearance(cvc.viewIfLoaded, s);
                objc_setAssociatedObject(cvc, &kDKInsCommentCachedLightKey, @(refreshedLight), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                if (h.lightAppearance != refreshedLight) {
                    h.lightAppearance = refreshedLight;
                    DKInsApplyPublishRow(h, [gInsPublishRows objectForKey:h]);
                }
            }
        });
    }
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
        UIView *overlay = [DKInstagramCommentCaptionHeaderView presentFallbackSheetInWindow:win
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
        DKInsBindFallbackPublishRow(overlay, snap.model);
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
            UIView *overlay = [DKInstagramCommentCaptionHeaderView presentFallbackSheetInWindow:win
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
            DKInsBindFallbackPublishRow(overlay, snap.model);
        }
    });
}

static UIView *DKInsAuthorLeftStack(AWEPlayInteractionViewController *vc) {
    if (!vc || ![vc respondsToSelector:@selector(leftContainerView)]) return nil;
    UIView *v = vc.leftContainerView;
    return [v isKindOfClass:UIView.class] ? v : nil;
}

static UIView *DKInsAuthorRightStack(AWEPlayInteractionViewController *vc) {
    if (!vc || ![vc respondsToSelector:@selector(rightContainerView)]) return nil;
    UIView *v = vc.rightContainerView;
    return [v isKindOfClass:UIView.class] ? v : nil;
}

static UIView *DKInsAuthorBottomStack(AWEPlayInteractionViewController *vc) {
    if (!vc || ![vc respondsToSelector:@selector(bottomContainerView)]) return nil;
    UIView *v = vc.bottomContainerView;
    return [v isKindOfClass:UIView.class] ? v : nil;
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
    // The card already inherits the HUD's visibility. Mirroring the parent's
    // transient zero opacity into the child can leave a reused card invisible.
    BOOL smartHidden = leftStack && (DKSmartCleanChromeIsHidden(leftStack) || DKSmartCleanQuickClearOwns(leftStack));
    BOOL inTempHide = [objc_getAssociatedObject(vc, &kDKInsHostTempHiddenKey) boolValue];
    // 评论区液态玻璃/视频全屏激活且非全屏评论遮盖、非长按倍速临时隐藏期间，
    // 忽略抖音关闭半屏评论区时对原生 leftStack 执行的 1~2 帧 alpha 重置闪烁，保持作者卡稳态常亮零闪跳！
    if (!smartHidden && !inTempHide
        && (DKCommentFreezeOn() || DKVideoFullscreenOn())
        && !DKCommentFullPanelOnScreen()) {
        if (card.hidden || fabs(card.alpha - 1.0) > 0.005 || [card.layer animationForKey:@"opacity"]) {
            [UIView performWithoutAnimation:^{
                [card.layer removeAnimationForKey:@"opacity"];
                card.hidden = NO;
                card.alpha = 1.0;
            }];
        }
        return;
    }
    CGFloat logicalAlpha = leftStack ? DKAdjustLayoutAlpha(leftStack) : 1.0;
    if (leftStack && leftStack.alpha < logicalAlpha) logicalAlpha = leftStack.alpha;
    BOOL leftHidden = smartHidden || (leftStack && leftStack.isHidden && logicalAlpha < 0.01);
    card.hidden = leftHidden;
    CGFloat targetAlpha = smartHidden ? 0.0 : (logicalAlpha < 0.01 && !leftStack.isHidden ? 1.0 : MIN(1.0, MAX(0.0, logicalAlpha)));
    if (fabs(card.alpha - targetAlpha) > 0.005) {
        card.alpha = targetAlpha;
    }
}

static BOOL DKInsAuthorRootInCommentTransition(AWEPlayInteractionViewController *vc, UIView *root) {
    if (!vc || !root) return NO;
    if (([vc respondsToSelector:@selector(isCommentVCShowing)] && [vc isCommentVCShowing])
        || DKCommentFullPanelOnScreen()
        || !CGAffineTransformIsIdentity(root.transform)) {
        return YES;
    }
    UIView *table = DKFeedTableForView(root);
    if ([table isKindOfClass:%c(AWEAwemeDetailTableView)]) {
        NSNumber *original = DKVideoFeedTableOriginalHeight(table);
        if (original && CGRectGetHeight(root.bounds) < original.doubleValue - 2.0) {
            return YES;
        }
    }
    return NO;
}

static UIView *DKInsAuthorFindSubviewOfClass(UIView *root, Class cls, NSUInteger maxDepth);
static BOOL gInsReplyLayoutHooked;

static CGFloat DKInsAuthorReplyLimit(DKInstagramAuthorView *card, UIView *root, CGFloat bottom) {
    UIView *reply = card.quickReplyView;
    if (!reply || CGRectIsEmpty(reply.bounds) || ![reply isDescendantOfView:root]) return bottom;
    for (UIView *v = reply; v && v != root; v = v.superview) {
        if (v.hidden || v.alpha <= 0.01 || DKAdjustIsSmartCollapsed(v) || DKAdjustLeafIsHeldHidden(v)
            || (v.layer.mask && CGRectIsEmpty(v.layer.mask.bounds))) return bottom;
    }
    CGRect frame = [reply convertRect:reply.bounds toView:root];
    if (CGRectGetMaxX(frame) <= 14.0 || CGRectGetMinX(frame) >= CGRectGetWidth(root.bounds) - 88.0) return bottom;
    return DKAuthorBottomAboveReply(bottom, CGRectGetMinY(frame), CGRectGetHeight(root.bounds));
}

static CGRect DKInsSolveAuthorCardTargetFrame(AWEPlayInteractionViewController *vc,
                                              DKInstagramAuthorView *card,
                                              CGFloat explicitDockTop,
                                              BOOL persistAnchor) {
    if (!vc || !vc.isViewLoaded || !card) return CGRectNull;
    UIView *root = vc.view;
    if (DKInsAuthorRootInCommentTransition(vc, root)
        && card.superview == root && !CGRectIsEmpty(card.frame)) {
        return card.frame;
    }
    CGFloat w = CGRectGetWidth(root.bounds);
    CGFloat h = CGRectGetHeight(root.bounds);
    if (w <= 40.0 || h <= 80.0) return CGRectNull;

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

    // 固定为 Dock 上方两段间距和一条轨道的预算，不读取滑块起播状态。
    // 放宽上界至 h + 110pt：SiriAI 短线态下 dockTop 可达 ~921pt（> h + 40pt），
    // 避免新入屏 Cell 首帧误拒有效 dockTop 而跌入高估兜底位置、滑入后产生肉眼可见的“下坠”。
    CGFloat targetBottom = NAN;
    UIView *detail = DKFeedTableForView(root);
    BOOL detailPage = [detail isKindOfClass:%c(AWEAwemeDetailTableView)];
    NSNumber *original = detailPage ? DKVideoFeedTableOriginalHeight(detail) : nil;
    CGFloat storyLimit = original ? MIN(h, original.doubleValue) : h;
    if (detailPage) {
        CGFloat detailAnchor = DKProgressOffsetDetailBottomAnchorTop(vc);
        if (!isfinite(detailAnchor)) {
            detailAnchor = original ? MIN(h, original.doubleValue) : h;
        }
        storyLimit = MIN(storyLimit, detailAnchor);
        targetBottom = DKDetailAuthorBottom(detailAnchor);
    } else {
        CGFloat dockTop = isfinite(explicitDockTop) ? explicitDockTop : DKProgressOffsetAuthorDockTopForPage(vc);
        if (isfinite(dockTop)) targetBottom = dockTop - 2.0 * DKProgressDockGap - 3.0;
    }
    if (DKInstagramShowsRelatedBar() && bottomStack && DKInsStackHasVisibleContent(bottomStack)) {
        CGFloat relatedTop = CGRectGetMinY(DKAdjustLayoutFrame(bottomStack)) + DKAdjustDockTranslation(bottomStack);
        if (relatedTop > h * 0.4) {
            storyLimit = MIN(storyLimit, relatedTop);
            CGFloat relatedBottom = relatedTop - DKProgressDockGap;
            targetBottom = isfinite(targetBottom) ? MIN(targetBottom, relatedBottom) : relatedBottom;
        }
    }
    if (detailPage) {
        CGFloat storyBottom = DKDetailStoryAuthorBottom(root, storyLimit, persistAnchor);
        if (isfinite(storyBottom)) targetBottom = storyBottom;
    }
    NSValue *last = objc_getAssociatedObject(card, &kDKInsAuthorProgressAnchorKey);
    CGPoint anchor = last.CGPointValue;
    if (targetBottom > h * 0.35 && targetBottom <= h + 110.0) {
        if (persistAnchor && (!last || anchor.x != h || fabs(anchor.y - targetBottom) > 0.001)) {
            objc_setAssociatedObject(card, &kDKInsAuthorProgressAnchorKey,
                                     [NSValue valueWithCGPoint:CGPointMake(h, targetBottom)], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if (last && fabs(anchor.x - h) < 2.0) {
        targetBottom = anchor.y;
    } else {
        BOOL fillsWindow = root.window && h >= CGRectGetHeight(root.window.bounds) - 2.0;
        targetBottom = h - (fillsWindow ? MAX(root.safeAreaInsets.bottom, root.window.safeAreaInsets.bottom) + 78.0 : 18.0);
    }

    CGFloat scale = MAX(1.0, root.traitCollection.displayScale);
    targetBottom = DKInsAuthorReplyLimit(card, root, targetBottom);
    CGFloat cardH = ceil([card preferredHeightForWidth:maxW]);
    CGFloat bottom = round(MAX(120.0 + cardH, targetBottom) * scale) / scale;
    return CGRectMake(leftX, bottom - cardH, maxW, cardH);
}

static void DKInsLayoutAuthorViewWithDockTop(AWEPlayInteractionViewController *vc,
                                             DKInstagramAuthorView *card,
                                             CGFloat explicitDockTop,
                                             BOOL fromProgressSync);

static char kDKInsAuthorLastAvatarTopKey;
static char kDKInsAuthorLastSyncedItemKey;
static BOOL gDKInsAuthorNotifyingProgress = NO;

@interface AWEPlayInteractionViewController (DKInsAuthorModel)
- (id)model;
@end

static NSString *DKInsAuthorItemID(AWEPlayInteractionViewController *vc) {
    if (!vc) return nil;
    AWEAwemeModel *model = DKInsEffectiveModelForInteraction(vc);
    if (!model || ![model respondsToSelector:@selector(itemID)]) return nil;
    NSString *value = [model itemID];
    return [value isKindOfClass:NSString.class] ? value : nil;
}

static void DKInsLayoutAuthorView(AWEPlayInteractionViewController *vc,
                                  DKInstagramAuthorView *card) {
    // Discover native reply UI on host layout only, never during display-link updates.
    UIView *root = vc.viewIfLoaded;
    if (![card.quickReplyView isDescendantOfView:root]) {
        UIView *reply = nil;
        if (!gInsReplyLayoutHooked || CGRectIsEmpty(card.bounds)) {
            reply = DKInsAuthorFindSubviewOfClass(root, NSClassFromString(@"AFDNewFastReplyView"), 6);
        }
        if (!reply) {
            Class quickInput = NSClassFromString(@"AWEIMFeedVideoQuickReplayInputViewController");
            for (UIViewController *child in vc.childViewControllers) {
                if (quickInput && [child isKindOfClass:quickInput]) {
                    reply = child.viewIfLoaded;
                    break;
                }
            }
        }
        card.quickReplyView = reply;
    }
    DKInsLayoutAuthorViewWithDockTop(vc, card, NAN, NO);
}

static void DKInsLayoutAuthorViewWithDockTop(AWEPlayInteractionViewController *vc,
                                             DKInstagramAuthorView *card,
                                             CGFloat explicitDockTop,
                                             BOOL fromProgressSync) {
    if (!vc || !vc.isViewLoaded || !card) return;
    UIView *root = vc.view;
    UIView *leftStack = DKInsAuthorLeftStack(vc);
    if (DKInsAuthorRootInCommentTransition(vc, root)
        && card.superview == root && !CGRectIsEmpty(card.frame)) {
        // 评论区打开/关闭过渡或容器瞬态压缩期间锁定作者卡片当前静息几何，彻底杜绝打开跳动与关闭下坠。
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:^{
            DKInsSyncCardHostVisibility(vc, card, leftStack);
        }];
        [CATransaction commit];
        return;
    }
    CGRect targetFrame = DKInsSolveAuthorCardTargetFrame(vc, card, explicitDockTop, YES);
    if (CGRectIsNull(targetFrame)) return;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        DKInsSyncCardHostVisibility(vc, card, leftStack);
        // 120Hz Dock 缩放仅改变作者卡纵向位置（size 不变）时只写 center，彻底避免每帧触发 card.layoutSubviews 与文字 sizeThatFits 重排
        if (CGSizeEqualToSize(card.bounds.size, targetFrame.size)) {
            CGPoint targetCenter = CGPointMake(CGRectGetMidX(targetFrame), CGRectGetMidY(targetFrame));
            if (fabs(card.center.x - targetCenter.x) > 0.005 || fabs(card.center.y - targetCenter.y) > 0.005) {
                [card.layer removeAnimationForKey:@"position"];
                card.center = targetCenter;
            }
        } else if (!CGRectEqualToRect(card.frame, targetFrame)) {
            [card.layer removeAnimationForKey:@"position"];
            [card.layer removeAnimationForKey:@"bounds"];
            card.frame = targetFrame;
        }
    }];
    [CATransaction commit];

    CGFloat newTop = CGRectGetMinY(targetFrame);
    NSNumber *prevTopNum = objc_getAssociatedObject(card, &kDKInsAuthorLastAvatarTopKey);
    if (!prevTopNum || fabs(prevTopNum.doubleValue - newTop) > 0.25) {
        objc_setAssociatedObject(card, &kDKInsAuthorLastAvatarTopKey, @(newTop), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        // 若本次布局已由 DKProgressOffsetSyncDock 同帧传入 dockTop 协同解算，右侧按钮已与 avatarTop 同步对齐，跳过二次回调消除双倍布局开销
        if (!fromProgressSync && !gDKInsAuthorNotifyingProgress && vc.view.window) {
            gDKInsAuthorNotifyingProgress = YES;
            DKProgressOffsetRequestPageResync(vc);
            gDKInsAuthorNotifyingProgress = NO;
        }
    }
}

void DKInstagramAuthorEnsurePopulatedForPage(UIViewController *page) {
    if (!DKInstagramAuthorOverlayActive() || ![page isKindOfClass:%c(AWEPlayInteractionViewController)]) return;
    AWEPlayInteractionViewController *vc = (AWEPlayInteractionViewController *)page;
    if (!vc.isViewLoaded) return;
    DKInstagramAuthorView *card = objc_getAssociatedObject(vc, &kDKInsAuthorViewKey);
    NSString *curID = DKInsAuthorItemID(vc);
    NSString *syncedID = card ? objc_getAssociatedObject(card, &kDKInsAuthorLastSyncedItemKey) : nil;
    if (!card || (curID.length && ![curID isEqualToString:syncedID]) || (curID.length && ![curID isEqualToString:card.awemeID])) {
        BOOL prevNotify = gDKInsAuthorNotifyingProgress;
        gDKInsAuthorNotifyingProgress = YES;
        DKInsSyncAuthorOverlay(vc, YES);
        gDKInsAuthorNotifyingProgress = prevNotify;
    }
}

CGFloat DKInstagramAuthorTargetAvatarTopForPage(UIViewController *page, CGFloat dockTop) {
    if (!DKInstagramAuthorOverlayActive() || ![page isKindOfClass:%c(AWEPlayInteractionViewController)]) return NAN;
    AWEPlayInteractionViewController *vc = (AWEPlayInteractionViewController *)page;
    if (!vc.isViewLoaded) return NAN;
    DKInstagramAuthorEnsurePopulatedForPage(vc);
    DKInstagramAuthorView *card = objc_getAssociatedObject(vc, &kDKInsAuthorViewKey);
    if (!card) return NAN;
    CGRect targetFrame = DKInsSolveAuthorCardTargetFrame(vc, card, dockTop, NO);
    if (CGRectIsNull(targetFrame)) return NAN;
    // DKInstagramAuthorView 内圆形头像紧贴视图顶边 (y = 0)，卡片顶边即头像顶边。
    return CGRectGetMinY(targetFrame);
}

void DKInstagramAuthorSyncLayoutForPage(UIViewController *page) {
    if (!DKInstagramAuthorOverlayActive() || ![page isKindOfClass:%c(AWEPlayInteractionViewController)]) return;
    AWEPlayInteractionViewController *vc = (AWEPlayInteractionViewController *)page;
    DKInstagramAuthorView *card = objc_getAssociatedObject(vc, &kDKInsAuthorViewKey);
    CGFloat activeTop = DKProgressOffsetActiveSyncDockTop();
    if (card) DKInsLayoutAuthorViewWithDockTop(vc, card, activeTop, isfinite(activeTop));
}

void DKInstagramAuthorSyncLayoutForPageWithDockTop(UIViewController *page, CGFloat dockTop) {
    if (!DKInstagramAuthorOverlayActive() || ![page isKindOfClass:%c(AWEPlayInteractionViewController)]) return;
    AWEPlayInteractionViewController *vc = (AWEPlayInteractionViewController *)page;
    DKInstagramAuthorView *card = objc_getAssociatedObject(vc, &kDKInsAuthorViewKey);
    if (card) DKInsLayoutAuthorViewWithDockTop(vc, card, dockTop, YES);
}

CGFloat DKInstagramAuthorSyncLiveDockTopAnimatedForPage(UIViewController *page, CGFloat dockTop,
                                                        BOOL animated, CGFloat omega0, CGFloat zeta,
                                                        CGFloat initialVelocity, CGFloat duration) {
    if (!isfinite(dockTop) || !DKInstagramAuthorOverlayActive()
        || ![page isKindOfClass:%c(AWEPlayInteractionViewController)]) return NAN;
    AWEPlayInteractionViewController *vc = (AWEPlayInteractionViewController *)page;
    if (!vc.isViewLoaded) return NAN;
    DKInstagramAuthorView *card = objc_getAssociatedObject(vc, &kDKInsAuthorViewKey);
    if (!card || card.superview != vc.view) return NAN;
    CGSize cardSize = card.bounds.size;
    CGFloat rootH = CGRectGetHeight(vc.view.bounds);
    if (cardSize.width <= 40.0 || cardSize.height <= 10.0 || rootH <= 80.0) {
        DKInsLayoutAuthorViewWithDockTop(vc, card, dockTop, YES);
        return CGRectGetHeight(card.bounds) > 10.0 ? CGRectGetMinY(card.frame) : NAN;
    }
    CGFloat targetBottom = dockTop - 2.0 * DKProgressDockGap - 3.0;
    if (DKInstagramShowsRelatedBar()) {
        UIView *bottomStack = DKInsAuthorBottomStack(vc);
        if (bottomStack && DKInsStackHasVisibleContent(bottomStack)) {
            CGFloat relatedTop = CGRectGetMinY(DKAdjustLayoutFrame(bottomStack)) + DKAdjustDockTranslation(bottomStack);
            if (relatedTop > rootH * 0.4) {
                targetBottom = MIN(targetBottom, relatedTop - DKProgressDockGap);
            }
        }
    }
    if (!(targetBottom > rootH * 0.35 && targetBottom <= rootH + 110.0)) return NAN;
    // 120Hz 连续运动帧保持浮点亚像素平滑中心，不执行 @3x 像素阶梯量化、不触发 preferredHeightForWidth: 文字重测，
    // 并直接返回同一帧的连续浮点头像顶边供右侧栏「=」1:1 零误差同步跟随。
    targetBottom = DKInsAuthorReplyLimit(card, vc.view, targetBottom);
    CGFloat clampedBottom = MAX(120.0 + cardSize.height, targetBottom);
    CGFloat liveAvatarTop = clampedBottom - cardSize.height;
    CGFloat targetCenterY = clampedBottom - cardSize.height * 0.5;
    CALayer *cardLayer = card.layer;
    CGFloat startY = (animated && [cardLayer animationForKey:@"DYe.tt.hudDock"] && cardLayer.presentationLayer)
        ? cardLayer.presentationLayer.position.y
        : card.center.y;
    if (fabs(card.center.y - targetCenterY) <= 0.04
        && fabs(startY - targetCenterY) <= 0.04
        && objc_getAssociatedObject(card, &kDKInsAuthorProgressAnchorKey) != nil) {
        return liveAvatarTop;
    }
    [cardLayer removeAnimationForKey:@"position"];
    [cardLayer removeAnimationForKey:@"DYe.tt.hudDock"];
    card.center = CGPointMake(card.center.x, targetCenterY);
    if (animated && card.window && !UIAccessibilityIsReduceMotionEnabled()
        && fabs(startY - targetCenterY) > 0.05 && omega0 > 1.0) {
        CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:@"position.y"];
        spring.additive = YES;
        spring.mass = 1.0;
        spring.stiffness = omega0 * omega0;
        spring.damping = 2.0 * zeta * omega0;
        spring.initialVelocity = initialVelocity;
        spring.fromValue = @(startY - targetCenterY);
        spring.toValue = @0.0;
        spring.duration = MAX(duration, spring.settlingDuration);
        spring.fillMode = kCAFillModeBackwards;
        DKRefreshRateConfigureAnimation(spring, card.window.windowScene.screen);
        [cardLayer addAnimation:spring forKey:@"DYe.tt.hudDock"];
    }
    objc_setAssociatedObject(card, &kDKInsAuthorProgressAnchorKey,
                             [NSValue valueWithCGPoint:CGPointMake(rootH, clampedBottom)], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(card, &kDKInsAuthorLastAvatarTopKey,
                             @(liveAvatarTop), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return liveAvatarTop;
}

CGFloat DKInstagramAuthorSyncLiveDockTopForPage(UIViewController *page, CGFloat dockTop) {
    return DKInstagramAuthorSyncLiveDockTopAnimatedForPage(page, dockTop, NO, 0.0, 0.0, 0.0, 0.0);
}

static void DKInsPopulateAuthorView(AWEPlayInteractionViewController *vc, DKInstagramAuthorView *card,
                                   DKInsAuthorSnapshot *snap) {
    card.showAvatar = DKInstagramShowsAuthorAvatar();
    card.showFollowButton = DKInstagramShowsFollowButton();
    [card configureWithAwemeID:snap.awemeID
                    authorName:snap.authorName
                   avatarImage:snap.liveAvatarImage
                     avatarURL:snap.avatarURL
                    avatarURLs:snap.avatarURLs
                     authorUID:snap.authorUID
                  followStatus:snap.followStatus
                  isSelfAuthor:snap.isSelfAuthor
                    musicTitle:nil
                   captionText:snap.captionText];
    DKInsBindPublishRow(card, snap.model);
}

void DKInsSyncAuthorOverlay(AWEPlayInteractionViewController *vc, BOOL reloadData) {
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
            if ([DKFeedTableForView(root) isKindOfClass:%c(AWEAwemeDetailTableView)])
                DKDetailStoryAuthorBottom(root, NAN, YES);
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
            if (sVC && sCard) DKInsLayoutAuthorView(sVC, sCard);
        };
        objc_setAssociatedObject(vc, &kDKInsAuthorViewKey, card, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        created = YES;
    }

    card.showAvatar = DKInstagramShowsAuthorAvatar();
    card.showFollowButton = DKInstagramShowsFollowButton();

    if (card.superview != root) {
        [root addSubview:card];
    } else if (root.subviews.lastObject != card) {
        // 保持位于原生进度条容器之上（作者区底部始终在进度条之上，不会阻挡进度条拖动）
        [root bringSubviewToFront:card];
    }

    NSString *curItemID = DKInsAuthorItemID(vc);
    NSString *prevSyncedID = objc_getAssociatedObject(card, &kDKInsAuthorLastSyncedItemKey);
    UITableView *feedTable = (UITableView *)DKFeedTableForView(root);
    BOOL fastScrolling = feedTable && (feedTable.dragging || feedTable.decelerating
                                       || DKVideoSwitchSpeedIsAnimatingTable(feedTable));
    BOOL sameItem = curItemID.length && [curItemID isEqualToString:prevSyncedID]
        && [curItemID isEqualToString:card.awemeID];
    // A transient unbind must not replace measured content with an empty
    // snapshot. Always refresh before displaying a different item.
    if (!curItemID.length && prevSyncedID.length && [vc respondsToSelector:@selector(model)] && !vc.model) return;
    if (created || (curItemID.length && !sameItem) || (!curItemID.length && reloadData && !prevSyncedID)) {
        card.quickReplyView = nil;
        [UIView performWithoutAnimation:^{
            DKInsPopulateAuthorView(vc, card, DKInsReadAuthorSnapshotFast(vc, NO));
        }];
        objc_setAssociatedObject(card, &kDKInsAuthorLastSyncedItemKey, curItemID, OBJC_ASSOCIATION_COPY_NONATOMIC);
    } else if ((card.showAvatar && !card.hasAvatarImage) || !fastScrolling) {
        // 即使滚动中若头像尚空也立即同步已就绪的缓存/原生头像，彻底杜绝滑入屏幕后才突变切换头像
        DKInsAuthorSnapshot *snap = DKInsReadAuthorSnapshotFast(vc, NO);
        if (reloadData && sameItem && snap.authorName.length && !fastScrolling) {
            [UIView performWithoutAnimation:^{
                DKInsPopulateAuthorView(vc, card, snap);
            }];
        } else if (card.showAvatar && snap.liveAvatarImage && !card.hasAvatarImage) {
            [card updateAvatarImage:snap.liveAvatarImage];
        }
        if (!fastScrolling && snap.followStatus != card.followStatus) {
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
    if (DKInstagramShowsRelatedBar()) {
        for (UIView *stack in gInsSuppressedBottomStacks.allObjects) {
            DKInsRestoreBottomStack(stack);
        }
        [gInsSuppressedBottomStacks removeAllObjects];
    }
    for (AWEPlayInteractionViewController *vc in gInsAuthorVCs.allObjects) {
        DKInstagramAuthorView *c = objc_getAssociatedObject(vc, &kDKInsAuthorViewKey);
        if (c) objc_setAssociatedObject(c, &kDKInsAuthorLastSyncedItemKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
        DKInsSyncAuthorOverlay(vc, YES);
    }
    for (UIViewController *cvc in gInsActiveCommentVCs.allObjects) {
        DKInsSyncCommentSheetChrome(cvc);
        DKInsSyncCommentCaptionHeader(cvc);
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
    if (self.hidden || !DKInstagramAuthorOverlayActive() || (self.layer.mask && CGRectIsEmpty(self.layer.mask.bounds))) return;
    if (self.bounds.size.width < self.superview.bounds.size.width * 0.5) return;
    for (UIView *row in self.arrangedSubviews) {
        if (row.hidden || ![row respondsToSelector:@selector(element)]) continue;
        id element = ((id (*)(id, SEL))objc_msgSend)(row, @selector(element));
        if (![element isKindOfClass:%c(AWEPlayInteractionBottomButtonElement)]) continue;
        NSString *key = DKCleanKeyForRow(row);
        if (![key isEqualToString:DKKeyPlaybackQuickReplyMode] && ![key isEqualToString:DKKeyFriendFastReplyMode]) continue;
        AWEPlayInteractionViewController *vc = (id)DKPlayInteractionControllerForView(self);
        DKInstagramAuthorView *card = objc_getAssociatedObject(vc, &kDKInsAuthorViewKey);
        if (!card) break;
        card.quickReplyView = row;
        DKInsLayoutAuthorViewWithDockTop(vc, card, NAN, NO);
        break;
    }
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

void DKInsPrepareAuthorForBinding(AWEPlayInteractionViewController *page, id model) {
    objc_setAssociatedObject(page, &kDKInsHostTempHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (model) {
        DKInsBindPendingInteractionModel(page, model);
        if (!page.isViewLoaded && DKInstagramAuthorOverlayActive() && DKInstagramShowsAuthorAvatar()) {
            NSArray<NSString *> *avatarURLs = DKInsExtractModelAvatarURLs(model);
            if (avatarURLs.count) DKInsPrewarmAvatarURLs(avatarURLs, DKInsExtractModelAuthorUID(model));
        }
    }
    DKInsPreMaskStacksBeforeHostUpdate(page);
}

void DKInsLayoutBoundAuthor(AWEPlayInteractionViewController *page) {
    if (!page.isViewLoaded) return;
    UIView *root = page.view;
    if (DKInstagramAuthorOverlayActive()) {
        DKInstagramAuthorView *card = objc_getAssociatedObject(page, &kDKInsAuthorViewKey);
        NSValue *prevSizeVal = objc_getAssociatedObject(page, &kDKInsLastLaidOutRootSizeKey);
        NSString *curID = DKInsAuthorItemID(page);
        NSString *syncedID = card ? objc_getAssociatedObject(card, &kDKInsAuthorLastSyncedItemKey) : nil;
        if (card && card.superview == root && (card.hasAvatarImage || !card.showAvatar)
            && prevSizeVal && CGSizeEqualToSize(prevSizeVal.CGSizeValue, root.bounds.size)
            && curID.length > 0 && [curID isEqualToString:syncedID]) {
            if (root.subviews.lastObject != card) [root bringSubviewToFront:card];
            DKInsLayoutAuthorView(page, card);
            return;
        }
        objc_setAssociatedObject(page, &kDKInsLastLaidOutRootSizeKey,
                                 [NSValue valueWithCGSize:root.bounds.size], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    DKInsSyncAuthorOverlay(page, NO);
}

%hook AWEPlayInteractionViewController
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
    objc_setAssociatedObject(self, &kDKInsHostTempHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKInsPreMaskStacksBeforeHostUpdate(self);
    %orig;
    DKInsSyncAuthorOverlay(self, NO);
    DKProgressOffsetRequestPageResync(self);
    for (UIViewController *cvc in [gInsActiveCommentVCs.allObjects copy]) {
        if (!cvc.isViewLoaded || !cvc.view.window) {
            DKInsDetachCommentCaptionHeader(cvc);
            DKInsRestoreCommentSheetChrome(cvc);
        }
    }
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
    BOOL tempDisplaced = (alpha < 0.99 || fabs(x) > 0.5 || fabs(y) > 0.5);
    objc_setAssociatedObject(self, &kDKInsHostTempHiddenKey,
                             tempDisplaced ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
    if (self.isViewLoaded) {
        DKInstagramAuthorView *card = objc_getAssociatedObject(self, &kDKInsAuthorViewKey);
        if (card) {
            DKInsSyncCardHostVisibility(self, card, DKInsAuthorLeftStack(self));
        } else {
            DKInsSyncAuthorOverlay(self, NO);
        }
    }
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

// A private-reply row may arrive after the controller's first layout.
// Its own layout is the first point at which its full emoji strip has a size.
%group DKInsFastReplyLayout
%hook AFDNewFastReplyView
- (void)layoutSubviews {
    %orig;
    if (!DKInstagramAuthorOverlayActive()) return;
    UIView *reply = (UIView *)self;
    AWEPlayInteractionViewController *vc = (id)DKPlayInteractionControllerForView(reply);
    DKInstagramAuthorView *card = objc_getAssociatedObject(vc, &kDKInsAuthorViewKey);
    if (!card) return;
    card.quickReplyView = reply;
    DKInsLayoutAuthorViewWithDockTop(vc, card, NAN, NO);
}
%end
%end

#pragma mark - 离屏提前绑定与后续视频头像预解码（彻底消除上滑切视频头像切换感）

static AWEPlayInteractionViewController *DKInsFindInteractionVCFromOwner(id owner) {
    if (!owner) return nil;
    Class interCls = %c(AWEPlayInteractionViewController);
    if (!interCls) return nil;
    if ([owner isKindOfClass:interCls]) return (AWEPlayInteractionViewController *)owner;

    UIViewController *cellVC = nil;
    if ([owner isKindOfClass:UIViewController.class]) {
        cellVC = (UIViewController *)owner;
    } else if ([owner respondsToSelector:@selector(viewController)]) {
        id candidate = ((id (*)(id, SEL))objc_msgSend)(owner, @selector(viewController));
        if ([candidate isKindOfClass:UIViewController.class]) cellVC = (UIViewController *)candidate;
    }
    if (!cellVC) return nil;

    for (NSString *selName in @[ @"interactionController", @"currentInteractionController", @"playInteractionViewController" ]) {
        SEL sel = NSSelectorFromString(selName);
        if ([cellVC respondsToSelector:sel]) {
            id ic = ((id (*)(id, SEL))objc_msgSend)(cellVC, sel);
            if ([ic isKindOfClass:interCls]) return (AWEPlayInteractionViewController *)ic;
        }
    }
    for (UIViewController *child in cellVC.childViewControllers) {
        if ([child isKindOfClass:interCls]) return (AWEPlayInteractionViewController *)child;
    }
    return nil;
}

static UIView *DKInsAuthorFindSubviewOfClass(UIView *root, Class cls, NSUInteger maxDepth) {
    if (!root || !cls) return nil;
    if ([root isKindOfClass:cls]) return root;
    if (maxDepth == 0) return nil;
    for (UIView *sub in root.subviews) {
        UIView *hit = DKInsAuthorFindSubviewOfClass(sub, cls, maxDepth - 1);
        if (hit) return hit;
    }
    return nil;
}

static void DKInsClearProfilePicBoundUIDInRoot(UIView *root) {
    if (!root) return;
    Class picCls = NSClassFromString(@"AWEPlayInteractionUserProfilePictureView");
    if (!picCls) return;
    UIView *picView = DKInsAuthorFindSubviewOfClass(root, picCls, 10);
    if (picView) DKInsRecordProfilePictureViewUserID(picView, nil);
}

static void DKInsOffscreenPrebindCellModel(id owner, id model) {
    if (!NSThread.isMainThread || !DKInstagramAuthorOverlayActive()) return;
    AWEPlayInteractionViewController *ic = DKInsFindInteractionVCFromOwner(owner);
    if (model && (!ic || !ic.isViewLoaded) && DKInstagramShowsAuthorAvatar()) {
        NSArray<NSString *> *avatarURLs = DKInsExtractModelAvatarURLs(model);
        if (avatarURLs.count) DKInsPrewarmAvatarURLs(avatarURLs, DKInsExtractModelAuthorUID(model));
    }
    if (!ic) return;
    DKInsBindPendingInteractionModel(ic, model);
    if (model && ic.isViewLoaded) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:^{
            DKInsSyncAuthorOverlay(ic, YES);
        }];
        [CATransaction commit];
    }
}

static char kDKInsLastPrewarmedItemKey;
static char kDKInsPendingAvatarPrewarmRowKey;
static char kDKInsAvatarPrewarmTimerScheduledKey;

static void DKInsPrewarmUpcomingFeedAvatars(UIViewController *feedTableVC, NSInteger anchorIndex) {
    SEL dcSel = @selector(dataController);
    if (![feedTableVC respondsToSelector:dcSel]) return;
    id dc = ((id (*)(id, SEL))objc_msgSend)(feedTableVC, dcSel);
    if (!dc) return;

    NSArray *list = nil;
    for (NSString *key in @[ @"filteredDataSource", @"dataSource" ]) {
        SEL s = NSSelectorFromString(key);
        if ([dc respondsToSelector:s]) {
            id val = ((id (*)(id, SEL))objc_msgSend)(dc, s);
            if ([val isKindOfClass:NSArray.class] && [(NSArray *)val count] > 0) {
                list = (NSArray *)val;
                break;
            }
        }
    }
    if (anchorIndex < 0 || anchorIndex >= (NSInteger)list.count) return;
    id item = list[(NSUInteger)anchorIndex];
    NSString *itemID = [item isKindOfClass:%c(AWEAwemeModel)] ? [(AWEAwemeModel *)item itemID] : nil;
    if (itemID.length && [itemID isEqualToString:objc_getAssociatedObject(feedTableVC, &kDKInsLastPrewarmedItemKey)]) return;
    objc_setAssociatedObject(feedTableVC, &kDKInsLastPrewarmedItemKey, itemID, OBJC_ASSOCIATION_COPY_NONATOMIC);
    NSInteger start = MAX(0, anchorIndex - 2);
    NSInteger end = MIN((NSInteger)list.count - 1, anchorIndex + 10);
    for (NSInteger idx = start; idx <= end; idx++) {
        id item = list[(NSUInteger)idx];
        NSArray<NSString *> *urls = DKInsExtractModelAvatarURLs(item);
        if (urls.count) DKInsPrewarmAvatarURLs(urls, DKInsExtractModelAuthorUID(item));
    }
}

// Keep the batch of neighbouring avatar requests out of the last paging
// frame. A new swipe replaces the pending row and takes priority over warming.
void DKInsScheduleAvatarPrewarm(AWEFeedTableViewController *owner) {
    if (!objc_getAssociatedObject(owner, &kDKInsPendingAvatarPrewarmRowKey)
        || objc_getAssociatedObject(owner, &kDKInsAvatarPrewarmTimerScheduledKey)) return;
    objc_setAssociatedObject(owner, &kDKInsAvatarPrewarmTimerScheduledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak AWEFeedTableViewController *weakOwner = owner;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        AWEFeedTableViewController *vc = weakOwner;
        if (!vc) return;
        objc_setAssociatedObject(vc, &kDKInsAvatarPrewarmTimerScheduledKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UITableView *table = vc.tableView;
        if (!table.window || table.tracking || table.dragging || table.decelerating
            || DKVideoSwitchSpeedIsAnimatingTable(table)) return;
        NSNumber *row = objc_getAssociatedObject(vc, &kDKInsPendingAvatarPrewarmRowKey);
        objc_setAssociatedObject(vc, &kDKInsPendingAvatarPrewarmRowKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (row && DKInstagramAuthorOverlayActive() && DKInstagramShowsAuthorAvatar()) {
            NSIndexPath *current = [table indexPathForRowAtPoint:CGPointMake(CGRectGetMidX(table.bounds), CGRectGetMidY(table.bounds))];
            DKInsPrewarmUpcomingFeedAvatars(vc, current ? current.row : row.integerValue);
        }
    });
}

static NSString *DKInsExtractUserUID(id user) {
    if (!user) return nil;
    for (NSString *selName in @[ @"userID", @"uid" ]) {
        SEL sel = NSSelectorFromString(selName);
        if ([user respondsToSelector:sel]) {
            id val = ((id (*)(id, SEL))objc_msgSend)(user, sel);
            if ([val isKindOfClass:NSString.class] && [(NSString *)val length] > 0) return (NSString *)val;
        }
    }
    return nil;
}

static void DKInsSyncAvatarFromProfilePictureView(UIView *picView, id user) {
    if (!picView) return;
    NSString *uid = DKInsExtractUserUID(user);
    DKInsRecordProfilePictureViewUserID(picView, uid);
    if (!NSThread.isMainThread || !DKInstagramAuthorOverlayActive() || !uid.length) return;
    UIResponder *r = picView.nextResponder;
    Class interCls = %c(AWEPlayInteractionViewController);
    while (r && ![r isKindOfClass:interCls]) r = r.nextResponder;
    if (!r) return;
    AWEPlayInteractionViewController *vc = (AWEPlayInteractionViewController *)r;
    DKInstagramAuthorView *card = objc_getAssociatedObject(vc, &kDKInsAuthorViewKey);
    if (!card || card.hasAvatarImage) return;
    DKInsAuthorSnapshot *snap = DKInsReadAuthorSnapshotFast(vc, NO);
    if (snap.liveAvatarImage && [snap.authorUID isEqualToString:uid]) {
        [card updateAvatarImage:snap.liveAvatarImage];
    }
}

@interface AWEFeedViewCell : UITableViewCell
- (void)configWithModel:(id)model;
- (void)configureWithModel:(id)model;
- (void)configureWithModelDeferringInteraction:(id)model;
@end

@interface AWEFeedCellViewController : UIViewController
- (void)configureWithModel:(id)model;
@end

%group DKInsFeedCellPrebindConfigHooks
%hook AWEFeedViewCell
- (void)configWithModel:(id)model {
    %orig;
    DKInsOffscreenPrebindCellModel(self, model);
}
%end
%end

%group DKInsFeedCellPrebindConfigureHooks
%hook AWEFeedViewCell
- (void)configureWithModel:(id)model {
    %orig;
    DKInsOffscreenPrebindCellModel(self, model);
}
%end
%end

%group DKInsFeedCellPrebindDeferHooks
%hook AWEFeedViewCell
- (void)configureWithModelDeferringInteraction:(id)model {
    %orig;
    DKInsOffscreenPrebindCellModel(self, model);
}
%end
%end

%group DKInsFeedCellReuseHooks
%hook AWEFeedViewCell
- (void)prepareForReuse {
    AWEPlayInteractionViewController *ic = DKInsFindInteractionVCFromOwner(self);
    if (ic) {
        DKInsBindPendingInteractionModel(ic, nil);
        if (ic.isViewLoaded) DKInsClearProfilePicBoundUIDInRoot(ic.view);
    }
    %orig;
}
%end
%end

%group DKInsFeedCellVCConfigureHooks
%hook AWEFeedCellViewController
- (void)configureWithModel:(id)model {
    %orig;
    DKInsOffscreenPrebindCellModel(self, model);
}
%end
%end

%group DKInsFeedAvatarPrewarmHooks
%hook AWEFeedTableViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (DKInstagramAuthorOverlayActive() && DKInstagramShowsAuthorAvatar()) {
        if (!objc_getAssociatedObject(self, &kDKInsPendingAvatarPrewarmRowKey))
            objc_setAssociatedObject(self, &kDKInsPendingAvatarPrewarmRowKey, @0, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInsScheduleAvatarPrewarm(self);
    }
}
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (DKInstagramAuthorOverlayActive()) {
        if (DKInstagramShowsAuthorAvatar()) {
            objc_setAssociatedObject(self, &kDKInsPendingAvatarPrewarmRowKey, @(indexPath.row), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (!tableView.dragging && !tableView.decelerating && !DKVideoSwitchSpeedIsAnimatingTable(tableView))
                DKInsScheduleAvatarPrewarm(self);
        }
        AWEPlayInteractionViewController *ic = DKInsFindInteractionVCFromOwner(cell);
        if (ic && ic.isViewLoaded) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            [UIView performWithoutAnimation:^{
                DKInsSyncAuthorOverlay(ic, YES);
            }];
            [CATransaction commit];
        }
    }
    %orig;
}
%end
%end

%group DKInsProfilePicUserHooks
%hook AWEPlayInteractionUserProfilePictureView
- (void)configWithUser:(id)user enterFrom:(id)enterFrom {
    DKInsRecordProfilePictureViewUserID(self, DKInsExtractUserUID(user));
    %orig;
    DKInsSyncAvatarFromProfilePictureView(self, user);
}
%end
%end

%group DKInsProfilePicUserModelHooks
%hook AWEPlayInteractionUserProfilePictureView
- (void)configWithUser:(id)user enterFrom:(id)enterFrom awemodel:(id)model {
    DKInsRecordProfilePictureViewUserID(self, DKInsExtractUserUID(user));
    %orig;
    DKInsSyncAvatarFromProfilePictureView(self, user);
}
%end
%end

// 图三/图四：Instagram 评论区 30pt 大倒角 + 顶部下拉关闭小白条 + 列表顶部展开文案与发布日期头
%group DKInsCommentCaptionHooks
%hook AWECommentContainerViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKInsSyncCommentSheetChrome(self);
    DKInsSyncCommentCaptionHeader(self);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    DKInsSyncCommentSheetChrome(self);
    DKInsSyncCommentCaptionHeader(self);
}

- (void)viewDidLayoutSubviews {
    %orig;
    DKInsSyncCommentSheetChrome(self);
    DKInsSyncCommentCaptionHeader(self);
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    // 半屏 (AFDContainerViewController) <-> 全屏 (AWECommentFullScreenContainerViewController) 交互拖拽切换期间，
    // 抖音先 removeFromSuperview 再 addSubview 到新容器，中间瞬态 self.viewIfLoaded.window 为 nil！
    // 延迟核实面板是否真正关闭退出，严禁在下拉/往回拉搬家瞬态误拆展开文案头。
    if (self.viewIfLoaded.window) return;
    DKProgressOffsetRequestDockResync();
    __weak UIViewController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.38 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIViewController *cvc = weakSelf;
        if (!cvc) return;
        if (cvc.viewIfLoaded.window) {
            DKInsSyncCommentSheetChrome(cvc);
            DKInsSyncCommentCaptionHeader(cvc);
            return;
        }
        if (!cvc.parentViewController && !cvc.presentingViewController) {
            DKInsDetachCommentCaptionHeader(cvc);
            DKInsRestoreCommentSheetChrome(cvc);
        }
    });
}

%end
%end

static CGPoint DKInsPreserveCaptionHeaderContentOffset(UIScrollView *scroll, CGPoint proposed) {
    if (!scroll || [objc_getAssociatedObject(scroll, &kDKInsCommentApplyingOffsetKey) boolValue]
        || [objc_getAssociatedObject(scroll, &kDKInsCommentApplyingInsetKey) boolValue]) {
        return proposed;
    }
    DKInstagramCommentCaptionHeaderView *header = objc_getAssociatedObject(scroll, &kDKInsCommentScrollHeaderRefKey);
    NSNumber *deltaNum = objc_getAssociatedObject(scroll, &kDKInsCommentAddedTopInsetKey);
    CGFloat delta = deltaNum.doubleValue;
    if (!header || header.superview != scroll || delta <= 0.25) return proposed;

    CGFloat topRestY = -scroll.adjustedContentInset.top;
    if (topRestY >= -0.5) return proposed;

    CGFloat currentY = scroll.contentOffset.y;
    UIPanGestureRecognizer *pan = scroll.panGestureRecognizer;
    UIGestureRecognizerState panState = pan.state;
    BOOL panActive = (panState == UIGestureRecognizerStateBegan || panState == UIGestureRecognizerStateChanged);
    CGFloat panVelY = panActive ? [pan velocityInView:scroll.window ?: scroll].y : 0.0;
    CGFloat panTransY = panActive ? [pan translationInView:scroll.window ?: scroll].y : 0.0;

    // 抖音半屏评论面板下拉手势联动器在识别到面板下拽时，会强行把列表 contentOffset 钉死到 CGPointZero (y = 0)，
    // 导致位于 [-headerH, 0) 负坐标区间的展开文案头被瞬间推到视口上方截断，松手往回拉回半屏后文案彻底不见！
    if (fabs(proposed.y) <= 0.75) {
        if (currentY < -1.0) {
            BOOL abruptClampToZero = (proposed.y - currentY) > 8.0;
            BOOL pullingSheetDown = (!panActive || panVelY >= -15.0 || panTransY > 0.0);
            if (abruptClampToZero || pullingSheetDown) {
                proposed.y = (currentY <= topRestY + 2.0) ? topRestY : currentY;
                return proposed;
            }
        } else if (panActive && panVelY > 35.0 && currentY <= 24.0) {
            // 用户从评论列表向下拉回顶部时，放行负向 contentOffset 以自然滑出顶部展开文案，禁止被钉死在 0。
            CGFloat stepDown = fmin(28.0, fmax(4.0, panVelY / 60.0));
            proposed.y = fmax(topRestY, currentY - stepDown);
            return proposed;
        }
    }
    return proposed;
}

%group DKInsCommentListInsetHooks
%hook AWEListKitMagicCollectionView

- (void)setContentOffset:(CGPoint)contentOffset {
    %orig(DKInsPreserveCaptionHeaderContentOffset(self, contentOffset));
}

- (void)setContentOffset:(CGPoint)contentOffset animated:(BOOL)animated {
    %orig(DKInsPreserveCaptionHeaderContentOffset(self, contentOffset), animated);
}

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

- (void)layoutSubviews {
    %orig;
    DKInstagramCommentCaptionHeaderView *header = objc_getAssociatedObject(self, &kDKInsCommentScrollHeaderRefKey);
    if (!header || ![header isKindOfClass:DKInstagramCommentCaptionHeaderView.class]) return;
    if (header.superview != self) {
        DKInsWeakAuthorOwnerBox *ownerBox = objc_getAssociatedObject(self, &kDKInsCommentScrollOwnerVCKey);
        UIViewController *ownerCVC = (UIViewController *)ownerBox.vc;
        if (ownerCVC && objc_getAssociatedObject(ownerCVC, &kDKInsCommentHeaderViewKey) == header) {
            [self addSubview:header];
        } else {
            return;
        }
    }

    CGFloat w = CGRectGetWidth(self.bounds);
    if (w < 160.0) return;
    CGFloat headerH = ceil([header preferredHeightForWidth:w]);
    if (headerH <= 1.0) return;

    CGRect targetFrame = CGRectMake(0.0, -headerH, w, headerH);
    if (!CGRectEqualToRect(header.frame, targetFrame)) {
        header.frame = targetFrame;
    }
    if (header.hidden) header.hidden = NO;
    if (header.alpha < 0.99) header.alpha = 1.0;

    // 防止 IGListKit 批量刷新、置顶区重排或全屏切换期间将 contentInset.top 清零导致往下拉看评论时文案消失
    NSNumber *nativeNum = objc_getAssociatedObject(self, &kDKInsCommentNativeTopInsetKey);
    CGFloat nativeTop = nativeNum ? nativeNum.doubleValue : 0.0;
    if (self.contentInset.top < nativeTop + headerH - 0.5
        && ![objc_getAssociatedObject(self, &kDKInsCommentApplyingInsetKey) boolValue]) {
        DKInsSetScrollTopInsetDelta(self, headerH, NO);
    }
}

%end
%end

%ctor {
    %init;
    if (NSClassFromString(@"AFDNewFastReplyView")) {
        %init(DKInsFastReplyLayout);
        gInsReplyLayoutHooked = YES;
    }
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
    if (feedCls && class_getInstanceMethod(feedCls, @selector(tableView:willDisplayCell:forRowAtIndexPath:))) {
        %init(DKInsFeedAvatarPrewarmHooks);
    }
    Class feedCellCls = NSClassFromString(@"AWEFeedViewCell");
    if (feedCellCls) {
        if (class_getInstanceMethod(feedCellCls, NSSelectorFromString(@"configWithModel:"))) {
            %init(DKInsFeedCellPrebindConfigHooks);
        }
        if (class_getInstanceMethod(feedCellCls, NSSelectorFromString(@"configureWithModel:"))) {
            %init(DKInsFeedCellPrebindConfigureHooks);
        }
        if (class_getInstanceMethod(feedCellCls, NSSelectorFromString(@"configureWithModelDeferringInteraction:"))) {
            %init(DKInsFeedCellPrebindDeferHooks);
        }
        if (class_getInstanceMethod(feedCellCls, @selector(prepareForReuse))) {
            %init(DKInsFeedCellReuseHooks);
        }
    }
    Class feedCellVCCls = NSClassFromString(@"AWEFeedCellViewController");
    if (feedCellVCCls && class_getInstanceMethod(feedCellVCCls, NSSelectorFromString(@"configureWithModel:"))) {
        %init(DKInsFeedCellVCConfigureHooks);
    }
    Class picViewCls = NSClassFromString(@"AWEPlayInteractionUserProfilePictureView");
    if (picViewCls) {
        if (class_getInstanceMethod(picViewCls, NSSelectorFromString(@"configWithUser:enterFrom:"))) {
            %init(DKInsProfilePicUserHooks);
        }
        if (class_getInstanceMethod(picViewCls, NSSelectorFromString(@"configWithUser:enterFrom:awemodel:"))) {
            %init(DKInsProfilePicUserModelHooks);
        }
    }
}
