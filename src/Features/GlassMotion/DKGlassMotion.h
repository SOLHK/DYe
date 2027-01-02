#pragma once
#import <UIKit/UIKit.h>
#ifdef __cplusplus
extern "C" {
#endif
extern NSString *const DKGlassMotionSettingsKey;
void DKGlassMotionPage(UIViewController *leaf, UIViewController *hud, BOOL playing);
void DKGlassMotionPageHidden(UIViewController *leaf);
void DKGlassMotionPlaying(UIViewController *leaf, BOOL playing);
void DKGlassMotionTouch(UIWindow *window, BOOL down);
void DKGlassMotionDockChanged(void);
void DKGlassMotionReload(void);
NSString *DKGlassMotionDiagnostics(void);
#ifdef __cplusplus
}
#endif
