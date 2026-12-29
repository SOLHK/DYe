#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../src/Features/RefreshRate/DKRefreshRatePolicy.h"

static unsigned gChecks = 0;

#define CHECK(cond)                                                                      \
    do {                                                                                 \
        gChecks++;                                                                       \
        if (!(cond)) {                                                                   \
            fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);              \
            exit(1);                                                                     \
        }                                                                                \
    } while (0)

static void test_screen_capabilities_and_clamping(void) {
    CHECK(!DKRefreshRateSupportsHighRefresh(60));
    CHECK(!DKRefreshRateSupportsHighRefresh(0));
    CHECK(!DKRefreshRateSupportsHighRefresh(-1));
    CHECK(DKRefreshRateSupportsHighRefresh(80));
    CHECK(DKRefreshRateSupportsHighRefresh(90));
    CHECK(DKRefreshRateSupportsHighRefresh(120));

    CHECK(DKRefreshRateTargetFPS(60) == 60);
    CHECK(DKRefreshRateTargetFPS(0) == 60);
    CHECK(DKRefreshRateTargetFPS(90) == 90);
    CHECK(DKRefreshRateTargetFPS(120) == 120);
    CHECK(DKRefreshRateTargetFPS(144) == 120);

    // 60Hz screen must NEVER produce an illegal >60Hz CAFrameRateRange.
    DKRefreshRange clamped60 = DKRefreshRateClampRange(60.0f, 120.0f, 120.0f, 60);
    CHECK(DKRefreshRateRangeIsLegal(clamped60, 60));
    CHECK(clamped60.minimum == 60.0f && clamped60.maximum == 60.0f && clamped60.preferred == 60.0f);

    DKRefreshRange inverted = DKRefreshRateClampRange(100.0f, 80.0f, 200.0f, 120);
    CHECK(DKRefreshRateRangeIsLegal(inverted, 120));
    CHECK(inverted.minimum == 80.0f && inverted.maximum == 80.0f && inverted.preferred == 80.0f);

    DKRefreshRange nanRange = DKRefreshRateClampRange(NAN, INFINITY, -5.0f, 120);
    CHECK(DKRefreshRateRangeIsLegal(nanRange, 120));
    CHECK(nanRange.maximum == 120.0f && nanRange.minimum <= nanRange.preferred && nanRange.preferred <= nanRange.maximum);

    DKRefreshRange zeroRange = DKRefreshRateClampRange(0.0f, 0.0f, 0.0f, 60);
    CHECK(DKRefreshRateRangeIsDefault(zeroRange));
    CHECK(DKRefreshRateRangeIsLegal(zeroRange, 60));
    CHECK(!DKRefreshRateRangeIsLegal((DKRefreshRange){60.0f, 120.0f, 120.0f}, 60));
}

