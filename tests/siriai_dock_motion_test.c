#include "../src/Features/TabBar/DKSiriaiDockMotion.h"
#include <assert.h>
#include <stdio.h>

// The camera is a separate view. The anchor must track the midpoint of the complete group.
static void check_centered_dock(double screen, double capsule, double capsuleHeight, double camera, double bottomLimit) {
    double gap = camera > 0.0 ? 8.0 : 0.0;
    double width = capsule + gap + camera;
    double left = (screen - width) / 2.0;
    double previous = width;
    double previousGlyph = 1.0;
    double previousMapped = 0.0;
    for (int sample = 0; sample <= 1000; sample++) {
        double p = sample / 1000.0;
        double mapped = DKSiriaiGeometryProgress(p);
        if (sample > 0) {
            double slope = (mapped - previousMapped) * 1000.0;
            assert(slope > 0.24 && slope < 1.35);
        }
        previousMapped = mapped;
        DKSiriaiDockGeometry shape = DKSiriaiDockShape(capsule, capsuleHeight, camera, gap, bottomLimit, p);
        double groupLeft = left + shape.centerX - shape.width / 2.0;
        double groupRight = camera > 0.0 ? left + shape.cameraX + camera * shape.cameraScale / 2.0
                                         : groupLeft + shape.width;
        assert(fabs((groupLeft + groupRight) / 2.0 - screen / 2.0) < 1e-9);
        assert(shape.width > 0.0 && shape.height > 0.0 && shape.surfaceAlpha == 1.0);
        assert(shape.whiteAmount == 0.0);
        assert(groupRight - groupLeft <= previous + 1e-9);
        assert(shape.centerY + shape.height / 2.0 <= bottomLimit + 1e-9);
        assert(shape.cameraY + camera * shape.cameraScale / 2.0 <= bottomLimit + 1e-9);
        // Icons, text, and camera button scale synchronously in 1:1 lockstep!
        assert(fabs(shape.glyphScale - shape.cameraScale) < 1e-12);
        assert(shape.glyphScale >= 0.0 && shape.glyphScale <= previousGlyph + 1e-9);
        if (p >= 0.62) assert(shape.captionAmount == 0.0);
        if (p >= 0.78) assert(shape.contentAlpha == 0.0);
        previousGlyph = shape.glyphScale;
        previous = groupRight - groupLeft;
    }

    DKSiriaiDockGeometry line = DKSiriaiDockShape(capsule, capsuleHeight, camera, gap, bottomLimit, 1.0);
    DKSiriaiDockGeometry tint = DKSiriaiDockShape(capsule, capsuleHeight, camera, gap, bottomLimit, 1.08);
    DKSiriaiDockGeometry white = DKSiriaiDockShape(capsule, capsuleHeight, camera, gap, bottomLimit, DKSiriaiWhiteProgress);
    DKSiriaiDockGeometry fade = DKSiriaiDockShape(capsule, capsuleHeight, camera, gap, bottomLimit, 1.25);
    DKSiriaiDockGeometry hidden = DKSiriaiDockShape(capsule, capsuleHeight, camera, gap, bottomLimit, DKSiriaiHiddenProgress);
    DKSiriaiDockGeometry almost = DKSiriaiDockShape(capsule, capsuleHeight, camera, gap, bottomLimit, nextafter(1.0, 0.0));
    assert(almost.whiteAmount == 0.0 && almost.surfaceAlpha == 1.0);
    assert(line.contentAlpha == 0.0 && line.whiteAmount == 0.0 && line.surfaceAlpha == 1.0);
    assert(fabs(tint.whiteAmount - 0.5) < 1e-9 && tint.surfaceAlpha == 1.0);
    assert(white.whiteAmount == 1.0 && white.surfaceAlpha == 1.0);
    assert(fade.whiteAmount == 1.0 && hidden.whiteAmount == 1.0);
    assert(fabs(left + line.centerX - screen / 2.0) < 1e-9 && fabs(line.width - width * DKSiriaiLineWidthRatio) < 1e-9);
    assert(fade.surfaceAlpha > 0.0 && fade.surfaceAlpha < 1.0 && hidden.surfaceAlpha == 0.0);
    assert(line.centerX == tint.centerX && line.centerY == tint.centerY && line.width == tint.width && line.height == tint.height);
    assert(line.centerX == hidden.centerX && line.centerY == hidden.centerY && line.width == hidden.width);
}

static void check_tiktok_synchronous_scale_curve(void) {
    assert(DKTikTokScaleProgress(0.0) == 0.0);
    assert(DKTikTokScaleProgress(1.0) == 1.0);
    assert(DKFeedItemLift(0.0) == 1.0);
    assert(DKFeedItemLift(1.0) == 0.0);
    assert(fabs(DKFeedCaptionScaleFactor(0.0) - 1.0) < 1e-12);
    assert(fabs(DKFeedCaptionScaleFactor(1.0) - 0.72) < 1e-12);
    assert(DKFeedCaptionAlpha(0.0) == 1.0);
    assert(DKFeedCaptionAlpha(1.0) == 0.0);
    // Finite-math safety guards (never propagate NaN/Inf into CoreAnimation)
    double nanVel = 0.0 / 0.0;
    assert(DKFeedSpringStep(0.0 / 0.0, 1.0, &nanVel, 1.0 / 60.0, 0) == 1.0 && nanVel == 0.0);
    // C1 slope continuity across both 0.0 and 1.0 into elastic overtravel
    const double h = 1e-6;
    double slopeAtZero = (DKTikTokScaleProgress(h) - 0.0) / h;
    double slopeAtOne = (1.0 - DKTikTokScaleProgress(1.0 - h)) / h;
    double slopeAtMid = (DKTikTokScaleProgress(0.5 + h) - DKTikTokScaleProgress(0.5 - h)) / (2.0 * h);
    assert(fabs(slopeAtZero - (0.0 - DKTikTokScaleProgress(-h)) / h) < 1e-4);
    assert(fabs((DKTikTokScaleProgress(1.0 + h) - 1.0) / h - slopeAtOne) < 1e-4);
    // Soft ease-in-out curve: gentle pickup & landing (< 1.0), smooth flow through the middle (> 1.0)
    assert(slopeAtZero > 0.75 && slopeAtZero < 0.95);
    assert(slopeAtOne > 0.75 && slopeAtOne < 0.95);
    assert(slopeAtMid > 1.02 && slopeAtMid < 1.15);
    assert(fabs((DKFeedItemLift(h) - 1.0) / h - (1.0 - DKFeedItemLift(-h)) / h) < 1e-4);
    // Zero-slope C1 landing at u=1.0 eliminates mechanical stop kink as icons center
    assert(fabs((DKFeedItemLift(1.0) - DKFeedItemLift(1.0 - h)) / h) < 1e-3);
    // Strictly monotonic everywhere from -0.2 to +1.2 with in-place non-overlapping icon & caption geometry
    double prev = DKTikTokScaleProgress(-0.2);
    double prevCaptionWorld = (1.0 - 0.20 * prev) * DKFeedCaptionScaleFactor(prev);
    for (int i = -199; i <= 1200; i++) {
        double shown = i / 1000.0;
        double cur = DKTikTokScaleProgress(shown);
        assert(cur > prev);
        double sy = 1.0 - 0.20 * cur;
        double captionWorld = sy * DKFeedCaptionScaleFactor(cur);
        if (cur <= 1.0) assert(captionWorld < prevCaptionWorld);
        if (cur < 0.0) assert(captionWorld > 1.0 && sy > 1.0);
        if (cur > 0.0 && cur < 1.0) {
            double prevLift = DKFeedItemLift(prev);
            double curLift = DKFeedItemLift(cur);
            assert(curLift < prevLift);
        }
        // Verify ZERO overlap between icon glyph and caption glyph for every frame where caption is visible!
        if (DKFeedCaptionAlpha(cur) > 0.0) {
            double iconInkBottom = (DKFeedIconBaseOffsetY(cur) + 9.5) * sy;
            double captionInkTop = (DKFeedCaptionBaseOffsetY(cur) - 3.8 * DKFeedCaptionScaleFactor(cur)) * sy;
            assert(captionInkTop - iconInkBottom > 1.8);
            // Verify caption stays in its original screen slot (< 0.45pt screen drift across entire visible stroke!)
            double drop = 2.4 * fmax(-0.18, fmin(1.18, cur));
            double screenCaptionY = drop + DKFeedCaptionBaseOffsetY(cur) * sy;
            if (cur >= 0.0) assert(fabs(screenCaptionY - 13.2) < 0.45);
        }
        prev = cur;
        prevCaptionWorld = captionWorld;
    }
}

static void check_spring_invariance_and_single_rebound(int siriai) {
    const double rates[] = {30.0, 60.0, 120.0};
    for (int end = 0; end <= 1; end++) {
        double start = end == 1 ? 0.0 : 1.0;
        double direction = end == 1 ? 1.0 : -1.0;
        double refPeak = 0.0;
        for (int r = 0; r < 3; r++) {
            double hz = rates[r];
            double dt = 1.0 / hz;
            double x = start, v = 0.0;
            double peakOutward = 0.0;
            int crossedGoal = 0;
            int returning = 0;
            double prev = x;
            for (int step = 0; step < (int)(hz * 1.0); step++) {
                double next = DKFeedSpringStep(x, (double)end, &v, dt, siriai);
                double outward = direction * (next - (double)end);
                if (outward > 0.0) crossedGoal = 1;
                if (crossedGoal && direction * (next - prev) < -1e-12) returning = 1;
                if (returning) {
                    assert(direction * (next - prev) <= 1e-12);
                    assert(outward >= -1e-12);
                }
                if (outward > peakOutward) peakOutward = outward;
                prev = x = next;
            }
            assert(crossedGoal && returning);
            assert(x == (double)end && v == 0.0);
            assert(peakOutward > 0.008 && peakOutward < 0.025);
            if (r == 0) refPeak = peakOutward;
            else assert(fabs(peakOutward - refPeak) < 0.002);
        }
    }
}

