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
#import "DKPlaybackSession.h"
#import "DKPlaybackOverlay.h"
#import "DKDiagnosticRecorder.h"
#import "DKGlassMotion.h"
#import "DKContentFilter.h"
#import "DKAwemeMedia.h"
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
static const unsigned long long kDKPlaybackSegmentAction = 7735;
static const unsigned long long kDKPlaybackAutoPauseAction = 7716;

static __weak AWEPlayVideoViewController *gDKActivePlayerVC = nil;
static BOOL gDKAppBackgrounded = NO;
static BOOL gDKAudioInterrupted = NO;
static char kDKLastResumedAwemeKey;

#pragma mark - 真实播放器接口探测与调用（ABI 校验）

// Both the legacy factory and the TT branch of BDSimProxyPlayer can return
// ALMVideoPlayerWrapper. Its forwarded getters are invisible to method lookup.
static id DKPBController(id decoder) {
    id controller = DKFilterIsClass(decoder, @"BDSimMediaPlayer")
        ? DKFilterObject(decoder, @selector(playerController)) : decoder;
    if (DKFilterIsClass(controller, @"BDSimProxyPlayer"))
        controller = DKFilterObject(controller, @selector(player)) ?: controller;
    if (DKFilterIsClass(controller, @"ALMVideoPlayerWrapper"))
        controller = DKFilterObject(controller, @selector(player));
    return controller;
}

static id DKPBEngine(id decoder) {
    id backend = DKPBController(decoder);
    if (backend != decoder) {
        id engine = DKFilterObject(backend, @selector(engine));
        if (DKFilterIsClass(engine, @"UniAVEngine") && DKFilterMethod(object_getClass(engine), @selector(setSpeed:), "v", @[@"f"]))
            return engine;
        engine = DKFilterObject(backend, @selector(player));
        if (DKFilterMethod(object_getClass(engine), @selector(setPlaybackSpeed:), "v", @[@"d"])) return engine;
    }
    id engine = DKFilterObject(decoder, @selector(videoEngine));
    if (!engine) engine = DKFilterObject(decoder, @selector(player));
    return [engine respondsToSelector:@selector(setPlaybackSpeed:)] ? engine : nil;
}

