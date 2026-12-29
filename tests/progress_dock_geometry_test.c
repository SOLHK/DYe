#include "../src/Features/Progress/DKProgressDockGeometry.h"
#include "../src/Features/TabBar/DKSiriaiDockMotion.h"
#include "../src/Features/TabBar/DKTikTokDockLiquid.h"

#include <float.h>
#include <stdio.h>
#include <stdlib.h>

static unsigned int checks;

static void expect(int condition, const char *name) {
    checks++;
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", name);
        exit(EXIT_FAILURE);
    }
}

static int close_to(double actual, double expected) {
    return isfinite(actual) && fabs(actual - expected) < 1e-7;
}

static void expect_balanced(DKProgressDockGeometry geometry, double dockTop,
                            double trackHeight) {
    expect(geometry.valid && geometry.hasUpper, "visible content produces valid geometry");
    expect(close_to(dockTop - geometry.progressBottom, DKProgressDockGap),
           "track bottom stays DKProgressDockGap above the visible Dock");
    expect(close_to(geometry.progressTop - geometry.upperBottom, DKProgressDockGap),
           "related content stays DKProgressDockGap above the track");
    expect(close_to(geometry.progressBottom - geometry.progressTop, trackHeight),
           "automatic spacing preserves native track thickness");
}

static void expect_invalid(DKProgressDockGeometry geometry, const char *name) {
    expect(!geometry.valid, name);
    expect(!geometry.hasUpper && geometry.automaticProgressLift == 0.0
           && geometry.automaticRelatedLift == 0.0 && geometry.progressLift == 0.0
           && geometry.relatedLift == 0.0 && geometry.progressTop == 0.0
           && geometry.progressBottom == 0.0 && geometry.upperBottom == 0.0,
           "invalid geometry cannot leak nonfinite coordinates into UIKit");
}

static void check_recorded_endpoints(void) {
    // User's capture: HUD bottom 873, paused track bottom 871.1,
    // thickness 4 and visible related-search content bottom about 863pt.
    DKProgressDockGeometry expanded = DKProgressDockSolve(871.1, 4.0, 873.0, 863.0, 0.0, 0.0);
    expect_balanced(expanded, 873.0, 4.0);
    expect(close_to(expanded.automaticProgressLift, 871.1 - (873.0 - DKProgressDockGap)),
           "expanded Dock clears the captured 1.9pt squeeze with symmetric gap");
    expect(close_to(expanded.progressBottom, 873.0 - DKProgressDockGap),
           "expanded track bottom matches the reviewed geometry");
    expect(close_to(expanded.upperBottom, 873.0 - 2.0 * DKProgressDockGap - 4.0),
           "expanded related content reserves the same gap");

    DKProgressDockGeometry compact = DKProgressDockSolve(871.1, 4.0, 881.6, 863.0, 0.0, 0.0);
    expect_balanced(compact, 881.6, 4.0);
    expect(close_to(compact.automaticProgressLift, 871.1 - (881.6 - DKProgressDockGap)),
           "TikTok compact geometry removes only the needed lift");
    expect(close_to(compact.progressBottom - expanded.progressBottom, 8.6),
           "TikTok track follows the real change in the capsule top");

    DKProgressDockGeometry siriai = DKProgressDockSolve(871.1, 4.0, 942.5, 863.0, 0.0, 0.0);
    expect_balanced(siriai, 942.5, 4.0);
    expect(close_to(siriai.automaticProgressLift, 871.1 - (942.5 - DKProgressDockGap)),
           "SiriAI permits downward motion beyond the native HUD boundary");
    expect(close_to(siriai.progressBottom, 942.5 - DKProgressDockGap), "SiriAI track follows the actual white line");
    expect(close_to(siriai.upperBottom, 942.5 - 2.0 * DKProgressDockGap - 4.0),
           "SiriAI related content follows without a reserved-band shortcut");
}

static void check_motion_samples(void) {
    for (int mode = 0; mode < 2; mode++) {
        double previousBottom = 0.0;
        for (int sample = 0; sample <= 1000; sample++) {
            double progress = sample / 1000.0;
            double dockTop;
            if (mode == 0) {
                double scaleProgress = DKTikTokScaleProgress(progress);
                double height = 62.0 * (1.0 - 0.2 * scaleProgress);
                dockTop = 873.0 + 31.0 + 2.4 * scaleProgress - height * 0.5;
            } else {
                DKSiriaiDockGeometry shape = DKSiriaiDockShape(324.0, 62.0, 0.0, 0.0, 83.0, progress);
                dockTop = 873.0 + shape.centerY - shape.height * 0.5;
            }
            for (int height = 2; height <= 4; height += 2) {
                DKProgressDockGeometry geometry = DKProgressDockSolve(871.1, height, dockTop, 863.0, 0.0, 0.0);
                expect_balanced(geometry, dockTop, height);
                // Reconstruct untouched baselines just as the runtime's recorded
                // frame offsets do. Repeated layout must never add another lift.
                DKProgressDockGeometry repeated = DKProgressDockSolve(
                    geometry.progressBottom + geometry.progressLift, height, dockTop,
                    geometry.upperBottom + geometry.relatedLift, 0.0, 0.0);
                expect(close_to(repeated.progressLift, geometry.progressLift)
                       && close_to(repeated.relatedLift, geometry.relatedLift),
                       "repeated layout from native baselines is idempotent");
            }
            DKProgressDockGeometry current = DKProgressDockSolve(871.1, 4.0, dockTop, 863.0, 0.0, 0.0);
            if (sample > 0) {
                expect(current.progressBottom >= previousBottom - 1e-7,
                       "collapse follows the monotonically lowering Dock");
                expect(current.progressBottom - previousBottom < 0.25,
                       "motion samples contain no discontinuous geometry jump");
            }
            previousBottom = current.progressBottom;
        }
    }

    // The same gap also survives the real SiriAI shape's endpoint rebound.
    for (int endpoint = 0; endpoint <= 1; endpoint++) {
        for (int sample = 0; sample <= 100; sample++) {
            double overtravel = (endpoint ? 1.0 : -1.0) * sample / 1000.0;
            DKSiriaiDockGeometry shape = DKSiriaiDockShape(300.0, 62.0, 70.0, 12.0, 83.0, endpoint);
            DKSiriaiApplyRebound(&shape, overtravel, 382.0, 70.0, 83.0);
            double top = fmin(shape.centerY - shape.height * 0.5,
                              shape.cameraY - 35.0 * shape.cameraScale);
            expect_balanced(DKProgressDockSolve(871.1, 4.0, 873.0 + top, 863.0, 0.0, 0.0),
                            873.0 + top, 4.0);
        }
    }
}

