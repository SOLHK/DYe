//
//  DKSmartPlaybackHooks.xm
//  智能播放控制与自动化运行时 Hook 层：
//  - ABI 校验探测真实播放器倍速与 seek 接口（绝不伪造私有变量）；
//  - 复用 AWEPlayVideoViewController 生命周期与 playerWillLoopPlaying: 回调；
//  - 与全屏评论补播（DKCommentFullBackdrop）、智能过滤自动跳过（DKFeedPagingArbiter）严格协调；
//  - 响应手动暂停、拖动、评论、弹窗、音频中断、退后台与页面销毁，实时作废旧任务；
//  - 在作品长按面板注册快捷倍速与自动翻页手动暂停/继续入口（零修改动态 Dock）。
//

#import "DKSmartPlayback.h"
#import "DKContentFilter.h"
#import "DKSmartFeedFilterExecution.h"
#import "DKSmartFeedFilterModel.h"
#import "DKFeedPagingArbiter.h"
#import "DKFeedPagingBridge.h"
#import "DKLongPressMenu.h"
#import "DKProgressTime.h"
#import "DKPrompt.h"
#import "DKSettings.h"
#import "DKSmartClean.h"
#import "DKUtils.h"
#import "DKVideoFullscreen.h"
#import "DKVideoQualityRuntime.h"
#import "DouyinHeaders.h"
#import <AVFAudio/AVFAudio.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>

static const unsigned long long kDKPlaybackQuickSpeedAction = 7715;
static const unsigned long long kDKPlaybackAutoPauseAction = 7716;

static __weak AWEPlayVideoViewController *gDKActivePlayerVC = nil;
static __weak AWEDPlayerViewController_Merge *gDKActiveMergeVC = nil;
static NSString *gDKActivePlayerAwemeID = nil;
static BOOL gDKManualPaused = NO;
static BOOL gDKProgrammaticPause = NO;
static BOOL gDKAppBackgrounded = NO;
static BOOL gDKAudioInterrupted = NO;
static char kDKLastResumedAwemeKey;

#pragma mark - 真实播放器接口探测与调用（ABI 校验）

static NSArray *DKPBPlayerTargets(AWEPlayVideoViewController *vc) {
    NSMutableArray *targets = [NSMutableArray arrayWithCapacity:4];
    if (!vc) return targets;
    [targets addObject:vc];
    id pc = DKFilterObject(vc, NSSelectorFromString(@"playerController"));
    if (pc) {
        [targets addObject:pc];
        id engine = DKFilterObject(pc, NSSelectorFromString(@"videoEngine"));
        if (engine) [targets addObject:engine];
    }
    UIViewController *parent = vc.parentViewController;
    if (parent && DKFilterIsClass(parent, @"AWEDPlayerViewController_Merge")) {
        [targets addObject:parent];
    }
    return targets;
}

static BOOL DKPBSetRateOnObject(id target, double rate, NSString **usedSelectorOut) {
    if (!target) return NO;
    Class cls = object_getClass(target);
    static NSArray<NSString *> *selectors;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        selectors = @[ @"setPlaybackRate:", @"setSpeed:", @"setPlaySpeed:" ];
    });
    for (NSString *name in selectors) {
        SEL sel = NSSelectorFromString(name);
        if (DKFilterMethod(cls, sel, "v", @[@"d"])) {
            @try {
                ((void (*)(id, SEL, double))objc_msgSend)(target, sel, rate);
                if (usedSelectorOut) *usedSelectorOut = [NSString stringWithFormat:@"%@.%@(double)", NSStringFromClass(cls), name];
                return YES;
            } @catch (__unused NSException *e) {}
        } else if (DKFilterMethod(cls, sel, "v", @[@"f"])) {
            @try {
                ((void (*)(id, SEL, float))objc_msgSend)(target, sel, (float)rate);
                if (usedSelectorOut) *usedSelectorOut = [NSString stringWithFormat:@"%@.%@(float)", NSStringFromClass(cls), name];
                return YES;
            } @catch (__unused NSException *e) {}
        }
    }
    return NO;
}

