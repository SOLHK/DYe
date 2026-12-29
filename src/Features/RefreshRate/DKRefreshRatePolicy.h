//
//  DKRefreshRatePolicy.h
//  DYKiller / Dye
//
//  Pure C11 refresh-rate policy, DisplayLink classification, host-intent
//  recording, and bounded ring-buffer frame-interval statistics.
//

#ifndef DKRefreshRatePolicy_h
#define DKRefreshRatePolicy_h

#include <ctype.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    float minimum;
    float maximum;
    float preferred;
} DKRefreshRange;

typedef enum {
    DKRefreshRateClientAppRequest = 0,
    DKRefreshRateClientUIOverride = 1,
    DKRefreshRateClientDock = 2,
    DKRefreshRateClientNaloia = 3,
    DKRefreshRateClientAudioVizActive = 4,
    DKRefreshRateClientAudioVizSettled = 5,
    DKRefreshRateClientTopBar = 6,
} DKRefreshRateClient;

// UIKit ProMotion high-frame-rate reason (CAHighFrameRateReasonMake(16, 43) = 0x0010002B).
// Unlocks QuartzCore >60Hz DisplayLink & CAAnimation pacing on ProMotion iPhones even when
// the host app's signed Info.plist does not declare CADisableMinimumFrameDurationOnPhone.
static const uint32_t kDKHighFrameRateReasonUIKit = 0x0010002Bu;

typedef enum {
    DKDisplayLinkClassUIEligible = 0,
    DKDisplayLinkClassDyeOwned = 1,
    DKDisplayLinkClassMediaExcluded = 2,
    DKDisplayLinkClassDiagnosticExcluded = 3,
    DKDisplayLinkClassSchedulerExcluded = 4,
} DKDisplayLinkClass;

typedef enum {
    DKDisplayLinkIntentDefault = 0,
    DKDisplayLinkIntentRange = 1,
    DKDisplayLinkIntentScalarFPS = 2,
    DKDisplayLinkIntentFrameInterval = 3,
} DKDisplayLinkIntentKind;

typedef struct {
    DKDisplayLinkIntentKind kind;
    DKRefreshRange range;
    int64_t preferredFPS;
    int64_t frameInterval;
    uint32_t highFrameRateReason;
    int hasHighFrameRateReason;
} DKDisplayLinkHostIntent;

static inline int DKRefreshRateSupportsHighRefresh(int hardwareMaxFPS) {
    return hardwareMaxFPS > 60;
}

static inline int DKRefreshRateTargetFPS(int hardwareMaxFPS) {
    if (hardwareMaxFPS <= 0) return 60;
    if (hardwareMaxFPS <= 60) return hardwareMaxFPS;
    return hardwareMaxFPS < 120 ? hardwareMaxFPS : 120;
}

static inline int DKRefreshRateRangeIsDefault(DKRefreshRange r) {
    return r.minimum == 0.0f && r.maximum == 0.0f && r.preferred == 0.0f;
}

static inline int DKRefreshRateRangeIsLegal(DKRefreshRange r, int hardwareMaxFPS) {
    if (DKRefreshRateRangeIsDefault(r)) return 1;
    int hw = hardwareMaxFPS > 0 ? hardwareMaxFPS : 60;
    if (!isfinite(r.minimum) || !isfinite(r.maximum) || !isfinite(r.preferred)) return 0;
    if (r.minimum < 1.0f || r.maximum > (float)hw + 1e-4f) return 0;
    if (r.minimum > r.maximum + 1e-4f) return 0;
    if (r.preferred < r.minimum - 1e-4f || r.preferred > r.maximum + 1e-4f) return 0;
    return 1;
}