static void check_velocity_preserving_reversals(void) {
    double x = 0.80, v = 0.0;
    const double dt = 1.0 / 120.0;
    for (int i = 0; i < 11; i++) x = DKFeedSpringStep(x, 0.0, &v, dt, 0);
    assert(x < 0.55 && v < -1.5);
    double vBeforeFlip = v;
    double xNext = DKFeedSpringStep(x, 1.0, &v, dt, 0);
    assert(xNext < x);
    assert(v > vBeforeFlip && v < 0.0);
    for (int i = 0; i < 6; i++) xNext = DKFeedSpringStep(xNext, 1.0, &v, dt, 0);
    assert(v > 0.0);
    for (int i = 0; i < 90; i++) xNext = DKFeedSpringStep(xNext, 1.0, &v, dt, 0);
    assert(xNext == 1.0 && v == 0.0);
}

static void check_continuous_drag_and_rapid_reversals(void) {
    // C0 continuity at stroke=0 from any live mid-flight pose
    assert(fabs(DKFeedContinuousDragTarget(0.0, -1, 0.0) - 0.0) < 1e-12);
    assert(fabs(DKFeedContinuousDragTarget(1.0, 1, 0.0) - 1.0) < 1e-12);
    assert(fabs(DKFeedContinuousDragTarget(0.43, -1, 0.0) - 0.43) < 1e-12);
    assert(fabs(DKFeedContinuousDragTarget(0.43, 1, 0.0) - 0.43) < 1e-12);

    // Smooth monotonic ramp from 0.0 to 1.0 over DKFeedDragStroke with C1 flat landing at stroke=DKFeedDragStroke
    double prev = 0.0;
    for (int i = 1; i <= 500; i++) {
        double s = i * 0.1;
        double cur = DKFeedContinuousDragTarget(0.0, -1, s);
        if (s <= DKFeedDragStroke) assert(cur > prev);
        else assert(fabs(cur - 1.0) < 1e-12);
        prev = cur;
    }
    const double eps = 1e-4;
    double slopeAtStart = (DKFeedContinuousDragTarget(0.0, -1, eps) - 0.0) / eps;
    double slopeAtEnd = (1.0 - DKFeedContinuousDragTarget(0.0, -1, DKFeedDragStroke - eps)) / eps;
    assert(slopeAtStart < 1e-3 && slopeAtEnd < 1e-3);

    // Simulate rapid up-and-down continuous swiping at 120 Hz: viscous damping prevents sharp snaps!
    double shown = 0.0, vel = 0.0;
    double anchor = 0.0;
    const double dt = 1.0 / 120.0;
    DKFeedSpringConfig fastFollow = DKFeedResolveSpringConfig(1, 0, 1000.0, 0);
    for (int step = 1; step <= 24; step++) {
        double target = DKFeedContinuousDragTarget(anchor, -1, step * 2.2);
        double next = DKFeedSpringStepConfigured(shown, target, &vel, dt, fastFollow);
        assert(fabs(next - shown) < 0.06);
        shown = next;
    }
    assert(shown > 0.25 && shown < 0.85 && vel > 1.0);
    // Reverse immediately downward anchored at live shown pose
    anchor = shown;
    double velAtTurn = vel;
    for (int step = 1; step <= 32; step++) {
        double target = DKFeedContinuousDragTarget(anchor, 1, step * 2.2);
        double prevVel = vel;
        double next = DKFeedSpringStepConfigured(shown, target, &vel, dt, fastFollow);
        assert(fabs(next - shown) < 0.06);
        assert(fabs(vel - prevVel) < 2.2);
        shown = next;
    }
    assert(vel < 0.0 && velAtTurn > 0.0);

    double v = 0.0;
    DKFeedApplySwipeImpulse(0.0, 1.0, &v, -1200.0);
    assert(v > 0.6 && v <= 1.50);
    // Gentle slow release (< 320 pt/s) does NOT inject harsh velocity boost
    double gentleV = 0.4;
    DKFeedApplySwipeImpulse(0.15, 1.0, &gentleV, -220.0);
    assert(fabs(gentleV - 0.4) < 1e-12);
    double opposing = -3.0;
    DKFeedApplySwipeImpulse(0.2, 1.0, &opposing, -1500.0);
    assert(opposing == -3.0);

    // Verify adaptive spring config: gentle commit & cancelReturn are soft/high-damping; fast flick has TikTok damping
    DKFeedSpringConfig cancelCfg = DKFeedResolveSpringConfig(0, 1, 0.0, 0);
    DKFeedSpringConfig gentleCfg = DKFeedResolveSpringConfig(0, 0, 100.0, 0);
    DKFeedSpringConfig fastCfg   = DKFeedResolveSpringConfig(0, 0, 1000.0, 0);
    assert(cancelCfg.omega0 < fastCfg.omega0 && cancelCfg.zeta > fastCfg.zeta);
    assert(gentleCfg.omega0 < fastCfg.omega0 && gentleCfg.zeta > fastCfg.zeta);
    assert(gentleCfg.omega0 <= 10.5 && gentleCfg.zeta >= 0.89);
    assert(fastCfg.zeta >= 0.80 && fastCfg.omega0 <= 15.0);

    // Gentle cancel return from tiny 0.06 pull settles cleanly back to 0.0 without jarring overshoot (< 0.001)
    double gx = 0.06, gv = 0.2;
    double minX = gx;
    for (int i = 0; i < 180; i++) {
        gx = DKFeedSpringStepConfigured(gx, 0.0, &gv, 1.0 / 120.0, cancelCfg);
        if (gx < minX) minX = gx;
    }
    assert(gx == 0.0 && gv == 0.0 && minX > -0.001);

    // Slow vs fast drag tracking: fast pulling explicitly increases viscous damping (lower omega0)
    DKFeedSpringConfig slowFollowCfg = DKFeedResolveSpringConfig(1, 0, 80.0, 0);
    DKFeedSpringConfig fastFollowCfg = DKFeedResolveSpringConfig(1, 0, 1000.0, 0);
    assert(slowFollowCfg.zeta >= 0.96 && fastFollowCfg.zeta >= 0.96);
    assert(fastFollowCfg.omega0 < slowFollowCfg.omega0 - 4.0);
    double slowX = 0.0, slowV = 0.0;
    double prevSlowX = 0.0;
    for (int frame = 1; frame <= 320; frame++) {
        double target = DKFeedContinuousDragTarget(0.0, -1, frame * 0.14);
        slowX = DKFeedSpringStepConfigured(slowX, target, &slowV, 1.0 / 120.0, slowFollowCfg);
        assert(slowX >= prevSlowX - 1e-6);
        assert(fabs(slowX - target) < 0.06);
        prevSlowX = slowX;
    }
}

static void check_rebound_shape(double capsule, double camera, double bottomLimit) {
    double gap = camera > 0.0 ? 8.0 : 0.0;
    double width = capsule + gap + camera;
    for (int end = 0; end <= 1; end++) {
        DKSiriaiDockGeometry rest = DKSiriaiDockShape(capsule, 62.0, camera, gap, bottomLimit, end);
        DKSiriaiDockGeometry shape = rest;
        DKSiriaiApplyRebound(&shape, end == 1 ? 0.045 : -0.045, width, camera, bottomLimit);
        double left = shape.centerX - shape.width * 0.5;
        double right = camera > 0.0 ? shape.cameraX + camera * shape.cameraScale * 0.5 : left + shape.width;
        double restGroup = rest.width + (camera + gap) * rest.cameraScale;

        double outward = end == 1 ? 1e-6 : -1e-6;
        DKSiriaiDockGeometry inside = DKSiriaiDockShape(capsule, 62.0, camera, gap, bottomLimit, end - outward);
        DKSiriaiDockGeometry outside = rest;
        DKSiriaiApplyRebound(&outside, outward, width, camera, bottomLimit);
        double insideSpan = inside.width;
        double outsideSpan = outside.width;
        if (camera > 0.0) {
            insideSpan = inside.cameraX + camera * inside.cameraScale * 0.5 - (inside.centerX - inside.width * 0.5);
            outsideSpan = outside.cameraX + camera * outside.cameraScale * 0.5 - (outside.centerX - outside.width * 0.5);
        }
        double approachSlope = (restGroup - insideSpan) / outward;
        double reboundSlope = (outsideSpan - restGroup) / outward;
        assert(approachSlope < 0.0 && fabs(approachSlope - reboundSlope) < 0.01);
        assert(fabs((left + right) * 0.5 - width * 0.5) < 1e-9);
        if (end == 0) {
            assert((right - left) / restGroup > 1.022);
            // Icons & text bloom synchronously with capsule & camera button!
            assert(fabs(shape.glyphScale - shape.height / rest.height) < 1e-9);
            if (camera > 0.0) assert(fabs(shape.glyphScale - shape.cameraScale) < 1e-9);
        } else {
            assert((right - left) / restGroup < 0.950);
        }
        assert(shape.whiteAmount == 0.0 && shape.surfaceAlpha == 1.0 && shape.height > 0.0);
        assert(shape.centerY - shape.height * 0.5 >= -1e-9);
        assert(shape.centerY + shape.height * 0.5 <= bottomLimit + 1e-9);
    }
}

