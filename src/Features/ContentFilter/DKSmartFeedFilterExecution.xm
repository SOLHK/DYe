//
//  DKSmartFeedFilterExecution.xm
//  智能内容过滤运行时执行层：
//  - 作品进入展示前/展示时按 (aweme_id, scene, configVersion) 缓存评估，不逐帧重算；
//  - 支持隐藏模式（可逆遮罩，不删宿主数组、不改分页游标、复用即清）与自动跳过模式（经原生翻页机制）；
//  - 监听用户拖拽手势取消待执行跳过；
//  - 接入播放进度观察器记录已观看作品，并在长按面板提供作者快捷加黑/加白入口。
//

#import "DKSmartFeedFilterExecution.h"
#import "DKSmartFeedFilter.h"
#import "DKSmartFeedFilterModel.h"
#import "DKContentFilter.h"
#import "DKFeedPagingArbiter.h"
#import "DKFeedPagingBridge.h"
#import "DKLongPressMenu.h"
#import "DKProgressTime.h"
#import "DKPrompt.h"
#import "DKUtils.h"
#import "DKVideoFeedTable.h"
#import "DKVideoQualityRuntime.h"
#import "DouyinHeaders.h"
#import <objc/runtime.h>

static const unsigned long long kDKFeedFilterBlacklistAction = 7711;
static const unsigned long long kDKFeedFilterWhitelistAction = 7712;

static char kDKHiddenOverlayKey;
static char kDKRevealedAwemeKey;
static char kDKObservedTablePanKey;
static NSHashTable<UIViewController *> *gDKActiveFilterControllers;

#pragma mark - 被动拖拽观察（不干扰 TikTok/SiriAI Dock）

@interface DKSmartFeedPanObserver : NSObject
- (void)handlePan:(UIPanGestureRecognizer *)pan;
@end

@implementation DKSmartFeedPanObserver
+ (instancetype)shared {
    static DKSmartFeedPanObserver *obs;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ obs = [self new]; });
    return obs;
}
- (void)handlePan:(UIPanGestureRecognizer *)pan {
    if (pan.state == UIGestureRecognizerStateBegan) {
        [[DKFeedPagingArbiter shared] notifyUserInteraction];
    }
}
@end

static void DKSmartFeedObserveTablePanForView(UIView *view) {
    UITableView *table = (UITableView *)DKFeedTableForView(view);
    if (![table isKindOfClass:UITableView.class]) return;
    UIPanGestureRecognizer *pan = table.panGestureRecognizer;
    if (!pan || objc_getAssociatedObject(pan, &kDKObservedTablePanKey)) return;
    [pan addTarget:[DKSmartFeedPanObserver shared] action:@selector(handlePan:)];
    objc_setAssociatedObject(pan, &kDKObservedTablePanKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

#pragma mark - 隐藏模式遮罩视图

@interface DKSmartFeedHiddenOverlayView : UIView
@property (nonatomic, weak) UIViewController *ownerVC;
@property (nonatomic, copy) NSString *awemeID;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *detailLabel;
@property (nonatomic, copy) dispatch_block_t onReveal;
@property (nonatomic, copy) dispatch_block_t onSkipNext;
@end

@implementation DKSmartFeedHiddenOverlayView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.backgroundColor = [UIColor colorWithWhite:0.05 alpha:0.93];
        self.userInteractionEnabled = YES;

        UIStackView *stack = [[UIStackView alloc] init];
        stack.axis = UILayoutConstraintAxisVertical;
        stack.alignment = UIStackViewAlignmentCenter;
        stack.spacing = 12.0;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:stack];

        _titleLabel = [UILabel new];
        _titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        _titleLabel.textColor = UIColor.whiteColor;
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.numberOfLines = 2;
        [stack addArrangedSubview:_titleLabel];

        _detailLabel = [UILabel new];
        _detailLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightRegular];
        _detailLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.72];
        _detailLabel.textAlignment = NSTextAlignmentCenter;
        _detailLabel.numberOfLines = 3;
        [stack addArrangedSubview:_detailLabel];

        UIStackView *btnRow = [UIStackView new];
        btnRow.axis = UILayoutConstraintAxisHorizontal;
        btnRow.spacing = 12.0;
        [stack addArrangedSubview:btnRow];

        UIButton *revealBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [revealBtn setTitle:@"查看原作品" forState:UIControlStateNormal];
        [revealBtn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        revealBtn.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
        revealBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.16];
        revealBtn.layer.cornerRadius = 16.0;
        revealBtn.contentEdgeInsets = UIEdgeInsetsMake(8, 16, 8, 16);
        [revealBtn addTarget:self action:@selector(tapReveal) forControlEvents:UIControlEventTouchUpInside];
        [btnRow addArrangedSubview:revealBtn];

        UIButton *nextBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [nextBtn setTitle:@"下一条" forState:UIControlStateNormal];
        [nextBtn setTitleColor:UIColor.blackColor forState:UIControlStateNormal];
        nextBtn.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
        nextBtn.backgroundColor = UIColor.whiteColor;
        nextBtn.layer.cornerRadius = 16.0;
        nextBtn.contentEdgeInsets = UIEdgeInsetsMake(8, 18, 8, 18);
        [nextBtn addTarget:self action:@selector(tapNext) forControlEvents:UIControlEventTouchUpInside];
        [btnRow addArrangedSubview:nextBtn];

        [NSLayoutConstraint activateConstraints:@[
            [stack.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [stack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [stack.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:28.0],
            [stack.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-28.0],
        ]];
    }
    return self;
}

