//
//  DKRefreshRateCoordinator.m
//  DYKiller / Dye
//
//  全局 120Hz（强制高刷）统一协调器。
//  仅使用项目既有的 Objective-C 运行时 Hook（method_setImplementation、原始 IMP 保存与调用）
//  以及既有内置 fishhook，不引入新 Hook 框架；绝不修改签名包内 Info.plist 或只读字典。
//

#import "DKRefreshRateCoordinator.h"
#import "DKDiagnosticRecorder.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "fishhook.h"

#import <CoreFoundation/CoreFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>

#pragma mark - 追踪状态

@interface DKTrackedDisplayLinkState : NSObject
@property (nonatomic) DKDisplayLinkClass linkClass;
@property (nonatomic) BOOL isDyeClient;
@property (nonatomic) DKRefreshRateClient dyeClient;
@property (nonatomic) DKDisplayLinkHostIntent hostIntent;
@property (nonatomic) BOOL overrideApplied;
@property (nonatomic) BOOL invalidated;
@property (nonatomic, copy) NSString *targetClassName;
@property (nonatomic, copy) NSString *selectorName;
@end

@implementation DKTrackedDisplayLinkState
@end

@interface DKRefreshRateAppLinkProxy : NSObject
- (void)onAppRefreshTick:(CADisplayLink *)link;
@end

typedef NS_ENUM(NSInteger, DKHostAdapterStatus) {
    DKHostAdapterNotLoaded = 0,
    DKHostAdapterVerified = 1,
    DKHostAdapterABIMismatch = 2,
};

#pragma mark - 全局状态与锁

static os_unfair_lock gRefreshLock = OS_UNFAIR_LOCK_INIT;
static NSHashTable<CADisplayLink *> *gTrackedLinks = nil;
static char kDKDisplayLinkStateKey;

static _Atomic(bool) gCoordinatorActive = false;
static _Atomic(bool) gEarlyPlistAllow = false;
static _Atomic(int) gActiveTargetFPS = 60;
static _Atomic(int) gCachedHardwareMaxFPS = 60;
static _Atomic(bool) gCachedForegroundActive = true;
static _Atomic(uint64_t) gReconcileGeneration = 0;

static _Atomic(uint64_t) gPlistRuntimeHits = 0;
static _Atomic(uint64_t) gCAAnimAppliedCount = 0;
static _Atomic(uint64_t) gCAAnimSkippedCount = 0;
static _Atomic(uint64_t) gDisplayLinkCreatedCount = 0;
static _Atomic(uint64_t) gDisplayLinkRestoredCount = 0;
static _Atomic(uint64_t) gDisplayLinkHFRAppliedCount = 0;
static _Atomic(uint64_t) gCAAnimHFRAppliedCount = 0;

static BOOL gDiskPlistHasKey = NO;
static BOOL gDiskPlistEnabled = NO;
static NSBundle *gMainBundleRef = nil;
static CFBundleRef gMainCFBundleRef = NULL;
static NSDictionary *gCachedOrigInfoDict = nil;
static NSDictionary *gCachedPatchedInfoDict = nil;

static NSInteger gTestingHardwareMaxFPS = 0;
static NSInteger gTestingForegroundState = -1;

// 独立前台应用级高刷请求时钟（仅在开启 + 前台活跃 + >60Hz 屏幕下运行，零重绘）。
static CADisplayLink *gAppRequestLink = nil;
static DKRefreshRateAppLinkProxy *gAppLinkProxy = nil;

// iOS 18+ UIUpdateLink 前台协同高刷请求（零重绘，动态反射加载，兼容 iOS 14–27）。
static id gUIUpdateLink = nil;
static __weak UIWindowScene *gUIUpdateLinkScene = nil;
static BOOL gUIUpdateLinkSupported = NO;
static BOOL gUIUpdateLinkActive = NO;

// 严格分口径的环形缓冲统计：appRequestLink vs UIUpdateLink vs 真实 UI 动画回调。
// Frame sampling must never wait on display-link registration, object lookup or host intent writes.
static os_unfair_lock gFrameSampleLock = OS_UNFAIR_LOCK_INIT;
static DKRefreshRateRing gAppRequestRing;
static DKRefreshRateRing gUpdateLinkRing;
static DKRefreshRateRing gUIObservedRing;

// 线程局部重入护栏：本协调器内部写入 CADisplayLink / 宿主属性时不覆盖宿主最新意图。
static __thread int tDKRefreshInternalWrite = 0;

// QuartzCore highFrameRateReason SPI 能力与原始 IMP（用于无 Info.plist 声明时解锁 iPhone >60Hz 门限）。
static BOOL gHasDisplayLinkHFRReason = NO;
static BOOL gHasAnimationHFRReason = NO;
static BOOL gAnimationHFRUsesMsgSend = NO;
static SEL gHFRGetSEL = NULL;
static SEL gHFRSetSEL = NULL;
static NSString *gHFRProbeNote = @"未探测";
static uint32_t (*gOrigGetDisplayLinkHFRReason)(id, SEL) = NULL;
static void (*gOrigSetDisplayLinkHFRReason)(id, SEL, uint32_t) = NULL;
static void (*gOrigSetAnimationHFRReason)(id, SEL, uint32_t) = NULL;
static uint32_t (*gOrigGetAnimationHFRReason)(id, SEL) = NULL;

// 宿主入口 ABI 状态（AWEDisplayLinkDegradeManager / AWEProMotionFPSBooster）。
static DKHostAdapterStatus gDegradeStatus = DKHostAdapterNotLoaded;
static DKHostAdapterStatus gBoosterStatus = DKHostAdapterNotLoaded;
static NSString *gDegradeDetail = @"未探测(待开启)";
static NSString *gBoosterDetail = @"未探测(待开启)";
static BOOL gHostDisableDegradeKnown = NO;
static BOOL gHostLatestDisableDegrade = NO;
static BOOL gHostDegradeOverrideApplied = NO;
static NSUInteger gHostProbeRetries = 0;
static dispatch_source_t gBoosterTimer = nil;

// 原始 IMP / 函数指针保存。
static id (*gOrigDisplayLinkWithTarget)(id, SEL, id, SEL) = NULL;
static id (*gOrigScreenDisplayLinkWithTarget)(id, SEL, id, SEL) = NULL;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunguarded-availability-new"
static void (*gOrigSetPreferredFrameRateRange)(id, SEL, CAFrameRateRange) = NULL;
#pragma clang diagnostic pop
static void (*gOrigSetPreferredFramesPerSecond)(id, SEL, NSInteger) = NULL;
static void (*gOrigSetFrameInterval)(id, SEL, NSInteger) = NULL;
static void (*gOrigInvalidateDisplayLink)(id, SEL) = NULL;
static void (*gOrigLayerAddAnimation)(id, SEL, CAAnimation *, NSString *) = NULL;
static id (*gOrigBundleObjectForInfoKey)(id, SEL, NSString *) = NULL;
static NSDictionary * (*gOrigBundleInfoDictionary)(id, SEL) = NULL;
static CFTypeRef (*gOrigCFBundleGetValueForInfoKey)(CFBundleRef, CFStringRef) = NULL;

// 宿主降帧管理器原始 IMP 与探测出的选择器。
static SEL gDegradeSingletonSEL = NULL;
static SEL gDegradeGetterSEL = NULL;
static SEL gDegradeSetterSEL = NULL;
static void (*gOrigSetDisableDegrade)(id, SEL, BOOL) = NULL;
static NSInteger (*gOrigDegradeFPSInt)(id, SEL) = NULL;
static double (*gOrigDegradeFPSDouble)(id, SEL) = NULL;
static float (*gOrigDegradeFPSFloat)(id, SEL) = NULL;

// 宿主 ProMotion Booster 探测出的选择器与参数类型。
static SEL gBoosterSingletonSEL = NULL;
static SEL gBoosterStartSEL = NULL;
static SEL gBoosterStopSEL = NULL;
static SEL gBoosterSetupSEL = NULL;
static SEL gBoosterSetPrefHintSEL = NULL;
static SEL gBoosterUnsetPrefSEL = NULL;
static SEL gBoosterScrollSEL = NULL;
static SEL gBoosterAppearSEL = NULL;
static BOOL gBoosterIsClassMethod = NO;
static BOOL gBoosterUsesClassHintABI = NO;
static BOOL gBoosterSetupDone = NO;
static char gBoosterArg2Type = 0;
static char gBoosterArg3Type = 0;
static uint64_t gBoosterInvokeCount = 0;

static void DKRefreshEnsureHooksInstalled(void);
static void DKRefreshEnsureObserversInstalled(void);
static void DKRefreshApplyAllTrackedLinksOnMain(BOOL active, int hwMaxFPS);
static void DKRefreshReconcileHostAdaptersOnMain(BOOL active, int targetFPS);
static void DKRefreshUpdateAppRequestLinkOnMain(BOOL active, int hwMaxFPS);
static void DKRefreshUpdateUIUpdateLinkOnMain(BOOL active, int hwMaxFPS);
static void DKHookSetDisplayLinkHFRReason(CADisplayLink *self, SEL _cmd, uint32_t reason);
static BOOL DKRefreshVerifyMethod(Class cls, SEL sel, BOOL isClassMethod, unsigned int expectedArgs,
                                  const char * _Nullable allowedRet,
                                  const char * _Nullable allowedArg2,
                                  const char * _Nullable allowedArg3,
                                  char * _Nullable outRet,
                                  char * _Nullable outArg2,
                                  char * _Nullable outArg3);

#pragma mark - 屏幕能力与前后台状态

static UIScreen *DKRefreshResolveScreenOnMain(UIScreen * _Nullable hint) {
    if (hint) return hint;
    if (@available(iOS 13.0, *)) {
        UIApplication *app = UIApplication.sharedApplication;
        UIWindowScene *fallbackScene = nil;
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            UIWindowScene *ws = (UIWindowScene *)scene;
            if (ws.activationState == UISceneActivationStateForegroundActive) {
                return ws.screen ?: UIScreen.mainScreen;
            }
            if (!fallbackScene && ws.activationState == UISceneActivationStateForegroundInactive) {
                fallbackScene = ws;
            }
        }
        if (fallbackScene.screen) return fallbackScene.screen;
    }
    return UIScreen.mainScreen;
}

static BOOL DKRefreshResolveForegroundActiveOnMain(void) {
    if (gTestingForegroundState >= 0) return gTestingForegroundState != 0;
    UIApplication *app = UIApplication.sharedApplication;
    if (!app) return YES;
    return app.applicationState == UIApplicationStateActive;
}

static int DKRefreshQueryHardwareMaxFPSOnMain(UIScreen * _Nullable screen) {
    if (gTestingHardwareMaxFPS > 0) return (int)gTestingHardwareMaxFPS;
    UIScreen *resolved = DKRefreshResolveScreenOnMain(screen);
    NSInteger fps = resolved ? resolved.maximumFramesPerSecond : 60;
    return (int)(fps > 0 ? fps : 60);
}

NSInteger DKRefreshRateHardwareMaxFPS(UIScreen * _Nullable screen) {
    if (gTestingHardwareMaxFPS > 0) return gTestingHardwareMaxFPS;
    if (NSThread.isMainThread) {
        int fps = DKRefreshQueryHardwareMaxFPSOnMain(screen);
        if (!screen) atomic_store_explicit(&gCachedHardwareMaxFPS, fps, memory_order_release);
        return fps;
    }
    int cached = atomic_load_explicit(&gCachedHardwareMaxFPS, memory_order_acquire);
    return cached > 0 ? cached : 60;
}

BOOL DKRefreshRateDeviceSupportsHighRefresh(void) {
    return DKRefreshRateSupportsHighRefresh((int)DKRefreshRateHardwareMaxFPS(nil)) != 0;
}

BOOL DKRefreshRateIsActive(void) {
    return atomic_load_explicit(&gCoordinatorActive, memory_order_acquire) ? YES : NO;
}

#pragma mark - 底层 CADisplayLink 写入与意图恢复

