//
//  dock_dual_axis_physics_test.c
//  DYKiller / Dye
//
//  全域双轴 Dock 物理引擎与三套风格（INS / TikTok / SiriAI）量化验收测试：
//   1. 非线性橡皮筋 C1 连续性与安全边界天花板
//   2. 左右微拉立即响应、玻璃拉伸与图标/胶囊滞后
//   3. 快速横推 vs 慢速微拉速度差异与惯性回弹
//   4. 左/右/中/四角受力反馈与严格左右镜像对称
//   5. 斜向双轴分量完整保留
//   6. 动画中断无瞬移接管（DKDockReadPresentation2D）与连续左右反向拖动
//   7. INS / TikTok / SiriAI 三套风格真实差异化验证
//   8. 60Hz / 120Hz / 变帧率轨迹一致性与微秒级主线程耗时基准
//

#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <time.h>

#include "../src/Features/TabBar/DKDockMaterialGeometry.h"
#include "../src/Features/TabBar/DKDockMotion.h"

static int gChecks = 0;
#define CHECK(cond) do { assert(cond); gChecks++; } while (0)

static void test_rubber_band_continuity_and_bounds(void) {
    DKDockPhysicsStyle styles[3] = {
        DKDockPhysicsStyleInstagram, DKDockPhysicsStyleTikTok, DKDockPhysicsStyleSiriai
    };
    for (int s = 0; s < 3; ++s) {
        DKDockStyleParams sp = DKDockParamsForStyle(styles[s]);
        // 正常区内严格 1:1 跟手
        for (double x = -sp.linearZoneX; x <= sp.linearZoneX; x += 0.25) {
            double y = DKDockRubberBand(x, sp.linearZoneX, sp.maxShellX);
            CHECK(fabs(y - x) < 1e-9);
        }
        // 全域单调递增、奇对称、且绝不超过 maxShellX
        double prev = -1e9;
        for (double x = -500.0; x <= 500.0; x += 1.0) {
            double y = DKDockRubberBand(x, sp.linearZoneX, sp.maxShellX);
            double ym = DKDockRubberBand(-x, sp.linearZoneX, sp.maxShellX);
            CHECK(isfinite(y));
            CHECK(fabs(y + ym) < 1e-9);
            CHECK(fabs(y) <= sp.maxShellX + 1e-9);
            CHECK(y >= prev - 1e-9);
            prev = y;
        }
        // 极端输入不无限延伸
        double extreme = DKDockRubberBand(10000.0, sp.linearZoneX, sp.maxShellX);
        CHECK(extreme <= sp.maxShellX && extreme > sp.maxShellX * 0.99);
        // 跨 linearZone 处 C1 连续（左右导数一致为 1.0）
        double eps = 1e-4;
        double dLeft = (DKDockRubberBand(sp.linearZoneX, sp.linearZoneX, sp.maxShellX)
                      - DKDockRubberBand(sp.linearZoneX - eps, sp.linearZoneX, sp.maxShellX)) / eps;
        double dRight = (DKDockRubberBand(sp.linearZoneX + eps, sp.linearZoneX, sp.maxShellX)
                       - DKDockRubberBand(sp.linearZoneX, sp.linearZoneX, sp.maxShellX)) / eps;
        CHECK(fabs(dLeft - 1.0) < 1e-3);
        CHECK(fabs(dRight - 1.0) < 1e-2);
    }
}