- (void)tapReveal {
    if (self.onReveal) self.onReveal();
}

- (void)tapNext {
    if (self.onSkipNext) self.onSkipNext();
}

@end

static void DKSmartFeedRemoveOverlay(UIViewController *vc) {
    if (!vc) return;
    DKSmartFeedHiddenOverlayView *overlay = objc_getAssociatedObject(vc, &kDKHiddenOverlayKey);
    if (overlay) {
        [overlay removeFromSuperview];
        objc_setAssociatedObject(vc, &kDKHiddenOverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DKSmartFeedShowOverlay(UIViewController *vc, NSString *awemeID, NSString *title, NSString *detail) {
    UIView *host = vc.viewIfLoaded;
    if (!host) return;
    DKSmartFeedHiddenOverlayView *overlay = objc_getAssociatedObject(vc, &kDKHiddenOverlayKey);
    if (!overlay) {
        overlay = [[DKSmartFeedHiddenOverlayView alloc] initWithFrame:host.bounds];
        objc_setAssociatedObject(vc, &kDKHiddenOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [host addSubview:overlay];
    }
    overlay.frame = host.bounds;
    overlay.ownerVC = vc;
    overlay.awemeID = awemeID;
    overlay.titleLabel.text = title ?: @"已由智能内容过滤隐藏";
    overlay.detailLabel.text = detail ?: @"";
    [host bringSubviewToFront:overlay];

    __weak UIViewController *weakVC = vc;
    NSString *capturedID = [awemeID copy];
    overlay.onReveal = ^{
        UIViewController *strongVC = weakVC;
        if (!strongVC) return;
        if (capturedID.length) {
            objc_setAssociatedObject(strongVC, &kDKRevealedAwemeKey, capturedID, OBJC_ASSOCIATION_COPY_NONATOMIC);
        }
        DKSmartFeedRemoveOverlay(strongVC);
        [[DKFeedPagingArbiter shared] notifyUserInteraction];
    };
    overlay.onSkipNext = ^{
        UIViewController *strongVC = weakVC;
        if (!strongVC) return;
        [[DKFeedPagingArbiter shared] notifyUserInteraction];
        DKFeedPagingTicket *manualTicket = [[DKFeedPagingArbiter shared]
            requestPagingForAwemeID:capturedID ?: @"manual"
                              scene:DKFeedPagingSceneForController(strongVC, nil)
                             source:DKFeedPagingSourceFilterAutoSkip
                              delay:0.0
                          outReason:NULL];
        if (manualTicket) {
            DKFeedPagingScheduleExecution(manualTicket, strongVC, nil);
        }
    };
}

static void DKSmartFeedEvaluatePresentation(UIViewController *vc, BOOL allowAutoSkip) {
    if (!NSThread.isMainThread || !vc) return;
    if (!gDKActiveFilterControllers) gDKActiveFilterControllers = [NSHashTable weakObjectsHashTable];
    [gDKActiveFilterControllers addObject:vc];
    DKSmartFeedObserveTablePanForView(vc.viewIfLoaded);

    if (DKFilterBool(vc, @selector(isPreload))) {
        DKSmartFeedRemoveOverlay(vc);
        return;
    }

    id model = DKFilterObject(vc, @selector(model));
    NSString *awemeID = DKVideoQualityAwemeID(model);
    DKFeedPagingUpdateActiveContext(vc, model);
    DKSmartFeedScene scene = DKFeedPagingSceneForController(vc, model);

    DKSmartFeedFilterEngine *engine = [DKSmartFeedFilterEngine shared];
    if (!engine.isEnabled) {
        DKSmartFeedRemoveOverlay(vc);
        [[DKFeedPagingArbiter shared] beginWorkSessionWithAwemeID:awemeID scene:scene kept:YES];
        return;
    }

    NSString *revealedID = objc_getAssociatedObject(vc, &kDKRevealedAwemeKey);
    if (awemeID.length && [revealedID isEqualToString:awemeID]) {
        DKSmartFeedRemoveOverlay(vc);
        [[DKFeedPagingArbiter shared] beginWorkSessionWithAwemeID:awemeID scene:scene kept:YES];
        return;
    }

    DKSmartFeedWorkSnapshot *snapshot = DKSmartFeedSnapshotFromAweme(model, scene);
    if (!snapshot) {
        DKSmartFeedRemoveOverlay(vc);
        [[DKFeedPagingArbiter shared] beginWorkSessionWithAwemeID:awemeID scene:scene kept:YES];
        return;
    }

    DKSmartFeedDecision *decision = [engine evaluateSnapshot:snapshot];
    [[DKFeedPagingArbiter shared] setMaxConsecutiveSkips:engine.maxConsecutiveSkips];
    [[DKFeedPagingArbiter shared] beginWorkSessionWithAwemeID:awemeID scene:scene kept:!decision.filtered];

    if (!decision.filtered) {
        DKSmartFeedRemoveOverlay(vc);
        return;
    }

    if (decision.executionMode == DKSmartFeedExecutionModeHide || !allowAutoSkip || !awemeID.length) {
        [engine recordExecutionAction:DKSmartFeedExecutionModeHide];
        NSString *detail = [NSString stringWithFormat:@"%@\n规则ID：%@ · 场景：%@",
                            decision.reason ?: @"命中过滤规则",
                            decision.ruleID ?: @"-",
                            DKSmartFeedSceneTitle(scene)];
        DKSmartFeedShowOverlay(vc, awemeID, @"已由智能内容过滤隐藏", detail);
        return;
    }

    // 自动跳过模式：通过共享翻页仲裁器触发真实原生翻页；触达上限或末尾时安全降级为隐藏提示。
    DKFeedPagingStopReason stopReason = DKFeedPagingStopReasonNone;
    DKFeedPagingTicket *ticket = [[DKFeedPagingArbiter shared] requestPagingForAwemeID:awemeID
                                                                                 scene:scene
                                                                                source:DKFeedPagingSourceFilterAutoSkip
                                                                                 delay:0.08
                                                                             outReason:&stopReason];
    if (!ticket) {
        if (stopReason == DKFeedPagingStopReasonMaxConsecutiveSkips || stopReason == DKFeedPagingStopReasonEndOfFeed) {
            [engine recordExecutionAction:DKSmartFeedExecutionModeHide];
            NSString *note = (stopReason == DKFeedPagingStopReasonMaxConsecutiveSkips)
                ? [NSString stringWithFormat:@"已达最大连续跳过上限(%lu次)，已安全暂停自动跳过\n%@",
                   (unsigned long)engine.maxConsecutiveSkips, decision.reason ?: @""]
                : [NSString stringWithFormat:@"已到达当前列表末尾，安全停止\n%@", decision.reason ?: @""];
            DKSmartFeedShowOverlay(vc, awemeID, @"自动跳过已安全暂停", note);
        }
        return;
    }

    __weak UIViewController *weakVC = vc;
    NSString *reasonCopy = [decision.reason copy];
    NSString *ruleCopy = [decision.ruleID copy];
    DKFeedPagingScheduleExecution(ticket, vc, ^(BOOL executed, DKFeedPagingStopReason execReason) {
        if (executed) {
            [engine recordExecutionAction:DKSmartFeedExecutionModeAutoSkip];
            return;
        }
        UIViewController *strongVC = weakVC;
        if (!strongVC || !engine.isEnabled) return;
        if (execReason == DKFeedPagingStopReasonMaxConsecutiveSkips
            || execReason == DKFeedPagingStopReasonEndOfFeed
            || execReason == DKFeedPagingStopReasonNoNextTarget) {
            [engine recordExecutionAction:DKSmartFeedExecutionModeHide];
            NSString *detail = [NSString stringWithFormat:@"%@（%@\n规则：%@）",
                                execReason == DKFeedPagingStopReasonMaxConsecutiveSkips ? @"已达最大连续跳过次数" : @"无下一条作品，安全停止",
                                reasonCopy ?: @"", ruleCopy ?: @"-"];
            DKSmartFeedShowOverlay(strongVC, awemeID, @"自动跳过已停止", detail);
        }
    });
}

void DKSmartFeedFilterRefreshVisibleViews(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKSmartFeedFilterRefreshVisibleViews(); });
        return;
    }
    BOOL enabled = [DKSmartFeedFilterEngine shared].isEnabled;
    if (!enabled) {
        [[DKFeedPagingArbiter shared] cancelPendingWithReason:DKFeedPagingStopReasonDisabled resetConsecutiveSkips:YES];
    }
    for (UIViewController *vc in gDKActiveFilterControllers.allObjects) {
        if (!enabled) {
            objc_setAssociatedObject(vc, &kDKRevealedAwemeKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
            DKSmartFeedRemoveOverlay(vc);
        } else if (vc.viewIfLoaded.window && DKFilterBool(vc, @selector(isDisplaying))) {
            DKSmartFeedEvaluatePresentation(vc, NO);
        }
    }
}

void DKSmartFeedNotifyWorkCompleted(id aweme) {
    NSString *awemeID = DKVideoQualityAwemeID(aweme);
    if (!awemeID.length) return;
    [[DKSmartFeedFilterEngine shared] observePlaybackAwemeID:awemeID
                                              elapsedSeconds:0
                                                totalSeconds:0
                                                   completed:YES
                                                         now:NSDate.date.timeIntervalSince1970];
}

#pragma mark - 播放页展示前/展示生命周期 Hook

%group DKSmartFeedWillDisplayHooks
%hook AWEPlayInteractionViewController
- (void)willDisplay {
    %orig;
    DKSmartFeedEvaluatePresentation(self, NO);
}
%end
%end

%group DKSmartFeedAppearHooks
%hook AWEPlayInteractionViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    DKSmartFeedEvaluatePresentation(self, YES);
}
- (void)viewWillDisappear:(BOOL)animated {
    [[DKFeedPagingArbiter shared] cancelPendingWithReason:DKFeedPagingStopReasonStaleSession resetConsecutiveSkips:NO];
    %orig;
}
%end
%end

%group DKSmartFeedSetModelHooks
%hook AWEPlayInteractionViewController
- (void)setModel:(id)model {
    objc_setAssociatedObject(self, &kDKRevealedAwemeKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
    DKSmartFeedRemoveOverlay(self);
    %orig;
}
%end
%end

#pragma mark - 长按菜单快捷作者管理

static void DKSmartFeedDismissPanelAndRun(dispatch_block_t action) {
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

static void DKSmartFeedPostPrompt(UIResponder *responder, NSString *title, NSString *subtitle) {
    DKPromptContent *content = [DKPromptContent new];
    content.icon = [UIImage systemImageNamed:@"line.3.horizontal.decrease.circle" withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:13.0 weight:UIImageSymbolWeightSemibold]];
    content.title = title;
    content.subtitle = subtitle;
    content.tone = DKPromptToneSuccess;
    UIWindowScene *scene = DKPromptSceneForResponder(responder);
    DKPromptDismissOwner(@"smart_feed_filter_action", scene);
    DKPromptPostResult(content, scene, @"smart_feed_filter_action");
}

static NSArray *DKSmartFeedLongPressItems(id aweme, id panel, NSString **signatureOut) {
    DKSmartFeedFilterEngine *engine = [DKSmartFeedFilterEngine shared];
    if (!engine.isEnabled) {
        if (signatureOut) *signatureOut = @"sf0";
        return @[];
    }
    NSString *uid = nil, *secUID = nil, *nickname = nil;
    DKSmartFeedExtractAuthorIdentity(aweme, &uid, &secUID, &nickname);
    NSString *stableID = uid.length ? uid : secUID;
    if (!stableID.length) {
        if (signatureOut) *signatureOut = @"sf_noid";
        return @[];
    }
    BOOL isWL = [engine isAuthorWhitelistedUID:uid secUID:secUID];
    BOOL isBL = [engine isAuthorBlacklistedUID:uid secUID:secUID];
    if (signatureOut) {
        *signatureOut = [NSString stringWithFormat:@"sf1|%lu|%d|%d|%@", (unsigned long)engine.configVersion, isWL, isBL, stableID];
    }
    Class vmCls = NSClassFromString(@"AWELongPressPanelBaseViewModel");
    if (!vmCls) return @[];

    NSMutableArray *items = [NSMutableArray arrayWithCapacity:2];
    __weak UIResponder *weakPanel = [panel isKindOfClass:UIResponder.class] ? panel : nil;
    NSString *displayName = nickname.length ? nickname : stableID;

    AWELongPressPanelBaseViewModel *blItem = [vmCls new];
    blItem.awemeModel = aweme;
    blItem.actionType = kDKFeedFilterBlacklistAction;
    blItem.duxIconName = @"ic_eyeslash_outlined_20";
    blItem.describeString = isBL ? @"移出过滤黑名单" : @"拉黑作者(过滤)";
    blItem.action = ^{
        DKSmartFeedDismissPanelAndRun(^{
            if (isBL) {
                [engine removeBlacklistUID:stableID];
                DKSmartFeedPostPrompt(weakPanel, @"已移出作者黑名单", displayName);
            } else {
                [engine addBlacklistUID:stableID nickname:displayName];
                DKSmartFeedPostPrompt(weakPanel, @"已加入作者黑名单", [NSString stringWithFormat:@"%@ (UID:%@)", displayName, stableID]);
            }
            DKSmartFeedFilterRefreshVisibleViews();
        });
    };
    [items addObject:blItem];

    AWELongPressPanelBaseViewModel *wlItem = [vmCls new];
    wlItem.awemeModel = aweme;
    wlItem.actionType = kDKFeedFilterWhitelistAction;
    wlItem.duxIconName = @"ic_star_outlined_20";
    wlItem.describeString = isWL ? @"移出过滤白名单" : @"作者加白名单";
    wlItem.action = ^{
        DKSmartFeedDismissPanelAndRun(^{
            if (isWL) {
                [engine removeWhitelistUID:stableID];
                DKSmartFeedPostPrompt(weakPanel, @"已移出作者白名单", displayName);
            } else {
                [engine addWhitelistUID:stableID nickname:displayName];
                DKSmartFeedPostPrompt(weakPanel, @"已加入作者白名单", [NSString stringWithFormat:@"%@（最高优先保留）", displayName]);
            }
            DKSmartFeedFilterRefreshVisibleViews();
        });
    };
    [items addObject:wlItem];
    return items;
}

%ctor {
    Class interactionCls = NSClassFromString(@"AWEPlayInteractionViewController");
    if (interactionCls) {
        if (DKFilterMethod(interactionCls, @selector(willDisplay), "v", @[])) {
            %init(DKSmartFeedWillDisplayHooks);
        }
        if (DKFilterMethod(interactionCls, @selector(viewDidAppear:), "v", @[@"B"])
            && DKFilterMethod(interactionCls, @selector(viewWillDisappear:), "v", @[@"B"])) {
            %init(DKSmartFeedAppearHooks);
        }
        if (DKFilterMethod(interactionCls, @selector(setModel:), "v", @[@"@"])) {
            %init(DKSmartFeedSetModelHooks);
        }
    }

    DKProgressTimeRegisterObserver(@"smart_feed_watched", ^(UIView *slider, double elapsed, double total) {
        DKSmartFeedFilterEngine *engine = [DKSmartFeedFilterEngine shared];
        if (!engine.isEnabled || !engine.isWatchedFilterEnabled) return;
        UIViewController *vc = slider ? DKPlayInteractionControllerForView(slider) : nil;
        id model = vc ? DKFilterObject(vc, @selector(model)) : DKFeedPagingCurrentAwemeModel();
        NSString *awemeID = DKVideoQualityAwemeID(model);
        if (!awemeID.length) return;
        [engine observePlaybackAwemeID:awemeID elapsedSeconds:elapsed totalSeconds:total completed:NO now:NSDate.date.timeIntervalSince1970];
    });

    DKLongPressMenuRegisterFeedProvider(@"smart_feed_author", ^NSArray *(id aweme, id panel, NSString **signatureOut) {
        return DKSmartFeedLongPressItems(aweme, panel, signatureOut);
    });
}