static BOOL DKPBApplySpeedToPlayerVC(AWEPlayVideoViewController *vc, double rate) {
    if (!vc) return NO;
    DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
    double clamped = [engine clampSpeed:rate];
    for (id target in DKPBPlayerTargets(vc)) {
        NSString *used = nil;
        if (DKPBSetRateOnObject(target, clamped, &used)) {
            engine.speedControlVerified = YES;
            if (used.length) engine.verifiedSpeedSelector = used;
            return YES;
        }
    }
    return NO;
}

static BOOL DKPBProbeSeekOnTargets(AWEPlayVideoViewController *vc, id *targetOut, SEL *selOut, BOOL *hasCompletionOut, BOOL *isFloatOut) {
    for (id target in DKPBPlayerTargets(vc)) {
        Class cls = object_getClass(target);
        SEL seekComp = NSSelectorFromString(@"seekToTime:completion:");
        if (DKFilterMethod(cls, seekComp, "v", @[@"d", @"@"])) {
            if (targetOut) *targetOut = target;
            if (selOut) *selOut = seekComp;
            if (hasCompletionOut) *hasCompletionOut = YES;
            if (isFloatOut) *isFloatOut = NO;
            return YES;
        }
        if (DKFilterMethod(cls, seekComp, "v", @[@"f", @"@"])) {
            if (targetOut) *targetOut = target;
            if (selOut) *selOut = seekComp;
            if (hasCompletionOut) *hasCompletionOut = YES;
            if (isFloatOut) *isFloatOut = YES;
            return YES;
        }
        for (NSString *name in @[@"seekToTime:", @"setStartTime:"]) {
            SEL sel = NSSelectorFromString(name);
            if (DKFilterMethod(cls, sel, "v", @[@"d"])) {
                if (targetOut) *targetOut = target;
                if (selOut) *selOut = sel;
                if (hasCompletionOut) *hasCompletionOut = NO;
                if (isFloatOut) *isFloatOut = NO;
                return YES;
            }
            if (DKFilterMethod(cls, sel, "v", @[@"f"])) {
                if (targetOut) *targetOut = target;
                if (selOut) *selOut = sel;
                if (hasCompletionOut) *hasCompletionOut = NO;
                if (isFloatOut) *isFloatOut = YES;
                return YES;
            }
        }
    }
    return NO;
}

static void DKPBRefreshSeekCapability(AWEPlayVideoViewController *vc) {
    DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
    if (engine.seekCapabilityVerified || !vc) return;
    id target = nil;
    SEL sel = NULL;
    BOOL hasComp = NO, isFloat = NO;
    if (DKPBProbeSeekOnTargets(vc, &target, &sel, &hasComp, &isFloat)) {
        engine.seekCapabilityVerified = YES;
        engine.verifiedSeekSelector = [NSString stringWithFormat:@"%@.%@", NSStringFromClass(object_getClass(target)), NSStringFromSelector(sel)];
    }
}

static BOOL DKPBPerformSeek(AWEPlayVideoViewController *vc, double seconds) {
    if (!vc || !isfinite(seconds) || seconds <= 0.0) return NO;
    id target = nil;
    SEL sel = NULL;
    BOOL hasComp = NO, isFloat = NO;
    if (!DKPBProbeSeekOnTargets(vc, &target, &sel, &hasComp, &isFloat)) return NO;
    DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
    engine.seekCapabilityVerified = YES;
    engine.verifiedSeekSelector = [NSString stringWithFormat:@"%@.%@", NSStringFromClass(object_getClass(target)), NSStringFromSelector(sel)];
    @try {
        if (hasComp) {
            void (^noop)(BOOL) = ^(__unused BOOL finished) {};
            if (isFloat) ((void (*)(id, SEL, float, id))objc_msgSend)(target, sel, (float)seconds, noop);
            else ((void (*)(id, SEL, double, id))objc_msgSend)(target, sel, seconds, noop);
        } else {
            if (isFloat) ((void (*)(id, SEL, float))objc_msgSend)(target, sel, (float)seconds);
            else ((void (*)(id, SEL, double))objc_msgSend)(target, sel, seconds);
        }
        return YES;
    } @catch (__unused NSException *e) {
        return NO;
    }
}

