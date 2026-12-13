//
//  DKVideoPageChrome.xm
//  视频页、图文页与直播预览的页面级修饰：背景色延伸至底栏、评论态顶部黑遮罩、底部压暗渐变拉伸、
//  图文缩放抑制、直播预览 HUD 抬升，以及视频容器几何的两处重钉。
//  进度条底边的黑垫层见 DKProgressUnderline。
//
//  几何本身（容器该多大）统一由 DKVideoGeometry.xm 定义与拦截，本文件只负责在写入被放行
//  之后把它按回去，并处理钉住之后暴露出来的那些页面元素。
//

#import "DouyinHeaders.h"
#import "DKVideoFullscreen.h"
#import "DKVideoFeedTable.h"
#import "DKGlassTabBar.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKSmartClean.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <math.h>

// 结构签名的统一容差：覆盖 @3x 像素对齐与进度条收放时的亚像素漂移。
static const CGFloat kDKSignatureTolerance = 0.5;

static Class DKMergeClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cls = NSClassFromString(@"AWEDPlayerViewController_Merge");
    });
    return cls;
}

#pragma mark - 全屏目标判定

static AWEDPlayerViewController_Merge *DKMergeForView(UIView *view) {
    Class mergeCls = DKMergeClass();
    if (!mergeCls) return nil;

    UIResponder *responder = view.nextResponder;
    for (NSUInteger i = 0; responder && i < 40; i++) {
        if ([responder isKindOfClass:mergeCls]) {
            return (AWEDPlayerViewController_Merge *)responder;
        }
        responder = responder.nextResponder;
    }
    return nil;
}

// 底部渐变要不要拉伸，取决于这条视频的容器有没有被钉得比自然高度更高——只有详情页那几页
// 会出现这种情况（首页/朋友页靠撑高 feed 表，渐变本来就在满高容器里）。
static BOOL DKMergeIsStretchedTarget(AWEDPlayerViewController_Merge *merge) {
    if (!merge || !merge.isViewLoaded) return NO;

    UIView *view = merge.view;
    CGRect target = DKVideoContainerTargetFrame(view);
    if (CGRectIsNull(target) || !view.superview) return NO;
    return CGRectGetHeight(target)
        > CGRectGetHeight(view.superview.bounds) + kDKSignatureTolerance;
}

#pragma mark - 视频容器重钉

// 两条重钉路径各补一个缺口，都不是冗余：
//   · willDisplay —— 钉位目标里「要不要拉满」是 model 的函数（图文/横屏/宽高比）。抖音复用 cell 时
//     可能先写 frame 后绑 model，写入那一刻算出的目标偏小；写完之后 frame 已等于抖音想要的值、
//     不会再写第二次，而预备 cell 是 hidden 的、不脏也不再布局，滑过去就是不全屏。
//     willDisplay 是 model 与视图层级都已就位、且一定早于用户看见的那一刻。
//   · viewDidLayoutSubviews —— 容器还没进 Cell 时算不出满高，那几次写入只能放行。
//     好友聊天页实测同一页两条 cell，一条 926 一条留在 843，就是这个缺口补上的。
// 补正后 frame 与目标一致，下一轮不再写，不会成环。
static NSUInteger gPinWillDisplay = 0;
static NSUInteger gPinLayout = 0;
static NSHashTable<UIViewController *> *gDKSeenMergeControllers = nil;

NSString *DKVideoContainerPinStats(void) {
    return [NSString stringWithFormat:@"willDisplay 重钉=%lu  布局后兜底=%lu",
            (unsigned long)gPinWillDisplay, (unsigned long)gPinLayout];
}

static BOOL DKPinMergeToTarget(UIViewController *merge) {
    if (!merge) return NO;
    if (!gDKSeenMergeControllers) gDKSeenMergeControllers = [NSHashTable weakObjectsHashTable];
    [gDKSeenMergeControllers addObject:merge];
    UIView *view = merge.viewIfLoaded;
    if (!view) return NO;

    CGRect target = DKVideoContainerTargetFrame(view);
    if (CGRectIsNull(target) || DKRectsClose(view.frame, target)) return NO;

    view.frame = target;
    return YES;
}

%hook AWEDPlayerViewController_Merge

- (void)willDisplay {
    %orig;
    if (DKPinMergeToTarget(self)) gPinWillDisplay++;
}

- (void)viewDidLayoutSubviews {
    %orig;
    if (DKPinMergeToTarget(self)) gPinLayout++;
}

// 抖音展开评论区时靠这里把视频缩成小窗。两个开关任一开着，容器都由我们钉着，
// 缩放只会让玻璃背后只剩黑底、并留下顶部那条黑遮罩，一律压掉。
- (void)videoDidShrink {
    if ((!DKVideoFullscreenOn() && !DKCommentFreezeOn()) || DKVideoIsProfileCoverPreview(self.viewIfLoaded)
        || DKVideoUsesNativeSearchGeometry(self.viewIfLoaded, self)) {
        %orig;
        return;
    }

    UIView *gradient = self.gradientBackgroundView;
    if (gradient && gradient.alpha < 1.0) {
        gradient.alpha = 1.0;
    }
}

%end

#pragma mark - 背景延伸至底栏

static char kDKBackdropAppliedKey;    // 挂内容控制器：是否接管过
static char kDKCellBackdropKey;       // 挂承载视图：原背景色

// 内容下方那块空区由哪一层兜住，各页不同（好友页是 Cell contentView，搜索页是铺满且不透明的
// CellVC.view）。故动态求：从内容根往上，第一个高度超过它底边的祖先才是会露出来的那层。
static UIView *DKBackdropCanvas(UIView *anchor) {
    UIView *contentView = DKCellContentView(anchor);
    if (!contentView) return nil;

    for (UIView *ancestor = anchor.superview; ancestor; ancestor = ancestor.superview) {
        CGRect rect = [anchor convertRect:anchor.bounds toView:ancestor];
        if (CGRectGetHeight(ancestor.bounds)
            > CGRectGetMaxY(rect) + kDKSignatureTolerance) {
            return ancestor;
        }
        if (ancestor == contentView) break;
    }
    return nil;
}

// 承载层会随页面/布局变化，按标记回收，不假设它是哪一个。
static void DKRestoreBackdrop(UIView *anchor, UIView *except) {
    UIView *ancestor = anchor.superview;
    for (NSUInteger i = 0; ancestor && i < 12; i++, ancestor = ancestor.superview) {
        if (ancestor == except) continue;

        id baseline = objc_getAssociatedObject(ancestor, &kDKCellBackdropKey);
        if (!baseline) continue;

        ancestor.backgroundColor =
            baseline == [NSNull null] ? nil : (UIColor *)baseline;
        objc_setAssociatedObject(
            ancestor,
            &kDKCellBackdropKey,
            nil,
            OBJC_ASSOCIATION_RETAIN_NONATOMIC
        );
    }
}

