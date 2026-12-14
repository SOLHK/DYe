#import <Foundation/Foundation.h>

@class UIView;

#ifdef __cplusplus
extern "C" {
#endif

/// 刷新主页作品的发布时间、地区与双列卡片高度。
void DKProfilePublishInfoRefresh(void);
NSString *DKProfileLatestVisibleWorkLocation(UIView *profileView);
void DKProfileEnsureVisibleWorkCoversInView(UIView *profileView);

#ifdef __cplusplus
}
#endif