#pragma mark - 辅助上下文判定

static BOOL DKPBIsPhotoModel(id model) {
    if (!DKFilterIsClass(model, @"AWEAwemeModel")) return NO;
    if ([(AWEAwemeModel *)model awemeType] == 68) return YES;
    id album = DKFilterObject(model, NSSelectorFromString(@"albumImages"));
    return [album isKindOfClass:NSArray.class] && [(NSArray *)album count] > 0;
}

static UIViewController *DKPBInteractionControllerForPlayerVC(AWEPlayVideoViewController *vc) {
    UIView *v = vc.viewIfLoaded;
    UIViewController *interaction = v ? DKPlayInteractionControllerForView(v) : nil;
    if (interaction) return interaction;
    // 在同级子控制器或父级 Cell 中寻找 AWEPlayInteractionViewController。
    UIViewController *parent = vc.parentViewController;
    for (UIViewController *sibling in parent.childViewControllers) {
        if (DKFilterIsClass(sibling, @"AWEPlayInteractionViewController")) return sibling;
    }
    return nil;
}

static DKSmartPlaybackGuardReason DKPBCurrentGuards(UIViewController *interactionVC) {
    DKSmartPlaybackGuardReason guards = DKSmartPlaybackGuardNone;
    if (gDKManualPaused) guards |= DKSmartPlaybackGuardManualPause;
    if (gDKAppBackgrounded || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
        guards |= DKSmartPlaybackGuardAppBackgrounded;
    }
    if (gDKAudioInterrupted) guards |= DKSmartPlaybackGuardAudioInterrupted;
    UIWindow *window = interactionVC.viewIfLoaded.window;
    if (DKCommentFullPanelOnScreen()
        || (window && DKSmartCleanCommentIsActiveInWindow(window))
        || DKFilterBool(interactionVC, @selector(isCommentVCShowing))) {
        guards |= DKSmartPlaybackGuardCommentOpen;
    }
    if (DKFilterBool(interactionVC, @selector(isSlidingPorgressSlider))) {
        guards |= DKSmartPlaybackGuardProgressSliding;
    }
    NSString *blockReason = nil;
    if (DKFeedPagingHasBlockingUI(interactionVC, &blockReason)) {
        if ([blockReason isEqualToString:@"comment_open"]) guards |= DKSmartPlaybackGuardCommentOpen;
        else if ([blockReason isEqualToString:@"user_scrolling"] || [blockReason isEqualToString:@"user_pan_active"]) guards |= DKSmartPlaybackGuardUserDragging;
        else if ([blockReason isEqualToString:@"modal_or_sheet_open"]) guards |= DKSmartPlaybackGuardSheetOpen;
        else if ([blockReason isEqualToString:@"progress_sliding"]) guards |= DKSmartPlaybackGuardProgressSliding;
        else if ([blockReason isEqualToString:@"app_not_active"]) guards |= DKSmartPlaybackGuardAppBackgrounded;
        else if ([blockReason isEqualToString:@"view_not_in_window"] || [blockReason isEqualToString:@"not_displaying"]) guards |= DKSmartPlaybackGuardPageDisappeared;
    }
    return guards;
}

static void DKPBApplyCurrentSpeedForVC(AWEPlayVideoViewController *vc, id model) {
    if (!vc) return;
    DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
    if (!engine.isEnabled) {
        if (engine.speedControlVerified) DKPBApplySpeedToPlayerVC(vc, 1.0);
        return;
    }
    if (DKFilterIsLive(model) || DKPBIsPhotoModel(model)) return;
    NSString *awemeID = DKVideoQualityAwemeID(model);
    double target = [engine targetSpeedForAwemeID:awemeID];
    DKPBApplySpeedToPlayerVC(vc, target);
}