static void check_manual_adjustments(void) {
    DKProgressDockGeometry base = DKProgressDockSolve(871.1, 4.0, 942.5, 863.0, 0.0, 0.0);
    DKProgressDockGeometry manual = DKProgressDockSolve(871.1, 4.0, 942.5, 863.0, 20.0, 7.0);
    expect(manual.valid, "manual settings retain valid geometry");
    expect(close_to(manual.automaticProgressLift, base.automaticProgressLift)
           && close_to(manual.automaticRelatedLift, base.automaticRelatedLift),
           "automatic geometry never cancels either manual adjustment");
    expect(close_to(manual.progressBottom, base.progressBottom - 20.0),
           "progress setting remains an independent final 20pt lift");
    expect(close_to(manual.upperBottom, base.upperBottom - 7.0),
           "related-content setting remains an independent final 7pt lift");
    expect(close_to(manual.progressLift, base.progressLift + 20.0)
           && close_to(manual.relatedLift, base.relatedLift + 7.0),
           "total lifts include the exact settings for baseline restoration");
    DKProgressDockGeometry repeated = DKProgressDockSolve(
        manual.progressBottom + manual.progressLift, 4.0, 942.5,
        manual.upperBottom + manual.relatedLift, 20.0, 7.0);
    expect(close_to(repeated.progressBottom, manual.progressBottom)
           && close_to(repeated.upperBottom, manual.upperBottom),
           "manual adjustments do not accumulate across layout callbacks");

    DKProgressDockGeometry translated = DKProgressDockSolve(971.1, 4.0, 1042.5, 963.0, 20.0, 7.0);
    expect(close_to(translated.progressLift, manual.progressLift)
           && close_to(translated.relatedLift, manual.relatedLift)
           && close_to(translated.progressBottom, manual.progressBottom + 100.0),
           "coordinate-system translation does not alter the applied lifts");

    DKProgressDockGeometry downward = DKProgressDockSolve(871.1, 4.0, 942.5, 863.0, -20.0, -7.0);
    expect(downward.valid, "extended slider ranges allow finite downward manual adjustments");
    expect(close_to(downward.automaticProgressLift, base.automaticProgressLift)
           && close_to(downward.automaticRelatedLift, base.automaticRelatedLift),
           "negative manual settings leave automatic spacing enabled");
    expect(close_to(downward.progressBottom, base.progressBottom + 20.0)
           && close_to(downward.upperBottom, base.upperBottom + 7.0),
           "negative manual settings remain independent final downward moves");
    expect(close_to(downward.progressLift, base.progressLift - 20.0)
           && close_to(downward.relatedLift, base.relatedLift - 7.0),
           "signed manual values are preserved in baseline-restoring total lifts");
    DKProgressDockGeometry downRepeated = DKProgressDockSolve(
        downward.progressBottom + downward.progressLift, 4.0, 942.5,
        downward.upperBottom + downward.relatedLift, -20.0, -7.0);
    expect(close_to(downRepeated.progressBottom, downward.progressBottom)
           && close_to(downRepeated.upperBottom, downward.upperBottom),
           "negative manual adjustments remain idempotent after baseline restoration");
}

