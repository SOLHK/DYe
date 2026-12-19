//
//  DKCommentEmojiScrub.h
//  DYKiller
//
//  Horizontal scrub-to-select & pull-up-to-cancel interaction for the quick
//  emoji accessory bar (AWECommentMiniEmoticonPanelView) with Liquid Glass
//  loupe, sliding pill, and Dock-wave animations.
//

#ifndef DKCommentEmojiScrub_h
#define DKCommentEmojiScrub_h

#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Attaches or refreshes scrub-to-select interaction on AWECommentMiniEmoticonPanelView.
void DKCommentEmojiScrubAttach(UIView *bar);

/// Detaches transient loupe/pill state when the bar leaves the window.
void DKCommentEmojiScrubDetach(UIView *bar);

/// Returns YES if `view` is an internal overlay owned by the emoji scrub controller
/// (so background-mask cleaners leave our Liquid Glass pill/loupe intact).
BOOL DKCommentEmojiScrubOwnsView(UIView *view);

#ifdef __cplusplus
}
#endif

#endif /* DKCommentEmojiScrub_h */
