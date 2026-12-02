//
//  DKSmartCleanRecall.xm
//  智能纯净模式状态感知与即时召回桥接：
//  - 被动监听播放页展示、作品切换、暂停/起播、文案点击与弹窗覆盖（绝不主动调用 play/pause/seek/倍速）；
//  - 沉浸模式自动收起核心层时提供两条不依赖 Dock 可见性的可靠召回路径：
//    1) 独立低干扰小胶囊按钮（仅占自身小热区，按 safeAreaInsets 动态避让，绝不放全屏透明层）；
//    2) 现有作品长按菜单中的「暂时显示界面 / 返回沉浸」保底入口（复用 DKLongPressMenuRegisterFeedProvider）。
//

#import "DKSmartClean.h"
#import "DKSmartCleanPolicy.h"
#import "DKContentFilter.h"
#import "DKLongPressMenu.h"
#import "DKPrompt.h"
#import "DKUtils.h"
#import "DKVideoQualityRuntime.h"
#import "DouyinHeaders.h"
#import <objc/runtime.h>

static const unsigned long long kDKSmartCleanRecallShowAction   = 7731;
static const unsigned long long kDKSmartCleanRecallReturnAction = 7732;
static char kDKSmartCleanRecallButtonKey;

@interface DKSmartCleanRecallPill : UIButton
@property (nonatomic, weak) UIViewController *ownerPage;
@end

@implementation DKSmartCleanRecallPill

- (instancetype)initWithPage:(UIViewController *)page {
    if ((self = [super initWithFrame:CGRectMake(0, 0, 86, 28)])) {
        _ownerPage = page;
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.52];
        self.layer.cornerRadius = 14.0;
        self.layer.borderWidth = 0.5;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
        self.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];
        [self setTitle:@"显示界面" forState:UIControlStateNormal];
        [self setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.92] forState:UIControlStateNormal];
        self.accessibilityLabel = @"暂时显示界面";
        self.accessibilityTraits = UIAccessibilityTraitButton;
        [self addTarget:self action:@selector(handleTap) forControlEvents:UIControlEventTouchUpInside];
    }
    return self;
}

- (void)handleTap {
    UIViewController *page = self.ownerPage;
    if (!page) return;
    DKSmartCleanSetTemporarilyRecalledForPage(page, YES);
}

@end

