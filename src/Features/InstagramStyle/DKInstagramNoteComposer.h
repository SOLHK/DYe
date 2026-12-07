//
//  DKInstagramNoteComposer.h
//  DYKiller / Dye
//
//  Instagram 共享状态便签（消息页好友动态首格 + 个人主页头像气泡共用）读写存储与编辑弹窗。
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

extern NSNotificationName const DKInstagramSelfNoteDidChangeNotification;

/// 读取当前用户自定义的 Instagram 状态便签（为空表示尚未设置）。
NSString * _Nullable DKInstagramReadSelfNote(void);

/// 保存或清空当前用户的状态便签，并广播通知即时同步消息页与个人主页气泡。
void DKInstagramSaveSelfNote(NSString * _Nullable noteText);

/// 弹出 Instagram 风格便签编辑浮层（平滑近临界阻尼动画，支持清空与保存）。
void DKInstagramPresentNoteComposer(UIWindow *window,
                                    UIImage * _Nullable avatarImage,
                                    void (^ _Nullable onSaved)(NSString * _Nullable text));

#ifdef __cplusplus
}
#endif

/// 供消息页与个人主页复用的 Instagram 思考云朵便签气泡视图。
@interface DKInstagramNoteBubbleView : UIControl
@property (nonatomic, copy, nullable) NSString *noteText;
@property (nonatomic, copy) NSString *placeholderText;
@property (nonatomic, assign) BOOL darkTheme;
- (CGSize)preferredBubbleSizeWithMaxWidth:(CGFloat)maxWidth;
@end

NS_ASSUME_NONNULL_END