static void DKRefreshProbeDisplayLinkHFRClass(Class cls) {
    if (gHasDisplayLinkHFRReason || !cls || !gHFRGetSEL || !gHFRSetSEL) return;
    if (![cls instancesRespondToSelector:gHFRGetSEL] || ![cls instancesRespondToSelector:gHFRSetSEL]) {
        gHFRProbeNote = [NSString stringWithFormat:@"%@(未响应)", NSStringFromClass(cls)];
        return;
    }
    char getRet = 0, setArg = 0;
    BOOL okGet = DKRefreshVerifyMethod(cls, gHFRGetSEL, NO, 2, "IiQqLl", NULL, NULL, &getRet, NULL, NULL);
    BOOL okSet = DKRefreshVerifyMethod(cls, gHFRSetSEL, NO, 3, "v", "IiQqLl", NULL, NULL, &setArg, NULL);
    if (okGet && okSet) {
        Method getM = class_getInstanceMethod(cls, gHFRGetSEL);
        Method setM = class_getInstanceMethod(cls, gHFRSetSEL);
        if (getM && setM) {
            gOrigGetDisplayLinkHFRReason = (uint32_t (*)(id, SEL))method_getImplementation(getM);
            gOrigSetDisplayLinkHFRReason = (void (*)(id, SEL, uint32_t))method_setImplementation(
                setM, (IMP)DKHookSetDisplayLinkHFRReason);
            gHasDisplayLinkHFRReason = YES;
            gHFRProbeNote = [NSString stringWithFormat:@"%@(get=%c set=%c)", NSStringFromClass(cls), getRet, setArg];
            return;
        }
    }
    Method gm = class_getInstanceMethod(cls, gHFRGetSEL);
    Method sm = class_getInstanceMethod(cls, gHFRSetSEL);
    gHFRProbeNote = [NSString stringWithFormat:@"%@(ABI不匹配 get=%s set=%s)",
                     NSStringFromClass(cls),
                     gm ? (method_getTypeEncoding(gm) ?: "?") : "null",
                     sm ? (method_getTypeEncoding(sm) ?: "?") : "null"];
}

static void DKRefreshWriteRangeDirect(CADisplayLink *link, DKRefreshRange r, int hwMaxFPS) {
    if (!link) return;
    if (!gHasDisplayLinkHFRReason) {
        if (@available(iOS 15.0, *)) {
            DKRefreshProbeDisplayLinkHFRClass(object_getClass(link));
        }
    }
    tDKRefreshInternalWrite++;
    if (@available(iOS 15.0, *)) {
        BOOL wantHighRefresh = !DKRefreshRateRangeIsDefault(r)
            && r.maximum > 60.0f && DKRefreshRateSupportsHighRefresh(hwMaxFPS);
        BOOL reasonAlreadySet = wantHighRefresh && gHasDisplayLinkHFRReason
            && gOrigGetDisplayLinkHFRReason
            && (gOrigGetDisplayLinkHFRReason(link, gHFRGetSEL) == kDKHighFrameRateReasonUIKit);
        if (wantHighRefresh && !reasonAlreadySet && gHasDisplayLinkHFRReason && gOrigSetDisplayLinkHFRReason) {
            gOrigSetDisplayLinkHFRReason(link, gHFRSetSEL, kDKHighFrameRateReasonUIKit);
            atomic_fetch_add_explicit(&gDisplayLinkHFRAppliedCount, 1, memory_order_relaxed);
        }
        CAFrameRateRange ca = DKRefreshRateRangeIsDefault(r)
            ? CAFrameRateRangeDefault
            : CAFrameRateRangeMake(r.minimum, r.maximum, r.preferred);
        CAFrameRateRange cur = link.preferredFrameRateRange;
        if (!CAFrameRateRangeIsEqualToRange(cur, ca)) {
            if (gOrigSetPreferredFrameRateRange) {
                gOrigSetPreferredFrameRateRange(link, @selector(setPreferredFrameRateRange:), ca);
            } else {
                link.preferredFrameRateRange = ca;
            }
            if (wantHighRefresh && gHasDisplayLinkHFRReason && gOrigSetDisplayLinkHFRReason
                && gOrigGetDisplayLinkHFRReason
                && gOrigGetDisplayLinkHFRReason(link, gHFRGetSEL) != kDKHighFrameRateReasonUIKit) {
                gOrigSetDisplayLinkHFRReason(link, gHFRSetSEL, kDKHighFrameRateReasonUIKit);
            }
        }
    } else {
        NSInteger fps = DKRefreshRateRangeIsDefault(r) ? 0 : (NSInteger)lroundf(r.preferred);
        if (fps > hwMaxFPS) fps = hwMaxFPS;
        if (gOrigSetPreferredFramesPerSecond) {
            gOrigSetPreferredFramesPerSecond(link, @selector(setPreferredFramesPerSecond:), fps);
        } else {
            link.preferredFramesPerSecond = fps;
        }
    }
    tDKRefreshInternalWrite--;
}

static void DKRefreshRestoreHostIntentDirect(CADisplayLink *link, DKDisplayLinkHostIntent intent, int hwMaxFPS) {
    if (!link) return;
    tDKRefreshInternalWrite++;
    if (@available(iOS 15.0, *)) {
        if (gHasDisplayLinkHFRReason && gOrigSetDisplayLinkHFRReason) {
            uint32_t origReason = intent.hasHighFrameRateReason ? intent.highFrameRateReason : 0u;
            gOrigSetDisplayLinkHFRReason(link, gHFRSetSEL, origReason);
        }
    }
    switch (intent.kind) {
        case DKDisplayLinkIntentDefault:
            if (@available(iOS 15.0, *)) {
                if (gOrigSetPreferredFrameRateRange) {
                    gOrigSetPreferredFrameRateRange(link, @selector(setPreferredFrameRateRange:), CAFrameRateRangeDefault);
                } else {
                    link.preferredFrameRateRange = CAFrameRateRangeDefault;
                }
            } else {
                if (gOrigSetPreferredFramesPerSecond) {
                    gOrigSetPreferredFramesPerSecond(link, @selector(setPreferredFramesPerSecond:), 0);
                } else {
                    link.preferredFramesPerSecond = 0;
                }
            }
            break;
        case DKDisplayLinkIntentRange:
            if (@available(iOS 15.0, *)) {
                DKRefreshRange safe = DKRefreshRateClampRange(intent.range.minimum, intent.range.maximum,
                                                              intent.range.preferred, hwMaxFPS);
                CAFrameRateRange ca = DKRefreshRateRangeIsDefault(safe)
                    ? CAFrameRateRangeDefault
                    : CAFrameRateRangeMake(safe.minimum, safe.maximum, safe.preferred);
                if (gOrigSetPreferredFrameRateRange) {
                    gOrigSetPreferredFrameRateRange(link, @selector(setPreferredFrameRateRange:), ca);
                } else {
                    link.preferredFrameRateRange = ca;
                }
            } else {
                NSInteger fps = (NSInteger)lroundf(intent.range.preferred);
                if (gOrigSetPreferredFramesPerSecond) {
                    gOrigSetPreferredFramesPerSecond(link, @selector(setPreferredFramesPerSecond:), fps);
                } else {
                    link.preferredFramesPerSecond = fps;
                }
            }
            break;
        case DKDisplayLinkIntentScalarFPS: {
            NSInteger fps = (NSInteger)intent.preferredFPS;
            if (gOrigSetPreferredFramesPerSecond) {
                gOrigSetPreferredFramesPerSecond(link, @selector(setPreferredFramesPerSecond:), fps);
            } else {
                link.preferredFramesPerSecond = fps;
            }
            break;
        }
        case DKDisplayLinkIntentFrameInterval: {
            NSInteger interval = (NSInteger)intent.frameInterval;
            if (gOrigSetFrameInterval) {
                gOrigSetFrameInterval(link, @selector(setFrameInterval:), interval);
            } else {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
                link.frameInterval = interval;
#pragma clang diagnostic pop
            }
            break;
        }
    }
    tDKRefreshInternalWrite--;
}

static DKTrackedDisplayLinkState *DKRefreshRegisterLinkLocked(CADisplayLink *link,
                                                              const char * _Nullable targetClass,
                                                              const char * _Nullable selectorName,
                                                              BOOL createIfMissing) {
    if (!link) return nil;
    DKTrackedDisplayLinkState *state = objc_getAssociatedObject(link, &kDKDisplayLinkStateKey);
    if (state) return state;
    if (!createIfMissing) return nil;

    state = [DKTrackedDisplayLinkState new];
    state.linkClass = DKRefreshRateClassifyDisplayLink(targetClass, selectorName);
    DKDisplayLinkHostIntent initIntent = DKDisplayLinkIntentDefaultValue();
    if (gHasDisplayLinkHFRReason && gOrigGetDisplayLinkHFRReason) {
        DKDisplayLinkIntentRecordReason(&initIntent, gOrigGetDisplayLinkHFRReason(link, gHFRGetSEL));
    }
    state.hostIntent = initIntent;
    state.targetClassName = targetClass ? [NSString stringWithUTF8String:targetClass] : @"<unknown>";
    state.selectorName = selectorName ? [NSString stringWithUTF8String:selectorName] : @"<unknown>";
    objc_setAssociatedObject(link, &kDKDisplayLinkStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!gTrackedLinks) {
        gTrackedLinks = [NSHashTable hashTableWithOptions:(NSHashTableWeakMemory | NSHashTableObjectPointerPersonality)];
    }
    [gTrackedLinks addObject:link];
    return state;
}

static void DKRefreshOnLinkCreated(CADisplayLink *link, id target, SEL sel) {
    if (!link) return;
    atomic_fetch_add_explicit(&gDisplayLinkCreatedCount, 1, memory_order_relaxed);
    const char *clsName = target ? object_getClassName(target) : "";
    const char *selName = sel ? sel_getName(sel) : "";

    BOOL shouldOverride = NO;
    int targetFPS = 60;
    int hwMax = 60;
    os_unfair_lock_lock(&gRefreshLock);
    DKTrackedDisplayLinkState *state = DKRefreshRegisterLinkLocked(link, clsName, selName, YES);
    if (state && !state.invalidated && state.linkClass == DKDisplayLinkClassUIEligible) {
        if (atomic_load_explicit(&gCoordinatorActive, memory_order_acquire)) {
            hwMax = atomic_load_explicit(&gCachedHardwareMaxFPS, memory_order_acquire);
            targetFPS = atomic_load_explicit(&gActiveTargetFPS, memory_order_acquire);
            if (DKRefreshRateSupportsHighRefresh(hwMax)) {
                state.overrideApplied = YES;
                shouldOverride = YES;
            }
        }
    }
    os_unfair_lock_unlock(&gRefreshLock);

    if (shouldOverride) {
        DKRefreshRange r = DKRefreshRateClampRange((float)targetFPS, (float)targetFPS, (float)targetFPS, hwMax);
        DKRefreshWriteRangeDirect(link, r, hwMax);
    }
}

#pragma mark - CADisplayLink / UIScreen Hook 实现

static id DKHookDisplayLinkWithTarget(id self, SEL _cmd, id target, SEL sel) {
    CADisplayLink *link = gOrigDisplayLinkWithTarget ? gOrigDisplayLinkWithTarget(self, _cmd, target, sel) : nil;
    if (link) DKRefreshOnLinkCreated(link, target, sel);
    return link;
}

static id DKHookScreenDisplayLinkWithTarget(id self, SEL _cmd, id target, SEL sel) {
    CADisplayLink *link = gOrigScreenDisplayLinkWithTarget ? gOrigScreenDisplayLinkWithTarget(self, _cmd, target, sel) : nil;
    if (link) DKRefreshOnLinkCreated(link, target, sel);
    return link;
}

static API_AVAILABLE(ios(15.0)) void DKHookSetPreferredFrameRateRange(CADisplayLink *self, SEL _cmd, CAFrameRateRange range) {
    if (tDKRefreshInternalWrite > 0) {
        if (gOrigSetPreferredFrameRateRange) gOrigSetPreferredFrameRateRange(self, _cmd, range);
        return;
    }

    BOOL overrideNow = NO;
    int targetFPS = 60;
    int hwMax = 60;
    os_unfair_lock_lock(&gRefreshLock);
    DKTrackedDisplayLinkState *state = DKRefreshRegisterLinkLocked(self, NULL, NULL, YES);
    if (state && !state.invalidated) {
        DKDisplayLinkHostIntent intent = state.hostIntent;
        DKRefreshRange rec = { range.minimum, range.maximum, range.preferred };
        DKDisplayLinkIntentRecordRange(&intent, rec);
        state.hostIntent = intent;

        if (state.linkClass == DKDisplayLinkClassUIEligible
            && atomic_load_explicit(&gCoordinatorActive, memory_order_acquire)) {
            hwMax = atomic_load_explicit(&gCachedHardwareMaxFPS, memory_order_acquire);
            targetFPS = atomic_load_explicit(&gActiveTargetFPS, memory_order_acquire);
            if (DKRefreshRateSupportsHighRefresh(hwMax)) {
                state.overrideApplied = YES;
                overrideNow = YES;
            }
        }
    }
    os_unfair_lock_unlock(&gRefreshLock);

    if (overrideNow) {
        DKRefreshRange r = DKRefreshRateClampRange((float)targetFPS, (float)targetFPS, (float)targetFPS, hwMax);
        DKRefreshWriteRangeDirect(self, r, hwMax);
        return;
    }
    if (gOrigSetPreferredFrameRateRange) {
        tDKRefreshInternalWrite++;
        gOrigSetPreferredFrameRateRange(self, _cmd, range);
        tDKRefreshInternalWrite--;
    }
}