// 其他比例视频：把 playerBackgroundView 的色涂到 anchor 下方会露出来的祖先上。
// owner 记「接管过没有」；color 为 nil 表示本条不需要延伸。图文不走这里——它钉的是
// AWEKnowledgeGradientView 自身高度（见下方），不取样另涂。
static void DKSyncBackdrop(id owner, UIView *anchor, UIColor *color) {
    BOOL applied = objc_getAssociatedObject(owner, &kDKBackdropAppliedKey) != nil;
    // 绝大多数内容没有原生背景，这里直接退出，不做任何链式遍历。
    if (!anchor || (!color && !applied)) return;

    UIView *canvas = (color && DKVideoFeedBackdropActive(anchor)) ? DKBackdropCanvas(anchor) : nil;

    DKRestoreBackdrop(anchor, canvas);
    if (!canvas) {
        objc_setAssociatedObject(owner, &kDKBackdropAppliedKey, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    if (!objc_getAssociatedObject(canvas, &kDKCellBackdropKey)) {
        objc_setAssociatedObject(canvas, &kDKCellBackdropKey,
                                 canvas.backgroundColor ?: (id)[NSNull null],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (![canvas.backgroundColor isEqual:color]) {
        canvas.backgroundColor = color;
    }
    objc_setAssociatedObject(owner, &kDKBackdropAppliedKey, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// 原生访问入口覆盖显示容器持有背景的路径；缺少该入口的宿主沿用控制器属性。
// 只跟随已挂载且可见的背景层。
static UIColor *DKPlayerBackdropColor(AWEPlayVideoViewController *controller) {
    UIView *backdrop = [controller respondsToSelector:@selector(getPlayerBackgroundView)]
        ? [controller getPlayerBackgroundView] : controller.playerBackgroundView;
    return (backdrop.superview && !backdrop.hidden) ? backdrop.backgroundColor : nil;
}

static Class DKRichContentContainerClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cls = NSClassFromString(@"RichContentContainerViewController");
    });
    return cls;
}

// 图文 cell 内仍嵌着一套 Merge/PlayVideo（alpha=0）。它与 RichContent 共用祖先链；
// 若让嵌套播放器继续 DKSyncBackdrop，会用黑底或 restore 把图文渐变末色清掉，
// 表现就是「偶发」底栏与图文背景不统一（beta5 导出：同页 contentView 有时透明有时已涂色）。
static BOOL DKIsUnderRichContent(UIViewController *controller) {
    Class richCls = DKRichContentContainerClass();
    if (!richCls) return NO;
    for (NSUInteger i = 0; controller && i < 12; i++) {
        if ([controller isKindOfClass:richCls]) return YES;
        controller = controller.parentViewController;
    }
    return NO;
}

static NSHashTable<AWEPlayVideoViewController *> *gDKSeenPlayVideoControllers;

static void DKSyncPlayerBackdrop(AWEPlayVideoViewController *controller) {
    if (!controller) return;
    if (!gDKSeenPlayVideoControllers) gDKSeenPlayVideoControllers = [NSHashTable weakObjectsHashTable];
    [gDKSeenPlayVideoControllers addObject:controller];
    if (DKIsUnderRichContent(controller)) return;
    UIView *view = controller.viewIfLoaded;
    BOOL active = !DKVideoIsProfileCoverPreview(view) && DKVideoFeedBackdropActive(view);
    DKSyncBackdrop(controller, view, active ? DKPlayerBackdropColor(controller) : nil);
}

%hook AWEPlayVideoViewController

- (void)setPlayerBackgroundView:(UIView *)backgroundView {
    %orig;
    DKSyncPlayerBackdrop(self);
}

// 原生更新会同步转发到显示容器，返回时背景已经落色并挂载。
- (void)updatePlayerBackgroundViewIfNeededWhenLandscape:(BOOL)landscape fromHomepageHot:(BOOL)fromHomepageHot {
    %orig;
    DKSyncPlayerBackdrop(self);
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKSyncPlayerBackdrop(self);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    DKSyncPlayerBackdrop(self);
}

- (void)viewDidLayoutSubviews {
    %orig;
    DKSyncPlayerBackdrop(self);
}

%end

#pragma mark - 图文

static NSHashTable<UIView *> *gDKManagedVisualViews;
static char kDKRichClipKey;
static char kDKKnowledgeTransformKey;
static char kDKRichGradientTransformKey;
static char kDKVideoGradientTransformKey;
static char kDKLiveChromeTransformKey;
static char kDKLiveBoundsLiftKey;
static BOOL gDKLiveApplyingBounds = NO;

// center/bounds/anchorPoint 不受 transform 影响，可据此还原应用 transform 前的几何。
static CGRect DKIdentityFrameInSuperview(UIView *view) {
    CGFloat width = CGRectGetWidth(view.bounds);
    CGFloat height = CGRectGetHeight(view.bounds);
    CGFloat minX = view.center.x - width * view.layer.anchorPoint.x;
    CGFloat minY = view.center.y - height * view.layer.anchorPoint.y;
    return CGRectMake(minX, minY, width, height);
}

// 只接管原本没有 transform 的目标；首次修改时保存原值，恢复时不影响其他功能的状态。
static BOOL DKApplyVerticalStretch(
    UIView *view,
    const void *baselineKey,
    CGFloat top,
    CGFloat targetBottom
) {
    if (!view) return NO;

    CGFloat height = CGRectGetHeight(view.bounds);
    if (height <= 0.0 || targetBottom <= top + height + kDKSignatureTolerance) {
        return NO;
    }

    CGFloat scaleY = (targetBottom - top) / height;
    if (scaleY <= 1.0 + 1e-4) return NO;

    NSValue *baseline = objc_getAssociatedObject(view, baselineKey);
    if (!baseline) {
        if (!CGAffineTransformIsIdentity(view.transform)) return NO;
        baseline = [NSValue valueWithCGAffineTransform:view.transform];
        objc_setAssociatedObject(view, baselineKey, baseline,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    CGAffineTransform transform = CGAffineTransformMake(
        1.0, 0.0, 0.0, scaleY, 0.0, (height / 2.0) * (scaleY - 1.0));
    if (!CGAffineTransformEqualToTransform(view.transform, transform)) {
        view.transform = transform;
    }
    return YES;
}

// 纵向平移，用于把被撑高顶下去的 chrome 抬回原位。与上面的拉伸同一套接管规则：
// 只接管原本没有 transform 的目标（抖音自己在动它就让开），首次接管时存下原值。
static BOOL DKApplyVerticalLift(UIView *view, const void *baselineKey, CGFloat lift) {
    if (!view || lift <= kDKSignatureTolerance) return NO;

    NSValue *baseline = objc_getAssociatedObject(view, baselineKey);
    if (!baseline) {
        if (!CGAffineTransformIsIdentity(view.transform)) return NO;
        baseline = [NSValue valueWithCGAffineTransform:view.transform];
        objc_setAssociatedObject(view, baselineKey, baseline,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    CGAffineTransform transform = CGAffineTransformMakeTranslation(0.0, -lift);
    if (!CGAffineTransformEqualToTransform(view.transform, transform)) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:^{
            view.transform = transform;
        }];
        [CATransaction commit];
    }
    return YES;
}

static void DKRestoreTransformBaseline(UIView *view, const void *baselineKey) {
    NSValue *baseline = objc_getAssociatedObject(view, baselineKey);
    if (!baseline) return;

    CGAffineTransform target = baseline.CGAffineTransformValue;
    if (!CGAffineTransformEqualToTransform(view.transform, target)) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:^{
            view.transform = target;
        }];
        [CATransaction commit];
    }
    objc_setAssociatedObject(view, baselineKey, nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// 图文向 Cell 底部溢出时，只解除真实阻挡它的裁剪层；原本不裁剪的视图不接管。
static void DKAllowRichOverflow(UIView *view) {
    if (!view) return;

    if (!objc_getAssociatedObject(view, &kDKRichClipKey)) {
        if (!view.clipsToBounds) return;
        objc_setAssociatedObject(view, &kDKRichClipKey, @YES,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [gDKManagedVisualViews addObject:view];
    }
    if (view.clipsToBounds) view.clipsToBounds = NO;
}

static void DKRestoreRichOverflow(UIView *view) {
    if (!objc_getAssociatedObject(view, &kDKRichClipKey)) return;

    view.clipsToBounds = YES;
    objc_setAssociatedObject(view, &kDKRichClipKey, nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static Class DKKnowledgeGradientClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cls = NSClassFromString(@"AWEKnowledgeGradientView");
    });
    return cls;
}

// 图文的可见背景是列表控制器下的这一层渐变，与图片 / LivePhoto 等内容类型无关（它是整页的
// 背景层，不是单个 cell 的）。容器自己的 richBackgroundColor 实测恒为不透明黑——那正是被渐变
// 盖住的那块黑底，拿它去延伸等于把黑涂到黑上，所以这里不留那条回退。
// CAGradientLayer.colors 恒为 CGColorRef，末色即容器底边处的颜色。供探针读取。
UIColor *DKRichBackdropColor(UIViewController *container) {
    Class gradientCls = DKKnowledgeGradientClass();
    UIView *listView =
        ((RichContentContainerViewController *)container).contentListViewController.viewIfLoaded;
    if (!gradientCls || !listView) return nil;

    for (UIView *subview in listView.subviews) {
        if (subview.hidden || ![subview isKindOfClass:gradientCls]) continue;

        CALayer *layer = subview.layer;
        if (![layer isKindOfClass:CAGradientLayer.class]) return nil;

        id last = ((CAGradientLayer *)layer).colors.lastObject;
        return last ? [UIColor colorWithCGColor:(__bridge CGColorRef)last] : nil;
    }
    return nil;
}

// 图文底色层是 AWEKnowledgeGradientView。不能改它的 frame：父布局每轮写回 843，
// 我们在 setFrame:/layoutSubviews 里撑到 926 会与父互相追赶，主线程卡死 →
// 看门狗 0x8BADF00D（beta6 崩溃：EXC_CRASH SIGKILL / FRONTBOARD 8BADF00D，
// 栈在 layoutSublayers / layoutBelowIfNeeded / UITableView 建 cell）。
//
// 与同文件 AWEGradientView 压暗拉伸同一手段：只叠 transform，不触发布局环；
// 容器 clipsToBounds 放开后，渐变视觉上铺进 Cell 满高（好友页 843→926）。
static void DKSyncRichClips(UIView *view) {
    if (!view) return;

    CGFloat full = DKVideoFeedBackdropActive(view) ? DKFullCellHeight(view) : 0.0;
    if (full > CGRectGetHeight(view.bounds) + kDKSignatureTolerance) {
        DKAllowRichOverflow(view);
        return;
    }

    DKRestoreRichOverflow(view);
}

static void DKSyncKnowledgeGradientStretch(UIView *gradient) {
    if (!gradient) return;

    CGFloat height = CGRectGetHeight(gradient.bounds);
    CGFloat full = DKVideoFeedBackdropActive(gradient) ? DKFullCellHeight(gradient) : 0.0;

    if (height > 0.0 && full > height + kDKSignatureTolerance
        && DKApplyVerticalStretch(
            gradient,
            &kDKKnowledgeTransformKey,
            0.0,
            full
        )) {
        [gDKManagedVisualViews addObject:gradient];
        return;
    }

    DKRestoreTransformBaseline(gradient, &kDKKnowledgeTransformKey);
}

// 请求图文集合视图重新布局，由其布局回调同步居中、裁剪与贴底压暗。
static void DKInvalidateRichCollections(UIView *root) {
    static Class collectionCls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ collectionCls = NSClassFromString(@"AWEStoryContainerCollectionView"); });
    for (UIView *child in root.subviews) {
        if (collectionCls && [child isKindOfClass:collectionCls]) {
            [child setNeedsLayout];
        } else {
            DKInvalidateRichCollections(child);
        }
    }
}

// 图文的顶层容器，三种图文列表实现都挂在它下面。
//
// · 缩放：updateShrinkState: 是图文版的 videoDidShrink。
// · 背景：放开 clips，渐变用 transform 视觉延伸（见 AWEKnowledgeGradientView）。
%hook RichContentContainerViewController

- (void)updateShrinkState:(BOOL)shrink insets:(UIEdgeInsets)insets animated:(BOOL)animated {
    // 抑制时一律不调 %orig：class-dump 把 insets 折叠成 (struct)，真实类型只能按参数名推断，
    // 不重新编组它就不依赖这个推断；放行走裸 %orig，Logos 原样透传实参。
    if (shrink && (DKVideoFullscreenOn() || DKCommentFreezeOn())) return;
    %orig;
}

- (void)updateShrinkState:(BOOL)shrink
                   insets:(UIEdgeInsets)insets
                 animated:(BOOL)animated
        animationDuration:(double)duration {
    if (shrink && (DKVideoFullscreenOn() || DKCommentFreezeOn())) return;
    %orig;
}

- (void)viewDidLayoutSubviews {
    %orig;
    DKSyncRichClips(self.viewIfLoaded);
}

// 转场期间集合视图的布局会撤掉贴底压暗的拉伸，转场结束后不一定再布局，这里补一轮。
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (DKVideoFullscreenOn() || DKVideoSearchViewportActive(DKFeedTableForView(self.viewIfLoaded))) {
        DKInvalidateRichCollections(self.contentListViewController.viewIfLoaded);
    }
}

%end

%hook AWEKnowledgeGradientView

- (void)layoutSubviews {
    %orig;
    DKSyncKnowledgeGradientStretch(self);
}

%end

#pragma mark - 评论态 HUD 顶部遮罩

// 评论展开时抖音会在 HUD 顶部现场插入一条「安全区高 × 满宽」的纯黑遮罩，
// 它是「视频缩小」态的产物，被强钉满屏的视频顶上去就成了黑边。
static char kDKStatusBarCoverHiddenKey;

// 遮罩的高度是**窗口**安全区高，尺子也必须取窗口的：HUD 根视图在 table cell 里，它自己的安全区
// 随 cell 在滚动视图中的位置变化，滑到不覆盖窗口顶部安全区的位置就是 0，签名会整条失配。
CGFloat DKHUDStatusBarCoverHeight(UIView *hudView) {
    UIWindow *window = hudView.window;
    return window ? window.safeAreaInsets.top : hudView.safeAreaInsets.top;
}

static UIView *DKFindHUDStatusBarCover(UIView *hudView) {
    CGFloat safeTop = DKHUDStatusBarCoverHeight(hudView);
    CGFloat width = CGRectGetWidth(hudView.bounds);
    if (safeTop <= 1.0 || width <= 0.0) return nil;

    for (UIView *view in hudView.subviews) {
        if (object_getClass(view) != [UIView class]) continue;
        if (!view.opaque || view.hidden) continue;

        CGRect frame = view.frame;
        if (fabs(CGRectGetMinX(frame)) > 1.0
            || fabs(CGRectGetMinY(frame)) > 1.0
            || fabs(CGRectGetWidth(frame) - width) > 1.0
            || fabs(CGRectGetHeight(frame) - safeTop) > 2.0) {
            continue;
        }
        if (DKColorIsOpaqueBlack(view.backgroundColor)) return view;
    }
    return nil;
}

// 判据就是两个开关本身：这条遮罩只在评论展开时出现，而那一刻视频容器必被其中一个钉住，
// 遮罩就成了纯粹的黑边。额外要求「找得到 Merge 且比例达标」会让横屏永远留着黑边。
void DKHUDStatusBarCoverSync(UIViewController *interaction) {
    UIView *hudView = interaction.viewIfLoaded;
    if (!hudView) return;

    if (DKVideoFullscreenOn() || DKCommentFreezeOn()) {
        UIView *cover = DKFindHUDStatusBarCover(hudView);
        if (cover) {
            cover.hidden = YES;
            objc_setAssociatedObject(
                cover,
                &kDKStatusBarCoverHiddenKey,
                @YES,
                OBJC_ASSOCIATION_RETAIN_NONATOMIC
            );
        }
        return;
    }

    for (UIView *view in hudView.subviews) {
        if (!objc_getAssociatedObject(view, &kDKStatusBarCoverHiddenKey)) continue;
        view.hidden = NO;
        objc_setAssociatedObject(
            view,
            &kDKStatusBarCoverHiddenKey,
            nil,
            OBJC_ASSOCIATION_RETAIN_NONATOMIC
        );
    }
}

// DKVideoFeedTable.xm 也在同一个方法上挂了一层（HUD 高度的布局后补正），两处分属两个功能、
// 各自跟着自己的模块走，串联生效，互不依赖。
%hook AWEPlayInteractionViewController

- (void)viewDidLayoutSubviews {
    %orig;
    DKHUDStatusBarCoverSync(self);
}

%end

#pragma mark - 底部压暗渐变

%hook AWEDPlayerComponentInteraction

- (void)addGradientViews {
    %orig;
    if (!DKVideoFullscreenOn()) return;

    AWEAwemeModel *model = self.model;
    AWEVideoModel *video = model.video;
    double width = video.width.doubleValue;
    double height = video.height.doubleValue;
    if (model.awemeType == 68 || width <= 0.0 || height <= 0.0 || width <= height) return;

    // 渐变创建后同步宿主显隐判定，覆盖播放器已提前就绪的首次展示。
    [self hideGradientViewIfNeeded:self.playerController];
}

%end

// 只叠 transform，不改 frame（防布局环 / 0x8BADF00D）。
//
// 视频与图文的渐变同步点不同：视频在自身 layout 中层级已经完整；图文必须等横滑 collection
// 完成布局、可见 Cell 进入详情页 Cell 后再处理。两条路径分别持有自己的 transform 标记。

%hook AWEGradientView

- (void)layoutSubviews {
    %orig;

    // ① 视频：Merge 被钉得比父视图高时，容器内非贴底的压暗跟着撑满（旧逻辑，保留）。
    AWEDPlayerViewController_Merge *merge = DKMergeForView(self);
    if (DKMergeIsStretchedTarget(merge)) {
        UIView *container = self.superview;
        CGFloat height = CGRectGetHeight(self.bounds);
        if (container && height > 0.0) {
            CGFloat top = self.center.y - height / 2.0;
            CGFloat containerHeight = CGRectGetHeight(container.bounds);
            if (top > 1.0 && top + height < containerHeight - 1.0) {
                if (DKApplyVerticalStretch(
                    self,
                    &kDKVideoGradientTransformKey,
                    top,
                    containerHeight
                )) {
                    [gDKManagedVisualViews addObject:self];
                    return;
                }
            }
        }
    }

    DKRestoreTransformBaseline(self, &kDKVideoGradientTransformKey);
}

%end

static Class DKGradientClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cls = NSClassFromString(@"AWEGradientView");
    });
    return cls;
}