static void DKPBMaybeResumeProgressForVC(AWEPlayVideoViewController *vc, id model) {
    if (!vc || !model) return;
    DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
    if (!engine.isProgressMemoryEnabled) return;
    if (DKFilterIsLive(model) || DKPBIsPhotoModel(model) || DKFilterSpecialCard(model, NULL)) return;
    DKPBRefreshSeekCapability(vc);
    if (!engine.seekCapabilityVerified) return;

    NSString *awemeID = DKVideoQualityAwemeID(model);
    if (!awemeID.length) return;
    NSString *lastResumed = objc_getAssociatedObject(vc, &kDKLastResumedAwemeKey);
    if ([lastResumed isEqualToString:awemeID]) return;

    double durationSec = 0.0;
    DKSmartFeedWorkSnapshot *snap = DKSmartFeedSnapshotFromAweme(model, DKSmartFeedSceneUnknown);
    if (snap && snap.hasDurationMs && snap.durationMs > 0) {
        durationSec = (double)snap.durationMs / 1000.0;
    }
    double resumePos = [engine safeResumePositionForAwemeID:awemeID duration:durationSec];
    if (resumePos <= 0.0) return;

    objc_setAssociatedObject(vc, &kDKLastResumedAwemeKey, awemeID, OBJC_ASSOCIATION_COPY_NONATOMIC);
    __weak AWEPlayVideoViewController *weakVC = vc;
    NSString *capturedID = [awemeID copy];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        AWEPlayVideoViewController *strongVC = weakVC;
        if (!strongVC || !strongVC.viewIfLoaded.window || !engine.isProgressMemoryEnabled) return;
        id liveModel = DKFilterObject(strongVC, @selector(model));
        if (![DKVideoQualityAwemeID(liveModel) isEqualToString:capturedID]) return;
        DKPBPerformSeek(strongVC, resumePos);
    });
}

void DKSmartPlaybackRefreshCurrentPlayer(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKSmartPlaybackRefreshCurrentPlayer(); });
        return;
    }
    AWEPlayVideoViewController *vc = gDKActivePlayerVC;
    if (!vc) return;
    id model = DKFilterObject(vc, @selector(model));
    DKPBApplyCurrentSpeedForVC(vc, model);
    if (![DKSmartPlaybackEngine shared].isEnabled) {
        [[DKFeedPagingArbiter shared] cancelPendingForSource:DKFeedPagingSourcePlaybackAutoNext
                                                     awemeID:nil
                                                      reason:DKFeedPagingStopReasonDisabled
                                       resetConsecutiveSkips:NO];
    }
}

#pragma mark - 播放器生命周期 Hook

%group DKSmartPlaybackModelHooks
%hook AWEPlayVideoViewController
- (void)setModel:(id)model {
    NSString *oldID = DKVideoQualityAwemeID(DKFilterObject(self, @selector(model)));
    NSString *newID = DKVideoQualityAwemeID(model);
    if (oldID.length && newID.length && ![oldID isEqualToString:newID]) {
        objc_setAssociatedObject(self, &kDKLastResumedAwemeKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
        if (self == gDKActivePlayerVC) {
            gDKManualPaused = NO;
            [[DKSmartPlaybackEngine shared] flushProgressStore];
            [[DKFeedPagingArbiter shared] cancelPendingForSource:DKFeedPagingSourcePlaybackAutoNext
                                                         awemeID:oldID
                                                          reason:DKFeedPagingStopReasonStaleSession
                                           resetConsecutiveSkips:NO];
        }
    }
    %orig;
    DKPBRefreshSeekCapability(self);
    if (self.viewIfLoaded.window) {
        gDKActivePlayerVC = self;
        gDKActivePlayerAwemeID = [newID copy];
        DKPBApplyCurrentSpeedForVC(self, model);
        DKPBMaybeResumeProgressForVC(self, model);
    }
}
%end
%end

%group DKSmartPlaybackVisibilityHooks
%hook AWEPlayVideoViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    id model = DKFilterObject(self, @selector(model));
    NSString *awemeID = DKVideoQualityAwemeID(model);
    if (gDKActivePlayerVC != self || (awemeID.length && ![awemeID isEqualToString:gDKActivePlayerAwemeID])) {
        gDKManualPaused = NO;
    }
    gDKActivePlayerVC = self;
    gDKActivePlayerAwemeID = [awemeID copy];
    if (DKFilterIsClass(self.parentViewController, @"AWEDPlayerViewController_Merge")) {
        gDKActiveMergeVC = (AWEDPlayerViewController_Merge *)self.parentViewController;
    }
    DKPBRefreshSeekCapability(self);
    DKPBApplyCurrentSpeedForVC(self, model);
    DKPBMaybeResumeProgressForVC(self, model);
}