static void test_micro_pull_and_fast_flick_distinction(void) {
    // 1. 慢速微拉：首帧立即响应、玻璃产生轻拉伸、图标产生滞后、松手自然回零
    DKDockMotion slow;
    DKDockMotionResetWithStyle(&slow, DKDockPhysicsStyleTikTok, 0.0);
    DKDockMotionBegin2D(&slow, 0.0, 0.0, 0.0, 0.25, 0.5);
    double t = 1.0;
    for (int i = 1; i <= 12; ++i) {
        t += 1.0 / 120.0;
        double dx = 0.5 * i; // 温和微拉至 +6pt
        DKDockMotionInput2D(&slow, 0.0, dx, 0.0, 60.0, 0.0, 0.25 + dx / 360.0, 0.5, t);
        DKDockMotionStepTimed(&slow, 1.0 / 120.0, t);
    }
    CHECK(slow.frame.shellX > 1.2);
    CHECK(slow.frame.stretchX > 1.001);
    CHECK(fabs(slow.frame.iconLagX) > 0.05);
    CHECK(slow.frame.highlight > 0.05);
    double slowReleaseX = slow.frame.shellX;
    DKDockMotionRelease2D(&slow, 0.0, 0.0, 0.0, 0);
    double slowPeakAfter = slowReleaseX;
    for (int i = 0; i < 180 && !slow.frame.settled; ++i) {
        t += 1.0 / 120.0;
        DKDockFrame f = DKDockMotionStepTimed(&slow, 1.0 / 120.0, t);
        if (f.shellX > slowPeakAfter) slowPeakAfter = f.shellX;
    }
    CHECK(slow.frame.settled == 1);
    CHECK(fabs(slow.frame.shellX) < 1e-6);

    // 2. 快速横推（同样位移 +6pt 但释放速度 1350pt/s）：显著保留惯性并柔和在边界内减速回弹
    DKDockMotion fast;
    DKDockMotionResetWithStyle(&fast, DKDockPhysicsStyleTikTok, 0.0);
    DKDockMotionBegin2D(&fast, 0.0, 0.0, 0.0, 0.25, 0.5);
    t = 1.0;
    for (int i = 1; i <= 6; ++i) {
        t += 1.0 / 120.0;
        double dx = 1.0 * i;
        DKDockMotionInput2D(&fast, 0.0, dx, 0.0, 1350.0, 0.0, 0.25 + dx / 360.0, 0.5, t);
        DKDockMotionStepTimed(&fast, 1.0 / 120.0, t);
    }
    double fastReleaseX = fast.frame.shellX;
    DKDockMotionRelease2D(&fast, 0.0, 1350.0, 0.0, 0);
    DKDockStyleParams sp = DKDockParamsForStyle(DKDockPhysicsStyleTikTok);
    double fastPeakAfter = fastReleaseX;
    for (int i = 0; i < 240 && !fast.frame.settled; ++i) {
        t += 1.0 / 120.0;
        DKDockFrame f = DKDockMotionStepTimed(&fast, 1.0 / 120.0, t);
        CHECK(fabs(f.shellX) <= sp.maxShellX + 1e-6); // 始终在安全布局区
        if (f.shellX > fastPeakAfter) fastPeakAfter = f.shellX;
    }
    CHECK(fast.frame.settled == 1);
    CHECK(fabs(fast.frame.shellX) < 1e-6);
    // 快速推动后冲幅度显著高于慢速微拉
    CHECK(fastPeakAfter > slowPeakAfter + 1.5);
}

