#include "../src/Features/HDR/DKHDRPolicy.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    unsigned checks = 0;
    for (unsigned mask = 0; mask < (1u << DKHDRCount); ++mask) {
        for (unsigned i = 0; i < DKHDRCount; ++i) {
            assert(DKHDREnabledForRole(mask, (DKHDRRole)i) == ((mask & (1u << i)) != 0));
            ++checks;
        }
        for (unsigned state = 0; state < 16; ++state) {
            double x = DKHDRAutoExposure(mask && (state & 1), state & 2, state & 4, state & 8, 2.0);
            assert((mask && state == 15) ? (x > 1 && x <= 2) : x == 1);
            ++checks;
        }
    }
    assert(DKHDRCount == 8);
    assert(DKHDREnabledForRole(1u << DKHDRDockIcons, DKHDRDockIcons) == 1);
    assert(DKHDREnabledForRole(0u, DKHDRDockIcons) == 0);
    assert(!DKHDREnabledForRole(1u << DKHDRDockIcons, DKHDRDockText));
    assert(!DKHDREnabledForRole(1u << DKHDRDockText, DKHDRDockIcons));
    assert(!DKHDREnabledForRole(~0u, DKHDRCount));
    checks += 3;
    assert(DKHDRLinearFromSRGB(0.0) == 0.0);
    assert(DKHDRLinearFromSRGB(1.0) == 1.0);
    assert(DKHDRLinearFromSRGB(-0.5) == 0.0);
    assert(DKHDRLinearFromSRGB(2.0) == 1.0);
    assert(DKHDRLinearFromSRGB(NAN) == 0.0);
    double linMid = DKHDRLinearFromSRGB(0.5);
    assert(linMid > 0.20 && linMid < 0.23);
    checks += 9;
    // A visible sample-buffer view can still be awaiting its first frame or a decoder flush.
    assert(!DKHDRSampleBufferActive(0, 1, 0));
    assert(!DKHDRSampleBufferActive(1, 0, 0));
    assert(!DKHDRSampleBufferActive(1, 1, 1));
    int active = DKHDRSampleBufferActive(1, 1, 0);
    assert(DKHDRAutoExposure(1, 1, 1, active, 2.0) > 1.0);
    assert(DKHDRAutoExposure(1, 1, 0, active, 2.0) == 1.0);
    checks += 5;

    const double invalid[] = {NAN, -INFINITY, INFINITY, 0.0, 1.0, -1.0};
    for (unsigned i = 0; i < sizeof invalid / sizeof *invalid; ++i) {
        assert(DKHDRAutoExposure(1,1,1,1,invalid[i]) == 1.0);
        ++checks;
    }
    double last = 1;
    for (unsigned i = 1; i <= 100; ++i) {
        double h = 1.0 + i / 20.0;
        double value = DKHDRAutoExposure(1,1,1,1,h);
        assert(value >= last && value <= h && value <= 1.8);
        last = value;
        ++checks;
    }
    // DKHDRSampleBufferUsable accepts non-failed buffers without flush requirement (even when readyForDisplay lags).
    assert(DKHDRSampleBufferUsable(1, 0) == 1);
    assert(DKHDRSampleBufferUsable(0, 0) == 0);
    assert(DKHDRSampleBufferUsable(1, 1) == 0);
    checks += 3;

    // iOS 26 AVSampleBufferDisplayLayer HDR deadlock bootstrap:
    // currentEDRHeadroom == 1.0 while potentialEDRHeadroom > 1.0 MUST boost when playingHDR && renderingEDR,
    // and MUST remain strictly 1.0 on SDR videos or SDR displays.
    double boot = DKHDRAutoExposureWithPotential(1, 1, 1, 1, 1.0, 8.0);
    assert(boot >= 1.5 && boot <= 2.4);
    assert(DKHDRAutoExposureWithPotential(1, 1, 0, 1, 1.0, 8.0) == 1.0); // SDR video -> strictly 1.0
    assert(DKHDRAutoExposureWithPotential(1, 1, 1, 0, 1.0, 8.0) == 1.0); // no active output -> strictly 1.0
    assert(DKHDRAutoExposureWithPotential(1, 0, 1, 1, 1.0, 8.0) == 1.0); // not visible -> strictly 1.0
    assert(DKHDRAutoExposureWithPotential(0, 1, 1, 1, 1.0, 8.0) == 1.0); // disabled -> strictly 1.0
    assert(DKHDRAutoExposureWithPotential(1, 1, 1, 1, 1.0, 1.0) == 1.0); // SDR display -> strictly 1.0
    assert(DKHDRAutoExposureWithPotential(1, 1, 1, 1, NAN, NAN) == 1.0);
    assert(DKHDRAutoExposureWithPotential(1, 1, 1, 1, -INFINITY, INFINITY) == 1.0);
    checks += 8;

    // Active currentEDRHeadroom scales adaptively without exceeding headroom or cap (2.4).
    double prevPot = 1.0;
    for (unsigned i = 1; i <= 80; ++i) {
        double cur = 1.0 + i / 20.0;
        double val = DKHDRAutoExposureWithPotential(1, 1, 1, 1, cur, 8.0);
        assert(isfinite(val) && val >= prevPot - 1e-9 && val <= 2.4 && val <= 8.0);
        prevPot = val;
        ++checks;
    }
    // Small HDR headroom (e.g. potential 1.35) never exceeds display cap.
    double smallCap = DKHDRAutoExposureWithPotential(1, 1, 1, 1, 1.0, 1.35);
    assert(smallCap > 1.0 && smallCap <= 1.35 + 1e-9);
    ++checks;

    printf("PASS hdr_controls_test (%u checks)\n", checks);
    return 0;
}
