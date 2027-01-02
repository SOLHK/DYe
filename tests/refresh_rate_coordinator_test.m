#import <AVFoundation/AVFoundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

#import "DKKeys.h"
#import "DKDiagnosticRecorder.h"
#import "DKRefreshRateCoordinator.h"
#import "DKSettings.h"
#import "DKUtils.h"

#pragma mark - Minimal Settings / Prefs Harness

static NSUInteger gChecks = 0;
static NSUInteger hitchCount;
void DKDiagnosticRecordHitch(double dtMs, double expectedMs, NSString *source, NSString *context) {
    if (dtMs > expectedMs && [source isEqual:@"refresh_rate_ui_anim"] && [context isEqual:@"ui_displaylink"]) hitchCount++;
}
static NSString *gRegisteredKey = nil;
static DKSettingItemBuilder gRegisteredBuilder = nil;
static dispatch_block_t gRegisteredOnChange = nil;

static void expect(BOOL cond, NSString *msg) {
    gChecks++;
    if (!cond) {
        @throw [NSException exceptionWithName:@"RefreshRateRegression" reason:msg userInfo:nil];
    }
}

@implementation AWESettingItemModel
- (void)refreshCell {}
@end

BOOL DKPrefBool(NSString *key) {
    return [NSUserDefaults.standardUserDefaults boolForKey:key];
}

void DKSettingsRegister(NSString *key, DKSettingItemBuilder builder) {
    if ([key isEqualToString:DKKeyGlobalHighRefreshRate]) {
        gRegisteredKey = [key copy];
        gRegisteredBuilder = [builder copy];
    }
}

AWESettingItemModel *DKMakeSwitch(NSString *key, NSString *title, NSString *detail) {
    AWESettingItemModel *item = [AWESettingItemModel new];
    item.identifier = key;
    item.title = title;
    item.detail = detail;
    item.isEnable = YES;
    item.isSwitchOn = DKPrefBool(key);
    return item;
}

AWESettingItemModel *DKSettingsOnChange(AWESettingItemModel *item, dispatch_block_t onChange) {
    gRegisteredOnChange = [onChange copy];
    return item;
}

#pragma mark - Test Target Classes (UI / Media / Diagnostic / Leak Check)

@interface MockFeedUIScrollTarget : NSObject
- (void)tick:(CADisplayLink *)link;
@end
@implementation MockFeedUIScrollTarget
- (void)tick:(__unused CADisplayLink *)link {}
@end

@interface AWEDPlayerViewController : NSObject
- (void)renderVideo:(CADisplayLink *)link;
@end
@implementation AWEDPlayerViewController
- (void)renderVideo:(__unused CADisplayLink *)link {}
@end

@interface YYFPSLabel : NSObject
- (void)tick:(CADisplayLink *)link;
@end
@implementation YYFPSLabel
- (void)tick:(__unused CADisplayLink *)link {}
@end

@interface MockWeakLifecycleTarget : NSObject
- (void)step:(CADisplayLink *)link;
@end
@implementation MockWeakLifecycleTarget
- (void)step:(__unused CADisplayLink *)link {}
@end

#pragma mark - Dynamically Registered Late-Loaded Host Mock Classes

static id gMockDegradeSingleton = nil;
static BOOL gMockDegradeDisabled = NO;
static NSInteger gMockDegradeFPSValue = 60;

static id mockDegradeSharedInstance(id self, SEL _cmd) {
    (void)_cmd;
    if (!gMockDegradeSingleton) gMockDegradeSingleton = [[self alloc] init];
    return gMockDegradeSingleton;
}
static BOOL mockDegradeGetDisable(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    return gMockDegradeDisabled;
}
static void mockDegradeSetDisable(id self, SEL _cmd, BOOL val) {
    (void)self; (void)_cmd;
    gMockDegradeDisabled = val;
}
static NSInteger mockDegradeGetFPS(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    return gMockDegradeFPSValue;
}