static inline DKRefreshRange DKRefreshRateClampRange(float minFPS, float maxFPS,
                                                     float prefFPS, int hardwareMaxFPS) {
    DKRefreshRange zero = {0.0f, 0.0f, 0.0f};
    if (minFPS == 0.0f && maxFPS == 0.0f && prefFPS == 0.0f) return zero;
    float hw = (float)(hardwareMaxFPS > 0 ? hardwareMaxFPS : 60);
    if (!isfinite(maxFPS) || maxFPS <= 0.0f) maxFPS = hw;
    if (maxFPS > hw) maxFPS = hw;
    if (maxFPS < 1.0f) maxFPS = 1.0f;

    if (!isfinite(minFPS) || minFPS <= 0.0f) minFPS = maxFPS;
    if (minFPS < 1.0f) minFPS = 1.0f;
    if (minFPS > maxFPS) minFPS = maxFPS;

    if (!isfinite(prefFPS) || prefFPS <= 0.0f) prefFPS = maxFPS;
    if (prefFPS < minFPS) prefFPS = minFPS;
    if (prefFPS > maxFPS) prefFPS = maxFPS;

    return (DKRefreshRange){ minFPS, maxFPS, prefFPS };
}

static inline DKRefreshRange DKRefreshRateRangeForClient(DKRefreshRateClient client,
                                                         int globalEnabled,
                                                         int foregroundActive,
                                                         int hardwareMaxFPS) {
    int hw = hardwareMaxFPS > 0 ? hardwareMaxFPS : 60;
    int highCap = DKRefreshRateTargetFPS(hw);
    int globalActive = (globalEnabled != 0) && (foregroundActive != 0) && DKRefreshRateSupportsHighRefresh(hw);

    switch (client) {
        case DKRefreshRateClientAppRequest:
        case DKRefreshRateClientUIOverride:
            if (!globalActive) return (DKRefreshRange){0.0f, 0.0f, 0.0f};
            return DKRefreshRateClampRange((float)highCap, (float)highCap, (float)highCap, hw);

        case DKRefreshRateClientDock:
        case DKRefreshRateClientTopBar:
        case DKRefreshRateClientNaloia:
            if (globalActive) {
                return DKRefreshRateClampRange((float)highCap, (float)highCap, (float)highCap, hw);
            }
            return DKRefreshRateClampRange(60.0f, (float)highCap, (float)highCap, hw);

        case DKRefreshRateClientAudioVizActive:
            if (globalActive) {
                return DKRefreshRateClampRange((float)highCap, (float)highCap, (float)highCap, hw);
            }
            return DKRefreshRateClampRange(30.0f, 60.0f, 60.0f, hw);

        case DKRefreshRateClientAudioVizSettled:
            return DKRefreshRateClampRange(8.0f, 15.0f, 10.0f, hw);
    }
    return (DKRefreshRange){0.0f, 0.0f, 0.0f};
}

static inline DKDisplayLinkHostIntent DKDisplayLinkIntentDefaultValue(void) {
    DKDisplayLinkHostIntent intent;
    memset(&intent, 0, sizeof(intent));
    intent.kind = DKDisplayLinkIntentDefault;
    return intent;
}

static inline void DKDisplayLinkIntentRecordRange(DKDisplayLinkHostIntent *intent, DKRefreshRange range) {
    if (!intent) return;
    intent->kind = DKRefreshRateRangeIsDefault(range)
        ? DKDisplayLinkIntentDefault : DKDisplayLinkIntentRange;
    intent->range = range;
}

static inline void DKDisplayLinkIntentRecordScalar(DKDisplayLinkHostIntent *intent, int64_t preferredFPS) {
    if (!intent) return;
    intent->kind = DKDisplayLinkIntentScalarFPS;
    intent->preferredFPS = preferredFPS < 0 ? 0 : preferredFPS;
}

static inline void DKDisplayLinkIntentRecordInterval(DKDisplayLinkHostIntent *intent, int64_t frameInterval) {
    if (!intent) return;
    intent->kind = DKDisplayLinkIntentFrameInterval;
    intent->frameInterval = frameInterval < 1 ? 1 : frameInterval;
}

static inline void DKDisplayLinkIntentRecordReason(DKDisplayLinkHostIntent *intent, uint32_t reason) {
    if (!intent) return;
    intent->highFrameRateReason = reason;
    intent->hasHighFrameRateReason = 1;
}

static inline int DKRefreshASCIIContainsFold(const char *haystack, const char *needle) {
    if (!haystack || !needle || !needle[0]) return 0;
    size_t nlen = strlen(needle);
    for (const char *p = haystack; *p; ++p) {
        size_t i = 0;
        while (i < nlen && p[i]
               && tolower((unsigned char)p[i]) == tolower((unsigned char)needle[i])) {
            ++i;
        }
        if (i == nlen) return 1;
    }
    return 0;
}

