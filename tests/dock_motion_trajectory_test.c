#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "../src/Features/TabBar/DKDockMotion.h"
#include "../src/Features/TabBar/DKSiriaiDockMotion.h"

typedef struct {
    const char *id;
    double origin, amplitude, duration;
    int compact, reverse, regrab;
} Gesture;
static const Gesture gestures[] = {{"A", .50, -52, 1.20, 0, 0, 0},       {"B", .50, 52, 1.20, 1, 0, 0},
                                   {"C", .50, -84, .15, 0, 0, 0},        {"D", .50, 84, .15, 1, 0, 0},
                                   {"E", .50, -66, .40, 0, 1, 0},        {"F", .50, 66, .40, 1, 1, 0},
                                   {"G", .50, -7, .50, 0, 0, 0},         {"H", .08, -7, .50, 0, 0, 0},
                                   {"I", .92, -7, .50, 0, 0, 0},         {"J", .50, -2, .50, 0, 0, 0},
                                   {"K", .50, 2, .50, 0, 0, 0},          {"L-left", .08, -61, .40, 0, 1, 1},
                                   {"L-center", .50, -61, .40, 0, 1, 1}, {"L-right", .92, -61, .40, 0, 1, 1}};
typedef struct {
    double maxSpeed, maxAccel, maxShell, maxShellSpeed, maxShellAccel, maxLag;
    double leftPeak, rightPeak, nearAtRelease, landingError, settle, releaseSpeed, releaseProgress;
    double reverseMs, maxOvershoot, maxTrackingError, maxWidthError, releaseTrackingError;
    int seenTracking, seenReversing, regrab, releasePhase;
} Result;