static void check_feed_pan_first_swipe_and_edge_cases(void) {
    DKFeedPanState state;
    DKFeedPanDecision d;

    // 1. Cold-start / ProMotion-idle sparse-frame flick: Began barely clears deadzone, Ended carries real displacement.
    DKFeedPanReset(&state, 0, 0, 0.0);
    d = DKFeedPanStep(&state, 0.0, -1.6, -20.0, 1.6, 0.0, 0);
    assert(d.action == DKFeedPanActionUpdate && d.targetCompact == 1);
    d = DKFeedPanStep(&state, 0.0, -42.0, 0.0, 42.0, 0.01, 1);
    assert(d.action == DKFeedPanActionCommit && d.targetCompact == 1);

    // 2. Idle compact Dock swipe-down sparse-frame flick (both TikTok compact and Siriai hidden line).
    DKFeedPanReset(&state, 1, 0, 1.0);
    d = DKFeedPanStep(&state, 0.0, 1.5, 10.0, -1.5, 1.0, 0);
    assert(d.action == DKFeedPanActionUpdate && d.targetCompact == 0);
    d = DKFeedPanStep(&state, 0.0, 38.0, 40.0, -38.0, 0.99, 1);
    assert(d.action == DKFeedPanActionCommit && d.targetCompact == 0);

    // 3. Single-frame deferred mount recovery: first eligible sample arrives on Ended.
    DKFeedPanReset(&state, 0, 0, 0.0);
    d = DKFeedPanStep(&state, -12.0, -35.0, -120.0, 35.0, 0.0, 1);
    assert(d.action == DKFeedPanActionCommit && d.targetCompact == 1);

    // 4. Natural one-handed diagonal thumb arc (|dy|/|dx| = 1.12 <= 1.2) where the vertical feed table actually scrolled.
    DKFeedPanReset(&state, 0, 0, 0.0);
    d = DKFeedPanStep(&state, -20.0, -22.0, -250.0, 22.0, 0.0, 0);
    assert(d.action == DKFeedPanActionUpdate && d.targetCompact == 1 && d.dragTarget > 0.45 && d.dragTarget < 0.55);
    d = DKFeedPanStep(&state, 0.0, -56.0, -400.0, 56.0, 0.7, 1);
    assert(d.action == DKFeedPanActionCommit && d.targetCompact == 1);

    // 5. Genuine horizontal swipe (profile / sidebar): table did NOT scroll vertically -> must be ignored & cancelled.
    DKFeedPanReset(&state, 0, 0, 0.0);
    d = DKFeedPanStep(&state, -25.0, -6.0, -30.0, 0.0, 0.0, 0);
    assert(d.action == DKFeedPanActionNone);
    d = DKFeedPanStep(&state, -85.0, -14.0, -40.0, 0.0, 0.0, 1);
    assert(d.action == DKFeedPanActionCancel && d.targetCompact == 0);

    // 6. Capacitive lift-off velocity spike after full upward swipe must NOT falsely reverse back to expanded.
    DKFeedPanReset(&state, 0, 0, 0.0);
    d = DKFeedPanStep(&state, 0.0, -120.0, -900.0, 120.0, 0.0, 0);
    assert(d.action == DKFeedPanActionUpdate && d.targetCompact == 1);
    d = DKFeedPanStep(&state, 0.0, -119.5, 220.0, 119.5, 0.95, 1);
    assert(d.action == DKFeedPanActionCommit && d.targetCompact == 1);
    DKFeedPanReset(&state, 0, 0, 0.0);
    DKFeedPanStep(&state, 0.0, -90.0, -600.0, 90.0, 0.0, 0);
    d = DKFeedPanStep(&state, 0.0, -90.0, 340.0, 90.0, 0.9, 1);
    assert(d.action == DKFeedPanActionCommit && d.targetCompact == 1);

    // 7. Genuine mid-drag reversal and intentional reverse flick at release still reverse smoothly.
    DKFeedPanReset(&state, 0, 0, 0.0);
    DKFeedPanStep(&state, 0.0, -40.0, -400.0, 40.0, 0.0, 0);
    d = DKFeedPanStep(&state, 0.0, -36.0, 260.0, 36.0, 0.85, 0);
    assert(d.action == DKFeedPanActionUpdate && d.targetCompact == 0);
    d = DKFeedPanStep(&state, 0.0, -32.0, 300.0, 32.0, 0.65, 1);
    assert(d.action == DKFeedPanActionCommit && d.targetCompact == 0);

    DKFeedPanReset(&state, 0, 0, 0.0);
    DKFeedPanStep(&state, 0.0, -40.0, -300.0, 40.0, 0.0, 0);
    d = DKFeedPanStep(&state, 0.0, -38.8, 300.0, 38.8, 0.85, 1);
    assert(d.action == DKFeedPanActionCommit && d.targetCompact == 0);

    DKFeedPanReset(&state, 0, 0, 0.0);
    DKFeedPanStep(&state, 0.0, -40.0, -300.0, 40.0, 0.0, 0);
    d = DKFeedPanStep(&state, 0.0, -40.0, 560.0, 40.0, 0.85, 1);
    assert(d.action == DKFeedPanActionCommit && d.targetCompact == 0);

    // 8. Tiny stationary touch jitter without scrolling cancels cleanly.
    DKFeedPanReset(&state, 0, 0, 0.0);
    DKFeedPanStep(&state, 0.0, -2.0, 0.0, 0.5, 0.0, 0);
    d = DKFeedPanStep(&state, 0.0, -2.0, 0.0, 0.5, 0.01, 1);
    assert(d.action == DKFeedPanActionCancel && d.targetCompact == 0);

    // 9. Non-finite translation on Ended terminates safely instead of leaving state stuck.
    DKFeedPanReset(&state, 0, 0, 0.0);
    DKFeedPanStep(&state, 0.0, -20.0, -300.0, 20.0, 0.0, 0);
    d = DKFeedPanStep(&state, 0.0, 0.0 / 0.0, 0.0, 20.0, 0.5, 1);
    assert(d.action == DKFeedPanActionCancel && d.targetCompact == 0);

    // 10. Cold-start tab-sync policy: late selectedViewController settlement must NEVER cancel an active drag!
    assert(DKFeedResolveTabSyncAction(0, 0, 1) == DKFeedTabSyncKeep);
    assert(DKFeedResolveTabSyncAction(0, 0, 0) == DKFeedTabSyncKeep);
    assert(DKFeedResolveTabSyncAction(1, 0, 1) == DKFeedTabSyncResetSnap);
    assert(DKFeedResolveTabSyncAction(0, 1, 1) == DKFeedTabSyncResetAnimate);
    assert(DKFeedResolveTabSyncAction(1, 1, 1) == DKFeedTabSyncResetSnap);

    // 11. Light stationary nudge (< DKFeedCommitDistance) glides softly back to rest instead of abruptly committing.
    DKFeedPanReset(&state, 0, 0, 0.0);
    d = DKFeedPanStep(&state, 0.0, -6.0, 0.0, 4.0, 0.0, 0);
    assert(d.action == DKFeedPanActionUpdate && d.dragTarget > 0.0 && d.dragTarget < 0.08);
    d = DKFeedPanStep(&state, 0.0, -6.0, 0.0, 4.0, 0.03, 1);
    assert(d.action == DKFeedPanActionCancel && d.targetCompact == 0);

    // 12. Multi-page Profile (negative contentInset.top = -541 -> -501, relative scrollDeltaY = +40) collapses & expands cleanly.
    DKFeedPanReset(&state, 0, 0, 0.0);
    d = DKFeedPanStep(&state, -6.0, -24.0, -320.0, (-517.0) - (-541.0), 0.0, 0);
    assert(d.action == DKFeedPanActionUpdate && d.targetCompact == 1 && d.dragTarget > 0.5);
    d = DKFeedPanStep(&state, -8.0, -40.0, -420.0, (-501.0) - (-541.0), 0.72, 1);
    assert(d.action == DKFeedPanActionCommit && d.targetCompact == 1);

    DKFeedPanReset(&state, 1, 0, 1.0);
    d = DKFeedPanStep(&state, 5.0, 26.0, 340.0, (-527.0) - (-501.0), 1.0, 0);
    assert(d.action == DKFeedPanActionUpdate && d.targetCompact == 0 && d.dragTarget < 0.5);
    d = DKFeedPanStep(&state, 6.0, 42.0, 400.0, (-541.0) - (-501.0), 0.28, 1);
    assert(d.action == DKFeedPanActionCommit && d.targetCompact == 0);

    // 13. Short list / Lynx non-scroll page body (scrollDeltaY == 0.0): vertical drag commits, horizontal pager swipe cancels.
    DKFeedPanReset(&state, 0, 0, 0.0);
    d = DKFeedPanStep(&state, 4.0, -22.0, -260.0, 0.0, 0.0, 0);
    assert(d.action == DKFeedPanActionUpdate && d.targetCompact == 1);
    d = DKFeedPanStep(&state, 5.0, -36.0, -300.0, 0.0, 0.68, 1);
    assert(d.action == DKFeedPanActionCommit && d.targetCompact == 1);

    DKFeedPanReset(&state, 0, 0, 0.0);
    d = DKFeedPanStep(&state, -48.0, -14.0, -80.0, 0.0, 0.0, 0);
    assert(d.action == DKFeedPanActionNone);
    d = DKFeedPanStep(&state, -96.0, -22.0, -60.0, 0.0, 0.0, 1);
    assert(d.action == DKFeedPanActionCancel && d.targetCompact == 0);

    // 14. Boundary over-drag from already-expanded (downward pull) or already-compact (upward pull)
    // produces bounded progressive-resistance tiktokDragTarget and gently cancels back to rest on release.
    DKFeedPanReset(&state, 0, 0, 0.0);
    d = DKFeedPanStep(&state, 0.0, 24.0, 180.0, -24.0, 0.0, 0);
    assert(d.action == DKFeedPanActionUpdate && d.dragTarget == 0.0 && d.tiktokDragTarget < 0.0 && d.tiktokDragTarget > -0.06);
    double over24 = d.tiktokDragTarget;
    d = DKFeedPanStep(&state, 0.0, 80.0, 260.0, -80.0, -0.01, 0);
    assert(d.action == DKFeedPanActionUpdate && d.tiktokDragTarget < over24 && d.tiktokDragTarget > -0.06);
    d = DKFeedPanStep(&state, 0.0, 80.0, 120.0, -80.0, -0.03, 1);
    assert(d.action == DKFeedPanActionCancel && d.targetCompact == 0);

    DKFeedPanReset(&state, 1, 0, 1.0);
    d = DKFeedPanStep(&state, 0.0, -40.0, -240.0, 40.0, 1.0, 0);
    assert(d.action == DKFeedPanActionUpdate && d.dragTarget == 1.0 && d.tiktokDragTarget > 1.0 && d.tiktokDragTarget < 1.05);
    d = DKFeedPanStep(&state, 0.0, -90.0, -180.0, 90.0, 1.02, 1);
    assert(d.action == DKFeedPanActionCancel && d.targetCompact == 1);
}