static void test_touch_positions_symmetry_and_corners(void) {
    // 1. 左侧 vs 右侧镜像受力验证
    DKDockMotion leftM, rightM, centerM;
    DKDockMotionResetWithStyle(&leftM, DKDockPhysicsStyleInstagram, 0.0);
    DKDockMotionResetWithStyle(&rightM, DKDockPhysicsStyleInstagram, 0.0);
    DKDockMotionResetWithStyle(&centerM, DKDockPhysicsStyleInstagram, 0.0);

    DKDockMotionBegin2D(&leftM, 0.0, 0.0, 0.0, 0.12, 0.5);
    DKDockMotionBegin2D(&rightM, 0.0, 0.0, 0.0, 0.88, 0.5);
    DKDockMotionBegin2D(&centerM, 0.0, 0.0, 0.0, 0.50, 0.5);

    double t = 1.0;
    for (int i = 1; i <= 8; ++i) {
        t += 1.0 / 120.0;
        double dy = -1.5 * i;
        DKDockMotionInput2D(&leftM, 0.0, 0.0, dy, 0.0, -180.0, 0.12, 0.5, t);
        DKDockMotionInput2D(&rightM, 0.0, 0.0, dy, 0.0, -180.0, 0.88, 0.5, t);
        DKDockMotionInput2D(&centerM, 0.0, 0.0, dy, 0.0, -180.0, 0.50, 0.5, t);
        DKDockMotionStepTimed(&leftM, 1.0 / 120.0, t);
        DKDockMotionStepTimed(&rightM, 1.0 / 120.0, t);
        DKDockMotionStepTimed(&centerM, 1.0 / 120.0, t);
    }
    // 左侧受力：左侧先响应，右侧延迟更小
    CHECK(fabs(leftM.frame.leftStrain) > fabs(leftM.frame.rightStrain) * 1.4);
    // 右侧与左侧严格镜像
    CHECK(fabs(leftM.frame.leftStrain - rightM.frame.rightStrain) < 1e-9);
    CHECK(fabs(leftM.frame.rightStrain - rightM.frame.leftStrain) < 1e-9);
    CHECK(fabs(leftM.frame.tiltAngle + rightM.frame.tiltAngle) < 1e-9);
    // 中央受力：左右严格均衡
    CHECK(fabs(centerM.frame.leftStrain - centerM.frame.rightStrain) < 1e-9);
    CHECK(fabs(centerM.frame.tiltAngle) < 1e-9);

    // 2. 边角受力连续性扫描（沿上边从 0.0 -> 1.0 无任何突变阶跃）
    double prevTilt = 0.0;
    for (int step = 0; step <= 20; ++step) {
        double gx = step / 20.0;
        DKDockMotion m;
        DKDockMotionResetWithStyle(&m, DKDockPhysicsStyleSiriai, 0.0);
        DKDockMotionBegin2D(&m, 0.0, 0.0, 0.0, gx, 0.12);
        DKDockMotionInput2D(&m, 0.0, 12.0, -10.0, 200.0, -180.0, gx, 0.12, 1.02);
        DKDockFrame f = DKDockMotionStepTimed(&m, 1.0 / 60.0, 1.04);
        CHECK(isfinite(f.tiltAngle));
        CHECK(isfinite(f.topLeftStrain) && isfinite(f.bottomRightStrain));
        if (step > 0) {
            CHECK(fabs(f.tiltAngle - prevTilt) < 0.005);
        }
        prevTilt = f.tiltAngle;
    }
    CHECK(DKDockClassifyGripZone(0.10, 0.10) == DKDockGripZoneTopLeft);
    CHECK(DKDockClassifyGripZone(0.90, 0.90) == DKDockGripZoneBottomRight);
}

static void test_diagonal_drag_preserves_both_axes(void) {
    DKDockMotion m;
    DKDockMotionResetWithStyle(&m, DKDockPhysicsStyleTikTok, 0.0);
    DKDockMotionBegin2D(&m, 0.0, 0.0, 0.0, 0.20, 0.85);
    double t = 1.0;
    for (int i = 1; i <= 15; ++i) {
        t += 1.0 / 120.0;
        double dx = 1.6 * i;
        double dy = -1.6 * i;
        DKDockMotionInput2D(&m, 0.02 * i, dx, dy, 192.0, -192.0, 0.20 + dx / 360.0, 0.85, t);
        DKDockMotionStepTimed(&m, 1.0 / 120.0, t);
    }
    CHECK(m.frame.shellX > 3.5);
    CHECK(m.frame.progress > 0.15);
    CHECK(fabs(m.frame.shellY) > 0.1);
    CHECK(fabs(m.frame.dragAngle - (-0.7853981633974483)) < 0.05);
    DKDockGlassWarp warp = DKDockGlassProject(m.frame, 360.0, 56.0, 1.0);
    CHECK(warp.scaleX > 1.002);
    CHECK(isfinite(warp.shearX) && isfinite(warp.shearY) && isfinite(warp.perspectiveX));
}

