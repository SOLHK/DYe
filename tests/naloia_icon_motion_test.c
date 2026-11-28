#include "../src/Features/Interaction/DKNaloiaIconMotion.h"
#include <assert.h>
#include <stdio.h>

static void check_like_dual_scan_and_heartbeat(void) {
    // Verify 1150ms Like ON performs TWO distinct left-to-right ECG scans
    // and TWO heartbeats where Beat #1 > Beat #2 > 1.0, staying strictly inside heart bounds.
    double prevCenter1 = -100.0;
    double prevCenter2 = -100.0;
    int seenScan1Left = 0, seenScan1Center = 0, seenScan1Right = 0;
    int seenScan2Left = 0, seenScan2Center = 0, seenScan2Right = 0;
    double peakBeat1 = 1.0, peakBeat2 = 1.0;

    for (int i = 0; i <= 400; i++) {
        double t = i / 400.0;
        DKNaloiaLikeFrame f = DKNaloiaEvalLikeFrame(t, 1, 1.0, 1.0, 1.0);
        assert(isfinite(f.r) && isfinite(f.g) && isfinite(f.b));
        assert(isfinite(f.heartScaleX) && isfinite(f.heartScaleY));
        assert(f.r >= 0.0 && f.r <= 1.0 && f.g >= 0.0 && f.g <= 1.0 && f.b >= 0.0 && f.b <= 1.0);

        // Scan #1 window [0.02, 0.48] (immediate responsive onset)
        if (t >= 0.02 && t <= 0.48) {
            assert(f.waveAmplitude > 0.9);
            assert(f.waveCenter >= prevCenter1);
            prevCenter1 = f.waveCenter;
            if (f.waveCenter < 20.0) seenScan1Left = 1;
            if (f.waveCenter >= 28.0 && f.waveCenter <= 36.0) seenScan1Center = 1;
            if (f.waveCenter > 44.0) seenScan1Right = 1;
            if (f.heartScaleX > peakBeat1) peakBeat1 = f.heartScaleX;
        }
        // Scan #2 window [0.51, 0.91]
        if (t >= 0.51 && t <= 0.91) {
            assert(f.waveAmplitude > 0.7);
            assert(f.waveCenter >= prevCenter2);
            prevCenter2 = f.waveCenter;
            if (f.waveCenter < 20.0) seenScan2Left = 1;
            if (f.waveCenter >= 28.0 && f.waveCenter <= 36.0) seenScan2Center = 1;
            if (f.waveCenter > 44.0) seenScan2Right = 1;
            if (f.heartScaleX > peakBeat2) peakBeat2 = f.heartScaleX;
        }

        // Verify ECG ribbon stays strictly non-inverted and inside outer heart safe contour
        for (int s = 0; s < DKNaloiaECGSampleCount; s++) {
            assert(f.bottomY[s] > f.topY[s] + 1.5);
            if (f.staticBlend < 0.05) {
                double minSafeY, maxSafeY;
                DKNaloiaHeartSafeVerticalBounds(f.sampleX[s], &minSafeY, &maxSafeY);
                assert(f.topY[s] >= minSafeY - 0.05);
                assert(f.bottomY[s] <= maxSafeY + 0.05);
            }
        }
    }

    assert(seenScan1Left && seenScan1Center && seenScan1Right);
    assert(seenScan2Left && seenScan2Center && seenScan2Right);
    assert(peakBeat1 > 1.11 && peakBeat2 > 1.06 && peakBeat1 > peakBeat2 + 0.03);

    // Immediate onset check: by t=0.06 (~53ms), color is already predominantly red and Beat #1 is visibly expanding
    DKNaloiaLikeFrame early = DKNaloiaEvalLikeFrame(0.06, 1, 1.0, 1.0, 1.0);
    assert(early.g < 0.55 && early.heartScaleX > 1.015);

    // At t=1.0: exact active red (#FF375F), rest scale 1.0, static blend 1.0
    DKNaloiaLikeFrame end = DKNaloiaEvalLikeFrame(1.0, 1, 1.0, 1.0, 1.0);
    assert(fabs(end.r - DKNaloiaLikeRedR) < 1e-6);
    assert(fabs(end.g - DKNaloiaLikeRedG) < 1e-6);
    assert(fabs(end.b - DKNaloiaLikeRedB) < 1e-6);
    assert(fabs(end.heartScaleX - 1.0) < 1e-6 && fabs(end.heartScaleY - 1.0) < 1e-6);
    assert(fabs(end.staticBlend - 1.0) < 1e-6);
}

static void check_unlike_single_low_scan_and_contraction(void) {
    double prevCenter = -100.0;
    double minScale = 1.0;
    int seenLeft = 0, seenCenter = 0, seenRight = 0;

    for (int i = 0; i <= 240; i++) {
        double t = i / 240.0;
        DKNaloiaLikeFrame f = DKNaloiaEvalLikeFrame(t, 0, DKNaloiaLikeRedR, DKNaloiaLikeRedG, DKNaloiaLikeRedB);
        if (t >= 0.12 && t <= 0.82) {
            assert(f.waveAmplitude > 0.40 && f.waveAmplitude < 0.70);
            assert(f.waveCenter >= prevCenter);
            prevCenter = f.waveCenter;
            if (f.waveCenter < 20.0) seenLeft = 1;
            if (f.waveCenter >= 28.0 && f.waveCenter <= 36.0) seenCenter = 1;
            if (f.waveCenter > 44.0) seenRight = 1;
        }
        if (f.heartScaleX < minScale) minScale = f.heartScaleX;
    }

    assert(seenLeft && seenCenter && seenRight);
    assert(minScale < 0.92 && minScale > 0.84);

    DKNaloiaLikeFrame end = DKNaloiaEvalLikeFrame(1.0, 0, DKNaloiaLikeRedR, DKNaloiaLikeRedG, DKNaloiaLikeRedB);
    assert(fabs(end.r - 1.0) < 1e-6 && fabs(end.g - 1.0) < 1e-6 && fabs(end.b - 1.0) < 1e-6);
    assert(fabs(end.heartScaleX - 1.0) < 1e-6 && fabs(end.staticBlend - 1.0) < 1e-6);
}

static void check_mid_flight_reversal_and_nan_safety(void) {
    // Mid-flight color continuity when reversing from 50% pink back to white
    DKNaloiaLikeFrame mid = DKNaloiaEvalLikeFrame(0.12, 1, 1.0, 1.0, 1.0);
    DKNaloiaLikeFrame rev0 = DKNaloiaEvalLikeFrame(0.0, 0, mid.r, mid.g, mid.b);
    assert(fabs(rev0.r - mid.r) < 1e-6 && fabs(rev0.g - mid.g) < 1e-6 && fabs(rev0.b - mid.b) < 1e-6);

    DKNaloiaLikeFrame nanFrame = DKNaloiaEvalLikeFrame(0.0 / 0.0, 1, 1.0, 1.0, 1.0);
    assert(isfinite(nanFrame.heartScaleX) && isfinite(nanFrame.r));
}

int main(void) {
    check_like_dual_scan_and_heartbeat();
    check_unlike_single_low_scan_and_contraction();
    check_mid_flight_reversal_and_nan_safety();
    puts("PASS: Naloia dual left-to-right ECG scan, heartbeats, unlike sweep, and safe contour bounds");
    return 0;
}