static void check_cold_start_overlap_and_calm_hud_physics(void) {
    // Regression 1 (图一 8cd23d4d9423b3246462d6afc0ef0bcc.jpg):
    // Cold-start 440x956 cell with Glass capsule at y=882pt (progress top ~872pt -> ceiling 864pt):
    // 2-line emoji caption ("#迪士尼烟花🎆 深圳") extending to 889pt and right music disc ("玩同款") at 925pt
    // must be lifted cleanly to <= 864pt (at least DKProgressDockGap above progressTop/dockTop).
    double leftLift = DKProgressDockEnforceBottomClearance(0.0, 889.0, 864.0);
    expect(close_to(leftLift, 25.0) && (889.0 - leftLift) <= 864.0 + 1e-7,
           "2-line emoji caption overlapping 882pt Dock is lifted above 864pt ceiling");
    double rightLift = DKProgressDockEnforceBottomClearance(0.0, 925.0, 864.0);
    expect(close_to(rightLift, 61.0) && (925.0 - rightLift) <= 864.0 + 1e-7,
           "cold-start 925pt right music disc is lifted above 864pt ceiling");
    // Already-clear stack (untranslated 872pt with +12pt lift -> 860pt <= 864pt) must not receive extra upward drift.
    expect(close_to(DKProgressDockEnforceBottomClearance(12.0, 872.0, 864.0), 12.0),
           "already-cleared HUD stack is untouched and idempotent");

    // Regression 2 (TikTok Dock-centric physical elasticity vs. calm HUD):
    // Subtle pull-up (+6pt), subtle pull-down (-6pt), and fast flick produce clear physical
    // liftY + squash/stretch on the Dock body, while HUD progress stays locked at anchor (0.0 or 1.0)!
    double upMicro = DKTikTokResolveBodyMicroDrive(DKTikTokMicroResponseFromPull(8.0), 0.0, -680.0, 0.02, 1);
    double dnMicro = DKTikTokResolveBodyMicroDrive(DKTikTokMicroResponseFromPull(-8.0), 0.0, 680.0, 0.0, 1);
    expect(upMicro > 0.20 && dnMicro < -0.20,
           "TikTok body micro-drive responds strongly to both pull-up and pull-down with velocity coupling");

    DKTikTokLiquidOptics optUp = {0}, optDn = {0};
    DKTikTokDockGeometry gRest = DKTikTokDockShapeLiquid(324.0, 62.0, 262.4, 62.0, 12.0, 1.0, 83.0, 0.0, 0.0, 0.0, 0.0, 0, 0, NULL);
    DKTikTokDockGeometry gUp = DKTikTokDockShapeLiquid(324.0, 62.0, 262.4, 62.0, 12.0, 1.0, 83.0, 0.02, 0.0, upMicro, 0.0, 0, 0, &optUp);
    DKTikTokDockGeometry gDn = DKTikTokDockShapeLiquid(324.0, 62.0, 262.4, 62.0, 12.0, 1.0, 83.0, 0.0, 0.0, dnMicro, 0.0, 0, 0, &optDn);
    expect(gUp.capsuleCenterY < gRest.capsuleCenterY - 0.8 && optUp.scaleY > 1.005 && optUp.scaleX < 0.996,
           "pull-up physically lifts and vertically stretches the Dock capsule");
    expect(gDn.capsuleCenterY > gRest.capsuleCenterY + 0.6 && optDn.scaleY < 0.994 && optDn.scaleX > 1.004,
           "pull-down physically cushions and horizontally spreads the Dock capsule");

    // Meanwhile, HUD progress stays completely locked (0.0 at expanded anchor, 1.0 at compact anchor)
    // during micro-pulls (< 12% travel) and cancelled returns!
    expect(close_to(DKTikTokResolveCalmHUDProgress(0.18, 0.18, 0.20, 1, 1), 0.18)
           && close_to(DKTikTokResolveCalmHUDProgress(0.86, 0.84, 0.90, 1, 1), 0.86)
           && close_to(DKTikTokResolveCalmHUDProgress(0.84, 0.84, 1.0, 0, 1), 0.84),
           "re-grabbing an in-flight Dock preserves its displayed progress on contact and release");
    expect(close_to(DKTikTokResolveCalmHUDProgress(0.06, 0.0, 0.08, 1, 0), 0.0)
           && close_to(DKTikTokResolveCalmHUDProgress(0.18, 0.0, 0.20, 1, 0), 0.0),
           "HUD stays rock-steady at 0.0 during subtle pull-up / pull-down around expanded Dock");
    expect(close_to(DKTikTokResolveCalmHUDProgress(0.84, 1.0, 0.82, 1, 0), 1.0),
           "HUD stays rock-steady at 1.0 during subtle micro-tugs around compact Dock");
    expect(close_to(DKTikTokResolveCalmHUDProgress(0.20, 0.0, 0.0, 0, 0), 0.0),
           "HUD stays calm during cancelled pull-back return while Dock springs back");
    for (int anchor = 0; anchor <= 1; ++anchor) {
        double sign = anchor ? -1.0 : 1.0;
        double before = DKTikTokResolveCalmHUDProgress(anchor + sign * .2601, anchor, anchor, 0, 1);
        double after = DKTikTokResolveCalmHUDProgress(anchor + sign * .2599, anchor, anchor, 0, 1);
        expect(fabs(before - after) < .001, "cancelled drag returns without a HUD step at 26 percent");
    }
    expect(close_to(DKTikTokResolveCalmHUDProgress(1.0, 0.0, 1.0, 0, 0), 1.0)
           && close_to(DKTikTokResolveCalmHUDProgress(0.0, 1.0, 0.0, 0, 0), 0.0),
           "full committed collapse/expand still reaches exact 0.0 and 1.0 HUD endpoints");
}

static void check_invalid_and_absent_content(void) {
    DKProgressDockGeometry absent = DKProgressDockSolve(871.1, 4.0, 873.0, NAN, 5.0, 8.0);
    expect(absent.valid && !absent.hasUpper, "missing related content does not disable progress spacing");
    expect(close_to(absent.progressBottom, 873.0 - DKProgressDockGap - 5.0),
           "progress still respects its manual setting without related content");
    expect(absent.automaticRelatedLift == 0.0 && absent.relatedLift == 0.0 && absent.upperBottom == 0.0,
           "absent related content cannot create a synthetic target");

    expect_invalid(DKProgressDockSolve(NAN, 4.0, 873.0, 863.0, 0.0, 0.0), "unknown native frame is rejected");
    expect_invalid(DKProgressDockSolve(871.1, 0.0, 873.0, 863.0, 0.0, 0.0), "unready track height is rejected");
    expect_invalid(DKProgressDockSolve(871.1, -4.0, 873.0, 863.0, 0.0, 0.0), "negative track height is rejected");
    expect_invalid(DKProgressDockSolve(871.1, INFINITY, 873.0, 863.0, 0.0, 0.0), "infinite track height is rejected");
    expect_invalid(DKProgressDockSolve(871.1, 4.0, NAN, 863.0, 0.0, 0.0), "unknown Dock geometry is rejected");
    expect_invalid(DKProgressDockSolve(871.1, 4.0, INFINITY, 863.0, 0.0, 0.0), "infinite Dock geometry is rejected");
    expect_invalid(DKProgressDockSolve(871.1, 4.0, 873.0, INFINITY, 0.0, 0.0), "infinite content is not treated as absent");
    expect_invalid(DKProgressDockSolve(871.1, 4.0, 873.0, 863.0, NAN, 0.0), "nonfinite progress setting is rejected");
    expect_invalid(DKProgressDockSolve(871.1, 4.0, 873.0, 863.0, 0.0, INFINITY), "nonfinite related setting is rejected");
    expect_invalid(DKProgressDockSolve(DBL_MAX, 4.0, -DBL_MAX, 863.0, 0.0, 0.0), "overflowing lift is rejected");
}

