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

// Follow only the selected backend. Proxy.ttPlayer/uniPlayer can refer to
// preloaded or inactive players. ALM wrappers forward selectors dynamically.
static id DKPBController(id decoder) {
    id target = decoder;
    if (DKFilterIsClass(target, @"BDSimMediaPlayer"))
        target = DKFilterObject(target, @selector(playerController));
    if (DKFilterIsClass(target, @"BDSimProxyPlayer"))
        target = DKFilterObject(target, @selector(player));
    if (DKFilterIsClass(target, @"BDSimTTPlayer"))
        target = DKFilterObject(target, @selector(player));
    if (DKFilterIsClass(target, @"ALMVideoPlayerWrapper"))
        target = DKFilterObject(target, @selector(player));
    return target;
}

static id DKPBEngine(id decoder) {
    id backend = DKPBController(decoder);
    if (DKFilterIsClass(backend, @"UniAVEngine") || DKFilterIsClass(backend, @"TTVideoEngine") ||
        DKFilterIsClass(backend, @"TTVideoEngineOwnPlayer") || DKFilterIsClass(backend, @"AWEVideoPlayerController"))
        return backend;
    id engine = DKFilterObject(backend, @selector(engine));
    if (DKFilterIsClass(engine, @"UniAVEngine")) return engine;
    engine = DKFilterObject(backend, @selector(player));
    if (DKFilterIsClass(engine, @"AWEVideoPlayerController") || [engine respondsToSelector:@selector(setPlaybackSpeed:)])
        return engine;
    return DKFilterObject(decoder, @selector(videoEngine));
}

static id DKPBKernel(id engine) {
    if (!DKFilterIsClass(engine, @"TTVideoEngine") && !DKFilterIsClass(engine, @"TTVideoEngineOwnPlayer"))
        return engine;
    id own = DKFilterIsClass(engine, @"TTVideoEngine") ? DKFilterObject(engine, @selector(player)) : engine;
    if (!DKFilterIsClass(own, @"TTVideoEngineOwnPlayer")) return own;
    // 417015 has no getter here. Read the typed ObjC reference, never an
    // offset or a cached proxy. The setter on this object takes a float.
    Ivar ivar = class_getInstanceVariable(NSClassFromString(@"TTVideoEngineOwnPlayer"), "_player");
    if (ivar && !strcmp(ivar_getTypeEncoding(ivar), "@\"TTAVPlayer\"")) {
        id sink = object_getIvar(own, ivar);
        return DKFilterIsClass(sink, @"TTAVPlayer") ? sink : nil;
    }
    return own;
}