static unsigned assertions;
static const char *which;
static int currentRate, currentStyle;
#define CHECK(c)                                                                                             \
    do {                                                                                                     \
        ++assertions;                                                                                        \
        if (!(c)) {                                                                                          \
            fprintf(stderr, "FAIL %s:%d (%s, %dHz, %s) %s\n", __FILE__, __LINE__, which, currentRate,        \
                    currentStyle ? "SiriAI" : "TikTok", #c);                                                 \
            exit(1);                                                                                         \
        }                                                                                                    \
    } while (0)

static void check_frame(DKDockFrame f, DKDockFrame prev, int siri, double dt, Result *r) {
    CHECK(isfinite(f.progress) && f.progress >= -0.13 && f.progress <= 1.13);
    CHECK(fabs(f.velocity) <= (siri ? 38.0 : 42.0) + 1e-8);
    CHECK(fabs(f.acceleration) <= (siri ? 1750.0 : 2000.0) + 1e-7);
    CHECK(fabs(f.velocity - prev.velocity) <= (siri ? 1750.0 : 2000.0) * dt + .004);
    CHECK(isfinite(f.shellY) && f.shellY >= -7.5 && f.shellY <= 5.5);
    CHECK(fabs(f.shellVelocity) <= (siri ? 56.0 : 76.0) + 1e-8);
    CHECK(fabs(f.shellAcceleration) <= (siri ? 1500.0 : 2100.0) + 1e-7);
    CHECK(fabs(f.shellY - prev.shellY) <= (siri ? 56.0 : 76.0) * dt + .003);
    CHECK(fabs(f.iconLagY) <= 1.4 && fabs(f.pillLagY) <= 1.7);
    CHECK(fabs(f.strain) <= 1 && f.highlight >= 0 && f.highlight <= 1);
    CHECK(fabs(DKDockEdgeOffset(f, 0, 0)) <= 2.35 && fabs(DKDockEdgeOffset(f, 1, 1)) <= .75);
    CHECK(f.originX >= 0 && f.originX <= 1 && f.highlightX >= 0 && f.highlightX <= 1);
    r->maxSpeed = fmax(r->maxSpeed, fabs(f.velocity));
    r->maxAccel = fmax(r->maxAccel, fabs(f.acceleration));
    r->maxShell = fmax(r->maxShell, fabs(f.shellY));
    r->maxShellSpeed = fmax(r->maxShellSpeed, fabs(f.shellVelocity));
    r->maxShellAccel = fmax(r->maxShellAccel, fabs(f.shellAcceleration));
    r->maxLag = fmax(r->maxLag, fmax(fabs(f.iconLagY), fabs(f.pillLagY)));
    r->leftPeak = fmax(r->leftPeak, fabs(DKDockEdgeOffset(f, 0, 0)));
    r->rightPeak = fmax(r->rightPeak, fabs(DKDockEdgeOffset(f, 1, 0)));
    r->maxOvershoot = fmax(r->maxOvershoot, fmax(-f.progress, f.progress - 1.0));
}

// Same iPhone-sized capsule geometry called by the two UIKit render paths. Use
// identical strain and blend for the live and ideal pose, isolating input lag.
static double capsule_width(double p, DKDockFrame f, int siri) {
    if (siri) {
        double geometry = DKDockLimit(p, 0.0, 1.0);
        DKSiriaiLiquidGeometry shape =
            DKSiriaiLiquidShape(254, 62, 62, 12, 83, geometry, 1, f.directionBlend, f.strain);
        DKSiriaiLiquidApplyRebound(&shape, p - geometry, 328, 62, 83);
        return shape.width;
    }
    return DKTikTokDockShapeLiquid(254, 62, 205.74, 62, 12, 1, 83, p, 0, 0, f.directionBlend, 0, 0, NULL)
        .capsuleWidth;
}

static Result simulate(Gesture g, int rate, int siri, FILE *frames) {
    which = g.id;
    currentRate = rate;
    currentStyle = siri;
    double dt = 1.0 / rate;
    DKDockMotion motion;
    DKDockMotionReset(&motion, siri, g.compact);
    DKDockMotionBegin(&motion, g.compact, 0.0, g.origin);
    DKFeedPanState pan;
    DKFeedPanReset(&pan, g.compact, 0, g.compact);
    int inputs = (int)lround(g.duration * rate);
    double lastY = 0, speed = 0, tRelease = 0, end = g.compact;
    int grabbed = 0, finalRelease = 0;
    Result r = {0};
    r.reverseMs = -1.0;
    double previousWidth = capsule_width(g.compact, motion.frame, siri);
    for (int n = 1; n < inputs + rate * 3; n++) {
        double t = n * dt;
        DKDockFrame prev = motion.frame;
        if (n <= inputs) {
            double u = (double)n / inputs;
            // Reverse at 50%; no pause or synthetic zero-speed sample.
            double y = g.amplitude * (g.reverse ? (u <= .5 ? 2 * u : 1 - 3 * (u - .5)) : u);
            speed = (y - lastY) / dt;
            lastY = y;
            DKFeedPanDecision d = DKFeedPanStep(&pan, 0, y, speed, -y, motion.frame.progress, 0);
            double macro = d.action == DKFeedPanActionUpdate
                               ? DKFeedDockTrackingTarget(&pan, siri)
                               : motion.macroGoal;
            DKDockMotionInput(&motion, macro, y, speed, g.origin, 1 + t);
            if (motion.frame.phase == DKDockReversing) {
                r.seenReversing = 1;
            }
            if (motion.frame.phase == DKDockTracking) {
                r.seenTracking = 1;
            }
        } else if (n == inputs + 1) {
            DKFeedPanDecision d = DKFeedPanStep(&pan, 0, lastY, speed, -lastY, motion.frame.progress, 1);
            d = DKFeedDockEndDecision(&pan, d, motion.frame.progress, siri);
            end = d.targetCompact;
            r.releaseTrackingError = fabs(prev.progress - motion.macroGoal);
            DKDockMotionRelease(&motion, end, speed, d.action != DKFeedPanActionCommit);
            CHECK(motion.frame.progress == prev.progress && motion.frame.shellY == prev.shellY);
            CHECK(motion.frame.velocity == prev.velocity && motion.frame.shellVelocity == prev.shellVelocity);
            r.releaseSpeed = speed;
            r.releaseProgress = prev.progress;
            r.releasePhase = motion.frame.phase;
            r.nearAtRelease = fabs(DKDockEdgeOffset(prev, g.origin, 0));
            tRelease = t - dt;
            finalRelease = !g.regrab;
        } else if (g.regrab && !grabbed && t >= tRelease + 0.105) {
            // Catch a moving presentation sample, as UIKit may present an older
            // display transform. All child offsets must stay continuous at contact.
            double p = prev.progress - 0.001, shell = prev.shellY + 0.021;
            DKDockMotionBegin(&motion, p, shell, 1.0 - g.origin);
            CHECK(fabs(motion.frame.progress - p) < 1e-12 && fabs(motion.frame.shellY - shell) < 1e-12);
            CHECK(motion.frame.iconLagY == prev.iconLagY && motion.frame.pillLagY == prev.pillLagY);
            CHECK(motion.frame.leftStrain == prev.leftStrain && motion.frame.highlightX == prev.highlightX);
            CHECK(motion.frame.velocity == prev.velocity);
            grabbed = r.regrab = 1;
        } else if (grabbed && !finalRelease) {
            double y = -fmin(8.0, (t - tRelease - .105) * 55);
            DKDockMotionInput(&motion, motion.grabProgress + (-y * .006), y, -55, 1.0 - g.origin, 1 + t);
            if (t - tRelease > .26) {
                end = 1;
                DKDockMotionRelease(&motion, end, -55, 0);
                tRelease = t;
                finalRelease = 1;
            }
        }
        DKDockFrame f = DKDockMotionStep(&motion, dt);
        double header = DKDockTopBarTranslation(f.progress, f.shellY);
        CHECK(fabs(header) <= 2.3 && fabs(header - DKDockTopBarTranslation(prev.progress, prev.shellY)) < 1.5);
        if (f.settled && !motion.held) CHECK(fabs(header) < 1e-6);
        check_frame(f, prev, siri, dt, &r);
        double width = capsule_width(f.progress, f, siri);
        double targetWidth = capsule_width(motion.macroGoal, f, siri);
        if (n <= inputs) {
            r.maxTrackingError = fmax(r.maxTrackingError, fabs(f.progress - motion.macroGoal));
            r.maxWidthError = fmax(r.maxWidthError, fabs(targetWidth - width));
        }
        if (g.reverse && t > g.duration * .5 && n <= inputs && r.reverseMs < 0 &&
            (g.amplitude < 0 ? (width > previousWidth + .005 && f.velocity < -.015)
                             : (width < previousWidth - .005 && f.velocity > .015))) {
            r.reverseMs = (t - g.duration * .5) * 1000.0;
        }
        previousWidth = width;
        if (frames) {
            fprintf(frames,
                    "%s\t%s\t%d\t%.6f\t%d\t%.4f\t%.3f\t%.3f\t%.7f\t%.5f\t%.4f\t%.5f\t%.4f\t%.3f\t%.6f\t%."
                    "6f\t%.6f\t%.6f\t%.6f\t%.6f\t%.6f\t%.6f\t%.6f\t%.6f\t%.6f\t%d\t%.7f\t%.5f\t%.5f\n",
                    g.id, siri ? "SiriAI" : "TikTok", rate, t, f.phase, f.fingerY, f.fingerVelocity,
                    f.fingerAcceleration, f.progress, f.velocity, f.acceleration, f.shellY, f.shellVelocity,
                    f.shellAcceleration, f.strain, DKDockEdgeOffset(f, 0, 0), DKDockEdgeOffset(f, .5, 0),
                    DKDockEdgeOffset(f, 1, 0), DKDockEdgeOffset(f, 0, 1), DKDockEdgeOffset(f, 1, 1),
                    f.iconLagY, f.pillLagY, f.originX, f.highlightX, f.highlight, f.settled, motion.macroGoal,
                    width, targetWidth);
        }
        if (finalRelease && f.phase == DKDockRest) {
            r.settle = t - tRelease;
            r.landingError = fabs(f.progress - end) + fabs(f.shellY);
            CHECK(r.landingError < 1e-12);
            CHECK(f.iconLagY == 0 && f.pillLagY == 0 && f.highlight == 0 && f.velocity == 0);
            break;
        }
    }
    CHECK(r.settle > 0 && r.settle < 1.9 && r.seenTracking);
    if (fabs(r.releaseSpeed) < 150.0 && !g.reverse) {
        CHECK(r.maxTrackingError < 0.01 && r.releaseTrackingError < 0.001);
        CHECK(r.maxWidthError < 2.5);
    } else {
        // Keep following a fast input while pacing large visible changes over
        // several frames. These bounds use the actual rendered host width.
        CHECK(r.maxTrackingError < 0.16 && r.releaseTrackingError < 0.10);
        CHECK(r.maxWidthError < 28.0);
    }
    if (g.reverse) {
        CHECK(r.seenReversing && r.reverseMs > 0 && r.reverseMs <= fmax(34.0, dt * 2000.0));
    }
    if (g.regrab) {
        CHECK(r.regrab);
    }
    return r;
}

static void compare_cadence_and_hold(void) {
    which = "same samples & stationary hold";
    for (int siri = 0; siri <= 1; siri++) {
        DKDockMotion m[3];
        for (int i = 0; i < 3; i++) {
            DKDockMotionReset(&m[i], siri, 0);
            DKDockMotionBegin(&m[i], 0, 0, .12);
        }
        for (int n = 1; n <= 42; n++) {
            double y = n < 18 ? -n * .9 : -15.3 + (n - 17) * .82;
            for (int i = 0; i < 3; i++) {
                DKDockMotionInput(&m[i], fmin(1.0, fabs(y) / 95), y, n < 18 ? -27 : 24.6, .12, n / 30.0);
                for (int k = 0; k < (1 << i); k++) {
                    DKDockMotionStep(&m[i], 1.0 / (30 * (1 << i)));
                }
            }
            for (int i = 1; i < 3; i++) {
                CHECK(fabs(m[0].frame.shellY - m[i].frame.shellY) < .005);
                CHECK(fabs(m[0].frame.progress - m[i].frame.progress) < .001);
                CHECK(fabs(m[0].frame.leftStrain - m[i].frame.leftStrain) < .002);
            }
        }
        for (int i = 0; i < 3; i++) {
            for (int n = 0; n < 400; n++) {
                DKDockMotionStep(&m[i], 1.0 / 120);
            }
            CHECK(m[i].held && m[i].frame.settled);
            double shown = m[i].frame.progress;
            DKDockMotionInput(&m[i], .99, -40, -150, .12, 3);
            CHECK(!m[i].frame.settled);
            DKDockFrame hitched = DKDockMotionStep(&m[i], .110);
            CHECK(isfinite(hitched.progress) && hitched.progress > shown && hitched.progress < 1.1);
            CHECK(DKDockMotionStep(&m[i], NAN).progress == hitched.progress);
        }
    }
}

static void check_midstroke_release(void) {
    which = "midstroke flick and interrupted return";
    for (int siri = 0; siri <= 1; ++siri) {
        for (int compact = 0; compact <= 1; ++compact) {
            for (int reverse = 0; reverse <= 1; ++reverse) {
                DKDockMotion m;
                DKDockMotionReset(&m, siri, compact);
                DKDockMotionBegin(&m, compact, 0.0, 0.75);
                double sign = compact ? -1.0 : 1.0;
                double dt = 1.0 / 120.0;
                for (int n = 1; n <= 4; ++n) {
                    DKDockMotionInput(&m, compact + sign * n * 0.15, -sign * n * 5, -sign * 600.0, 0.75,
                                      1.0 + n * dt);
                    DKDockMotionStep(&m, dt);
                }
                double goal = reverse ? compact : 1 - compact;
                DKDockFrame held = m.frame;
                CHECK(fabs(held.velocity) > 2.5 && fabs(held.velocity) <= (siri ? 6.3 : 10.25));
                DKDockMotionRelease(&m, goal, -sign * 600, 0);
                CHECK(m.frame.velocity == held.velocity && m.frame.progress == held.progress);
                Result measurements = {0};
                for (int n = 0; n < 240 && !m.frame.settled; ++n) {
                    DKDockFrame previous = m.frame;
                    DKDockFrame f = DKDockMotionStep(&m, dt);
                    check_frame(f, previous, siri, dt, &measurements);
                }
                CHECK(m.frame.settled && m.frame.progress == goal);
                CHECK(measurements.maxOvershoot < 0.05);
            }
        }
    }
}

static void check_sparse_touch_delivery(void) {
    which = "coalesced touch and irregular display";
    for (int siri = 0; siri <= 1; ++siri) {
        for (int hz = 60; hz <= 120; hz *= 2) {
            for (int compact = 0; compact <= 1; ++compact) {
                DKDockMotion m;
                DKDockMotionReset(&m, siri, compact);
                DKDockMotionBegin(&m, compact, 0, .5);
                double sign = compact ? -1.0 : 1.0;
                double goal = 1.0 - compact;
                DKFeedPanState pan;
                DKFeedPanReset(&pan, compact, 0, compact);
                // One native pan callback already covers a full 42pt stroke.
                double y = -sign * 44;
                DKFeedPanDecision d = DKFeedPanStep(&pan, 0, y, -sign * 1100, -y, compact, 0);
                CHECK(d.action == DKFeedPanActionUpdate);
                double target = DKFeedDockTrackingTarget(&pan, siri);
                DKDockMotionInput(&m, target, y, -sign * 1100, .5, 1.0);
                double dt = 1.0 / hz;
                DKDockFrame first = DKDockMotionStep(&m, dt);
                CHECK(sign * (first.progress - compact) > .004);
                for (int n = 1; n < hz / 30; ++n) {
                    DKDockMotionStep(&m, dt);
                }
                double elapsed33 = sign * (m.frame.progress - compact);
                CHECK(elapsed33 > .05 && elapsed33 < .35);
                // A missed vsync must not drain the omitted stroke in one frame.
                double beforeHitch = m.frame.progress;
                DKDockMotionStep(&m, .052);
                CHECK(fabs(m.frame.progress - beforeHitch) < .39);
                for (int n = 0; n < hz / 4; ++n) {
                    DKDockMotionStep(&m, dt);
                }
                CHECK(fabs(m.frame.progress - target) < .003);
                DKDockMotionRelease(&m, goal, 0.0, 0);
                int ticks = 0, submitted = 0;
                DKDockFrame lastSubmitted = m.frame;
                while (!m.frame.settled && ticks < 2 * hz) {
                    DKDockFrame f = DKDockMotionStep(&m, dt);
                    if (DKDockVisibleFrameChanged(lastSubmitted, f) || f.settled) {
                        ++submitted;
                        lastSubmitted = f;
                    }
                    ++ticks;
                }
                CHECK(m.frame.settled && submitted > 0 && submitted <= ticks);
            }
        }
        for (int inputHz = 30; inputHz <= 60; inputHz *= 2) {
            DKDockMotion m;
            DKDockMotionReset(&m, siri, 0);
            DKDockMotionBegin(&m, 0, 0, .5);
            double previous = 0.0;
            for (int n = 1; n <= 18; ++n) {
                DKDockMotionInput(&m, n * .009, -n * .5, -inputHz * .5, .5, 2 + (double)n / inputHz);
                int displays = 120 / inputHz;
                for (int k = 0; k < displays; ++k) {
                    DKDockFrame f = DKDockMotionStep(&m, 1.0 / 120);
                    double step = f.progress - previous;
                    if (n > 3) {
                        CHECK(step > 0.85 * .009 / displays && step < 1.15 * .009 / displays);
                    }
                    CHECK(f.progress <= m.macroGoal + 1e-8);
                    previous = f.progress;
                }
            }
            DKDockMotionInput(&m, m.macroGoal - .011, -8, 120, .5, 3.0);
            CHECK(DKDockMotionStep(&m, 1.0 / 120).progress < previous);
        }
    }
    double last = 0;
    CHECK(fabs(DKDockFrameDelta(&last, 10, 10 + 1.0 / 120) - 1.0 / 120) < 1e-8);
    CHECK(fabs(DKDockFrameDelta(&last, 10.010, 10.005) - .010) < 1e-8);
    CHECK(fabs(DKDockFrameDelta(&last, 10.007, 10.015) - .008) < 1e-8);
    CHECK(last == 10.010);
    double presented = 0.0;
    double tick = 1.0 / 120.0;
    CHECK(fabs(DKDockPresentationDelta(&presented, 10, 10 + tick) - tick) < 1e-8);
    CHECK(fabs(DKDockPresentationDelta(&presented, 10 + tick, 10 + 3 * tick) - 2 * tick) < 1e-8);
    CHECK(DKDockPresentationDelta(&presented, 10 + 2 * tick, 10 + 3 * tick) == 0.0);
    CHECK(fabs(DKDockPresentationDelta(&presented, 10 + 3 * tick, 10 + 4 * tick) - tick) < 1e-8);
    CHECK(DKDockPresentationDelta(&presented, 10.2, 10.2 + tick) <= 1.0 / 30);
    for (int hz = 60; hz <= 120; hz *= 2) {
        double period = 1.0 / hz;
        for (int siri = 0; siri <= 1; ++siri) {
            for (int compact = 0; compact <= 1; ++compact) {
                DKDockMotion m;
                DKDockMotionReset(&m, siri, compact);
                DKDockMotionBegin(&m, compact, 0, .5);
                double sign = compact ? -1 : 1;
                DKDockMotionInput(&m, compact + sign * .7, -sign * 55, -sign * 1800, .5, 20);
                DKDockMotionStepTimed(&m, period, 20 + period);
                DKDockMotionRelease(&m, !compact, -sign * 1800, 0);
                last = 20;
                double dt = DKDockFrameDelta(&last, 20.110, 20.110 + period);
                CHECK(dt <= 1.0 / 30.0 + 1e-9 && last == 20.110);
                DKDockMotion reference = m;
                DKDockFrame f = DKDockMotionStepTimed(&m, dt, last + period);
                DKDockFrame bounded = DKDockMotionStepTimed(&reference, 1.0 / 30.0, last + period);
                CHECK(fabs(f.progress - bounded.progress) < 1e-8 && fabs(f.shellY - bounded.shellY) < 1e-8);
                CHECK(fabs(DKDockFrameDelta(&last, 20.110 + period, 20.110 + 2 * period) - period) < 1e-9);
                for (int n = 0; n < 2 * hz; ++n) DKDockMotionStep(&m, period);
                CHECK(m.frame.settled && fabs(m.frame.progress - !compact) < .0001);
            }
        }
    }
}

typedef struct { double width, top; } RecordedCapsule;

static RecordedCapsule recorded_capsule(DKDockFrame f, int siri) {
    RecordedCapsule out;
    double height;
    if (siri) {
        double p = DKDockLimit(f.progress, 0.0, 1.0);
        DKSiriaiLiquidGeometry s = DKSiriaiLiquidShape(324, 62, 0, 0, 83, p, 1, f.directionBlend, f.strain);
        DKSiriaiLiquidApplyRebound(&s, f.progress - p, 324, 0, 83);
        out.width = s.width;
        height = s.height;
        out.top = s.centerY - 0.5 * height;
    } else {
        DKTikTokDockGeometry s = DKTikTokDockShapeLiquid(324, 62, 263, 0, 0, 1, 83,
                                      f.progress, 0, 0, f.directionBlend, 0, 0, NULL);
        out.width = s.capsuleWidth;
        height = s.capsuleHeight;
        out.top = s.capsuleCenterY - 0.5 * height;
    }
    out.top += f.shellY * DKDockLimit((height - 4.0) / 16.0, 0, 1);
    return out;
}

static void check_irregular_samples_and_reversal(void) {
    which = "timed irregular touch delivery and continuous reversal";
    const int spacing[] = {2, 1, 3, 2, 2, 1, 3, 1, 2, 3};
    const double dt = 1.0 / 120.0;
    for (int siri = 0; siri <= 1; ++siri) {
        DKDockMotion m;
        DKDockMotionReset(&m, siri, .2);
        DKDockMotionBegin(&m, .2, 0, .5);
        int next = 0, packet = 0, count = 0;
        double previous = .2, squaredError = 0.0, target = .2;
        for (int n = 0; n < 100; ++n) {
            double t = n * dt;
            if (n == next) {
                target = .2 + .65 * t;
                DKDockMotionInput(&m, target, -48.0 * t, -48.0, .5, 10.0 + t);
                next += spacing[packet++ % 10];
            }
            DKDockFrame f = DKDockMotionStepTimed(&m, dt, 10.0 + t + dt);
            if (n >= 15) {
                double step = f.progress - previous;
                double error = step - .65 * dt;
                CHECK(step > .18 * .65 * dt && step < 1.25 * .65 * dt);
                CHECK(f.progress <= target && target - f.progress < .018);
                squaredError += error * error;
                ++count;
            }
            previous = f.progress;
        }
        CHECK(sqrt(squaredError / count) / (.65 * dt) < .10);
        for (int i = 0; i < 120; ++i) DKDockMotionStepTimed(&m, dt, 11.0 + i * dt);
        CHECK(fabs(m.frame.progress - target) < .0001);

        DKFeedPanState pan;
        DKFeedPanReset(&pan, 0, 0, 0);
        DKDockMotionReset(&m, siri, 0);
        DKDockMotionBegin(&m, 0, 0, .5);
        double lastY = 0.0, lastProgress = 0.0;
        for (int n = 1; n <= 80; ++n) {
            double y = n <= 64 ? -.8 * n : -51.2 + .8 * (n - 64);
            double velocity = (y - lastY) / dt;
            DKFeedPanDecision d = DKFeedPanStep(&pan, 0, y, velocity, -y, m.frame.progress, 0);
            target = d.action == DKFeedPanActionUpdate ? DKFeedDockTrackingTarget(&pan, siri) : m.macroGoal;
            DKDockMotionInput(&m, target, y, velocity, .5, 20.0 + n * dt);
            DKDockFrame f = DKDockMotionStepTimed(&m, dt, 20.0 + n * dt);
            if (n >= 69 && n <= 73) {
                double retreat = lastProgress - f.progress;
                CHECK(retreat > (siri ? .007 : .011) && retreat < (siri ? .013 : .019));
            }
            lastProgress = f.progress;
            lastY = y;
        }
    }
}

static void check_partial_packets_and_line_material(void) {
    which = "successive partial pan samples and line regrab";
    for (int siri = 0; siri <= 1; ++siri) {
        for (int compact = 0; compact <= 1; ++compact) {
            DKDockMotion motion;
            DKDockMotionReset(&motion, siri, compact);
            DKDockMotionBegin(&motion, compact, 0, .5);
            DKFeedPanState pan;
            DKFeedPanReset(&pan, compact, 0, compact);
            double sign = compact ? 1 : -1;
            const double samples[] = {14, 27, 41, 57, 74, 91, 116, 104, 89, 72, 50, 33, 17, 0};
            double previousY = 0.0;
            RecordedCapsule previous = recorded_capsule(motion.frame, siri);
            for (size_t n = 0; n < sizeof(samples) / sizeof(*samples); ++n) {
                double y = sign * samples[n], velocity = (y - previousY) * 30.0;
                DKFeedPanDecision d = DKFeedPanStep(&pan, 0, y, velocity, -y, motion.frame.progress, 0);
                CHECK(d.action == DKFeedPanActionUpdate);
                DKDockMotionInput(&motion, DKFeedDockTrackingTarget(&pan, siri), y, velocity,
                                  .5, 10 + (double)n / 30);
                for (int tick = 0; tick < 4; ++tick) DKDockMotionStep(&motion, 1.0 / 120);
                RecordedCapsule current = recorded_capsule(motion.frame, siri);
                CHECK(fabs(current.width - previous.width) < (siri ? 85.0 : 22.0));
                CHECK(fabs(current.top - previous.top) < (siri ? 22.0 : 5.0));
                previous = current;
                previousY = y;
            }
            // A slow 7pt nudge can deform the glass but must not release all
            // the way to the opposite end of the 70pt SiriAI vertical travel.
            DKFeedPanReset(&pan, compact, 0, compact);
            DKFeedPanStep(&pan, 0, sign * 7, sign * 25, -sign * 7, compact, 0);
            DKFeedPanDecision d = DKFeedPanStep(&pan, 0, sign * 7, sign * 25, -sign * 7, compact, 1);
            d = DKFeedDockEndDecision(&pan, d, compact, siri);
            CHECK(d.action == DKFeedPanActionCancel && d.targetCompact == compact);
        }
    }
    for (int i = 0; i <= 100; ++i) {
        double p = i * .01;
        for (int fade = 0; fade <= 1; ++fade) {
            double mat = fade ? DKSiriaiHiddenProgress : DKSiriaiWhiteProgress;
            DKSiriaiLiquidGeometry s = DKSiriaiLiquidShape(324, 62, 0, 0, 83, p, mat, 1, 0);
            if (s.height >= 9.0) {
                CHECK(s.whiteAmount <= 0.42 && s.glassAlpha == 1.0 && s.surfaceAlpha == 1.0);
            }
            if (p == 1.0) {
                CHECK(s.whiteAmount == 1.0 && s.surfaceAlpha == (fade ? 0.0 : 1.0));
            }
        }
    }
}

static void check_first_small_contact(void) {
    which = "first 3pt contact and return";
    for (int siri = 0; siri < 2; ++siri) for (int direction = -1; direction <= 1; direction += 2) {
        DKDockMotion motion;
        DKFeedPanState pan;
        DKDockMotionReset(&motion, siri, 0);
        DKDockMotionBegin(&motion, 0, 0, .5);
        DKFeedPanReset(&pan, 0, 0, 0);
        int firstPixel = 0, reversed = 0;
        for (int i = 1; i <= 32; ++i) {
            double y = direction * 0.1875 * (i <= 16 ? i : 32 - i);
            double v = direction * (i <= 16 ? 22.5 : -22.5);
            DKFeedPanDecision d = DKFeedPanStep(&pan, 0, y, v, 0, motion.frame.progress, 0);
            DKDockMotionInput(&motion, DKFeedDirectMacroTarget(&pan, d, siri), y, v, .5, 1 + i / 120.0);
            double old = motion.frame.shellY;
            DKDockFrame f = DKDockMotionStepTimed(&motion, 1.0/120, 1 + i/120.0);
            CHECK(fabs(f.shellY) <= 1.2 && fabs(f.progress) < .02);
            if (!firstPixel && direction * f.shellY >= 1.0 / 3) firstPixel = i;
            if (!reversed && i > 16 && direction * (f.shellY - old) < 0) reversed = i - 16;
        }
        CHECK(firstPixel > 0 && firstPixel <= 8);
        CHECK(reversed > 0 && reversed <= 4);
        DKDockMotionRelease(&motion, 0, 0, 1);
        for (int i = 0; i < 360 && !motion.frame.settled; ++i) DKDockMotionStep(&motion, 1.0/120);
        CHECK(motion.frame.settled && motion.frame.shellY == 0 && motion.frame.progress == 0);
    }
}

static void check_reverse_then_hold(void) {
    which = "reverse then hold stationary";
    const double dt = 1.0 / 120.0;
    for (int siri = 0; siri <= 1; ++siri) {
        currentStyle = siri;
        currentRate = 120;
        DKDockMotion m;
        DKFeedPanState pan;
        DKDockMotionReset(&m, siri, 0.0);
        DKDockMotionBegin(&m, 0.0, 0.0, 0.5);
        DKFeedPanReset(&pan, 0, 0, 0.0);
        double y = 0.0, lastY = 0.0;
        for (int n = 1; n <= 64; ++n) {
            y += (n <= 60) ? -0.8 : 0.8;
            double v = (y - lastY) / dt;
            lastY = y;
            DKFeedPanDecision d = DKFeedPanStep(&pan, 0, y, v, -y, m.frame.progress, 0);
            double macro = d.action == DKFeedPanActionUpdate ? DKFeedDockTrackingTarget(&pan, siri) : m.macroGoal;
            DKDockMotionInput(&m, macro, y, v, 0.5, 1.0 + n * dt);
            DKDockMotionStepTimed(&m, dt, 1.0 + n * dt);
        }
        DKDockFrame atStop = m.frame;
        double stopW = capsule_width(atStop.progress, atStop, siri);
        double stopTop = recorded_capsule(atStop, siri).top;
        double maxDriftW = 0.0, maxDriftTop = 0.0, maxBlendOnlyW = 0.0;
        double prevBlend = atStop.directionBlend;
        DKDockFrame f = atStop;
        for (int n = 1; n <= 24; ++n) {
            f = DKDockMotionStepTimed(&m, dt, 1.0 + (64 + n) * dt);
            double w = capsule_width(f.progress, f, siri);
            double top = recorded_capsule(f, siri).top;
            DKDockFrame frozen = atStop;
            frozen.directionBlend = f.directionBlend;
            double wBlend = capsule_width(atStop.progress, frozen, siri);
            maxDriftW = fmax(maxDriftW, fabs(w - stopW));
            maxDriftTop = fmax(maxDriftTop, fabs(top - stopTop));
            maxBlendOnlyW = fmax(maxBlendOnlyW, fabs(wBlend - stopW));
            // Direction blend must never hard-cut in one frame.
            CHECK(fabs(f.directionBlend - prevBlend) < 0.08);
            prevBlend = f.directionBlend;
        }
        // Body geometry must stabilize promptly when the finger stops after a small reversal.
        CHECK(maxDriftW < 0.35);
        CHECK(maxDriftTop < 0.25);
        CHECK(maxBlendOnlyW < 0.25);
        CHECK(f.directionBlend > 0.0 && f.directionBlend < 0.20);
        // Local optical activity decays naturally (never jumps upward while stationary).
        CHECK(f.highlight <= atStop.highlight + 1e-6);

        // Resuming a genuine downward drag after the hold must continuously advance
        // directionBlend toward 1.0 (preserving distinct expand vs collapse curves).
        double blendBeforeResume = f.directionBlend;
        for (int n = 1; n <= 40; ++n) {
            y += 1.0;
            double v = (y - lastY) / dt;
            lastY = y;
            DKFeedPanDecision d = DKFeedPanStep(&pan, 0, y, v, -y, m.frame.progress, 0);
            double macro = d.action == DKFeedPanActionUpdate ? DKFeedDockTrackingTarget(&pan, siri) : m.macroGoal;
            DKDockMotionInput(&m, macro, y, v, 0.5, 1.0 + (88 + n) * dt);
            f = DKDockMotionStepTimed(&m, dt, 1.0 + (88 + n) * dt);
            CHECK(fabs(f.directionBlend - prevBlend) < 0.12);
            prevBlend = f.directionBlend;
        }
        CHECK(f.directionBlend > blendBeforeResume + 0.55);

        // Release still settles smoothly with spring continuity.
        DKDockMotionRelease(&m, 0.0, 120.0, 0);
        for (int n = 1; n <= 240 && !m.frame.settled; ++n) {
            DKDockFrame prev = m.frame;
            DKDockFrame cur = DKDockMotionStepTimed(&m, dt, 1.0 + (128 + n) * dt);
            Result dummy = {0};
            check_frame(cur, prev, siri, dt, &dummy);
        }
        CHECK(m.frame.settled && fabs(m.frame.progress) < 1e-12);
    }
}

static void check_visible_settle_and_cadence_switch(void) {
    which = "visible settle, endpoint silence, and cadence switch";
    const double dt120 = 1.0 / 120.0;
    for (int siri = 0; siri <= 1; ++siri) {
        currentStyle = siri;
        currentRate = 120;
        // 1. Endpoint directionBlend must never trigger visible frame commits when p=0/1.
        DKDockFrame a = {0}, b = {0};
        a.progress = 0.0; a.directionBlend = 0.1; a.originX = 0.2; a.highlightX = 0.2;
        b.progress = 0.0; b.directionBlend = 0.9; b.originX = 0.8; b.highlightX = 0.8;
        CHECK(!DKDockVisibleFrameChanged(a, b));
        a.progress = 1.0; b.progress = 1.0;
        CHECK(!DKDockVisibleFrameChanged(a, b));
        // Inside the stroke, directionBlend change DOES matter visibly.
        a.progress = 0.5; b.progress = 0.5;
        CHECK(DKDockVisibleFrameChanged(a, b));

        // 2. Micro 7pt cancel: layout deferral releases substantially earlier than full physics settle.
        DKDockMotion m;
        DKFeedPanState pan;
        DKDockMotionReset(&m, siri, 0.0);
        DKDockMotionBegin(&m, 0.0, 0.0, 0.5);
        DKFeedPanReset(&pan, 0, 0, 0.0);
        double lastY = 0.0;
        for (int n = 1; n <= 60; ++n) {
            double y = -7.0 * (double)n / 60.0;
            double v = (y - lastY) / dt120;
            lastY = y;
            DKFeedPanDecision d = DKFeedPanStep(&pan, 0, y, v, -y, m.frame.progress, 0);
            double macro = d.action == DKFeedPanActionUpdate ? DKFeedDockTrackingTarget(&pan, siri) : m.macroGoal;
            DKDockMotionInput(&m, macro, y, v, 0.5, 1.0 + n * dt120);
            DKDockMotionStepTimed(&m, dt120, 1.0 + n * dt120);
        }
        CHECK(DKDockMotionDefersLayout(&m));
        DKDockMotionRelease(&m, 0.0, -14.0, 1);
        int deferEndFrame = -1, fullSettleFrame = -1;
        for (int n = 1; n <= 240; ++n) {
            DKDockFrame f = DKDockMotionStepTimed(&m, dt120, 1.0 + (60 + n) * dt120);
            if (deferEndFrame < 0 && !DKDockMotionDefersLayout(&m)) deferEndFrame = n;
            if (f.settled) { fullSettleFrame = n; break; }
        }
        CHECK(deferEndFrame > 0 && fullSettleFrame > deferEndFrame);
        CHECK(deferEndFrame * dt120 < 0.30);

        // 3. Fast 84pt / 150ms drag: actual rendered capsule width stays tight to finger target.
        DKDockMotionReset(&m, siri, 0.0);
        DKDockMotionBegin(&m, 0.0, 0.0, 0.5);
        DKFeedPanReset(&pan, 0, 0, 0.0);
        lastY = 0.0;
        double maxFastW = 0.0;
        for (int n = 1; n <= 18; ++n) {
            double y = -84.0 * (double)n / 18.0;
            double v = (y - lastY) / dt120;
            lastY = y;
            DKFeedPanDecision d = DKFeedPanStep(&pan, 0, y, v, -y, m.frame.progress, 0);
            double macro = d.action == DKFeedPanActionUpdate ? DKFeedDockTrackingTarget(&pan, siri) : m.macroGoal;
            DKDockMotionInput(&m, macro, y, v, 0.5, 2.0 + n * dt120);
            DKDockFrame f = DKDockMotionStepTimed(&m, dt120, 2.0 + n * dt120);
            double liveW = capsule_width(f.progress, f, siri);
            double idealW = capsule_width(m.macroGoal, f, siri);
            maxFastW = fmax(maxFastW, fabs(idealW - liveW));
        }
        CHECK(maxFastW < (siri ? 2.0 : 1.0));

        // 4. Mid-gesture cadence switches (120 -> 80 -> 60 -> 120 Hz) stay smooth and bounded.
        DKDockMotionReset(&m, siri, 0.0);
        DKDockMotionBegin(&m, 0.0, 0.0, 0.5);
        DKFeedPanReset(&pan, 0, 0, 0.0);
        const int rates[] = {120, 120, 80, 80, 60, 60, 120, 120, 80, 60, 120, 120};
        double t = 5.0, lastStamp = 0.0;
        lastY = 0.0;
        for (int step = 0; step < 24; ++step) {
            int hz = rates[step % 12];
            double period = 1.0 / hz;
            double dt = DKDockFrameDelta(&lastStamp, t, t + period);
            t += period;
            double y = -3.2 * (step + 1);
            double v = (y - lastY) / period;
            lastY = y;
            DKFeedPanDecision d = DKFeedPanStep(&pan, 0, y, v, -y, m.frame.progress, 0);
            double macro = d.action == DKFeedPanActionUpdate ? DKFeedDockTrackingTarget(&pan, siri) : m.macroGoal;
            DKDockMotionInput(&m, macro, y, v, 0.5, t);
            DKDockFrame prev = m.frame;
            DKDockFrame cur = DKDockMotionStepTimed(&m, dt, t + period);
            Result dummy = {0};
            check_frame(cur, prev, siri, dt, &dummy);
        }
    }
}

static void check_without_physics(void) {
    for (int style = DKDockPhysicsStyleTikTok; style <= DKDockPhysicsStyleInstagram; style++) {
        double results[2];
        for (int rate = 60; rate <= 120; rate *= 2) {
            DKDockMotion m;
            DKDockMotionResetWithStyle(&m, (DKDockPhysicsStyle)style, 0);
            CHECK(DKDockMotionSetPhysicsEnabled(&m, 0));
            DKDockMotionBegin2D(&m, 0.0, -4.0, 5.0, 0.1, 0.9);
            DKDockMotionInput2D(&m, 1.16, -80, -90, -1200, -1400, 0.1, 0.9, 1.0);
            DKDockFrame f = DKDockMotionStep(&m, 1.0 / rate);
            CHECK(f.progress == 1.0 && f.shellX == 0.0 && f.shellY == 0.0);
            DKDockMotionInput(&m, 0.42, -30, -100, 0.5, 1.1);
            f = DKDockMotionStep(&m, 1.0 / rate);
            CHECK(f.progress == 0.42);
            DKDockMotionRelease2D(&m, 1.0, 1500, -1700, 0);
            for (int step = 0; step < rate; step++) {
                double previous = f.progress;
                f = DKDockMotionStep(&m, 1.0 / rate);
                CHECK(f.progress >= previous && f.progress <= 1.0);
                CHECK(f.strain == 0.0 && f.highlight == 0.0 && f.iconLagX == 0.0 && f.pillLagY == 0.0);
            }
            CHECK(f.settled && f.progress == 1.0);

            DKDockMotionBegin(&m, f.progress, 5.0, 0.6);
            DKDockMotionInput(&m, 0.68, 35, 450, 0.6, 2.0);
            f = DKDockMotionStep(&m, 1.0 / rate);
            DKDockMotionRelease(&m, 0.0, 1100, 0);
            for (int step = 0; step < rate / 10; step++) {
                double previous = f.progress;
                f = DKDockMotionStep(&m, 1.0 / rate);
                CHECK(f.progress <= previous && f.progress >= 0.0);
            }
            results[rate / 60 - 1] = f.progress;
            f = DKDockMotionStep(&m, 0.25);
            f = DKDockMotionStep(&m, 0.25);
            CHECK(f.settled && f.progress == 0.0 && DKDockMotionSetPhysicsEnabled(&m, 1));
        }
        CHECK(fabs(results[0] - results[1]) < 1e-12);
    }
}

static void check_refresh_handoff(void) {
    for (int siri = 0; siri <= 1; ++siri) {
        DKDockMotion m;
        DKDockMotionReset(&m, siri, 0.0);
        DKDockMotionBegin(&m, 0, 0, 0.5);
        for (int n = 1; n <= 8; n++)
            DKDockMotionInput(&m, n * 0.05, -n * 2.0, -160, 0.5, n / 80.0);
        DKDockMotion other = m;
        DKDockTrackProgress(&m, m.inputPeriod / 1.4499, m.sampleTime);
        DKDockTrackProgress(&other, other.inputPeriod / 1.4501, other.sampleTime);
        CHECK(fabs(m.lastSampledTarget - other.lastSampledTarget) < 0.0001);

        DKDockMotionReset(&m, siri, 0.0);
        DKDockMotionBegin(&m, 0, 0, 0.5);
        DKDockMotionInput2D(&m, 0.75, 10, -36, 160, -500, 0.6, 0.7, 1);
        DKDockMotionStep(&m, 1.0 / 60);
        DKDockFrame before = m.frame;
        CHECK(DKDockMotionSetPhysicsEnabled(&m, 0) && DKDockVisibleFrameChanged(before, m.frame));
        CHECK(m.frame.directionBlend == before.directionBlend);
        CHECK(m.frame.shellX == 0 && m.frame.shellY == 0 && m.frame.tiltAngle == 0);
        DKDockMotionStep(&m, 1.0 / 120);
        double direction = m.frame.directionBlend;
        DKDockMotionBegin2D(&m, 0.75, 5, 4, 0.4, 0.6);
        CHECK(m.frame.directionBlend == direction && m.frame.physicsDisabled);
        DKDockMotionRelease2D(&m, 0, -2300, -1800, 1);
        for (int n = 0; n < 90; ++n) {
            double p = m.frame.progress;
            DKDockFrame frame = DKDockMotionStep(&m, 1.0 / 120);
            CHECK(frame.progress <= p && frame.progress >= 0);
            CHECK(frame.shellX == 0 && frame.shellY == 0 && frame.pillLagX == 0 && frame.pillLagY == 0);
        }
    }
}

int main(int argc, char **argv) {
    check_refresh_handoff();
    check_without_physics();
    FILE *frames = argc > 1 ? fopen(argv[1], "w") : NULL;
    FILE *summary = argc > 2 ? fopen(argv[2], "w") : NULL;
    if ((argc > 1 && !frames) || (argc > 2 && !summary)) {
        return 2;
    }
    if (frames) {
        fputs("case\tstyle\tHz\tt_s\tphase\tfinger_y_pt\tfinger_v_pt_s\tfinger_a_pt_s2\tprogress\tprogress_v_"
              "s\tprogress_a_s2\tshell_y_pt\tshell_v_pt_s\tshell_a_pt_s2\tstrain\ttop_left_pt\ttop_center_"
              "pt\ttop_right_pt\tbottom_left_pt\tbottom_right_pt\ticon_lag_pt\tpill_lag_pt\torigin_"
              "x\thighlight_x\thighlight\tsettled\tmacro_target\trender_width_pt\ttarget_width_pt\n",
              frames);
    }
    if (summary) {
        fputs("case\tstyle\tHz\tpeak_progress_v\tpeak_progress_a\tpeak_shell_y\tpeak_shell_v\tpeak_shell_"
              "a\tpeak_child_lag_pt\tpeak_left_top_pt\tpeak_right_top_pt\tnear_at_release_pt\trelease_speed_"
              "pt_s\trelease_progress\trelease_phase\treverse_latency_ms\tpeak_endpoint_overshoot\tland_"
              "error\tsettle_s\tmax_tracking_error\tmax_width_error_pt\trelease_tracking_error\n",
              summary);
    }
    for (int siri = 0; siri <= 1; siri++) {
        for (int rate = 30; rate <= 120; rate *= 2) {
            Result r[sizeof(gestures) / sizeof(*gestures)];
            for (size_t j = 0; j < sizeof(r) / sizeof(*r); j++) {
                r[j] = simulate(gestures[j], rate, siri, frames);
                Result x = r[j];
                if (summary) {
                    fprintf(summary,
                            "%s\t%s\t%d\t%.5f\t%.4f\t%.5f\t%.4f\t%.4f\t%.5f\t%.5f\t%.5f\t%.5f\t%.3f\t%.6f\t%"
                            "d\t%.3f\t%.6f\t%.3g\t%.5f\t%.7f\t%.5f\t%.7f\n",
                            gestures[j].id, siri ? "SiriAI" : "TikTok", rate, x.maxSpeed, x.maxAccel,
                            x.maxShell, x.maxShellSpeed, x.maxShellAccel, x.maxLag, x.leftPeak, x.rightPeak,
                            x.nearAtRelease, x.releaseSpeed, x.releaseProgress, x.releasePhase, x.reverseMs,
                            x.maxOvershoot, x.landingError, x.settle, x.maxTrackingError, x.maxWidthError,
                            x.releaseTrackingError);
                }
            }
            CHECK(fabs(r[6].leftPeak - r[6].rightPeak) < 1e-10);
            CHECK(r[7].leftPeak > 2.0 * r[7].rightPeak && r[8].rightPeak > 2.0 * r[8].leftPeak);
            CHECK(fabs(r[7].leftPeak - r[8].rightPeak) < 1e-8);
            CHECK(r[9].maxShell > .08 && r[10].maxShell > .08 && r[9].maxLag > 0);
            CHECK(r[2].maxSpeed > r[0].maxSpeed && r[3].maxSpeed > r[1].maxSpeed);
        }
    }
    compare_cadence_and_hold();
    check_midstroke_release();
    check_sparse_touch_delivery();
    check_partial_packets_and_line_material();
    check_irregular_samples_and_reversal();
    check_first_small_contact();
    check_reverse_then_hold();
    check_visible_settle_and_cadence_switch();
    // Gentle micro up/down pull oscillation (60Hz & 120Hz, TikTok & SiriAI):
    // must have zero sampleCount 1->2 backward sawtooth jump, zero reversal acceleration spike,
    // bounded per-frame shellY delta, and clean elastic settle on release.
    which = "gentle micro up/down oscillation smoothness";
    for (int siri = 0; siri <= 1; siri++) {
        for (int hz = 60; hz <= 120; hz *= 2) {
            DKDockMotion g;
            DKDockMotionReset(&g, siri, 0.0);
            DKDockMotionBegin(&g, 0.0, 0.0, 0.5);
            double dt = 1.0 / (double)hz;
            double prevShellY = 0.0;
            double maxStepShellY = 0.0;
            double maxSteadyAccel = 0.0;
            int totalFrames = hz * 2;
            for (int k = 1; k <= totalFrames; k++) {
                double t = (double)k * dt;
                double y = -9.5 * sin(2.0 * 3.14159265358979323846 * 1.35 * t);
                double vy = -9.5 * 2.0 * 3.14159265358979323846 * 1.35
                            * cos(2.0 * 3.14159265358979323846 * 1.35 * t);
                double macro = fmax(0.0, fmin(0.18, -y / 95.0));
                DKDockMotionInput(&g, macro, y, vy, 0.5, 10.0 + t);
                DKDockFrame f = DKDockMotionStepTimed(&g, dt, 10.0 + t);
                double dShell = fabs(f.shellY - prevShellY);
                if (dShell > maxStepShellY) maxStepShellY = dShell;
                if (k >= 6 && fabs(f.shellAcceleration) > maxSteadyAccel) {
                    maxSteadyAccel = fabs(f.shellAcceleration);
                }
                CHECK(isfinite(f.shellY) && isfinite(f.strain) && isfinite(f.progress));
                // First 4 frames of upward pull must move monotonically upward (no frame-2 backward hitch)
                if (k <= 4 && hz == 120) {
                    CHECK(f.shellY <= prevShellY + 1e-6);
                }
                prevShellY = f.shellY;
            }
            CHECK(maxStepShellY < (hz == 120 ? 0.30 : 0.58));
            CHECK(maxSteadyAccel < (hz == 120 ? 520.0 : 750.0));
            DKDockMotionRelease(&g, 0.0, 0.0, 1);
            for (int r = 1; r <= hz * 2 && !g.frame.settled; r++) {
                DKDockMotionStepTimed(&g, dt, 12.0 + (double)r * dt);
            }
            CHECK(g.frame.settled && fabs(g.frame.progress) < 1e-6 && fabs(g.frame.shellY) < 1e-6);
        }
    }
    if (frames) {
        fclose(frames);
    }
    if (summary) {
        fclose(summary);
    }
    DKDockMotion m;
    DKDockMotionReset(&m, 0, 0);
    DKDockMotionBegin(&m, 0, 0, .35);
    double sum = 0;
    clock_t begin = clock();
    for (int i = 1; i <= 120000; i++) {
        double y = 18 * sin(i * .036);
        DKDockMotionInput(&m, .2 - .008 * y, y, 78 * cos(i * .036), .35, i / 120.0);
        sum += DKDockMotionStep(&m, 1.0 / 120).shellY;
    }
    double us = (double)(clock() - begin) * 1e6 / CLOCKS_PER_SEC / 120000;
    printf("PASS %u checks | 84 A-L traces | 30/60/120 Hz | 120000 continuous input+step mean %.3f us on "
           "this host (checksum %.4f)\n",
           assertions, us, sum);
    return 0;
}
