//
//  DKInfoAppearance.h
//  DYKiller
//
//  视频左下昵称与文案区域的外观定制：透明度、缩放与上移。
//

#ifndef DKInfoAppearance_h
#define DKInfoAppearance_h

#import <UIKit/UIKit.h>

@class AWEElementStackView;

#ifdef __cplusplus
extern "C" {
#endif

/// 元素栈一行（AWEBaseElementView）的元素对象；不是元素行时返回 nil。
id DKInfoRowElement(UIView *row);

/// 左侧信息栈布局后应用外观；不是左侧栈时直接返回。由元素栈的统一布局入口调用。
void DKInfoAppearanceApplyStack(AWEElementStackView *stack);

/// 左侧信息栈内可见内容的最大底边（栈局部坐标）；没有可见内容时为 NAN。
CGFloat DKInfoAppearanceContentBottom(UIView *stack);

/// 左侧信息栈当前的自动让位偏移量（正值上移，负值下移）。
CGFloat DKInfoAppearanceAutomaticLift(UIView *stack);

/// 动态底栏联动自动让位：与手动上移由同一 transform 所有者合成，互不覆盖。
void DKInfoAppearanceSetAutomaticLift(UIView *stack, CGFloat lift);

/// 设置改变后立即刷新当前页面上的左侧信息栈。
void DKInfoAppearanceRefresh(void);

/// 输出当前可见左侧信息栈的状态，供调试探针使用。
NSString *DKInfoAppearanceStatus(void);

#ifdef __cplusplus
}
#endif

#endif /* DKInfoAppearance_h */