static inline DKDisplayLinkClass DKRefreshRateClassifyDisplayLink(const char *targetClassName,
                                                                  const char *selectorName) {
    const char *cls = targetClassName ? targetClassName : "";
    const char *sel = selectorName ? selectorName : "";

    static const char *const kDyeTokens[] = {
        "DKFeedDock", "DKTopBarMotion", "DKInsDock", "DKInsTopBar",
        "DKNaloia", "DKAudioVisualizer", "DKRefreshRate", "DKVideoSwitch",
    };
    for (size_t i = 0; i < sizeof(kDyeTokens) / sizeof(kDyeTokens[0]); ++i) {
        if (DKRefreshASCIIContainsFold(cls, kDyeTokens[i])) {
            return DKDisplayLinkClassDyeOwned;
        }
    }

    // 41.7 uses these links for a CPU-budgeted task queue and media time.
    // Retain their own pacing. The scrolling views and the Dock stay high refresh.
    if (strcmp(cls, "AWEUITaskDelaySpreadExecutor") == 0) return DKDisplayLinkClassSchedulerExcluded;
    if (strcmp(cls, "DDanmakuTimeDriver") == 0) return DKDisplayLinkClassMediaExcluded;

    static const char *const kDiagTokens[] = {
        "FPSLabel", "FPSMonitor", "FPSMeter", "YYFPS",
        "FluencyMonitor", "FrameDrop", "LagMonitor", "WatchDog",
        "JankMonitor", "ThermalMonitor", "RefreshRateProbe",
        "HMDMonitor", "HMDFPS", "AWEPerfFPS", "MatrixFPS", "DKDiagFrameTarget",
    };
    for (size_t i = 0; i < sizeof(kDiagTokens) / sizeof(kDiagTokens[0]); ++i) {
        if (DKRefreshASCIIContainsFold(cls, kDiagTokens[i])) {
            return DKDisplayLinkClassDiagnosticExcluded;
        }
    }

    static const char *const kMediaClassTokens[] = {
        "AVPlayer", "AVSampleBuffer", "AVCapture",
        "TTVideo", "TTPlayer", "IESLivePlayer", "IESLiveCommonTaskScheduler",
        "IESLiveStream", "AWELivePreStream", "IESVideo", "IESSysPlayer",
        "AWEDPlayer", "AWEVideoPlayer", "MetalPlayer", "GLKView", "EAGL",
        "MTKView", "CAMetalLayer", "LiveCore", "ByteRTC", "TTLive",
        "AudioEngine", "AudioUnit", "AudioQueue", "AudioPlayer",
        "MediaPlayer", "VideoEngine", "VideoRender", "PlayerRender",
        "PlayerTimer", "VideoDecoder", "FrameSync", "AVSync",
        "VideoCapturer", "CameraCapture", "VERecord", "IESMM",
        "TECamera", "VEMetal", "VEEditor", "EffectSDK", "BEFView",
        "NLEPlayer", "NLEMedia", "RTCVideo", "RTCAudio",
    };
    for (size_t i = 0; i < sizeof(kMediaClassTokens) / sizeof(kMediaClassTokens[0]); ++i) {
        if (DKRefreshASCIIContainsFold(cls, kMediaClassTokens[i])) {
            return DKDisplayLinkClassMediaExcluded;
        }
    }

    static const char *const kMediaSelectorTokens[] = {
        "renderVideo", "displayPixelBuffer", "copyPixelBuffer",
        "audioCallback", "syncAudio", "captureFrame", "encodeFrame", "decodeVideo",
    };
    for (size_t i = 0; i < sizeof(kMediaSelectorTokens) / sizeof(kMediaSelectorTokens[0]); ++i) {
        if (DKRefreshASCIIContainsFold(sel, kMediaSelectorTokens[i])) {
            return DKDisplayLinkClassMediaExcluded;
        }
    }

    return DKDisplayLinkClassUIEligible;
}

static inline int DKRefreshRateShouldApplyToAnimation(double duration, float repeatCount, int isMediaLayer) {
    if (isMediaLayer) return 0;
    if (!isfinite(duration) || duration <= 0.001) return 0;
    if (repeatCount > 100.0f && duration >= 1.5) return 0;
    return 1;
}

