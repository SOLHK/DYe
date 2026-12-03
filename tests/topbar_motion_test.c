#include <math.h>
#include <stdio.h>
#include <stdlib.h>

#include "../src/Features/TopBar/DKTopBarMotion.h"

static unsigned gChecks = 0;

#define CHECK(cond)                                                                      \
    do {                                                                                 \
        gChecks++;                                                                       \
        if (!(cond)) {                                                                   \
            fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);              \
            exit(1);                                                                     \
        }                                                                                \
    } while (0)

static DKTopBarRestMetrics fixture_standard_iphone(void) {
    DKTopBarRestMetrics r = {
        .containerWidth = 440.0,
        .containerHeight = 44.0,
        .capsuleX = 124.0,
        .capsuleWidth = 192.0,
        .capsuleHeight = 44.0,
        .leftCenterX = 34.0,
        .rightCenterX = 406.0,
        .circleDiameter = 44.0,
        .hasLeft = 1,
        .hasRight = 1,
    };
    return r;
}

static DKTopBarRestMetrics fixture_compact_iphone(void) {
    DKTopBarRestMetrics r = {
        .containerWidth = 375.0,
        .containerHeight = 44.0,
        .capsuleX = 95.5,
        .capsuleWidth = 184.0,
        .capsuleHeight = 44.0,
        .leftCenterX = 34.0,
        .rightCenterX = 341.0,
        .circleDiameter = 44.0,
        .hasLeft = 1,
        .hasRight = 1,
    };
    return r;
}

static void test_mode_resolution_matrix(void) {
    // Off always resolves Off
    for (int side = 0; side <= 5; side++) {
        CHECK(DKTopBarResolveEffectiveMode(DKTopBarCollapseModeOff, side) == DKTopBarCollapseModeOff);
    }
    // FollowDock follows TikTok (4) and Siriai (5), Off for system circles (1..3) and Off (0)
    CHECK(DKTopBarResolveEffectiveMode(DKTopBarCollapseModeFollowDock, 0) == DKTopBarCollapseModeOff);
    CHECK(DKTopBarResolveEffectiveMode(DKTopBarCollapseModeFollowDock, 1) == DKTopBarCollapseModeOff);
    CHECK(DKTopBarResolveEffectiveMode(DKTopBarCollapseModeFollowDock, 2) == DKTopBarCollapseModeOff);
    CHECK(DKTopBarResolveEffectiveMode(DKTopBarCollapseModeFollowDock, 3) == DKTopBarCollapseModeOff);
    CHECK(DKTopBarResolveEffectiveMode(DKTopBarCollapseModeFollowDock, 4) == DKTopBarCollapseModeTikTok);
    CHECK(DKTopBarResolveEffectiveMode(DKTopBarCollapseModeFollowDock, 5) == DKTopBarCollapseModeSiriai);

    // Independent TopBar TikTok / Siriai works with ANY Dock side (including mixed Siriai Top + TikTok Dock, or Dock Off!)
    for (int side = 0; side <= 5; side++) {
        CHECK(DKTopBarResolveEffectiveMode(DKTopBarCollapseModeTikTok, side) == DKTopBarCollapseModeTikTok);
        CHECK(DKTopBarResolveEffectiveMode(DKTopBarCollapseModeSiriai, side) == DKTopBarCollapseModeSiriai);
    }
}