static void test_interruption_and_rapid_reversals(void) {
    // 1. 动画回弹途中重新触摸：从实际呈现位置平滑接管，绝不瞬移
    DKDockMotion m;
    DKDockMotionResetWithStyle(&m, DKDockPhysicsStyleSiriai, 0.0);
    DKDockMotionBegin2D(&m, 0.0, 0.0, 0.0, 0.3, 0.5);
    DKDockMotionInput2D(&m, 0.0, 26.0, -8.0, 900.0, -200.0, 0.4, 0.5, 1.02);
    DKDockMotionStepTimed(&m, 1.0 / 120.0, 1.03);
    DKDockMotionRelease2D(&m, 0.0, 900.0, -200.0, 0);

    DKDisplayedDock2D prev = {0, 0, 0, 360.0, 195.0, 820.0};
    DKDisplayedDock2D latest = prev;
    double t = 1.03;
    for (int i = 0; i < 10; ++i) {
        t += 1.0 / 120.0;
        DKDockFrame f = DKDockMotionStepTimed(&m, 1.0 / 120.0, t);
        prev = latest;
        latest = (DKDisplayedDock2D){ f.progress, f.shellX, f.shellY, 360.0, 195.0 + f.shellX, 820.0 + f.shellY };
    }
    // 模拟呈现层在 prev 与 latest 中点（t=0.5）被重新按住
    double midX = 0.5 * (prev.centerX + latest.centerX);
    double midY = 0.5 * (prev.centerY + latest.centerY);
    DKDisplayedDock2D shown = DKDockReadPresentation2D(prev, latest, 360.0, midX, midY);
    double expectedShellX = 0.5 * (prev.shellX + latest.shellX);
    CHECK(fabs(shown.shellX - expectedShellX) < 1e-6);

    DKDockMotionBegin2D(&m, shown.progress, shown.shellX, shown.shellY, 0.6, 0.5);
    CHECK(fabs(m.frame.shellX - shown.shellX) < 1e-9); // 零瞬移
    CHECK(fabs(m.frame.shellY - shown.shellY) < 1e-9);

    // 2. 连续左右快速反向拖动（10 轮）：无属性打架、无残余速度漂移、最终精确归零
    for (int cycle = 0; cycle < 10; ++cycle) {
        double sign = (cycle % 2 == 0) ? 1.0 : -1.0;
        for (int k = 1; k <= 5; ++k) {
            t += 1.0 / 120.0;
            double dx = sign * 4.0 * k;
            DKDockMotionInput2D(&m, 0.0, dx, 0.0, sign * 700.0, 0.0, 0.5 + sign * 0.15, 0.5, t);
            DKDockFrame f = DKDockMotionStepTimed(&m, 1.0 / 120.0, t);
            CHECK(isfinite(f.shellX) && isfinite(f.shellVelocityX));
            CHECK(fabs(f.shellX) <= DKDockParamsForStyle(DKDockPhysicsStyleSiriai).maxShellX + 1e-6);
        }
    }
    DKDockMotionRelease2D(&m, 0.0, 0.0, 0.0, 0);
    for (int i = 0; i < 360 && !m.frame.settled; ++i) {
        t += 1.0 / 120.0;
        DKDockMotionStepTimed(&m, 1.0 / 120.0, t);
    }
    CHECK(m.frame.settled == 1);
    CHECK(fabs(m.frame.shellX) < 1e-6);
    CHECK(fabs(m.frame.shellVelocityX) < 1e-6);
}

