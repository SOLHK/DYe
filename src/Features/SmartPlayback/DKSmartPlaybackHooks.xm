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

// Keep ownership per leaf/work/decoder. A verified setter is a capability,
// not evidence that DYe owns the current rate on a different video.
@interface DKPBSpeedBinding : NSObject
@property (nonatomic, copy) NSString *workID;
@property (nonatomic, weak) id decoder;
@property (nonatomic, weak) id writtenTarget;
@property (nonatomic) double beforeWrite;
@property (nonatomic) double lastWrite;
@property (nonatomic) BOOL handled;
@property (nonatomic) BOOL manual;
@property (nonatomic) BOOL writing;
@end
@implementation DKPBSpeedBinding
@end

static char kDKPBSpeedBinding, kDKPBTargetOwner;
static __weak AWEPlayVideoViewController *gDKLastSpeedPlayer;
static NSString *gDKLastSpeedReason;
static double gDKLastSpeedWrite;
static __weak AWEPlayVideoViewController *gDKLastWritePlayer, *gDKSetterPlayer, *gDKDoublePlayer;
static __weak id gDKDoubleDecoder, gDKLastWriteDecoder;
static NSString *gDKLastWriteWork, *gDKDoubleWork, *gDKDoubleSource, *gDKDoublePress;
static NSTimeInterval gDKDoubleTime;
static BOOL gDKStillDouble;
static char kDKObservedSpeedWork;

static double DKPBReadRate(id object, SEL selector) {
    if (DKFilterMethod(object_getClass(object), selector, "f", @[]))
        return ((float (*)(id, SEL))objc_msgSend)(object, selector);
    if (DKFilterMethod(object_getClass(object), selector, "d", @[]))
        return ((double (*)(id, SEL))objc_msgSend)(object, selector);
    return NAN;
}

static double DKPBReadPlayerRate(AWEPlayVideoViewController *vc, id target) {
    double rate = DKPBReadRate(target, NSSelectorFromString(@"playbackRate"));
    if (!isfinite(rate) || rate <= 0.0)
        rate = DKPBReadRate(vc, NSSelectorFromString(@"getCurrentPlaybackRate"));
    if (!isfinite(rate) || rate <= 0.0)
        rate = DKPBReadRate(vc.parentViewController, NSSelectorFromString(@"playbackRate"));
    return isfinite(rate) && rate > 0.0 ? rate : NAN;
}

static BOOL DKPBWriteRate(AWEPlayVideoViewController *vc, id target, double rate, NSString **used) {
    AWEPlayVideoViewController *outer = gDKSetterPlayer;
    gDKSetterPlayer = vc;
    BOOL wrote = DKPBSetRateOnObject(target, rate, used);
    gDKSetterPlayer = outer;
    return wrote;
}

static AWEPlayVideoViewController *DKPBSpeedPlayerForWork(NSString *workID);