static void DKHookSetPreferredFramesPerSecond(CADisplayLink *self, SEL _cmd, NSInteger fps) {
    if (tDKRefreshInternalWrite > 0) {
        if (gOrigSetPreferredFramesPerSecond) gOrigSetPreferredFramesPerSecond(self, _cmd, fps);
        return;
    }

    BOOL overrideNow = NO;
    int targetFPS = 60;
    int hwMax = 60;
    os_unfair_lock_lock(&gRefreshLock);
    DKTrackedDisplayLinkState *state = DKRefreshRegisterLinkLocked(self, NULL, NULL, YES);
    if (state && !state.invalidated) {
        DKDisplayLinkHostIntent intent = state.hostIntent;
        DKDisplayLinkIntentRecordScalar(&intent, (int64_t)fps);
        state.hostIntent = intent;

        if (state.linkClass == DKDisplayLinkClassUIEligible
            && atomic_load_explicit(&gCoordinatorActive, memory_order_acquire)) {
            hwMax = atomic_load_explicit(&gCachedHardwareMaxFPS, memory_order_acquire);
            targetFPS = atomic_load_explicit(&gActiveTargetFPS, memory_order_acquire);
            if (DKRefreshRateSupportsHighRefresh(hwMax)) {
                state.overrideApplied = YES;
                overrideNow = YES;
            }
        }
    }
    os_unfair_lock_unlock(&gRefreshLock);

    if (overrideNow) {
        DKRefreshRange r = DKRefreshRateClampRange((float)targetFPS, (float)targetFPS, (float)targetFPS, hwMax);
        DKRefreshWriteRangeDirect(self, r, hwMax);
        return;
    }
    if (gOrigSetPreferredFramesPerSecond) {
        tDKRefreshInternalWrite++;
        gOrigSetPreferredFramesPerSecond(self, _cmd, fps);
        tDKRefreshInternalWrite--;
    }
}

static void DKHookSetFrameInterval(CADisplayLink *self, SEL _cmd, NSInteger interval) {
    if (tDKRefreshInternalWrite > 0) {
        if (gOrigSetFrameInterval) gOrigSetFrameInterval(self, _cmd, interval);
        return;
    }

    BOOL overrideNow = NO;
    int targetFPS = 60;
    int hwMax = 60;
    os_unfair_lock_lock(&gRefreshLock);
    DKTrackedDisplayLinkState *state = DKRefreshRegisterLinkLocked(self, NULL, NULL, YES);
    if (state && !state.invalidated) {
        DKDisplayLinkHostIntent intent = state.hostIntent;
        DKDisplayLinkIntentRecordInterval(&intent, (int64_t)interval);
        state.hostIntent = intent;

        if (state.linkClass == DKDisplayLinkClassUIEligible
            && atomic_load_explicit(&gCoordinatorActive, memory_order_acquire)) {
            hwMax = atomic_load_explicit(&gCachedHardwareMaxFPS, memory_order_acquire);
            targetFPS = atomic_load_explicit(&gActiveTargetFPS, memory_order_acquire);
            if (DKRefreshRateSupportsHighRefresh(hwMax)) {
                state.overrideApplied = YES;
                overrideNow = YES;
            }
        }
    }
    os_unfair_lock_unlock(&gRefreshLock);

    if (overrideNow) {
        DKRefreshRange r = DKRefreshRateClampRange((float)targetFPS, (float)targetFPS, (float)targetFPS, hwMax);
        DKRefreshWriteRangeDirect(self, r, hwMax);
        return;
    }
    if (gOrigSetFrameInterval) {
        tDKRefreshInternalWrite++;
        gOrigSetFrameInterval(self, _cmd, interval);
        tDKRefreshInternalWrite--;
    }
}

static void DKHookSetDisplayLinkHFRReason(CADisplayLink *self, SEL _cmd, uint32_t reason) {
    if (tDKRefreshInternalWrite > 0) {
        if (gOrigSetDisplayLinkHFRReason) gOrigSetDisplayLinkHFRReason(self, _cmd, reason);
        return;
    }

    BOOL overrideNow = NO;
    os_unfair_lock_lock(&gRefreshLock);
    DKTrackedDisplayLinkState *state = DKRefreshRegisterLinkLocked(self, NULL, NULL, YES);
    if (state && !state.invalidated) {
        DKDisplayLinkHostIntent intent = state.hostIntent;
        DKDisplayLinkIntentRecordReason(&intent, reason);
        state.hostIntent = intent;

        if (state.linkClass == DKDisplayLinkClassUIEligible
            && atomic_load_explicit(&gCoordinatorActive, memory_order_acquire)) {
            int hwMax = atomic_load_explicit(&gCachedHardwareMaxFPS, memory_order_acquire);
            if (DKRefreshRateSupportsHighRefresh(hwMax)) {
                state.overrideApplied = YES;
                overrideNow = YES;
            }
        }
    }
    os_unfair_lock_unlock(&gRefreshLock);

    if (overrideNow && gOrigSetDisplayLinkHFRReason) {
        tDKRefreshInternalWrite++;
        gOrigSetDisplayLinkHFRReason(self, _cmd, kDKHighFrameRateReasonUIKit);
        tDKRefreshInternalWrite--;
        return;
    }
    if (gOrigSetDisplayLinkHFRReason) {
        tDKRefreshInternalWrite++;
        gOrigSetDisplayLinkHFRReason(self, _cmd, reason);
        tDKRefreshInternalWrite--;
    }
}

static void DKHookInvalidateDisplayLink(CADisplayLink *self, SEL _cmd) {
    // 将关联状态对象移出 os_unfair_lock 后再释放，彻底杜绝释放链路重入 CADisplayLink Hook 引发递归锁死。
    os_unfair_lock_lock(&gRefreshLock);
    __attribute__((objc_precise_lifetime)) DKTrackedDisplayLinkState *state = objc_getAssociatedObject(self, &kDKDisplayLinkStateKey);
    if (state) {
        state.invalidated = YES;
        state.overrideApplied = NO;
    }
    [gTrackedLinks removeObject:self];
    objc_setAssociatedObject(self, &kDKDisplayLinkStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    os_unfair_lock_unlock(&gRefreshLock);

    if (gOrigInvalidateDisplayLink) gOrigInvalidateDisplayLink(self, _cmd);
}

#pragma mark - CALayer 动画高刷协调

static BOOL DKRefreshIsExcludedMediaLayer(CALayer *layer) {
    static Class sExcluded[5];
    static NSUInteger sExcludedCount = 0;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray<NSString *> *names = @[
            @"AVPlayerLayer",
            @"AVSampleBufferDisplayLayer",
            @"AVCaptureVideoPreviewLayer",
            @"CAMetalLayer",
            @"CAEAGLLayer",
        ];
        for (NSString *name in names) {
            Class cls = NSClassFromString(name);
            if (cls && sExcludedCount < 5) sExcluded[sExcludedCount++] = cls;
        }
    });
    for (NSUInteger i = 0; i < sExcludedCount; i++) {
        if ([layer isKindOfClass:sExcluded[i]]) return YES;
    }
    return NO;
}

static double DKRefreshEffectiveAnimationDuration(CAAnimation *anim) {
    if (!anim) return 0.0;
    double dur = anim.duration;
    if (isfinite(dur) && dur > 0.001) return dur;
    if ([anim isKindOfClass:CASpringAnimation.class]) {
        double settle = ((CASpringAnimation *)anim).settlingDuration;
        if (isfinite(settle) && settle > 0.001) return settle;
    }
    if (![CATransaction disableActions]) {
        double txDur = [CATransaction animationDuration];
        if (isfinite(txDur) && txDur > 0.001) return txDur;
    }
    return dur;
}

static void DKHookLayerAddAnimation(CALayer *self, SEL _cmd, CAAnimation *anim, NSString *key) {
    if (!anim || !atomic_load_explicit(&gCoordinatorActive, memory_order_acquire)) {
        if (gOrigLayerAddAnimation) gOrigLayerAddAnimation(self, _cmd, anim, key);
        return;
    }
    if (@available(iOS 15.0, *)) {
        if (DKRefreshIsExcludedMediaLayer(self)
            || !DKRefreshRateShouldApplyToAnimation(DKRefreshEffectiveAnimationDuration(anim), anim.repeatCount, 0)) {
            atomic_fetch_add_explicit(&gCAAnimSkippedCount, 1, memory_order_relaxed);
            if (gOrigLayerAddAnimation) gOrigLayerAddAnimation(self, _cmd, anim, key);
            return;
        }
        int hwMax = atomic_load_explicit(&gCachedHardwareMaxFPS, memory_order_acquire);
        int targetFPS = atomic_load_explicit(&gActiveTargetFPS, memory_order_acquire);
        if (DKRefreshRateSupportsHighRefresh(hwMax)) {
            DKRefreshRange r = DKRefreshRateClampRange((float)targetFPS, (float)targetFPS, (float)targetFPS, hwMax);
            CAFrameRateRange wantRange = CAFrameRateRangeMake(r.minimum, r.maximum, r.preferred);
            BOOL rangeSatisfied = CAFrameRateRangeIsEqualToRange(anim.preferredFrameRateRange, wantRange);
            BOOL hfrSatisfied = !gHasAnimationHFRReason
                || (gOrigGetAnimationHFRReason && gOrigGetAnimationHFRReason(anim, gHFRGetSEL) != 0u);
            if (rangeSatisfied && hfrSatisfied) {
                if (gOrigLayerAddAnimation) gOrigLayerAddAnimation(self, _cmd, anim, key);
                return;
            }
            CAAnimation *patched = [anim copy];
            if (patched) {
                if (gHasAnimationHFRReason) {
                    if (gOrigSetAnimationHFRReason) {
                        gOrigSetAnimationHFRReason(patched, gHFRSetSEL, kDKHighFrameRateReasonUIKit);
                        atomic_fetch_add_explicit(&gCAAnimHFRAppliedCount, 1, memory_order_relaxed);
                    } else if (gAnimationHFRUsesMsgSend && [patched respondsToSelector:gHFRSetSEL]) {
                        ((void (*)(id, SEL, uint32_t))objc_msgSend)(patched, gHFRSetSEL, kDKHighFrameRateReasonUIKit);
                        atomic_fetch_add_explicit(&gCAAnimHFRAppliedCount, 1, memory_order_relaxed);
                    }
                }
                patched.preferredFrameRateRange = wantRange;
                atomic_fetch_add_explicit(&gCAAnimAppliedCount, 1, memory_order_relaxed);
                if (gOrigLayerAddAnimation) gOrigLayerAddAnimation(self, _cmd, patched, key);
                return;
            }
        }
    }
    if (gOrigLayerAddAnimation) gOrigLayerAddAnimation(self, _cmd, anim, key);
}

#pragma mark - ProMotion Info.plist 作用域读取协调

static BOOL DKRefreshAllowPlistOverride(void) {
    return atomic_load_explicit(&gCoordinatorActive, memory_order_acquire)
        || atomic_load_explicit(&gEarlyPlistAllow, memory_order_acquire);
}

static id DKHookBundleObjectForInfoKey(NSBundle *self, SEL _cmd, NSString *key) {
    if (DKRefreshAllowPlistOverride()
        && self == gMainBundleRef
        && key && [key isEqualToString:@"CADisableMinimumFrameDurationOnPhone"]) {
        atomic_fetch_add_explicit(&gPlistRuntimeHits, 1, memory_order_relaxed);
        return @YES;
    }
    return gOrigBundleObjectForInfoKey ? gOrigBundleObjectForInfoKey(self, _cmd, key) : nil;
}

