#pragma once
#import <UIKit/UIKit.h>
#import "DKPlaybackTiming.h"
#import "DouyinHeaders.h"

@class AFDFastSpeedView;

// One session is owned by one selected leaf, for exactly one work and playerController.
@interface DKPlaybackSession : NSObject {
@public
    DKRateWindow samples;
    DKSegmentClock segment;
}
@property(nonatomic, weak) AWEPlayVideoViewController *leaf;
@property(nonatomic, copy) NSString *workID;
@property(nonatomic, weak) id decoder;
@property(nonatomic, weak) id writtenTarget;
@property(nonatomic, weak) id engineTarget;
@property(nonatomic, weak) id extendedPlayer;
@property(nonatomic, weak) id pressOwner;
@property(nonatomic, weak) AFDFastSpeedView *speedView;
@property(nonatomic, weak) UIView *slider;
@property(nonatomic) double beforeWrite, lastWrite, requested, accepted, reported, measured, confirmed, beforePress, manualRate;
@property(nonatomic) double duration, returnRate, meterStart, engineInput;
@property(nonatomic) BOOL handled, manual, writing, pressing, locked, engineTried, sampling, active, loaded, decoderTried, dragging;
@property(nonatomic) NSUInteger generation, corrections;
@property(nonatomic, copy) NSString *matched, *failure;
@property(nonatomic, strong) NSTimer *timer;
@property(nonatomic, strong) UIView *marks;
@property(nonatomic, strong) UIButton *cancel;
- (void)refreshMarks;
- (void)clearSegment;
- (void)showMenu;
- (void)report:(NSString *)event;
- (BOOL)prepareSpeedRange:(double)input;
@end

#ifdef __cplusplus
extern "C" {
#endif
AWEPlayVideoViewController *DKPBSelectedLeaf(NSString *workID);
BOOL DKPBHeld(AWEPlayVideoViewController *vc);
void DKPBForgetGuard(AWEPlayVideoViewController *vc);
void DKPBCheckForegroundOptions(void);
void DKPBEnforceReturn(AWEPlayVideoViewController *vc);
void DKPBPressBegan(id owner);
void DKPBPressEnded(id owner, BOOL locked);
void DKPBLockChanged(id owner, BOOL locked);
double DKPBPressValue(id owner, double native);
void DKPBPressApplied(id owner);
DKPlaybackSession *DKPBCurrentSession(NSString *workID, BOOL create);
double DKPBPosition(DKPlaybackSession *session);
double DKPBCurrentRate(DKPlaybackSession *session);
void DKPBWake(DKPlaybackSession *session);
void DKPBStartSegment(DKPlaybackSession *session);
void DKPBShowPrompt(UIResponder *responder, NSString *title, NSString *subtitle);
void DKPBUpdateSpeedView(AFDFastSpeedView *view);
void DKPBRefreshBadges(DKPlaybackSession *session);
void DKPBUserSelectedNativeRate(double rate);
void DKPBPresentRates(UIViewController *presenter, NSString *title, NSString *note, double current, void (^commit)(double));
#ifdef __cplusplus
}
#endif