// 图文贴底压暗的结构签名：全宽、贴父底、顶边不在父顶。尺寸随设备和内容布局动态变化。
static BOOL DKIsRichBottomGradient(UIView *view) {
    Class gradientCls = DKGradientClass();
    UIView *parent = view.superview;
    if (!gradientCls || !parent || view.hidden || view.alpha <= 0.01
        || ![view isKindOfClass:gradientCls]) {
        return NO;
    }

    CGFloat parentWidth = CGRectGetWidth(parent.bounds);
    CGFloat parentHeight = CGRectGetHeight(parent.bounds);
    if (parentWidth <= 0.0 || parentHeight <= 0.0) return NO;

    CGRect frame = DKIdentityFrameInSuperview(view);
    CGFloat tolerance = MAX(kDKSignatureTolerance, 1.0);
    return fabs(CGRectGetMinX(frame)) <= tolerance
        && fabs(CGRectGetWidth(frame) - parentWidth) <= tolerance
        && fabs(CGRectGetMaxY(frame) - parentHeight) <= tolerance
        && CGRectGetMinY(frame) > tolerance;
}

static void DKCollectRichBottomGradients(UIView *root, NSMutableArray<UIView *> *output) {
    for (UIView *subview in root.subviews) {
        if (subview.hidden || subview.alpha <= 0.01) continue;
        if (DKIsRichBottomGradient(subview)) {
            [output addObject:subview];
            continue;
        }
        DKCollectRichBottomGradients(subview, output);
    }
}

static NSArray<UIView *> *DKRichBottomGradients(
    AWEStoryContainerCollectionView *collection
) {
    NSMutableArray<UIView *> *gradients = [NSMutableArray array];
    for (UICollectionViewCell *cell in collection.visibleCells) {
        DKCollectRichBottomGradients(cell, gradients);
    }
    return gradients;
}

