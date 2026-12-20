#pragma once
#import <UIKit/UIKit.h>

#if DK_ENABLE_DIAGNOSTICS
#ifdef __cplusplus
extern "C" {
#endif

NSDictionary *DKCommentFieldStates(NSDictionary *values);
void DKCommentProbeSetEnabled(BOOL enabled);
NSDictionary *DKCommentProbeSnapshot(UIWindow *window);
NSArray *DKCommentVisibleRowDiagnostics(UIWindow *window, NSDictionary *responseRows);

#ifdef __cplusplus
}
#endif
#endif