static void check_tiktok_liquid_progress_spacing(void) {
    // Test default 100%/100% AND asymmetric enlarged camera (120%) across 1500+ continuous samples,
    // boundary overtravel, and liquid velocity tensions.
    const double camSizes[2] = { 62.0, 74.4 };
    const double tensions[3] = { -0.8, 0.0, 0.8 };
    for (int c = 0; c < 2; c++) {
        double cam = camSizes[c];
        for (int t = 0; t < 3; t++) {
            double tension = tensions[t];
            double prevBottom = 0.0;
            for (int sample = -100; sample <= 1100; sample++) {
                double progress = sample / 1000.0;
                DKTikTokDockGeometry shape = DKTikTokDockShape(254.0, 62.0, 206.7, cam, 12.0, 1.0, progress, tension);
                double capsuleTop = shape.capsuleCenterY - shape.capsuleHeight * 0.5;
                double cameraTop = shape.cameraY - shape.cameraDiameter * 0.5;
                double dockTop = 873.0 + fmin(capsuleTop, cameraTop);
                for (int height = 2; height <= 4; height += 2) {
                    DKProgressDockGeometry geometry = DKProgressDockSolve(871.1, height, dockTop, 863.0, 0.0, 0.0);
                    expect_balanced(geometry, dockTop, height);
                    // Repeated layout idempotency: no cumulative drift across repeated passes
                    DKProgressDockGeometry repeated = DKProgressDockSolve(
                        geometry.progressBottom + geometry.progressLift, height, dockTop,
                        geometry.upperBottom + geometry.relatedLift, 0.0, 0.0);
                    expect(close_to(repeated.progressLift, geometry.progressLift)
                           && close_to(repeated.relatedLift, geometry.relatedLift),
                           "TikTok liquid deformation repeated layout is idempotent");
                }
                DKProgressDockGeometry current = DKProgressDockSolve(871.1, 4.0, dockTop, 863.0, 0.0, 0.0);
                if (sample > -100) {
                    expect(fabs(current.progressBottom - prevBottom) < 0.25,
                           "TikTok liquid deformation produces smooth continuous progress tracking");
                }
                prevBottom = current.progressBottom;
            }
        }
    }
    // Verify exact beta4 expanded (873.0) and compact (881.6) endpoints at rest tension=0
    DKTikTokDockGeometry rest = DKTikTokDockShape(254.0, 62.0, 206.7, 62.0, 12.0, 1.0, 0.0, 0.0);
    DKTikTokDockGeometry comp = DKTikTokDockShape(254.0, 62.0, 206.7, 62.0, 12.0, 1.0, 1.0, 0.0);
    double restTop = 873.0 + fmin(rest.capsuleCenterY - rest.capsuleHeight * 0.5, rest.cameraY - rest.cameraDiameter * 0.5);
    double compTop = 873.0 + fmin(comp.capsuleCenterY - comp.capsuleHeight * 0.5, comp.cameraY - comp.cameraDiameter * 0.5);
    expect(close_to(restTop, 873.0), "TikTok liquid rest top preserves beta4 873.0pt baseline");
    expect(close_to(compTop, 881.6), "TikTok liquid compact top preserves beta4 881.6pt baseline");
}