static void DKSmartCleanUpdateRecallPillForPage(UIViewController *page, BOOL showPill, __unused BOOL recalled) {
    if (!page) return;
    UIView *host = page.viewIfLoaded;
    DKSmartCleanRecallPill *pill = objc_getAssociatedObject(page, &kDKSmartCleanRecallButtonKey);
    if (!showPill || !host || !host.window) {
        if (pill) {
            [pill removeFromSuperview];
            objc_setAssociatedObject(page, &kDKSmartCleanRecallButtonKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    if (!pill) {
        pill = [[DKSmartCleanRecallPill alloc] initWithPage:page];
        objc_setAssociatedObject(page, &kDKSmartCleanRecallButtonKey, pill, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [host addSubview:pill];
        // 按实际安全区定位在右上顶栏下方（绝不写死机型坐标，不依赖 Dock 可见，不遮挡字幕/进度/全屏/核心互动）。
        [NSLayoutConstraint activateConstraints:@[
            [pill.widthAnchor constraintEqualToConstant:86.0],
            [pill.heightAnchor constraintEqualToConstant:28.0],
            [pill.trailingAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.trailingAnchor constant:-14.0],
            [pill.topAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.topAnchor constant:58.0],
        ]];
    } else if (pill.superview != host) {
        [host addSubview:pill];
    }
    [host bringSubviewToFront:pill];
}

#pragma mark - 被动播放交互状态观测（严禁控制播放器）

%group DKSmartCleanPageLifecycleHooks
%hook AWEPlayInteractionViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    DKSmartCleanPageDidAppear(self);
}

- (void)viewWillDisappear:(BOOL)animated {
    DKSmartCleanPageDidDisappear(self);
    %orig;
}

- (void)setModel:(id)model {
    %orig;
    DKSmartCleanPageDidSwitchWork(self, DKVideoQualityAwemeID(model));
}

%end
%end

%group DKSmartCleanPagePauseHooks
%hook AWEPlayInteractionViewController

- (void)onPlayerPause:(id)player {
    %orig;
    DKSmartCleanPageSetPaused(self, YES);
}

- (void)onPlayerPlay:(id)player ifPlay:(BOOL)ifPlay {
    %orig;
    if (ifPlay) DKSmartCleanPageSetPaused(self, NO);
}

%end
%end

%group DKSmartCleanPageCaptionHooks
%hook AWEPlayInteractionViewController

- (void)onDescriptionLabelClicked:(id)label url:(id)url {
    DKSmartCleanPageSetCaptionExpanded(self, YES);
    %orig;
}

%end
%end

%group DKSmartCleanPageShareHooks
%hook AWEPlayInteractionViewController

- (void)setSharePanelShowed:(BOOL)showed {
    %orig;
    DKSmartCleanPageSetOverlayActive(self, showed);
}

%end
%end

#pragma mark - 长按菜单保底召回入口（复用现有长按菜单提供者）

static void DKSmartCleanDismissPanelAndRun(dispatch_block_t action) {
    __block BOOL ran = NO;
    dispatch_block_t run = ^{
        if (ran) return;
        ran = YES;
        if (action) action();
    };
    Class mgrCls = NSClassFromString(@"AWELongPressPanelManager");
    AWELongPressPanelManager *mgr = [mgrCls respondsToSelector:@selector(shareInstance)] ? [mgrCls shareInstance] : nil;
    if ([mgr respondsToSelector:@selector(dismissWithAnimation:completion:)]) {
        [mgr dismissWithAnimation:YES completion:^{ dispatch_async(dispatch_get_main_queue(), run); }];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), run);
}

static void DKSmartCleanPostRecallPrompt(UIResponder *responder, NSString *title, NSString *subtitle) {
    DKPromptContent *content = [DKPromptContent new];
    content.icon = [UIImage systemImageNamed:@"sparkles" withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:13.0 weight:UIImageSymbolWeightSemibold]];
    content.title = title;
    content.subtitle = subtitle;
    content.tone = DKPromptToneInformation;
    UIWindowScene *scene = DKPromptSceneForResponder(responder);
    DKPromptDismissOwner(@"smart_clean_recall", scene);
    DKPromptPostResult(content, scene, @"smart_clean_recall");
}

static NSArray *DKSmartCleanLongPressItems(id aweme, id panel, NSString **signatureOut) {
    if (!DKSmartCleanEnabled() || DKSmartCleanCurrentMode() != DKSmartCleanModeImmersive) {
        if (signatureOut) *signatureOut = @"sc0";
        return @[];
    }
    UIViewController *activePage = DKSmartCleanActivePlaybackPage();
    BOOL recalled = DKSmartCleanIsTemporarilyRecalledForPage(activePage);
    if (signatureOut) {
        *signatureOut = [NSString stringWithFormat:@"sc1|%lu|%d", (unsigned long)DKSmartCleanConfigVersion(), recalled];
    }
    Class vmCls = NSClassFromString(@"AWELongPressPanelBaseViewModel");
    if (!vmCls) return @[];

    __weak UIResponder *weakPanel = [panel isKindOfClass:UIResponder.class] ? panel : nil;
    __weak UIViewController *weakPage = activePage;
    AWELongPressPanelBaseViewModel *item = [vmCls new];
    item.awemeModel = aweme;
    item.actionType = recalled ? kDKSmartCleanRecallReturnAction : kDKSmartCleanRecallShowAction;
    item.duxIconName = @"ic_eyeslash_outlined_20";
    item.describeString = recalled ? @"返回沉浸" : @"暂时显示界面";
    item.action = ^{
        DKSmartCleanDismissPanelAndRun(^{
            UIViewController *page = weakPage ?: DKSmartCleanActivePlaybackPage();
            if (!page) return;
            DKSmartCleanSetTemporarilyRecalledForPage(page, !recalled);
            DKSmartCleanPostRecallPrompt(weakPanel,
                recalled ? @"已返回沉浸模式" : @"已暂时显示界面",
                recalled ? @"当前页继续保持沉浸精简" : @"仅恢复核心信息与互动，轻量基础精简保持生效");
        });
    };
    return @[ item ];
}

%ctor {
    DKSmartCleanRegisterRecallOverlayUpdater(^(UIViewController *page, BOOL showPill, BOOL recalled) {
        DKSmartCleanUpdateRecallPillForPage(page, showPill, recalled);
    });

    Class interactionCls = NSClassFromString(@"AWEPlayInteractionViewController");
    if (interactionCls) {
        if (DKFilterMethod(interactionCls, @selector(viewDidAppear:), "v", @[@"B"])
            && DKFilterMethod(interactionCls, @selector(viewWillDisappear:), "v", @[@"B"])
            && DKFilterMethod(interactionCls, @selector(setModel:), "v", @[@"@"])) {
            %init(DKSmartCleanPageLifecycleHooks);
        }
        if (DKFilterMethod(interactionCls, NSSelectorFromString(@"onPlayerPause:"), "v", @[@"@"])
            && DKFilterMethod(interactionCls, NSSelectorFromString(@"onPlayerPlay:ifPlay:"), "v", @[@"@", @"B"])) {
            %init(DKSmartCleanPagePauseHooks);
        }
        if (DKFilterMethod(interactionCls, NSSelectorFromString(@"onDescriptionLabelClicked:url:"), "v", @[@"@", @"@"])) {
            %init(DKSmartCleanPageCaptionHooks);
        }
        if (DKFilterMethod(interactionCls, NSSelectorFromString(@"setSharePanelShowed:"), "v", @[@"B"])) {
            %init(DKSmartCleanPageShareHooks);
        }
    }

    DKLongPressMenuRegisterFeedProvider(@"smart_clean_recall", ^NSArray *(id aweme, id panel, NSString **signatureOut) {
        return DKSmartCleanLongPressItems(aweme, panel, signatureOut);
    });
}