static NSDictionary *DKHookBundleInfoDictionary(NSBundle *self, SEL _cmd) {
    NSDictionary *orig = gOrigBundleInfoDictionary ? gOrigBundleInfoDictionary(self, _cmd) : nil;
    if (!orig || self != gMainBundleRef || !DKRefreshAllowPlistOverride()) {
        return orig;
    }
    id existing = orig[@"CADisableMinimumFrameDurationOnPhone"];
    if ([existing respondsToSelector:@selector(boolValue)] && [existing boolValue]) {
        return orig;
    }
    atomic_fetch_add_explicit(&gPlistRuntimeHits, 1, memory_order_relaxed);
    NSDictionary *patched = nil;
    os_unfair_lock_lock(&gRefreshLock);
    if (gCachedOrigInfoDict == orig) {
        patched = gCachedPatchedInfoDict;
    }
    os_unfair_lock_unlock(&gRefreshLock);
    if (!patched) {
        NSMutableDictionary *copy = [orig mutableCopy];
        copy[@"CADisableMinimumFrameDurationOnPhone"] = @YES;
        NSDictionary *built = [copy copy];
        // Keep both old values alive until after the critical section, even under ARC optimization.
        os_unfair_lock_lock(&gRefreshLock);
        __attribute__((objc_precise_lifetime)) NSDictionary *oldOrig = gCachedOrigInfoDict;
        __attribute__((objc_precise_lifetime)) NSDictionary *oldPatched = gCachedPatchedInfoDict;
        gCachedOrigInfoDict = orig;
        gCachedPatchedInfoDict = built;
        patched = built;
        os_unfair_lock_unlock(&gRefreshLock);
        (void)oldOrig;
        (void)oldPatched;
    }
    return patched;
}

static CFTypeRef DKHookCFBundleGetValueForInfoKey(CFBundleRef bundle, CFStringRef key) {
    if (DKRefreshAllowPlistOverride()
        && bundle && bundle == gMainCFBundleRef
        && key && CFEqual(key, CFSTR("CADisableMinimumFrameDurationOnPhone"))) {
        atomic_fetch_add_explicit(&gPlistRuntimeHits, 1, memory_order_relaxed);
        return kCFBooleanTrue;
    }
    return gOrigCFBundleGetValueForInfoKey ? gOrigCFBundleGetValueForInfoKey(bundle, key) : NULL;
}

#pragma mark - 宿主 ABI 验证与入口协调（AWEDisplayLinkDegradeManager / AWEProMotionFPSBooster）

static char DKRefreshStripTypeEncoding(const char *enc) {
    if (!enc) return 0;
    while (*enc == 'r' || *enc == 'n' || *enc == 'N' || *enc == 'o'
           || *enc == 'O' || *enc == 'R' || *enc == 'V') {
        enc++;
    }
    return *enc;
}

static BOOL DKRefreshTypeAllowed(char typeChar, const char * _Nullable allowed) {
    if (!allowed) return YES;
    return typeChar != 0 && strchr(allowed, typeChar) != NULL;
}

static BOOL DKRefreshVerifyMethod(Class cls, SEL sel, BOOL isClassMethod, unsigned int expectedArgs,
                                  const char * _Nullable allowedRet,
                                  const char * _Nullable allowedArg2,
                                  const char * _Nullable allowedArg3,
                                  char * _Nullable outRet,
                                  char * _Nullable outArg2,
                                  char * _Nullable outArg3) {
    if (!cls || !sel) return NO;
    Method m = isClassMethod ? class_getClassMethod(cls, sel) : class_getInstanceMethod(cls, sel);
    if (!m || method_getNumberOfArguments(m) != expectedArgs) return NO;

    char retBuf[32] = {0};
    method_getReturnType(m, retBuf, sizeof(retBuf));
    char retChar = DKRefreshStripTypeEncoding(retBuf);
    if (!DKRefreshTypeAllowed(retChar, allowedRet)) return NO;
    if (outRet) *outRet = retChar;

    if (expectedArgs >= 3) {
        char argBuf[32] = {0};
        method_getArgumentType(m, 2, argBuf, sizeof(argBuf));
        char argChar = DKRefreshStripTypeEncoding(argBuf);
        if (!DKRefreshTypeAllowed(argChar, allowedArg2)) return NO;
        if (outArg2) *outArg2 = argChar;
    }
    if (expectedArgs >= 4) {
        char argBuf[32] = {0};
        method_getArgumentType(m, 3, argBuf, sizeof(argBuf));
        char argChar = DKRefreshStripTypeEncoding(argBuf);
        if (!DKRefreshTypeAllowed(argChar, allowedArg3)) return NO;
        if (outArg3) *outArg3 = argChar;
    }
    return YES;
}

static void DKHookHostSetDisableDegrade(id self, SEL _cmd, BOOL disable) {
    if (tDKRefreshInternalWrite == 0) {
        os_unfair_lock_lock(&gRefreshLock);
        gHostLatestDisableDegrade = disable;
        gHostDisableDegradeKnown = YES;
        os_unfair_lock_unlock(&gRefreshLock);

        if (atomic_load_explicit(&gCoordinatorActive, memory_order_acquire)) {
            if (gOrigSetDisableDegrade) gOrigSetDisableDegrade(self, _cmd, YES);
            return;
        }
    }
    if (gOrigSetDisableDegrade) gOrigSetDisableDegrade(self, _cmd, disable);
}

static NSInteger DKHookHostDegradeFPSInt(id self, SEL _cmd) {
    if (atomic_load_explicit(&gCoordinatorActive, memory_order_acquire)) {
        return (NSInteger)atomic_load_explicit(&gActiveTargetFPS, memory_order_acquire);
    }
    return gOrigDegradeFPSInt ? gOrigDegradeFPSInt(self, _cmd) : 60;
}

static double DKHookHostDegradeFPSDouble(id self, SEL _cmd) {
    if (atomic_load_explicit(&gCoordinatorActive, memory_order_acquire)) {
        return (double)atomic_load_explicit(&gActiveTargetFPS, memory_order_acquire);
    }
    return gOrigDegradeFPSDouble ? gOrigDegradeFPSDouble(self, _cmd) : 60.0;
}

static float DKHookHostDegradeFPSFloat(id self, SEL _cmd) {
    if (atomic_load_explicit(&gCoordinatorActive, memory_order_acquire)) {
        return (float)atomic_load_explicit(&gActiveTargetFPS, memory_order_acquire);
    }
    return gOrigDegradeFPSFloat ? gOrigDegradeFPSFloat(self, _cmd) : 60.0f;
}

static void DKRefreshProbeDegradeManagerOnMain(void) {
    if (gDegradeStatus == DKHostAdapterVerified || gDegradeStatus == DKHostAdapterABIMismatch) return;
    Class cls = NSClassFromString(@"AWEDisplayLinkDegradeManager");
    if (!cls) {
        gDegradeStatus = DKHostAdapterNotLoaded;
        gDegradeDetail = @"类未加载";
        return;
    }

    SEL singletonCandidates[] = { NSSelectorFromString(@"sharedInstance"), NSSelectorFromString(@"sharedManager") };
    SEL foundSingleton = NULL;
    for (size_t i = 0; i < sizeof(singletonCandidates) / sizeof(singletonCandidates[0]); i++) {
        if (DKRefreshVerifyMethod(cls, singletonCandidates[i], YES, 2, "@", NULL, NULL, NULL, NULL, NULL)) {
            foundSingleton = singletonCandidates[i];
            break;
        }
    }

    SEL getter = NSSelectorFromString(@"disableDegradeOperation");
    SEL setter = NSSelectorFromString(@"setDisableDegradeOperation:");
    BOOL hasGetter = DKRefreshVerifyMethod(cls, getter, NO, 2, "BcqiI", NULL, NULL, NULL, NULL, NULL);
    BOOL hasSetter = DKRefreshVerifyMethod(cls, setter, NO, 3, "v", "BcqiI", NULL, NULL, NULL, NULL);

    SEL fpsSEL = NSSelectorFromString(@"degradeFPS");
    char fpsRet = 0;
    BOOL hasFPS = DKRefreshVerifyMethod(cls, fpsSEL, NO, 2, "qQiIlLdf", NULL, NULL, &fpsRet, NULL, NULL);

    if (!foundSingleton || !hasSetter) {
        gDegradeStatus = DKHostAdapterABIMismatch;
        gDegradeDetail = [NSString stringWithFormat:@"ABI不匹配(singleton=%@ getter=%@ setter=%@ fps=%@)",
                          foundSingleton ? NSStringFromSelector(foundSingleton) : @"无",
                          hasGetter ? @"有" : @"无", hasSetter ? @"有" : @"无", hasFPS ? @"有" : @"无"];
        return;
    }

    gDegradeSingletonSEL = foundSingleton;
    gDegradeGetterSEL = hasGetter ? getter : NULL;
    gDegradeSetterSEL = setter;

    Method setMethod = class_getInstanceMethod(cls, setter);
    if (setMethod && !gOrigSetDisableDegrade) {
        gOrigSetDisableDegrade = (void (*)(id, SEL, BOOL))method_setImplementation(
            setMethod, (IMP)DKHookHostSetDisableDegrade);
    }

    if (hasFPS) {
        Method fpsMethod = class_getInstanceMethod(cls, fpsSEL);
        if (fpsMethod) {
            if (fpsRet == 'd' && !gOrigDegradeFPSDouble) {
                gOrigDegradeFPSDouble = (double (*)(id, SEL))method_setImplementation(
                    fpsMethod, (IMP)DKHookHostDegradeFPSDouble);
            } else if (fpsRet == 'f' && !gOrigDegradeFPSFloat) {
                gOrigDegradeFPSFloat = (float (*)(id, SEL))method_setImplementation(
                    fpsMethod, (IMP)DKHookHostDegradeFPSFloat);
            } else if (!gOrigDegradeFPSInt) {
                gOrigDegradeFPSInt = (NSInteger (*)(id, SEL))method_setImplementation(
                    fpsMethod, (IMP)DKHookHostDegradeFPSInt);
            }
        }
    }

    gDegradeStatus = DKHostAdapterVerified;
    gDegradeDetail = [NSString stringWithFormat:@"已验证(+%@ / -%@%@)",
                      NSStringFromSelector(foundSingleton),
                      NSStringFromSelector(setter),
                      hasFPS ? @" / -degradeFPS" : @""];
}

static NSString *DKRefreshSampleSelectors(Class cls, NSUInteger limit) {
    if (!cls || limit == 0) return @"";
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (int meta = 1; meta >= 0 && names.count < limit; meta--) {
        Class target = meta ? object_getClass(cls) : cls;
        unsigned int count = 0;
        Method *methods = class_copyMethodList(target, &count);
        for (unsigned int i = 0; i < count && names.count < limit; i++) {
            NSString *selName = NSStringFromSelector(method_getName(methods[i]));
            if (!selName.length || [selName hasPrefix:@"."] || [selName hasPrefix:@"_"]) continue;
            [names addObject:[NSString stringWithFormat:@"%@%@", meta ? @"+" : @"-", selName]];
        }
        if (methods) free(methods);
    }
    return [names componentsJoinedByString:@","];
}