static void test_tiktok_three_body_geometry(DKTopBarRestMetrics rest) {
    DKDockFrame f0 = {0};
    DKTopBarGeometry g0 = DKTopBarTikTokShape(rest, f0, 0);
    CHECK(fabs(g0.capsuleCenterX - rest.containerWidth * 0.5) < 1e-9);
    CHECK(fabs(g0.capsuleCenterY - rest.containerHeight * 0.5) < 1e-9);
    CHECK(fabs(g0.capsuleWidth - rest.capsuleWidth) < 1e-9);
    CHECK(fabs(g0.capsuleHeight - rest.capsuleHeight) < 1e-9);
    CHECK(fabs(g0.leftCenterX - rest.leftCenterX) < 1e-9);
    CHECK(fabs(g0.rightCenterX - rest.rightCenterX) < 1e-9);
    CHECK(fabs(g0.leftScale - 1.0) < 1e-9 && fabs(g0.rightScale - 1.0) < 1e-9);
    CHECK(g0.capsuleInteractive == 1 && g0.leftInteractive == 1 && g0.rightInteractive == 1 && g0.siriaiLineInteractive == 0);

    // Sweep Max -> Min (p: 0 -> 1) in 200 steps: check strict mirror symmetry, monotonicity, zero collision, and smooth deltas.
    const int steps = 200;
    DKTopBarGeometry prev = g0;
    double maxDeltaW = 0.0, maxDeltaH = 0.0, maxDeltaY = 0.0;
    for (int i = 1; i <= steps; i++) {
        DKDockFrame f = {0};
        f.progress = (double)i / (double)steps;
        DKTopBarGeometry g = DKTopBarTikTokShape(rest, f, 0);

        // Strict mirror symmetry
        CHECK(fabs((g.leftCenterX + g.rightCenterX) - rest.containerWidth) < 1e-9);
        CHECK(fabs(g.leftCenterY - g.rightCenterY) < 1e-9);
        CHECK(fabs(g.leftScale - g.rightScale) < 1e-9);
        CHECK(fabs(g.leftDiameter - g.rightDiameter) < 1e-9);
        CHECK(fabs(g.capsuleCenterX - rest.containerWidth * 0.5) < 1e-9);

        // Strict 1:1 uniform content scale (no text squashing)
        CHECK(fabs(g.contentScale - fmin(g.capsuleScaleX, g.capsuleScaleY)) < 1e-9);

        // Zero collision: >= 6pt clearance between circles and capsule on both sides
        double leftGap = (g.capsuleCenterX - g.capsuleWidth * 0.5) - (g.leftCenterX + g.leftDiameter * 0.5);
        double rightGap = (g.rightCenterX - g.rightDiameter * 0.5) - (g.capsuleCenterX + g.capsuleWidth * 0.5);
        CHECK(leftGap >= 6.0 - 1e-6 && rightGap >= 6.0 - 1e-6);
        CHECK(fabs(leftGap - rightGap) < 1e-9);

        // Monotonic smooth collapse with zero mid-stroke reversal bump
        CHECK(g.capsuleWidth <= prev.capsuleWidth + 1e-9);
        CHECK(g.capsuleHeight <= prev.capsuleHeight + 1e-9);
        CHECK(g.leftDiameter <= prev.leftDiameter + 1e-9);
        CHECK(g.capsuleCenterY <= prev.capsuleCenterY + 1e-9);

        double dw = fabs(g.capsuleWidth - prev.capsuleWidth);
        double dh = fabs(g.capsuleHeight - prev.capsuleHeight);
        double dy = fabs(g.capsuleCenterY - prev.capsuleCenterY);
        if (dw > maxDeltaW) maxDeltaW = dw;
        if (dh > maxDeltaH) maxDeltaH = dh;
        if (dy > maxDeltaY) maxDeltaY = dy;
        prev = g;
    }
    CHECK(prev.capsuleHeight < rest.capsuleHeight * 0.85 && prev.capsuleHeight > rest.capsuleHeight * 0.76);
    CHECK(prev.leftDiameter < rest.circleDiameter * 0.85 && prev.leftDiameter > rest.circleDiameter * 0.76);
    CHECK(maxDeltaW < 0.6 && maxDeltaH < 0.25 && maxDeltaY < 0.05);

    // C1 continuity across p = 0 and p = 1 overtravel boundaries
    const double eps = 1e-5;
    for (int ep = 0; ep <= 1; ep++) {
        double p = (double)ep;
        DKDockFrame fm = {0}, fz = {0}, fp = {0};
        fm.progress = p - eps;
        fz.progress = p;
        fp.progress = p + eps;
        DKTopBarGeometry gm = DKTopBarTikTokShape(rest, fm, 0);
        DKTopBarGeometry gz = DKTopBarTikTokShape(rest, fz, 0);
        DKTopBarGeometry gp = DKTopBarTikTokShape(rest, fp, 0);
        double dLeftW = (gz.capsuleWidth - gm.capsuleWidth) / eps;
        double dRightW = (gp.capsuleWidth - gz.capsuleWidth) / eps;
        double dLeftH = (gz.capsuleHeight - gm.capsuleHeight) / eps;
        double dRightH = (gp.capsuleHeight - gz.capsuleHeight) / eps;
        CHECK(fabs(dLeftW - dRightW) < 0.05);
        CHECK(fabs(dLeftH - dRightH) < 0.05);
    }

    // Contact-point horizontal mirror symmetry
    DKDockFrame fl = {0}, fr = {0};
    fl.progress = fr.progress = 0.4;
    fl.leftStrain = 0.6; fl.centerStrain = 0.2; fl.rightStrain = 0.05;
    fr.rightStrain = 0.6; fr.centerStrain = 0.2; fr.leftStrain = 0.05;
    DKTopBarGeometry gl = DKTopBarTikTokShape(rest, fl, 0);
    DKTopBarGeometry gr = DKTopBarTikTokShape(rest, fr, 0);
    CHECK(fabs(gl.leftLagY - gr.rightLagY) < 1e-9);
    CHECK(fabs(gl.rightLagY - gr.leftLagY) < 1e-9);
    CHECK(fabs(gl.centerLagY - gr.centerLagY) < 1e-9);
    CHECK(fabs(gl.leftLagY) > fabs(gl.rightLagY) + 0.1);
}

