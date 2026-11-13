// 作品开始展示时同步目录：晚到的行由既有元素栈布局入口补登。
// 滑回已构建的作品时可能只重写栏目底色，重新同步相关栏目背景。
#import "DKPlaybackCatalog.h"
#import "DKMusicEntryGlass.h"
#import "DKRelatedBarBackground.h"
#import "DouyinHeaders.h"

%hook AWEPlayInteractionViewController
- (void)setIsDisplaying:(BOOL)displaying {
    %orig;
    if (!displaying) return;
    DKPlaybackCatalogRecordController(self);
    if ([self respondsToSelector:@selector(leftContainerView)]) {
        DKMusicEntryGlassApplyStack(self.leftContainerView);
    }
    DKRelatedBarBackgroundApplyStack(self.bottomContainerView);
}
%end
