// 作品开始展示时同步目录：晚到的行由既有元素栈布局入口补登。
// 滑回已构建的作品时元素只重写栏目底色、栈不重排，栏目背景透明在这里重新应用。
#import "DKPlaybackCatalog.h"
#import "DKPlaybackClean.h"
#import "DKInfoAppearance.h"
#import "DKInteractionAppearance.h"
#import "DKRelatedBarBackground.h"
#import "DKSmartClean.h"
#import "DouyinHeaders.h"

%hook AWEPlayInteractionViewController
- (void)setIsDisplaying:(BOOL)displaying {
    BOOL changed = self.isDisplaying != displaying;
    %orig;
    DKSmartCleanPlaybackDidChange(self, displaying);
    if (changed && DKSmartCleanEnabled()) {
        UIView *slots[] = { self.leftContainerView, self.rightContainerView, self.bottomContainerView };
        for (NSUInteger index = 0; index < sizeof(slots) / sizeof(slots[0]); index++) {
            UIView *slot = slots[index];
            if (![slot isKindOfClass:%c(AWEElementStackView)]) continue;
            AWEElementStackView *stack = (AWEElementStackView *)slot;
            if (displaying) {
                [stack setNeedsLayout];
                [stack layoutIfNeeded];
            } else {
                DKPlaybackCleanRestoreSmartStack(stack);
                DKInfoAppearanceRestoreSmartStack(stack);
                DKInteractionAppearanceRestoreSmartStack(stack);
            }
        }
    }
    if (!displaying) return;
    DKPlaybackCatalogRecordController(self);
    DKRelatedBarBackgroundApplyStack(self.bottomContainerView);
}
%end