static void test_three_styles_are_genuinely_distinct(void) {
    DKDockPhysicsStyle styles[3] = {
        DKDockPhysicsStyleInstagram, DKDockPhysicsStyleTikTok, DKDockPhysicsStyleSiriai
    };
    double peaks[3] = {0};
    double settleTimes[3] = {0};

    for (int s = 0; s < 3; ++s) {
        DKDockMotion m;
        DKDockMotionResetWithStyle(&m, styles[s], 0.0);
        DKDockMotionBegin2D(&m, 0.0, 0.0, 0.0, 0.25, 0.5);
        double t = 1.0;
        for (int i = 1; i <= 10; ++i) {
            t += 1.0 / 120.0;
            double dx = 2.8 * i;
            DKDockMotionInput2D(&m, 0.0, dx, 0.0, 1100.0, 0.0, 0.25 + dx / 360.0, 0.5, t);
            DKDockFrame f = DKDockMotionStepTimed(&m, 1.0 / 120.0, t);
            if (f.shellX > peaks[s]) peaks[s] = f.shellX;
        }
        DKDockMotionRelease2D(&m, 0.0, 1100.0, 0.0, 0);
        double startRelease = t;
        for (int i = 0; i < 400 && !m.frame.settled; ++i) {
            t += 1.0 / 120.0;
            DKDockFrame f = DKDockMotionStepTimed(&m, 1.0 / 120.0, t);
            if (f.shellX > peaks[s]) peaks[s] = f.shellX;
        }
        settleTimes[s] = t - startRelease;
        CHECK(m.frame.settled == 1);
    }
    printf("3-Style Peaks(pt): INS=%.2f (settle=%.3fs) | TikTok=%.2f (settle=%.3fs) | SiriAI=%.2f (settle=%.3fs)\n",
           peaks[0], settleTimes[0], peaks[1], settleTimes[1], peaks[2], settleTimes[2]);
    // INS 最轻盈克制 < TikTok 动态跟手；SiriAI 浮动舒展且回弹时间最长
    CHECK(peaks[0] < peaks[1] - 1.0);
    CHECK(peaks[0] < peaks[2] - 1.0);
    CHECK(fabs(peaks[1] - peaks[2]) > 0.25 || fabs(settleTimes[2] - settleTimes[1]) > 0.04);
    CHECK(settleTimes[2] > settleTimes[0] + 0.04);
    CHECK(settleTimes[2] > settleTimes[1] + 0.04);
}

