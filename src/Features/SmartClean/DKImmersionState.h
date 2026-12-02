#ifndef DKImmersionState_h
#define DKImmersionState_h

#include <stdbool.h>
#include <stdint.h>

typedef enum {
    DKCleanNative, DKCleanLightweight, DKCleanCustom,
    DKCleanTransitioning, DKCleanTemporarilyRevealed, DKCleanImmersive
} DKCleanPhase;

typedef struct {
    DKCleanPhase phase;
    bool pending;
    uint64_t generation;
} DKImmersionState;

// An immersive request means playback is stable and idle. Stay revealed until
// this generation's deadline. Every disqualifying event cancels that deadline.
static inline void DKImmersionRequest(DKImmersionState *state, DKCleanPhase requested) {
    if (requested == DKCleanImmersive) {
        if (state->phase != DKCleanImmersive && !state->pending) {
            state->phase = DKCleanTemporarilyRevealed;
            state->pending = true;
            state->generation++;
        }
    } else {
        if (state->pending) state->generation++;
        state->pending = false;
        state->phase = requested;
    }
}

static inline bool DKImmersionFinishIdle(DKImmersionState *state, uint64_t ticket) {
    if (!state->pending || state->generation != ticket) return false;
    state->pending = false;
    state->phase = DKCleanImmersive;
    return true;
}

#endif
