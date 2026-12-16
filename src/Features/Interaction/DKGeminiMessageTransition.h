#pragma once
#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

// Returns YES while a Gemini iOS style message-list <-> chat-detail transition is actively running.
BOOL DKGeminiMessageTransitionInFlight(void);

// Returns YES when the given controller participates in the Gemini iOS message/chat stack transition
// (so competing inner vertical sublayer bounces should yield to the unified horizontal card glide).
BOOL DKGeminiMessageTransitionHandlesController(UIViewController *controller);

#ifdef __cplusplus
}
#endif
