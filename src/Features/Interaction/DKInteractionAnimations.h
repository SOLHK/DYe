#pragma once
#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif
BOOL DKInteractionMotionEnabled(void);
void DKInteractionSearchMotion(UIView *surface, UIView *button, UIView *panel, BOOL opening);
void DKInteractionObserveTouches(UIWindow *window, UIEvent *event);
void DKInteractionNotifyBottomTabSwitch(NSInteger fromSlot, NSInteger toSlot);
void DKInteractionPulseTabGlyph(UIView *glyphOrButton);
#ifdef __cplusplus
}
#endif