static void check_tiktok_liquid_shape_config(double screenW, double restW, double restH,
                                             double compactW, double camera, double gap,
                                             double baseScale, int tabCount) {
    double restGroupW = restW + (camera > 0.0 ? gap + camera : 0.0);
    double restLeft = (screenW - restGroupW) * 0.5;
    double groupMidScreenX = screenW * 0.5;

    // Exact rest (0%) and compact (100%) endpoints
    DKTikTokDockGeometry rest = DKTikTokDockShape(restW, restH, compactW, camera, gap, baseScale, 0.0, 0.0);
    DKTikTokDockGeometry comp = DKTikTokDockShape(restW, restH, compactW, camera, gap, baseScale, 1.0, 0.0);
    assert(fabs(rest.capsuleWidth - restW) < 1e-9);
    assert(fabs(rest.capsuleHeight - restH) < 1e-9);
    assert(fabs(rest.scaleX - 1.0) < 1e-12 && fabs(rest.scaleY - 1.0) < 1e-12);
    assert(fabs(rest.cornerRadius - 0.5 * fmin(restW, restH)) < 1e-9);
    assert(fabs(rest.iconScale - 1.0) < 1e-12);
    assert(fabs(rest.iconOffsetY - (-6.8)) < 1e-9);
    assert(fabs(rest.captionOffsetY - 13.2) < 1e-9);
    assert(fabs(rest.captionAlpha - 1.0) < 1e-12);
    assert(fabs(rest.edgeCohesion) < 1e-12);
    if (camera > 0.0) {
        assert(fabs(rest.cameraScale - 1.0) < 1e-12);
        assert(fabs(rest.gap - gap) < 1e-9);
        assert(fabs((rest.capsuleCenterY + rest.capsuleHeight * 0.5) - (rest.cameraY + rest.cameraDiameter * 0.5)) < 1e-9);
    }

    assert(fabs(comp.capsuleWidth - compactW) < 1e-9);
    assert(fabs(comp.capsuleHeight - restH * 0.80) < 1e-9);
    assert(fabs(comp.scaleY - 0.80) < 1e-12);
    assert(fabs(comp.iconScale - 0.85) < 1e-12);
    assert(fabs(comp.iconOffsetY) < 1e-12);
    assert(fabs(comp.captionAlpha) < 1e-12);
    assert(fabs(comp.edgeCohesion) < 1e-12);
    assert(fabs((comp.capsuleCenterY - rest.capsuleCenterY) - 2.4 * baseScale) < 1e-9);
    if (camera > 0.0) {
        assert(fabs(comp.cameraScale - 0.80) < 1e-12);
        assert(comp.gap < gap && comp.gap > gap * 0.55);
        assert(fabs((comp.capsuleCenterY + comp.capsuleHeight * 0.5) - (comp.cameraY + comp.cameraDiameter * 0.5)) < 1e-9);
    }

    // 2000+ continuous geometric samples from 0% to 100%
    const int steps = 2000;
    double prevW = rest.capsuleWidth;
    double prevH = rest.capsuleHeight;
    double prevCamX = rest.cameraX;
    double prevCapAlpha = rest.captionAlpha;
    double peakEarlySy = 1.0;
    double peakEdgeCohesion = 0.0;
    double iconScaleAtCaptionZero = 0.0;
    int sawCaptionZero = 0;

    // Simulate realistic column pitch & long-title clamped caption width inside platter
    double restColumnPitch = (tabCount > 1) ? ((restW - 24.0) / (double)tabCount) : restW;
    double safeCaptionW = fmax(24.0, fmin(64.0, restColumnPitch - 6.0));
    double restIconW = 24.0 * baseScale;

    for (int i = 0; i <= steps; i++) {
        double p = (double)i / (double)steps;
        DKTikTokDockGeometry s = DKTikTokDockShape(restW, restH, compactW, camera, gap, baseScale, p, 0.0);

        // Finite & positive geometry
        assert(isfinite(s.capsuleWidth) && s.capsuleWidth > 0.0);
        assert(isfinite(s.capsuleHeight) && s.capsuleHeight > 0.0);
        assert(fabs(s.cornerRadius - 0.5 * fmin(s.capsuleWidth, s.capsuleHeight)) < 1e-9);

        // Strict visual centering symmetry across whole 0%..100% trajectory
        double leftEdge = restLeft + s.capsuleCenterX - s.capsuleWidth * 0.5;
        double rightEdge = (camera > 0.0)
            ? (restLeft + s.cameraX + s.cameraDiameter * 0.5)
            : (leftEdge + s.capsuleWidth);
        assert(fabs((leftEdge + rightEdge) * 0.5 - groupMidScreenX) < 1e-9);

        // Camera button exact gap & no detachment / overlap
        if (camera > 0.0) {
            double capsuleRight = restLeft + s.capsuleCenterX + s.capsuleWidth * 0.5;
            double cameraLeft = restLeft + s.cameraX - s.cameraDiameter * 0.5;
            assert(fabs((cameraLeft - capsuleRight) - s.gap) < 1e-9);
            assert(s.gap > 0.0 && s.cameraDiameter > 0.0);
            if (fabs(restH - camera) < 1e-6) {
                assert(fabs(s.cameraY - s.capsuleCenterY) < 1e-9);
            }
        }

        // Continuity & monotonic inward width convergence
        if (i > 0) {
            assert(s.capsuleWidth <= prevW + 1e-9);
            assert(fabs(s.capsuleWidth - prevW) < 0.35);
            assert(fabs(s.capsuleHeight - prevH) < 0.25);
            if (camera > 0.0) assert(fabs(s.cameraX - prevCamX) < 0.35);
            assert(s.captionAlpha <= prevCapAlpha + 1e-12);
        }

        if (p > 0.02 && p < 0.28 && s.scaleY > peakEarlySy) peakEarlySy = s.scaleY;
        if (s.edgeCohesion > peakEdgeCohesion) peakEdgeCohesion = s.edgeCohesion;

        if (!sawCaptionZero && s.captionAlpha == 0.0) {
            sawCaptionZero = 1;
            iconScaleAtCaptionZero = s.iconScale;
            // Caption finishes fading out well before collapse completes (< 50%)
            assert(p < 0.50);
        }

        // Icon-caption vertical clearance (both glyph ink AND full 24pt/12pt UIKit boxes!) & baseline stability
        double dropNorm = (s.capsuleCenterY - restH * 0.5) / baseScale;
        if (s.captionAlpha > 0.0) {
            double captionWorld = s.iconScale * s.captionScale;
            double screenBaseline = dropNorm + s.captionOffsetY * s.iconScale + 3.5 * captionWorld;
            assert(fabs(screenBaseline - 16.7) < 0.02);

            double iconInkBottom = dropNorm + (s.iconOffsetY + 9.5) * s.iconScale;
            double captionInkTop = dropNorm + s.captionOffsetY * s.iconScale - 3.8 * captionWorld;
            assert(captionInkTop - iconInkBottom > 4.2);

            double iconBoxBottom = dropNorm + (s.iconOffsetY + 12.0) * s.iconScale;
            double captionBoxTop = dropNorm + s.captionOffsetY * s.iconScale - 6.0 * captionWorld;
            assert(captionBoxTop - iconBoxBottom > 0.4);

            // Horizontal adjacent caption clearance (long titles never overlap)
            if (tabCount > 1) {
                double screenPitch = restColumnPitch * s.scaleX;
                double screenCaptionW = safeCaptionW * captionWorld;
                assert(screenPitch - screenCaptionW > 2.5);
            }
        }

        // Horizontal adjacent icon clearance across full range
        if (tabCount > 1) {
            double screenPitch = restColumnPitch * s.scaleX;
            double screenIconW = restIconW * s.iconScale;
            assert(screenPitch - screenIconW > 6.0);
        }

        prevW = s.capsuleWidth;
        prevH = s.capsuleHeight;
        prevCamX = s.cameraX;
        prevCapAlpha = s.captionAlpha;
    }

    // Verify genuine initial upward vertical stretch (> 1.2%) and inward edge cohesion (> 2%)
    assert(peakEarlySy > 1.012);
    assert(peakEdgeCohesion > 0.02);
    // Verify expand phase separation: icon has already recovered significantly (> 40% of its delta) before caption reappears
    assert(sawCaptionZero && iconScaleAtCaptionZero > 0.91);

    // Repeated layout idempotency: 500 repeated evaluations never accumulate drift
    DKTikTokDockGeometry baseline = DKTikTokDockShape(restW, restH, compactW, camera, gap, baseScale, 0.37, 0.25);
    for (int rep = 0; rep < 500; rep++) {
        DKTikTokDockGeometry again = DKTikTokDockShape(restW, restH, compactW, camera, gap, baseScale, 0.37, 0.25);
        assert(again.capsuleWidth == baseline.capsuleWidth
            && again.capsuleHeight == baseline.capsuleHeight
            && again.capsuleCenterX == baseline.capsuleCenterX
            && again.capsuleCenterY == baseline.capsuleCenterY
            && again.cameraX == baseline.cameraX
            && again.cameraY == baseline.cameraY
            && again.iconScale == baseline.iconScale
            && again.captionOffsetY == baseline.captionOffsetY);
    }

    // Tension sweep (-1..+1) and overtravel sweep (-0.18..+1.18): always centered, finite, non-overlapping
    for (int ti = -10; ti <= 10; ti++) {
        double tension = ti / 10.0;
        for (int pi = -18; pi <= 118; pi += 4) {
            double p = pi / 100.0;
            DKTikTokDockGeometry s = DKTikTokDockShape(restW, restH, compactW, camera, gap, baseScale, p, tension);
            assert(isfinite(s.capsuleWidth) && s.capsuleWidth > 0.0 && s.capsuleHeight > 0.0);
            double leftEdge = restLeft + s.capsuleCenterX - s.capsuleWidth * 0.5;
            double rightEdge = (camera > 0.0)
                ? (restLeft + s.cameraX + s.cameraDiameter * 0.5)
                : (leftEdge + s.capsuleWidth);
            assert(fabs((leftEdge + rightEdge) * 0.5 - groupMidScreenX) < 1e-9);
            if (s.captionAlpha > 0.0) {
                double dropNorm = (s.capsuleCenterY - restH * 0.5) / baseScale;
                double captionWorld = s.iconScale * s.captionScale;
                double screenBaseline = dropNorm + s.captionOffsetY * s.iconScale + 3.5 * captionWorld;
                assert(fabs(screenBaseline - 16.7) < 0.02);
                double iconInkBottom = dropNorm + (s.iconOffsetY + 9.5) * s.iconScale;
                double captionInkTop = dropNorm + s.captionOffsetY * s.iconScale - 3.8 * captionWorld;
                assert(captionInkTop - iconInkBottom > 1.8);
            }
        }
    }
}