enum { DKRefreshRateRingCapacity = 128 };

typedef struct {
    double lastTimestamp;
    double intervalsMs[DKRefreshRateRingCapacity];
    uint32_t sampleCount;
    uint32_t cursor;
    uint64_t totalCallbacks;
    uint64_t hitchCount;
    uint64_t severeHitchCount;
} DKRefreshRateRing;

typedef struct {
    uint32_t sampleCount;
    uint64_t totalCallbacks;
    uint64_t hitchCount;
    uint64_t severeHitchCount;
    double meanMs;
    double p50Ms;
    double p95Ms;
    double maxMs;
    double estimatedHz;
} DKRefreshRateRingSummary;

static inline void DKRefreshRateRingReset(DKRefreshRateRing *ring) {
    if (!ring) return;
    memset(ring, 0, sizeof(*ring));
}

static inline void DKRefreshRateRingResetClock(DKRefreshRateRing *ring) {
    if (!ring) return;
    ring->lastTimestamp = 0.0;
}

static inline int DKRefreshRateIsHitch(double ms, int expectedFPS) {
    return expectedFPS > 0 && ms > (1000.0 / (double)expectedFPS) * 1.5 + 1.0;
}

static inline void DKRefreshRateRingRecord(DKRefreshRateRing *ring, double timestamp, int expectedFPS) {
    if (!ring || !isfinite(timestamp) || timestamp <= 0.0) return;
    ring->totalCallbacks++;
    // Concurrent UI clients can report the same VSync or deliver an older one late.
    // Count callbacks without rewinding the clock shared by those clients.
    if (timestamp <= ring->lastTimestamp) return;
    if (ring->lastTimestamp <= 0.0) {
        ring->lastTimestamp = timestamp;
        return;
    }
    double dt = timestamp - ring->lastTimestamp;
    ring->lastTimestamp = timestamp;
    if (dt < 0.0005 || dt > 0.5) return;

    double ms = dt * 1000.0;
    ring->intervalsMs[ring->cursor] = ms;
    ring->cursor = (ring->cursor + 1U) % DKRefreshRateRingCapacity;
    if (ring->sampleCount < DKRefreshRateRingCapacity) ring->sampleCount++;

    if (expectedFPS > 0) {
        double expectedMs = 1000.0 / (double)expectedFPS;
        if (DKRefreshRateIsHitch(ms, expectedFPS)) ring->hitchCount++;
        if (ms > expectedMs * 2.5 + 2.0) ring->severeHitchCount++;
    }
}

static inline int DKRefreshCompareDouble(const void *a, const void *b) {
    double da = *(const double *)a;
    double db = *(const double *)b;
    return (da > db) - (da < db);
}

static inline DKRefreshRateRingSummary DKRefreshRateRingSummarize(const DKRefreshRateRing *ring) {
    DKRefreshRateRingSummary out;
    memset(&out, 0, sizeof(out));
    if (!ring) return out;
    out.sampleCount = ring->sampleCount;
    out.totalCallbacks = ring->totalCallbacks;
    out.hitchCount = ring->hitchCount;
    out.severeHitchCount = ring->severeHitchCount;
    if (ring->sampleCount == 0) return out;

    double sorted[DKRefreshRateRingCapacity];
    double sum = 0.0;
    for (uint32_t i = 0; i < ring->sampleCount; ++i) {
        sorted[i] = ring->intervalsMs[i];
        sum += sorted[i];
    }
    qsort(sorted, ring->sampleCount, sizeof(double), DKRefreshCompareDouble);

    out.meanMs = sum / (double)ring->sampleCount;
    uint32_t idx50 = (ring->sampleCount - 1U) / 2U;
    uint32_t idx95 = (uint32_t)((ring->sampleCount - 1U) * 0.95 + 0.5);
    if (idx95 >= ring->sampleCount) idx95 = ring->sampleCount - 1U;
    out.p50Ms = sorted[idx50];
    out.p95Ms = sorted[idx95];
    out.maxMs = sorted[ring->sampleCount - 1U];
    out.estimatedHz = out.p50Ms > 0.0 ? (1000.0 / out.p50Ms) : 0.0;
    return out;
}

#endif /* DKRefreshRatePolicy_h */