static void check_siriai_liquid_progress_spacing(void) {
    // Verify SiriAI liquid morph (collapse, reverse expand, short-line fade, rebound) maintains
    // exact 12pt upper/lower spacing across multiple screen heights, safe areas, and camera sizes.
    const struct {
        double screenH;
        double barTop;
        double bottomLimit;
        double capW;
        double capH;
        double cam;
    } devices[] = {
        { 812.0, 732.0, 80.0, 254.0, 62.0, 62.0 },  // iPhone mini / 375x812
        { 852.0, 769.0, 83.0, 268.0, 62.0, 62.0 },  // iPhone 15 / 393x852
        { 956.0, 873.0, 83.0, 300.0, 62.0, 62.0 },  // iPhone Pro Max / 440x956
        { 956.0, 873.0, 83.0, 254.0, 62.0, 80.6 },  // Oversized 130% camera button
        { 956.0, 873.0, 83.0, 324.0, 62.0, 0.0 },   // No camera button
    };

    for (size_t d = 0; d < sizeof(devices) / sizeof(devices[0]); d++) {
        double barTop = devices[d].barTop;
        double nativeBottom = barTop - 1.9;
        double upperBase = barTop - 10.0;
        double groupTopOffset = (devices[d].cam > devices[d].capH) ? (devices[d].capH - devices[d].cam) : 0.0;
        double baseTop = barTop + groupTopOffset;
        double gap = devices[d].cam > 0.0 ? 12.0 : 0.0;

        for (int dir = 0; dir < 2; dir++) {
            double expandBlend = (double)dir;
            double prevBottom = 0.0;
            for (int sample = 0; sample <= 1000; sample++) {
                double progress = (dir == 0) ? (sample / 1000.0) : (1.0 - sample / 1000.0);
                DKSiriaiLiquidGeometry s = DKSiriaiLiquidShape(
                    devices[d].capW, devices[d].capH, devices[d].cam, gap,
                    devices[d].bottomLimit, progress, 1.0, expandBlend, 0.0);
                double capTop = s.centerY - s.height * 0.5;
                double dockLocalTop = (devices[d].cam > 0.0)
                    ? fmin(capTop, s.cameraY - devices[d].cam * s.cameraScale * 0.5)
                    : capTop;
                double dockTop = baseTop + dockLocalTop;
                for (int height = 2; height <= 4; height += 2) {
                    DKProgressDockGeometry g = DKProgressDockSolve(nativeBottom, height, dockTop, upperBase, 0.0, 0.0);
                    expect_balanced(g, dockTop, height);
                    DKProgressDockGeometry repeated = DKProgressDockSolve(
                        g.progressBottom + g.progressLift, height, dockTop,
                        g.upperBottom + g.relatedLift, 0.0, 0.0);
                    expect(close_to(repeated.progressLift, g.progressLift)
                           && close_to(repeated.relatedLift, g.relatedLift),
                           "SiriAI liquid progress layout is idempotent");
                }
                DKProgressDockGeometry cur = DKProgressDockSolve(nativeBottom, 4.0, dockTop, upperBase, 0.0, 0.0);
                if (sample > 0) {
                    expect(fabs(cur.progressBottom - prevBottom) < 0.35,
                           "SiriAI liquid collapse/expand keeps progress motion continuous without jumps");
                }
                prevBottom = cur.progressBottom;
            }
        }

        // Short-line fade-out (1.0 -> 1.34) must NEVER cause the progress bar to jump!
        DKSiriaiLiquidGeometry line0 = DKSiriaiLiquidShape(
            devices[d].capW, devices[d].capH, devices[d].cam, gap,
            devices[d].bottomLimit, 1.0, DKSiriaiWhiteProgress, 0.0, 0.0);
        double refDockTop = baseTop + line0.centerY - line0.height * 0.5;
        DKProgressDockGeometry refGeom = DKProgressDockSolve(nativeBottom, 4.0, refDockTop, upperBase, 0.0, 0.0);
        for (int f = 0; f <= 100; f++) {
            double matP = 1.0 + (DKSiriaiHiddenProgress - 1.0) * (f / 100.0);
            DKSiriaiLiquidGeometry s = DKSiriaiLiquidShape(
                devices[d].capW, devices[d].capH, devices[d].cam, gap,
                devices[d].bottomLimit, 1.0, matP, 0.0, 0.0);
            double dockTop = baseTop + s.centerY - s.height * 0.5;
            DKProgressDockGeometry g = DKProgressDockSolve(nativeBottom, 4.0, dockTop, upperBase, 0.0, 0.0);
            expect_balanced(g, dockTop, 4.0);
            expect(close_to(g.progressBottom, refGeom.progressBottom)
                   && close_to(g.upperBottom, refGeom.upperBottom),
                   "SiriAI short-line fade never shifts progress bar or upper content");
        }
    }
}

static void test_unflushed_956_stack_overhang_in_873_hud_root(void) {
    // Reproduces new_dbg3 cell 0-37: DKVideoGeometry pre-clamped HUD root to 873pt,
    // while Masonry stacks still carried 956pt-era coordinates (bottom stack 916..956,
    // nativeUpperBottom = 945.67pt). Without normalization/rejection, textLift spiked
    // to +82.07pt (ty = -82.1pt).
    const double rootH = 873.0;
    const double unflushedStackMaxY = 956.0;
    const double unflushedUpperBottom = 945.67;

    expect(DKProgressDockStackOverhangsRoot(unflushedStackMaxY, rootH) == 1,
           "956pt-era stack maxY inside 873pt HUD root is flagged as overhang");
    expect(DKProgressDockUpperBottomPlausible(unflushedUpperBottom, rootH) == 0,
           "945.67pt nativeUpperBottom inside 873pt HUD root is rejected as implausible");

    double normalizedUpper = DKProgressDockNormalizeUnlaidOutUpperBottom(
        unflushedUpperBottom, unflushedStackMaxY, rootH);
    expect(fabs(normalizedUpper - 862.67) < 1e-6,
           "unflushed 945.67pt upperBottom normalizes to exact 862.67pt aligned baseline");
    expect(DKProgressDockUpperBottomPlausible(normalizedUpper, rootH) == 1,
           "normalized 862.67pt upperBottom is plausible");

    // Once Masonry flushes to 873pt, stackMaxY = 873.0 and overhang clears.
    expect(DKProgressDockStackOverhangsRoot(873.0, rootH) == 0,
           "flushed 873pt stack maxY has zero overhang");
    expect(fabs(DKProgressDockNormalizeUnlaidOutUpperBottom(862.67, 873.0, rootH) - 862.67) < 1e-6,
           "flushed 862.67pt upperBottom stays unchanged");
    expect(DKProgressDockUpperBottomPlausible(NAN, rootH) == 1,
           "NaN upperBottom (no visible content) remains valid");
}

static void test_partial_page_drag(void) {
    // 440 x 956 viewport, 873 pt interaction view. Repeatedly expose the
    // next video's top while the current video's controls remain on screen.
    const double exposed[] = {1, 62, 105, 47, 3, 1, 120, 155, 45, 12, 0, 103};
    for (unsigned i = 0; i < sizeof(exposed) / sizeof(exposed[0]); ++i) {
        expect(DKProgressDockClippedBelow(exposed[i], 873, 490), "next rail is outside the viewport");
        expect(!DKProgressDockClippedBelow(956 + exposed[i], 873, 490), "current rail follows the Dock");
    }
    expect(!DKProgressDockClippedBelow(219, 873, 490), "prepare before the next rail enters");
    expect(!DKProgressDockClippedBelow(120, 873, 320), "a tall rail gets its own lead distance");
    expect(!DKProgressDockClippedBelow(4, 873, 0), "unlaid out rail is not deferred");
    expect(!DKProgressDockClippedBelow(4, 873, NAN), "unknown geometry is not deferred");
    expect(!DKProgressDockClippedBelow(12, 0, 490), "unknown viewport is not deferred");
}