static void test_client_policies(void) {
    // Global 120Hz ON + foreground + 120Hz screen
    DKRefreshRange rApp = DKRefreshRateRangeForClient(DKRefreshRateClientAppRequest, 1, 1, 120);
    CHECK(rApp.minimum == 120.0f && rApp.maximum == 120.0f && rApp.preferred == 120.0f);
    CHECK(DKRefreshRateRangeIsLegal(rApp, 120));

    // Global 120Hz ON + background -> inactive
    DKRefreshRange rBg = DKRefreshRateRangeForClient(DKRefreshRateClientAppRequest, 1, 0, 120);
    CHECK(DKRefreshRateRangeIsDefault(rBg));

    // Global 120Hz ON + 60Hz screen -> inactive (no >60Hz requests)
    DKRefreshRange r60 = DKRefreshRateRangeForClient(DKRefreshRateClientUIOverride, 1, 1, 60);
    CHECK(DKRefreshRateRangeIsDefault(r60));

    // Global 120Hz OFF on 120Hz screen -> Dock, TopBar and Naloia PRESERVE 120Hz native policy!
    DKRefreshRange dockOff = DKRefreshRateRangeForClient(DKRefreshRateClientDock, 0, 1, 120);
    CHECK(dockOff.minimum == 60.0f && dockOff.maximum == 120.0f && dockOff.preferred == 120.0f);
    DKRefreshRange topOff = DKRefreshRateRangeForClient(DKRefreshRateClientTopBar, 0, 1, 120);
    CHECK(topOff.minimum == 60.0f && topOff.maximum == 120.0f && topOff.preferred == 120.0f);
    DKRefreshRange topOn = DKRefreshRateRangeForClient(DKRefreshRateClientTopBar, 1, 1, 120);
    CHECK(topOn.minimum == 120.0f && topOn.maximum == 120.0f && topOn.preferred == 120.0f);
    DKRefreshRange top60 = DKRefreshRateRangeForClient(DKRefreshRateClientTopBar, 1, 1, 60);
    CHECK(DKRefreshRateRangeIsLegal(top60, 60) && top60.maximum == 60.0f);
    DKRefreshRange naloiaOff = DKRefreshRateRangeForClient(DKRefreshRateClientNaloia, 0, 1, 120);
    CHECK(naloiaOff.minimum == 60.0f && naloiaOff.maximum == 120.0f && naloiaOff.preferred == 120.0f);

    // Dock & Naloia on 60Hz screen -> strictly legal 60/60/60 (fixes hardcoded 60/120/120)
    DKRefreshRange naloia60 = DKRefreshRateRangeForClient(DKRefreshRateClientNaloia, 0, 1, 60);
    CHECK(DKRefreshRateRangeIsLegal(naloia60, 60));
    CHECK(naloia60.minimum == 60.0f && naloia60.maximum == 60.0f && naloia60.preferred == 60.0f);

    // AudioVisualizer active: 30..60 when OFF, 120 when ON on 120Hz, 30..60 on 60Hz
    DKRefreshRange vizOff = DKRefreshRateRangeForClient(DKRefreshRateClientAudioVizActive, 0, 1, 120);
    CHECK(vizOff.minimum == 30.0f && vizOff.maximum == 60.0f && vizOff.preferred == 60.0f);
    DKRefreshRange vizOn = DKRefreshRateRangeForClient(DKRefreshRateClientAudioVizActive, 1, 1, 120);
    CHECK(vizOn.minimum == 120.0f && vizOn.maximum == 120.0f && vizOn.preferred == 120.0f);
    DKRefreshRange vizOn60 = DKRefreshRateRangeForClient(DKRefreshRateClientAudioVizActive, 1, 1, 60);
    CHECK(vizOn60.maximum == 60.0f && DKRefreshRateRangeIsLegal(vizOn60, 60));

    // AudioVisualizer settled: stays low-power 8..15 even when Global 120Hz is ON
    DKRefreshRange vizSettled = DKRefreshRateRangeForClient(DKRefreshRateClientAudioVizSettled, 1, 1, 120);
    CHECK(vizSettled.minimum == 8.0f && vizSettled.maximum == 15.0f && vizSettled.preferred == 10.0f);
}

static void test_host_intent_alternation(void) {
    DKDisplayLinkHostIntent intent = DKDisplayLinkIntentDefaultValue();
    CHECK(intent.kind == DKDisplayLinkIntentDefault);

    DKDisplayLinkIntentRecordRange(&intent, (DKRefreshRange){30.0f, 60.0f, 60.0f});
    CHECK(intent.kind == DKDisplayLinkIntentRange && intent.range.preferred == 60.0f);

    DKDisplayLinkIntentRecordScalar(&intent, 30);
    CHECK(intent.kind == DKDisplayLinkIntentScalarFPS && intent.preferredFPS == 30);

    DKDisplayLinkIntentRecordInterval(&intent, 2);
    CHECK(intent.kind == DKDisplayLinkIntentFrameInterval && intent.frameInterval == 2);

    DKDisplayLinkIntentRecordRange(&intent, (DKRefreshRange){0.0f, 0.0f, 0.0f});
    CHECK(intent.kind == DKDisplayLinkIntentDefault);

    DKDisplayLinkIntentRecordScalar(&intent, -10);
    CHECK(intent.kind == DKDisplayLinkIntentScalarFPS && intent.preferredFPS == 0);

    DKDisplayLinkIntentRecordRange(&intent, (DKRefreshRange){24.0f, 60.0f, 48.0f});
    CHECK(intent.kind == DKDisplayLinkIntentRange && intent.range.minimum == 24.0f && intent.range.preferred == 48.0f);

    CHECK(kDKHighFrameRateReasonUIKit == 0x0010002Bu);
    CHECK(intent.hasHighFrameRateReason == 0 && intent.highFrameRateReason == 0u);
    DKDisplayLinkIntentRecordReason(&intent, 0x00100001u);
    CHECK(intent.hasHighFrameRateReason == 1 && intent.highFrameRateReason == 0x00100001u);
}