static NSArray *DKPBPlayerTargets(AWEPlayVideoViewController *vc) {
    NSMutableArray *targets = [NSMutableArray arrayWithCapacity:4];
    if (!vc) return targets;
    [targets addObject:vc];
    id pc = DKFilterObject(vc, NSSelectorFromString(@"playerController"));
    if (pc) {
        [targets addObject:pc];
        id engine = DKPBEngine(pc);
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
        selectors = @[ @"updatePlaybackRate:", @"setPlaybackRate:", @"setPlaybackSpeed:", @"setSpeed:", @"setPlaySpeed:" ];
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
    Method m = object ? class_getInstanceMethod(object_getClass(object), selector) : NULL;
    if (!m || method_getNumberOfArguments(m) != 2) return NAN;
    char type = *method_getTypeEncoding(m);
    if (type == 'f') return ((float (*)(id, SEL))objc_msgSend)(object, selector);
    if (type == 'd') return ((double (*)(id, SEL))objc_msgSend)(object, selector);
    return NAN;
}

static double DKPBReadPlayerRate(AWEPlayVideoViewController *vc, id target) {
    double rate = DKPBReadRate(target, @selector(playbackRate));
    if (!(rate > 0)) rate = DKPBReadRate(target, @selector(playbackSpeed));
    if (!(rate > 0) && DKFilterIsClass(target, @"UniAVEngine")) rate = DKPBReadRate(target, @selector(speed));
    if (!(rate > 0)) rate = DKPBReadRate(DKPBController(DKFilterObject(vc, @selector(playerController))), @selector(playbackRate));
    if (!(rate > 0)) rate = DKPBReadRate(vc, @selector(getCurrentPlaybackRate));
    if (!(rate > 0)) rate = DKPBReadRate(vc.parentViewController, @selector(playbackRate));
    return isfinite(rate) && rate > 0 ? rate : NAN;
}

static double DKPBRealRate(DKPlaybackSession *s) {
    double real = DKPBReadRate(DKPBController(s.decoder), @selector(realPlaybackRate));
    if (!(real > 0)) real = DKPBReadRate(s.engineTarget, @selector(realPlaybackSpeed));
    return real;
}

double DKPBCurrentRate(DKPlaybackSession *s) {
    if (!s) return NAN;
    if (s.confirmed > 0) return s.confirmed;
    double real = DKPBRealRate(s);
    if (!(real > 0)) real = s.reported;
    return real > 0 ? real : DKPBReadPlayerRate(s.leaf, s.decoder);
}

double DKPBPosition(DKPlaybackSession *s) {
    double t = DKPBReadRate(s.decoder, @selector(currentPlaybackTime));
    if (!isfinite(t)) t = DKPBReadRate(DKPBController(s.decoder), @selector(currPlaybackTime));
    if (!isfinite(t)) t = DKPBReadRate(s.leaf, @selector(currentPlaybackTime));
    return t >= 0 && isfinite(t) ? t : NAN;
}

static BOOL DKPBWriteRate(AWEPlayVideoViewController *vc, id target, double rate, NSString **used) {
    AWEPlayVideoViewController *outer = gDKSetterPlayer;
    gDKSetterPlayer = vc;
    BOOL wrote = DKPBSetRateOnObject(target, rate, used);
    gDKSetterPlayer = outer;
    return wrote;
}

AWEPlayVideoViewController *DKPBSelectedLeaf(NSString *workID);

static void DKPBReleaseSpeed(AWEPlayVideoViewController *vc) {
    DKPlaybackSession *state = objc_getAssociatedObject(vc, &kDKPBSpeedBinding);
    if (!state) return;
    [state.timer invalidate];
    state.timer = nil;
    [state prepareSpeedRange:0];
    state.generation++;
    [state.marks removeFromSuperview];
    [state.cancel removeFromSuperview];
    id target = state.writtenTarget;
    BOOL owner = target && objc_getAssociatedObject(target, &kDKPBTargetOwner) == state;
    if (owner) objc_setAssociatedObject(target, &kDKPBTargetOwner, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(vc, &kDKPBSpeedBinding, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKPBUpdateSpeedView(state.speedView);
    if (gDKLastSpeedPlayer == vc) {
        gDKLastSpeedPlayer = nil;
        [DKSmartPlaybackEngine shared].speedControlVerified = NO;
    }
    if (!owner) return;
    AWEPlayVideoViewController *selected = DKPBSelectedLeaf(nil);
    if (selected && selected != vc
        && state.decoder == DKFilterObject(selected, NSSelectorFromString(@"playerController"))) return;
    if (state.decoder == DKFilterObject(vc, NSSelectorFromString(@"playerController"))
        && (!state.engineTried || target == DKPBEngine(state.decoder))
        && [state.workID isEqual:DKVideoQualityAwemeID(DKFilterObject(vc, @selector(model)))]
        && isfinite(state.beforeWrite)
        && (fabs(DKPBReadPlayerRate(vc, target) - state.lastWrite) < 0.005
            || (state.failure && DKRateMatches(DKPBReadPlayerRate(vc, target), state.measured)))
        && DKPBWriteRate(vc, target, state.beforeWrite, NULL)) {
        gDKLastWritePlayer = vc;
        gDKLastWriteDecoder = state.decoder;
        gDKLastWriteWork = state.workID;
        gDKLastSpeedWrite = state.beforeWrite;
        gDKLastSpeedReason = @"释放本次 DYe 倍速";
    }
}

static void DKPBResetMeter(DKPlaybackSession *s, double rate) {
    if (!s.engineTried || rate != s.requested) s.engineInput = 0;
    s.requested = rate;
    s.reported = s.measured = s.accepted = NAN;
    s.confirmed = 0;
    s.sampling = YES;
    s.meterStart = CACurrentMediaTime();
    s.failure = nil;
    s->samples.count = 0;
    [DKSmartPlaybackEngine shared].speedControlVerified = NO;
}

static BOOL DKPBWriteSelectedRate(AWEPlayVideoViewController *vc, DKPlaybackSession *state,
                                  double rate, NSString *reason, BOOL manual) {
    double previous = DKPBReadPlayerRate(vc, state.decoder);
    if (!isfinite(previous) && !manual && !(state.beforePress > 0)) {
        state.requested = rate;
        state.failure = @"无有效原速读数，未接管播放器";
        [state report:@"rate_no_readback"];
        return NO;
    }
    DKPBResetMeter(state, rate);
    state.engineTarget = DKPBEngine(state.decoder);
    if (!state.engineTarget) state.engineTried = NO;
    double input = state.engineTried && state.engineInput > 0 ? state.engineInput : rate;
    BOOL extended = [state prepareSpeedRange:input];
    // Keep the selected rate intact when the running kernel needs correction.
    id kernel = input != rate ? DKFilterObject(state.engineTarget, @selector(player)) : nil;
    BOOL direct = DKFilterIsClass(kernel, @"TTVideoEngineOwnPlayer") &&
        DKFilterMethod(object_getClass(kernel), @selector(setPlayerPlaybackSpeed:), "v", @[@"d"]);
    if (input > 10 && !(extended && direct)) {
        input = state.engineInput = rate;
        direct = NO;
    }
    NSArray *targets = state.engineTried && state.engineTarget ? @[state.engineTarget] :
        (state.decoderTried && state.decoder ? @[state.decoder] : DKPBPlayerTargets(vc));
    for (id target in targets) {
        NSString *used = nil;
        state.writing = YES;
        BOOL written;
        if (direct) {
            ((void (*)(id, SEL, double))objc_msgSend)(kernel, @selector(setPlayerPlaybackSpeed:), input);
            used = @"TTVideoEngineOwnPlayer.setPlayerPlaybackSpeed:(double)";
            written = YES;
        } else {
            written = DKPBWriteRate(vc, target, input, &used);
        }
        state.writing = NO;
        if (!written) continue;
        if (!state.writtenTarget && !isfinite(state.beforeWrite))
            state.beforeWrite = state.pressing ? state.beforePress : previous;
        if (state.writtenTarget != target && objc_getAssociatedObject(state.writtenTarget, &kDKPBTargetOwner) == state)
            objc_setAssociatedObject(state.writtenTarget, &kDKPBTargetOwner, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        state.lastWrite = direct ? rate : input;
        state.writtenTarget = target;
        state.matched = used;
        state.accepted = DKPBReadPlayerRate(vc, target);
        objc_setAssociatedObject(target, &kDKPBTargetOwner, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [DKSmartPlaybackEngine shared].verifiedSpeedSelector = used;
        gDKLastWritePlayer = vc;
        gDKLastWriteDecoder = state.decoder;
        gDKLastWriteWork = state.workID;
        gDKLastSpeedWrite = input;
        gDKLastSpeedReason = reason;
        [state report:@"rate_request"];
        DKPBWake(state);
        return YES;
    }
    state.failure = @"播放器不提供适配的速率接口";
    [state prepareSpeedRange:0];
    if (vc.viewIfLoaded.window) DKPBShowPrompt(vc, @"倍速未生效", state.failure);
    state.sampling = NO;
    [state report:@"rate_unavailable"];
    return NO;
}

static BOOL DKPBProbeSeekOnTargets(AWEPlayVideoViewController *vc, id *targetOut, SEL *selOut, BOOL *hasCompletionOut, BOOL *isFloatOut) {
    // Use the host's playback controller when available so its HUD and media
    // timeline receive the same seek. Avoid resolving engines on preload.
    if (DKFilterMethod(object_getClass(vc), @selector(setPlayerSeekTime:completion:), "v", @[@"d", @"@?"])) {
        *targetOut = vc;
        *selOut = @selector(setPlayerSeekTime:completion:);
        *hasCompletionOut = YES;
        *isFloatOut = NO;
        return YES;
    }
    for (id target in DKPBPlayerTargets(vc)) {
        Class cls = object_getClass(target);
        SEL seekComp = @selector(seekToTime:completion:);
        if (DKFilterMethod(cls, seekComp, "v", @[@"d", @"@?"])) {
            if (targetOut) *targetOut = target;
            if (selOut) *selOut = seekComp;
            if (hasCompletionOut) *hasCompletionOut = YES;
            if (isFloatOut) *isFloatOut = NO;
            return YES;
        }
        if (DKFilterMethod(cls, seekComp, "v", @[@"f", @"@?"])) {
            if (targetOut) *targetOut = target;
            if (selOut) *selOut = seekComp;
            if (hasCompletionOut) *hasCompletionOut = YES;
            if (isFloatOut) *isFloatOut = YES;
            return YES;
        }
        for (NSString *name in @[@"seekToTime:"]) {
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
    if (!vc) return;
    engine.seekCapabilityVerified = NO;
    id target = nil;
    SEL sel = NULL;
    BOOL hasComp = NO, isFloat = NO;
    if (DKPBProbeSeekOnTargets(vc, &target, &sel, &hasComp, &isFloat)) {
        engine.seekCapabilityVerified = YES;
        engine.verifiedSeekSelector = [NSString stringWithFormat:@"%@.%@", NSStringFromClass(object_getClass(target)), NSStringFromSelector(sel)];
    }
}

static BOOL DKPBPerformSeek(AWEPlayVideoViewController *vc, double seconds, void (^completion)(BOOL)) {
    if (!vc || !isfinite(seconds) || seconds < 0.0) return NO;
    id target = nil;
    SEL sel = NULL;
    BOOL hasComp = NO, isFloat = NO;
    if (!DKPBProbeSeekOnTargets(vc, &target, &sel, &hasComp, &isFloat)) return NO;
    DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
    engine.seekCapabilityVerified = YES;
    engine.verifiedSeekSelector = [NSString stringWithFormat:@"%@.%@", NSStringFromClass(object_getClass(target)), NSStringFromSelector(sel)];
    @try {
        if (hasComp) {
            void (^noop)(BOOL) = completion ?: ^(__unused BOOL finished) {};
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

static DKSmartPlaybackGuardReason DKPBCurrentGuards(UIViewController *interactionVC, UIViewController *player) {
    DKSmartPlaybackGuardReason guards = DKSmartPlaybackGuardNone;
    if (DKFilterBool(player, @selector(isPausedByUserClick)) || DKFilterBool(player, @selector(pauseBySingleClick))) {
        guards |= DKSmartPlaybackGuardManualPause;
    }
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

AWEPlayVideoViewController *DKPBSelectedLeaf(NSString *workID) {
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

static UIView *DKPBFindSlider(UIView *root, NSInteger depth) {
    if (DKFilterIsClass(root, @"AWEFeedProgressSlider")) return root;
    if (!depth) return nil;
    for (UIView *child in root.subviews) {
        UIView *slider = DKPBFindSlider(child, depth - 1);
        if (slider) return slider;
    }
    return nil;
}

static void DKPBLoadSegment(DKPlaybackSession *s) {
    if (s.loaded || !(s.duration > 0)) return;
    s.loaded = YES;
    NSArray *saved = [[DKSmartPlaybackEngine shared] segmentForWork:s.workID];
    if (saved && DKSegmentValid([saved[0] doubleValue], [saved[1] doubleValue], s.duration)) {
        s->segment.a = [saved[0] doubleValue];
        s->segment.b = [saved[1] doubleValue];
        [s refreshMarks];
    }
}

DKPlaybackSession *DKPBCurrentSession(NSString *workID, BOOL create) {
    if (!NSThread.isMainThread) return nil;
    AWEPlayVideoViewController *vc = DKPBSelectedLeaf(workID);
    if (!vc) return nil;
    DKPlaybackSession *s = objc_getAssociatedObject(vc, &kDKPBSpeedBinding);
    id model = DKFilterObject(vc, @selector(model));
    NSString *key = DKVideoQualityAwemeID(model);
    id decoder = DKFilterObject(vc, @selector(playerController));
    if (s && (s.decoder != decoder || ![s.workID isEqual:key])) {
        DKPBReleaseSpeed(vc);
        s = nil;
    }
    if (!key.length || (workID && ![workID isEqual:key]) || !decoder) return nil;
    // Live/photo metadata may arrive after setModel: on the very same object.
    if (DKFilterIsLive(model) || DKAwemeIsPhotoPost(model) || DKFilterSpecialCard(model, NULL) || DKFilterIsArticle(model)) {
        if (s) DKPBReleaseSpeed(vc);
        return nil;
    }
    if (!create || s) return s;
    if (gDKLastSpeedPlayer != vc) DKPBReleaseSpeed(gDKLastSpeedPlayer);
    gDKLastSpeedPlayer = vc;
    s = [DKPlaybackSession new];
    s.leaf = vc;
    s.workID = key;
    s.decoder = decoder;
    s.engineTarget = DKPBEngine(decoder);
    objc_setAssociatedObject(vc, &kDKPBSpeedBinding, s, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if ([DKSmartPlaybackEngine shared].allowsSegments) {
        DKPBRefreshSeekCapability(vc);
        s.duration = DKPBReadRate(vc, @selector(getPlayerVideoDuration));
        DKPBLoadSegment(s);
    }
    return s;
}

BOOL DKPBBlocksPaging(NSString *workID) {
    if (!workID.length) return NO;
    DKPlaybackSession *s = objc_getAssociatedObject(gDKLastSpeedPlayer, &kDKPBSpeedBinding);
    if (s.active && [workID isEqual:s.workID] && s.leaf && s.leaf == DKPBSelectedLeaf(workID)
        && s.decoder == DKFilterObject(s.leaf, @selector(playerController))) return YES;
    return [DKSmartPlaybackEngine shared].keepsPausedOnReturn && DKPBHeld(DKPBSelectedLeaf(workID));
}

static void DKPBStopSegment(DKPlaybackSession *s, NSString *reason) {
    s.active = NO;
    s->segment.starting = s->segment.pending = NO;
    s.generation++;
    s.failure = reason;
    [s refreshMarks];
    [s report:@"segment_stopped"];
    DKPBShowPrompt(s.leaf, @"已停止片段循环", reason);
}

static void DKPBAdvanceSegment(DKPlaybackSession *s, double position, double now) {
    if (!s.active || DKPBHeld(s.leaf) || gDKAudioInterrupted || gDKAppBackgrounded) return;
    double rate = DKPBCurrentRate(s);
    if (!DKSegmentValid(s->segment.a, s->segment.b, s.duration) || !(rate > 0) || !isfinite(position)) {
        DKPBStopSegment(s, @"无法核对媒体时间或倍率");
        return;
    }
    BOOL starting = s->segment.starting;
    DKSegmentStep step = DKSegmentAdvance(&s->segment, now, position, rate, YES);
    if (step == DKSegmentTooShort || step == DKSegmentFailed) {
        DKPBStopSegment(s, step == DKSegmentTooShort ? @"当前倍速下区间太短，请延长区间或降低倍速" : @"播放器未回到起点");
    } else if (step == DKSegmentJump) {
        s->samples.count = 0;
        s.returnRate = s.engineTried && s.requested > 0 ? s.requested : rate;
        NSUInteger token = ++s.generation;
        __weak DKPlaybackSession *weak = s;
        BOOL started = DKPBPerformSeek(s.leaf, s->segment.a, ^(__unused BOOL finished) {
            dispatch_async(dispatch_get_main_queue(), ^{
                DKPlaybackSession *live = weak;
                if (!live.active || live.generation != token || live != DKPBCurrentSession(live.workID, NO)) return;
                // Completion can precede the first frame at A. The media clock
                // confirms landing or times out, including when no callback fires.
                DKPBWake(live);
            });
        });
        if (!started) DKPBStopSegment(s, @"当前播放器不支持可靠跳转");
        else if (starting) [s report:@"segment_start"];
    } else if (step == DKSegmentLanded) {
        AWEDPlayerViewController_Merge *merge = (AWEDPlayerViewController_Merge *)s.leaf.parentViewController;
        if (starting) [s report:@"segment_landed"];
        if (!DKFilterBool(s.leaf, @selector(isPlaying)) && !merge.isPlaying) {
            // An explicit start from a paused long-press menu must start playback.
            // The regular loop never overrides a manual pause (checked by the clock).
            if (starting && DKFilterMethod(object_getClass(merge), @selector(playWithAnimation), "v", @[]))
                ((void (*)(id, SEL))objc_msgSend)(merge, @selector(playWithAnimation));
            else [merge play];
        }
        double actual = DKPBReadPlayerRate(s.leaf, s.decoder);
        if (actual > 0 && fabs(actual - s.returnRate) >= 0.005 && !(s.engineTried && DKRateMatches(actual, s.lastWrite)))
            DKPBWriteSelectedRate(s.leaf, s, s.returnRate, @"回跳恢复", YES);
    }
}

void DKPBStartSegment(DKPlaybackSession *s) {
    if (!s || s != DKPBCurrentSession(s.workID, NO) || ![DKSmartPlaybackEngine shared].allowsSegments ||
        gDKAudioInterrupted || gDKAppBackgrounded || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    DKPBUserPlay(s.leaf);
    s->segment = (DKSegmentClock){.a = s->segment.a, .b = s->segment.b, .starting = true};
    s.active = YES;
    [[DKFeedPagingArbiter shared] cancelPendingWithReason:DKFeedPagingStopReasonUserCancelled resetConsecutiveSkips:NO];
    [s refreshMarks];
    DKPBAdvanceSegment(s, DKPBPosition(s), CACurrentMediaTime());
    DKPBWake(s);
}

static void DKPBMeasure(DKPlaybackSession *s, double media, double wall) {
    if (!s.sampling || s->segment.pending) return;
    BOOL adjusted = s.engineTried && s.engineInput > 0 && s.engineInput != s.requested;
    // The player can stop scaling while a lock is active. Drop the correction
    // as soon as the kernel reports the raw input as its real output.
    if (adjusted && DKRateMatches(DKPBRealRate(s), s.engineInput)) {
        s.engineInput = s.requested;
        DKPBWriteSelectedRate(s.leaf, s, s.requested, @"恢复设定倍率", YES);
        return;
    }
    double measured = DKRateSample(&s->samples, wall, media, YES);
    if (!isfinite(measured)) {
        if (wall - s.meterStart > 8.0) {
            s.sampling = NO;
            if (!s.confirmed) {
                s.failure = @"当前时间轴不连续，无法确认实际倍速";
                [s report:@"rate_unconfirmed"];
                DKPBShowPrompt(s.leaf, @"倍率未验证", s.failure);
                DKPBUpdateSpeedView(s.speedView);
            }
        }
        return;
    }
    double elapsed = wall - s->samples.wall;
    BOOL ok = DKRateMatches(measured, s.requested);
    double reported = DKPBRealRate(s);
    if (!(reported > 0) || (!DKRateMatches(measured, reported) && DKRateMatches(measured, s.reported)))
        reported = s.reported;
    if (DKRateNeedsMoreTime(measured, s.requested, reported, elapsed)) return;
    s.measured = measured;
    if (reported > 0) s.reported = reported;
    if (!ok) {
        // On 41.7 the leaf and BDSimMediaPlayer write the same proxy. Go to
        // the active engine directly and measure a fresh window after changing it.
        s.engineTarget = DKPBEngine(s.decoder);
        if (!s.engineTried && s.engineTarget && s.engineTarget != s.writtenTarget) {
            s.engineTried = YES;
            s.engineInput = DKRateEngineInput(s.requested, s.accepted, reported, measured);
            [s report:@"rate_try_engine"];
            if (DKPBWriteSelectedRate(s.leaf, s, s.requested, @"底层播放引擎", YES)) return;
        } else if (adjusted) {
            // Keep the adjustment only if the new window actually reaches the target.
            s.engineInput = s.requested;
            if (DKPBWriteSelectedRate(s.leaf, s, s.requested, @"撤销倍率补偿", YES)) return;
        } else if (!s.decoderTried && !s.engineTried && s.writtenTarget == s.leaf && [s.decoder respondsToSelector:@selector(setPlaybackRate:)]) {
            s.decoderTried = YES;
            [s report:@"rate_try_decoder"];
            if (DKPBWriteSelectedRate(s.leaf, s, s.requested, @"播放器速率", YES)) return;
        }
        s.sampling = NO;
        s.measured = measured;
        s.confirmed = round(measured * 100) / 100;
        s.failure = [NSString stringWithFormat:@"目标 %@x，实测 %.2fx", DKPBRateText(s.requested), measured];
        [DKSmartPlaybackEngine shared].speedControlVerified = NO;
        [s report:@"rate_mismatch"];
        DKPBShowPrompt(s.leaf, @"倍率受限", s.failure);
        DKPBUpdateSpeedView(s.speedView);
        DKPBRefreshBadges(s);
        return;
    }
    if (!s.confirmed) {
        s.confirmed = s.requested;
        s.corrections = 0;
        [DKSmartPlaybackEngine shared].speedControlVerified = YES;
        [s report:@"rate_verified"];
        DKPBUpdateSpeedView(s.speedView);
        DKPBRefreshBadges(s);
        if (s.manual && !s.pressing && !s.locked && !s.active)
            DKPBShowPrompt(s.leaf, @"时间轴已核验", [NSString stringWithFormat:@"实测 %.2fx", measured]);
    }
    if (adjusted || s.pressing || s.locked) {
        s->samples.count = 0;
        s.meterStart = wall;
    } else if (elapsed >= (fabs(s.requested - 3) < 0.005 ? 5 : 2)) {
        s.sampling = NO;
        [s report:@"rate_window"];
    }
}

static void DKPBStopClock(DKPlaybackSession *s) {
    if (!s) return;
    [s.timer invalidate];
    s.timer = nil;
    s->samples.count = 0;
    s->segment.previousWall = 0;
}

static void DKPBSuspendClock(void) {
    DKPlaybackSession *s = objc_getAssociatedObject(gDKLastSpeedPlayer, &kDKPBSpeedBinding);
    DKPBStopClock(s);
}

void DKPBWake(DKPlaybackSession *s) {
    if (!s) return;
    if ((!s.active && !s.sampling) || gDKAppBackgrounded || gDKAudioInterrupted || DKPBHeld(s.leaf)) {
        DKPBStopClock(s);
        return;
    }
    if (s.timer && (s.timer.timeInterval < 0.05) == (bool)s.active) return;
    [s.timer invalidate];
    if (s.sampling) s.meterStart = CACurrentMediaTime();
    __weak DKPlaybackSession *weak = s;
    // Sample the media clock. Only active segments need sub-100ms resolution.
    double interval = s.active ? 1.0 / 30.0 : 0.15;
    NSTimer *timer = [NSTimer timerWithTimeInterval:interval repeats:YES block:^(NSTimer *timer) {
        DKPlaybackSession *live = weak;
        AWEPlayVideoViewController *vc = live.leaf;
        if (!live || !vc) { [timer invalidate]; return; }
        UIViewController *page = DKPBCurrentSpeedPage(vc, YES);
        if (!page || live.decoder != DKFilterObject(vc, @selector(playerController))
            || ![live.workID isEqual:DKVideoQualityAwemeID(DKFilterObject(page, @selector(model)))]
            || live != objc_getAssociatedObject(vc, &kDKPBSpeedBinding)) {
            DKPBStopClock(live);
            if (live == objc_getAssociatedObject(vc, &kDKPBSpeedBinding)) DKPBReleaseSpeed(vc);
            return;
        }
        id model = DKFilterObject(vc, @selector(model));
        if (DKFilterIsLive(model) || DKAwemeIsPhotoPost(model) || DKFilterSpecialCard(model, NULL) || DKFilterIsArticle(model)) {
            DKPBReleaseSpeed(vc);
            return;
        }
        if (DKPBHeld(vc) || gDKAppBackgrounded || gDKAudioInterrupted ||
            (!live->segment.pending && !DKFilterBool(vc, @selector(isPlaying)) && !DKFilterBool(vc.parentViewController, @selector(isPlaying)))) {
            DKPBStopClock(live);
            return;
        }
        BOOL sliding = DKFilterBool(page, @selector(isSlidingPorgressSlider));
        if (sliding && !live.dragging) {
            live.generation++;
            live->segment.starting = live->segment.pending = NO;
        }
        live.dragging = sliding;
        BOOL paused = !live->segment.starting && (DKFilterBool(vc.parentViewController, @selector(isPausedByUserClick))
            || DKFilterBool(vc, @selector(isPausedVideoByHand)));
        if (sliding || paused || DKFilterBool(live.decoder, @selector(isBuffering)) ||
            DKFilterBool(live.decoder, @selector(isSeeking)) || DKFilterBool(live.engineTarget, @selector(isSeeking))) {
            live->samples.count = 0;
            live->segment.previousWall = 0;
            live.meterStart = CACurrentMediaTime();
            if (live->segment.pending && !paused && CACurrentMediaTime() - live->segment.issuedAt > 2.5)
                DKPBStopSegment(live, @"播放器未完成跳转");
            return;
        }
        double t = DKPBPosition(live), now = CACurrentMediaTime();
        if (live.active) DKPBAdvanceSegment(live, t, now);
        DKPBMeasure(live, t, now);
        if (!live.active && !live.sampling) DKPBStopClock(live);
    }];
    s.timer = timer;
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
}

static void DKPBPageChanged(AWEPlayVideoViewController *vc) {
    if (!vc || !NSThread.isMainThread) return;
    UIViewController *page = DKPBCurrentSpeedPage(vc, YES);
    if (!page) return;
    if (gDKLastSpeedPlayer && gDKLastSpeedPlayer != vc) DKPBReleaseSpeed(gDKLastSpeedPlayer);
    DKPBCheckForegroundOptions();
    DKGlassMotionPage(vc, page, DKFilterBool(vc, @selector(isPlaying)));
    if (!gDKLastSpeedPlayer && ![DKSmartPlaybackEngine shared].allowsSegments) return;
    DKPlaybackSession *s = DKPBCurrentSession(nil, [DKSmartPlaybackEngine shared].allowsSegments);
    if (s.leaf == vc) DKPBWake(s);
}

static void DKPBStatusChanged(AWEPlayVideoViewController *vc, BOOL playing) {
    if (!NSThread.isMainThread) {
        __weak AWEPlayVideoViewController *weak = vc;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (weak) DKPBStatusChanged(weak, DKFilterBool(weak, @selector(isPlaying)));
        });
        return;
    }
    if (playing && DKPBHeld(vc)) { DKPBEnforceReturn(vc); return; }
    if (playing) { DKPBPageChanged(vc); DKGlassMotionPlaying(vc, YES); }
    else {
        DKPlaybackSession *s = objc_getAssociatedObject(vc, &kDKPBSpeedBinding);
        if (s && !s->segment.pending) DKPBStopClock(s);
        DKGlassMotionPlaying(vc, NO);
    }
}

void DKPBResetSegments(void) {
    DKPlaybackSession *s = objc_getAssociatedObject(gDKLastSpeedPlayer, &kDKPBSpeedBinding);
    if (!s) return;
    s.active = NO;
    s.generation++;
    s.loaded = NO;
    s->segment = (DKSegmentClock){.a = NAN, .b = NAN};
    [s refreshMarks];
    DKPBWake(s);
}

void DKPBRefreshOptions(void) {
    DKPBCheckForegroundOptions();
    DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
    if (!engine.allowsSegments) DKPBResetSegments();
    DKPlaybackSession *s = objc_getAssociatedObject(gDKLastSpeedPlayer, &kDKPBSpeedBinding);
    if (s && (s.pressing || s.locked) && ![engine pressSpeedForAwemeID:s.workID manualRate:s.manualRate])
        DKPBPressEnded(s.pressOwner, NO);
}

static BOOL DKPBMatchesOwner(DKPlaybackSession *s, id owner) {
    if (!s || !owner) return NO;
    if (s.pressOwner == owner) return YES;
    id model = DKFilterObject(owner, @selector(model));
    return model && [s.workID isEqual:DKVideoQualityAwemeID(model)];
}

void DKPBPressBegan(id owner) {
    if (!NSThread.isMainThread || ![DKSmartPlaybackEngine shared].isEnabled) return;
    NSString *key = DKVideoQualityAwemeID(DKFilterObject(owner, @selector(model)));
    DKPlaybackSession *s = DKPBCurrentSession(key, YES);
    if (!s || s.pressing || DKPBHeld(s.leaf)) return;
    double target = [[DKSmartPlaybackEngine shared] pressSpeedForAwemeID:s.workID manualRate:s.manualRate];
    double before = DKPBCurrentRate(s);
    if (!(target > 0) || !(before > 0)) return;
    if (!s.locked) s.beforePress = before;
    s.pressOwner = owner;
    s.pressing = YES;
    s.corrections = 0;
    s.engineTried = s.decoderTried = NO;
    if (!s.writtenTarget) s.beforeWrite = s.beforePress;
    DKPBResetMeter(s, target);
    // Native start can write the rate before handleLongPressFastSpeedStart: returns.
    s.engineTarget = DKPBEngine(s.decoder);
    [s prepareSpeedRange:target];
    [s report:@"press_begin"];
}

double DKPBPressValue(id owner, double native) {
    if (!NSThread.isMainThread) return native;
    DKPlaybackSession *s = objc_getAssociatedObject(gDKLastSpeedPlayer, &kDKPBSpeedBinding);
    if (!s.pressing || s.writing || !DKPBMatchesOwner(s, owner)) return native;
    return s.requested;
}

void DKPBPressApplied(id owner) {
    DKPlaybackSession *s = DKPBCurrentSession(nil, NO);
    if (!s.pressing || s.pressOwner != owner) return;
    if (!DKPBWriteSelectedRate(s.leaf, s, s.requested, @"原生长按", YES)) {
        DKPBShowPrompt(s.leaf, @"长按倍率无法应用", s.failure);
        DKPBPressEnded(owner, NO);
    }
}

void DKPBPressEnded(id owner, BOOL locked) {
    DKPlaybackSession *s = DKPBCurrentSession(nil, NO);
    if (!(s.pressing || s.locked) || (owner != s.pressOwner && !DKPBMatchesOwner(s, owner))) return;
    s.pressing = NO;
    s.locked = locked;
    [s report:locked ? @"press_lock" : @"press_release"];
    if (locked) {
        if (!DKRateMatches(DKPBReadPlayerRate(s.leaf, s.decoder), s.requested) && !s.failure)
            DKPBWriteSelectedRate(s.leaf, s, s.requested, @"下滑锁定", YES);
        DKPBUpdateSpeedView(s.speedView);
        DKPBRefreshBadges(s);
        return;
    }
    s.pressOwner = nil;
    s.engineTried = s.decoderTried = NO;
    s.corrections = 0;
    double restore = s.beforePress;
    s.beforePress = NAN;
    DKPBUpdateSpeedView(s.speedView);
    if (DKPBHeld(s.leaf)) {
        [s prepareSpeedRange:0];
        s.sampling = NO;
        s.confirmed = s.requested = s.engineInput = 0;
    } else if (restore > 0)
        DKPBWriteSelectedRate(s.leaf, s, restore, @"松手或解锁恢复", YES);
}

void DKPBLockChanged(id owner, BOOL locked) {
    DKPlaybackSession *s = DKPBCurrentSession(nil, NO);
    if (!s.pressOwner || !DKPBMatchesOwner(s, owner)) return;
    if (!locked && s.locked && !s.pressing) DKPBPressEnded(s.pressOwner, NO);
    else s.locked = locked;
}

static void DKPBObserveRate(DKPlaybackSession *s, double rate) {
    s.reported = rate;
    if (s.writing || s->segment.pending || !s.requested || DKRateMatches(rate, s.requested) ||
        (s.engineTried && DKRateMatches(rate, s.lastWrite))) return;
    if ((s.pressing || s.locked) && !s.failure && s.corrections < 2) {
        // A native lock can write 2x again after the controller's end handler returns.
        double request = s.requested;
        __weak DKPlaybackSession *weak = s;
        dispatch_async(dispatch_get_main_queue(), ^{
            DKPlaybackSession *live = weak;
            if (!(live.pressing || live.locked) || live.requested != request || live.corrections >= 2 ||
                live != DKPBCurrentSession(live.workID, NO) || DKPBHeld(live.leaf) || live.failure) return;
            // A native 2x overwrite may send only the scaled 1.7x callback.
            // Compare the current selection with the request, not with that callback.
            double selected = DKPBReadPlayerRate(live.leaf, live.decoder);
            if (selected > 0 && !DKRateMatches(selected, request) &&
                !(live.engineTried && DKRateMatches(selected, live.lastWrite))) {
                live.corrections++;
                live.engineTried = live.decoderTried = NO;
                DKPBWriteSelectedRate(live.leaf, live, request, @"原生手势回写", YES);
            }
        });
    } else if (s.confirmed > 0 && !s.failure) {
        s.confirmed = 0;
        s.sampling = YES;
        s->samples.count = 0;
        DKPBWake(s);
    }
}


void DKPBUserSelectedNativeRate(double rate) {
    DKPlaybackSession *s = DKPBCurrentSession(nil, NO);
    if (!s || ![DKSmartPlaybackEngine shared].isEnabled || s.pressing || !(rate > 0) || rate > 10) return;
    if (s.writtenTarget && objc_getAssociatedObject(s.writtenTarget, &kDKPBTargetOwner) == s)
        objc_setAssociatedObject(s.writtenTarget, &kDKPBTargetOwner, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    s.writtenTarget = s.pressOwner = nil;
    [s prepareSpeedRange:0];
    s.locked = NO;
    s.beforeWrite = NAN;
    s.manual = YES;
    s.manualRate = rate;
    s.engineTried = s.decoderTried = NO;
    s.matched = @"抖音长按菜单";
    DKPBResetMeter(s, rate);
    s.accepted = DKPBReadPlayerRate(s.leaf, s.decoder);
    DKPBWake(s);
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
        || DKFilterIsLive(model) || DKAwemeIsPhotoPost(model) || DKFilterSpecialCard(model, NULL)) return NO;
    DKPlaybackSession *state = DKPBCurrentSession(workID, YES);
    if (state.leaf != vc || DKPBHeld(vc)) return NO;
    if (state.writing || state.pressing || state.locked) return NO;
    if (!manualRate && !settingsChange && state.handled) return YES;
    state.engineTried = state.decoderTried = NO;
    state.corrections = 0;
    double rate = manualRate ? [engine clampSpeed:manualRate.doubleValue] : [engine targetSpeedForAwemeID:workID];
    BOOL ok = DKPBWriteSelectedRate(vc, state, rate, source, manualRate != nil);
    if (ok) {
        state.handled = YES;
        state.manual = manualRate != nil;
        if (manualRate) state.manualRate = [engine applyUserSelectedSpeed:rate forAwemeID:workID];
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
    if (!engine.isProgressMemoryEnabled || DKPBHeld(vc)) return;
    if (DKFilterIsLive(model) || DKAwemeIsPhotoPost(model) || DKFilterSpecialCard(model, NULL)) return;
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
        if (!strongVC || !strongVC.viewIfLoaded.window || !engine.isProgressMemoryEnabled
            || gDKAppBackgrounded || gDKAudioInterrupted || DKPBHeld(strongVC)) return;
        id liveModel = DKFilterObject(strongVC, @selector(model));
        if (![DKVideoQualityAwemeID(liveModel) isEqualToString:capturedID]) return;
        if (DKPBBlocksPaging(capturedID) || DKPBSelectedLeaf(capturedID) != strongVC) return;
        DKPBPerformSeek(strongVC, resumePos, nil);
    });
}

void DKSmartPlaybackRefreshCurrentPlayer(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKSmartPlaybackRefreshCurrentPlayer(); });
        return;
    }
    DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
    DKPBRefreshOptions();
    AWEPlayVideoViewController *vc = DKPBSelectedLeaf(nil);
    if (engine.automaticallyAppliesSavedSpeed) {
        DKPBApplySelectedSpeed(vc, DKVideoQualityAwemeID(DKFilterObject(vc, @selector(model))), nil, YES, @"自动应用：倍速设置");
    } else {
        DKPlaybackSession *binding = objc_getAssociatedObject(gDKLastSpeedPlayer, &kDKPBSpeedBinding);
        if (!engine.isEnabled || (!binding.manual && !binding.active && !binding.pressing && !binding.locked))
            DKPBReleaseSpeed(gDKLastSpeedPlayer);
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
    BOOL changed = oldID.length && ![oldID isEqualToString:newID];
    if (changed) {
        if (gDKDoublePlayer == self) { gDKDoublePlayer = nil; gDKStillDouble = NO; }
        DKGlassMotionPageHidden(self);
        DKPBForgetGuard(self);
        DKPBReleaseSpeed(self);
    }
    objc_setAssociatedObject(self, &kDKObservedSpeedWork, newID, OBJC_ASSOCIATION_COPY_NONATOMIC);
    if (changed) {
        objc_setAssociatedObject(self, &kDKLastResumedAwemeKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
        if (self == gDKActivePlayerVC) {
            [[DKSmartPlaybackEngine shared].progressStore requestFlush];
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
        DKPBApplyCurrentSpeedForVC(self, model, @"自动应用：作品绑定");
        DKPBMaybeResumeProgressForVC(self, model);
        if (changed) DKPBPageChanged(self);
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
    gDKActivePlayerVC = self;
    DKPBRefreshSeekCapability(self);
    DKPBApplyCurrentSpeedForVC(self, model, @"自动应用：页面显示");
    DKPBMaybeResumeProgressForVC(self, model);
    DKPBPageChanged(self);
}

- (void)viewDidDisappear:(BOOL)animated {
    // A sheet or the quick picker can cover the same selected work. Keep its
    // once-per-binding decision until a real page exit, new work or new decoder.
    if (!DKPBCurrentSpeedPage(self, YES) && !gDKAppBackgrounded) {
        if (gDKDoublePlayer == self) { gDKDoublePlayer = nil; gDKStillDouble = NO; }
        DKPBReleaseSpeed(self);
    }
    DKGlassMotionPageHidden(self);
    if (self == gDKActivePlayerVC) {
        [[DKSmartPlaybackEngine shared].progressStore requestFlush];
        [[DKFeedPagingArbiter shared] notifyPageDisappeared];
    }
    %orig;
}
%end
%end

static void DKPBObserveHostRate(AWEPlayVideoViewController *vc, double rate, BOOL synchronous, NSTimeInterval now) {
    if (!isfinite(rate) || rate <= 0.0) return;
    DKPlaybackSession *state = objc_getAssociatedObject(vc, &kDKPBSpeedBinding);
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
                : (state.pressing ? @"观察到活动长按" : @"未观察到活动长按");
        }
    } else if (vc == gDKDoublePlayer && decoder == gDKDoubleDecoder) {
        gDKStillDouble = NO;
    }
    if (state && state.decoder == decoder) DKPBObserveRate(state, rate);
}

%group DKSmartPlaybackHostRateHooks
%hook AWEPlayVideoViewController
- (void)player:(id)player didChangePlaybackRate:(double)rate {
    %orig;
    DKPBObserveHostRate(self, rate, YES, NSProcessInfo.processInfo.systemUptime);
}
%end
%end

%group DKPBRealRate
%hook AWEPlayVideoViewController
- (void)player:(id)player realSpeedDidChange:(double)rate {
    %orig;
    DKPBObserveHostRate(self, rate, YES, NSProcessInfo.processInfo.systemUptime);
}
%end
%end

%group DKSmartPlaybackRateHooks
%hook AWEPlayVideoViewController
- (void)playStatusDidChangeForIsPlaying:(BOOL)playing loop:(BOOL)loop {
    %orig;
    DKPBStatusChanged(self, playing);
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
    DKPlaybackSession *s = objc_getAssociatedObject(self, &kDKPBSpeedBinding);
    if (DKPBHeld(self)) return;
    if (s) s->samples.count = 0;
    if (s.active && DKPBCurrentSession(s.workID, NO) == s) {
        if (!DKFilterBool(self, @selector(isPausedVideoByHand)) && !DKFilterBool(self.parentViewController, @selector(isPausedByUserClick))
            && !DKFilterBool(DKPBCurrentSpeedPage(self, YES), @selector(isSlidingPorgressSlider)))
            DKPBAdvanceSegment(s, s.duration, CACurrentMediaTime());
        return;
    }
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
    BOOL isPhoto = DKAwemeIsPhotoPost(model);
    BOOL isSpecial = DKFilterSpecialCard(model, NULL) || DKFilterIsArticle(model);
    DKSmartPlaybackGuardReason guards = DKPBCurrentGuards(interactionVC, self.parentViewController);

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
                [strongMerge pause];
            });
        }
    } else if (decision.action == DKSmartPlaybackEndActionScheduleAutoNext && decision.pagingTicket) {
        DKFeedPagingScheduleExecution(decision.pagingTicket, interactionVC, nil);
    }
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

void DKPBShowPrompt(UIResponder *responder, NSString *title, NSString *subtitle) {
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
    AWEPlayVideoViewController *vc = DKPBSelectedLeaf(workID);
    BOOL ok = window && vc.viewIfLoaded.window == window
        && DKPBApplySelectedSpeed(vc, workID, @(rate), NO, @"快捷菜单明确选择");
    DKPBShowPrompt(window, ok ? @"正在核验播放倍速" : @"本次未改变倍速",
                   ok ? @"将对照媒体进度与实际经过时间" : @"作品已切换、已锁定或播放器尚未就绪");
}

static void DKPBPresentQuickSpeedPicker(id aweme, UIWindow *window) {
    UIViewController *presenter = DKPBTopPresenterFromWindow(window);
    NSString *workID = DKVideoQualityAwemeID(aweme);
    DKPlaybackSession *s = DKPBCurrentSession(workID, YES);
    if (!presenter || !s) return;
    double current = s.requested && !s.confirmed ? NAN : DKPBCurrentRate(s);
    NSString *info = s.failure ?: (s.confirmed > 0 ? [NSString stringWithFormat:@"时间轴实测 %.2fx", s.measured] :
        (isfinite(current) ? [NSString stringWithFormat:@"播放器读数 %@x，尚未实测", DKPBRateText(current)] : @"等待时间轴验证"));
    DKPBPresentRates(presenter, @"快捷倍速切换", info, current, ^(double rate) { DKPBChooseRate(window, workID, rate); });
}

static NSArray *DKPBLongPressItems(id aweme, id panel, NSString **signatureOut) {
    DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
    BOOL showSpeed = engine.isQuickSpeedMenuEnabled && !DKFilterIsLive(aweme) && !DKAwemeIsPhotoPost(aweme);
    BOOL showAutoPause = engine.isEnabled && engine.endBehavior == DKSmartPlaybackEndAutoNext;
    BOOL showSegment = engine.allowsSegments && !DKFilterIsLive(aweme) && !DKAwemeIsPhotoPost(aweme)
        && !DKFilterIsArticle(aweme) && !DKFilterSpecialCard(aweme, NULL);
    if (!showSpeed && !showAutoPause && !showSegment) {
        if (signatureOut) *signatureOut = @"pb0";
        return @[];
    }
    NSString *awemeID = DKVideoQualityAwemeID(aweme);
    DKPlaybackSession *s = DKPBCurrentSession(awemeID, showSegment || showSpeed);
    double curSpeed = s.requested && !s.confirmed ? NAN : DKPBCurrentRate(s);
    if (signatureOut) *signatureOut = [NSString stringWithFormat:@"pb2|%lu|%d|%d|%.2f|%d|%d|%d",
        (unsigned long)engine.configVersion, showSpeed, showAutoPause, curSpeed, engine.manualAutoScrollPaused, showSegment, s.active];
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
        speedItem.describeString = isfinite(curSpeed) ? [NSString stringWithFormat:@"倍速 %@x", DKPBRateText(curSpeed)] : @"快捷倍速";
        speedItem.action = ^{
            DKPBDismissPanelAndRun(^{
                UIWindow *win = weakWindow ?: gDKActivePlayerVC.viewIfLoaded.window;
                if (win) DKPBPresentQuickSpeedPicker(aweme, win);
            });
        };
        [items addObject:speedItem];
    }

    if (showSegment) {
        AWELongPressPanelBaseViewModel *item = [vmCls new];
        item.awemeModel = aweme;
        item.actionType = kDKPlaybackSegmentAction;
        item.duxIconName = @"ic_switch_outlined";
        item.describeString = s.active ? @"片段循环中" : @"片段循环";
        item.action = ^{
            DKPBDismissPanelAndRun(^{
                DKPlaybackSession *current = DKPBCurrentSession(awemeID, YES);
                if (current) {
                    DKPBRefreshSeekCapability(current.leaf);
                    if (!current.slider.window)
                        current.slider = DKPBFindSlider(DKPBCurrentSpeedPage(current.leaf, YES).viewIfLoaded, 6);
                    if (!(current.duration > 0)) current.duration = DKPBReadRate(current.leaf, @selector(getPlayerVideoDuration));
                    DKPBLoadSegment(current);
                    [current showMenu];
                }
                else DKPBShowPrompt(weakWindow, @"无法使用片段循环", @"请在支持跳转的视频中操作");
            });
        };
        [items addObject:item];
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
        if (DKFilterMethod(playerVC, @selector(player:realSpeedDidChange:), "v", @[@"@", @"d"])) {
            %init(DKPBRealRate);
        }
        if (DKFilterMethod(playerVC, NSSelectorFromString(@"playStatusDidChangeForIsPlaying:loop:"), "v", @[@"B", @"B"])) {
            %init(DKSmartPlaybackRateHooks);
        }
        if (DKFilterMethod(playerVC, @selector(playerWillLoopPlaying:), "v", @[@"@"])) {
            %init(DKSmartPlaybackLoopHooks);
        }
    }
    // 监听前后台、退出与音频中断：立即暂停自动化、落盘进度记忆并作废旧翻页任务。
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *note) {
        gDKAppBackgrounded = YES;
        DKPBSuspendClock();
        [[DKSmartPlaybackEngine shared] flushProgressStore];
        [[DKFeedPagingArbiter shared] cancelPendingWithReason:DKFeedPagingStopReasonGuardBlocked resetConsecutiveSkips:NO];
    }];
    [nc addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *note) {
        gDKAppBackgrounded = YES;
        DKPBSuspendClock();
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
        DKPBPageChanged(DKPBSelectedLeaf(nil));
    }];
    [nc addObserverForName:AVAudioSessionInterruptionNotification object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *note) {
        NSUInteger type = [note.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue];
        if (type == AVAudioSessionInterruptionTypeBegan) {
            gDKAudioInterrupted = YES;
            DKPBSuspendClock();
            [[DKFeedPagingArbiter shared] cancelPendingWithReason:DKFeedPagingStopReasonGuardBlocked resetConsecutiveSkips:NO];
        } else if (type == AVAudioSessionInterruptionTypeEnded) {
            gDKAudioInterrupted = NO;
            DKPBPageChanged(DKPBSelectedLeaf(nil));
        }
    }];

    // 共享进度回调记录播放位置记忆。
    DKProgressTimeRegisterObserver(@"smart_playback_progress", ^(UIView *slider, double elapsed, double total) {
        DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
        DKPlaybackSession *held = objc_getAssociatedObject(gDKLastSpeedPlayer, &kDKPBSpeedBinding);
        if (!engine.isProgressMemoryEnabled && !engine.allowsSegments && !held.locked) return;
        UIViewController *vc = slider ? DKPlayInteractionControllerForView(slider) : nil;
        id model = vc ? DKFilterObject(vc, @selector(model)) : DKFeedPagingCurrentAwemeModel();
        if (DKFilterIsLive(model) || DKAwemeIsPhotoPost(model)) return;
        NSString *awemeID = DKVideoQualityAwemeID(model);
        if (!awemeID.length) return;
        if (held.locked && !held.sampling && !held.failure && [held.workID isEqual:awemeID]
            && !held->segment.pending && !DKFilterBool(vc, @selector(isSlidingPorgressSlider))) {
            double readback = DKPBReadPlayerRate(held.leaf, held.decoder);
            if (readback > 0 && fabs(readback - held.requested) >= .005)
                DKPBObserveRate(held, readback);
        }
        if (engine.allowsSegments && slider && vc) {
            DKPlaybackSession *s = DKPBCurrentSession(awemeID, YES);
            if (s && isfinite(total) && total > 0 && DKPBCurrentSpeedPage(s.leaf, YES) == vc) {
                s.slider = slider;
                s.duration = total;
                DKPBLoadSegment(s);
                [s refreshMarks];
                DKPBWake(s);
            }
        }
        if (DKPBBlocksPaging(awemeID)) return;
        [engine observeProgressForAwemeID:awemeID elapsedSeconds:elapsed totalSeconds:total now:NSDate.date.timeIntervalSince1970];
    });

    DKLongPressMenuRegisterFeedProvider(@"smart_playback_controls", ^NSArray *(id aweme, id panel, NSString **signatureOut) {
        return DKPBLongPressItems(aweme, panel, signatureOut);
    });
}

NSString *DKSmartPlaybackDiagnostics(void) {
    NSString *summary = [[DKSmartPlaybackEngine shared] diagnosticsSummary];
    if (!NSThread.isMainThread) return summary;
    AWEPlayVideoViewController *vc = DKPBSelectedLeaf(nil);
    double live = DKPBReadPlayerRate(vc, DKFilterObject(vc, NSSelectorFromString(@"playerController")));
    NSString *observed = isfinite(live) ? [NSString stringWithFormat:@"%.2fx", live] : @"未取得";
    NSString *work = DKVideoQualityAwemeID(DKFilterObject(vc, @selector(model)));
    NSString *write = vc && gDKLastWritePlayer == vc && [gDKLastWriteWork isEqual:work]
        && gDKLastWriteDecoder == DKFilterObject(vc, NSSelectorFromString(@"playerController"))
        ? [NSString stringWithFormat:@"%@ %.2fx", gDKLastSpeedReason, gDKLastSpeedWrite] : @"无记录";
    BOOL same = vc && gDKDoublePlayer == vc && [gDKDoubleWork isEqual:work]
        && gDKDoubleDecoder == DKFilterObject(vc, NSSelectorFromString(@"playerController"));
    NSString *event = same ? [NSString stringWithFormat:@"%.1f 秒前 · %@ · %@", MAX(0, NSProcessInfo.processInfo.systemUptime - gDKDoubleTime), gDKDoubleSource, gDKDoublePress] : @"未采集到";
    DKPlaybackSession *s = DKPBCurrentSession(nil, NO);
    summary = [summary stringByAppendingFormat:@"请求=%@ 写后读数=%@ 回报=%@ 时间轴实测=%@ 长按=%d 锁定=%d 接口=%@ 状态=%@\n片段循环=%d 跳转中=%d 返回前台保持暂停=%d 会话拦截=%d\n%@\n",
        DKPBRateText(s.requested), DKPBRateText(s.accepted), DKPBRateText(s.reported), DKPBRateText(s.measured),
        s.pressing, s.locked, s.matched ?: @"无", s.failure ?: (s.sampling ? @"测量中" : @"无异常"),
        s.active, s && s->segment.pending, [DKSmartPlaybackEngine shared].keepsPausedOnReturn, DKPBHeld(vc), DKGlassMotionDiagnostics()];
    return [summary stringByAppendingFormat:@"当前播放器速率=%@ · 当前作品最近 DYe 写入=%@\n当前作品最近 2× 回报=%@\n", observed, write, event];
}