static void DKRefreshProbeBoosterOnMain(void) {
    if (gBoosterStatus == DKHostAdapterVerified || gBoosterStatus == DKHostAdapterABIMismatch) return;
    Class cls = NSClassFromString(@"AWEProMotionFPSBooster");
    if (!cls) {
        gBoosterStatus = DKHostAdapterNotLoaded;
        gBoosterDetail = @"类未加载";
        return;
    }

    SEL singletonCandidates[] = {
        NSSelectorFromString(@"sharedInstance"),
        NSSelectorFromString(@"sharedBooster"),
        NSSelectorFromString(@"sharedManager"),
        NSSelectorFromString(@"shared"),
        NSSelectorFromString(@"defaultBooster"),
        NSSelectorFromString(@"defaultManager"),
        NSSelectorFromString(@"instance"),
        NSSelectorFromString(@"current"),
    };
    SEL foundSingleton = NULL;
    for (size_t i = 0; i < sizeof(singletonCandidates) / sizeof(singletonCandidates[0]); i++) {
        if (DKRefreshVerifyMethod(cls, singletonCandidates[i], YES, 2, "@", NULL, NULL, NULL, NULL, NULL)) {
            foundSingleton = singletonCandidates[i];
            break;
        }
    }

    SEL startSEL = NSSelectorFromString(@"startBoostWithFPS:duration:");
    char arg2 = 0, arg3 = 0;
    BOOL instStart = foundSingleton && DKRefreshVerifyMethod(cls, startSEL, NO, 4, "vBc", "qQiIlLdf", "dfqQiIlL",
                                                             NULL, &arg2, &arg3);
    BOOL clsStart = !instStart && DKRefreshVerifyMethod(cls, startSEL, YES, 4, "vBc", "qQiIlLdf", "dfqQiIlL",
                                                        NULL, &arg2, &arg3);
    if (instStart || clsStart) {
        gBoosterSingletonSEL = instStart ? foundSingleton : NULL;
        gBoosterStartSEL = startSEL;
        gBoosterIsClassMethod = clsStart;
        gBoosterUsesClassHintABI = NO;
        gBoosterArg2Type = arg2;
        gBoosterArg3Type = arg3;

        SEL stopCandidates[] = { NSSelectorFromString(@"stopBoost"), NSSelectorFromString(@"endBoost") };
        for (size_t i = 0; i < sizeof(stopCandidates) / sizeof(stopCandidates[0]); i++) {
            if (DKRefreshVerifyMethod(cls, stopCandidates[i], clsStart, 2, "vBc", NULL, NULL, NULL, NULL, NULL)) {
                gBoosterStopSEL = stopCandidates[i];
                break;
            }
        }

        gBoosterStatus = DKHostAdapterVerified;
        gBoosterDetail = [NSString stringWithFormat:@"已验证(%@startBoostWithFPS:duration:[%c,%c]%@)",
                          clsStart ? @"+" : @"-", arg2, arg3,
                          gBoosterStopSEL ? [NSString stringWithFormat:@" / %@", NSStringFromSelector(gBoosterStopSEL)] : @""];
        return;
    }

    // 兼容抖音 41.5+ 类方法 Booster ABI（+setupBooster / +setPreferredFPS:hint: / +unsetPreferredFPS: / +boostFPSForScrolling / +boostFPSForAppearance）
    SEL setPrefSEL = NSSelectorFromString(@"setPreferredFPS:hint:");
    SEL unsetPrefSEL = NSSelectorFromString(@"unsetPreferredFPS:");
    SEL setupSEL = NSSelectorFromString(@"setupBooster");
    SEL scrollSEL = NSSelectorFromString(@"boostFPSForScrolling");
    SEL appearSEL = NSSelectorFromString(@"boostFPSForAppearance");

    char pArg2 = 0, pArg3 = 0, uArg2 = 0;
    BOOL hasSetPref = DKRefreshVerifyMethod(cls, setPrefSEL, YES, 4, "vBc", "qQiIlLdf", "@qQiIlL", NULL, &pArg2, &pArg3);
    BOOL hasUnsetPref = hasSetPref && DKRefreshVerifyMethod(cls, unsetPrefSEL, YES, 3, "vBc", "@qQiIlL", NULL, NULL, &uArg2, NULL)
                        && ((pArg3 == '@') == (uArg2 == '@'));
    BOOL hasScroll = DKRefreshVerifyMethod(cls, scrollSEL, YES, 2, "vBc", NULL, NULL, NULL, NULL, NULL);
    BOOL hasAppear = DKRefreshVerifyMethod(cls, appearSEL, YES, 2, "vBc", NULL, NULL, NULL, NULL, NULL);
    BOOL hasSetup = DKRefreshVerifyMethod(cls, setupSEL, YES, 2, "vBc", NULL, NULL, NULL, NULL, NULL);

    if (hasSetPref || hasScroll || hasAppear) {
        gBoosterIsClassMethod = YES;
        gBoosterUsesClassHintABI = YES;
        gBoosterSetupSEL = hasSetup ? setupSEL : NULL;
        gBoosterSetPrefHintSEL = hasSetPref ? setPrefSEL : NULL;
        gBoosterUnsetPrefSEL = hasUnsetPref ? unsetPrefSEL : NULL;
        gBoosterScrollSEL = hasScroll ? scrollSEL : NULL;
        gBoosterAppearSEL = hasAppear ? appearSEL : NULL;
        gBoosterArg2Type = pArg2;
        gBoosterArg3Type = pArg3;
        gBoosterStatus = DKHostAdapterVerified;

        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        if (hasSetup) [parts addObject:@"+setupBooster"];
        if (hasSetPref) [parts addObject:[NSString stringWithFormat:@"+setPreferredFPS:hint:[%c,%c]", pArg2, pArg3]];
        if (hasScroll) [parts addObject:@"+boostFPSForScrolling"];
        if (hasAppear) [parts addObject:@"+boostFPSForAppearance"];
        gBoosterDetail = [NSString stringWithFormat:@"已验证(%@)", [parts componentsJoinedByString:@" / "]];
        return;
    }

    gBoosterStatus = DKHostAdapterABIMismatch;
    NSString *sample = DKRefreshSampleSelectors(cls, 8);
    gBoosterDetail = [NSString stringWithFormat:@"ABI不匹配(singleton=%@ selectors=[%@])",
                      foundSingleton ? NSStringFromSelector(foundSingleton) : @"无",
                      sample.length ? sample : @"无"];
}

static NSString *const kDKBoosterHintToken = @"dye.promotion.120hz";
static const NSInteger kDKBoosterHintInt = 0x445945;

static void DKRefreshInvokeBoosterOnceOnMain(int targetFPS, double duration) {
    if (gBoosterStatus != DKHostAdapterVerified) return;
    Class cls = NSClassFromString(@"AWEProMotionFPSBooster");
    if (!cls) return;

    if (gBoosterUsesClassHintABI) {
        if (gBoosterSetupSEL && !gBoosterSetupDone) {
            gBoosterSetupDone = YES;
            ((void (*)(id, SEL))objc_msgSend)((id)cls, gBoosterSetupSEL);
        }
        if (gBoosterSetPrefHintSEL) {
            BOOL fpsFloat = (gBoosterArg2Type == 'd' || gBoosterArg2Type == 'f');
            BOOL hintObj = (gBoosterArg3Type == '@');
            if (!fpsFloat && hintObj) {
                ((void (*)(id, SEL, NSInteger, id))objc_msgSend)((id)cls, gBoosterSetPrefHintSEL, (NSInteger)targetFPS, kDKBoosterHintToken);
            } else if (fpsFloat && hintObj) {
                ((void (*)(id, SEL, double, id))objc_msgSend)((id)cls, gBoosterSetPrefHintSEL, (double)targetFPS, kDKBoosterHintToken);
            } else if (!fpsFloat && !hintObj) {
                ((void (*)(id, SEL, NSInteger, NSInteger))objc_msgSend)((id)cls, gBoosterSetPrefHintSEL, (NSInteger)targetFPS, kDKBoosterHintInt);
            } else {
                ((void (*)(id, SEL, double, NSInteger))objc_msgSend)((id)cls, gBoosterSetPrefHintSEL, (double)targetFPS, kDKBoosterHintInt);
            }
        }
        if (gBoosterScrollSEL) {
            ((void (*)(id, SEL))objc_msgSend)((id)cls, gBoosterScrollSEL);
        }
        if (gBoosterAppearSEL) {
            ((void (*)(id, SEL))objc_msgSend)((id)cls, gBoosterAppearSEL);
        }
        gBoosterInvokeCount++;
        return;
    }

    if (!gBoosterStartSEL) return;
    id receiver = gBoosterIsClassMethod
        ? (id)cls
        : (gBoosterSingletonSEL ? ((id (*)(id, SEL))objc_msgSend)(cls, gBoosterSingletonSEL) : nil);
    if (!receiver) return;

    BOOL a2Float = (gBoosterArg2Type == 'd' || gBoosterArg2Type == 'f');
    BOOL a3Float = (gBoosterArg3Type == 'd' || gBoosterArg3Type == 'f');
    if (a2Float && a3Float) {
        ((void (*)(id, SEL, double, double))objc_msgSend)(receiver, gBoosterStartSEL, (double)targetFPS, duration);
    } else if (!a2Float && a3Float) {
        ((void (*)(id, SEL, NSInteger, double))objc_msgSend)(receiver, gBoosterStartSEL, (NSInteger)targetFPS, duration);
    } else if (a2Float && !a3Float) {
        ((void (*)(id, SEL, double, NSInteger))objc_msgSend)(receiver, gBoosterStartSEL, (double)targetFPS, (NSInteger)llround(duration));
    } else {
        ((void (*)(id, SEL, NSInteger, NSInteger))objc_msgSend)(receiver, gBoosterStartSEL, (NSInteger)targetFPS, (NSInteger)llround(duration));
    }
    gBoosterInvokeCount++;
}

static void DKRefreshStopBoosterTimerOnMain(BOOL invokeHostStop) {
    if (gBoosterTimer) {
        dispatch_source_cancel(gBoosterTimer);
        gBoosterTimer = nil;
    }
    if (!invokeHostStop || gBoosterStatus != DKHostAdapterVerified) return;
    Class cls = NSClassFromString(@"AWEProMotionFPSBooster");
    if (!cls) return;
    if (gBoosterUsesClassHintABI) {
        if (gBoosterUnsetPrefSEL) {
            if (gBoosterArg3Type == '@') {
                ((void (*)(id, SEL, id))objc_msgSend)((id)cls, gBoosterUnsetPrefSEL, kDKBoosterHintToken);
            } else {
                ((void (*)(id, SEL, NSInteger))objc_msgSend)((id)cls, gBoosterUnsetPrefSEL, kDKBoosterHintInt);
            }
        }
        return;
    }
    if (gBoosterStopSEL) {
        id receiver = gBoosterIsClassMethod
            ? (id)cls
            : (gBoosterSingletonSEL ? ((id (*)(id, SEL))objc_msgSend)(cls, gBoosterSingletonSEL) : nil);
        if (receiver) ((void (*)(id, SEL))objc_msgSend)(receiver, gBoosterStopSEL);
    }
}

static void DKRefreshReconcileHostAdaptersOnMain(BOOL active, int targetFPS) {
    // 开关默认关闭且从未激活时，不主动探测或 Hook 抖音私有类，保持零额外侵入。
    if (!active && !gHostDegradeOverrideApplied && !gBoosterTimer
        && gDegradeStatus == DKHostAdapterNotLoaded && gBoosterStatus == DKHostAdapterNotLoaded) {
        return;
    }

    if (active) {
        DKRefreshProbeDegradeManagerOnMain();
        DKRefreshProbeBoosterOnMain();
    }

    if (gDegradeStatus == DKHostAdapterVerified && gDegradeSingletonSEL && gDegradeSetterSEL) {
        Class cls = NSClassFromString(@"AWEDisplayLinkDegradeManager");
        id mgr = cls ? ((id (*)(id, SEL))objc_msgSend)(cls, gDegradeSingletonSEL) : nil;
        if (mgr) {
            if (active) {
                os_unfair_lock_lock(&gRefreshLock);
                BOOL needRead = !gHostDisableDegradeKnown;
                os_unfair_lock_unlock(&gRefreshLock);
                if (needRead && gDegradeGetterSEL) {
                    BOOL origVal = ((BOOL (*)(id, SEL))objc_msgSend)(mgr, gDegradeGetterSEL);
                    os_unfair_lock_lock(&gRefreshLock);
                    if (!gHostDisableDegradeKnown) {
                        gHostLatestDisableDegrade = origVal;
                        gHostDisableDegradeKnown = YES;
                    }
                    os_unfair_lock_unlock(&gRefreshLock);
                }
                tDKRefreshInternalWrite++;
                if (gOrigSetDisableDegrade) gOrigSetDisableDegrade(mgr, gDegradeSetterSEL, YES);
                else ((void (*)(id, SEL, BOOL))objc_msgSend)(mgr, gDegradeSetterSEL, YES);
                tDKRefreshInternalWrite--;
                gHostDegradeOverrideApplied = YES;
            } else if (gHostDegradeOverrideApplied) {
                os_unfair_lock_lock(&gRefreshLock);
                BOOL restoreVal = gHostDisableDegradeKnown ? gHostLatestDisableDegrade : NO;
                os_unfair_lock_unlock(&gRefreshLock);
                tDKRefreshInternalWrite++;
                if (gOrigSetDisableDegrade) gOrigSetDisableDegrade(mgr, gDegradeSetterSEL, restoreVal);
                else ((void (*)(id, SEL, BOOL))objc_msgSend)(mgr, gDegradeSetterSEL, restoreVal);
                tDKRefreshInternalWrite--;
                gHostDegradeOverrideApplied = NO;
            }
        }
    }

    if (gBoosterStatus == DKHostAdapterVerified) {
        if (active) {
            DKRefreshInvokeBoosterOnceOnMain(targetFPS, 10.0);
            if (!gBoosterTimer) {
                gBoosterTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
                dispatch_source_set_timer(gBoosterTimer,
                                          dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8 * NSEC_PER_SEC)),
                                          (uint64_t)(8 * NSEC_PER_SEC),
                                          (uint64_t)(0.5 * NSEC_PER_SEC));
                uint64_t gen = atomic_load_explicit(&gReconcileGeneration, memory_order_acquire);
                dispatch_source_set_event_handler(gBoosterTimer, ^{
                    if (!atomic_load_explicit(&gCoordinatorActive, memory_order_acquire)) {
                        DKRefreshStopBoosterTimerOnMain(NO);
                        return;
                    }
                    if (gen != atomic_load_explicit(&gReconcileGeneration, memory_order_acquire)) return;
                    int fps = atomic_load_explicit(&gActiveTargetFPS, memory_order_acquire);
                    DKRefreshInvokeBoosterOnceOnMain(fps, 10.0);
                });
                dispatch_resume(gBoosterTimer);
            }
        } else {
            DKRefreshStopBoosterTimerOnMain(YES);
        }
    } else {
        DKRefreshStopBoosterTimerOnMain(NO);
    }

    // 若宿主类尚未动态加载，受控延迟重试（带代次守卫，避免启动首帧永久误判）。
    if (active && (gDegradeStatus == DKHostAdapterNotLoaded || gBoosterStatus == DKHostAdapterNotLoaded)
        && gHostProbeRetries < 4) {
        static const double kDelays[] = { 1.5, 4.0, 8.0, 15.0 };
        double delay = kDelays[gHostProbeRetries++];
        uint64_t gen = atomic_load_explicit(&gReconcileGeneration, memory_order_acquire);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (gen != atomic_load_explicit(&gReconcileGeneration, memory_order_acquire)) return;
            if (!atomic_load_explicit(&gCoordinatorActive, memory_order_acquire)) return;
            DKRefreshReconcileHostAdaptersOnMain(YES, atomic_load_explicit(&gActiveTargetFPS, memory_order_acquire));
        });
    }
}