static void test_displaylink_classification(void) {
    // DYe-owned
    CHECK(DKRefreshRateClassifyDisplayLink("DKFeedDockSpring", "advance:") == DKDisplayLinkClassDyeOwned);
    CHECK(DKRefreshRateClassifyDisplayLink("DKTopBarMotionDisplayTarget", "step:") == DKDisplayLinkClassDyeOwned);
    CHECK(DKRefreshRateClassifyDisplayLink("DKNaloiaDisplayLinkProxy", "tick:") == DKDisplayLinkClassDyeOwned);
    CHECK(DKRefreshRateClassifyDisplayLink("DKAudioVisualizerDriver", "tick:") == DKDisplayLinkClassDyeOwned);
    CHECK(DKRefreshRateClassifyDisplayLink("DKRefreshRateAppLinkProxy", "onAppRefreshTick:") == DKDisplayLinkClassDyeOwned);
    CHECK(DKRefreshRateClassifyDisplayLink("DKVideoSwitchDisplayLinkProxy", "onTick:") == DKDisplayLinkClassDyeOwned);

    // Media / Video / Audio / Camera / Live encoder / Metal excluded
    const char *mediaClasses[] = {
        "TTVideoEnginePlayer", "AVPlayerItemVideoOutput", "AWEDPlayerViewController",
        "IESLivePlayerController", "IESLiveCommonTaskScheduler", "AWELivePreStreamViewController",
        "LiveCorePublisher", "ByteRTCEngine",
        "VERecordSession", "TECameraCapture", "IESMMCamera", "NLEPlayerImpl",
        "MTKView", "CAMetalLayerProxy", "AudioEngineClock", "VideoDecoderPipeline",
    };
    for (size_t i = 0; i < sizeof(mediaClasses) / sizeof(mediaClasses[0]); i++) {
        CHECK(DKRefreshRateClassifyDisplayLink(mediaClasses[i], "step:") == DKDisplayLinkClassMediaExcluded);
    }
    CHECK(DKRefreshRateClassifyDisplayLink("NSProxyWrapper", "displayPixelBuffer:") == DKDisplayLinkClassMediaExcluded);
    CHECK(DKRefreshRateClassifyDisplayLink("GenericTarget", "renderVideoFrame:") == DKDisplayLinkClassMediaExcluded);
    CHECK(DKRefreshRateClassifyDisplayLink("GenericTarget", "encodeFrame:") == DKDisplayLinkClassMediaExcluded);

    // Captured alongside the active feed Dock on 41.7. Only visual links get the UI override.
    CHECK(DKRefreshRateClassifyDisplayLink("AWEUITaskDelaySpreadExecutor", "_displayLinkDidUpdate:") == DKDisplayLinkClassSchedulerExcluded);
    CHECK(DKRefreshRateClassifyDisplayLink("DDanmakuTimeDriver", "displayLinkDidTriggered:") == DKDisplayLinkClassMediaExcluded);
    CHECK(DKRefreshRateClassifyDisplayLink("DKDiagFrameTarget", "tick:") == DKDisplayLinkClassDiagnosticExcluded);
    CHECK(DKRefreshRateClassifyDisplayLink("DKInsDockDisplayTarget", "step:") == DKDisplayLinkClassDyeOwned);
    CHECK(DKRefreshRateClassifyDisplayLink("DDanmakuPlayerView", "tick:") == DKDisplayLinkClassUIEligible);

    // Diagnostic / FPS monitors excluded
    const char *diagClasses[] = {
        "YYFPSLabel", "AWEPerfFPSMonitor", "HMDMonitorManager",
        "FluencyMonitor", "FrameDropDetector", "LagMonitor",
    };
    for (size_t i = 0; i < sizeof(diagClasses) / sizeof(diagClasses[0]); i++) {
        CHECK(DKRefreshRateClassifyDisplayLink(diagClasses[i], "tick:") == DKDisplayLinkClassDiagnosticExcluded);
    }

    // UI-eligible across feed, comments, search, mall, chat, profile, settings, live UI, camera UI, WebKit UI
    const char *uiClasses[] = {
        "_UIUpdateCycleDebugLayer", "UIScrollView", "UIViewPropertyAnimator",
        "AWEFeedTableView", "AWECommentPanelController", "AWESearchResultViewController",
        "AWEMallFeedViewController", "AWEIMMessageListViewController", "AWEUserProfileViewController",
        "AWESettingBaseViewController", "AWEStudioUISheetAnimator", "IESLiveGiftAnimationView",
        "IESLiveDanmakuView", "LOTAnimationView", "YYAnimatedImageView", "WKScrollView",
    };
    for (size_t i = 0; i < sizeof(uiClasses) / sizeof(uiClasses[0]); i++) {
        CHECK(DKRefreshRateClassifyDisplayLink(uiClasses[i], "tick:") == DKDisplayLinkClassUIEligible);
    }
}

