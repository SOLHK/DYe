//
//  DKTabBarHaptic.xm
//  DYKiller / Dye
//
//  功能：关闭底栏点击震动（DKKeyTabBarDisableHaptic）。
//  覆盖范围：
//   - Instagram 风格五栏液态玻璃底栏（DKInstagramDockView / DKInsManagedTabBar）
//   - 悬浮液态玻璃底栏与独立拍摄圆键（DKGlassTabBar）
//   - 抖音原生底栏（AWENormalModeTabBar / AWENormalModeTabBarController / AWENormalModeTabBarButton）
//   - iOS 26/27 原生 _UITabBarPlatterView / _UILiquidLensView 系统级触觉反馈
//  实现原则：仅在底栏触摸/点击作用域或绑定到底栏视图的反馈生成器上拦截，
//  并在任何非底栏区域新触摸开始时立刻清零尾窗，绝不误伤点赞、关注等其他页面震动。
//

#import "DKGlassTabBar.h"
#import "DKDiagnosticRecorder.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"

#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdlib.h>
#import <string.h>

@interface AWENormalModeTabBarButton : UIButton
- (void)onTouchUpInside:(id)sender;
- (long long)validIndex;
@end

static NSInteger gTabBarHapticScopeDepth = 0;
static CFTimeInterval gTabBarHapticSuppressUntil = 0.0;
static const CFTimeInterval kDKTabBarHapticTailWindow = 0.25;

static inline BOOL DKTabBarHapticDisabled(void) {
    return DKPrefBool(DKKeyTabBarDisableHaptic);
}

static BOOL DKViewIsBottomTabBar(UIView *view) {
    if (!view) return NO;
    UITabBar *glassBar = DKGlassTabBarCurrent();
    UIView *glassHost = DKGlassBarHostCurrent();
    UIView *glassPlus = DKGlassPlusKeyCurrent();
    UIView *glassPlatter = DKGlassPlatterCurrent();
    UIView *glassCollapsed = DKGlassTabBarCollapsedHitView();
    Class awemeBarClass = objc_getClass("AWENormalModeTabBar");
    Class insDockClass = objc_getClass("DKInstagramDockView");
    Class insTabBarClass = objc_getClass("DKInsManagedTabBar");

    UIView *cur = view;
    for (int depth = 0; cur && depth < 14; depth++, cur = cur.superview) {
        if (cur == glassBar || cur == glassHost || cur == glassPlus
            || cur == glassPlatter || cur == glassCollapsed) {
            return YES;
        }
        if ((awemeBarClass && [cur isKindOfClass:awemeBarClass])
            || (insDockClass && [cur isKindOfClass:insDockClass])
            || (insTabBarClass && [cur isKindOfClass:insTabBarClass])) {
            return YES;
        }
    }
    return NO;
}

static inline void DKTabBarHapticBeginScope(void) {
    if (!NSThread.isMainThread) return;
    gTabBarHapticScopeDepth++;
    CFTimeInterval until = CACurrentMediaTime() + kDKTabBarHapticTailWindow;
    if (until > gTabBarHapticSuppressUntil) gTabBarHapticSuppressUntil = until;
}

void DKTabBarHapticEndScope(void) {
    if (!NSThread.isMainThread) return;
    if (gTabBarHapticScopeDepth > 0) gTabBarHapticScopeDepth--;
    CFTimeInterval until = CACurrentMediaTime() + kDKTabBarHapticTailWindow;
    if (until > gTabBarHapticSuppressUntil) gTabBarHapticSuppressUntil = until;
}

static inline void DKTabBarHapticClearWindow(void) {
    if (!NSThread.isMainThread) return;
    if (gTabBarHapticScopeDepth == 0) gTabBarHapticSuppressUntil = 0.0;
}

static BOOL DKTabBarHapticShouldSuppressForGenerator(id generator) {
    if (!NSThread.isMainThread || !DKTabBarHapticDisabled()) return NO;
    if (gTabBarHapticScopeDepth > 0 || CACurrentMediaTime() <= gTabBarHapticSuppressUntil) {
        return YES;
    }
    if (generator && [generator respondsToSelector:@selector(view)]) {
        id attached = ((id (*)(id, SEL))objc_msgSend)(generator, @selector(view));
        if ([attached isKindOfClass:UIView.class] && DKViewIsBottomTabBar((UIView *)attached)) {
            return YES;
        }
    }
    return NO;
}