static id gMockBoosterSingleton = nil;
static NSInteger gMockBoosterLastFPS = 0;
static double gMockBoosterLastDuration = 0.0;
static NSUInteger gMockBoosterStartCalls = 0;
static NSUInteger gMockBoosterStopCalls = 0;

static id mockBoosterSharedInstance(id self, SEL _cmd) {
    (void)_cmd;
    if (!gMockBoosterSingleton) gMockBoosterSingleton = [[self alloc] init];
    return gMockBoosterSingleton;
}
static void mockBoosterStart(id self, SEL _cmd, NSInteger fps, double duration) {
    (void)self; (void)_cmd;
    gMockBoosterLastFPS = fps;
    gMockBoosterLastDuration = duration;
    gMockBoosterStartCalls++;
}
static void mockBoosterStop(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    gMockBoosterStopCalls++;
}

static void registerLateLoadedHostClasses(void) {
    if (!NSClassFromString(@"AWEDisplayLinkDegradeManager")) {
        Class cls = objc_allocateClassPair(NSObject.class, "AWEDisplayLinkDegradeManager", 0);
        Class meta = object_getClass(cls);
        class_addMethod(meta, NSSelectorFromString(@"sharedInstance"), (IMP)mockDegradeSharedInstance, "@@:");
        class_addMethod(cls, NSSelectorFromString(@"disableDegradeOperation"), (IMP)mockDegradeGetDisable, "B@:");
        class_addMethod(cls, NSSelectorFromString(@"setDisableDegradeOperation:"), (IMP)mockDegradeSetDisable, "v@:B");
        class_addMethod(cls, NSSelectorFromString(@"degradeFPS"), (IMP)mockDegradeGetFPS, "q@:");
        objc_registerClassPair(cls);
    }
    if (!NSClassFromString(@"AWEProMotionFPSBooster")) {
        Class cls = objc_allocateClassPair(NSObject.class, "AWEProMotionFPSBooster", 0);
        Class meta = object_getClass(cls);
        class_addMethod(meta, NSSelectorFromString(@"sharedInstance"), (IMP)mockBoosterSharedInstance, "@@:");
        class_addMethod(cls, NSSelectorFromString(@"startBoostWithFPS:duration:"), (IMP)mockBoosterStart, "v@:qd");
        class_addMethod(cls, NSSelectorFromString(@"stopBoost"), (IMP)mockBoosterStop, "v@:");
        objc_registerClassPair(cls);
    }
}

#pragma mark - Tests

