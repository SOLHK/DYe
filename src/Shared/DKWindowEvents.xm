// 统一分发当前窗口的触摸。保留 UIKit 的事件、命中视图和手势优先级。
#import "DKGlassTabBar.h"
#import "DKGlassMotion.h"
#import "DKInstagramStyle.h"
#import "DKInteractionAnimations.h"
#import "DKProfileSwipeWorks.h"
#import "DKSmartClean.h"
#import "DKTabBarCollapse.h"
#import "DKVideoSwitchSpeed.h"

%hook UIWindow
- (void)sendEvent:(UIEvent *)event {
    if (event.type != UIEventTypeTouches || !NSThread.isMainThread) {
        %orig;
        return;
    }
    NSSet<UITouch *> *touches = [event touchesForWindow:self];
    BOOL began = NO, active = NO, finished = NO;
    UITouch *tap = nil;
    for (UITouch *touch in touches) {
        UITouchPhase phase = touch.phase;
        BOOL end = phase == UITouchPhaseEnded || phase == UITouchPhaseCancelled;
        began |= phase == UITouchPhaseBegan;
        active |= !end;
        finished |= end;
        if (!tap && (phase == UITouchPhaseBegan || phase == UITouchPhaseEnded)) tap = touch;
    }
    BOOL trackIdle = (began || finished) && DKSmartCleanEnabled() && DKSmartCleanTracksWindow(self);
    if (trackIdle && active) DKSmartCleanWindowSetTouching(self, YES);
    if (began) DKGlassMotionTouch(self, YES);
    if (tap) DKInstagramRecordTap(self, tap);
    if (began) DKVideoSwitchSpeedObserveWindowEvent(self, touches, NO);

    BOOL suppress = DKTabBarHapticBeginTouches(touches);
    @try {
        DKInteractionObserveTouches(self, touches);
        %orig;
    } @finally {
        if (suppress) DKTabBarHapticEndScope();
        if (finished && !active) DKGlassMotionTouch(self, NO);
        if (trackIdle && !active) DKSmartCleanWindowSetTouching(self, NO);
    }
    // 点按、暂停、点赞及原生滚动回调完成后，才允许结束翻页接管与判定主页入口。
    if (finished && !active) DKVideoSwitchSpeedObserveWindowEvent(self, touches, YES);
    // 最后一指取消时，先让底栏看到左滑接管状态，再清理本次主页手势。
    DKTabBarCollapseObserveContact(self, touches);
    DKProfileSwipeObserveWindowEvent(self, touches);
}
%end