static void test_caanimation_policy(void) {
    CHECK(DKRefreshRateShouldApplyToAnimation(0.25, 0.0f, 0) == 1);
    CHECK(DKRefreshRateShouldApplyToAnimation(0.45, 1.0f, 0) == 1);
    CHECK(DKRefreshRateShouldApplyToAnimation(0.0, 0.0f, 0) == 0);
    CHECK(DKRefreshRateShouldApplyToAnimation(NAN, 0.0f, 0) == 0);
    CHECK(DKRefreshRateShouldApplyToAnimation(0.30, 0.0f, 1) == 0);          // media layer
    CHECK(DKRefreshRateShouldApplyToAnimation(2.2, 1e20f, 0) == 0);         // infinite slow breathing
    CHECK(DKRefreshRateShouldApplyToAnimation(0.35, 1e20f, 0) == 1);        // fast continuous spinner/marquee
}

static void test_ring_buffer_telemetry(void) {
    DKRefreshRateRing ring;
    DKRefreshRateRingReset(&ring);

    // Feed 300 steady 120Hz frames (wraps 128-slot ring multiple times) + 3 intentional hitches.
    double t = 10.0;
    for (int i = 0; i < 300; i++) {
        double dt = (i == 220 || i == 250) ? 0.018 : (i == 275 ? 0.032 : (1.0 / 120.0));
        t += dt;
        DKRefreshRateRingRecord(&ring, t, 120);
    }
    // Simulate background pause -> reset clock -> resume 5 seconds later must NOT add a hitch.
    DKRefreshRateRingResetClock(&ring);
    t += 5.0;
    DKRefreshRateRingRecord(&ring, t, 120);
    t += 1.0 / 120.0;
    DKRefreshRateRingRecord(&ring, t, 120);

    DKRefreshRateRingSummary s = DKRefreshRateRingSummarize(&ring);
    CHECK(s.sampleCount == DKRefreshRateRingCapacity);
    CHECK(s.totalCallbacks == 302);
    CHECK(s.hitchCount == 3);
    CHECK(s.severeHitchCount == 1);
    CHECK(fabs(s.p50Ms - 1000.0 / 120.0) < 0.05);
    CHECK(fabs(s.estimatedHz - 120.0) < 1.0);
    CHECK(s.maxMs >= 31.9 && s.maxMs <= 32.1);

    DKRefreshRateRingReset(&ring);
    DKRefreshRateRingRecord(&ring, t, 120);
    DKRefreshRateRingRecord(&ring, t, 120);
    DKRefreshRateRingRecord(&ring, t - 0.012, 120);
    DKRefreshRateRingRecord(&ring, t + 1.0 / 120.0, 120);
    CHECK(ring.totalCallbacks == 4 && ring.sampleCount == 1);
    CHECK(ring.hitchCount == 0 && fabs(ring.intervalsMs[0] - 1000.0/120.0) < 1e-6);
    CHECK(!DKRefreshRateIsHitch(1000.0 / 60.0, 60));
    CHECK(DKRefreshRateIsHitch(1000.0 / 60.0, 120));
    CHECK(DKRefreshRateIsHitch(1000.0 / 30.0, 60));
}

int main(void) {
    test_screen_capabilities_and_clamping();
    test_client_policies();
    test_host_intent_alternation();
    test_displaylink_classification();
    test_caanimation_policy();
    test_ring_buffer_telemetry();
    printf("PASS: %u refresh-rate policy, classification, intent, and telemetry checks\n", gChecks);
    return 0;
}
