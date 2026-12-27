#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../src/Debug/DKDebugSessionLogic.h"

static int gChecks = 0;

static void expect_true(int cond, const char *msg) {
    gChecks++;
    if (!cond) {
        fprintf(stderr, "FAIL: %s\n", msg);
        exit(1);
    }
}

static void test_session_exit_and_swipe_kill_classification(void) {
    // 1. Frozen main thread (>= 1500ms unrecovered stall) + user swipes away from App Switcher / force kills:
    DKDebugSessionOutcomeKind frozenKill = DKDebugClassifyPreviousSessionOutcome(
        "foreground", 1, 19840.0, 0, 0, 0);
    expect_true(frozenKill == DKDebugSessionOutcomeFrozenForceKilled,
                "19.8s unrecovered stall classifies as frozen_main_thread_force_killed");
    expect_true(strcmp(DKDebugSessionOutcomeName(frozenKill), "frozen_main_thread_force_killed") == 0,
                "exact outcome string for frozen force-kill");
    expect_true(DKDebugSessionIsSwipeKillLikely(frozenKill) == 1,
                "frozen force-kill marks swipeKillLikely = 1");

    // 2. Shorter unrecovered stall (250..1499ms) interrupted before escalation:
    DKDebugSessionOutcomeKind shortStallKill = DKDebugClassifyPreviousSessionOutcome(
        "foreground", 1, 418.0, 0, 0, 0);
    expect_true(shortStallKill == DKDebugSessionOutcomeStalledInterrupted,
                "418ms unrecovered stall classifies as stalled_main_thread_interrupted");
    expect_true(DKDebugSessionIsSwipeKillLikely(shortStallKill) == 1,
                "stalled interrupt marks swipeKillLikely = 1");

    // 3. Explicit UIApplicationWillTerminate observed when swiping card away:
    DKDebugSessionOutcomeKind termSwipe = DKDebugClassifyPreviousSessionOutcome(
        "terminated", 0, 0.0, 0, 1, 0);
    expect_true(termSwipe == DKDebugSessionOutcomeSwipedFromAppSwitcher,
                "WillTerminate classifies as swiped_away_from_app_switcher");
    expect_true(DKDebugSessionIsSwipeKillLikely(termSwipe) == 1,
                "WillTerminate swipe marks swipeKillLikely = 1");

    // 4. UISceneDidDisconnect observed when swiping scene away in App Switcher:
    DKDebugSessionOutcomeKind sceneSwipe = DKDebugClassifyPreviousSessionOutcome(
        "scene_disconnected", 0, 0.0, 1, 0, 0);
    expect_true(sceneSwipe == DKDebugSessionOutcomeSwipedSceneDisconnected,
                "UISceneDidDisconnect classifies as swiped_away_scene_disconnected");
    expect_true(DKDebugSessionIsSwipeKillLikely(sceneSwipe) == 1,
                "Scene disconnect marks swipeKillLikely = 1");

    // 5. User pulls up App Switcher (phase -> inactive) and swipes app card away (iOS sends SIGKILL directly):
    DKDebugSessionOutcomeKind inactiveSwipe = DKDebugClassifyPreviousSessionOutcome(
        "inactive", 0, 0.0, 0, 0, 0);
    expect_true(inactiveSwipe == DKDebugSessionOutcomeSwipedInAppSwitcherInactive,
                "SIGKILL from inactive App Switcher state classifies as swiped_away_in_app_switcher_inactive");
    expect_true(DKDebugSessionIsSwipeKillLikely(inactiveSwipe) == 1,
                "Inactive App Switcher SIGKILL marks swipeKillLikely = 1");

    // 6. Killed from background (user swipes away later from App Switcher or jetsam):
    DKDebugSessionOutcomeKind bgKill = DKDebugClassifyPreviousSessionOutcome(
        "background", 0, 0.0, 0, 0, 0);
    expect_true(bgKill == DKDebugSessionOutcomeTerminatedFromBackground,
                "Background exit classifies as terminated_from_background_or_swiped");
    expect_true(DKDebugSessionIsSwipeKillLikely(bgKill) == 1,
                "Background termination marks swipeKillLikely = 1");

    // 7.MetricKit crash report takes precedence over generic foreground interrupt:
    DKDebugSessionOutcomeKind crashed = DKDebugClassifyPreviousSessionOutcome(
        "foreground", 0, 0.0, 0, 0, 1);
    expect_true(crashed == DKDebugSessionOutcomeCrashedWithReport,
                "MetricKit crash report classifies as crashed_with_metrickit_report");
    expect_true(DKDebugSessionIsSwipeKillLikely(crashed) == 0,
                "Crash is not marked as user swipe-kill");
}

static void test_stall_escalation_and_freeze_snapshot_tiers(void) {
    // Simulate a 12-second continuous freeze ticked every 200ms on the background watchdog timer.
    double lastRecorded = 0.0;
    int snapshotTier = 0;
    int recordCount = 0;
    int tier1AtMs = 0, tier2AtMs = 0, tier3AtMs = 0;

    for (int step = 1; step <= 60; step++) {
        double elapsed = (double)step * 0.20;
        if (DKDebugShouldEscalateOngoingStall(elapsed, lastRecorded)) {
            recordCount++;
            lastRecorded = elapsed;
        }
        int nextTier = DKDebugNextFreezeSnapshotTier(elapsed, snapshotTier);
        if (nextTier > 0) {
            expect_true(nextTier == snapshotTier + 1, "freeze snapshot tiers advance monotonically 1 -> 2 -> 3");
            snapshotTier = nextTier;
            int ms = (int)llround(elapsed * 1000.0);
            if (nextTier == 1) tier1AtMs = ms;
            else if (nextTier == 2) tier2AtMs = ms;
            else if (nextTier == 3) tier3AtMs = ms;
        }
    }

    // Must escalate at 0.4s (>=0.25), 0.8s (>=0.75), 1.6s (>=1.50), 3.0s, 5.0s, 7.6s, 10.2s -> 7 bounded disk updates!
    expect_true(recordCount == 7, "12s freeze flushes 7 bounded escalation updates without spamming disk every 200ms");
    expect_true(lastRecorded >= 10.0, "final persisted stall duration reflects multi-second freeze instead of staying stuck at 400ms");
    expect_true(tier1AtMs == 1000, "Tier 1 main-thread stack snapshot fires at 1000ms");
    expect_true(tier2AtMs == 3000, "Tier 2 main-thread stack refresh fires at 3000ms");
    expect_true(tier3AtMs == 8000, "Tier 3 main-thread stack refresh fires at 8000ms");

    expect_true(strcmp(DKDebugStallTierName(120.0), "micro_100ms") == 0, "120ms tier");
    expect_true(strcmp(DKDebugStallTierName(418.0), "freeze_250ms") == 0, "418ms tier");
    expect_true(strcmp(DKDebugStallTierName(2100.0), "stall_1500ms") == 0, "2100ms tier");
    expect_true(strcmp(DKDebugStallTierName(9500.0), "hang_5000ms") == 0, "9500ms tier");
}

int main(void) {
    test_session_exit_and_swipe_kill_classification();
    test_stall_escalation_and_freeze_snapshot_tiers();
    printf("PASS: debug_session_logic_test (%d checks)\n", gChecks);
    return 0;
}