static id DKPBRateSink(id engine, id controller) {
    if (engine) return DKPBKernel(engine);
    // These adapters may exist before their running player is attached.
    if (DKFilterIsClass(controller, @"ALMOwnPlayerWrapper") ||
        DKFilterIsClass(controller, @"ALMSysPlayerWrapper") ||
        DKFilterIsClass(controller, @"BDSimUniPlayer")) return nil;
    return controller;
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

static char kDKPBSpeedBinding, kDKPBTargetOwner;
// Each selection has its own immutable rate. An audio/video worker can
// forward that scalar without touching UIKit, preferences or the main queue.
@interface DKPBRateRoute : NSObject {
@public
    bool sawSink, sawOverride;
}
@property(nonatomic, weak) DKPlaybackSession *session;
@property(nonatomic, weak) id sink;
@property(nonatomic) double rate;
@property(nonatomic, strong) NSHashTable *targets;
@end
@implementation DKPBRateRoute
@end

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

static char DKPBSetterType(Class cls, SEL sel) {
    Method m = cls ? class_getInstanceMethod(cls, sel) : NULL;
    if (!m || method_getNumberOfArguments(m) != 3 || *method_getTypeEncoding(m) != 'v') return 0;
    char type[16];
    method_getArgumentType(m, 2, type, sizeof(type));
    return type[0] == 'd' || type[0] == 'f' ? type[0] : 0;
}

static BOOL DKPBSetRate(id target, SEL sel, double value) {
    char type = DKPBSetterType(object_getClass(target), sel);
    if (type == 'f') ((void (*)(id, SEL, float))objc_msgSend)(target, sel, (float)value);
    else if (type == 'd') ((void (*)(id, SEL, double))objc_msgSend)(target, sel, value);
    else return NO;
    return YES;
}

static NSString *DKPBMethodName(id object, SEL selector) {
    return [NSString stringWithFormat:@"%@.%@", NSStringFromClass(object_getClass(object)), NSStringFromSelector(selector)];
}

static BOOL DKPBCurrentBinding(DKPlaybackSession *s) {
    AWEPlayVideoViewController *vc = s.leaf;
    return vc && objc_getAssociatedObject(vc, &kDKPBSpeedBinding) == s &&
        s.decoder && DKFilterObject(vc, @selector(playerController)) == s.decoder &&
        [s.workID isEqual:DKVideoQualityAwemeID(DKFilterObject(vc, @selector(model)))];
}

static double DKPBForwardRate(id object, SEL sel, char type, double input) {
    if (!(input > 0) || !isfinite(input)) return input; // Never turn a pause into play.
    DKPBRateRoute *route = objc_getAssociatedObject(object, &kDKPBTargetOwner);
    if (!route) return input;
    DKPlaybackSession *s = route.session;
    if (!s) return input;
    BOOL main = NSThread.isMainThread;
    if (main && (s.route != route || !DKPBCurrentBinding(s))) return input;
    if (main && s.pressing && !s.writing && !s.nativeSource) {
        s.nativeRate = input;
        s.nativeSource = DKPBMethodName(object, sel);
    }
    double output = type == 'f' ? (double)(float)route.rate : route.rate;
    BOOL hit = object == route.sink && !__atomic_exchange_n(&route->sawSink, true, __ATOMIC_RELAXED);
    BOOL changed = fabs(input - output) > 0.00001 && !(main && s.enablingRate) &&
        !__atomic_exchange_n(&route->sawOverride, true, __ATOMIC_RELAXED);
    if (!hit && !changed) return output;
    NSString *method = DKPBMethodName(object, sel);
    void (^record)(void) = ^{
        if (s.route != route) return;
        if (hit) {
            s.engineInput = output;
            s.engineTried = YES;
            s.matched = [method stringByAppendingString:type == 'f' ? @"(float)" : @"(double)"];
        }
        if (changed) {
            s.overrideSource = method;
            s.overrideRate = input;
            [s report:@"rate_override"];
        }
    };
    if (main) record(); else dispatch_async(dispatch_get_main_queue(), record);
    return output;
}

static void DKPBInstallSetters(Class cls) {
    static char installed;
    if (objc_getAssociatedObject(cls, &installed)) return;
    objc_setAssociatedObject(cls, &installed, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    const SEL selectors[] = {@selector(changeSpeed:), @selector(setPlaybackRate:), @selector(updatePlaybackRate:),
        @selector(setVideoControllerPlaybackRate:), @selector(setPlaybackSpeed:), @selector(setPlayerPlaybackSpeed:),
        @selector(setSpeed:), @selector(setPlaySpeed:)};
    for (SEL sel : selectors) {
        char type = DKPBSetterType(cls, sel);
        if (!type) continue;
        Method m = class_getInstanceMethod(cls, sel);
        IMP original = method_getImplementation(m);
        IMP hook;
        if (type == 'f') {
            hook = imp_implementationWithBlock(^(id obj, float rate) {
                float value = (float)DKPBForwardRate(obj, sel, 'f', rate);
                ((void (*)(id, SEL, float))original)(obj, sel, value);
            });
        } else {
            hook = imp_implementationWithBlock(^(id obj, double rate) {
                double value = DKPBForwardRate(obj, sel, 'd', rate);
                ((void (*)(id, SEL, double))original)(obj, sel, value);
            });
        }
        class_replaceMethod(cls, sel, hook, method_getTypeEncoding(m));
    }
}

static void DKPBDetach(DKPlaybackSession *s) {
    DKPBRateRoute *route = s.route;
    s.route = nil;
    route.session = nil;
    for (id target in route.targets)
        if (objc_getAssociatedObject(target, &kDKPBTargetOwner) == route)
            objc_setAssociatedObject(target, &kDKPBTargetOwner, nil, OBJC_ASSOCIATION_RETAIN);
}

static void DKPBPrepareRate(DKPlaybackSession *s, double rate, NSString *source) {
    DKPBDetach(s);
    s.rateSource = source;
    s.requested = rate;
    s.reported = s.realSpeed = s.measured = s.accepted = NAN;
    s.engineTried = NO;
    s.engineInput = s.confirmed = s.overrideRate = 0;
    s.overrideSource = s.failure = s.matched = nil;
    s.callbackSource = nil;
    s.dynamicSpeedFlag = nil;
    s.sampling = NO;
    s->samples.count = 0;
    [DKSmartPlaybackEngine shared].speedControlVerified = NO;

    id decoder = s.decoder, merge = s.leaf.parentViewController;
    id provider = DKFilterObject(s.pressOwner, @selector(playerProvider)) ?: DKFilterObject(merge, @selector(dPlayerSpeed));
    id core = DKFilterObject(provider, @selector(speedContainer));
    id manager = DKFilterObject(s.pressOwner, @selector(speedManager)) ?:
        DKFilterObject(DKFilterObject(s.pressOwner, @selector(context)), @selector(speedManager)) ?:
        DKFilterObject(provider, @selector(speedManager)) ?: DKFilterObject(core, @selector(speedManager));
    s.speedManager = manager;
    id controller = DKPBController(decoder);
    id proxy = DKFilterIsClass(decoder, @"BDSimMediaPlayer") ? DKFilterObject(decoder, @selector(playerController)) : decoder;
    id engine = DKPBEngine(decoder);
    id own = DKFilterIsClass(engine, @"TTVideoEngine") ? DKFilterObject(engine, @selector(player)) : nil;
    id kernel = DKPBRateSink(engine, controller);
    s.engineTarget = engine;
    s.extended = [s prepareSpeedRange:kernel ? rate : 0];
    DKPBRateRoute *route = [DKPBRateRoute new];
    route.rate = rate;
    route.session = s;
    route.sink = kernel;
    s.kernelName = kernel ? NSStringFromClass(object_getClass(kernel)) : @"unbound";
    route.targets = [NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory | NSPointerFunctionsObjectPointerPersonality];
    s.route = route;
    if (!kernel) return;
    // AFDSpeedManager is shared with preloads. Synchronize it explicitly
    // for gestures, never attach a persistent rate override to it.
    id targets[] = {s.pressOwner, core, provider, merge, s.leaf, decoder, proxy,
        DKFilterIsClass(proxy, @"BDSimProxyPlayer") ? DKFilterObject(proxy, @selector(player)) : nil,
        controller, engine, own, kernel};
    for (id obj : targets) {
        if (!obj || obj == manager || [route.targets containsObject:obj]) continue;
        DKPBInstallSetters(object_getClass(obj));
        [route.targets addObject:obj];
        objc_setAssociatedObject(obj, &kDKPBTargetOwner, route, OBJC_ASSOCIATION_RETAIN);
    }
}

static BOOL DKPBSendRate(id target, double rate) {
    if (!target) return NO;
    const SEL selectors[] = {@selector(setPlaybackRate:), @selector(setPlaybackSpeed:), @selector(setSpeed:),
        @selector(setPlaySpeed:), @selector(updatePlaybackRate:)};
    for (SEL selector : selectors) if (DKPBSetRate(target, selector, rate)) return YES;
    return NO;
}

static double DKPBSelectedRate(DKPlaybackSession *s) {
    double rate = DKPBReadRate(s.route.sink, @selector(speed));
    if (!(rate > 0)) rate = DKPBReadPlayerRate(s.leaf, s.engineTarget ?: s.decoder);
    if (!(rate > 0)) rate = DKPBReadRate(s.speedManager, @selector(currentSpeed));
    return rate;
}

// In Aweme 417015, setPlaySpeed(0x101) checks this per-player setting
// before the DASP speed-change event. A flag is not proof of a slowdown.
static NSNumber *DKPBDynamicSpeedFlag(id sink) {
    SEL sel = @selector(getIntValue:forKey:);
    if (!DKFilterIsClass(sink, @"TTAVPlayer") ||
        ![NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"] isEqual:@"417015"] ||
        !DKFilterMethod(object_getClass(sink), sel, "i", @[@"i", @"i"])) return nil;
    int flag = ((int (*)(id, SEL, int, int))objc_msgSend)(sink, sel, -1, 0xa791);
    return flag >= 0 ? @(flag) : nil;
}

// Let the provider update the host's model and proxy configuration. Only
// send directly if the observed call did not reach this video's kernel.
static BOOL DKPBCommitRate(DKPlaybackSession *s) {
    DKPBRateRoute *route = s.route;
    if (!route || !DKPBCurrentBinding(s)) return NO;
    double rate = route.rate;
    id sink = route.sink;
    AWEPlayVideoViewController *outer = gDKSetterPlayer;
    gDKSetterPlayer = s.leaf;
    s.writing = YES;
    BOOL forwarded = __atomic_load_n(&route->sawSink, __ATOMIC_RELAXED);
    if (sink && !s.nativePress) [s enableRateSelectionOn:DKPBController(s.decoder)];
    if (sink && !forwarded && s.route == route) {
        id provider = DKFilterObject(s.leaf.parentViewController, @selector(dPlayerSpeed));
        if (!(s.pressOwner && DKPBSetRate(s.pressOwner, @selector(changeSpeed:), rate)) &&
            !DKPBSetRate(provider, @selector(setPlaybackRate:), rate))
            DKPBSendRate(s.decoder, rate);
    }
    if (sink && s.route == route && !__atomic_load_n(&route->sawSink, __ATOMIC_RELAXED) && DKPBCurrentBinding(s)) {
        if (s.engineTarget && s.engineTarget != sink) DKPBSendRate(s.engineTarget, rate);
        if (!__atomic_load_n(&route->sawSink, __ATOMIC_RELAXED)) DKPBSendRate(sink, rate);
    }
    if (s.pressOwner && s.route == route && __atomic_load_n(&route->sawSink, __ATOMIC_RELAXED))
        DKPBSetRate(s.speedManager, @selector(setCurrentSpeed:), rate);
    s.writing = NO;
    gDKSetterPlayer = outer;
    if (s.route != route) return NO;
    if (!__atomic_load_n(&route->sawSink, __ATOMIC_RELAXED)) {
        s.failure = sink ? @"未观察到当前内核的浮点速率写入" : @"底层播放器尚未绑定";
        [s report:@"rate_unavailable"];
        DKPBDetach(s);
        [s enableRateSelectionOn:nil];
        [s prepareSpeedRange:0];
        return NO;
    }
    s.accepted = DKPBSelectedRate(s);
    if (DKDiagnosticRecorderIsEnabled()) s.dynamicSpeedFlag = DKPBDynamicSpeedFlag(sink);
    s.lastWrite = rate;
    gDKLastWritePlayer = s.leaf;
    gDKLastWriteDecoder = s.decoder;
    gDKLastWriteWork = s.workID;
    gDKLastSpeedWrite = rate;
    gDKLastSpeedReason = s.rateSource;
    [DKSmartPlaybackEngine shared].verifiedSpeedSelector = s.matched;
    s.sampling = YES;
    s.meterStart = CACurrentMediaTime();
    [s report:@"rate_request"];
    DKPBWake(s);
    return YES;
}

static void DKPBSetLock(DKPlaybackSession *s, BOOL locked) {
    id owner = s.pressOwner;
    id lock = DKFilterObject(owner, @selector(lockSpeedContainer)) ?: owner;
    id manager = s.speedManager;
    id current = DKFilterObject(manager, @selector(isLockedSpeedAwemeID));
    s.writing = YES;
    SEL marker = @selector(setIsLockedSpeedAwemeID:);
    if (DKFilterMethod(object_getClass(manager), marker, "v", @[@"@"])) {
        if (locked && ![s.workID isEqual:current])
            ((void (*)(id, SEL, id))objc_msgSend)(manager, marker, s.workID);
        else if (!locked && [s.workID isEqual:current])
            ((void (*)(id, SEL, id))objc_msgSend)(manager, marker, nil);
    }
    NSString *work = DKVideoQualityAwemeID(DKFilterObject(lock, @selector(model)));
    SEL setter = @selector(setIsLockSpeed:);
    if ((!work || [s.workID isEqual:work]) && DKFilterBool(lock, @selector(isLockSpeed)) != locked &&
        (DKFilterMethod(object_getClass(lock), setter, "v", @[@"B"]) ||
         DKFilterMethod(object_getClass(lock), setter, "v", @[@"c"])))
        ((void (*)(id, SEL, BOOL))objc_msgSend)(lock, setter, locked);
    s.markerOwned = locked;
    s.writing = NO;
}

static void DKPBReleaseSpeed(AWEPlayVideoViewController *vc) {
    DKPlaybackSession *s = objc_getAssociatedObject(vc, &kDKPBSpeedBinding);
    if (!s) return;
    [s.timer invalidate];
    s.timer = nil;
    s.generation++;
    [s.marks removeFromSuperview];
    [s.cancel removeFromSuperview];
    id sink = s.route.sink;
    BOOL restore = sink && objc_getAssociatedObject(sink, &kDKPBTargetOwner) == s.route &&
        DKPBCurrentBinding(s) && s.beforeWrite > 0 &&
        (!s.engineTarget || s.engineTarget == DKPBEngine(s.decoder));
    DKPBDetach(s);
    objc_setAssociatedObject(vc, &kDKPBSpeedBinding, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (gDKLastSpeedPlayer == vc) {
        gDKLastSpeedPlayer = nil;
        [DKSmartPlaybackEngine shared].speedControlVerified = NO;
    }
    if (s.markerOwned) DKPBSetLock(s, NO);
    s.pressing = s.locked = NO;
    DKPBUpdateSpeedView(s.speedView);
    if (restore) {
        AWEPlayVideoViewController *selected = DKPBSelectedLeaf(nil);
        BOOL reused = selected && selected != vc && s.decoder == DKFilterObject(selected, @selector(playerController));
        if (!reused && (DKRateMatches(DKPBSelectedRate(s), s.lastWrite) ||
                        DKRateMatches(DKPBReadRate(sink, @selector(speed)), s.lastWrite))) {
            if (!DKPBSendRate(s.decoder, s.beforeWrite)) DKPBSendRate(sink, s.beforeWrite);
            if (s.pressOwner && DKRateMatches(DKPBReadRate(s.speedManager, @selector(currentSpeed)), s.lastWrite))
                DKPBSetRate(s.speedManager, @selector(setCurrentSpeed:), s.beforeWrite);
        }
    }
    [s enableRateSelectionOn:nil];
    [s prepareSpeedRange:0];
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

static DKPlaybackSession *DKPBSessionForLeaf(AWEPlayVideoViewController *vc, NSString *workID, BOOL create) {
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

DKPlaybackSession *DKPBCurrentSession(NSString *workID, BOOL create) {
    if (!NSThread.isMainThread) return nil;
    DKPlaybackSession *s = objc_getAssociatedObject(gDKLastSpeedPlayer, &kDKPBSpeedBinding);
    if (s.pressPage.viewIfLoaded.window && (!workID || [s.workID isEqual:workID]) &&
        DKPBCurrentBinding(s) && [s.workID isEqual:DKVideoQualityAwemeID(DKFilterObject(s.pressPage, @selector(model)))])
        return s;
    return DKPBSessionForLeaf(DKPBSelectedLeaf(workID), workID, create);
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
        if (actual > 0 && fabs(actual - s.returnRate) >= 0.005 && !s.route)
            DKPBSendRate(s.decoder, s.returnRate);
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
    double measured = DKRateSample(&s->samples, wall, media, YES);
    if (!isfinite(measured)) {
        if (wall - s.meterStart < 4.0) return;
        s.sampling = NO;
        s.failure = @"时间轴不连续，未取得可用的播放区间";
        [s report:@"rate_unconfirmed"];
        DKPBUpdateSpeedView(s.speedView);
        return;
    }
    s.realSpeed = DKPBRealRate(s);
    double reported = s.realSpeed > 0 ? s.realSpeed : s.reported;
    if (DKRateNeedsMoreTime(measured, s.requested, reported, wall - s->samples.wall) &&
        wall - s.meterStart < 4.0) return;
    // A setter argument and a cached playbackSpeed are not evidence of
    // decoding speed. This finite window is observational only.
    s.sampling = NO;
    s.measured = measured;
    s.confirmed = round(measured * 100) / 100;
    s.accepted = DKPBSelectedRate(s);
    BOOL ok = DKRateMatches(measured, s.requested);
    [DKSmartPlaybackEngine shared].speedControlVerified = ok;
    if (!ok) {
        NSString *detail = @"时间轴与请求不符";
        if (s.requested > 3 && DKFilterIsClass(s.engineTarget, @"TTVideoEngine") && !s.extended)
            detail = @"未确认 TT 高倍速范围已开启";
        else if (s.accepted > 0 && !DKRateMatches(s.accepted, s.requested))
            detail = @"播放器读回值与请求不符";
        else if (reported > 0 && !DKRateMatches(reported, s.requested))
            detail = @"内核回报与请求不符";
        s.failure = [NSString stringWithFormat:@"%@，请求 %.2fx，实测 %.2fx", detail, s.requested, measured];
    }
    [s report:ok ? @"rate_verified" : @"rate_mismatch"];
    DKPBUpdateSpeedView(s.speedView);
    DKPBRefreshBadges(s);
    if (!ok && (s.pressing || s.locked || s.manual))
        DKPBShowPrompt(s.leaf, @"倍速未达到设定值", s.failure);
    else if (ok && s.manual && !s.pressing && !s.locked && !s.active)
        DKPBShowPrompt(s.leaf, @"时间轴已核验", [NSString stringWithFormat:@"实测 %.2fx", measured]);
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
    double interval = s.active ? 1.0 / 30.0 : 0.25;
    NSTimer *timer = [NSTimer timerWithTimeInterval:interval repeats:YES block:^(NSTimer *timer) {
        DKPlaybackSession *live = weak;
        AWEPlayVideoViewController *vc = live.leaf;
        if (!live || !vc) { [timer invalidate]; return; }
        UIViewController *page = live.pressPage.viewIfLoaded.window ? live.pressPage : DKPBCurrentSpeedPage(vc, YES);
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
            if (live.sampling && CACurrentMediaTime() - live.meterStart > 4) {
                DKPBMeasure(live, NAN, CACurrentMediaTime());
                if (!live.active && !live.sampling) DKPBStopClock(live);
            }
            if (live->segment.pending && !paused && CACurrentMediaTime() - live->segment.issuedAt > 2.5)
                DKPBStopSegment(live, @"播放器未完成跳转");
            return;
        }
        double t = DKPBPosition(live), now = CACurrentMediaTime();
        if (live.active) DKPBAdvanceSegment(live, t, now);
        if (live.sampling) {
            double media = DKPBReadRate(live.engineTarget, @selector(currentPlaybackTime));
            DKPBMeasure(live, isfinite(media) && media >= 0 ? media : t, now);
        }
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
    if (s.leaf != vc) return;
    // A proxy can finish preparing or switch the active kernel without
    // replacing playerController. Rebind only on that identity change.
    if (s.route && !s.writing && !s.pressing && !s.nativePress) {
        id engine = DKPBEngine(s.decoder);
        id sink = DKPBRateSink(engine, DKPBController(s.decoder));
        if (s.route.sink != sink || engine != s.engineTarget) {
            DKPBPrepareRate(s, s.requested, @"当前视频切换播放器内核");
            DKPBCommitRate(s);
        }
    }
    DKPBWake(s);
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

static void DKPBFinishPress(DKPlaybackSession *s, BOOL locked);

void DKPBRefreshOptions(void) {
    DKPBCheckForegroundOptions();
    DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
    if (!engine.allowsSegments) DKPBResetSegments();
    DKPlaybackSession *s = objc_getAssociatedObject(gDKLastSpeedPlayer, &kDKPBSpeedBinding);
    if (s && (s.pressing || s.locked) && ![engine pressSpeedForAwemeID:s.workID manualRate:s.manualRate])
        DKPBFinishPress(s, NO);
}

static __weak UIGestureRecognizer *gDKForwardingGesture;

static BOOL DKPBMatchesOwner(DKPlaybackSession *s, id owner) {
    if (!s || !owner) return NO;
    if (s.pressOwner == owner || DKFilterObject(s.pressOwner, @selector(lockSpeedContainer)) == owner ||
        DKFilterObject(s.pressOwner, @selector(portraitContainer)) == owner) return YES;
    id model = DKFilterObject(owner, @selector(model)) ?: DKFilterObject(owner, @selector(awemeModel));
    return model && [s.workID isEqual:DKVideoQualityAwemeID(model)];
}

double DKPBPressValue(id owner, SEL selector, double native) {
    if (!NSThread.isMainThread) return native;
    DKPlaybackSession *s = objc_getAssociatedObject(gDKLastSpeedPlayer, &kDKPBSpeedBinding);
    if (!(s.pressing || s.locked) || s.nativePress || !DKPBCurrentBinding(s)) return native;
    BOOL config = object_isClass(owner) || selector == @selector(longPressSpeed);
    if (config ? (!gDKForwardingGesture || gDKForwardingGesture != s.gesture) : !DKPBMatchesOwner(s, owner))
        return native;
    if (!s.nativeSource) {
        s.nativeSource = DKPBMethodName(owner, selector);
        s.nativeRate = native;
    }
    return s.pressRate;
}

static DKPlaybackSession *DKPBPressBegan(id source, SEL selector, UIGestureRecognizer *gesture) {
    id core = DKFilterObject(source, @selector(speedContainer)) ?:
        DKFilterObject(DKFilterObject(source, @selector(dPlayerSpeed)), @selector(speedContainer));
    id owner = core ?: source;
    id model = DKFilterObject(owner, @selector(model)) ?: DKFilterObject(source, @selector(awemeModel));
    NSString *work = DKVideoQualityAwemeID(model);
    // Pure mode owns its visible page separately from the feed. Prefer the
    // recognizer's video relationship over a last-observed feed sibling.
    UIViewController *page = DKFilterObject(owner, @selector(context));
    if (!DKFilterIsClass(page, @"AFDPureModePageViewController")) page = nil;
    id video = DKFilterObject(page, @selector(awemeVideoController)) ?: DKFilterObject(owner, @selector(playVideoViewController));
    if (!video) video = DKFilterObject(DKFilterObject(owner, @selector(playerProvider)), @selector(playerViewController));
    if (!DKFilterIsClass(video, @"AWEPlayVideoViewController")) video = DKFilterObject(video, @selector(playerViewController));
    if (!page && DKFilterIsClass(video, @"AWEPlayVideoViewController")) page = DKPBCurrentSpeedPage(video, YES);
    BOOL direct = DKFilterIsClass(video, @"AWEPlayVideoViewController") && page.viewIfLoaded.window &&
        page.viewIfLoaded.window == gesture.view.window &&
        [work isEqual:DKVideoQualityAwemeID(DKFilterObject(page, @selector(model)))] &&
        [work isEqual:DKVideoQualityAwemeID(DKFilterObject(video, @selector(model)))];
    DKPlaybackSession *s = !work.length ? nil : (direct ? DKPBSessionForLeaf(video, work, YES) : DKPBCurrentSession(work, YES));
    if (!s || !work.length || DKPBHeld(s.leaf) || (!direct && gesture.view.window != s.leaf.viewIfLoaded.window)) {
        if (DKDiagnosticRecorderIsEnabled())
            DKDiagnosticRecordVideoEvent(@"press_ignored", nil, @{@"gesture": DKPBMethodName(source, selector),
                @"reason": !work.length ? @"未取得手势对应作品" : @"作品、窗口或播放状态不匹配"});
        return nil;
    }
    if (s.pressing || s.nativePress) return nil;
    double rate = [[DKSmartPlaybackEngine shared] pressSpeedForAwemeID:work manualRate:s.manualRate];
    if (!(rate > 0) && !s.ownsRate) return nil;
    double before = s.ownsRate ? s.requested : DKPBSelectedRate(s);
    if (!(before > 0)) before = DKPBReadRate(DKFilterObject(owner, @selector(speedManager)), @selector(currentSpeed));
    if (!(before > 0)) {
        s.failure = @"无法读取长按前的原速";
        [s report:@"press_ignored"];
        return nil;
    }
    if (!s.locked) s.beforePress = before;
    if (!(s.beforeWrite > 0)) s.beforeWrite = s.beforePress;
    s.gesture = gesture;
    s.pressPage = direct && DKFilterIsClass(page, @"AFDPureModePageViewController") ? page : nil;
    s.gestureWindow = gesture.view.window;
    s.pressSize = s.gestureWindow.bounds.size;
    s.pressStart = [gesture locationInView:s.gestureWindow];
    s.gestureSource = DKPBMethodName(source, selector);
    s.pressOwner = owner;
    s.pressRate = rate;
    s.nativeRate = 0;
    s.nativeSource = nil;
    if (!(rate > 0)) {
        // Native long press must be able to override a saved/quick base rate.
        s.nativePress = YES;
        DKPBDetach(s);
        s.sampling = NO;
        s.confirmed = s.requested = 0;
    } else {
        s.pressing = YES;
        DKPBPrepareRate(s, rate, @"长按");
    }
    return s;
}

static BOOL DKPBSlideToLock(DKPlaybackSession *s, UIGestureRecognizer *gesture) {
    UIWindow *window = s.gestureWindow;
    if (!window || gesture.view.window != window || !CGSizeEqualToSize(s.pressSize, window.bounds.size)) return NO;
    CGPoint point = [gesture locationInView:window];
    CGFloat dx = point.x - s.pressStart.x, dy = point.y - s.pressStart.y;
    if (!CGRectContainsPoint(window.bounds, point) || dy < 24 || dy <= fabs(dx)) return NO;
    id lock = DKFilterObject(s.pressOwner, @selector(lockSpeedContainer)) ?: s.pressOwner;
    double threshold = DKPBReadRate(lock, @selector(getTriggerLockDistance));
    double room = CGRectGetMaxY(window.bounds) - s.pressStart.y;
    if (!(threshold >= 24 && threshold <= room * 0.5)) threshold = fmin(96, room * 0.25);
    UIView *hint = DKFilterObject(s.speedView, @selector(bottomTextView));
    return dy >= threshold || ([hint isKindOfClass:UIView.class] && hint.window == window && !hint.hidden &&
        CGRectContainsPoint(CGRectInset([hint convertRect:hint.bounds toView:window], -20, -16), point));
}

static void DKPBClearGesture(DKPlaybackSession *s) {
    s.gesture = nil;
    s.gestureWindow = nil;
    s.nativePress = s.pressing = s.locked = NO;
    s.pressOwner = nil;
    s.pressRate = 0;
    s.beforePress = NAN;
    DKPBUpdateSpeedView(s.speedView);
}

static void DKPBFinishPress(DKPlaybackSession *s, BOOL locked) {
    if (!DKPBCurrentBinding(s)) return;
    s.pressing = NO;
    s.locked = locked;
    if (!s.nativePress) DKPBSetLock(s, locked);
    if (locked) {
        s.gesture = nil;
        s.gestureWindow = nil;
        DKPBSetRate(s.speedManager, @selector(setCurrentSpeed:), s.pressRate);
        [s report:@"press_lock"];
        DKPBUpdateSpeedView(s.speedView);
        return;
    }
    double restore = s.beforePress;
    if (restore > 0 && !DKPBHeld(s.leaf)) {
        if (!s.route || s.requested != restore)
            DKPBPrepareRate(s, restore, @"松手或解锁恢复");
        DKPBCommitRate(s);
    }
    [s report:@"press_release"];
    DKPBClearGesture(s);
    if (!s.ownsRate || DKPBHeld(s.leaf)) {
        // The outer recognizer may still perform its own reset on return.
        // Remove this exact guard on unwind, without scheduling any writes.
        DKPBRateRoute *ending = s.route;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (s.route != ending || s.pressing || s.locked) return;
            DKPBDetach(s);
            [s enableRateSelectionOn:nil];
            [s prepareSpeedRange:0];
            s.beforeWrite = NAN;
        });
    }
}

void DKPBPressOwnerLeaving(id owner, id data) {
    if (!NSThread.isMainThread) return;
    DKPlaybackSession *s = objc_getAssociatedObject(gDKLastSpeedPlayer, &kDKPBSpeedBinding);
    BOOL pureExit = s.pressPage == owner;
    if (pureExit) s.pressPage = nil;
    if (!s.pressOwner || s.writing || (!pureExit && s.pressOwner != owner &&
        s.pressOwner != DKFilterObject(owner, @selector(speedContainer)))) return;
    if (data && [s.workID isEqual:DKVideoQualityAwemeID(data)]) return;
    if (DKPBCurrentBinding(s)) DKPBFinishPress(s, NO);
    else DKPBReleaseSpeed(s.leaf);
}

void DKPBLockChanged(id owner, BOOL locked) {
    if (locked || !NSThread.isMainThread) return;
    DKPlaybackSession *s = objc_getAssociatedObject(gDKLastSpeedPlayer, &kDKPBSpeedBinding);
    if (s.locked && !s.pressing && !s.writing && DKPBMatchesOwner(s, owner))
        DKPBFinishPress(s, NO);
}

void DKPBHandleGesture(id source, SEL selector, UIGestureRecognizer *gesture, IMP original) {
    void (^forward)(void) = ^{ ((void (*)(id, SEL, id))original)(source, selector, gesture); };
    if (!NSThread.isMainThread || ![gesture isKindOfClass:UIGestureRecognizer.class] ||
        gDKForwardingGesture == gesture) {
        forward();
        return;
    }
    UIGestureRecognizerState phase = gesture.state;
    BOOL began = phase == UIGestureRecognizerStateBegan;
    BOOL ending = phase == UIGestureRecognizerStateEnded || phase == UIGestureRecognizerStateCancelled ||
        phase == UIGestureRecognizerStateFailed;
    if ((!began && !ending) || ![DKSmartPlaybackEngine shared].isEnabled) { forward(); return; }
    DKPlaybackSession *s = objc_getAssociatedObject(gDKLastSpeedPlayer, &kDKPBSpeedBinding);
    if (began && s.gesture == gesture) { forward(); return; }
    if (began) s = DKPBPressBegan(source, selector, gesture);
    if (!s || s.gesture != gesture || !DKPBCurrentBinding(s)) {
        forward();
        return;
    }
    BOOL lock = s.locked;
    if (ending && !s.nativePress) {
        if (phase == UIGestureRecognizerStateEnded && DKPBSlideToLock(s, gesture)) lock = !lock;
        // Select the final value before the native lock completion writes 1/2x.
        if (!lock && s.sampling) {
            s.failure = @"长按结束，连续播放区间不足";
            [s report:@"rate_unconfirmed"];
        }
        if (!lock) DKPBPrepareRate(s, s.beforePress, @"松手或解锁恢复");
    }
    UIGestureRecognizer *outer = gDKForwardingGesture;
    gDKForwardingGesture = gesture;
    @try { forward(); }
    @finally { gDKForwardingGesture = outer; }
    if (s.gesture != gesture || !DKPBCurrentBinding(s)) return;
    if (began && s.pressing) {
        id owner = s.pressOwner;
        UIView *view = DKFilterObject(owner, @selector(longPressFastSpeedView));
        BOOL active = s.locked || s.engineTried || DKFilterBool(owner, @selector(isInLongPressFastSpeed)) ||
            DKFilterBool(s.pressPage, @selector(isInLongPressFastSpeed)) ||
            ([view isKindOfClass:UIView.class] && view.window && !view.hidden && view.alpha > 0.01);
        if (!active) {
            s.failure = @"原生手势未进入加速状态";
            [s report:@"press_ignored"];
            DKPBDetach(s);
            [s prepareSpeedRange:0];
            s.requested = 0;
            if (s.ownsRate) {
                DKPBPrepareRate(s, s.beforePress, @"保留长按前的选择");
                s.sampling = YES;
                s.meterStart = CACurrentMediaTime();
                DKPBWake(s);
            } else s.beforeWrite = NAN;
            DKPBClearGesture(s);
        } else if (!DKPBCommitRate(s)) {
            DKPBFinishPress(s, NO);
        }
    } else if (ending) {
        if (s.nativePress) {
            id owner = DKFilterObject(s.pressOwner, @selector(lockSpeedContainer)) ?: s.pressOwner;
            if (DKFilterBool(owner, @selector(isLockSpeed)) ||
                [s.workID isEqual:DKFilterObject(s.speedManager, @selector(isLockedSpeedAwemeID))]) {
                s.ownsRate = NO;
                s.beforeWrite = NAN;
                s.enabledController = nil; // The native lock now owns this setting.
                [s prepareSpeedRange:0];
                DKPBClearGesture(s);
                return;
            }
        }
        DKPBFinishPress(s, lock);
    }
}

static void DKPBObserveRate(DKPlaybackSession *s, double rate) {
    if (s.reported == rate) return;
    s.reported = rate;
    if (!s.requested || s.writing || s.sampling || s.failure || !s.confirmed || DKRateMatches(rate, s.requested))
        return;
    // A different callback invalidates the previous measurement. Never write
    // from a callback, even if the host reports a lower real speed.
    s.confirmed = 0;
    s.sampling = YES;
    s->samples.count = 0;
    s.meterStart = CACurrentMediaTime();
    [DKSmartPlaybackEngine shared].speedControlVerified = NO;
    DKPBWake(s);
}

void DKPBUserSelectedNativeRate(id menu, double rate) {
    if (!NSThread.isMainThread || ![DKSmartPlaybackEngine shared].isEnabled ||
        !isfinite(rate) || rate <= 0 || rate > 10) return;
    NSString *work = DKVideoQualityAwemeID(DKFilterObject(menu, @selector(awemeModel)));
    DKPlaybackSession *s = DKPBCurrentSession(work, YES);
    if (!s) return;
    DKPBDetach(s);
    if (s.markerOwned) DKPBSetLock(s, NO);
    DKPBClearGesture(s);
    s.enabledController = nil; // The native menu enables rate selection itself.
    [s prepareSpeedRange:0];
    s.ownsRate = NO;
    s.manual = s.handled = YES;
    s.manualRate = 0; // Only an explicit DYe quick selection feeds custom memory.
    s.beforeWrite = NAN;
    s.requested = s.confirmed = 0;
    s.measured = s.accepted = s.reported = s.realSpeed = NAN;
    s.engineTried = s.sampling = NO;
    s.failure = s.gestureSource = s.overrideSource = s.callbackSource = nil;
    s.dynamicSpeedFlag = nil;
    s.overrideRate = 0;
    s.rateSource = @"抖音原生菜单";
    s.matched = s.nativeSource = DKPBMethodName(menu, @selector(speedControlModelClick:));
    s.nativeRate = rate;
    [s report:@"rate_native_selection"];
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
    if (state.writing || state.pressing || state.nativePress) return NO;
    if (!manualRate && (state.locked || (!settingsChange && state.handled))) return YES;
    if (state.locked) {
        DKPBSetLock(state, NO);
        DKPBClearGesture(state);
    }
    double rate = manualRate ? [engine clampSpeed:manualRate.doubleValue] : [engine targetSpeedForAwemeID:workID];
    if (!(state.beforeWrite > 0)) state.beforeWrite = DKPBSelectedRate(state);
    if (!(state.beforeWrite > 0)) {
        state.requested = rate;
        state.failure = @"尚未取得当前播放器原速";
        [state report:@"rate_no_readback"];
        return NO;
    }
    state.gestureSource = state.nativeSource = nil;
    state.nativeRate = 0;
    DKPBPrepareRate(state, rate, source);
    BOOL ok = DKPBCommitRate(state);
    if (ok) {
        state.ownsRate = YES;
        state.handled = YES;
        state.manual = manualRate != nil;
        state.manualRate = manualRate ? [engine applyUserSelectedSpeed:rate forAwemeID:workID] : 0;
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
    DKPlaybackSession *binding = objc_getAssociatedObject(self, &kDKPBSpeedBinding);
    if (!binding.pressPage.viewIfLoaded.window && !DKPBCurrentSpeedPage(self, YES) && !gDKAppBackgrounded) {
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

static void DKPBObserveHostRate(AWEPlayVideoViewController *vc, SEL callback, double rate, BOOL synchronous, NSTimeInterval now) {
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
                && objc_getAssociatedObject(live, &kDKPBSpeedBinding) == state &&
                (!state || DKPBCurrentBinding(state)))
                DKPBObserveHostRate(live, callback, rate, NO, now);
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
    if (state && state.decoder == decoder) {
        state.callbackSource = NSStringFromSelector(callback);
        DKPBObserveRate(state, rate);
    }
}

%group DKSmartPlaybackHostRateHooks
%hook AWEPlayVideoViewController
- (void)player:(id)player didChangePlaybackRate:(double)rate {
    %orig;
    DKPBObserveHostRate(self, @selector(player:didChangePlaybackRate:), rate, YES, NSProcessInfo.processInfo.systemUptime);
}
%end
%end

%group DKPBRealRate
%hook AWEPlayVideoViewController
- (void)player:(id)player realSpeedDidChange:(double)rate {
    %orig;
    DKPBObserveHostRate(self, @selector(player:realSpeedDidChange:), rate, YES, NSProcessInfo.processInfo.systemUptime);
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
    DKPBShowPrompt(window, ok ? @"正在核验播放倍速" : @"未确认倍速写入",
                   ok ? @"将对照媒体进度与实际经过时间" : @"作品已切换或播放器尚未就绪");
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
        if (!engine.isProgressMemoryEnabled && !engine.allowsSegments) return;
        UIViewController *vc = slider ? DKPlayInteractionControllerForView(slider) : nil;
        id model = vc ? DKFilterObject(vc, @selector(model)) : DKFeedPagingCurrentAwemeModel();
        if (DKFilterIsLive(model) || DKAwemeIsPhotoPost(model)) return;
        NSString *awemeID = DKVideoQualityAwemeID(model);
        if (!awemeID.length) return;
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
