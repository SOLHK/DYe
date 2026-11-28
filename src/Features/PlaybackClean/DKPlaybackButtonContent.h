#import <UIKit/UIKit.h>

// 统一按钮内的图标、单行标题和尾箭头，原生视图继续接收点击。
@interface DKPlaybackButtonContent : UIView
@property (nonatomic, strong, readonly) UILabel *titleLabel;
@property (nonatomic, assign) BOOL darkInk;
- (instancetype)initWithSymbol:(NSString *)symbol;
- (void)setTitle:(NSString *)title;
@end

#ifdef __cplusplus
extern "C" {
#endif
NSString *DKPlaybackButtonTitle(UIView *row);
#ifdef __cplusplus
}
#endif