static void runRefreshRateRuntimeTests(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults removeObjectForKey:DKKeyGlobalHighRefreshRate];

    DKRefreshRateResetUIAnimationClock();
    DKRefreshRateRecordUIAnimationTimestamp(1.0, 120);
    DKRefreshRateRecordUIAnimationTimestamp(1.04, 120);
    DKRefreshRateResetUIAnimationClock();
    DKRefreshRateRecordUIAnimationTimestamp(2.0, 120);
    expect(hitchCount == 1, @"UI hitch reporting ignores the first frame after a clock reset");
    DKRefreshRateResetUIAnimationClock();

    // 1. Settings registration & pure builder verification (default OFF, zero side effects).
    expect([gRegisteredKey isEqualToString:DKKeyGlobalHighRefreshRate], @"switch registered with DKKeyGlobalHighRefreshRate");
    expect(gRegisteredBuilder != nil, @"settings builder registered at load");
    AWESettingItemModel *item = gRegisteredBuilder();
    expect([item.title isEqualToString:@"全局 120Hz（强制高刷）"], @"exact user-facing switch title");
    expect([item.detail isEqualToString:@"在支持的设备上为抖音全界面请求 120Hz，实际刷新受系统限制。"], @"concise accurate switch description");
    expect(!item.isSwitchOn && !DKRefreshRateIsActive(), @"switch defaults OFF and pure builder does not activate coordinator");
    expect(gRegisteredOnChange != nil, @"switch attaches unified onChange reconcile callback");

    // 2. 60Hz device guard: never claim 120Hz support or write >60Hz range.
    DKRefreshRateSetTestingOverrides(60, 1);
    expect(!DKRefreshRateDeviceSupportsHighRefresh(), @"60Hz screen truthfully reports high refresh unsupported");
    [defaults setBool:YES forKey:DKKeyGlobalHighRefreshRate];
    gRegisteredOnChange();
    expect(!DKRefreshRateIsActive(), @"enabling switch on 60Hz screen must keep coordinator inactive");

    MockFeedUIScrollTarget *uiTarget = [MockFeedUIScrollTarget new];
    CADisplayLink *link60 = [CADisplayLink displayLinkWithTarget:uiTarget selector:@selector(tick:)];
    expect(link60.preferredFrameRateRange.maximum <= 60.0f, @"60Hz device never receives >60Hz CAFrameRateRange");
    expect([NSBundle.mainBundle objectForInfoDictionaryKey:@"CADisableMinimumFrameDurationOnPhone"] == nil,
           @"60Hz device does not spoof ProMotion Info.plist key");
    [link60 invalidate];

    // Reset OFF before testing 120Hz screen.
    [defaults setBool:NO forKey:DKKeyGlobalHighRefreshRate];
    DKRefreshRateSetTestingOverrides(120, 1);
    expect(DKRefreshRateDeviceSupportsHighRefresh(), @"120Hz screen reports high refresh supported");
    expect(!DKRefreshRateIsActive(), @"coordinator stays inactive when switch is OFF on 120Hz");

    // 3. Create existing links BEFORE turning ON: UI A (scalar 30fps), UI B (default), Media M, Diagnostic D, DYe Dock.
    CADisplayLink *uiA = [CADisplayLink displayLinkWithTarget:uiTarget selector:@selector(tick:)];
    uiA.preferredFramesPerSecond = 30;
    CADisplayLink *uiB = [CADisplayLink displayLinkWithTarget:uiTarget selector:@selector(tick:)];
    CADisplayLink *uiC = [CADisplayLink displayLinkWithTarget:uiTarget selector:@selector(tick:)];
    uiC.preferredFramesPerSecond = 24;

    AWEDPlayerViewController *mediaTarget = [AWEDPlayerViewController new];
    CADisplayLink *mediaLink = [CADisplayLink displayLinkWithTarget:mediaTarget selector:@selector(renderVideo:)];
    mediaLink.preferredFrameRateRange = CAFrameRateRangeMake(24, 30, 30);

    YYFPSLabel *diagTarget = [YYFPSLabel new];
    CADisplayLink *diagLink = [CADisplayLink displayLinkWithTarget:diagTarget selector:@selector(tick:)];
    diagLink.preferredFramesPerSecond = 60;

    CADisplayLink *dockLink = [CADisplayLink displayLinkWithTarget:uiTarget selector:@selector(tick:)];
    DKRefreshRateConfigureDisplayLink(dockLink, DKRefreshRateClientDock, nil);
    expect(dockLink.preferredFrameRateRange.minimum == 60.0f && dockLink.preferredFrameRateRange.maximum == 120.0f,
           @"DYe Dock retains native 60-120Hz policy on ProMotion when Global 120Hz is OFF");

    // 4. Turn Global 120Hz ON (simulating switch / backup restore path through gRegisteredOnChange).
    [defaults setBool:YES forKey:DKKeyGlobalHighRefreshRate];
    gRegisteredOnChange();
    expect(DKRefreshRateIsActive(), @"Global 120Hz activates on 120Hz foreground screen");
    expect(uiA.preferredFrameRateRange.minimum == 120.0f && uiA.preferredFrameRateRange.maximum == 120.0f
           && uiA.preferredFrameRateRange.preferred == 120.0f,
           @"existing UI DisplayLink A is upgraded to 120Hz on toggle ON");
    expect(uiB.preferredFrameRateRange.preferred == 120.0f,
           @"existing default UI DisplayLink B is upgraded to 120Hz on toggle ON");
    expect(mediaLink.preferredFrameRateRange.maximum == 30.0f,
           @"media/player DisplayLink is excluded and remains untouched");
    expect(diagLink.preferredFramesPerSecond == 60,
           @"diagnostic FPS monitor DisplayLink is excluded and remains untouched");

    // 5. Newly created UI DisplayLink while ON gets 120Hz immediately.
    CADisplayLink *uiNew = [CADisplayLink displayLinkWithTarget:uiTarget selector:@selector(tick:)];
    expect(uiNew.preferredFrameRateRange.minimum == 120.0f && uiNew.preferredFrameRateRange.preferred == 120.0f,
           @"newly created UI DisplayLink gets 120Hz immediately while active");

    // 6. Host alternating writes while ON are absorbed (stay 120Hz) while recording LATEST host intent.
    uiA.preferredFrameRateRange = CAFrameRateRangeMake(30, 60, 60);
    expect(uiA.preferredFrameRateRange.preferred == 120.0f, @"host range downgrade stays 120Hz while active");
    uiA.preferredFramesPerSecond = 45;
    expect(uiA.preferredFrameRateRange.preferred == 120.0f, @"host scalar downgrade stays 120Hz while active");
    uiA.preferredFrameRateRange = CAFrameRateRangeMake(24, 60, 48);
    expect(uiA.preferredFrameRateRange.preferred == 120.0f, @"host latest range downgrade stays 120Hz while active");

    // 6b. QuartzCore highFrameRateReason SPI override + host reason preservation (when SPI stores reason on this OS/device).
    SEL getReasonSel = NSSelectorFromString(@"highFrameRateReason");
    SEL setReasonSel = NSSelectorFromString(@"setHighFrameRateReason:");
    BOOL linkHasReasonSPI = [uiA respondsToSelector:getReasonSel] && [uiA respondsToSelector:setReasonSel];
    BOOL linkStoresReasonSPI = NO;
    if (linkHasReasonSPI) {
        // Probe on an excluded media link whether QuartzCore on this runtime actually stores highFrameRateReason
        // (some Simulator builds expose the selector as a stub that always returns 0).
        ((void (*)(id, SEL, uint32_t))objc_msgSend)(mediaLink, setReasonSel, 0x00100002u);
        uint32_t probeRead = ((uint32_t (*)(id, SEL))objc_msgSend)(mediaLink, getReasonSel);
        ((void (*)(id, SEL, uint32_t))objc_msgSend)(mediaLink, setReasonSel, 0u);
        linkStoresReasonSPI = (probeRead == 0x00100002u);
    }
    if (linkStoresReasonSPI) {
        uint32_t rA = ((uint32_t (*)(id, SEL))objc_msgSend)(uiA, getReasonSel);
        uint32_t rNew = ((uint32_t (*)(id, SEL))objc_msgSend)(uiNew, getReasonSel);
        uint32_t rDock = ((uint32_t (*)(id, SEL))objc_msgSend)(dockLink, getReasonSel);
        expect(rA == kDKHighFrameRateReasonUIKit,
               [NSString stringWithFormat:@"existing UI DisplayLink A receives QuartzCore highFrameRateReason (got=0x%x class=%@)",
                rA, NSStringFromClass(object_getClass(uiA))]);
        expect(rNew == kDKHighFrameRateReasonUIKit,
               [NSString stringWithFormat:@"new UI DisplayLink receives QuartzCore highFrameRateReason (got=0x%x)", rNew]);
        expect(rDock == kDKHighFrameRateReasonUIKit,
               [NSString stringWithFormat:@"DYe Dock DisplayLink receives QuartzCore highFrameRateReason (got=0x%x)", rDock]);
        // Host writes its own reason while active -> stays UIKit ProMotion reason while active, remembered for OFF.
        ((void (*)(id, SEL, uint32_t))objc_msgSend)(uiA, setReasonSel, 0x00100001u);
        uint32_t rAfterHost = ((uint32_t (*)(id, SEL))objc_msgSend)(uiA, getReasonSel);
        expect(rAfterHost == kDKHighFrameRateReasonUIKit,
               [NSString stringWithFormat:@"host highFrameRateReason downgrade stays promoted while active (got=0x%x)", rAfterHost]);
    }

    // 7. Scoped ProMotion Info.plist hooks (main bundle + exact key ONLY, both objectForInfoDictionaryKey & infoDictionary).
    expect([[NSBundle.mainBundle objectForInfoDictionaryKey:@"CADisableMinimumFrameDurationOnPhone"] boolValue] == YES,
           @"NSBundle mainBundle returns YES for CADisableMinimumFrameDurationOnPhone while active");
    expect([NSBundle.mainBundle.infoDictionary[@"CADisableMinimumFrameDurationOnPhone"] boolValue] == YES,
           @"NSBundle mainBundle.infoDictionary contains CADisableMinimumFrameDurationOnPhone=YES while active");
    CFTypeRef cfVal = CFBundleGetValueForInfoDictionaryKey(CFBundleGetMainBundle(),
                                                           CFSTR("CADisableMinimumFrameDurationOnPhone"));
    expect(cfVal == kCFBooleanTrue,
           @"CFBundleGetValueForInfoDictionaryKey returns kCFBooleanTrue for main bundle while active");
    NSBundle *uikitBundle = [NSBundle bundleForClass:UIView.class];
    expect([uikitBundle objectForInfoDictionaryKey:@"CADisableMinimumFrameDurationOnPhone"] == nil,
           @"non-main NSBundle is never intercepted");
    expect(uikitBundle.infoDictionary[@"CADisableMinimumFrameDurationOnPhone"] == nil,
           @"non-main NSBundle.infoDictionary is never intercepted");

    // 8. CALayer -addAnimation:forKey: applies 120Hz (+ highFrameRateReason) to a copy for UI layers and skips AVPlayerLayer & slow breath.
    CALayer *uiLayer = [CALayer layer];
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.duration = 0.25;
    [uiLayer addAnimation:fade forKey:@"ui.fade"];
    CAAnimation *attachedUI = [uiLayer animationForKey:@"ui.fade"];
    expect(attachedUI != nil && attachedUI.preferredFrameRateRange.preferred == 120.0f,
           @"UI CALayer animation copy receives 120Hz preferredFrameRateRange");
    expect(fade.preferredFrameRateRange.preferred == 0.0f,
           @"caller original CAAnimation object is not mutated in place");
    if ([attachedUI respondsToSelector:getReasonSel]) {
        uint32_t animReason = ((uint32_t (*)(id, SEL))objc_msgSend)(attachedUI, getReasonSel);
        expect(animReason == kDKHighFrameRateReasonUIKit,
               [NSString stringWithFormat:@"UI CALayer animation copy receives QuartzCore highFrameRateReason (got=0x%x)", animReason]);
        uint32_t origAnimReason = ((uint32_t (*)(id, SEL))objc_msgSend)(fade, getReasonSel);
        expect(origAnimReason == 0u,
               [NSString stringWithFormat:@"caller original CAAnimation highFrameRateReason is not mutated (got=0x%x)", origAnimReason]);
    }

    CABasicAnimation *breath = [CABasicAnimation animationWithKeyPath:@"opacity"];
    breath.duration = 2.2;
    breath.repeatCount = HUGE_VALF;
    [uiLayer addAnimation:breath forKey:@"slow.breath"];
    CAAnimation *attachedBreath = [uiLayer animationForKey:@"slow.breath"];
    expect(attachedBreath != nil && attachedBreath.preferredFrameRateRange.preferred == 0.0f,
           @"long infinite breathing animation is skipped");

    AVPlayerLayer *playerLayer = [AVPlayerLayer layer];
    CABasicAnimation *videoFade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    videoFade.duration = 0.25;
    [playerLayer addAnimation:videoFade forKey:@"media.fade"];
    CAAnimation *attachedMedia = [playerLayer animationForKey:@"media.fade"];
    expect(attachedMedia != nil && attachedMedia.preferredFrameRateRange.preferred == 0.0f,
           @"AVPlayerLayer animations are excluded from 120Hz override");

    // 9. Late-loaded mock host classes (AWEDisplayLinkDegradeManager / AWEProMotionFPSBooster).
    registerLateLoadedHostClasses();
    DKRefreshRateProbeHostAdaptersNow();
    Class degradeCls = NSClassFromString(@"AWEDisplayLinkDegradeManager");
    id degradeMgr = ((id (*)(id, SEL))objc_msgSend)(degradeCls, NSSelectorFromString(@"sharedInstance"));
    expect(gMockDegradeDisabled == YES, @"verified AWEDisplayLinkDegradeManager disables host degrade while active");
    NSInteger liveFPS = ((NSInteger (*)(id, SEL))objc_msgSend)(degradeMgr, NSSelectorFromString(@"degradeFPS"));
    expect(liveFPS == 120, @"verified AWEDisplayLinkDegradeManager.degradeFPS returns 120 while active");
    expect(gMockBoosterStartCalls >= 1 && gMockBoosterLastFPS == 120 && gMockBoosterLastDuration >= 5.0,
           @"verified AWEProMotionFPSBooster invoked with 120fps and valid duration");

    // Host tries to re-enable degrade (disable = NO) while Global 120Hz is ON -> blocked now, remembered for restore.
    ((void (*)(id, SEL, BOOL))objc_msgSend)(degradeMgr, NSSelectorFromString(@"setDisableDegradeOperation:"), NO);
    expect(gMockDegradeDisabled == YES, @"host attempt to re-enable degrade stays disabled while active");

    // 10. Background -> pauses active state; foreground -> resumes cleanly.
    DKRefreshRateSetTestingOverrides(120, 0);
    expect(!DKRefreshRateIsActive(), @"entering background deactivates Global 120Hz cleanly");
    DKRefreshRateSetTestingOverrides(120, 1);
    expect(DKRefreshRateIsActive(), @"returning to foreground re-activates Global 120Hz cleanly");

    // 11. Weak-reference / invalidate leak check: target must deallocate after DisplayLink invalidate.
    __weak MockWeakLifecycleTarget *weakTarget = nil;
    @autoreleasepool {
        MockWeakLifecycleTarget *tempTarget = [MockWeakLifecycleTarget new];
        weakTarget = tempTarget;
        CADisplayLink *ephemeral = [CADisplayLink displayLinkWithTarget:tempTarget selector:@selector(step:)];
        expect(ephemeral.preferredFrameRateRange.preferred == 120.0f, @"ephemeral UI link receives 120Hz");
        [ephemeral invalidate];
    }
    expect(weakTarget == nil, @"coordinator retains zero strong references to DisplayLink targets");

    // 12. Toggle OFF (backup reset / undo / manual OFF) -> exact latest host intent restored, DYe Dock keeps 120Hz!
    [defaults setBool:NO forKey:DKKeyGlobalHighRefreshRate];
    gRegisteredOnChange();
    expect(!DKRefreshRateIsActive(), @"Global 120Hz deactivates on toggle OFF");
    expect(uiA.preferredFrameRateRange.minimum == 24.0f && uiA.preferredFrameRateRange.maximum == 60.0f
           && uiA.preferredFrameRateRange.preferred == 48.0f,
           @"UI link A restores LATEST recorded host range (24-60 pref 48)");
    expect(uiB.preferredFrameRateRange.minimum == 0.0f && uiB.preferredFrameRateRange.maximum == 0.0f
           && uiB.preferredFrameRateRange.preferred == 0.0f,
           @"UI link B restores CAFrameRateRangeDefault");
    expect(uiC.preferredFramesPerSecond == 24,
           @"UI link C restores recorded scalar preferredFramesPerSecond (24)");
    expect(dockLink.preferredFrameRateRange.minimum == 60.0f && dockLink.preferredFrameRateRange.maximum == 120.0f,
           @"toggling OFF preserves DYe Dock's native 60-120Hz policy instead of forcing 60Hz");
    if (linkStoresReasonSPI) {
        uint32_t restoredA = ((uint32_t (*)(id, SEL))objc_msgSend)(uiA, getReasonSel);
        uint32_t restoredB = ((uint32_t (*)(id, SEL))objc_msgSend)(uiB, getReasonSel);
        uint32_t dockOffReason = ((uint32_t (*)(id, SEL))objc_msgSend)(dockLink, getReasonSel);
        expect(restoredA == 0x00100001u,
               [NSString stringWithFormat:@"UI link A restores latest recorded host highFrameRateReason on toggle OFF (got=0x%x)", restoredA]);
        expect(restoredB == 0u,
               [NSString stringWithFormat:@"UI link B restores default 0 highFrameRateReason on toggle OFF (got=0x%x)", restoredB]);
        expect(dockOffReason == kDKHighFrameRateReasonUIKit,
               [NSString stringWithFormat:@"DYe Dock retains highFrameRateReason on ProMotion when Global 120Hz is OFF (got=0x%x)", dockOffReason]);
    }
    expect(gMockDegradeDisabled == NO,
           @"AWEDisplayLinkDegradeManager restores host's latest disableDegradeOperation intent (NO)");
    NSInteger restoredFPS = ((NSInteger (*)(id, SEL))objc_msgSend)(degradeMgr, NSSelectorFromString(@"degradeFPS"));
    expect(restoredFPS == 60, @"AWEDisplayLinkDegradeManager.degradeFPS restores original 60 when OFF");
    expect(gMockBoosterStopCalls >= 1, @"AWEProMotionFPSBooster stopBoost invoked on toggle OFF");
    expect([NSBundle.mainBundle objectForInfoDictionaryKey:@"CADisableMinimumFrameDurationOnPhone"] == nil,
           @"ProMotion Info.plist hook returns original value immediately when OFF");
    expect(NSBundle.mainBundle.infoDictionary[@"CADisableMinimumFrameDurationOnPhone"] == nil,
           @"NSBundle.mainBundle.infoDictionary is unmutated and clean when OFF");

    // 13. Diagnostics contains all 5 distinct sections plus highFrameRateReason & UIUpdateLink telemetry.
    NSString *diag = DKRefreshRateDiagnostics();
    expect([diag containsString:@"[1. 硬件能力]"]
           && [diag containsString:@"[2. 请求策略]"]
           && [diag containsString:@"[3. 链路覆盖]"]
           && [diag containsString:@"[4. 回调实测]"]
           && [diag containsString:@"[5. 能力边界]"]
           && [diag containsString:@"highFrameRateReason"]
           && [diag containsString:@"UIUpdateLink"],
           @"diagnostics exposes all 5 sections plus QuartzCore highFrameRateReason and UIUpdateLink telemetry");

    [uiA invalidate];
    [uiB invalidate];
    [uiC invalidate];
    [uiNew invalidate];
    [mediaLink invalidate];
    [diagLink invalidate];
    [dockLink invalidate];
    DKRefreshRateSetTestingOverrides(0, -1);
}

@interface RefreshRateTestDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation RefreshRateTestDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    (void)application; (void)options;
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [UIViewController new];
    [self.window makeKeyAndVisible];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSString *result;
        @try {
            runRefreshRateRuntimeTests();
            result = [NSString stringWithFormat:@"PASS %lu Global 120Hz runtime coordinator checks\n%@",
                      (unsigned long)gChecks, DKRefreshRateDiagnostics()];
        } @catch (NSException *ex) {
            result = [NSString stringWithFormat:@"FAIL after %lu checks: %@\n%@",
                      (unsigned long)gChecks, ex.reason, DKRefreshRateDiagnostics()];
        }
        NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        [result writeToFile:[docs stringByAppendingPathComponent:@"refresh-rate-result.txt"]
                 atomically:YES encoding:NSUTF8StringEncoding error:nil];
    });
    return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(RefreshRateTestDelegate.class));
    }
}