static BOOL DKMethodMatchesSignature(Class cls, SEL sel, const char *retPrefix,
                                     unsigned int expectedArgs,
                                     const char *const *argPrefixes) {
    if (!cls || !sel) return NO;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;
    if (method_getNumberOfArguments(m) != expectedArgs) return NO;

    char *ret = method_copyReturnType(m);
    BOOL ok = (ret != NULL && strncmp(ret, retPrefix, strlen(retPrefix)) == 0);
    free(ret);
    if (!ok) return NO;

    for (unsigned int i = 2; i < expectedArgs; i++) {
        const char *want = argPrefixes[i - 2];
        if (!want) continue;
        char *arg = method_copyArgumentType(m, i);
        BOOL match = (arg != NULL && strncmp(arg, want, strlen(want)) == 0);
        free(arg);
        if (!match) return NO;
    }
    return YES;
}

#pragma mark - 作用域追踪：UIWindow 触摸分发与抖音底栏点击入口

BOOL DKTabBarHapticBeginTouches(NSSet<UITouch *> *touches) {
    BOOL suppress = DKTabBarHapticDisabled();
    BOOL recording = DKDiagnosticRecorderIsEnabled();
    if (!suppress && !recording) return NO;
    // 触点归属在按下时确定。连续拖动复用同一触点，避免每帧查找 14 层祖先。
    static __weak UITouch *lastTouch;
    static BOOL lastWasTabBar;
    BOOL hasOtherBegan = NO;
    for (UITouch *touch in touches) {
        if (touch.phase == UITouchPhaseBegan || lastTouch != touch) {
            lastTouch = touch;
            lastWasTabBar = DKViewIsBottomTabBar(touch.view);
        }
        if (recording && touch.phase != UITouchPhaseMoved && touch.phase != UITouchPhaseStationary) {
            DKDiagnosticTabTouch(lastWasTabBar && touches.count == 1 ? touch : nil);
        }
        if (lastWasTabBar && suppress) {
            DKTabBarHapticBeginScope();
            return YES;
        }
        if (touch.phase == UITouchPhaseBegan) hasOtherBegan = YES;
    }
    if (suppress && hasOtherBegan) DKTabBarHapticClearWindow();
    return NO;
}

%group DKTabBarHapticBase

%hook UIImpactFeedbackGenerator

- (void)impactOccurred {
    if (DKTabBarHapticShouldSuppressForGenerator(self)) return;
    %orig;
}

- (void)impactOccurredWithIntensity:(CGFloat)intensity {
    if (DKTabBarHapticShouldSuppressForGenerator(self)) return;
    %orig;
}

%end

%hook UISelectionFeedbackGenerator

- (void)selectionChanged {
    if (DKTabBarHapticShouldSuppressForGenerator(self)) return;
    %orig;
}

%end

%hook UINotificationFeedbackGenerator

- (void)notificationOccurred:(UINotificationFeedbackType)notificationType {
    if (DKTabBarHapticShouldSuppressForGenerator(self)) return;
    %orig;
}

%end

%end // DKTabBarHapticBase

#pragma mark - 抖音原生底栏控制器与按钮作用域

%group DKTabBarHapticAwemeTap

%hook AWENormalModeTabBarController

- (void)tabBarButtonDidTouchUpInside:(id)button gestureRecognizer:(id)gesture {
    BOOL recording = DKDiagnosticRecorderIsEnabled();
    NSInteger index = recording && [button respondsToSelector:@selector(validIndex)]
        ? (NSInteger)[(AWENormalModeTabBarButton *)button validIndex] : -1;
    BOOL ownSample = recording && DKDiagnosticTabBegin(@"native", index, (UITabBarController *)self);
    BOOL suppress = DKTabBarHapticDisabled();
    if (suppress) DKTabBarHapticBeginScope();
    DKDiagnosticTabNativeCall(YES);
    %orig;
    DKDiagnosticTabNativeCall(NO);
    if (suppress) DKTabBarHapticEndScope();
    if (ownSample) DKDiagnosticTabEnd();
}

%end

%end

%group DKTabBarHapticAwemePlus

%hook AWENormalModeTabBarController

- (void)plusTabBarButtonDidClick:(id)button {
    if (!DKTabBarHapticDisabled()) {
        %orig;
        return;
    }
    DKTabBarHapticBeginScope();
    %orig;
    DKTabBarHapticEndScope();
}

%end

%end

%group DKTabBarHapticAwemeButton

%hook AWENormalModeTabBarButton

- (void)onTouchUpInside:(id)sender {
    if (!DKTabBarHapticDisabled()) {
        %orig;
        return;
    }
    DKTabBarHapticBeginScope();
    %orig;
    DKTabBarHapticEndScope();
}

%end

%end

#pragma mark - iOS 17.5+ 带位置触觉入口

%group DKTabBarHapticImpactAtLocation

%hook UIImpactFeedbackGenerator