static void test_siriai_three_body_geometry(DKTopBarRestMetrics rest) {
    DKDockFrame f0 = {0};
    DKTopBarGeometry g0 = DKTopBarSiriaiShape(rest, f0, 1.0, 0);
    CHECK(fabs(g0.capsuleWidth - rest.capsuleWidth) < 1e-9);
    CHECK(fabs(g0.capsuleHeight - rest.capsuleHeight) < 1e-9);
    CHECK(fabs(g0.leftCenterX - rest.leftCenterX) < 1e-9);
    CHECK(fabs(g0.rightCenterX - rest.rightCenterX) < 1e-9);
    CHECK(fabs(g0.glassAlpha - 1.0) < 1e-9 && fabs(g0.whiteAmount) < 1e-9);
    CHECK(g0.siriaiLineInteractive == 0);

    // Sweep collapse (b=0) and expand (b=1): verify strict symmetry, zero collision, smooth glass<->line handoff.
    for (int dir = 0; dir <= 1; dir++) {
        DKTopBarGeometry prev = g0;
        for (int i = 1; i <= 200; i++) {
            double p = (double)i / 200.0;
            DKDockFrame f = {0};
            f.progress = p;
            f.directionBlend = (double)dir;
            double mat = (p >= 0.999) ? DKSiriaiWhiteProgress : 1.0;
            DKTopBarGeometry g = DKTopBarSiriaiShape(rest, f, mat, 0);

            // Strict mirror symmetry throughout
            CHECK(fabs((g.leftCenterX + g.rightCenterX) - rest.containerWidth) < 1e-9);
            CHECK(fabs(g.leftScale - g.rightScale) < 1e-9);
            CHECK(fabs(g.leftAlpha - g.rightAlpha) < 1e-9);
            CHECK(fabs(g.capsuleCenterX - rest.containerWidth * 0.5) < 1e-9);

            // Zero circle-capsule collision throughout (>= 2.0pt clearance)
            double leftGap = (g.capsuleCenterX - g.capsuleWidth * 0.5) - (g.leftCenterX + g.leftDiameter * 0.5);
            double rightGap = (g.rightCenterX - g.rightDiameter * 0.5) - (g.capsuleCenterX + g.capsuleWidth * 0.5);
            CHECK(leftGap >= 2.0 - 1e-6 && rightGap >= 2.0 - 1e-6);

            // Never leaves top container safe area
            CHECK(g.capsuleCenterY - g.capsuleHeight * 0.5 >= 0.0);

            // Glass + white top-line handoff never goes completely invisible before auto-hide phase
            CHECK(g.glassAlpha + g.whiteAmount >= 0.75);

            // Smooth monotonic shrink of capsule height and width
            CHECK(g.capsuleWidth <= prev.capsuleWidth + 1e-9);
            CHECK(g.capsuleHeight <= prev.capsuleHeight + 1e-9);
            prev = g;
        }
        // Final compact top line checks
        CHECK(prev.capsuleWidth >= 44.0 && prev.capsuleWidth <= 60.0);
        CHECK(prev.capsuleHeight >= 2.6 && prev.capsuleHeight <= 3.6);
        CHECK(prev.leftAlpha == 0.0 && prev.rightAlpha == 0.0);
        CHECK(prev.contentAlpha == 0.0 && prev.pillAlpha == 0.0);
        CHECK(prev.capsuleInteractive == 0 && prev.leftInteractive == 0 && prev.rightInteractive == 0);
        CHECK(prev.siriaiLineInteractive == 1);
        CHECK(fabs(prev.whiteAmount - 1.0) < 1e-9 && fabs(prev.glassAlpha) < 1e-9 && fabs(prev.surfaceAlpha - 1.0) < 1e-9);
    }

    // Expand vs collapse choreography difference at mid-stroke (p=0.5), identical at endpoints (p=0, p=1)
    DKDockFrame fMidCol = {0}, fMidExp = {0};
    fMidCol.progress = fMidExp.progress = 0.5;
    fMidCol.directionBlend = 0.0;
    fMidExp.directionBlend = 1.0;
    DKTopBarGeometry gMidCol = DKTopBarSiriaiShape(rest, fMidCol, 1.0, 0);
    DKTopBarGeometry gMidExp = DKTopBarSiriaiShape(rest, fMidExp, 1.0, 0);
    CHECK(gMidExp.capsuleWidth > gMidCol.capsuleWidth + 1.0);

    // Continuity when expanding directly out of compact white line (mat still decaying from DKSiriaiWhiteProgress)
    DKTopBarGeometry prevExp = DKTopBarSiriaiShape(rest, (DKDockFrame){ .progress = 1.0, .directionBlend = 1.0 },
                                                   DKSiriaiWhiteProgress, 0);
    for (int i = 1; i <= 50; i++) {
        double p = 1.0 - (double)i / 100.0;
        double mat = DKSiriaiWhiteProgress - (DKSiriaiWhiteProgress - 1.0) * fmin(1.0, (double)i / 20.0);
        DKTopBarGeometry cur = DKTopBarSiriaiShape(rest, (DKDockFrame){ .progress = p, .directionBlend = 1.0 }, mat, 0);
        CHECK(fabs(cur.whiteAmount - prevExp.whiteAmount) < 0.12);
        CHECK(fabs(cur.glassAlpha - prevExp.glassAlpha) < 0.12);
        prevExp = cur;
    }

    // Auto-hide line phase keeps geometry frozen while fading surfaceAlpha 1 -> 0
    DKTopBarGeometry solid = DKTopBarSiriaiShape(rest, (DKDockFrame){ .progress = 1.0 }, DKSiriaiWhiteProgress, 0);
    DKTopBarGeometry hidden = DKTopBarSiriaiShape(rest, (DKDockFrame){ .progress = 1.0 }, DKSiriaiHiddenProgress, 0);
    CHECK(fabs(solid.capsuleWidth - hidden.capsuleWidth) < 1e-9);
    CHECK(fabs(solid.capsuleCenterY - hidden.capsuleCenterY) < 1e-9);
    CHECK(fabs(hidden.surfaceAlpha) < 1e-9 && fabs(hidden.glassAlpha) < 1e-9);
}