static BOOL DKViewIsInCollection(UIView *view, UIView *collection) {
    return view == collection || [view isDescendantOfView:collection];
}

static void DKRestoreUnusedRichCollectionState(
    AWEStoryContainerCollectionView *collection,
    NSSet<UIView *> *activeGradients,
    NSSet<UIView *> *activeClipViews
) {
    for (UIView *view in gDKManagedVisualViews.allObjects) {
        if (!DKViewIsInCollection(view, collection)) continue;

        if (objc_getAssociatedObject(view, &kDKRichGradientTransformKey)
            && ![activeGradients containsObject:view]) {
            DKRestoreTransformBaseline(view, &kDKRichGradientTransformKey);
        }
        if (objc_getAssociatedObject(view, &kDKRichClipKey)
            && ![activeClipViews containsObject:view]) {
            DKRestoreRichOverflow(view);
        }
    }
}

static void DKSyncRichCollection(AWEStoryContainerCollectionView *collection) {
    NSArray<UIView *> *media = DKRichContentCenterCollection(collection);
    CGFloat contentHeight = CGRectGetHeight(collection.bounds);
    BOOL stretchRich = DKVideoFullscreenOn() || DKVideoSearchViewportActive(DKFeedTableForView(collection));
    CGFloat fullHeight = stretchRich ? DKFullCellHeight(collection) : 0.0;
    if (contentHeight <= 0.0
        || fullHeight <= contentHeight + kDKSignatureTolerance) {
        DKRestoreUnusedRichCollectionState(collection, [NSSet set], [NSSet set]);
        return;
    }

    NSMutableSet<UIView *> *activeGradients = [NSMutableSet set];
    NSMutableSet<UIView *> *activeClipViews = [NSMutableSet set];
    for (UIView *content in media) {
        UIView *canvas = DKCellContentView(content);
        for (UIView *ancestor = content.superview; ancestor && ancestor != canvas; ancestor = ancestor.superview) {
            DKAllowRichOverflow(ancestor);
            if (objc_getAssociatedObject(ancestor, &kDKRichClipKey)) [activeClipViews addObject:ancestor];
        }
    }
    // 集合视图布局回调里 Cell 还没排版，贴底压暗仍是上一轮按满高摆的位置，先排完再判定。
    for (UICollectionViewCell *cell in collection.visibleCells) [cell layoutIfNeeded];
    for (UIView *gradient in DKRichBottomGradients(collection)) {
        UIView *contentView = DKCellContentView(gradient);
        UIView *parent = gradient.superview;
        if (!contentView || !parent || ![gradient isDescendantOfView:collection]) continue;

        CGRect identityFrame = DKIdentityFrameInSuperview(gradient);
        CGFloat top = [parent convertPoint:identityFrame.origin toView:contentView].y;
        if (!DKApplyVerticalStretch(
            gradient,
            &kDKRichGradientTransformKey,
            top,
            fullHeight
        )) {
            continue;
        }

        [gDKManagedVisualViews addObject:gradient];
        [activeGradients addObject:gradient];

        for (UIView *ancestor = parent; ancestor; ancestor = ancestor.superview) {
            if (ancestor.clipsToBounds
                || objc_getAssociatedObject(ancestor, &kDKRichClipKey)) {
                DKAllowRichOverflow(ancestor);
                [activeClipViews addObject:ancestor];
            }
            if (ancestor == collection) break;
        }
    }

    DKRestoreUnusedRichCollectionState(collection, activeGradients, activeClipViews);
}

NSString *DKRichBottomGradientStats(UIView *collectionView) {
    Class collectionClass = NSClassFromString(@"AWEStoryContainerCollectionView");
    if (!collectionClass || ![collectionView isKindOfClass:collectionClass]) {
        return @"贴底压暗 = (集合视图无效)";
    }

    AWEStoryContainerCollectionView *collection =
        (AWEStoryContainerCollectionView *)collectionView;
    NSArray<UIView *> *gradients = DKRichBottomGradients(collection);
    if (gradients.count == 0) return @"贴底压暗 = (未命中)";

    UIView *gradient = gradients.firstObject;
    UIView *contentView = DKCellContentView(gradient);
    UIView *parent = gradient.superview;
    CGFloat bottom = 0.0;
    if (contentView && parent) {
        bottom = [parent convertPoint:
            CGPointMake(0.0, CGRectGetMaxY(gradient.frame))
            toView:contentView
        ].y;
    }

    NSUInteger clipping = 0;
    for (UIView *ancestor = parent; ancestor; ancestor = ancestor.superview) {
        if (ancestor.clipsToBounds) clipping++;
        if (ancestor == collection) break;
    }

    return [NSString stringWithFormat:
        @"贴底压暗 × %lu  frame=%@  bounds=%@  transform=%@  "
         "底边=%.1f/%.1f  裁剪阻断=%lu",
        (unsigned long)gradients.count,
        NSStringFromCGRect(gradient.frame),
        NSStringFromCGRect(gradient.bounds),
        NSStringFromCGAffineTransform(gradient.transform),
        bottom,
        contentView ? CGRectGetHeight(contentView.bounds) : 0.0,
        (unsigned long)clipping
    ];
}

%hook AWEStoryContainerCollectionView

- (void)layoutSubviews {
    %orig;
    DKSyncRichCollection(self);
}

%end

#pragma mark - 直播预览 HUD

// 直播预览的画面与背景按窗口尺寸排（容器只有 843 时 TTPlayerView2 已经是 926），撑高表对它们
// 没有影响；chrome 却是挂在容器高度上的——表撑高一个底栏后，「直播中」角标 / 昵称 / 简介 /
// 静音键 /「点击进入直播间」整体跟着容器底边下移 83pt，钻进悬浮底栏后面。要把它们抬回原位。
//
// **只能叠 transform，不能钉 frame**：0.5.3-beta1 钉过 AWELiveNewPreStreamViewController 的根视图，
// IESLive 每轮布局都按 Cell 满高重算它，与钉位互相追赶，进直播频道即卡死、约 10s 被看门狗杀掉。
// 位移量只由「Cell 满高 − 表撑高前的高度」决定，与被移动视图自己的 frame 无关，IESLive 怎么重排
// 都算出同一个值，天然不成环；命中测试跟随 transform，按钮照常可点。
//
// 抬升目标只有两个，都是 4 层容器上的**具名槽位**，不做任何遍历：
//
//   controlContainer ── IESLiveStackView（满高，约束驱动）
//                        ├─ IESLiveLayoutContainerView  顶部空槽（四份导出恒为 h=0）
//                        └─ IESLiveLayoutContainerView  贴底信息块
//                             └ 「点击进入直播间」/ 标签行 / 昵称 / 简介 / 静音键
//   bottomDarkWatermark ── 贴底暗水印，与 chrome 不同槽位，单独判
//
// 0.5.6-beta3~beta7 走的是另一条路：按结构签名去**遍历找**那个贴底信息块。它在冷启动第一个直播上
// 时灵时不灵（beta7 实测六次冷启动生效与不生效交替出现），原因是这个块由 IESLive 的排版系统
// （IESLiveLayoutBaseContainer / IESLiveLayoutContainerItem，约束驱动）在直播间数据回来后**现场
// 生成并插入**：它先在树外建好、在树外定好几何，最后才挂进 stack——树外的几何写入取不到容器，
// 插入之后又不一定还有布局回合，换哪个触发点都会漏（容器布局 / 排版层布局 / setFrame: /
// setBounds: / setCenter: / didMoveToSuperview 六处逐一实测过）。
//
// 而同一份导出里，**暗水印每一次都抬对了**——同一个触发点、同一个位移量，差别只在它是具名槽位、
// 不需要等谁生成。所以问题从来不在触发时机，在目标发现方式：改成只认这两个槽位之后，
// chrome 什么时候被排进来都无所谓，它进的是一个已经抬好的坐标系。

static Class DKLivePreStreamContainerClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cls = NSClassFromString(@"AWELivePreStream4LayerContainerView");
    });
    return cls;
}

// 2.0.7：新版抖音把直播预览容器换成了 AWELivePreStreamView（直接继承 UIView，不再是 4 层容器子类），
// 具名槽位 controlContainer / bottomDarkWatermark / reset / prepareForPreReuse 完全同名。
// 导出 1796707987 实证：旧钩子认不出新容器，「直播中 / 昵称 / 简介」信息块停在 y=787~862，
// 正好压在悬浮底栏（791~874）后面。两个类共用同一套抬升逻辑。
static Class DKLivePreStreamViewClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cls = NSClassFromString(@"AWELivePreStreamView");
        if (cls && (![cls instancesRespondToSelector:@selector(controlContainer)]
                    || ![cls instancesRespondToSelector:@selector(bottomDarkWatermark)])) {
            cls = Nil;
        }
    });
    return cls;
}

static BOOL DKIsLivePreStreamContainer(UIView *view) {
    if (!view) return NO;
    Class legacy = DKLivePreStreamContainerClass();
    if (legacy && [view isKindOfClass:legacy]) return YES;
    Class modern = DKLivePreStreamViewClass();
    return modern && [view isKindOfClass:modern];
}