- (void)viewDidDisappear:(BOOL)animated {
    if (self == gDKActivePlayerVC) {
        if ([DKSmartPlaybackEngine shared].speedControlVerified) {
            DKPBApplySpeedToPlayerVC(self, 1.0);
        }
        [[DKSmartPlaybackEngine shared] flushProgressStore];
        [[DKFeedPagingArbiter shared] notifyPageDisappeared];
    }
    %orig;
}
%end
%end

%group DKSmartPlaybackLoopHooks
%hook AWEPlayVideoViewController
- (void)playerWillLoopPlaying:(id)player {
    %orig;
    id model = DKFilterObject(self, @selector(model));
    NSString *awemeID = DKVideoQualityAwemeID(model);
    // 1. 通知智能内容过滤已完播（复用唯一完播钩子，零重复 Hook）。
    DKSmartFeedNotifyWorkCompleted(model);
    // 2. 清除已完播作品的进度记忆。
    DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
    [engine markCompletedAwemeID:awemeID];
    if (!engine.isEnabled) return;

    UIViewController *interactionVC = DKPBInteractionControllerForPlayerVC(self);
    DKSmartFeedScene scene = interactionVC ? DKFeedPagingSceneForController(interactionVC, model) : DKFeedPagingCurrentScene();
    BOOL isLive = DKFilterIsLive(model);
    BOOL isPhoto = DKPBIsPhotoModel(model);
    BOOL isSpecial = DKFilterSpecialCard(model, NULL) || DKFilterIsArticle(model);
    DKSmartPlaybackGuardReason guards = DKPBCurrentGuards(interactionVC);

    DKSmartPlaybackEndDecision *decision = [engine evaluatePlaybackEndedForAwemeID:awemeID
                                                                             scene:scene
                                                                            isLive:isLive
                                                                           isPhoto:isPhoto
                                                                     isSpecialCard:isSpecial
                                                                      activeGuards:guards
                                                                           arbiter:[DKFeedPagingArbiter shared]];
    if (decision.action == DKSmartPlaybackEndActionPauseAtEnd) {
        AWEDPlayerViewController_Merge *merge = (AWEDPlayerViewController_Merge *)self.parentViewController;
        if (DKFilterIsClass(merge, @"AWEDPlayerViewController_Merge")) {
            __weak AWEDPlayerViewController_Merge *weakMerge = merge;
            NSString *capturedID = [awemeID copy];
            dispatch_async(dispatch_get_main_queue(), ^{
                AWEDPlayerViewController_Merge *strongMerge = weakMerge;
                if (!strongMerge || DKCommentFullPanelOnScreen()) return;
                if (capturedID.length && ![DKVideoQualityAwemeID(strongMerge.model) isEqualToString:capturedID]) return;
                gDKProgrammaticPause = YES;
                @try { [strongMerge pause]; } @finally { gDKProgrammaticPause = NO; }
            });
        }
    } else if (decision.action == DKSmartPlaybackEndActionScheduleAutoNext && decision.pagingTicket) {
        DKFeedPagingScheduleExecution(decision.pagingTicket, interactionVC, nil);
    }
}
%end
%end

