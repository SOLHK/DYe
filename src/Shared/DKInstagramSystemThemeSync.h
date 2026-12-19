#pragma once

#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

void DKInsSyncNativeSystemTheme(UIView *view, BOOL active);
void DKInsSyncNativeSystemThemeWithOptions(UIView *view, BOOL active, BOOL enumerateSubtree);
BOOL DKInsIsNativeSystemThemeSyncing(void);

#ifdef __cplusplus
}
#endif