static void test_coupled_dynamic_interaction_and_single_sided_topbar(void) {
    DKTopBarRestMetrics rest = fixture_standard_iphone();

    // Dynamic reversal + hold test in both TikTok and SiriAI modes: body geometry stabilizes quickly when finger stops.
    for (int siri = 0; siri <= 1; siri++) {
        DKDockMotion m = {0};
        DKDockMotionReset(&m, siri, 0.0);
        DKDockMotionBegin(&m, 0.0, 0.0, 0.5);
        double t = 0.0;
        const double dt = 1.0 / 120.0;
        for (int i = 1; i <= 60; i++) {
            t += dt;
            double y = -0.8 * i;
            double target = DKDockLimit(fabs(y) / 84.0, 0.0, 1.0);
            DKDockMotionInput(&m, target, y, -96.0, 0.5, t);
            DKDockMotionStep(&m, dt);
        }
        // Small 4-frame reversal (3.2pt) then hold still for 200ms
        for (int i = 1; i <= 4; i++) {
            t += dt;
            double y = -48.0 + 0.8 * i;
            double target = DKDockLimit(fabs(y) / 84.0, 0.0, 1.0);
            DKDockMotionInput(&m, target, y, 96.0, 0.5, t);
            DKDockMotionStep(&m, dt);
        }
        DKTopBarGeometry atStop = siri
            ? DKTopBarSiriaiShape(rest, m.frame, 1.0, 0)
            : DKTopBarTikTokShape(rest, m.frame, 0);
        double maxDriftW = 0.0;
        for (int i = 0; i < 24; i++) {
            DKDockMotionStep(&m, dt);
            DKTopBarGeometry cur = siri
                ? DKTopBarSiriaiShape(rest, m.frame, 1.0, 0)
                : DKTopBarTikTokShape(rest, m.frame, 0);
            double drift = fabs(cur.capsuleWidth - atStop.capsuleWidth);
            if (drift > maxDriftW) maxDriftW = drift;
        }
        CHECK(maxDriftW < 1.2);
    }

    // Missing left circle (e.g. sidebar removed) still keeps right circle clean and collision-free.
    DKTopBarRestMetrics rightOnly = rest;
    rightOnly.hasLeft = 0;
    DKDockFrame mid = { .progress = 0.5 };
    DKTopBarGeometry gTik = DKTopBarTikTokShape(rightOnly, mid, 0);
    DKTopBarGeometry gSir = DKTopBarSiriaiShape(rightOnly, mid, 1.0, 0);
    CHECK(gTik.leftAlpha == 0.0 && gTik.leftInteractive == 0 && gTik.rightAlpha == 1.0 && gTik.rightInteractive == 1);
    CHECK(gSir.leftAlpha == 0.0 && gSir.leftInteractive == 0 && gSir.rightScale > 0.15);

    // Reduce motion clamps overtravel and zeroes wave lag.
    DKDockFrame over = { .progress = -0.06, .leftStrain = 0.8, .centerStrain = 0.8, .rightStrain = 0.8 };
    DKTopBarGeometry gRM = DKTopBarTikTokShape(rest, over, 1);
    CHECK(fabs(gRM.capsuleWidth - rest.capsuleWidth) < 1e-9);
    CHECK(fabs(gRM.leftLagY) < 1e-9 && fabs(gRM.centerLagY) < 1e-9 && fabs(gRM.rightLagY) < 1e-9);
}

int main(void) {
    test_mode_resolution_matrix();
    test_tiktok_three_body_geometry(fixture_standard_iphone());
    test_tiktok_three_body_geometry(fixture_compact_iphone());
    test_siriai_three_body_geometry(fixture_standard_iphone());
    test_siriai_three_body_geometry(fixture_compact_iphone());
    test_coupled_dynamic_interaction_and_single_sided_topbar();
    printf("PASS: %u TopBar 3-body TikTok/SiriAI physics and symmetry checks\n", gChecks);
    return 0;
}