void DKRefreshRateProbeHostAdaptersNow(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKRefreshRateProbeHostAdaptersNow(); });
        return;
    }
    DKRefreshProbeDegradeManagerOnMain();
    DKRefreshProbeBoosterOnMain();
    DKRefreshReconcileHostAdaptersOnMain(atomic_load_explicit(&gCoordinatorActive, memory_order_acquire) ? YES : NO,
                                         atomic_load_explicit(&gActiveTargetFPS, memory_order_acquire));
}

#pragma mark - 独立前台请求时钟（零重绘）

@implementation DKRefreshRateAppLinkProxy
- (void)onAppRefreshTick:(CADisplayLink *)link {
    int expected = atomic_load_explicit(&gActiveTargetFPS, memory_order_acquire);
    CFTimeInterval timestamp = link.timestamp;
    os_unfair_lock_lock(&gFrameSampleLock);
    DKRefreshRateRingRecord(&gAppRequestRing, timestamp, expected);
    os_unfair_lock_unlock(&gFrameSampleLock);
}
@end

static void DKRefreshUpdateAppRequestLinkOnMain(BOOL active, int hwMaxFPS) {
    if (!active || !DKRefreshRateSupportsHighRefresh(hwMaxFPS)) {
        if (gAppRequestLink && !gAppRequestLink.paused) {
            gAppRequestLink.paused = YES;
        }
        os_unfair_lock_lock(&gFrameSampleLock);
        DKRefreshRateRingResetClock(&gAppRequestRing);
        os_unfair_lock_unlock(&gFrameSampleLock);
        return;
    }

    if (!gAppRequestLink) {
        gAppLinkProxy = [DKRefreshRateAppLinkProxy new];
        tDKRefreshInternalWrite++;
        if (gOrigDisplayLinkWithTarget) {
            gAppRequestLink = gOrigDisplayLinkWithTarget(CADisplayLink.class,
                                                         @selector(displayLinkWithTarget:selector:),
                                                         gAppLinkProxy,
                                                         @selector(onAppRefreshTick:));
        } else {
            gAppRequestLink = [CADisplayLink displayLinkWithTarget:gAppLinkProxy
                                                          selector:@selector(onAppRefreshTick:)];
        }
        tDKRefreshInternalWrite--;
        os_unfair_lock_lock(&gRefreshLock);
        DKTrackedDisplayLinkState *st = DKRefreshRegisterLinkLocked(gAppRequestLink,
                                                                    "DKRefreshRateAppLinkProxy",
                                                                    "onAppRefreshTick:",
                                                                    YES);
        st.linkClass = DKDisplayLinkClassDyeOwned;
        st.isDyeClient = YES;
        st.dyeClient = DKRefreshRateClientAppRequest;
        os_unfair_lock_unlock(&gRefreshLock);
        gAppRequestLink.paused = YES;
        [gAppRequestLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }

    DKRefreshRange range = DKRefreshRateRangeForClient(DKRefreshRateClientAppRequest, 1, 1, hwMaxFPS);
    DKRefreshWriteRangeDirect(gAppRequestLink, range, hwMaxFPS);
    if (gAppRequestLink.paused) {
        os_unfair_lock_lock(&gFrameSampleLock);
        DKRefreshRateRingResetClock(&gAppRequestRing);
        os_unfair_lock_unlock(&gFrameSampleLock);
        gAppRequestLink.paused = NO;
    }
}

static UIWindowScene *DKRefreshResolveActiveWindowSceneOnMain(void) API_AVAILABLE(ios(13.0)) {
    UIApplication *app = UIApplication.sharedApplication;
    UIWindowScene *fallback = nil;
    for (UIScene *scene in app.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.activationState == UISceneActivationStateForegroundActive) return ws;
        if (!fallback && ws.activationState == UISceneActivationStateForegroundInactive) fallback = ws;
    }
    return fallback;
}

static void DKRefreshUpdateUIUpdateLinkOnMain(BOOL active, int hwMaxFPS) {
    Class updateLinkCls = NSClassFromString(@"UIUpdateLink");
    SEL createSEL = NSSelectorFromString(@"updateLinkForWindowScene:");
    SEL addActionSEL = NSSelectorFromString(@"addActionWithHandler:");
    SEL setRangeSEL = NSSelectorFromString(@"setPreferredFrameRateRange:");
    SEL setContSEL = NSSelectorFromString(@"setRequiresContinuousUpdates:");
    SEL setEnabledSEL = NSSelectorFromString(@"setEnabled:");
    BOOL supported = (updateLinkCls != Nil)
        && [updateLinkCls respondsToSelector:createSEL]
        && [updateLinkCls instancesRespondToSelector:addActionSEL]
        && [updateLinkCls instancesRespondToSelector:setRangeSEL]
        && [updateLinkCls instancesRespondToSelector:setContSEL]
        && [updateLinkCls instancesRespondToSelector:setEnabledSEL];
    gUIUpdateLinkSupported = supported;
    if (!supported) {
        gUIUpdateLinkActive = NO;
        return;
    }

    if (!active || !DKRefreshRateSupportsHighRefresh(hwMaxFPS)) {
        if (gUIUpdateLink) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(gUIUpdateLink, setEnabledSEL, NO);
        }
        gUIUpdateLinkActive = NO;
        os_unfair_lock_lock(&gFrameSampleLock);
        DKRefreshRateRingResetClock(&gUpdateLinkRing);
        os_unfair_lock_unlock(&gFrameSampleLock);
        return;
    }

    if (@available(iOS 15.0, *)) {
        UIWindowScene *scene = DKRefreshResolveActiveWindowSceneOnMain();
        if (!scene) {
            if (gUIUpdateLink) ((void (*)(id, SEL, BOOL))objc_msgSend)(gUIUpdateLink, setEnabledSEL, NO);
            gUIUpdateLinkActive = NO;
            return;
        }
        if (!gUIUpdateLink || gUIUpdateLinkScene != scene) {
            if (gUIUpdateLink) ((void (*)(id, SEL, BOOL))objc_msgSend)(gUIUpdateLink, setEnabledSEL, NO);
            id link = ((id (*)(id, SEL, id))objc_msgSend)(updateLinkCls, createSEL, scene);
            if (!link) {
                gUIUpdateLinkActive = NO;
                return;
            }
            SEL modelTimeSEL = NSSelectorFromString(@"modelTime");
            void (^handler)(id, id) = ^(__unused id ul, id info) {
                if (!info || ![info respondsToSelector:modelTimeSEL]) return;
                CFTimeInterval t = ((CFTimeInterval (*)(id, SEL))objc_msgSend)(info, modelTimeSEL);
                int expected = atomic_load_explicit(&gActiveTargetFPS, memory_order_acquire);
                os_unfair_lock_lock(&gFrameSampleLock);
                DKRefreshRateRingRecord(&gUpdateLinkRing, t, expected);
                os_unfair_lock_unlock(&gFrameSampleLock);
            };
            ((void (*)(id, SEL, id))objc_msgSend)(link, addActionSEL, handler);
            ((void (*)(id, SEL, BOOL))objc_msgSend)(link, setContSEL, YES);
            gUIUpdateLink = link;
            gUIUpdateLinkScene = scene;
        }
        DKRefreshRange r = DKRefreshRateRangeForClient(DKRefreshRateClientAppRequest, 1, 1, hwMaxFPS);
        CAFrameRateRange ca = CAFrameRateRangeMake(r.minimum, r.maximum, r.preferred);
        ((void (*)(id, SEL, CAFrameRateRange))objc_msgSend)(gUIUpdateLink, setRangeSEL, ca);
        ((void (*)(id, SEL, BOOL))objc_msgSend)(gUIUpdateLink, setContSEL, YES);
        if (!gUIUpdateLinkActive) {
            os_unfair_lock_lock(&gFrameSampleLock);
            DKRefreshRateRingResetClock(&gUpdateLinkRing);
            os_unfair_lock_unlock(&gFrameSampleLock);
        }
        ((void (*)(id, SEL, BOOL))objc_msgSend)(gUIUpdateLink, setEnabledSEL, YES);
        gUIUpdateLinkActive = YES;
    }
}

#pragma mark - 统一对账与客户端配置

static void DKRefreshApplyAllTrackedLinksOnMain(BOOL active, int hwMaxFPS) {
    BOOL prefEnabled = DKPrefBool(DKKeyGlobalHighRefreshRate);
    BOOL foreground = atomic_load_explicit(&gCachedForegroundActive, memory_order_acquire) ? YES : NO;

    NSArray<CADisplayLink *> *snapshot = nil;
    os_unfair_lock_lock(&gRefreshLock);
    snapshot = gTrackedLinks.allObjects;
    os_unfair_lock_unlock(&gRefreshLock);

    for (CADisplayLink *link in snapshot) {
        if (!link) continue;
        DKDisplayLinkClass linkClass = DKDisplayLinkClassUIEligible;
        BOOL isDyeClient = NO;
        DKRefreshRateClient dyeClient = DKRefreshRateClientUIOverride;
        BOOL wasOverridden = NO;
        BOOL invalidated = NO;
        DKDisplayLinkHostIntent intent = DKDisplayLinkIntentDefaultValue();

        os_unfair_lock_lock(&gRefreshLock);
        DKTrackedDisplayLinkState *state = objc_getAssociatedObject(link, &kDKDisplayLinkStateKey);
        if (!state || state.invalidated) {
            invalidated = YES;
        } else {
            linkClass = state.linkClass;
            isDyeClient = state.isDyeClient;
            dyeClient = state.dyeClient;
            wasOverridden = state.overrideApplied;
            intent = state.hostIntent;
            if (linkClass == DKDisplayLinkClassUIEligible) {
                state.overrideApplied = active;
            }
        }
        os_unfair_lock_unlock(&gRefreshLock);

        if (invalidated) continue;
        if (link == gAppRequestLink) continue;

        if (isDyeClient) {
            DKRefreshRange r = DKRefreshRateRangeForClient(dyeClient, prefEnabled ? 1 : 0,
                                                           foreground ? 1 : 0, hwMaxFPS);
            DKRefreshWriteRangeDirect(link, r, hwMaxFPS);
            continue;
        }
        if (linkClass != DKDisplayLinkClassUIEligible) continue;

        if (active) {
            DKRefreshRange r = DKRefreshRateRangeForClient(DKRefreshRateClientUIOverride, 1, 1, hwMaxFPS);
            DKRefreshWriteRangeDirect(link, r, hwMaxFPS);
        } else if (wasOverridden) {
            DKRefreshRestoreHostIntentDirect(link, intent, hwMaxFPS);
            atomic_fetch_add_explicit(&gDisplayLinkRestoredCount, 1, memory_order_relaxed);
        }
    }
}