static void DKPBReleaseSpeed(AWEPlayVideoViewController *vc) {
    DKPBSpeedBinding *state = objc_getAssociatedObject(vc, &kDKPBSpeedBinding);
    if (!state) return;
    id target = state.writtenTarget;
    BOOL owner = target && objc_getAssociatedObject(target, &kDKPBTargetOwner) == state;
    if (owner) objc_setAssociatedObject(target, &kDKPBTargetOwner, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(vc, &kDKPBSpeedBinding, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!owner) return;
    AWEPlayVideoViewController *selected = DKPBSpeedPlayerForWork(nil);
    if (selected && selected != vc
        && state.decoder == DKFilterObject(selected, NSSelectorFromString(@"playerController"))) return;
    if (state.decoder == DKFilterObject(vc, NSSelectorFromString(@"playerController"))
        && [state.workID isEqual:DKVideoQualityAwemeID(DKFilterObject(vc, @selector(model)))]
        && isfinite(state.beforeWrite) && fabs(DKPBReadPlayerRate(vc, target) - state.lastWrite) < 0.005
        && DKPBWriteRate(vc, target, state.beforeWrite, NULL)) {
        gDKLastWritePlayer = vc;
        gDKLastWriteDecoder = state.decoder;
        gDKLastWriteWork = state.workID;
        gDKLastSpeedWrite = state.beforeWrite;
        gDKLastSpeedReason = @"释放本次 DYe 倍速";
    }
}

static BOOL DKPBWriteSelectedRate(AWEPlayVideoViewController *vc, DKPBSpeedBinding *state,
                                  double rate, NSString *reason, BOOL manual) {
    double current = DKPBReadPlayerRate(vc, state.writtenTarget);
    if (isfinite(current) && fabs(current - rate) < 0.005) return YES;
    for (id target in DKPBPlayerTargets(vc)) {
        NSString *used = nil;
        double previous = DKPBReadPlayerRate(vc, target);
        if (!manual && !isfinite(previous)) continue;
        state.writing = YES;
        BOOL written = DKPBWriteRate(vc, target, rate, &used);
        state.writing = NO;
        if (!written) continue;
        if (target != state.writtenTarget || objc_getAssociatedObject(target, &kDKPBTargetOwner) != state
            || (isfinite(previous) && fabs(previous - state.lastWrite) >= 0.005))
            state.beforeWrite = previous;
        state.lastWrite = rate;
        state.writtenTarget = target;
        objc_setAssociatedObject(target, &kDKPBTargetOwner, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
        engine.speedControlVerified = YES;
        engine.verifiedSpeedSelector = used;
        gDKLastWritePlayer = vc;
        gDKLastWriteDecoder = state.decoder;
        gDKLastWriteWork = state.workID;
        gDKLastSpeedWrite = rate;
        gDKLastSpeedReason = reason;
        return YES;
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

static UIViewController *DKPBCurrentSpeedPage(AWEPlayVideoViewController *vc, BOOL allowPresented) {
    if (!vc.viewIfLoaded.window) return nil;
    UIViewController *merge = vc.parentViewController;
    if (!DKFilterIsClass(merge, @"AWEDPlayerViewController_Merge")
        || DKFilterObject(merge, NSSelectorFromString(@"playerViewController")) != vc) return nil;
    UIViewController *family = merge.parentViewController;
    UIViewController *page = nil;
    for (UIViewController *owner = family; owner; owner = owner.parentViewController) {
        if (!allowPresented && owner.presentedViewController && !owner.presentedViewController.isBeingDismissed) return nil;
        if ([owner isKindOfClass:UINavigationController.class]
            && ![vc.viewIfLoaded isDescendantOfView:((UINavigationController *)owner).topViewController.viewIfLoaded]) return nil;
        if ([owner isKindOfClass:UITabBarController.class]
            && ![vc.viewIfLoaded isDescendantOfView:((UITabBarController *)owner).selectedViewController.viewIfLoaded]) return nil;
        if (!page && [owner respondsToSelector:NSSelectorFromString(@"currentInteractionController")]) {
            page = DKFilterObject(owner, NSSelectorFromString(@"currentInteractionController"));
            if (!page || page.parentViewController != family) return nil;
        }
    }
    if (!page) {
        for (UIViewController *sibling in family.childViewControllers) {
            if (DKFilterIsClass(sibling, @"AWEPlayInteractionViewController") && DKFilterBool(sibling, @selector(isDisplaying))) {
                page = sibling;
                break;
            }
        }
    }
    return page && page.viewIfLoaded.window == vc.viewIfLoaded.window
        && !DKFilterBool(page, @selector(isPreload)) ? page : nil;
}

static AWEPlayVideoViewController *DKPBSpeedPlayerForWork(NSString *workID) {
    UIViewController *page = DKFeedPagingLastObservedPage();
    for (UIViewController *owner = page; owner; owner = owner.parentViewController) {
        if (![owner respondsToSelector:NSSelectorFromString(@"currentInteractionController")]) continue;
        page = DKFilterObject(owner, NSSelectorFromString(@"currentInteractionController"));
        break;
    }
    for (UIViewController *sibling in page.parentViewController.childViewControllers) {
        if (!DKFilterIsClass(sibling, @"AWEDPlayerViewController_Merge")) continue;
        AWEPlayVideoViewController *vc = DKFilterObject(sibling, NSSelectorFromString(@"playerViewController"));
        UIViewController *selected = DKPBCurrentSpeedPage(vc, YES);
        NSString *selectedID = DKVideoQualityAwemeID(DKFilterObject(selected, @selector(model)));
        if (selectedID.length && (!workID || [workID isEqual:selectedID])) return vc;
    }
    AWEPlayVideoViewController *candidates[] = {gDKLastSpeedPlayer, gDKActivePlayerVC};
    for (NSUInteger i = 0; i < 2; i++) {
        UIViewController *selected = DKPBCurrentSpeedPage(candidates[i], YES);
        NSString *selectedID = DKVideoQualityAwemeID(DKFilterObject(selected, @selector(model)));
        if (selectedID.length && (!workID || [workID isEqual:selectedID])) return candidates[i];
    }
    return nil;
}

static BOOL DKPBHasActiveLongPress(UIViewController *page) {
    UIView *root = DKFilterObject(page.parentViewController, NSSelectorFromString(@"playerGestureRootView"));
    for (UIView *view = root ?: page.viewIfLoaded; view; view = view.superview) {
        for (UIGestureRecognizer *gesture in view.gestureRecognizers) {
            if ([gesture isKindOfClass:UILongPressGestureRecognizer.class]
                && (gesture.state == UIGestureRecognizerStateBegan || gesture.state == UIGestureRecognizerStateChanged)) return YES;
        }
    }
    return NO;
}

static BOOL DKPBApplySelectedSpeed(AWEPlayVideoViewController *vc, NSString *workID, NSNumber *manualRate,
                                   BOOL settingsChange, NSString *source) {
    DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
    BOOL automatic = engine.automaticallyAppliesSavedSpeed;
    if (!NSThread.isMainThread || !vc || !engine.isEnabled || (!manualRate && !automatic) || !workID.length) return NO;
    UIViewController *page = DKPBCurrentSpeedPage(vc, manualRate != nil || settingsChange);
    id model = DKFilterObject(vc, @selector(model));
    if (!page || ![workID isEqual:DKVideoQualityAwemeID(model)]
        || ![workID isEqual:DKVideoQualityAwemeID(DKFilterObject(page, @selector(model)))]
        || DKFilterIsLive(model) || DKPBIsPhotoModel(model) || DKFilterSpecialCard(model, NULL)) return NO;
    id decoder = DKFilterObject(vc, NSSelectorFromString(@"playerController"));
    if (!decoder) return NO;
    gDKLastSpeedPlayer = vc;
    DKPBSpeedBinding *state = objc_getAssociatedObject(vc, &kDKPBSpeedBinding);
    if (![state.workID isEqual:workID] || state.decoder != decoder) {
        DKPBReleaseSpeed(vc);
        state = [DKPBSpeedBinding new];
        state.workID = workID;
        state.decoder = decoder;
        state.beforeWrite = NAN;
        objc_setAssociatedObject(vc, &kDKPBSpeedBinding, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!manualRate && !settingsChange && state.handled) return YES;
    if (!manualRate && DKPBHasActiveLongPress(page)) {
        state.handled = YES;
        return NO;
    }
    double rate = manualRate ? [engine clampSpeed:manualRate.doubleValue] : [engine targetSpeedForAwemeID:workID];
    BOOL ok = DKPBWriteSelectedRate(vc, state, rate, source, manualRate != nil);
    if (ok) {
        state.handled = YES;
        state.manual = manualRate != nil;
        if (manualRate) [engine applyUserSelectedSpeed:rate forAwemeID:workID];
    }
    return ok;
}

static void DKPBApplyCurrentSpeedForVC(AWEPlayVideoViewController *vc, id model, NSString *source) {
    if (![DKSmartPlaybackEngine shared].automaticallyAppliesSavedSpeed) return;
    DKPBApplySelectedSpeed(vc, DKVideoQualityAwemeID(model), nil, NO, source);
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
    DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
    AWEPlayVideoViewController *vc = DKPBSpeedPlayerForWork(nil);
    if (engine.automaticallyAppliesSavedSpeed) {
        DKPBApplySelectedSpeed(vc, DKVideoQualityAwemeID(DKFilterObject(vc, @selector(model))), nil, YES, @"自动应用：倍速设置");
    } else {
        DKPBSpeedBinding *binding = objc_getAssociatedObject(gDKLastSpeedPlayer, &kDKPBSpeedBinding);
        if (!engine.isEnabled || !binding.manual) DKPBReleaseSpeed(gDKLastSpeedPlayer);
    }
    if (!engine.isEnabled) {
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
    if (oldID.length && ![oldID isEqualToString:newID]) {
        if (gDKDoublePlayer == self) { gDKDoublePlayer = nil; gDKStillDouble = NO; }
        DKPBReleaseSpeed(self);
    }
    objc_setAssociatedObject(self, &kDKObservedSpeedWork, newID, OBJC_ASSOCIATION_COPY_NONATOMIC);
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
        DKPBApplyCurrentSpeedForVC(self, model, @"自动应用：作品绑定");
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
    objc_setAssociatedObject(self, &kDKObservedSpeedWork, awemeID, OBJC_ASSOCIATION_COPY_NONATOMIC);
    if (gDKActivePlayerVC != self || (awemeID.length && ![awemeID isEqualToString:gDKActivePlayerAwemeID])) {
        gDKManualPaused = NO;
    }
    gDKActivePlayerVC = self;
    gDKActivePlayerAwemeID = [awemeID copy];
    if (DKFilterIsClass(self.parentViewController, @"AWEDPlayerViewController_Merge")) {
        gDKActiveMergeVC = (AWEDPlayerViewController_Merge *)self.parentViewController;
    }
    DKPBRefreshSeekCapability(self);
    DKPBApplyCurrentSpeedForVC(self, model, @"自动应用：页面显示");
    DKPBMaybeResumeProgressForVC(self, model);
}

- (void)viewDidDisappear:(BOOL)animated {
    // A sheet or the quick picker can cover the same selected work. Keep its
    // once-per-binding decision until a real page exit, new work or new decoder.
    if (!DKPBCurrentSpeedPage(self, YES)) {
        if (gDKDoublePlayer == self) { gDKDoublePlayer = nil; gDKStillDouble = NO; }
        DKPBReleaseSpeed(self);
    }
    if (self == gDKActivePlayerVC) {
        [[DKSmartPlaybackEngine shared] flushProgressStore];
        [[DKFeedPagingArbiter shared] notifyPageDisappeared];
    }
    %orig;
}
%end
%end

static void DKPBObserveHostRate(AWEPlayVideoViewController *vc, double rate, BOOL synchronous, NSTimeInterval now) {
    if (!isfinite(rate) || rate <= 0.0) return;
    DKPBSpeedBinding *state = objc_getAssociatedObject(vc, &kDKPBSpeedBinding);
    BOOL atDouble = fabs(rate - 2.0) < 0.01;
    if (!atDouble && !state && gDKDoublePlayer != vc) return;
    if (!NSThread.isMainThread) {
        NSString *work = objc_getAssociatedObject(vc, &kDKObservedSpeedWork);
        if (!work.length) return;
        __weak AWEPlayVideoViewController *weakVC = vc;
        dispatch_async(dispatch_get_main_queue(), ^{
            AWEPlayVideoViewController *live = weakVC;
            if (live && [work isEqual:DKVideoQualityAwemeID(DKFilterObject(live, @selector(model)))]
                && objc_getAssociatedObject(live, &kDKPBSpeedBinding) == state
                && fabs(DKPBReadPlayerRate(live, DKFilterObject(live, NSSelectorFromString(@"playerController"))) - rate) < 0.01)
                DKPBObserveHostRate(live, rate, NO, now);
        });
        return;
    }
    id decoder = DKFilterObject(vc, NSSelectorFromString(@"playerController"));
    if (atDouble && decoder) {
        UIViewController *page = DKPBCurrentSpeedPage(vc, YES);
        NSString *work = DKVideoQualityAwemeID(DKFilterObject(vc, @selector(model)));
        if (work.length && [work isEqual:DKVideoQualityAwemeID(DKFilterObject(page, @selector(model)))]
            && (!gDKStillDouble || vc != gDKDoublePlayer || decoder != gDKDoubleDecoder || ![gDKDoubleWork isEqual:work])) {
            gDKDoublePlayer = vc; gDKDoubleDecoder = decoder; gDKDoubleWork = work;
            gDKStillDouble = YES; gDKDoubleTime = now;
            gDKDoubleSource = synchronous && gDKSetterPlayer == vc ? @"DYe 写入调用中" : @"播放器回报（发起来源未确定）";
            gDKDoublePress = !synchronous ? @"未知（异步回报）"
                : (DKPBHasActiveLongPress(page) ? @"观察到活动长按" : @"未观察到活动长按");
        }
    } else if (vc == gDKDoublePlayer && decoder == gDKDoubleDecoder) {
        gDKStillDouble = NO;
    }
    id target = state.writtenTarget;
    if (!target || state.writing || !isfinite(rate) || rate <= 0.0 || fabs(rate - state.lastWrite) < 0.005
        || objc_getAssociatedObject(target, &kDKPBTargetOwner) != state) return;
    // An out-of-order callback from the outgoing native player must not revoke a new write.
    if (fabs(DKPBReadPlayerRate(vc, target) - rate) < 0.005) {
        objc_setAssociatedObject(target, &kDKPBTargetOwner, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        state.writtenTarget = nil;
        state.handled = YES;
    }
}

%group DKSmartPlaybackHostRateHooks
%hook AWEPlayVideoViewController
- (void)player:(id)player didChangePlaybackRate:(double)rate {
    %orig;
    DKPBObserveHostRate(self, rate, YES, NSProcessInfo.processInfo.systemUptime);
}
%end
%end

%group DKSmartPlaybackRateHooks
%hook AWEPlayVideoViewController
- (void)playStatusDidChangeForIsPlaying:(BOOL)playing loop:(BOOL)loop {
    %orig;
    if (!playing || loop || ![DKSmartPlaybackEngine shared].automaticallyAppliesSavedSpeed) return;
    if (NSThread.isMainThread) {
        DKPBApplyCurrentSpeedForVC(self, DKFilterObject(self, @selector(model)), @"自动应用：播放器起播");
    } else {
        NSString *boundWork = objc_getAssociatedObject(self, &kDKObservedSpeedWork);
        __weak AWEPlayVideoViewController *weakVC = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            AWEPlayVideoViewController *vc = weakVC;
            if (boundWork.length && DKFilterBool(vc, @selector(isPlaying)))
                DKPBApplySelectedSpeed(vc, boundWork, nil, NO, @"自动应用：播放器起播");
        });
    }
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

static void DKPBChooseRate(UIWindow *window, NSString *workID, double rate) {
    AWEPlayVideoViewController *vc = DKPBSpeedPlayerForWork(workID);
    BOOL ok = window && vc.viewIfLoaded.window == window
        && DKPBApplySelectedSpeed(vc, workID, @(rate), NO, @"快捷菜单明确选择");
    DKPBShowPrompt(window, ok ? [NSString stringWithFormat:@"已切换 %.2gx 倍速", rate] : @"本次未改变倍速",
                   ok ? @"已应用到选中的作品" : @"作品已切换或播放器尚未就绪");
}

static void DKPBPresentQuickSpeedPicker(id aweme, UIWindow *window) {
    UIViewController *presenter = DKPBTopPresenterFromWindow(window);
    if (!presenter) return;
    DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
    NSString *awemeID = DKVideoQualityAwemeID(aweme);
    AWEPlayVideoViewController *vc = DKPBSpeedPlayerForWork(awemeID);
    double current = DKPBReadPlayerRate(vc, DKFilterObject(vc, NSSelectorFromString(@"playerController")));
    NSString *readback = isfinite(current) ? [NSString stringWithFormat:@"播放器读数 %.2gx", current] : @"播放器读数暂不可用";
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"快捷倍速切换"
        message:readback
        preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSNumber *preset in [DKSmartPlaybackEngine standardSpeedPresets]) {
        double val = preset.doubleValue;
        NSString *label = (fabs(val - current) < 0.01)
            ? [NSString stringWithFormat:@"%.2gx ✓", val]
            : [NSString stringWithFormat:@"%.2gx", val];
        [sheet addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            DKPBChooseRate(window, awemeID, val);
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
            DKPBChooseRate(window, awemeID, [engine clampSpeed:v]);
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
    AWEPlayVideoViewController *activeSpeedVC = showSpeed ? DKPBSpeedPlayerForWork(awemeID) : nil;
    double curSpeed = DKPBReadPlayerRate(activeSpeedVC, DKFilterObject(activeSpeedVC, NSSelectorFromString(@"playerController")));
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
        speedItem.describeString = isfinite(curSpeed) ? [NSString stringWithFormat:@"倍速 %.2gx", curSpeed] : @"快捷倍速";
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
        if (DKFilterMethod(playerVC, NSSelectorFromString(@"player:didChangePlaybackRate:"), "v", @[@"@", @"d"])) {
            %init(DKSmartPlaybackHostRateHooks);
        }
        if (DKFilterMethod(playerVC, NSSelectorFromString(@"playStatusDidChangeForIsPlaying:loop:"), "v", @[@"B", @"B"])) {
            %init(DKSmartPlaybackRateHooks);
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

NSString *DKSmartPlaybackDiagnostics(void) {
    NSString *summary = [[DKSmartPlaybackEngine shared] diagnosticsSummary];
    if (!NSThread.isMainThread) return summary;
    AWEPlayVideoViewController *vc = DKPBSpeedPlayerForWork(nil);
    double live = DKPBReadPlayerRate(vc, DKFilterObject(vc, NSSelectorFromString(@"playerController")));
    NSString *observed = isfinite(live) ? [NSString stringWithFormat:@"%.2gx", live] : @"未取得";
    NSString *work = DKVideoQualityAwemeID(DKFilterObject(vc, @selector(model)));
    NSString *write = vc && gDKLastWritePlayer == vc && [gDKLastWriteWork isEqual:work]
        && gDKLastWriteDecoder == DKFilterObject(vc, NSSelectorFromString(@"playerController"))
        ? [NSString stringWithFormat:@"%@ %.2gx", gDKLastSpeedReason, gDKLastSpeedWrite] : @"无记录";
    BOOL same = vc && gDKDoublePlayer == vc && [gDKDoubleWork isEqual:work]
        && gDKDoubleDecoder == DKFilterObject(vc, NSSelectorFromString(@"playerController"));
    NSString *event = same ? [NSString stringWithFormat:@"%.1f 秒前 · %@ · %@", MAX(0, NSProcessInfo.processInfo.systemUptime - gDKDoubleTime), gDKDoubleSource, gDKDoublePress] : @"未采集到";
    return [summary stringByAppendingFormat:@"当前播放器速率=%@ · 当前作品最近 DYe 写入=%@\n当前作品最近 2× 回报=%@\n", observed, write, event];
}
