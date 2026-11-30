// 底部相关栏目独立位移，由元素栈统一布局入口调用。
#ifndef DKRelatedBarOffset_h
#define DKRelatedBarOffset_h
#import <UIKit/UIKit.h>
#ifdef __cplusplus
extern "C" {
#endif
void DKRelatedBarOffsetApplyStack(UIView *stack);
/// 可见文字/图标的底边（栏目局部坐标）；没有可见内容时为 NAN。
CGFloat DKRelatedBarOffsetContentBottom(UIView *stack);
CGFloat DKRelatedBarOffsetAutomaticLift(UIView *stack);
/// 自动让位与手动上移由同一 transform 所有者合成，避免互相覆盖。
void DKRelatedBarOffsetSetAutomaticLift(UIView *stack, CGFloat lift);
NSString *DKRelatedBarOffsetStatus(void);
#ifdef __cplusplus
}
#endif
#endif
