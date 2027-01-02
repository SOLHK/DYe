#pragma once
#import <UIKit/UIKit.h>
#import "DKPlaybackTiming.h"
#import "DouyinHeaders.h"

@class AFDFastSpeedView, DKPBRateRoute;

// One session is owned by one selected leaf, for exactly one work and playerController.
@interface DKPlaybackSession : NSObject {
@public
    DKRateWindow samples;
    DKSegmentClock segment;
}
@property(nonatomic, weak) AWEPlayVideoViewController *leaf;
@property(nonatomic, copy) NSString *workID;
@property(nonatomic, weak) id decoder;
@property(nonatomic, strong) DKPBRateRoute *route;
@property(nonatomic, weak) id engineTarget;
@property(nonatomic, weak) id extendedPlayer;
@property(nonatomic, weak) id enabledController;
@property(nonatomic, weak) id pressOwner;
@property(nonatomic, weak) UIViewController *pressPage;
@property(nonatomic, weak) id speedManager;
@property(nonatomic, weak) UIGestureRecognizer *gesture;
@property(nonatomic, weak) UIWindow *gestureWindow;
@property(nonatomic) CGPoint pressStart;
@property(nonatomic) CGSize pressSize;
@property(nonatomic, weak) AFDFastSpeedView *speedView;
@property(nonatomic, weak) UIView *slider;
@property(nonatomic) double beforeWrite, lastWrite, requested, accepted, reported, realSpeed, measured, confirmed, beforePress, manualRate;
@property(nonatomic) double duration, returnRate, meterStart, engineInput, nativeRate, overrideRate, pressRate;
@property(nonatomic) BOOL handled, manual, writing, pressing, locked, engineTried, sampling, active, loaded, dragging;
@property(nonatomic) BOOL ownsRate, nativePress, extended, markerOwned, enablingRate;
@property(nonatomic) NSUInteger generation;
@property(nonatomic, copy) NSString *rateSource, *nativeSource, *overrideSource, *kernelName, *gestureSource, *callbackSource;
@property(nonatomic, strong) NSNumber *dynamicSpeedFlag;
@property(nonatomic, copy) NSString *matched, *failure;
@property(nonatomic, strong) NSTimer *timer;
@property(nonatomic, strong) UIView *marks;
@property(nonatomic, strong) UIButton *cancel;
- (void)refreshMarks;
- (void)clearSegment;
- (void)showMenu;
- (void)report:(NSString *)event;
- (BOOL)prepareSpeedRange:(double)input;
- (void)enableRateSelectionOn:(id)controller;
@end

#ifdef __cplusplus
extern "C" {
#endif
AWEPlayVideoViewController *DKPBSelectedLeaf(NSString *workID);
BOOL DKPBHeld(AWEPlayVideoViewController *vc);
void DKPBForgetGuard(AWEPlayVideoViewController *vc);
void DKPBCheckForegroundOptions(void);
void DKPBEnforceReturn(AWEPlayVideoViewController *vc);
void DKPBHandleGesture(id source, SEL selector, UIGestureRecognizer *gesture, IMP original);
void DKPBPressOwnerLeaving(id owner, id data);
void DKPBLockChanged(id owner, BOOL locked);
double DKPBPressValue(id owner, SEL selector, double native);
DKPlaybackSession *DKPBCurrentSession(NSString *workID, BOOL create);
double DKPBPosition(DKPlaybackSession *session);
double DKPBCurrentRate(DKPlaybackSession *session);
void DKPBWake(DKPlaybackSession *session);
void DKPBStartSegment(DKPlaybackSession *session);
void DKPBShowPrompt(UIResponder *responder, NSString *title, NSString *subtitle);
void DKPBUpdateSpeedView(AFDFastSpeedView *view);
void DKPBRefreshBadges(DKPlaybackSession *session);
void DKPBUserSelectedNativeRate(id menu, double rate);
void DKPBPresentRates(UIViewController *presenter, NSString *title, NSString *note, double current, void (^commit)(double));
#ifdef __cplusplus
}
#endif