%group DKSmartPlaybackMergePauseHooks
%hook AWEDPlayerViewController_Merge
- (void)pause {
    if (!gDKProgrammaticPause && self.viewIfLoaded.window && !DKCommentFullPanelOnScreen()) {
        gDKManualPaused = YES;
        [[DKFeedPagingArbiter shared] cancelPendingWithReason:DKFeedPagingStopReasonUserCancelled resetConsecutiveSkips:NO];
    }
    %orig;
}
- (void)play {
    if (self.viewIfLoaded.window) {
        gDKManualPaused = NO;
    }
    %orig;
}
%end
%end

#pragma mark - 作品长按面板：快捷倍速与自动翻页开关

static void DKPBDismissPanelAndRun(dispatch_block_t action) {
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

static void DKPBShowPrompt(UIResponder *responder, NSString *title, NSString *subtitle) {
    DKPromptContent *content = [DKPromptContent new];
    content.icon = [UIImage systemImageNamed:@"gauge.with.needle" withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:13.0 weight:UIImageSymbolWeightSemibold]];
    content.title = title;
    content.subtitle = subtitle;
    content.tone = DKPromptToneInformation;
    UIWindowScene *scene = DKPromptSceneForResponder(responder);
    DKPromptDismissOwner(@"smart_playback_action", scene);
    DKPromptPostResult(content, scene, @"smart_playback_action");
}

static UIViewController *DKPBTopPresenterFromWindow(UIWindow *window) {
    UIViewController *vc = window.rootViewController;
    for (NSUInteger i = 0; i < 24 && vc.presentedViewController && !vc.presentedViewController.isBeingDismissed; i++) {
        vc = vc.presentedViewController;
    }
    return vc;
}

static void DKPBPresentQuickSpeedPicker(id aweme, UIWindow *window) {
    UIViewController *presenter = DKPBTopPresenterFromWindow(window);
    if (!presenter) return;
    DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
    NSString *awemeID = DKVideoQualityAwemeID(aweme);
    double current = [engine targetSpeedForAwemeID:awemeID];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"快捷倍速切换"
        message:[NSString stringWithFormat:@"当前目标倍速：%.2fx（播放器范围 %.2fx–%.2fx）", current, engine.minSupportedSpeed, engine.maxSupportedSpeed]
        preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSNumber *preset in [DKSmartPlaybackEngine standardSpeedPresets]) {
        double val = preset.doubleValue;
        NSString *label = (fabs(val - current) < 0.01)
            ? [NSString stringWithFormat:@"%.2gx ✓", val]
            : [NSString stringWithFormat:@"%.2gx", val];
        [sheet addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            double applied = [engine applyUserSelectedSpeed:val forAwemeID:awemeID];
            AWEPlayVideoViewController *vc = gDKActivePlayerVC;
            BOOL ok = vc ? DKPBApplySpeedToPlayerVC(vc, applied) : NO;
            DKPBShowPrompt(window, [NSString stringWithFormat:@"已切换 %.2gx 倍速", applied],
                           ok ? @"已应用到当前播放器" : @"已保存配置（等待播放器就绪应用）");
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"自定义倍速…" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        UIAlertController *input = [UIAlertController alertControllerWithTitle:@"自定义倍速"
            message:[NSString stringWithFormat:@"输入 %.2g – %.2g 之间的倍率（如 1.35 或 2.5）", engine.minSupportedSpeed, engine.maxSupportedSpeed]
            preferredStyle:UIAlertControllerStyleAlert];
        [input addTextFieldWithConfigurationHandler:^(UITextField *f) {
            f.keyboardType = UIKeyboardTypeDecimalPad;
            f.text = [NSString stringWithFormat:@"%.2g", current];
        }];
        [input addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        __weak UIAlertController *weakInput = input;
        [input addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
            double v = [weakInput.textFields.firstObject.text doubleValue];
            if (!isfinite(v) || v < 0.25 || v > 4.0) return;
            double applied = [engine applyUserSelectedSpeed:v forAwemeID:awemeID];
            AWEPlayVideoViewController *vc = gDKActivePlayerVC;
            BOOL ok = vc ? DKPBApplySpeedToPlayerVC(vc, applied) : NO;
            DKPBShowPrompt(window, [NSString stringWithFormat:@"已切换 %.2gx 倍速", applied],
                           ok ? @"已应用到当前播放器" : @"已保存配置");
        }]];
        DKSettingsApplyAppearance(input, presenter);
        [presenter presentViewController:input animated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = presenter.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(presenter.view.bounds), CGRectGetMidY(presenter.view.bounds), 1, 1);
    DKSettingsApplyAppearance(sheet, presenter);
    [presenter presentViewController:sheet animated:YES completion:nil];
}