- (void)impactOccurredAtLocation:(CGPoint)location {
    if (DKTabBarHapticShouldSuppressForGenerator(self)) return;
    %orig;
}

%end

%end

%group DKTabBarHapticImpactIntensityAtLocation

%hook UIImpactFeedbackGenerator

- (void)impactOccurredWithIntensity:(CGFloat)intensity atLocation:(CGPoint)location {
    if (DKTabBarHapticShouldSuppressForGenerator(self)) return;
    %orig;
}

%end

%end

%group DKTabBarHapticSelectionAtLocation

%hook UISelectionFeedbackGenerator

- (void)selectionChangedAtLocation:(CGPoint)location {
    if (DKTabBarHapticShouldSuppressForGenerator(self)) return;
    %orig;
}

%end

%end

%group DKTabBarHapticNotificationAtLocation

%hook UINotificationFeedbackGenerator

- (void)notificationOccurred:(UINotificationFeedbackType)notificationType atLocation:(CGPoint)location {
    if (DKTabBarHapticShouldSuppressForGenerator(self)) return;
    %orig;
}

%end

%end

#pragma mark - UIKit 内部 UIFeedbackGenerator 兜底（拦截 iOS 26 液态玻璃透镜私有反馈生成器）

%group DKTabBarHapticPlayFeedback

%hook UIFeedbackGenerator

- (void)_playFeedback:(id)feedback {
    if (DKTabBarHapticShouldSuppressForGenerator(self)) return;
    %orig;
}

%end

%end

%group DKTabBarHapticPlayFeedbackAtLocation

%hook UIFeedbackGenerator

- (void)_playFeedback:(id)feedback atLocation:(CGPoint)location {
    if (DKTabBarHapticShouldSuppressForGenerator(self)) return;
    %orig;
}

%end

%end

%group DKTabBarHapticPlayFeedbackManaged

%hook UIFeedbackGenerator

- (void)_playFeedback:(id)feedback
withMinimumIntervalPassed:(double)interval
                since:(double *)since
prefersManagedFeedbackSession:(BOOL)managed {
    if (DKTabBarHapticShouldSuppressForGenerator(self)) return;
    %orig;
}

%end

%end

%ctor {
    %init(DKTabBarHapticBase);

    Class tabCtrlClass = objc_getClass("AWENormalModeTabBarController");
    if (tabCtrlClass) {
        if (class_getInstanceMethod(tabCtrlClass, @selector(tabBarButtonDidTouchUpInside:gestureRecognizer:))) {
            %init(DKTabBarHapticAwemeTap);
        }
        if (class_getInstanceMethod(tabCtrlClass, @selector(plusTabBarButtonDidClick:))) {
            %init(DKTabBarHapticAwemePlus);
        }
    }
    Class tabBtnClass = objc_getClass("AWENormalModeTabBarButton");
    if (tabBtnClass && class_getInstanceMethod(tabBtnClass, @selector(onTouchUpInside:))) {
        %init(DKTabBarHapticAwemeButton);
    }

    if (class_getInstanceMethod(UIImpactFeedbackGenerator.class, @selector(impactOccurredAtLocation:))) {
        %init(DKTabBarHapticImpactAtLocation);
    }
    if (class_getInstanceMethod(UIImpactFeedbackGenerator.class, @selector(impactOccurredWithIntensity:atLocation:))) {
        %init(DKTabBarHapticImpactIntensityAtLocation);
    }
    if (class_getInstanceMethod(UISelectionFeedbackGenerator.class, @selector(selectionChangedAtLocation:))) {
        %init(DKTabBarHapticSelectionAtLocation);
    }
    if (class_getInstanceMethod(UINotificationFeedbackGenerator.class, @selector(notificationOccurred:atLocation:))) {
        %init(DKTabBarHapticNotificationAtLocation);
    }

    const char *play1Args[] = { "@" };
    if (DKMethodMatchesSignature(UIFeedbackGenerator.class, @selector(_playFeedback:), "v", 3, play1Args)) {
        %init(DKTabBarHapticPlayFeedback);
    }
    const char *playLocArgs[] = { "@", "{CGPoint=" };
    if (DKMethodMatchesSignature(UIFeedbackGenerator.class, @selector(_playFeedback:atLocation:), "v", 4, playLocArgs)) {
        %init(DKTabBarHapticPlayFeedbackAtLocation);
    }
    const char *playManagedArgs[] = { "@", "d", "^d", "B" };
    if (DKMethodMatchesSignature(UIFeedbackGenerator.class,
                                 @selector(_playFeedback:withMinimumIntervalPassed:since:prefersManagedFeedbackSession:),
                                 "v", 6, playManagedArgs)) {
        %init(DKTabBarHapticPlayFeedbackManaged);
    }
}
