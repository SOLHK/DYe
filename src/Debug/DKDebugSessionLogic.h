#ifndef DKDebugSessionLogic_h
#define DKDebugSessionLogic_h

#include <math.h>
#include <string.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    DKDebugSessionOutcomeUnknown = 0,
    DKDebugSessionOutcomeCrashedWithReport = 1,
    DKDebugSessionOutcomeFrozenForceKilled = 2,
    DKDebugSessionOutcomeStalledInterrupted = 3,
    DKDebugSessionOutcomeSwipedFromAppSwitcher = 4,
    DKDebugSessionOutcomeSwipedSceneDisconnected = 5,
    DKDebugSessionOutcomeSwipedInAppSwitcherInactive = 6,
    DKDebugSessionOutcomeTerminatedFromBackground = 7,
    DKDebugSessionOutcomeInterruptedInForeground = 8,
    DKDebugSessionOutcomeRecordingDisabled = 9
} DKDebugSessionOutcomeKind;

static inline const char *DKDebugSessionOutcomeName(DKDebugSessionOutcomeKind kind) {
    switch (kind) {
        case DKDebugSessionOutcomeCrashedWithReport:
            return "crashed_with_metrickit_report";
        case DKDebugSessionOutcomeFrozenForceKilled:
            return "frozen_main_thread_force_killed";
        case DKDebugSessionOutcomeStalledInterrupted:
            return "stalled_main_thread_interrupted";
        case DKDebugSessionOutcomeSwipedFromAppSwitcher:
            return "swiped_away_from_app_switcher";
        case DKDebugSessionOutcomeSwipedSceneDisconnected:
            return "swiped_away_scene_disconnected";
        case DKDebugSessionOutcomeSwipedInAppSwitcherInactive:
            return "swiped_away_in_app_switcher_inactive";
        case DKDebugSessionOutcomeTerminatedFromBackground:
            return "terminated_from_background_or_swiped";
        case DKDebugSessionOutcomeInterruptedInForeground:
            return "interrupted_in_foreground_without_exit_callback";
        case DKDebugSessionOutcomeRecordingDisabled:
            return "recording_disabled";
        case DKDebugSessionOutcomeUnknown:
        default:
            return "exit_reason_unknown";
    }
}

static inline int DKDebugSessionIsSwipeKillLikely(DKDebugSessionOutcomeKind kind) {
    switch (kind) {
        case DKDebugSessionOutcomeFrozenForceKilled:
        case DKDebugSessionOutcomeStalledInterrupted:
        case DKDebugSessionOutcomeSwipedFromAppSwitcher:
        case DKDebugSessionOutcomeSwipedSceneDisconnected:
        case DKDebugSessionOutcomeSwipedInAppSwitcherInactive:
        case DKDebugSessionOutcomeTerminatedFromBackground:
            return 1;
        default:
            return 0;
    }
}

static inline DKDebugSessionOutcomeKind DKDebugClassifyPreviousSessionOutcome(
    const char *phase,
    int hasUnrecoveredStall,
    double lastStallDelayMs,
    int sawSceneDisconnect,
    int sawWillTerminate,
    int matchedCrashReport) {
    const char *p = phase ? phase : "";
    if (matchedCrashReport) {
        return DKDebugSessionOutcomeCrashedWithReport;
    }
    if (strcmp(p, "recording_disabled") == 0) {
        return DKDebugSessionOutcomeRecordingDisabled;
    }
    if (hasUnrecoveredStall && isfinite(lastStallDelayMs) && lastStallDelayMs >= 250.0) {
        return (lastStallDelayMs >= 1500.0)
            ? DKDebugSessionOutcomeFrozenForceKilled
            : DKDebugSessionOutcomeStalledInterrupted;
    }
    if (sawWillTerminate || strcmp(p, "terminated") == 0) {
        return DKDebugSessionOutcomeSwipedFromAppSwitcher;
    }
    if (sawSceneDisconnect || strcmp(p, "scene_disconnected") == 0) {
        return DKDebugSessionOutcomeSwipedSceneDisconnected;
    }
    if (strcmp(p, "inactive") == 0) {
        return DKDebugSessionOutcomeSwipedInAppSwitcherInactive;
    }
    if (strcmp(p, "background") == 0) {
        return DKDebugSessionOutcomeTerminatedFromBackground;
    }
    if (strcmp(p, "foreground") == 0 || strcmp(p, "starting") == 0) {
        return DKDebugSessionOutcomeInterruptedInForeground;
    }
    return DKDebugSessionOutcomeUnknown;
}

// Determines whether an ongoing unrecovered main-thread stall should flush an updated
// duration to disk on the independent watchdog queue.
// Schedule: 0.25s -> 0.75s -> 1.50s -> 3.00s -> 5.00s -> every +2.50s thereafter.
static inline int DKDebugShouldEscalateOngoingStall(double elapsedSec, double lastRecordedSec) {
    if (!isfinite(elapsedSec) || elapsedSec < 0.25) return 0;
    if (!isfinite(lastRecordedSec) || lastRecordedSec <= 0.0) return 1;
    if (elapsedSec <= lastRecordedSec + 0.05) return 0;
    static const double kMilestones[] = { 0.75, 1.50, 3.00, 5.00 };
    for (size_t i = 0; i < sizeof(kMilestones) / sizeof(kMilestones[0]); i++) {
        if (lastRecordedSec < kMilestones[i] && elapsedSec >= kMilestones[i]) {
            return 1;
        }
    }
    if (elapsedSec >= 5.00 && (elapsedSec - lastRecordedSec) >= 2.50) {
        return 1;
    }
    return 0;
}

// Returns the target snapshot tier (1 = >=1.0s, 2 = >=3.0s, 3 = >=8.0s) when a new
// main-thread stack + diagnostic ring freeze snapshot should be persisted; 0 otherwise.
static inline int DKDebugNextFreezeSnapshotTier(double elapsedSec, int capturedTier) {
    if (!isfinite(elapsedSec)) return 0;
    if (elapsedSec >= 8.00 && capturedTier < 3) return 3;
    if (elapsedSec >= 3.00 && capturedTier < 2) return 2;
    if (elapsedSec >= 1.00 && capturedTier < 1) return 1;
    return 0;
}

static inline const char *DKDebugStallTierName(double delayMs) {
    if (!isfinite(delayMs) || delayMs < 100.0) return "normal";
    if (delayMs >= 5000.0) return "hang_5000ms";
    if (delayMs >= 1500.0) return "stall_1500ms";
    if (delayMs >= 250.0) return "freeze_250ms";
    return "micro_100ms";
}

#ifdef __cplusplus
}
#endif

#endif /* DKDebugSessionLogic_h */