static NSArray *DKPBLongPressItems(id aweme, id panel, NSString **signatureOut) {
    DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
    BOOL showSpeed = engine.isQuickSpeedMenuEnabled && !DKFilterIsLive(aweme) && !DKPBIsPhotoModel(aweme);
    BOOL showAutoPause = engine.isEnabled && engine.endBehavior == DKSmartPlaybackEndAutoNext;
    if (!showSpeed && !showAutoPause) {
        if (signatureOut) *signatureOut = @"pb0";
        return @[];
    }
    NSString *awemeID = DKVideoQualityAwemeID(aweme);
    double curSpeed = [engine targetSpeedForAwemeID:awemeID];
    if (signatureOut) {
        *signatureOut = [NSString stringWithFormat:@"pb1|%lu|%d|%d|%.2f|%d",
                         (unsigned long)engine.configVersion, showSpeed, showAutoPause, curSpeed, engine.manualAutoScrollPaused];
    }
    Class vmCls = NSClassFromString(@"AWELongPressPanelBaseViewModel");
    if (!vmCls) return @[];

    NSMutableArray *items = [NSMutableArray arrayWithCapacity:2];
    __weak UIWindow *weakWindow = [panel isKindOfClass:UIViewController.class]
        ? ((UIViewController *)panel).viewIfLoaded.window : nil;

    if (showSpeed) {
        AWELongPressPanelBaseViewModel *speedItem = [vmCls new];
        speedItem.awemeModel = aweme;
        speedItem.actionType = kDKPlaybackQuickSpeedAction;
        speedItem.duxIconName = @"ic_playertime_outlined_20";
        speedItem.describeString = [NSString stringWithFormat:@"倍速 %.2gx", curSpeed];
        speedItem.action = ^{
            DKPBDismissPanelAndRun(^{
                UIWindow *win = weakWindow ?: gDKActivePlayerVC.viewIfLoaded.window;
                if (win) DKPBPresentQuickSpeedPicker(aweme, win);
            });
        };
        [items addObject:speedItem];
    }

    if (showAutoPause) {
        BOOL paused = engine.manualAutoScrollPaused;
        AWELongPressPanelBaseViewModel *autoItem = [vmCls new];
        autoItem.awemeModel = aweme;
        autoItem.actionType = kDKPlaybackAutoPauseAction;
        autoItem.duxIconName = @"ic_switch_outlined";
        autoItem.describeString = paused ? @"继续自动翻页" : @"暂停自动翻页";
        autoItem.action = ^{
            DKPBDismissPanelAndRun(^{
                engine.manualAutoScrollPaused = !paused;
                if (engine.manualAutoScrollPaused) {
                    [[DKFeedPagingArbiter shared] cancelPendingForSource:DKFeedPagingSourcePlaybackAutoNext
                                                                 awemeID:nil
                                                                  reason:DKFeedPagingStopReasonUserCancelled
                                                   resetConsecutiveSkips:NO];
                }
                UIWindow *win = weakWindow ?: gDKActivePlayerVC.viewIfLoaded.window;
                DKPBShowPrompt(win, engine.manualAutoScrollPaused ? @"已暂停自动翻页" : @"已继续自动翻页",
                               engine.manualAutoScrollPaused ? @"本次会话暂不自动切换下一条" : @"播完后将按当前场景设置自动翻页");
            });
        };
        [items addObject:autoItem];
    }
    return items;
}

