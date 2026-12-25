#pragma once
#import "DKHDRControls.h"

#ifdef __cplusplus
extern "C" {
#endif

void DKHDRCollectTargets(UIViewController *page, DKHDRVisitor visit);
void DKHDRUpdateColors(UIViewController *page, unsigned mask, CGFloat exposure);
NSUInteger DKHDRBoundTargetCount(void);
NSDictionary *DKHDRColorDiagnosticsDict(void);
NSString *DKHDRColorDiagnosticsText(void);
void DKHDRRecordUnsupportedControl(NSString *name, NSString *reason);
void DKHDRResetUnsupportedControls(void);

/// 供 YYTextAsyncLayer setContents: hook 调用：仅当图层已由 DKHDRColors 绑定且处于 HDR 增强态时，
/// 将 8-bit 渲染位图提升为 16-bit half-float Extended Linear sRGB CGImageRef（返回 CF_RETURNS_RETAINED，否则返回 NULL）。
CGImageRef DKHDRPromoteYYLayerContentsIfBound(CALayer *layer, CGImageRef rawImage) CF_RETURNS_RETAINED;

#ifdef __cplusplus
}
#endif
