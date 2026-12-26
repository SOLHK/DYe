// Let UIKit lay the incoming stacks out together before display. Their existing
// layout hook applies visibility, registers rows and restores the related-bar background.
#import "DKPlaybackClean.h"
#import "DKHDRControls.h"
#import "DKInfoAppearance.h"
#import "DKInteractionAppearance.h"
#import "DKSmartCleanPolicy.h"
#import "DouyinHeaders.h"

%hook AWEPlayInteractionViewController
- (void)setIsDisplaying:(BOOL)displaying {
    BOOL changed = self.isDisplaying != displaying;
    if (changed && !displaying) DKHDREnd(self);
    %orig;
    DKSmartCleanPlaybackDidChange(self, displaying);
    if (displaying) DKHDRAppear(self);
    if (!changed) {
        if (displaying) {
            [self.leftContainerView setNeedsLayout];
            [self.bottomContainerView setNeedsLayout];
        }
        return;
    }
    if (!displaying && !DKSmartCleanEnabled()) return;
    BOOL keepRows = !displaying && DKSmartCleanKeepsPresetRows(self);
    UIView *slots[] = { self.leftContainerView, self.rightContainerView, self.bottomContainerView };
    for (NSUInteger index = 0; index < sizeof(slots) / sizeof(slots[0]); index++) {
        UIView *slot = slots[index];
        if (![slot isKindOfClass:%c(AWEElementStackView)]) continue;
        AWEElementStackView *stack = (AWEElementStackView *)slot;
        if (displaying || (keepRows && DKSmartCleanCurrentMode() == DKSmartCleanModeLight)) {
            [stack setNeedsLayout];
        } else {
            DKPlaybackCleanRestoreStackKeepingBadges(stack, keepRows);
            if (keepRows) [stack setNeedsLayout];
            DKInfoAppearanceRestoreSmartStack(stack);
            DKInteractionAppearanceRestoreSmartStack(stack);
        }
    }
}
%end