void DKRefreshRateConfigureDisplayLink(CADisplayLink * _Nullable link,
                                       DKRefreshRateClient client,
                                       UIScreen * _Nullable screen) {
    if (!link) return;
    DKRefreshEnsureHooksInstalled();

    int hwMax = NSThread.isMainThread
        ? DKRefreshQueryHardwareMaxFPSOnMain(screen)
        : (int)DKRefreshRateHardwareMaxFPS(screen);
    BOOL prefEnabled = DKPrefBool(DKKeyGlobalHighRefreshRate);
    BOOL foreground = NSThread.isMainThread
        ? DKRefreshResolveForegroundActiveOnMain()
        : (atomic_load_explicit(&gCachedForegroundActive, memory_order_acquire) ? YES : NO);

    os_unfair_lock_lock(&gRefreshLock);
    DKTrackedDisplayLinkState *state = DKRefreshRegisterLinkLocked(link, "DKRefreshRateClient", "configure", YES);
    if (state && !state.invalidated) {
        state.linkClass = DKDisplayLinkClassDyeOwned;
        state.isDyeClient = YES;
        state.dyeClient = client;
        state.overrideApplied = NO;
    }
    os_unfair_lock_unlock(&gRefreshLock);

    DKRefreshRange r = DKRefreshRateRangeForClient(client, prefEnabled ? 1 : 0, foreground ? 1 : 0, hwMax);
    DKRefreshWriteRangeDirect(link, r, hwMax);
}

void DKRefreshRateConfigureAnimation(CAAnimation * _Nullable animation, UIScreen * _Nullable screen) {
    if (!animation) return;
    DKRefreshEnsureHooksInstalled();
    if (@available(iOS 15.0, *)) {
        // 同一次互动可能提交多条动画。无指定屏幕时复用协调器在前台/屏幕变化时更新的硬件值。
        int hwMax = screen ? (int)DKRefreshRateHardwareMaxFPS(screen)
                           : atomic_load_explicit(&gCachedHardwareMaxFPS, memory_order_acquire);
        if (!DKRefreshRateSupportsHighRefresh(hwMax)) return;
        int targetFPS = DKRefreshRateTargetFPS(hwMax);
        DKRefreshRange r = DKRefreshRateClampRange((float)targetFPS, (float)targetFPS, (float)targetFPS, hwMax);
        if (gHasAnimationHFRReason) {
            if (gOrigSetAnimationHFRReason) {
                gOrigSetAnimationHFRReason(animation, gHFRSetSEL, kDKHighFrameRateReasonUIKit);
                atomic_fetch_add_explicit(&gCAAnimHFRAppliedCount, 1, memory_order_relaxed);
            } else if (gAnimationHFRUsesMsgSend && [animation respondsToSelector:gHFRSetSEL]) {
                ((void (*)(id, SEL, uint32_t))objc_msgSend)(animation, gHFRSetSEL, kDKHighFrameRateReasonUIKit);
                atomic_fetch_add_explicit(&gCAAnimHFRAppliedCount, 1, memory_order_relaxed);
            }
        }
        animation.preferredFrameRateRange = CAFrameRateRangeMake(r.minimum, r.maximum, r.preferred);
    }
}

void DKRefreshRateRecordUIAnimationTimestamp(CFTimeInterval timestamp, NSInteger expectedFPS) {
    os_unfair_lock_lock(&gFrameSampleLock);
    double previous = gUIObservedRing.lastTimestamp;
    DKRefreshRateRingRecord(&gUIObservedRing, timestamp, (int)expectedFPS);
    os_unfair_lock_unlock(&gFrameSampleLock);
    if (previous <= 0.0 || timestamp <= previous) return;
    double dtMs = (timestamp - previous) * 1000.0;
    int fps = expectedFPS > 0 ? (int)expectedFPS : 120;
    double expectedMs = 1000.0 / fps;
    if (dtMs < 5000.0 && dtMs > fmax(12.5, 1.5 * expectedMs)) {
        DKDiagnosticRecordHitch(dtMs, expectedMs, @"refresh_rate_ui_anim", @"ui_displaylink");
    }
}

void DKRefreshRateResetUIAnimationClock(void) {
    os_unfair_lock_lock(&gFrameSampleLock);
    DKRefreshRateRingResetClock(&gUIObservedRing);
    os_unfair_lock_unlock(&gFrameSampleLock);
}

static void DKRefreshReconcileOnMain(void) {
    DKRefreshEnsureHooksInstalled();
    DKRefreshEnsureObserversInstalled();

    atomic_fetch_add_explicit(&gReconcileGeneration, 1, memory_order_acq_rel);

    int hwMax = DKRefreshQueryHardwareMaxFPSOnMain(nil);
    BOOL foreground = DKRefreshResolveForegroundActiveOnMain();
    BOOL enabled = DKPrefBool(DKKeyGlobalHighRefreshRate);
    BOOL supported = DKRefreshRateSupportsHighRefresh(hwMax) != 0;
    BOOL active = enabled && foreground && supported;
    int targetFPS = DKRefreshRateTargetFPS(hwMax);

    atomic_store_explicit(&gCachedHardwareMaxFPS, hwMax, memory_order_release);
    atomic_store_explicit(&gCachedForegroundActive, foreground ? true : false, memory_order_release);
    atomic_store_explicit(&gActiveTargetFPS, targetFPS, memory_order_release);
    atomic_store_explicit(&gCoordinatorActive, active ? true : false, memory_order_release);
    atomic_store_explicit(&gEarlyPlistAllow, false, memory_order_release);

    DKRefreshApplyAllTrackedLinksOnMain(active, hwMax);
    DKRefreshUpdateAppRequestLinkOnMain(active, hwMax);
    DKRefreshUpdateUIUpdateLinkOnMain(active, hwMax);
    DKRefreshReconcileHostAdaptersOnMain(active, targetFPS);
}

void DKRefreshRateReconcile(void) {
    if (NSThread.isMainThread) {
        DKRefreshReconcileOnMain();
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{ DKRefreshReconcileOnMain(); });
    }
}

void DKRefreshRateSetTestingOverrides(NSInteger hardwareMaxFPS, NSInteger foregroundState) {
    gTestingHardwareMaxFPS = hardwareMaxFPS;
    gTestingForegroundState = foregroundState;
    if (hardwareMaxFPS > 0) {
        atomic_store_explicit(&gCachedHardwareMaxFPS, (int)hardwareMaxFPS, memory_order_release);
    }
    if (foregroundState >= 0) {
        atomic_store_explicit(&gCachedForegroundActive, foregroundState != 0, memory_order_release);
    }
    DKRefreshRateReconcile();
}

#pragma mark - Hook 与生命周期监听安装（幂等）

static void DKRefreshEnsureHooksInstalled(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gMainBundleRef = NSBundle.mainBundle;
        gMainCFBundleRef = CFBundleGetMainBundle();
        if (gMainBundleRef) {
            id raw = [gMainBundleRef objectForInfoDictionaryKey:@"CADisableMinimumFrameDurationOnPhone"];
            gDiskPlistHasKey = (raw != nil);
            gDiskPlistEnabled = [raw respondsToSelector:@selector(boolValue)] && [raw boolValue];
        }

        // 1. CADisplayLink 创建与频率控制 Hook
        Class dlMeta = object_getClass(CADisplayLink.class);
        Method createM = class_getInstanceMethod(dlMeta, @selector(displayLinkWithTarget:selector:));
        if (createM) {
            gOrigDisplayLinkWithTarget = (id (*)(id, SEL, id, SEL))method_setImplementation(
                createM, (IMP)DKHookDisplayLinkWithTarget);
        }
        Method screenCreateM = class_getInstanceMethod(UIScreen.class, @selector(displayLinkWithTarget:selector:));
        if (screenCreateM) {
            gOrigScreenDisplayLinkWithTarget = (id (*)(id, SEL, id, SEL))method_setImplementation(
                screenCreateM, (IMP)DKHookScreenDisplayLinkWithTarget);
        }
        if (@available(iOS 15.0, *)) {
            Method rangeM = class_getInstanceMethod(CADisplayLink.class, @selector(setPreferredFrameRateRange:));
            if (rangeM) {
                gOrigSetPreferredFrameRateRange = (void (*)(id, SEL, CAFrameRateRange))method_setImplementation(
                    rangeM, (IMP)DKHookSetPreferredFrameRateRange);
            }
        }
        Method fpsM = class_getInstanceMethod(CADisplayLink.class, @selector(setPreferredFramesPerSecond:));
        if (fpsM) {
            gOrigSetPreferredFramesPerSecond = (void (*)(id, SEL, NSInteger))method_setImplementation(
                fpsM, (IMP)DKHookSetPreferredFramesPerSecond);
        }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        Method intervalM = class_getInstanceMethod(CADisplayLink.class, @selector(setFrameInterval:));
#pragma clang diagnostic pop
        if (intervalM) {
            gOrigSetFrameInterval = (void (*)(id, SEL, NSInteger))method_setImplementation(
                intervalM, (IMP)DKHookSetFrameInterval);
        }
        Method invM = class_getInstanceMethod(CADisplayLink.class, @selector(invalidate));
        if (invM) {
            gOrigInvalidateDisplayLink = (void (*)(id, SEL))method_setImplementation(
                invM, (IMP)DKHookInvalidateDisplayLink);
        }

        // 1b. QuartzCore highFrameRateReason SPI 探测与协调（无 Info.plist 声明时解锁 iPhone >60Hz 门限）
        if (@available(iOS 15.0, *)) {
            gHFRGetSEL = NSSelectorFromString(@"highFrameRateReason");
            gHFRSetSEL = NSSelectorFromString(@"setHighFrameRateReason:");
            DKRefreshProbeDisplayLinkHFRClass(CADisplayLink.class);
            if (DKRefreshVerifyMethod(CAAnimation.class, gHFRGetSEL, NO, 2, "I", NULL, NULL, NULL, NULL, NULL)) {
                Method animGetM = class_getInstanceMethod(CAAnimation.class, gHFRGetSEL);
                gOrigGetAnimationHFRReason = (uint32_t (*)(id, SEL))method_getImplementation(animGetM);
            }
            if ([CAAnimation instancesRespondToSelector:gHFRSetSEL]) {
                if (DKRefreshVerifyMethod(CAAnimation.class, gHFRSetSEL, NO, 3, "v", "IiQqLl", NULL, NULL, NULL, NULL)) {
                    Method animSetM = class_getInstanceMethod(CAAnimation.class, gHFRSetSEL);
                    if (animSetM) {
                        gOrigSetAnimationHFRReason = (void (*)(id, SEL, uint32_t))method_getImplementation(animSetM);
                        gHasAnimationHFRReason = YES;
                    }
                } else {
                    gAnimationHFRUsesMsgSend = YES;
                    gHasAnimationHFRReason = YES;
                }
            }
        }

        // 2. CALayer 动画高刷范围协调 Hook
        Method animM = class_getInstanceMethod(CALayer.class, @selector(addAnimation:forKey:));
        if (animM) {
            gOrigLayerAddAnimation = (void (*)(id, SEL, CAAnimation *, NSString *))method_setImplementation(
                animM, (IMP)DKHookLayerAddAnimation);
        }

        // 3. 主包 ProMotion Info.plist 作用域读取协调（不改磁盘，不改只读字典）
        Method bundleM = class_getInstanceMethod(NSBundle.class, @selector(objectForInfoDictionaryKey:));
        if (bundleM) {
            gOrigBundleObjectForInfoKey = (id (*)(id, SEL, NSString *))method_setImplementation(
                bundleM, (IMP)DKHookBundleObjectForInfoKey);
        }
        Method infoDictM = class_getInstanceMethod(NSBundle.class, @selector(infoDictionary));
        if (infoDictM) {
            gOrigBundleInfoDictionary = (NSDictionary * (*)(id, SEL))method_setImplementation(
                infoDictM, (IMP)DKHookBundleInfoDictionary);
        }
        // 早期加载时，镜像的惰性绑定槽可能尚未解析。原函数从系统导出取址，不从槽位回读。
        gOrigCFBundleGetValueForInfoKey = (CFTypeRef (*)(CFBundleRef, CFStringRef))
            dlsym(RTLD_DEFAULT, "CFBundleGetValueForInfoDictionaryKey");
        if (gOrigCFBundleGetValueForInfoKey) {
            struct dk_rebinding rb = {
                "CFBundleGetValueForInfoDictionaryKey",
                (void *)DKHookCFBundleGetValueForInfoKey,
                NULL,
            };
            dk_rebind_symbols(&rb, 1);
        }
    });
}

