// Let UIKit lay the incoming stacks out together before display. Their existing
// layout hook applies visibility, registers rows and restores the related-bar background.
#import "DKPlaybackClean.h"
#import "DKInfoAppearance.h"
#import "DKInteractionAppearance.h"
#import "DKSmartClean.h"
#import "DouyinHeaders.h"

%hook AWEPlayInteractionViewController
- (void)setIsDisplaying:(BOOL)displaying {
    BOOL changed = self.isDisplaying != displaying;
    %orig;
    DKSmartCleanPlaybackDidChange(self, displaying);
    if (!changed) {
        if (displaying) {
            [self.leftContainerView setNeedsLayout];
            [self.bottomContainerView setNeedsLayout];
        }
        return;
    }
    if (!displaying && !DKSmartCleanEnabled()) return;
    UIView *slots[] = { self.leftContainerView, self.rightContainerView, self.bottomContainerView };
    for (NSUInteger index = 0; index < sizeof(slots) / sizeof(slots[0]); index++) {
        UIView *slot = slots[index];
        if (![slot isKindOfClass:%c(AWEElementStackView)]) continue;
        AWEElementStackView *stack = (AWEElementStackView *)slot;
        if (displaying) {
            [stack setNeedsLayout];
        } else {
            DKPlaybackCleanRestoreSmartStack(stack);
            DKInfoAppearanceRestoreSmartStack(stack);
            DKInteractionAppearanceRestoreSmartStack(stack);
        }
    }
}
%end
