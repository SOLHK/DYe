#import <UIKit/UIKit.h>
@class AWESettingItemModel;

#ifdef __cplusplus
extern "C" {
#endif
AWESettingItemModel *DKQuickClearIconSetting(dispatch_block_t refresh);
UIImage *DKQuickClearCustomIcon(dispatch_block_t ready);
#ifdef __cplusplus
}
#endif