static void check_tiktok_liquid_deformation_and_sampling(void) {
    // Standard 375pt iPhone with 4 tabs + camera
    check_tiktok_liquid_shape_config(375.0, 254.0, 62.0, 206.7, 62.0, 12.0, 1.0, 4);
    // Large 440pt Pro Max with 4 tabs + camera
    check_tiktok_liquid_shape_config(440.0, 300.0, 62.0, 244.0, 62.0, 12.0, 1.0, 4);
    // No camera button (removed by another tweak)
    check_tiktok_liquid_shape_config(440.0, 324.0, 62.0, 262.4, 0.0, 0.0, 1.0, 4);
    // Asymmetric settings: 80% capsule height + 125% camera size
    check_tiktok_liquid_shape_config(393.0, 210.0, 49.6, 171.0, 77.5, 12.0, 0.80, 4);
    // 3 tabs with shortened capsule length
    check_tiktok_liquid_shape_config(375.0, 192.0, 62.0, 155.0, 56.0, 12.0, 1.0, 3);
}

static void check_tiktok_boundary_damping_and_velocity_rebound(void) {
    // 1. Progressive boundary damping on drag target beyond stroke=42pt and at boundary
    double dAt40 = DKTikTokDragTargetWithBoundary(0.0, 1, 40.0) - DKTikTokDragTargetWithBoundary(0.0, 1, 39.0);
    double dAt90 = DKTikTokDragTargetWithBoundary(0.0, 1, 90.0) - DKTikTokDragTargetWithBoundary(0.0, 1, 89.0);
    double dAt160 = DKTikTokDragTargetWithBoundary(0.0, 1, 160.0) - DKTikTokDragTargetWithBoundary(0.0, 1, 159.0);
    // Negative pull grows more slowly as distance increases (monotonically increasing resistance)
    assert(dAt40 < 0.0 && dAt90 < 0.0 && dAt160 < 0.0);
    assert(fabs(dAt160) < fabs(dAt90) && fabs(dAt90) < fabs(dAt40));
    assert(DKTikTokDragTargetWithBoundary(0.0, 1, 1000.0) >= -0.056);
    assert(DKTikTokDragTargetWithBoundary(1.0, -1, 1000.0) <= 1.046);
    // C1 join at stroke = DKFeedDragStroke
    double at42 = DKTikTokDragTargetWithBoundary(0.0, -1, DKFeedDragStroke);
    double at42p = DKTikTokDragTargetWithBoundary(0.0, -1, DKFeedDragStroke + 1e-4);
    assert(fabs(at42 - 1.0) < 1e-12);
    assert(fabs((at42p - at42) / 1e-4) < 1e-3);

    // 2. Multi-speed release comparison: light cancel < slow commit < medium commit < fast flick;
    // all settle cleanly with ZERO secondary bounce and exact final state (goal, v=0, stretch=0).
    double speeds[4] = { 0.0, 120.0, 550.0, 1200.0 };
    double peaks[4] = { 0.0, 0.0, 0.0, 0.0 };
    for (int s = 0; s < 4; s++) {
        int cancel = (s == 0);
        double goal = cancel ? 0.0 : 1.0;
        double x = cancel ? 0.08 : 0.12;
        double v = cancel ? 0.15 : 0.5;
        double stretch = DKTikTokStretchStep(0.0, v, 1.0 / 120.0);
        if (!cancel) DKFeedApplySwipeImpulse(x, goal, &v, -speeds[s]);
        DKFeedSpringConfig cfg = DKFeedResolveSpringConfig(0, cancel, speeds[s], 0);
        double direction = cancel ? -1.0 : 1.0;
        int crossed = 0, returning = 0;
        double prev = x;
        for (int step = 0; step < 360; step++) {
            double next = DKFeedSpringStepConfigured(x, goal, &v, 1.0 / 120.0, cfg);
            stretch = DKTikTokStretchStep(stretch, v, 1.0 / 120.0);
            double outward = direction * (next - goal);
            if (outward > 0.0) crossed = 1;
            if (crossed && direction * (next - prev) < -1e-12) returning = 1;
            if (returning) {
                assert(direction * (next - prev) <= 1e-12);
                assert(outward >= -1e-12);
            }
            if (outward > peaks[s]) peaks[s] = outward;
            prev = x = next;
        }
        assert(x == goal && v == 0.0 && stretch == 0.0);
    }
    assert(peaks[0] < 0.002);
    assert(peaks[1] < peaks[2] && peaks[2] < peaks[3]);
    assert(peaks[3] > 0.010 && peaks[3] < 0.035);

    // 3. Extreme outward velocity past boundary gets progressively damped (no wild rubber-band oscillation)
    double ex = 1.0, ev = 12.0, exPeak = 0.0;
    int exReturning = 0;
    double exPrev = ex;
    DKFeedSpringConfig fastCfg = DKFeedResolveSpringConfig(0, 0, 1200.0, 0);
    for (int step = 0; step < 360; step++) {
        double next = DKFeedSpringStepConfigured(ex, 1.0, &ev, 1.0 / 120.0, fastCfg);
        if (next - 1.0 > exPeak) exPeak = next - 1.0;
        if (next < exPrev - 1e-12) exReturning = 1;
        if (exReturning) {
            assert(next <= exPrev + 1e-12);
            assert(next >= 1.0 - 1e-12);
        }
        exPrev = ex = next;
    }
    assert(ex == 1.0 && ev == 0.0);
    assert(exPeak > 0.05 && exPeak < 0.35);

    // 4. Fast downward expand flick symmetry
    double dx = 0.88, dv = -0.4, dStretch = 0.0;
    DKFeedApplySwipeImpulse(dx, 0.0, &dv, 1200.0);
    assert(dv < -0.8 && dv >= -1.50);
    for (int step = 0; step < 360; step++) {
        dx = DKFeedSpringStepConfigured(dx, 0.0, &dv, 1.0 / 120.0, fastCfg);
        dStretch = DKTikTokStretchStep(dStretch, dv, 1.0 / 120.0);
    }
    assert(dx == 0.0 && dv == 0.0 && dStretch == 0.0);

    // 5. 60Hz vs 120Hz step compatibility across spring + stretch + full TikTok geometry
    for (int dir = 0; dir < 2; dir++) {
        double goal = dir == 0 ? 1.0 : 0.0;
        double start = dir == 0 ? 0.0 : 1.0;
        double x60 = start, v60 = 0.0, s60 = 0.0;
        double x120 = start, v120 = 0.0, s120 = 0.0;
        DKFeedApplySwipeImpulse(x60, goal, &v60, dir == 0 ? -1100.0 : 1100.0);
        DKFeedApplySwipeImpulse(x120, goal, &v120, dir == 0 ? -1100.0 : 1100.0);
        double peak60 = 0.0, peak120 = 0.0;
        for (int f = 0; f < 120; f++) {
            double pv60 = v60;
            x60 = DKFeedSpringStepConfigured(x60, goal, &v60, 1.0 / 60.0, fastCfg);
            s60 = DKTikTokStretchStep(s60, 0.5 * (pv60 + v60), 1.0 / 60.0);
            for (int sub = 0; sub < 2; sub++) {
                double pv120 = v120;
                x120 = DKFeedSpringStepConfigured(x120, goal, &v120, 1.0 / 120.0, fastCfg);
                s120 = DKTikTokStretchStep(s120, 0.5 * (pv120 + v120), 1.0 / 120.0);
            }
            double o60 = (dir == 0 ? 1.0 : -1.0) * (x60 - goal);
            double o120 = (dir == 0 ? 1.0 : -1.0) * (x120 - goal);
            if (o60 > peak60) peak60 = o60;
            if (o120 > peak120) peak120 = o120;
            assert(fabs(x60 - x120) < 0.005);
            assert(fabs(s60 - s120) < 0.008);
            DKTikTokDockGeometry g60 = DKTikTokDockShape(254.0, 62.0, 206.7, 62.0, 12.0, 1.0, x60, s60);
            DKTikTokDockGeometry g120 = DKTikTokDockShape(254.0, 62.0, 206.7, 62.0, 12.0, 1.0, x120, s120);
            assert(fabs(g60.capsuleWidth - g120.capsuleWidth) < 0.5);
            assert(fabs(g60.capsuleHeight - g120.capsuleHeight) < 0.25);
            assert(fabs(g60.cameraX - g120.cameraX) < 0.5);
        }
        assert(fabs(peak60 - peak120) < 0.002);
        assert(x60 == goal && x120 == goal && v60 == 0.0 && v120 == 0.0 && s60 == 0.0 && s120 == 0.0);
    }

    // 6. Reverse drag with stretch & geometry continuity at 60Hz and 120Hz (never loses velocity)
    const double rates[2] = { 60.0, 120.0 };
    for (int r = 0; r < 2; r++) {
        double hz = rates[r];
        double dt = 1.0 / hz;
        DKFeedPanState pan;
        DKFeedPanReset(&pan, 0, 0, 0.0);
        double shown = 0.0, vel = 0.0, stretch = 0.0;
        DKFeedSpringConfig dragCfg = DKFeedResolveSpringConfig(1, 0, 480.0, 0);
        DKTikTokDockGeometry prevG = DKTikTokDockShape(254.0, 62.0, 206.7, 62.0, 12.0, 1.0, 0.0, 0.0);
        // Drag UP 36pt
        int upFrames = (int)(hz * 0.20);
        for (int i = 1; i <= upFrames; i++) {
            double y = -36.0 * ((double)i / (double)upFrames);
            DKFeedPanDecision dec = DKFeedPanStep(&pan, 0.0, y, -180.0, -y, fmax(0.0, fmin(1.0, shown)), 0);
            double target = (dec.action == DKFeedPanActionUpdate) ? dec.tiktokDragTarget : shown;
            shown = DKFeedSpringStepConfigured(shown, target, &vel, dt, dragCfg);
            stretch = DKTikTokStretchStep(stretch, vel, dt);
            DKTikTokDockGeometry curG = DKTikTokDockShape(254.0, 62.0, 206.7, 62.0, 12.0, 1.0, shown, stretch);
            assert(fabs(curG.capsuleWidth - prevG.capsuleWidth) < 4.5);
            assert(fabs(curG.cameraX - prevG.cameraX) < 4.5);
            prevG = curG;
        }
        assert(vel > 0.8 && stretch > 0.15);
        // Immediately reverse DOWN 32pt: velocity must cross zero smoothly without disappearing
        double velAtReverse = vel;
        int sawStillPositive = 0, sawNegative = 0;
        int downFrames = (int)(hz * 0.25);
        for (int i = 1; i <= downFrames; i++) {
            double y = -36.0 + 32.0 * ((double)i / (double)downFrames);
            DKFeedPanDecision dec = DKFeedPanStep(&pan, 0.0, y, 220.0, -y, fmax(0.0, fmin(1.0, shown)), 0);
            double target = (dec.action == DKFeedPanActionUpdate) ? dec.tiktokDragTarget : shown;
            shown = DKFeedSpringStepConfigured(shown, target, &vel, dt, dragCfg);
            stretch = DKTikTokStretchStep(stretch, vel, dt);
            if (i == 1 && vel > 0.0 && vel < velAtReverse) sawStillPositive = 1;
            if (vel < -0.5) sawNegative = 1;
            DKTikTokDockGeometry curG = DKTikTokDockShape(254.0, 62.0, 206.7, 62.0, 12.0, 1.0, shown, stretch);
            assert(fabs(curG.capsuleWidth - prevG.capsuleWidth) < 4.5);
            prevG = curG;
        }
        assert(sawStillPositive && sawNegative);

        // Interrupt mid-flight via tab switch / animation cancel -> exact rest recovery
        assert(DKFeedResolveTabSyncAction(0, 1, 1) == DKFeedTabSyncResetAnimate);
        vel = (vel > 0.0) ? 0.0 : vel;
        stretch = 0.0;
        DKFeedSpringConfig resetCfg = DKFeedResolveSpringConfig(0, 0, 380.0, 0);
        for (int i = 0; i < (int)(hz * 2.0); i++) {
            shown = DKFeedSpringStepConfigured(shown, 0.0, &vel, dt, resetCfg);
            stretch = DKTikTokStretchStep(stretch, vel, dt);
        }
        assert(shown == 0.0 && vel == 0.0 && stretch == 0.0);
        DKTikTokDockGeometry restored = DKTikTokDockShape(254.0, 62.0, 206.7, 62.0, 12.0, 1.0, shown, stretch);
        assert(fabs(restored.capsuleWidth - 254.0) < 1e-9 && fabs(restored.capsuleHeight - 62.0) < 1e-9);
        assert(fabs(restored.cameraScale - 1.0) < 1e-12 && fabs(restored.iconScale - 1.0) < 1e-12);
        assert(fabs(restored.captionAlpha - 1.0) < 1e-12);
    }
}