// 同步跑了几次、首次接管了几个槽位。两个数分开记：只记接管数时，「钩子没被调用」与
// 「调用了但位移还算不出来」是同一个 0，分不出该往哪边查。
static NSUInteger gLiftRuns = 0;
static NSUInteger gLiftTakeovers = 0;
static NSHashTable<AWELivePreStream4LayerContainerView *> *gDKActiveLiveContainers = nil;
static char kDKLiveSavedClipsKey;

static void DKLiveSetTemporaryOverflow(UIView *view, BOOL allowOverflow) {
    if (!view) return;
    NSNumber *saved = objc_getAssociatedObject(view, &kDKLiveSavedClipsKey);
    if (allowOverflow) {
        if (!saved) {
            objc_setAssociatedObject(view, &kDKLiveSavedClipsKey, @(view.clipsToBounds), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (view.clipsToBounds) view.clipsToBounds = NO;
    } else if (saved) {
        view.clipsToBounds = saved.boolValue;
        objc_setAssociatedObject(view, &kDKLiveSavedClipsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

NSString *DKLiveChromeLiftStats(void) {
    return [NSString stringWithFormat:@"容器布局 跑=%lu 接管=%lu",
            (unsigned long)gLiftRuns, (unsigned long)gLiftTakeovers];
}

// 位移量 = Cell 满高 − 该表撑高前的高度；表没被撑高过（搜索页那种本就满高的）返回 0。
// 容器还没跟着 cell 一起长高时同样返回 0：那一刻 chrome 仍贴着矮容器的底、本来就在原位，
// 抬了会整体上飞一个底栏。判据按容器坐标量，位移就必须与容器同一轮才自洽。
static CGFloat DKLiveChromeLift(UIView *container) {
    UIView *table = DKFeedTableForView(container);
    NSNumber *original = DKVideoFeedTableOriginalHeight(table);
    UIView *contentView = DKCellContentView(container);
    if (!original || !contentView) return 0.0;

    CGFloat full = CGRectGetHeight(contentView.bounds);
    CGFloat containerH = CGRectGetHeight(container.bounds);
    if (full <= 80.0 || containerH <= 80.0) return 0.0;
    CGFloat baseLift = MAX(0.0, full - original.doubleValue);

    // SiriAI / TikTok 动态底栏收缩变线条时，必须以静止的 Feed Table 视口底边换算底栏遮挡量：
    // 新直播 Cell 从屏幕下方滑入途中 contentView 在窗口内 MaxY 远大于视口底边，若用 contentView 会先按 83pt 高位入屏、
    // 落位瞬间突变为 15pt 造成直播标题自动下跳。
    CGFloat effectiveLift = baseLift;
    UIWindow *win = container.window ?: table.window;
    if (win) {
        CGFloat macroDockTop = DKGlassTabBarCurrentMacroDockTopInWindow(win);
        if (isfinite(macroDockTop)) {
            CGRect viewportInWindow = (table && table.window == win)
                ? [table convertRect:table.bounds toView:win]
                : win.bounds;
            CGFloat dynamicLift = MAX(0.0, CGRectGetMaxY(viewportInWindow) - macroDockTop);
            effectiveLift = MIN(baseLift, dynamicLift);
        }
    }

    // 兼容容器初挂仍为原高（如 873pt）、稍后才撑满 956pt 的两阶段布局：
    // 按恒定目标底边 (full - effectiveLift) 反解 bounds.origin.y，原高阶段得出负向补沉量（如 -68pt），
    // 撑满后无缝切换为 +15pt，两阶段直播标题屏幕纵坐标严格锁定同一位置。
    CGFloat desiredBottomInCell = full - effectiveLift;
    CGFloat containerBottomInCell = containerH;
    if (container.superview) {
        CGRect containerFrame = DKIdentityFrameInSuperview(container);
        CGFloat converted = [container.superview convertPoint:CGPointMake(0.0, CGRectGetMaxY(containerFrame))
                                                       toView:contentView].y;
        if (isfinite(converted) && converted > 80.0) {
            containerBottomInCell = converted;
        }
    }
    return containerBottomInCell - desiredBottomInCell;
}

// 目标底边在**容器**坐标里的位置。取 identity frame，免得自己叠上去的位移污染判定。
static CGFloat DKLiveChromeBottom(UIView *view, UIView *container) {
    CGRect frame = DKIdentityFrameInSuperview(view);
    return [view.superview convertPoint:CGPointMake(0.0, CGRectGetMaxY(frame))
                                 toView:container].y;
}

// 暗水印贴底但留了 8pt 边距，只在它确实落进撑出来的那一段里才抬——它与 chrome 不在同一槽位，
// 位置由 IESLive 直接排，不跟着控制层走。
static BOOL DKLiveWatermarkNeedsLift(UIImageView *watermark, UIView *container, CGFloat lift) {
    if (!watermark || watermark.hidden || fabs(lift) <= kDKSignatureTolerance) return NO;
    if (lift < -kDKSignatureTolerance) return YES;
    return DKLiveChromeBottom(watermark, container)
        > CGRectGetHeight(container.bounds) - lift + kDKSignatureTolerance;
}

// 该抬就抬、不该抬就还原，供暗水印使用。幂等：值没变不写。
static void DKApplyLiveLift(UIView *target, CGFloat lift, BOOL wanted) {
    if (!target) return;

    BOOL managed = objc_getAssociatedObject(target, &kDKLiveChromeTransformKey) != nil;
    if (wanted && DKApplyVerticalLift(target, &kDKLiveChromeTransformKey, lift)) {
        [gDKManagedVisualViews addObject:target];
        if (!managed) gLiftTakeovers++;
        return;
    }
    DKRestoreTransformBaseline(target, &kDKLiveChromeTransformKey);
}

// 直播控制层（controlContainer / HTSEventForwardingView）改用 bounds.origin.y = +lift 上抬子视图坐标系：
//  - controlContainer.frame 始终保持原生 {{0,0},{w,h}}、transform 始终保持 Identity；
//  - 彻底根除 transform 非单位矩阵时宿主/AutoLayout/Masonry 写 frame 或重置 transform 导致的 ±83pt 剧烈抖动；
//  - UIKit hitTest / convertPoint 原生跟随 bounds.origin，点击热区 100% 精准一致。
static void DKApplyLiveControlBoundsLift(UIView *control, UIView *container, CGFloat lift, BOOL wanted) {
    if (!control) return;
    // 清理可能残留的旧 transform 基线，避免双重偏移。
    DKRestoreTransformBaseline(control, &kDKLiveChromeTransformKey);

    NSNumber *prevNum = objc_getAssociatedObject(control, &kDKLiveBoundsLiftKey);
    if (!wanted || fabs(lift) <= kDKSignatureTolerance) {
        DKLiveSetTemporaryOverflow(control, NO);
        DKLiveSetTemporaryOverflow(container, NO);
        if (!prevNum) return;
        objc_setAssociatedObject(control, &kDKLiveBoundsLiftKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        CGRect b = control.bounds;
        if (fabs(b.origin.y) > 0.01) {
            b.origin.y = 0.0;
            gDKLiveApplyingBounds = YES;
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            [UIView performWithoutAnimation:^{
                control.bounds = b;
            }];
            [CATransaction commit];
            gDKLiveApplyingBounds = NO;
        }
        return;
    }

    BOOL needsOverflow = (lift < -kDKSignatureTolerance);
    DKLiveSetTemporaryOverflow(control, needsOverflow);
    DKLiveSetTemporaryOverflow(container, needsOverflow);

    if (!prevNum || fabs(prevNum.doubleValue - lift) > 0.04) {
        objc_setAssociatedObject(control, &kDKLiveBoundsLiftKey, @(lift), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [gDKManagedVisualViews addObject:control];
        if (!prevNum) gLiftTakeovers++;
    }
    CGRect b = control.bounds;
    if (fabs(b.origin.y - lift) > 0.04) {
        b.origin.y = lift;
        gDKLiveApplyingBounds = YES;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:^{
            control.bounds = b;
        }];
        [CATransaction commit];
        gDKLiveApplyingBounds = NO;
    }
}

static BOOL gLiveChromeSyncing = NO;
static char kDKLiveDecorationSuspendedKey;
static NSMapTable<AWELivePreStream4LayerContainerView *, UIImageView *> *gDKLiveDecorations;

// 原生暗水印为独立装饰槽，Smart 不参与预播容器及其控制层布局。
static void DKLiveSyncDecoration(AWELivePreStream4LayerContainerView *container) {
    if (!container) return;
    UIImageView *previous = [gDKLiveDecorations objectForKey:container];
    UIImageView *watermark = container.bottomDarkWatermark;
    BOOL active = container.window && !objc_getAssociatedObject(container, &kDKLiveDecorationSuspendedKey)
        && watermark && [watermark isDescendantOfView:container];
    if (previous && (!active || previous != watermark)) DKAdjustPresentationAlphaForOwner(previous, @"live.watermark", 1.0);
    if (!active) {
        [gDKLiveDecorations removeObjectForKey:container];
        return;
    }

    if (!gDKLiveDecorations) gDKLiveDecorations = [NSMapTable weakToWeakObjectsMapTable];
    if (previous != watermark) [gDKLiveDecorations setObject:watermark forKey:container];
    DKSmartCleanObserveOwnedScene(container, DKSmartCleanSceneLivePreview);
    DKSmartCleanRule rule = DKSmartCleanRuleForOwnedView(watermark, DKSmartCleanSceneLivePreview, @"live.watermark");
    CGFloat alpha = rule.visibility == DKSmartCleanVisibilityHide ? 0.0 : rule.opacity;
    DKAdjustPresentationAlphaForOwner(watermark, @"live.watermark", alpha);
    DKSmartCleanOutcomeKind outcome = DKSmartCleanOutcomeRestored;
    if (rule.visibility == DKSmartCleanVisibilityHide) {
        outcome = watermark.isHidden ? DKSmartCleanOutcomeAlreadyHiddenByHostOrIndependent : DKSmartCleanOutcomeHiddenBySmart;
    } else if (alpha < 0.999) {
        outcome = watermark.isHidden ? DKSmartCleanOutcomeAlreadyHiddenByHostOrIndependent : DKSmartCleanOutcomeDimmedBySmart;
    }
    DKSmartCleanReportOutcome(watermark, DKSmartCleanSceneLivePreview, @"live.watermark", @"live.watermark",
                              outcome, NSStringFromClass(watermark.class), @"bottomDarkWatermark", @"");
}

static void DKLiveSuspendDecoration(AWELivePreStream4LayerContainerView *container, BOOL suspended) {
    if (!container) return;
    objc_setAssociatedObject(container, &kDKLiveDecorationSuspendedKey, suspended ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKLiveSyncDecoration(container);
}

// 恒定按 (Cell 满高 − 表原高) 抬升控制层（bounds.origin.y）与暗水印（transform）：
//  - 仅在表实际未撑高或功能关闭时才还原，不在切页/复用瞬态把位移清零再恢复，彻底消除往复跳变；
//  - controlContainer 保持 frame & transform 原生不变，与 IESLive / Masonry / setBottomContainerOffset 零冲突。
static char kDKLiveSavedUserInteractionKey;
static NSHashTable<UIView *> *gDKManagedLiveButtons = nil;

static void DKLiveApplyButtonVisibility(UIView *target, NSString *ownerKey, BOOL show) {
    if (!target) return;
    if (!gDKManagedLiveButtons) gDKManagedLiveButtons = [NSHashTable weakObjectsHashTable];
    if (!show) {
        [gDKManagedLiveButtons addObject:target];
        DKAdjustPresentationAlphaForOwner(target, ownerKey, 0.0);
        if (!objc_getAssociatedObject(target, &kDKLiveSavedUserInteractionKey)) {
            objc_setAssociatedObject(target, &kDKLiveSavedUserInteractionKey,
                                     @(target.userInteractionEnabled), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (target.userInteractionEnabled) target.userInteractionEnabled = NO;
    } else {
        DKAdjustPresentationAlphaForOwner(target, ownerKey, 1.0);
        NSNumber *saved = objc_getAssociatedObject(target, &kDKLiveSavedUserInteractionKey);
        if (saved) {
            target.userInteractionEnabled = saved.boolValue;
            objc_setAssociatedObject(target, &kDKLiveSavedUserInteractionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

static BOOL DKLiveSubtreeContainsEnterRoomText(UIView *view, NSUInteger depth) {
    if (!view || depth > 4) return NO;
    if ([view isKindOfClass:UILabel.class]) {
        NSString *t = ((UILabel *)view).text ?: ((UILabel *)view).attributedText.string;
        if (t.length > 0 && ([t containsString:@"进入直播间"] || [t containsString:@"点我进入直播"])) return YES;
    } else if ([view isKindOfClass:UIButton.class]) {
        NSString *t = [((UIButton *)view) titleForState:UIControlStateNormal] ?: ((UIButton *)view).titleLabel.text;
        if (t.length > 0 && ([t containsString:@"进入直播间"] || [t containsString:@"点我进入直播"])) return YES;
    }
    NSString *acc = view.accessibilityLabel;
    if (acc.length > 0 && [acc containsString:@"进入直播间"]) return YES;
    for (UIView *sub in view.subviews) {
        if (DKLiveSubtreeContainsEnterRoomText(sub, depth + 1)) return YES;
    }
    return NO;
}

static UIView *DKLiveClimbToPillWrapper(UIView *leaf, UIView *stopContainer) {
    UIView *best = leaf;
    for (UIView *cur = leaf.superview; cur && cur != stopContainer; cur = cur.superview) {
        CGSize sz = cur.bounds.size;
        if (sz.width >= 60.0 && sz.width <= 340.0 && sz.height >= 20.0 && sz.height <= 82.0) {
            if (cur.subviews.count >= 2 && [cur isKindOfClass:UIStackView.class]) break;
            best = cur;
        } else if (sz.width > 340.0 || sz.height > 96.0) {
            break;
        }
    }
    return best;
}

static BOOL DKLiveViewMatchesRotateSemantics(UIView *view) {
    if (!view) return NO;
    CGSize sz = view.bounds.size;
    if (sz.width < 14.0 || sz.width > 110.0 || sz.height < 14.0 || sz.height > 82.0) return NO;
    if (DKLiveSubtreeContainsEnterRoomText(view, 0)) return NO;

    NSMutableString *probe = [NSMutableString stringWithString:NSStringFromClass(view.class) ?: @""];
    if (view.accessibilityLabel.length) [probe appendFormat:@" %@", view.accessibilityLabel];
    if (view.accessibilityIdentifier.length) [probe appendFormat:@" %@", view.accessibilityIdentifier];
    if ([view isKindOfClass:UIControl.class]) {
        UIControl *ctrl = (UIControl *)view;
        for (id target in ctrl.allTargets) {
            NSArray<NSString *> *actions = [ctrl actionsForTarget:target forControlEvent:UIControlEventTouchUpInside];
            for (NSString *act in actions) [probe appendFormat:@" %@", act];
        }
    }
    for (UIGestureRecognizer *gr in view.gestureRecognizers) {
        [probe appendFormat:@" %@", gr.description ?: @""];
    }
    NSString *lower = probe.lowercaseString;
    if ([lower containsString:@"mute"] || [lower containsString:@"audio"] || [lower containsString:@"sound"]
        || [lower containsString:@"volume"] || [lower containsString:@"danmaku"]
        || [probe containsString:@"静音"] || [probe containsString:@"声音"] || [probe containsString:@"弹幕"]) {
        return NO;
    }
    return [lower containsString:@"rotate"]
        || [lower containsString:@"orientation"]
        || [lower containsString:@"landscape"]
        || [lower containsString:@"horizontalscreen"]
        || [lower containsString:@"fullscreen"]
        || [lower containsString:@"switchscreen"]
        || [probe containsString:@"旋转"]
        || [probe containsString:@"横屏"];
}

static void DKLiveCollectButtonCandidates(UIView *node, UIView *rootContainer, NSUInteger depth,
                                          NSMutableSet<UIView *> *enterSet,
                                          NSMutableSet<UIView *> *rotateSet,
                                          NSMutableArray<UIView *> *compactControls) {
    if (!node || depth > 11) return;
    CGSize sz = node.bounds.size;
    NSString *clsName = NSStringFromClass(node.class) ?: @"";
    if (sz.width >= 56.0 && sz.width <= 340.0 && sz.height >= 18.0 && sz.height <= 82.0) {
        if ([clsName containsString:@"EnterRoom"] || [clsName containsString:@"PreStreamEnter"]
            || [clsName containsString:@"EnterLive"] || [clsName containsString:@"GuideEnter"]
            || DKLiveSubtreeContainsEnterRoomText(node, 0)) {
            UIView *pill = DKLiveClimbToPillWrapper(node, rootContainer);
            [enterSet addObject:pill];
            return;
        }
    }
    if (DKLiveViewMatchesRotateSemantics(node)) {
        UIView *wrap = node;
        if (node.superview && node.superview != rootContainer) {
            CGSize psz = node.superview.bounds.size;
            if (psz.width >= 18.0 && psz.width <= 72.0 && psz.height >= 18.0 && psz.height <= 72.0
                && node.superview.subviews.count <= 2 && !DKLiveSubtreeContainsEnterRoomText(node.superview, 0)) {
                wrap = node.superview;
            }
        }
        [rotateSet addObject:wrap];
        return;
    }
    if (sz.width >= 18.0 && sz.width <= 64.0 && sz.height >= 18.0 && sz.height <= 64.0
        && fabs(sz.width - sz.height) <= 18.0
        && ([node isKindOfClass:UIControl.class] || node.gestureRecognizers.count > 0)
        && !DKLiveSubtreeContainsEnterRoomText(node, 0)) {
        [compactControls addObject:node];
    }
    for (UIView *sub in node.subviews) {
        DKLiveCollectButtonCandidates(sub, rootContainer, depth + 1, enterSet, rotateSet, compactControls);
    }
}

static void DKLiveSyncPreStreamButtons(UIView *container) {
    if (!container) return;
    BOOL hideEnter = DKPrefBool(DKKeyLiveHideEnterRoomButton);
    BOOL hideRotate = DKPrefBool(DKKeyLiveHideRotateButton);
    if (!hideEnter && !hideRotate && (!gDKManagedLiveButtons || gDKManagedLiveButtons.count == 0)) {
        return;
    }

    NSMutableSet<UIView *> *enterSet = [NSMutableSet set];
    NSMutableSet<UIView *> *rotateSet = [NSMutableSet set];
    NSMutableArray<UIView *> *compactControls = [NSMutableArray array];
    DKLiveCollectButtonCandidates(container, container, 0, enterSet, rotateSet, compactControls);

    if (rotateSet.count == 0 && enterSet.count > 0 && compactControls.count > 0) {
        for (UIView *enterView in enterSet) {
            if (!enterView.superview) continue;
            CGRect er = [enterView convertRect:enterView.bounds toView:container];
            if (CGRectIsEmpty(er)) continue;
            for (UIView *cand in compactControls) {
                if ([cand isDescendantOfView:enterView] || [enterView isDescendantOfView:cand]) continue;
                CGRect cr = [cand convertRect:cand.bounds toView:container];
                if (CGRectIsEmpty(cr)) continue;
                CGFloat dy = fabs(CGRectGetMidY(cr) - CGRectGetMidY(er));
                CGFloat gapRight = CGRectGetMinX(cr) - CGRectGetMaxX(er);
                CGFloat gapLeft = CGRectGetMinX(er) - CGRectGetMaxX(cr);
                BOOL adjacent = (gapRight >= -4.0 && gapRight <= 56.0) || (gapLeft >= -4.0 && gapLeft <= 56.0);
                if (dy <= 26.0 && adjacent) {
                    [rotateSet addObject:cand];
                }
            }
        }
    }

    for (UIView *prev in gDKManagedLiveButtons.allObjects) {
        if (![prev isDescendantOfView:container]) continue;
        if (![enterSet containsObject:prev]) DKLiveApplyButtonVisibility(prev, @"live.enter_room", YES);
        if (![rotateSet containsObject:prev]) DKLiveApplyButtonVisibility(prev, @"live.rotate_btn", YES);
    }
    for (UIView *v in enterSet) {
        DKLiveApplyButtonVisibility(v, @"live.enter_room", !hideEnter);
    }
    for (UIView *v in rotateSet) {
        if ([enterSet containsObject:v]) continue;
        DKLiveApplyButtonVisibility(v, @"live.rotate_btn", !hideRotate);
    }
}

static void DKLiveRefreshPreStreamButtons(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKLiveRefreshPreStreamButtons(); });
        return;
    }
    for (AWELivePreStream4LayerContainerView *container in gDKActiveLiveContainers.allObjects) {
        if (container.window) DKLiveSyncPreStreamButtons(container);
    }
}

static void DKLiveScheduleDelayedButtonSync(UIView *container) {
    if (!container) return;
    __weak UIView *weakContainer = container;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.16 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *strongContainer = weakContainer;
        if (strongContainer && strongContainer.window) DKLiveSyncPreStreamButtons(strongContainer);
    });
}

static void DKSyncLiveChrome(AWELivePreStream4LayerContainerView *container) {
    if (!container || gLiveChromeSyncing) return;
    if (!gDKActiveLiveContainers) gDKActiveLiveContainers = [NSHashTable weakObjectsHashTable];
    [gDKActiveLiveContainers addObject:container];
    gLiveChromeSyncing = YES;
    gLiftRuns++;

    BOOL backdropActive = DKVideoFeedBackdropActive(container);
    UIImageView *watermark = container.bottomDarkWatermark;
    if (!backdropActive) {
        // 仅当真正脱离沉浸作用域（开关关闭或进入未撑高表格）时才还原；离屏复用暂不脱管，避免滑出时闪跳。
        if (container.window || !DKVideoFullscreenOn()) {
            DKApplyLiveControlBoundsLift(container.controlContainer, container, 0.0, NO);
            DKApplyLiveLift(watermark, 0.0, NO);
        }
        DKLiveSyncPreStreamButtons(container);
        gLiveChromeSyncing = NO;
        return;
    }

    CGFloat lift = DKLiveChromeLift(container);
    if (fabs(lift) <= kDKSignatureTolerance) {
        if (container.window) {
            DKApplyLiveControlBoundsLift(container.controlContainer, container, 0.0, NO);
            DKApplyLiveLift(watermark, 0.0, NO);
        }
        DKLiveSyncPreStreamButtons(container);
        gLiveChromeSyncing = NO;
        return;
    }

    DKApplyLiveControlBoundsLift(container.controlContainer, container, lift, YES);
    BOOL wmManaged = (watermark && objc_getAssociatedObject(watermark, &kDKLiveChromeTransformKey) != nil);
    BOOL wmWant = wmManaged || DKLiveWatermarkNeedsLift(watermark, container, lift);
    DKApplyLiveLift(watermark, lift, wmWant);
    DKLiveSyncPreStreamButtons(container);
    gLiveChromeSyncing = NO;
}

void DKVideoPageChromeRefreshLiveDock(void) {
    if (!NSThread.isMainThread || gLiveChromeSyncing || !gDKActiveLiveContainers.count) return;
    for (AWELivePreStream4LayerContainerView *container in gDKActiveLiveContainers.allObjects) {
        if (!container.window) continue;
        DKSyncLiveChrome(container);
    }
}

static AWELivePreStream4LayerContainerView *DKLiveContainerInController(UIViewController *controller) {
    UIView *root = controller.viewIfLoaded;
    if (!root) return nil;
    if (DKIsLivePreStreamContainer(root)) return (AWELivePreStream4LayerContainerView *)root;
    for (UIView *sub in root.subviews) {
        if (DKIsLivePreStreamContainer(sub)) return (AWELivePreStream4LayerContainerView *)sub;
    }
    return nil;
}

static NSString *DKLiveSlotDesc(UIView *slot) {
    if (!slot) return @"(nil)";
    return [NSString stringWithFormat:@"%@ %p %@",
            NSStringFromClass(slot.class), slot, NSStringFromCGRect(slot.frame)];
}

// 抬升目标逐个给出 identity frame 与实际底边：identity 是抖音排的位置，实际底边是抬完的结果。
static NSString *DKLiveLiftDesc(UIView *target, UIView *contentView) {
    if (!target) return @"(nil)\n";

    CGFloat bottom = contentView
        ? [target.superview convertPoint:CGPointMake(0.0, CGRectGetMaxY(target.frame))
                                  toView:contentView].y
        : 0.0;
    return [NSString stringWithFormat:@"%@ %p  identity=%@  boundsY=%.1f  ty=%.1f  实际底边=%.1f\n",
            NSStringFromClass(target.class), target,
            NSStringFromCGRect(DKIdentityFrameInSuperview(target)),
            target.bounds.origin.y,
            target.transform.ty, bottom];
}

NSString *DKLiveChromeStats(UIView *view) {
    if (!DKIsLivePreStreamContainer(view)) return @"  (不是 4 层容器)\n";

    AWELivePreStream4LayerContainerView *container =
        (AWELivePreStream4LayerContainerView *)view;
    UIView *contentView = DKCellContentView(container);
    NSNumber *original = DKVideoFeedTableOriginalHeight(DKFeedTableForView(container));

    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"  容器高=%.1f  Cell 满高=%.1f  表原高=%@  位移=%.1f\n",
     CGRectGetHeight(container.bounds),
     contentView ? CGRectGetHeight(contentView.bounds) : 0.0,
     original ? [NSString stringWithFormat:@"%.1f", original.doubleValue] : @"(未撑高)",
     DKLiveChromeLift(container)];
    // 具名槽位只为采集：本页哪些 chrome 挂在哪一层，下次要补别的房型时照它认人。
    [out appendFormat:@"  left    = %@\n", DKLiveSlotDesc(container.leftContainer)];
    [out appendFormat:@"  center  = %@\n", DKLiveSlotDesc(container.centerContainer)];
    [out appendFormat:@"  bottom  = %@\n", DKLiveSlotDesc(container.bottomContainer)];
    [out appendFormat:@"  渐变层  = %@\n", DKLiveSlotDesc(container.gradientContainerView)];
    [out appendFormat:@"  控制层  = %@", DKLiveLiftDesc(container.controlContainer, contentView)];
    [out appendFormat:@"  暗水印  = %@", DKLiveLiftDesc(container.bottomDarkWatermark, contentView)];
    return out;
}

%hook AWELivePreStream4LayerContainerView

- (void)didMoveToSuperview {
    %orig;
    if (self.superview && CGRectGetHeight(self.bounds) > 0.0) DKSyncLiveChrome(self);
}

- (void)didMoveToWindow {
    %orig;
    if (self.window) DKSyncLiveChrome(self);
    DKLiveSyncDecoration(self);
}

- (void)didAddSubview:(UIView *)subview {
    %orig;
    if (self.window && CGRectGetHeight(self.bounds) > 0.0 && !gLiveChromeSyncing) {
        if (subview == self.controlContainer || subview == self.bottomDarkWatermark) {
            DKSyncLiveChrome(self);
        }
        if (subview == self.bottomDarkWatermark) DKLiveSyncDecoration(self);
    }
}

- (void)layoutSubviews {
    %orig;
    DKSyncLiveChrome(self);
    if (self.window && !objc_getAssociatedObject(self, &kDKLiveDecorationSuspendedKey)
        && [gDKLiveDecorations objectForKey:self] != self.bottomDarkWatermark) {
        DKLiveSyncDecoration(self);
    }
}

%end

// 新版直播预览容器 AWELivePreStreamView：与旧 4 层容器同一套生命周期触发点。
@interface DKLivePreStreamViewHost : UIView
@end

%group DKLivePreStreamViewHooks
%hook DKLivePreStreamViewHost

- (void)didMoveToSuperview {
    %orig;
    UIView *view = (UIView *)self;
    if (view.superview && CGRectGetHeight(view.bounds) > 0.0) {
        DKSyncLiveChrome((AWELivePreStream4LayerContainerView *)view);
    }
}

- (void)didMoveToWindow {
    %orig;
    AWELivePreStream4LayerContainerView *container = (AWELivePreStream4LayerContainerView *)self;
    if (((UIView *)self).window) DKSyncLiveChrome(container);
    DKLiveSyncDecoration(container);
}

- (void)didAddSubview:(UIView *)subview {
    %orig;
    AWELivePreStream4LayerContainerView *container = (AWELivePreStream4LayerContainerView *)self;
    UIView *view = (UIView *)self;
    if (view.window && CGRectGetHeight(view.bounds) > 0.0 && !gLiveChromeSyncing) {
        if (subview == container.controlContainer || subview == container.bottomDarkWatermark) {
            DKSyncLiveChrome(container);
        }
        if (subview == container.bottomDarkWatermark) DKLiveSyncDecoration(container);
    }
}

- (void)layoutSubviews {
    %orig;
    AWELivePreStream4LayerContainerView *container = (AWELivePreStream4LayerContainerView *)self;
    DKSyncLiveChrome(container);
    if (((UIView *)self).window && !objc_getAssociatedObject(self, &kDKLiveDecorationSuspendedKey)
        && [gDKLiveDecorations objectForKey:container] != container.bottomDarkWatermark) {
        DKLiveSyncDecoration(container);
    }
}

- (void)reset {
    %orig;
    if (((UIView *)self).window) DKSyncLiveChrome((AWELivePreStream4LayerContainerView *)self);
}

- (void)prepareForPreReuse {
    DKLiveSuspendDecoration((AWELivePreStream4LayerContainerView *)self, YES);
    %orig;
}

%end
%end

%group DKLiveControlBoundsHooks
%hook HTSEventForwardingView

- (void)setBounds:(CGRect)bounds {
    if (!gDKLiveApplyingBounds) {
        NSNumber *liftNum = objc_getAssociatedObject(self, &kDKLiveBoundsLiftKey);
        if (liftNum) {
            CGFloat lift = liftNum.doubleValue;
            if (fabs(lift) > kDKSignatureTolerance && fabs(bounds.origin.y - lift) > 0.25) {
                bounds.origin.y = lift;
            }
        }
    }
    %orig(bounds);
}

%end
%end

%group DKLiveContainerLifecycleHooks
%hook AWELivePreStream4LayerContainerView

- (void)reset {
    %orig;
    if (self.window) DKSyncLiveChrome(self);
}

- (void)prepareForPreReuse {
    DKLiveSuspendDecoration(self, YES);
    %orig;
}

- (void)streamPlayerPlay:(id)arg0 {
    %orig;
    DKSyncLiveChrome(self);
}

%end
%end

%group DKLiveControllerChromeHooks
%hook AWELiveNewPreStreamViewController

- (void)setBottomContainerOffset:(double)offset {
    %orig;
    AWELivePreStream4LayerContainerView *container = DKLiveContainerInController(self);
    if (container && container.window) DKSyncLiveChrome(container);
}

- (void)prepareForDisplay {
    %orig;
    AWELivePreStream4LayerContainerView *container = DKLiveContainerInController(self);
    if (container) DKSyncLiveChrome(container);
    DKLiveSuspendDecoration(container, NO);
    DKLiveSyncPreStreamButtons(container);
    DKLiveScheduleDelayedButtonSync(container);
}

- (void)didEndDisplaying {
    %orig;
    AWELivePreStream4LayerContainerView *container = DKLiveContainerInController(self);
    DKLiveSuspendDecoration(container, YES);
}

- (void)playerUpdateLayout {
    %orig;
    AWELivePreStream4LayerContainerView *container = DKLiveContainerInController(self);
    if (container && container.window) DKSyncLiveChrome(container);
}

%end
%end

void DKVideoPageChromeSyncSearchBackdrops(UIView *table) {
    for (AWEPlayVideoViewController *vc in gDKSeenPlayVideoControllers.allObjects) {
        UIView *v = vc.viewIfLoaded;
        if (!v || !v.window) continue;
        if (table && DKFeedTableForView(v) != table) continue;
        DKSyncPlayerBackdrop(vc);
        [v setNeedsLayout];
    }
    if (table) {
        DKInvalidateRichCollections(table);
    }
}

void DKVideoPageChromeRefresh(void) {
    for (UIViewController *merge in gDKSeenMergeControllers.allObjects) {
        if (DKPinMergeToTarget(merge)) {
            [merge.viewIfLoaded setNeedsLayout];
            [merge.viewIfLoaded layoutIfNeeded];
        }
    }
    for (AWEPlayVideoViewController *vc in gDKSeenPlayVideoControllers.allObjects) {
        if (vc.isViewLoaded) DKSyncPlayerBackdrop(vc);
    }
    for (UIView *view in gDKManagedVisualViews.allObjects) {
        BOOL stretchActive = DKVideoFullscreenOn() || DKVideoSearchViewportActive(DKFeedTableForView(view));
        if (!stretchActive) {
            DKRestoreTransformBaseline(view, &kDKRichGradientTransformKey);
            DKRestoreTransformBaseline(view, &kDKVideoGradientTransformKey);
            if (!DKVideoFeedBackdropActive(view)) {
                DKRestoreTransformBaseline(view, &kDKKnowledgeTransformKey);
                DKRestoreTransformBaseline(view, &kDKLiveChromeTransformKey);
                DKApplyLiveControlBoundsLift(view, view.superview, 0.0, NO);
                DKRestoreRichOverflow(view);
                [gDKManagedVisualViews removeObject:view];
            }
        }
        [view setNeedsLayout];
        [view.superview setNeedsLayout];
    }
}

%ctor {
    gDKManagedVisualViews = [NSHashTable weakObjectsHashTable];
    DKVideoFullscreenRegisterRestore(DKVideoPageChromeRefresh);
    DKSmartCleanRegisterRefresh(@"live.watermark", ^{
        for (AWELivePreStream4LayerContainerView *container in gDKLiveDecorations.keyEnumerator.allObjects) {
            DKLiveSyncDecoration(container);
        }
    });
    %init;
    if (NSClassFromString(@"HTSEventForwardingView")) {
        %init(DKLiveControlBoundsHooks);
    }
    Class containerCls = DKLivePreStreamContainerClass();
    if ([containerCls instancesRespondToSelector:@selector(reset)]
        && [containerCls instancesRespondToSelector:@selector(prepareForPreReuse)]
        && [containerCls instancesRespondToSelector:@selector(streamPlayerPlay:)]) {
        %init(DKLiveContainerLifecycleHooks);
    }
    Class modernLiveCls = DKLivePreStreamViewClass();
    if (modernLiveCls && modernLiveCls != containerCls
        && (!containerCls || ![modernLiveCls isSubclassOfClass:containerCls])
        && [modernLiveCls instancesRespondToSelector:@selector(reset)]
        && [modernLiveCls instancesRespondToSelector:@selector(prepareForPreReuse)]) {
        %init(DKLivePreStreamViewHooks, DKLivePreStreamViewHost = modernLiveCls);
    }
    Class liveVCCls = NSClassFromString(@"AWELiveNewPreStreamViewController");
    if ([liveVCCls instancesRespondToSelector:@selector(setBottomContainerOffset:)]
        && [liveVCCls instancesRespondToSelector:@selector(prepareForDisplay)]
        && [liveVCCls instancesRespondToSelector:@selector(didEndDisplaying)]
        && [liveVCCls instancesRespondToSelector:@selector(playerUpdateLayout)]) {
        %init(DKLiveControllerChromeHooks);
    }

    DKSettingsRegister(DKKeyLiveHideEnterRoomButton, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeInvertedSwitch(
            DKKeyLiveHideEnterRoomButton,
            @"显示点击进入直播间按钮",
            @"默认开启；关闭后隐藏信息流刷到直播预览画面时的「点击进入直播间」引导按钮。");
        return DKSettingsOnChange(item, ^{ DKLiveRefreshPreStreamButtons(); });
    });

    DKSettingsRegister(DKKeyLiveHideRotateButton, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeInvertedSwitch(
            DKKeyLiveHideRotateButton,
            @"显示直播间旋转按钮",
            @"默认开启；关闭后隐藏信息流直播预览画面中「点击进入直播间」旁侧的横屏旋转按钮。");
        return DKSettingsOnChange(item, ^{ DKLiveRefreshPreStreamButtons(); });
    });
}

// 设置项统一注册在 DKVideoGeometry.xm，本文件只提供页面修饰这一套逻辑。