int main(void) {
    test_partial_page_drag();
    double reserved = DKVideoHUDTrackReserve(2, 0, 0);
    const double track[] = {2, 2.5, 4, 3.25, 2};
    for (size_t i = 0; i < sizeof(track) / sizeof(track[0]); i++) {
        reserved = DKVideoHUDTrackReserve(track[i], reserved, 1);
        expect(close_to(reserved, 2), "pause/resume preserves playing HUD reserve");
        expect(873 - 2 * DKProgressDockGap - reserved <= 873 - DKProgressDockGap - track[i],
               "paused bar still clears the stationary caption");
    }
    expect(close_to(DKVideoHUDTrackReserve(4, reserved, 0), 4), "new item measures its own track");
    expect(close_to(DKAuthorBottomAboveReply(866, 812, 873), 807), "author card clears native private reply");
    expect(close_to(DKAuthorBottomAboveReply(794, 812, 873), 794), "higher related row still wins");
    expect(close_to(DKAuthorBottomAboveReply(866, NAN, 873), 866), "no stale space after reply is removed");
    // 8008: 17 segments, 23pt hit area, 3pt visible rail and 10pt lower padding.
    DKProgressDockGeometry photo = DKProgressDockSolve(823, 3, 873 - (10 - DKProgressDockGap), NAN, 0, 0);
    expect(photo.valid && close_to(photo.automaticProgressLift, -40), "release hidden related row");
    expect(close_to(photo.progressTop - DKProgressDockGap, 860 - DKProgressDockGap), "caption clears photo rail");
    expect(close_to(810 - photo.automaticProgressLift + 23, 873), "photo hit area ends above input");
    expect(close_to(DKProgressDockSolve(823, 3, 823 + DKProgressDockGap, NAN, 0, 0).automaticProgressLift, 0), "visible related row keeps space");
    expect(close_to(DKSearchAuthorBottom(873, 873), 873 - 2.0 * DKProgressDockGap - 3.0), "search input height is reserved only once");
    expect(close_to(DKSearchAuthorBottom(956, 873), 873 - 2.0 * DKProgressDockGap - 3.0), "search row bounds limit an oversized HUD");
    expect(close_to(DKSearchAuthorBottom(790, 873), 790 - 2.0 * DKProgressDockGap - 3.0), "smaller HUD keeps its own bottom");
    // 41.6 search detail, 402 x 874. Native HUD height 791, capsule at 795.
    double searchCeiling = 795 - 2 * DKDetailProgressGap - 2;
    double captionBottom = 655.67;
    double captionLift = DKSearchDetailLift(captionBottom, 0, searchCeiling);
    expect(close_to(captionBottom - captionLift, 777), "close search caption gap above progress");
    expect(close_to(DKSearchDetailLift(captionBottom - 12, 12, searchCeiling), captionLift),
           "manual caption lift remains independent");
    double relatedTop = 668.67 - DKSearchDetailLift(708.67, 0, searchCeiling);
    expect(close_to(relatedTop, 737) &&
           close_to(captionBottom - DKSearchDetailLift(captionBottom, 0, relatedTop - DKDetailProgressGap), 729),
           "visible compilation row stays between caption and progress");
    expect(close_to(DKSearchDetailLift(781, 0, searchCeiling), 4), "lift overlapping search captions");
    expect(DKProgressHoldPagingHUD(0, 18, 1, 0), "ignore extra opaque HUD shift during forward drag");
    expect(DKProgressHoldPagingHUD(0, -18, 1, 0), "ignore reverse paging shift");
    expect(DKProgressHoldPagingHUD(0, -40, 1, 0) && DKProgressHoldPagingHUD(0, 40, 1, 0),
           "a related-search row of host movement cannot displace the incoming controls");
    expect(!DKProgressHoldPagingHUD(0, -40, 1, 1), "keep comment movement at the same distance");
    expect(!DKProgressHoldPagingHUD(0, 18, 0, 0), "allow stationary host movement");
    expect(!DKProgressHoldPagingHUD(0, 18, 1, 1), "comment panel owns its offset");
    expect(!DKProgressHoldPagingHUD(20, 18, 1, 0), "allow horizontal navigation");
    expect(!DKProgressHoldPagingHUD(0, -80, 1, 0), "keep larger host transitions");
    expect(DKProgressHoldCaptionOnFade(0, 18, 0), "stationary speed fade");
    expect(DKProgressHoldCaptionOnFade(0, 6, 0.5), "stationary intermediate fade");
    expect(!DKProgressHoldCaptionOnFade(0, 0, 1), "release retains native restore");
    expect(!DKProgressHoldCaptionOnFade(15, 12, 0), "horizontal navigation keeps native translation");
    expect(!DKProgressHoldCaptionOnFade(0, -20, 0), "upward transitions remain native");
    test_unflushed_956_stack_overhang_in_873_hud_root();
    // The first two targets are the two TikTok endpoints. Include a late
    // 2.063pt native inset change, pixel rounding, and the SiriAI short line.
    const double tops[] = {873.0, 881.6, 873.0, 942.53, 881.6};
    double translation = 0.0;
    for (size_t i = 0; i < sizeof(tops)/sizeof(tops[0]); i++) {
        double target = tops[i] - DKProgressDockGap;
        double nativeBottom = round(target) + 2.063;
        for (int pass = 0; pass < 3; ++pass) {
            double drawn = nativeBottom + translation;
            translation = DKProgressDockTrackTranslation(target, drawn, translation);
            double actual = nativeBottom + translation;
            expect(close_to(tops[i] - actual, DKProgressDockGap), "observed slider bottom yields equal lower gap at either endpoint");
            expect(close_to((actual - 2) - (target - 2 - DKProgressDockGap), DKProgressDockGap), "observed upper edge stays aligned to content");
        }
    }
    // 6037 export and the user's second-index screenshot were taken at
    // different moments. Losing this exact rail reservation accounts for
    // the extra text travel relative to the photographed Dock.
    expect(DKProgressDockSameRailHeight(3, 3) && DKProgressDockSameRailHeight(3, 3 + 1.0/3.0),
           "6037 segment cell and its 420x3 collection have the same visual band");
    expect(!DKProgressDockSameRailHeight(23, 3) && !DKProgressDockSameRailHeight(3, 0),
           "23pt tap area and absent selected segment never supply a surrogate track height");
    const double rail6037[] = {873, 882.667, 876.542, 873};
    for (size_t i = 0; i < sizeof(rail6037)/sizeof(rail6037[0]); ++i) {
        DKProgressDockGeometry g = DKProgressDockSolve(863, 3, rail6037[i], 849.433, 0, 0);
        expect_balanced(g, rail6037[i], 3);
        expect(close_to(rail6037[i] - DKProgressDockGap - g.upperBottom, 3.0 + DKProgressDockGap),
               "switching visible album segments retains the actual text reserve");
    }
    // The 2524 video and 2620 photo are in distinct page coordinate systems.
    // Neither outgoing nor incoming HUD may cancel the native scroll delta
    // when both cells overlap the viewport and the Dock top is stationary.
    const double offsets[] = {1080.0, 1280.0, 1440.0, 1390.0, 1125.0};
    for (int cell = 1; cell <= 2; ++cell) {
        double prevScreenBottom = 0.0;
        for (size_t i = 0; i < sizeof(offsets) / sizeof(offsets[0]); ++i) {
            double normTop = DKProgressDockPageTop(942.533, 11, 6, 2, 3);
            DKProgressDockGeometry g = DKProgressDockSolve(863, cell == 1 ? 2 : 3, normTop, 847, 0, 0);
            double cellTravel = 956 * cell - offsets[i];
            double screenBottom = 11 + cellTravel + 6 - 2 - 3 + g.progressBottom;
            expect(close_to(screenBottom, 942.533 - DKProgressDockGap + cellTravel), "native travel adds to the common Dock pose");
            if (i) expect(close_to(screenBottom - prevScreenBottom, offsets[i - 1] - offsets[i]), "reverse swipe moves each track with its own cell");
            expect_balanced(g, normTop, cell == 1 ? 2 : 3);
            prevScreenBottom = screenBottom;
        }
    }
    // 0932: six native photo segments occupy y=860..863 inside a 23pt
    // hit container. The old adapter reported trackHeight=0 at every pose.
    const double photoDock[] = {873.010, 889.903, 917.089, 932.251, 942.533, 942.779, 917.089, 873.010};
    for (size_t i = 0; i < sizeof(photoDock)/sizeof(photoDock[0]); i++) {
        DKProgressDockGeometry g = DKProgressDockSolve(863, 3, photoDock[i], 930.533, 0, 0);
        expect_balanced(g, photoDock[i], 3);
        expect(close_to(863 - g.automaticProgressLift, photoDock[i] - DKProgressDockGap), "actual photo segment bottom follows dock");
        expect(close_to(g.upperBottom, photoDock[i] - (2.0 * DKProgressDockGap + 3.0)), "photo caption clears the real line, not its 23pt target");
        DKProgressDockGeometry manual = DKProgressDockSolve(863, 3, photoDock[i], 930.533, 4, 0);
        expect(close_to(manual.progressTop, g.progressTop - 4) && close_to(manual.upperBottom, g.upperBottom),
               "photo manual offset does not change caption anchor");
    }
    // Regression: offscreen/reused cell has containerBottomInRoot=956 before Masonry updates to pinned rootHeight=873.
    // Unnormalized 951.5pt bottom poisoned nativeTrackBottom by +83pt, placing slider at y=785.5pt above avatar (801pt).
    expect(!DKProgressDockContainerMatchesRoot(956.0, 873.0),
           "un-laid-out 956pt container inside pinned 873pt HUD is detected and not latched");
    expect(DKProgressDockContainerMatchesRoot(873.0, 873.0) && DKProgressDockContainerMatchesRoot(871.0, 873.0),
           "post-layout container matching pinned 873pt HUD is accepted");
    double normalizedBottom = DKProgressDockNormalizeUnlaidOutBottom(951.5, 956.0, 873.0);
    expect(close_to(normalizedBottom, 868.5),
           "un-laid-out 951.5pt track bottom normalizes to exact 868.5pt post-layout baseline");
    expect(!DKProgressDockNativeBottomPlausible(951.5, 873.0) && !DKProgressDockNativeBottomPlausible(785.5, 873.0),
           "poisoned +83pt or avatar-height nativeTrackBottom is rejected");
    expect(DKProgressDockNativeBottomPlausible(868.5, 873.0) && DKProgressDockNativeBottomPlausible(871.1, 873.0),
           "valid native HUD progress track bottoms are plausible");
    DKProgressDockGeometry healed = DKProgressDockSolve(normalizedBottom, 2.0, 878.5, 854.0, 0.0, 0.0);
    expect_balanced(healed, 878.5, 2.0);
    expect(close_to(healed.progressBottom, 873.5) && close_to(healed.upperBottom, 866.5) && healed.progressTop > 835.333,
           "normalized track sits tightly 5pt above 878.5pt INS Dock (871.5..873.5) with caption at 866.5pt");

    // Same name line after the action stack gains a music row, the footer
    // changes and the Dock reverses. Compare live and freshly measured lifts.
    const double dockMotion[] = {0, 2.7, 5.9, 3.1, 0};
    for (int music = 0; music <= 1; ++music) {
        for (int footer = 0; footer <= 1; ++footer) {
            double nameTop = 746.0 - 40 * footer;
            double shareBottom = 861.0 - 40 * footer - 64 * music;
            double clearance = DKProgressActionLift(0, nameTop, shareBottom, 0, 0);
            for (int i = 0; i < 5; ++i) {
                double lift = 6.25 - dockMotion[i];
                double right = DKProgressActionLift(lift, nameTop, shareBottom, 0, lift);
                expect(close_to(shareBottom - right, nameTop - lift), "share count ends on name line");
                expect(close_to(lift + clearance, right), "cached and measured action positions agree");
            }
        }
    }
    expect(close_to(DKProgressActionLift(4, 746, 852, 9, 4), 119), "keep user lift above the name");
    expect(close_to(DKProgressActionLift(4, 746, 870, -9, 4), 128), "manual lowering cannot cross the name");
    expect(close_to(DKProgressActionLift(4, NAN, 860, 0, 13), 13), "hidden author keeps existing clearance");
    check_recorded_endpoints();
    check_motion_samples();
    check_tiktok_liquid_progress_spacing();
    check_siriai_liquid_progress_spacing();
    check_manual_adjustments();
    check_invalid_and_absent_content();
    check_cold_start_overlap_and_calm_hud_physics();

    expect(DKProgressDockRelatedOverhangsRoot(831.67, 791.0) == 0,
           "native 40pt related search bar below pinned 791pt HUD root is accepted without -40.67pt under-lift");
    expect(DKProgressDockRelatedOverhangsRoot(914.0, 791.0) == 1,
           "un-laid-out 874+40pt related bar overhang (> rootH + 54pt) is still detected");
    expect(DKProgressDockUpperBottomPlausibleWithRelated(831.67, 791.0, 1) == 1
           && DKProgressDockUpperBottomPlausibleWithRelated(831.67, 791.0, 0) == 0,
           "upperBottom plausibility distinguishes pages with vs without bottom related search bar");
    double liftedForRelated = DKProgressDockEnforceBottomClearance(19.0, 831.67, 772.0);
    expect(close_to(liftedForRelated, 831.67 - 772.0),
           "bottom clearance lifts related search bar cleanly above floating glass Dock");

    double heldDrive = DKTikTokResolveBodyMicroDrive(0.42, 1.85, -720.0, 0.05, 1);
    double freeDrive = DKTikTokResolveBodyMicroDrive(0.42, 1.85, -720.0, 0.05, 0);
    expect(close_to(heldDrive, freeDrive),
           "TikTok body micro-drive is C0 continuous across finger release with zero step jump");

    // Detail page (AWEAwemeDetailTableViewController) balanced top & bottom progress spacing:
    // Glass pill top at 877pt (log2_2001) & native bar top at 873pt, playing (2pt) & paused (4pt).
    DKProgressDockGeometry detailGlassPlay = DKDetailProgressSolve(871.6, 2.0, 877.0, 858.0, 0.0, 0.0);
    expect(detailGlassPlay.valid && close_to(877.0 - detailGlassPlay.progressBottom, DKDetailProgressGap)
           && close_to(detailGlassPlay.progressTop, 867.0)
           && close_to(DKDetailAuthorBottom(877.0), 858.0)
           && close_to(detailGlassPlay.progressTop - DKDetailAuthorBottom(877.0), DKDetailProgressGap + 1.0),
           "detail glass pill gives balanced breathing room above and below playing progress track");
    DKProgressDockGeometry detailGlassPause = DKDetailProgressSolve(871.6, 4.0, 877.0, 858.0, 0.0, 0.0);
    expect(detailGlassPause.valid && close_to(877.0 - detailGlassPause.progressBottom, DKDetailProgressGap)
           && close_to(detailGlassPause.progressTop - DKDetailAuthorBottom(877.0), DKDetailProgressGap - 1.0),
           "detail glass pill preserves clean top and bottom clearance when paused track expands to 4pt");
    DKProgressDockGeometry detailNative = DKDetailProgressSolve(871.6, 2.0, 873.0, NAN, 0.0, 0.0);
    expect(detailNative.valid && close_to(873.0 - detailNative.progressBottom, DKDetailProgressGap)
           && close_to(detailNative.automaticProgressLift, 871.6 - (873.0 - DKDetailProgressGap))
           && close_to(DKDetailAuthorBottom(873.0), 873.0 - 2.0 * DKDetailProgressGap - 3.0),
           "detail native bottom bar lifts track off 1.4pt squeeze with symmetric author clearance");
    DKProgressDockGeometry detailManual = DKDetailProgressSolve(871.6, 2.0, 877.0, NAN, 6.0, 0.0);
    expect(detailManual.valid && close_to(detailManual.progressBottom, detailGlassPlay.progressBottom - 6.0),
           "detail progress spacing preserves independent manual progress offset");

    // Search/collection detail right-rail alignment when Listen-Douyin is hidden (Fig 1: 440x956,
    // compilation row top at 825pt -> captionCeiling = 817pt, Share bottom stranded at 674.5pt):
    double detailRightLift = DKDetailRightRailLift(674.5, 0.0, 817.0, NAN);
    expect(close_to(674.5 - detailRightLift, 817.0),
           "stranded right rail on detail/search video drops cleanly to caption ceiling above compilation row");
    expect(close_to(DKDetailRightRailLift(674.5 - 15.0, 15.0, 817.0, NAN), detailRightLift),
           "manual interaction lift remains independent on detail right rail");
    expect(close_to(674.5 - DKDetailRightRailLift(674.5, 0.0, 855.0, 802.0), 802.0),
           "detail right rail never drops below a visible bottom-left author avatar top");

    printf("PASS: %u progress/Dock spacing checks\n", checks);
    return EXIT_SUCCESS;
}