static void check_siriai_liquid_config(double screenW, double capW, double capH,
                                       double cam, double gap, double bottomLimit) {
    double totalW = capW + (cam > 0.0 ? gap + cam : 0.0);
    double restLeft = (screenW - totalW) * 0.5;
    double midX = screenW * 0.5;
    double expectedLineW = totalW * DKSiriaiLineWidthRatio;
    double expectedThin = fmin(capH, fmax(2.0, fmin(4.0, capH * 0.037)));

    // Endpoints match identically across both collapse (expandBlend=0) and expand (expandBlend=1)
    for (int bi = 0; bi <= 1; bi++) {
        double b = (double)bi;
        DKSiriaiLiquidGeometry r = DKSiriaiLiquidShape(capW, capH, cam, gap, bottomLimit, 0.0, 1.0, b, 0.0);
        DKSiriaiLiquidGeometry l = DKSiriaiLiquidShape(capW, capH, cam, gap, bottomLimit, 1.0, DKSiriaiWhiteProgress, b, 0.0);
        assert(fabs(r.width - capW) < 1e-9 && fabs(r.height - capH) < 1e-9);
        assert(fabs(r.cornerRadius - 0.5 * fmin(capW, capH)) < 1e-9);
        assert(fabs(r.iconScale - 1.0) < 1e-12 && fabs(r.iconAlpha - 1.0) < 1e-12);
        assert(fabs(r.captionAlpha - 1.0) < 1e-12 && fabs(r.glassAlpha - 1.0) < 1e-12);
        assert(fabs(r.whiteAmount) < 1e-12 && fabs(r.surfaceAlpha - 1.0) < 1e-12);
        assert(fabs(r.luminousSheen) < 1e-12);
        if (cam > 0.0) {
            assert(fabs(r.cameraScale - 1.0) < 1e-12 && fabs(r.cameraAlpha - 1.0) < 1e-12);
            assert(fabs(r.gap - gap) < 1e-9);
        }
        assert(fabs(l.width - expectedLineW) < 1e-9 && fabs(l.height - expectedThin) < 1e-9);
        assert(fabs(l.cornerRadius - expectedThin * 0.5) < 1e-9);
        assert(fabs(restLeft + l.centerX - midX) < 1e-9);
        assert(l.centerY + l.height * 0.5 <= bottomLimit + 1e-9);
        assert(fabs(l.whiteAmount - 1.0) < 1e-12 && fabs(l.surfaceAlpha - 1.0) < 1e-12);
        assert(fabs(l.glassAlpha) < 1e-12 && fabs(l.iconAlpha) < 1e-12 && fabs(l.captionAlpha) < 1e-12);
        assert(fabs(l.cameraAlpha) < 1e-12 && fabs(l.cameraScale) < 1e-12);
        assert(l.luminousSheen > 0.20 && l.luminousSheen < 0.55);
    }

    // 2000+ continuous collapse samples (Stage 1 -> Stage 2 -> Stage 3)
    const int steps = 2000;
    double prevW = capW, prevH = capH, prevCapA = 1.0, prevIconA = 1.0;
    double captionHalfP = -1.0, iconHalfP = -1.0, camHalfP = -1.0;
    double peakSheen = 0.0;
    for (int i = 0; i <= steps; i++) {
        double prog = (double)i / (double)steps;
        DKSiriaiLiquidGeometry s = DKSiriaiLiquidShape(capW, capH, cam, gap, bottomLimit, prog, 1.0, 0.0, 0.0);
        assert(isfinite(s.width) && s.width > 0.0 && isfinite(s.height) && s.height > 0.0);
        assert(fabs(s.cornerRadius - 0.5 * fmin(s.width, s.height)) < 1e-9);
        assert(s.centerY + s.height * 0.5 <= bottomLimit + 1e-9);

        double leftEdge = restLeft + s.centerX - s.width * 0.5;
        double rightEdge = (cam > 0.0)
            ? (restLeft + s.cameraX + cam * s.cameraScale * 0.5)
            : (leftEdge + s.width);
        assert(fabs((leftEdge + rightEdge) * 0.5 - midX) < 1e-9);
        double visRight = (cam > 0.0 && s.cameraAlpha > 0.01) ? rightEdge : (leftEdge + s.width);
        assert(fabs((leftEdge + visRight) * 0.5 - midX) < 0.12);
        // Never blanks out during glass-to-line handoff
        assert(fmax(s.whiteAmount, s.glassAlpha) > 0.85);
        // Stage 1: content never vanishes instantaneously right after start
        if (prog <= 0.04) assert(s.iconAlpha > 0.99 && s.captionAlpha > 0.95);
        // Stage 2: avoid pure flat pancaking in mid-stroke (aspect ratio stays graceful)
        if (prog >= 0.25 && prog <= 0.65) {
            assert((s.width / s.height) < 10.5);
        }
        if (i > 0) {
            assert(s.width <= prevW + 1e-9 && s.height <= prevH + 1e-9);
            assert(fabs(s.width - prevW) < 0.45 && fabs(s.height - prevH) < 0.25);
            assert(s.captionAlpha <= prevCapA + 1e-12 && s.iconAlpha <= prevIconA + 1e-12);
        }
        if (captionHalfP < 0.0 && s.captionAlpha <= 0.5) captionHalfP = prog;
        if (iconHalfP < 0.0 && s.iconAlpha <= 0.5) iconHalfP = prog;
        if (cam > 0.0 && camHalfP < 0.0 && s.cameraAlpha <= 0.5) camHalfP = prog;
        if (s.luminousSheen > peakSheen) peakSheen = s.luminousSheen;
        prevW = s.width;
        prevH = s.height;
        prevCapA = s.captionAlpha;
        prevIconA = s.iconAlpha;
    }
    // Caption fades earlier than icons during Stage 1->2
    assert(captionHalfP > 0.05 && iconHalfP > captionHalfP + 0.08);
    if (cam > 0.0) assert(camHalfP > captionHalfP);
    assert(peakSheen > 0.55);

    // Reverse expand (expandBlend=1.0, p: 1.0 -> 0.0): distinct 6-stage choreography (NOT reverse playback!)
    double eLineW30 = -1.0, eGlass50 = -1.0, eCam50 = -1.0, eIcon50 = -1.0, eCap50 = -1.0;
    double prevEW = expectedLineW, prevEH = expectedThin;
    for (int i = 0; i <= steps; i++) {
        double expandFrac = (double)i / (double)steps;
        double prog = 1.0 - expandFrac;
        double matP = (expandFrac < 0.14) ? (DKSiriaiWhiteProgress - (DKSiriaiWhiteProgress - 1.0) * (expandFrac / 0.14)) : 1.0;
        DKSiriaiLiquidGeometry s = DKSiriaiLiquidShape(capW, capH, cam, gap, bottomLimit, prog, matP, 1.0, 0.0);
        assert(isfinite(s.width) && s.width > 0.0 && isfinite(s.height) && s.height > 0.0);
        assert(s.centerY + s.height * 0.5 <= bottomLimit + 1e-9);
        double leftEdge = restLeft + s.centerX - s.width * 0.5;
        double rightEdge = (cam > 0.0)
            ? (restLeft + s.cameraX + cam * s.cameraScale * 0.5)
            : (leftEdge + s.width);
        assert(fabs((leftEdge + rightEdge) * 0.5 - midX) < 1e-9);
        double visRight = (cam > 0.0 && s.cameraAlpha > 0.01) ? rightEdge : (leftEdge + s.width);
        assert(fabs((leftEdge + visRight) * 0.5 - midX) < 0.12);
        // Zero blank gap during line -> glass reverse handoff
        assert(fmax(s.whiteAmount, s.glassAlpha) > 0.65);

        if (i > 0) {
            assert(s.width >= prevEW - 1e-9 && s.height >= prevEH - 1e-9);
        }
        double wFrac = (s.width - expectedLineW) / (capW - expectedLineW);
        double hFrac = (s.height - expectedThin) / (capH - expectedThin);
        // Stage 1: line extends horizontally ahead of vertical inflation!
        if (expandFrac >= 0.20 && expandFrac <= 0.40) {
            assert(wFrac > hFrac + 0.12 && wFrac > hFrac * 2.0);
        }
        if (eLineW30 < 0.0 && wFrac >= 0.30) eLineW30 = expandFrac;
        if (eGlass50 < 0.0 && s.glassAlpha >= 0.50) eGlass50 = expandFrac;
        if (cam > 0.0 && eCam50 < 0.0 && s.cameraAlpha >= 0.50) eCam50 = expandFrac;
        if (eIcon50 < 0.0 && s.iconAlpha >= 0.50) eIcon50 = expandFrac;
        if (eCap50 < 0.0 && s.captionAlpha >= 0.50) eCap50 = expandFrac;
        prevEW = s.width;
        prevEH = s.height;
    }
    // Verify strict reverse-expand staging order:
    // 1. Line extends & 3. Glass restores -> 4. Camera appears -> 5. Icons recover -> 6. Text recovers last!
    assert(eGlass50 > 0.0 && eGlass50 < eIcon50);
    assert(eLineW30 > 0.0 && eLineW30 < eIcon50);
    if (cam > 0.0) {
        assert(eGlass50 < eCam50 && eCam50 < eIcon50);
    }
    assert(eIcon50 < eCap50 - 0.12);

    // Compare collapse vs expand at mid-progress (p=0.50): must be genuinely distinct!
    DKSiriaiLiquidGeometry midCol = DKSiriaiLiquidShape(capW, capH, cam, gap, bottomLimit, 0.50, 1.0, 0.0, 0.0);
    DKSiriaiLiquidGeometry midExp = DKSiriaiLiquidShape(capW, capH, cam, gap, bottomLimit, 0.50, 1.0, 1.0, 0.0);
    assert(fabs(midExp.width - midCol.width) > 10.0);
    assert(midExp.width > midCol.width); // Expand stretches horizontally earlier than collapse!

    // Rebound symmetry & bottom-limit clamping at both open (0.0) and line (1.0)
    for (int end = 0; end <= 1; end++) {
        DKSiriaiLiquidGeometry reb = DKSiriaiLiquidShape(capW, capH, cam, gap, bottomLimit,
            (double)end, end ? DKSiriaiWhiteProgress : 1.0, end ? 0.0 : 1.0, 0.0);
        DKSiriaiLiquidApplyRebound(&reb, end ? 0.04 : -0.04, totalW, cam, bottomLimit);
        double leftEdge = restLeft + reb.centerX - reb.width * 0.5;
        double rightEdge = (cam > 0.0 && reb.cameraScale > 0.0)
            ? (restLeft + reb.cameraX + cam * reb.cameraScale * 0.5)
            : (leftEdge + reb.width);
        assert(fabs((leftEdge + rightEdge) * 0.5 - midX) < 1e-9);
        assert(reb.centerY + reb.height * 0.5 <= bottomLimit + 1e-9);
        // Open rebound matches C1 endpoint tangent (gentle upward bloom bounded within 10% of capsule height).
        assert(reb.centerY - reb.height * 0.5 >= -(capH * 0.10) - 1e-9);
        assert(fabs(reb.cornerRadius - 0.5 * fmin(reb.width, reb.height)) < 1e-9);
    }
}

