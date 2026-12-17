//
//  DKInstagramMoreSheetView.h
//  DYKiller / Dye
//
//  Instagram Reels 第六键「=」悬浮圆角底部操作面板：
//   - 完整还原 Instagram Reels 三段分组浅灰圆角卡片 + 顶部拖条；
//   - 顶部音频头展示当前视频真实音乐封面/作者头像与音频标题，点击直达去听音乐；
//   - 内置 拍同款、合拍和拼接、听抖音、保存视频（无水印）、播放与更多选项、不感兴趣、举报（红字），全部接入真实原生交互；
//   - 支持点击遮罩或下拉手势 Q 弹收起，退场零残留视图。
//

#ifndef DKInstagramMoreSheetView_h
#define DKInstagramMoreSheetView_h

#import <UIKit/UIKit.h>

@interface DKInstagramMoreSheetView : UIView

@property (nonatomic, copy) void (^onTapMusic)(void);
@property (nonatomic, copy) void (^onTapShootSame)(void);
@property (nonatomic, copy) void (^onTapDuet)(void);
@property (nonatomic, copy) void (^onTapListenDouyin)(void);
@property (nonatomic, copy) void (^onTapSaveMedia)(void);
@property (nonatomic, copy) void (^onTapMoreNative)(void);
@property (nonatomic, copy) void (^onTapDislike)(void);
@property (nonatomic, copy) void (^onTapReport)(void);

@property (nonatomic, strong, readonly) UIView *sheetContainer;
@property (nonatomic, copy, readonly) NSString *audioTitle;

+ (instancetype)presentInWindow:(UIWindow *)window
                          style:(NSInteger)style
                     audioTitle:(NSString *)audioTitle
                  audioSubtitle:(NSString *)audioSubtitle
                     coverImage:(UIImage *)coverImage
                       coverURL:(NSString *)coverURL
                      configure:(void (^)(DKInstagramMoreSheetView *sheet))configure;

- (void)dismissAnimated:(BOOL)animated completion:(void (^)(void))completion;

@end

#endif /* DKInstagramMoreSheetView_h */