static void DKRefreshEnsureObserversInstalled(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
        NSOperationQueue *mainQ = NSOperationQueue.mainQueue;

        NSArray<NSNotificationName> *reconcileEvents = @[
            UIApplicationDidBecomeActiveNotification,
            UIApplicationWillResignActiveNotification,
            UIApplicationDidEnterBackgroundNotification,
            UIScreenDidConnectNotification,
            UIScreenDidDisconnectNotification,
            UIScreenModeDidChangeNotification,
            NSProcessInfoThermalStateDidChangeNotification,
            NSProcessInfoPowerStateDidChangeNotification,
        ];
        for (NSNotificationName name in reconcileEvents) {
            [nc addObserverForName:name object:nil queue:mainQ usingBlock:^(NSNotification *note) {
                if ([note.name isEqualToString:UIApplicationDidBecomeActiveNotification]) {
                    gHostProbeRetries = 0;
                }
                DKRefreshRateReconcile();
            }];
        }
        if (@available(iOS 13.0, *)) {
            [nc addObserverForName:UISceneDidActivateNotification object:nil queue:mainQ usingBlock:^(__unused NSNotification *note) {
                gHostProbeRetries = 0;
                DKRefreshRateReconcile();
            }];
            [nc addObserverForName:UISceneWillDeactivateNotification object:nil queue:mainQ usingBlock:^(__unused NSNotification *note) {
                DKRefreshRateReconcile();
            }];
        }
    });
}

#pragma mark - 诊断输出（懒格式化）

static NSString *DKRefreshThermalName(NSProcessInfoThermalState state) {
    switch (state) {
        case NSProcessInfoThermalStateNominal:  return @"Nominal(正常)";
        case NSProcessInfoThermalStateFair:     return @"Fair(轻度温升)";
        case NSProcessInfoThermalStateSerious:  return @"Serious(较高温)";
        case NSProcessInfoThermalStateCritical: return @"Critical(高温限频)";
    }
    return @"未知";
}

NSString *DKRefreshRateDiagnostics(void) {
    int hwMax = (int)DKRefreshRateHardwareMaxFPS(nil);
    BOOL supported = DKRefreshRateSupportsHighRefresh(hwMax) != 0;
    BOOL enabled = DKPrefBool(DKKeyGlobalHighRefreshRate);
    BOOL foreground = atomic_load_explicit(&gCachedForegroundActive, memory_order_acquire) ? YES : NO;
    BOOL active = atomic_load_explicit(&gCoordinatorActive, memory_order_acquire) ? YES : NO;
    int targetFPS = DKRefreshRateTargetFPS(hwMax);
    NSProcessInfo *proc = NSProcessInfo.processInfo;

    NSUInteger uiCount = 0, uiOverridden = 0, dyeCount = 0, mediaCount = 0, diagCount = 0, schedulerCount = 0;
    NSMutableSet<NSString *> *uiClasses = [NSMutableSet set];
    NSMutableSet<NSString *> *excludedClasses = [NSMutableSet set];

    DKRefreshRateRing appRingCopy, updateRingCopy, uiRingCopy;
    os_unfair_lock_lock(&gRefreshLock);
    for (CADisplayLink *link in gTrackedLinks) {
        DKTrackedDisplayLinkState *st = objc_getAssociatedObject(link, &kDKDisplayLinkStateKey);
        if (!st || st.invalidated) continue;
        switch (st.linkClass) {
            case DKDisplayLinkClassUIEligible:
                uiCount++;
                if (st.overrideApplied) uiOverridden++;
                if (uiClasses.count < 8 && st.targetClassName.length) [uiClasses addObject:st.targetClassName];
                break;
            case DKDisplayLinkClassDyeOwned:
                dyeCount++;
                break;
            case DKDisplayLinkClassMediaExcluded:
                mediaCount++;
                if (excludedClasses.count < 8 && st.targetClassName.length) [excludedClasses addObject:st.targetClassName];
                break;
            case DKDisplayLinkClassSchedulerExcluded:
                schedulerCount++;
                if (excludedClasses.count < 8 && st.targetClassName.length) [excludedClasses addObject:st.targetClassName];
                break;
            case DKDisplayLinkClassDiagnosticExcluded:
                diagCount++;
                if (excludedClasses.count < 8 && st.targetClassName.length) [excludedClasses addObject:st.targetClassName];
                break;
        }
    }
    BOOL hostDegradeKnown = gHostDisableDegradeKnown;
    BOOL hostDegradeOrig = gHostLatestDisableDegrade;
    os_unfair_lock_unlock(&gRefreshLock);

    os_unfair_lock_lock(&gFrameSampleLock);
    appRingCopy = gAppRequestRing;
    updateRingCopy = gUpdateLinkRing;
    uiRingCopy = gUIObservedRing;
    os_unfair_lock_unlock(&gFrameSampleLock);
    DKRefreshRateRingSummary appStats = DKRefreshRateRingSummarize(&appRingCopy);
    DKRefreshRateRingSummary updateStats = DKRefreshRateRingSummarize(&updateRingCopy);
    DKRefreshRateRingSummary uiStats = DKRefreshRateRingSummarize(&uiRingCopy);

    struct dk_rebinding_status cfStatus = {0, 0, 0};
    dk_rebinding_status_for_name("CFBundleGetValueForInfoDictionaryKey", &cfStatus);

    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"[1. 硬件能力] 关联屏幕最大刷新率=%dHz · 支持高刷=%@ · 磁盘Info.plist(CADisableMinimumFrameDurationOnPhone)=%@ · 运行时定向命中=%llu (CFBundle重绑定 匹配=%llu 写入=%llu)\n",
     hwMax, supported ? @"是" : @"否(60Hz锁止)",
     gDiskPlistHasKey ? (gDiskPlistEnabled ? @"YES(静态已启用)" : @"NO(需预签名写入或依赖highFrameRateReason)") : @"未声明(运行时已启用highFrameRateReason门限解锁)",
     (unsigned long long)atomic_load_explicit(&gPlistRuntimeHits, memory_order_relaxed),
     (unsigned long long)cfStatus.symbol_matches,
     (unsigned long long)cfStatus.successful_writes];

    [out appendFormat:@"  ProMotion门限解锁: DisplayLink.highFrameRateReason=%@[%@](已写=%llu) · CAAnimation.highFrameRateReason=%@(已写=%llu) · UIUpdateLink(iOS18+)=%@\n",
     gHasDisplayLinkHFRReason ? @"已验证" : @"不可用",
     gHFRProbeNote ?: @"-",
     (unsigned long long)atomic_load_explicit(&gDisplayLinkHFRAppliedCount, memory_order_relaxed),
     gHasAnimationHFRReason ? @"已验证" : @"不可用",
     (unsigned long long)atomic_load_explicit(&gCAAnimHFRAppliedCount, memory_order_relaxed),
     gUIUpdateLinkSupported ? (gUIUpdateLinkActive ? @"已激活" : @"已支持(未激活)") : @"系统不支持"];

    [out appendFormat:@"[2. 请求策略] 开关=%@ · 前台活跃=%@ · 协调器生效=%@ · 目标请求=%@ · 低电量模式=%@ · 温控状态=%@\n",
     enabled ? @"开" : @"关",
     foreground ? @"是" : @"否",
     active ? @"已激活" : @"未激活",
     active ? [NSString stringWithFormat:@"%d-%dHz(pref %dHz)", targetFPS, targetFPS, targetFPS] : @"遵循系统/原有策略",
     proc.isLowPowerModeEnabled ? @"开启(系统可能限60Hz)" : @"关闭",
     DKRefreshThermalName(proc.thermalState)];

    [out appendFormat:@"[3. 链路覆盖] 追踪DisplayLink: UI可协调=%lu(已接管=%lu) DYe自有=%lu 音视频/渲染排除=%lu 诊断排除=%lu 任务调度排除=%lu · 累计创建=%llu 还原=%llu\n",
     (unsigned long)uiCount, (unsigned long)uiOverridden, (unsigned long)dyeCount,
     (unsigned long)mediaCount, (unsigned long)diagCount, (unsigned long)schedulerCount,
     (unsigned long long)atomic_load_explicit(&gDisplayLinkCreatedCount, memory_order_relaxed),
     (unsigned long long)atomic_load_explicit(&gDisplayLinkRestoredCount, memory_order_relaxed)];

    [out appendFormat:@"  CALayer动画高刷: 已应用=%llu 跳过=%llu · 宿主降帧管理器=%@(原值=%@ 已接管=%@) · 宿主Booster=%@(调用=%llu)\n",
     (unsigned long long)atomic_load_explicit(&gCAAnimAppliedCount, memory_order_relaxed),
     (unsigned long long)atomic_load_explicit(&gCAAnimSkippedCount, memory_order_relaxed),
     gDegradeDetail ?: @"—",
     hostDegradeKnown ? (hostDegradeOrig ? @"YES" : @"NO") : @"未观测",
     gHostDegradeOverrideApplied ? @"是" : @"否",
     gBoosterDetail ?: @"—",
     (unsigned long long)gBoosterInvokeCount];

    if (uiClasses.count) {
        [out appendFormat:@"  已识别UI目标样本: %@\n", [[uiClasses allObjects] componentsJoinedByString:@", "]];
    }
    if (excludedClasses.count) {
        [out appendFormat:@"  已排除媒体/监控/调度样本: %@\n", [[excludedClasses allObjects] componentsJoinedByString:@", "]];
    }

    [out appendFormat:@"[4. 回调实测] appRequestLink(应用级DisplayLink+HFRReason,非全UI渲染证明): 样本=%u 总回调=%llu p50=%.2fms(%.1fHz) p95=%.2fms max=%.2fms hitch=%llu severe=%llu\n",
     appStats.sampleCount, (unsigned long long)appStats.totalCallbacks,
     appStats.p50Ms, appStats.estimatedHz, appStats.p95Ms, appStats.maxMs,
     (unsigned long long)appStats.hitchCount, (unsigned long long)appStats.severeHitchCount];

    if (gUIUpdateLinkSupported) {
        [out appendFormat:@"  UIUpdateLink(UIKit更新周期协同): 样本=%u 总回调=%llu p50=%.2fms(%.1fHz) p95=%.2fms max=%.2fms hitch=%llu severe=%llu\n",
         updateStats.sampleCount, (unsigned long long)updateStats.totalCallbacks,
         updateStats.p50Ms, updateStats.estimatedHz, updateStats.p95Ms, updateStats.maxMs,
         (unsigned long long)updateStats.hitchCount, (unsigned long long)updateStats.severeHitchCount];
    }

    [out appendFormat:@"  DYe真实UI动画回调(Dock/TopBar/Naloia/Viz): 样本=%u 总回调=%llu p50=%.2fms(%.1fHz) p95=%.2fms max=%.2fms hitch=%llu severe=%llu\n",
     uiStats.sampleCount, (unsigned long long)uiStats.totalCallbacks,
     uiStats.p50Ms, uiStats.estimatedHz, uiStats.p95Ms, uiStats.maxMs,
     (unsigned long long)uiStats.hitchCount, (unsigned long long)uiStats.severeHitchCount];

    [out appendString:@"[5. 能力边界] 独立系统进程界面与WKWebView网页内容进程(rAF)由系统/WebKit仲裁；视频源帧率、解码、倍速、画质仲裁、录屏与推流编码均排除在外。\n"];
    return out;
}

#pragma mark - 设置项注册与启动初始化

__attribute__((constructor))
static void DKRefreshRateCoordinatorInit(void) {
    // 1. 纯净设置项 builder：绝不在构造设置项时安装 Hook、创建时钟或启动后台任务。
    DKSettingsRegister(DKKeyGlobalHighRefreshRate, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyGlobalHighRefreshRate,
            @"全局 120Hz（强制高刷）",
            @"在支持的设备上为抖音全界面请求 120Hz，实际刷新受系统限制。");
        return DKSettingsOnChange(item, ^{
            DKRefreshRateReconcile();
        });
    });

    // 2. 启动期提前同步预读开关状态，使 UIApplicationMain/QuartzCore 早期读取 Info.plist 时即可命中；
    //    随后在主线程首次对账读取真实屏幕最大刷新率，60Hz 设备会自动立即关闭该早期放行位。
    if (DKPrefBool(DKKeyGlobalHighRefreshRate)) {
        atomic_store_explicit(&gEarlyPlistAllow, true, memory_order_release);
    }
    DKRefreshEnsureHooksInstalled();
    dispatch_async(dispatch_get_main_queue(), ^{
        DKRefreshRateReconcile();
    });
}