static void check_siriai_liquid_morph_and_reverse_expand(void) {
    check_siriai_liquid_config(375.0, 254.0, 62.0, 62.0, 12.0, 80.0);
    check_siriai_liquid_config(440.0, 300.0, 62.0, 62.0, 12.0, 83.0);
    check_siriai_liquid_config(440.0, 324.0, 62.0, 0.0, 0.0, 83.0);
    // Oversized 130% camera button & smaller 75% capsule height
    check_siriai_liquid_config(393.0, 200.0, 46.5, 80.6, 12.0, 83.0);
    // Compact SE-sized screen
    check_siriai_liquid_config(320.0, 210.0, 56.0, 50.0, 12.0, 72.0);
}

static void check_siriai_physics_breathing_fade_and_state_machine(void) {
    // 1. SiriAI spring parameters are distinctly calmer & more damped than TikTok (never copied!)
    DKFeedSpringConfig tkFollowSlow = DKFeedResolveSpringConfig(1, 0, 100.0, 0);
    DKFeedSpringConfig siFollowSlow = DKSiriaiResolveSpringConfig(1, 0, 100.0, 0);
    assert(siFollowSlow.omega0 < tkFollowSlow.omega0 - 3.0);

    DKFeedSpringConfig tkCancel = DKFeedResolveSpringConfig(0, 1, 0.0, 0);
    DKFeedSpringConfig siCancel = DKSiriaiResolveSpringConfig(0, 1, 0.0, 0);
    assert(siCancel.omega0 < tkCancel.omega0 && siCancel.zeta > tkCancel.zeta);

    DKFeedSpringConfig tkFast = DKFeedResolveSpringConfig(0, 0, 1000.0, 0);
    DKFeedSpringConfig siFastCol = DKSiriaiResolveSpringConfig(0, 0, 1000.0, 0);
    DKFeedSpringConfig siFastExp = DKSiriaiResolveSpringConfig(0, 0, 1000.0, 1);
    assert(siFastCol.omega0 < tkFast.omega0 - 1.5 && siFastCol.zeta > tkFast.zeta);
    assert(siFastExp.omega0 < tkFast.omega0 - 1.5 && siFastExp.zeta > tkFast.zeta);

    // SiriAI swipe impulse is more restrained than TikTok, especially when expanding at high flick speed
    double vTk = 0.0, vSiCol = 0.0, vSiExp = 0.0;
    DKFeedApplySwipeImpulse(0.0, 1.0, &vTk, -1800.0);
    DKSiriaiApplySwipeImpulse(0.0, 1.0, &vSiCol, -1800.0);
    DKSiriaiApplySwipeImpulse(1.0, 0.0, &vSiExp, 1800.0);
    assert(vSiCol > 0.5 && vSiCol < vTk && vSiCol <= 1.18);
    assert(vSiExp < -0.5 && fabs(vSiExp) < fabs(vSiCol) && fabs(vSiExp) <= 1.05);

    // 2. Short-line breathing: restrained amplitude (<=10% down, zero flicker), strictly mutually exclusive with gesture/fade/cover/reduceMotion
    assert(DKSiriaiBreathEligible(1, 0, 0, 0, 0, 1.0, 0.0, 1.0, 1.0) == 1);
    assert(DKSiriaiBreathEligible(1, 1, 0, 0, 0, 1.0, 0.0, 1.0, 1.0) == 0); // User gesture stops breath!
    assert(DKSiriaiBreathEligible(1, 0, 1, 0, 0, 1.0, 0.0, 1.0, 1.0) == 0); // Fading stops breath!
    assert(DKSiriaiBreathEligible(1, 0, 0, 1, 0, 1.0, 0.0, 1.0, 1.0) == 0); // Native cover stops breath!
    assert(DKSiriaiBreathEligible(1, 0, 0, 0, 1, 1.0, 0.0, 1.0, 1.0) == 0); // ReduceMotion disables breath!
    assert(DKSiriaiBreathEligible(0, 0, 0, 0, 0, 0.0, 0.0, 1.0, 0.0) == 0); // Expanded disables breath!
    assert(DKSiriaiBreathEligible(1, 0, 0, 0, 0, 1.0, 0.0, 0.4, 1.0) == 0); // Partially faded disables breath!

    double minBreath = 1.0, maxBreath = 0.0, prevBreath = 0.84;
    for (int ms = 0; ms <= 4400; ms += 10) {
        double op = DKSiriaiBreathOpacity(0.84, ms / 1000.0, 1, 0);
        if (op < minBreath) minBreath = op;
        if (op > maxBreath) maxBreath = op;
        if (ms > 0) assert(fabs(op - prevBreath) < 0.002); // Silky smooth, zero flicker!
        prevBreath = op;
    }
    assert(fabs(maxBreath - 0.84) < 1e-6 && fabs(minBreath - 0.84 * 0.90) < 1e-4);
    assert(DKSiriaiBreathOpacity(0.84, 2.2, 0, 0) == 0.84); // Inactive restores exact base opacity
    assert(DKSiriaiBreathOpacity(0.84, 2.2, 1, 1) == 0.84); // ReduceMotion keeps exact base opacity

    // 3. Stale fade/animation ticket generation & session guards (old tasks NEVER overwrite new state!)
    assert(DKSiriaiCanAcceptFadeTicket(5, 5, 2, 2, 0, 1, 1) == 1);
    assert(DKSiriaiCanAcceptFadeTicket(4, 5, 2, 2, 0, 1, 1) == 0); // Stale fadeGeneration
    assert(DKSiriaiCanAcceptFadeTicket(5, 5, 1, 2, 0, 1, 1) == 0); // Stale sessionGeneration (after teardown/drag)
    assert(DKSiriaiCanAcceptFadeTicket(5, 5, 2, 2, 1, 1, 1) == 0); // User started dragging
    assert(DKSiriaiCanAcceptFadeTicket(5, 5, 2, 2, 0, 0, 1) == 0); // Hide-line pref disabled
    assert(DKSiriaiCanAcceptFadeTicket(5, 5, 2, 2, 0, 1, 0) == 0); // No longer compact

    // 4. Short-line fade-out (1.0 -> 1.16 -> 1.34) & re-appearance on drag down, geometry strictly stationary during fade!
    double mat = 1.0;
    DKSiriaiLiquidGeometry lineAtWhite = DKSiriaiLiquidShape(254.0, 62.0, 62.0, 12.0, 80.0, 1.0, DKSiriaiWhiteProgress, 0.0, 0.0);
    for (int f = 0; f < 60; f++) {
        mat = DKSiriaiMaterialStep(mat, 1.0, 1.0, 1.0, 0, 0, 1.0 / 120.0);
    }
    assert(fabs(mat - DKSiriaiWhiteProgress) < 1e-9);
    // Start fade-out to hidden
    double prevSurf = 1.0;
    for (int f = 0; f < 60; f++) {
        mat = DKSiriaiMaterialStep(mat, 1.0, 1.0, 1.0, 1, 0, 1.0 / 120.0);
        DKSiriaiLiquidGeometry s = DKSiriaiLiquidShape(254.0, 62.0, 62.0, 12.0, 80.0, 1.0, mat, 0.0, 0.0);
        assert(s.surfaceAlpha <= prevSurf + 1e-12);
        // Geometry remains 100% invariant while fading -> zero progress bar jump!
        assert(fabs(s.width - lineAtWhite.width) < 1e-12 && fabs(s.height - lineAtWhite.height) < 1e-12);
        assert(fabs(s.centerX - lineAtWhite.centerX) < 1e-12 && fabs(s.centerY - lineAtWhite.centerY) < 1e-12);
        prevSurf = s.surfaceAlpha;
    }
    assert(fabs(mat - DKSiriaiHiddenProgress) < 1e-9 && prevSurf == 0.0);
    // Re-show on dragging down (even tiny initial move immediately starts surfacing line!)
    double matWake = DKSiriaiMaterialStep(mat, 1.0, 0.99, 0.0, 0, 0, 1.0 / 120.0);
    assert(matWake < mat);
    for (int f = 0; f < 60; f++) {
        double g = fmax(0.0, 0.99 - f * 0.02);
        double prevG = fmin(1.0, g + 0.02);
        matWake = DKSiriaiMaterialStep(matWake, prevG, g, 0.0, 0, 0, 1.0 / 120.0);
    }
    assert(fabs(matWake - 1.0) < 1e-9);

    // 5. 60Hz vs 120Hz compatibility across full SiriAI collapse AND reverse-expand trajectories
    for (int dir = 0; dir < 2; dir++) {
        int expanding = (dir == 1);
        double start = expanding ? 1.0 : 0.0;
        double goal = expanding ? 0.0 : 1.0;
        double x60 = start, v60 = 0.0, b60 = expanding ? 0.0 : 1.0, t60 = 0.0, m60 = expanding ? DKSiriaiWhiteProgress : 1.0;
        double x120 = start, v120 = 0.0, b120 = b60, t120 = 0.0, m120 = m60;
        DKSiriaiApplySwipeImpulse(x60, goal, &v60, expanding ? 1000.0 : -1000.0);
        DKSiriaiApplySwipeImpulse(x120, goal, &v120, expanding ? 1000.0 : -1000.0);
        DKFeedSpringConfig cfg = DKSiriaiResolveSpringConfig(0, 0, 1000.0, expanding);
        int returning60 = 0;
        double prev60 = x60;
        for (int f = 0; f < 180; f++) {
            double pv60 = v60, pg60 = fmax(0.0, fmin(1.0, x60));
            x60 = DKFeedSpringStepConfigured(x60, goal, &v60, 1.0 / 60.0, cfg);
            double g60 = fmax(0.0, fmin(1.0, x60));
            b60 = DKSiriaiDirectionBlendStep(b60, expanding, 1.0 / 60.0);
            t60 = DKSiriaiTensionStep(t60, 0.5 * (pv60 + v60), 1.0 / 60.0);
            m60 = DKSiriaiMaterialStep(m60, pg60, g60, goal, 0, 0, 1.0 / 60.0);
            double outward60 = (expanding ? -1.0 : 1.0) * (x60 - goal);
            if (outward60 > 0.0 && (expanding ? (x60 > prev60 + 1e-12) : (x60 < prev60 - 1e-12))) returning60 = 1;
            if (returning60) assert(outward60 >= -1e-12); // Zero secondary bounce!
            prev60 = x60;

            for (int sub = 0; sub < 2; sub++) {
                double pv120 = v120, pg120 = fmax(0.0, fmin(1.0, x120));
                x120 = DKFeedSpringStepConfigured(x120, goal, &v120, 1.0 / 120.0, cfg);
                double g120 = fmax(0.0, fmin(1.0, x120));
                b120 = DKSiriaiDirectionBlendStep(b120, expanding, 1.0 / 120.0);
                t120 = DKSiriaiTensionStep(t120, 0.5 * (pv120 + v120), 1.0 / 120.0);
                m120 = DKSiriaiMaterialStep(m120, pg120, g120, goal, 0, 0, 1.0 / 120.0);
            }
            assert(fabs(x60 - x120) < 0.004);
            assert(fabs(b60 - b120) < 0.002);
            assert(fabs(t60 - t120) < 0.006);
            assert(fabs(m60 - m120) < 0.012);
        }
        assert(x60 == goal && x120 == goal && v60 == 0.0 && v120 == 0.0);
        assert(t60 == 0.0 && t120 == 0.0 && b60 == (double)expanding && b120 == (double)expanding);
    }

    // 6. Rapid forward/reverse dragging & repeated tab switching (10 cycles) -> zero jump, exact recovery!
    double shown = 0.0, vel = 0.0, blend = 0.0, tension = 0.0, matS = 1.0;
    const double dt = 1.0 / 120.0;
    DKFeedSpringConfig dragCfg = DKSiriaiResolveSpringConfig(1, 0, 520.0, 0);
    DKSiriaiLiquidGeometry prevShape = DKSiriaiLiquidShape(254.0, 62.0, 62.0, 12.0, 80.0, 0.0, 1.0, 0.0, 0.0);
    for (int cycle = 0; cycle < 10; cycle++) {
        // Drag UP mid-way
        for (int f = 1; f <= 20; f++) {
            double target = DKFeedContinuousDragTarget(0.0, -1, f * 1.8);
            double pv = vel, pg = fmax(0.0, fmin(1.0, shown));
            shown = DKFeedSpringStepConfigured(shown, target, &vel, dt, dragCfg);
            double g = fmax(0.0, fmin(1.0, shown));
            blend = DKSiriaiDirectionBlendStep(blend, 0, dt);
            tension = DKSiriaiTensionStep(tension, 0.5 * (pv + vel), dt);
            matS = DKSiriaiMaterialStep(matS, pg, g, target, 0, 0, dt);
            DKSiriaiLiquidGeometry cur = DKSiriaiLiquidShape(254.0, 62.0, 62.0, 12.0, 80.0, g, matS, blend, tension);
            assert(fabs(cur.width - prevShape.width) < 12.0 && fabs(cur.height - prevShape.height) < 4.0);
            prevShape = cur;
        }
        // Sudden reversal DOWN mid-collapse
        double revAnchor = fmax(0.0, fmin(1.0, shown));
        for (int f = 1; f <= 15; f++) {
            double target = DKFeedContinuousDragTarget(revAnchor, 1, f * 1.6);
            double pv = vel, pg = fmax(0.0, fmin(1.0, shown));
            shown = DKFeedSpringStepConfigured(shown, target, &vel, dt, dragCfg);
            double g = fmax(0.0, fmin(1.0, shown));
            blend = DKSiriaiDirectionBlendStep(blend, 1, dt);
            tension = DKSiriaiTensionStep(tension, 0.5 * (pv + vel), dt);
            matS = DKSiriaiMaterialStep(matS, pg, g, target, 0, 0, dt);
            DKSiriaiLiquidGeometry cur = DKSiriaiLiquidShape(254.0, 62.0, 62.0, 12.0, 80.0, g, matS, blend, tension);
            assert(fabs(cur.width - prevShape.width) < 12.0 && fabs(cur.height - prevShape.height) < 4.0);
            prevShape = cur;
        }
        // Tab switch mid-animation -> cleanly animates back to exact rest
        assert(DKFeedResolveTabSyncAction(0, 1, 1) == DKFeedTabSyncResetAnimate);
        if (vel > 0.0) vel = 0.0;
        tension = 0.0;
        DKFeedSpringConfig resetCfg = DKSiriaiResolveSpringConfig(0, 0, 380.0, 1);
        for (int f = 0; f < 240; f++) {
            double pv = vel, pg = fmax(0.0, fmin(1.0, shown));
            shown = DKFeedSpringStepConfigured(shown, 0.0, &vel, dt, resetCfg);
            double g = fmax(0.0, fmin(1.0, shown));
            blend = DKSiriaiDirectionBlendStep(blend, 1, dt);
            tension = DKSiriaiTensionStep(tension, 0.5 * (pv + vel), dt);
            matS = DKSiriaiMaterialStep(matS, pg, g, 0.0, 0, 0, dt);
        }
        assert(shown == 0.0 && vel == 0.0 && tension == 0.0 && fabs(matS - 1.0) < 1e-9);
        prevShape = DKSiriaiLiquidShape(254.0, 62.0, 62.0, 12.0, 80.0, 0.0, matS, blend, tension);
        assert(fabs(prevShape.width - 254.0) < 1e-9 && fabs(prevShape.height - 62.0) < 1e-9);
        assert(fabs(prevShape.cameraAlpha - 1.0) < 1e-12 && fabs(prevShape.iconAlpha - 1.0) < 1e-12 && fabs(prevShape.captionAlpha - 1.0) < 1e-12);
    }
}

int main(void) {
    check_centered_dock(440.0, 324.0, 62.0, 0.0, 83.0);
    check_centered_dock(375.0, 254.0, 62.0, 52.0, 80.0);
    check_centered_dock(440.0, 300.0, 56.0, 76.0, 83.0);
    check_tiktok_synchronous_scale_curve();
    check_spring_invariance_and_single_rebound(0);
    check_spring_invariance_and_single_rebound(1);
    check_velocity_preserving_reversals();
    check_continuous_drag_and_rapid_reversals();
    check_feed_pan_first_swipe_and_edge_cases();
    check_rebound_shape(324.0, 0.0, 83.0);
    check_rebound_shape(254.0, 52.0, 80.0);
    check_rebound_shape(300.0, 76.0, 76.0);
    check_tiktok_liquid_deformation_and_sampling();
    check_tiktok_boundary_damping_and_velocity_rebound();
    check_siriai_liquid_morph_and_reverse_expand();
    check_siriai_physics_breathing_fade_and_state_machine();
    puts("PASS: Synchronous capsule/button/icon/caption scaling, TikTok & SiriAI liquid deformation, 30/60/120 Hz harmonic spring, breathing and state guards");
    return 0;
}