static void test_60hz_vs_120hz_parity_and_perf(void) {
    DKDockMotion m60, m120;
    DKDockMotionResetWithStyle(&m60, DKDockPhysicsStyleTikTok, 0.0);
    DKDockMotionResetWithStyle(&m120, DKDockPhysicsStyleTikTok, 0.0);
    DKDockMotionBegin2D(&m60, 0.0, 0.0, 0.0, 0.2, 0.2);
    DKDockMotionBegin2D(&m120, 0.0, 0.0, 0.0, 0.2, 0.2);

    // 共同输入 120ms 斜向拖动（按 120Hz 触控采样对齐），再分别以 60Hz 与 120Hz 显示时钟释放积分
    double t = 1.0;
    for (int tick = 1; tick <= 16; ++tick) {
        t = 1.0 + tick * (1.0 / 120.0);
        double dx = 1.5 * tick;
        double dy = -1.25 * tick;
        DKDockMotionInput2D(&m60, 0.025 * tick, dx, dy, 900.0, -600.0, 0.2 + dx / 360.0, 0.2, t);
        DKDockMotionInput2D(&m120, 0.025 * tick, dx, dy, 900.0, -600.0, 0.2 + dx / 360.0, 0.2, t);
        DKDockMotionStepTimed(&m120, 1.0 / 120.0, t);
        if (tick % 2 == 0) DKDockMotionStepTimed(&m60, 1.0 / 60.0, t);
    }
    DKDockMotionRelease2D(&m60, 0.0, 900.0, -600.0, 0);
    DKDockMotionRelease2D(&m120, 0.0, 900.0, -600.0, 0);

    double maxDiffX = 0.0, maxDiffY = 0.0, maxDiffP = 0.0;
    for (int step60 = 0; step60 < 90; ++step60) {
        t += 1.0 / 60.0;
        DKDockFrame f60 = DKDockMotionStepTimed(&m60, 1.0 / 60.0, t);
        DKDockMotionStepTimed(&m120, 1.0 / 120.0, t - 1.0 / 120.0);
        DKDockFrame f120 = DKDockMotionStepTimed(&m120, 1.0 / 120.0, t);
        double dx = fabs(f60.shellX - f120.shellX);
        double dy = fabs(f60.shellY - f120.shellY);
        double dp = fabs(f60.progress - f120.progress);
        if (dx > maxDiffX) maxDiffX = dx;
        if (dy > maxDiffY) maxDiffY = dy;
        if (dp > maxDiffP) maxDiffP = dp;
    }
    // 验证自由释放弹簧段 60Hz 与 120Hz 运动轨迹严格一致（误差极微）
    DKDockMotion r60, r120;
    DKDockMotionResetWithStyle(&r60, DKDockPhysicsStyleInstagram, 0.0);
    DKDockMotionResetWithStyle(&r120, DKDockPhysicsStyleInstagram, 0.0);
    DKDockMotionBegin2D(&r60, 0.35, 6.2, -2.4, 0.2, 0.2);
    DKDockMotionBegin2D(&r120, 0.35, 6.2, -2.4, 0.2, 0.2);
    DKDockMotionRelease2D(&r60, 0.0, 950.0, -450.0, 0);
    DKDockMotionRelease2D(&r120, 0.0, 950.0, -450.0, 0);
    double relDiffX = 0.0, relDiffY = 0.0, relDiffP = 0.0;
    double rt = 2.0;
    for (int step60 = 0; step60 < 90; ++step60) {
        rt += 1.0 / 60.0;
        DKDockFrame a = DKDockMotionStepTimed(&r60, 1.0 / 60.0, rt);
        DKDockMotionStepTimed(&r120, 1.0 / 120.0, rt - 1.0 / 120.0);
        DKDockFrame b = DKDockMotionStepTimed(&r120, 1.0 / 120.0, rt);
        relDiffX = fmax(relDiffX, fabs(a.shellX - b.shellX));
        relDiffY = fmax(relDiffY, fabs(a.shellY - b.shellY));
        relDiffP = fmax(relDiffP, fabs(a.progress - b.progress));
    }
    printf("60Hz vs 120Hz drag+release max diff: X=%.5fpt Y=%.5fpt P=%.5f | pure release diff: X=%.6fpt Y=%.6fpt P=%.6f\n",
           maxDiffX, maxDiffY, maxDiffP, relDiffX, relDiffY, relDiffP);
    fflush(stdout);
    CHECK(maxDiffX < 0.35);
    CHECK(maxDiffY < 0.15);
    CHECK(maxDiffP < 0.03);
    CHECK(relDiffX < 1e-4);
    CHECK(relDiffY < 1e-4);
    CHECK(relDiffP < 1e-5);

    // 100,000 帧主线程开销基准（真实 deltaTime 2D 物理）
    DKDockMotion bench;
    DKDockMotionResetWithStyle(&bench, DKDockPhysicsStyleTikTok, 0.0);
    DKDockMotionBegin2D(&bench, 0.0, 0.0, 0.0, 0.3, 0.7);
    double checksum = 0.0;
    clock_t c0 = clock();
    double bt = 1.0;
    for (int i = 0; i < 100000; ++i) {
        bt += 1.0 / 120.0;
        double phase = (i % 240) / 240.0;
        double dx = 18.0 * sin(phase * 6.2831853);
        double dy = 14.0 * cos(phase * 6.2831853);
        DKDockMotionInput2D(&bench, 0.5 + 0.4 * sin(phase * 6.2831853), dx, dy,
                            200.0 * cos(phase * 6.2831853), -160.0 * sin(phase * 6.2831853),
                            0.5 + 0.3 * sin(phase * 6.2831853), 0.5, bt);
        DKDockFrame f = DKDockMotionStepTimed(&bench, 1.0 / 120.0, bt);
        checksum += f.shellX + f.shellY + f.progress;
    }
    clock_t c1 = clock();
    double usPerStep = ((double)(c1 - c0) / (double)CLOCKS_PER_SEC) * 1e6 / 100000.0;
    CHECK(isfinite(checksum));
    printf("60Hz vs 120Hz max diff: X=%.5fpt Y=%.5fpt P=%.5f | 100000 2D steps mean=%.3f us/frame\n",
           maxDiffX, maxDiffY, maxDiffP, usPerStep);
}

