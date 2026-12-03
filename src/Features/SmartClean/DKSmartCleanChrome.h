#import <UIKit/UIKit.h>
#import "DKSmartClean.h"

#ifdef __cplusplus
extern "C" {
#endif

BOOL DKSmartCleanChromeIsHidden(UIView *view);
BOOL DKSmartCleanInheritsChromeFade(UIView *view, DKSmartCleanRule rule, NSString *component);
void DKFeedTopChromeApplyDockPose(UIWindow *window, UIView *container, CGFloat progress, CGFloat shellY);

#ifdef __cplusplus
}
#endif