%ctor {
    Class playerVC = NSClassFromString(@"AWEPlayVideoViewController");
    if (playerVC) {
        if (DKFilterMethod(playerVC, @selector(setModel:), "v", @[@"@"])) {
            %init(DKSmartPlaybackModelHooks);
        }
        if (DKFilterMethod(playerVC, @selector(viewDidAppear:), "v", @[@"B"])
            && DKFilterMethod(playerVC, @selector(viewDidDisappear:), "v", @[@"B"])) {
            %init(DKSmartPlaybackVisibilityHooks);
        }
        if (DKFilterMethod(playerVC, @selector(playerWillLoopPlaying:), "v", @[@"@"])) {
            %init(DKSmartPlaybackLoopHooks);
        }
    }
    Class mergeVC = NSClassFromString(@"AWEDPlayerViewController_Merge");
    if (mergeVC
        && DKFilterMethod(mergeVC, @selector(pause), "v", @[])
        && DKFilterMethod(mergeVC, @selector(play), "v", @[])) {
        %init(DKSmartPlaybackMergePauseHooks);
    }

    // 监听前后台、退出与音频中断：立即暂停自动化、落盘进度记忆并作废旧翻页任务。
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *note) {
        gDKAppBackgrounded = YES;
        [[DKSmartPlaybackEngine shared] flushProgressStore];
        [[DKFeedPagingArbiter shared] cancelPendingWithReason:DKFeedPagingStopReasonGuardBlocked resetConsecutiveSkips:NO];
    }];
    [nc addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *note) {
        gDKAppBackgrounded = YES;
        [[DKSmartPlaybackEngine shared] flushProgressStore];
        [[DKFeedPagingArbiter shared] cancelPendingWithReason:DKFeedPagingStopReasonGuardBlocked resetConsecutiveSkips:NO];
    }];
    [nc addObserverForName:UIApplicationWillTerminateNotification object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *note) {
        [[DKSmartPlaybackEngine shared] flushProgressStore];
    }];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *note) {
        gDKAppBackgrounded = NO;
    }];
    [nc addObserverForName:AVAudioSessionInterruptionNotification object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *note) {
        NSUInteger type = [note.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue];
        if (type == AVAudioSessionInterruptionTypeBegan) {
            gDKAudioInterrupted = YES;
            [[DKFeedPagingArbiter shared] cancelPendingWithReason:DKFeedPagingStopReasonGuardBlocked resetConsecutiveSkips:NO];
        } else if (type == AVAudioSessionInterruptionTypeEnded) {
            gDKAudioInterrupted = NO;
        }
    }];

    // 共享进度回调记录播放位置记忆。
    DKProgressTimeRegisterObserver(@"smart_playback_progress", ^(UIView *slider, double elapsed, double total) {
        DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
        if (!engine.isProgressMemoryEnabled) return;
        UIViewController *vc = slider ? DKPlayInteractionControllerForView(slider) : nil;
        id model = vc ? DKFilterObject(vc, @selector(model)) : DKFeedPagingCurrentAwemeModel();
        if (DKFilterIsLive(model) || DKPBIsPhotoModel(model)) return;
        NSString *awemeID = DKVideoQualityAwemeID(model);
        if (!awemeID.length) return;
        [engine observeProgressForAwemeID:awemeID elapsedSeconds:elapsed totalSeconds:total now:NSDate.date.timeIntervalSince1970];
    });

    DKLongPressMenuRegisterFeedProvider(@"smart_playback_controls", ^NSArray *(id aweme, id panel, NSString **signatureOut) {
        return DKPBLongPressItems(aweme, panel, signatureOut);
    });
}