// With 450pt/s and a long drag the requested adaptive rate is exactly 1.
// Compare frames converging from opposite sides of that threshold.
static void test_adaptive_speed_transition(void) {
    for (int siri = 0; siri <= 1; ++siri) {
        for (int sign = -1; sign <= 1; sign += 2) {
            DKDockMotion a;
            DKDockMotionReset(&a, siri, 0.5);
            DKDockMotionSetVelocityAdaptive(&a, 1);
            DKDockMotionBegin(&a, 0.5, 0.0, 0.5);
            a.macroGoal = 0.5 + sign * 0.012;
            a.rawY = -sign * 110;
            a.fingerVelocity = -sign * 450;
            DKDockMotion b = a;
            a.adaptiveRateScale = 0.99999;
            b.adaptiveRateScale = 1.00001;
            DKDockTrackProgress(&a, 1.0 / 120, 1.0);
            DKDockTrackProgress(&b, 1.0 / 120, 1.0);
            CHECK(fabs(a.progress.v - b.progress.v) < 0.001);
            CHECK(a.progress.v * sign > 0.0);
        }
    }
}

static void test_left_right_swipe_selected_pill_direction(void) {
    DKDockPhysicsStyle styles[2] = { DKDockPhysicsStyleTikTok, DKDockPhysicsStyleInstagram };
    for (int s = 0; s < 2; ++s) {
        // 1. 屏幕左侧上滑（图一场景 originX=0.25, dy<0）：选中胶囊必须向左偏移 (<0)，绝不能反方向向右偏移！
        DKDockMotion leftUp, rightUp, leftDown, swipeLeft, swipeRight;
        DKDockMotionResetWithStyle(&leftUp, styles[s], 0.0);
        DKDockMotionResetWithStyle(&rightUp, styles[s], 0.0);
        DKDockMotionResetWithStyle(&leftDown, styles[s], 0.0);
        DKDockMotionResetWithStyle(&swipeLeft, styles[s], 0.0);
        DKDockMotionResetWithStyle(&swipeRight, styles[s], 0.0);

        DKDockMotionBegin2D(&leftUp, 0.0, 0.0, 0.0, 0.24, 0.5);
        DKDockMotionBegin2D(&rightUp, 0.0, 0.0, 0.0, 0.76, 0.5);
        DKDockMotionBegin2D(&leftDown, 0.0, 0.0, 0.0, 0.24, 0.5);
        DKDockMotionBegin2D(&swipeLeft, 0.0, 0.0, 0.0, 0.50, 0.5);
        DKDockMotionBegin2D(&swipeRight, 0.0, 0.0, 0.0, 0.50, 0.5);

        double t = 1.0;
        for (int i = 1; i <= 12; ++i) {
            t += 1.0 / 120.0;
            DKDockMotionInput2D(&leftUp, 0.03 * i, 0.0, -2.0 * i, 0.0, -260.0, 0.24, 0.5, t);
            DKDockMotionInput2D(&rightUp, 0.03 * i, 0.0, -2.0 * i, 0.0, -260.0, 0.76, 0.5, t);
            DKDockMotionInput2D(&leftDown, 0.0, 0.0, 2.0 * i, 0.0, 260.0, 0.24, 0.5, t);
            DKDockMotionInput2D(&swipeLeft, 0.0, -2.2 * i, 0.0, -280.0, 0.0, 0.50 - 0.005 * i, 0.5, t);
            DKDockMotionInput2D(&swipeRight, 0.0, 2.2 * i, 0.0, 280.0, 0.0, 0.50 + 0.005 * i, 0.5, t);

            DKDockFrame fLU = DKDockMotionStepTimed(&leftUp, 1.0 / 120.0, t);
            DKDockFrame fRU = DKDockMotionStepTimed(&rightUp, 1.0 / 120.0, t);
            DKDockFrame fLD = DKDockMotionStepTimed(&leftDown, 1.0 / 120.0, t);
            DKDockFrame fSL = DKDockMotionStepTimed(&swipeLeft, 1.0 / 120.0, t);
            DKDockFrame fSR = DKDockMotionStepTimed(&swipeRight, 1.0 / 120.0, t);

            // 全程每一帧左滑均严禁出现反向右滞后 (>0)
            if (i >= 2) {
                CHECK(fLU.pillLagX < 0.0);
                CHECK(fRU.pillLagX > 0.0);
                CHECK(fLD.pillLagX < 0.0);
                CHECK(fSL.pillLagX < 0.0);
                CHECK(fSR.pillLagX > 0.0);
            }
        }

        double platterShiftLU = DKDockAffinePlatterShiftX(leftUp.frame, 324.0, 54.0);
        double platterShiftRU = DKDockAffinePlatterShiftX(rightUp.frame, 324.0, 54.0);
        double platterShiftSL = DKDockAffinePlatterShiftX(swipeLeft.frame, 324.0, 54.0);
        CHECK(platterShiftLU < -0.15);
        CHECK(platterShiftRU > 0.15);
        CHECK(fabs(platterShiftLU + platterShiftRU) < 1e-9);
        CHECK(platterShiftSL < -0.20);

        // 验证最左端 Tab 0「首页」(frame={{4,4},{94,54}}, platterW=324) 左滑向左贴合外弧且绝不越界
        double clampedLagTab0 = DKDockClampPillOffsetX(leftUp.frame.pillLagX * 1.18, platterShiftLU,
                                                       4.0, 98.0, 324.0, 0.65, 4.6);
        double totalTab0Shift = platterShiftLU + clampedLagTab0;
        CHECK(totalTab0Shift < -0.90);
        CHECK(4.0 + totalTab0Shift >= 0.65 - 1e-9);
    }
}

