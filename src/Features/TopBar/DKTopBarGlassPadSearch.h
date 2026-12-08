#pragma once

#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 仅替换 iPad 搜索胶囊的绘制。传入 nil 恢复原生外观。
void DKTopBarGlassUpdatePadSearch(UIView *iconHost, UIView *nativeEntrance, UIColor *ink);

#ifdef __cplusplus
}
#endif