static void test_lifted_tab_lens(void) {
    const double widths[] = { 218.5, 278, 324 };
    for (int i = 0; i < 3; ++i) {
        double w = widths[i], lens = (i == 0 ? 75.5 : 94);
        double home = 4 + lens / 2;
        CHECK(DKDockLensCenterX(home, lens, w) == home);
        CHECK(DKDockLensCenterX(w / 2, lens, w) == w / 2);
        double last = -1;
        for (int d = -240; d <= 240; ++d) {
            double x = home + d * 0.5;
            double y = DKDockLensCenterX(x, lens, w);
            CHECK(y >= last && y - lens / 2 >= -1.501 && y + lens / 2 <= w + 1.501);
            CHECK(fabs(y + DKDockLensCenterX(w - x, lens, w) - w) < 1e-7);
            last = y;
        }
        double lifted = lens * 1.17;
        CHECK(DKDockLensCenterX(home - 20, lifted, w) - lifted / 2 >= -1.501);
    }
}

int main(void) {
    test_lifted_tab_lens();
    test_left_right_swipe_selected_pill_direction();
    test_adaptive_speed_transition();
    test_rubber_band_continuity_and_bounds();
    test_micro_pull_and_fast_flick_distinction();
    test_touch_positions_symmetry_and_corners();
    test_diagonal_drag_preserves_both_axes();
    test_interruption_and_rapid_reversals();
    test_three_styles_are_genuinely_distinct();
    test_60hz_vs_120hz_parity_and_perf();

    {
        DKDockMotion flick;
        DKDockMotionResetWithStyle(&flick, DKDockPhysicsStyleTikTok, 0.0);
        DKDockMotionSetVelocityAdaptive(&flick, 0);
        DKDockMotionBegin2D(&flick, 0.0, 0.0, 0.0, 0.5, 0.5);
        DKDockMotionInput2D(&flick, 0.28, 0.0, -18.0, 0.0, -980.0, 0.5, 0.5, 1.008);
        DKDockMotionStepTimed(&flick, 1.0 / 120.0, 1.008);
        DKDockMotionRelease2D(&flick, 1.0, 0.0, -980.0, 0);
        CHECK(flick.progress.v > 1.2);
        double prevP = flick.frame.progress;
        for (int k = 1; k <= 90 && !flick.frame.settled; ++k) {
            DKDockFrame f = DKDockMotionStepTimed(&flick, 1.0 / 120.0, 1.008 + k / 120.0);
            CHECK(f.progress >= prevP - 0.02);
            prevP = f.progress;
        }
        CHECK(fabs(flick.frame.progress - 1.0) < 1e-3);
    }

    printf("PASS dock_dual_axis_physics_test (%d checks)\n", gChecks);
    return 0;
}
