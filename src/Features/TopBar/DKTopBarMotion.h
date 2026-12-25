//
//  DKTopBarMotion.h
//  DYKiller / Dye
//
//  顶栏三体对称动态交互物理与几何解算器（纯 C11，帧率无关，30/60/120Hz 一致）：
//  专为顶栏「左圆钮（侧边栏） + 中间长胶囊（频道条） + 右圆钮（搜索）」三体对称结构设计：
//  - 支持「跟随底栏」与独立「tiktok交互」「Siriai交互」（可与底栏不同模式自由混搭，例如顶栏 SiriAI + 底栏 TikTok）；
//  - TikTok 模式：三体保持严格居中镜像对称与 1:1 正圆，上滑向顶部安全区柔和内收并轻幅向心靠拢，全程可点击、零中段卡顿；
//  - SiriAI 模式：左右圆钮先按镜像向心轨迹贴着胶囊两侧平滑收缩并融隐（全程保证零碰撞/零重叠），中间胶囊同步收敛为顶部居中的通透细条，
//    展开时中间先舒展、两侧圆钮再由胶囊两翼优雅浮出回到 12pt 边距；
//  - 复现与底栏一致的接触点水平偏移微浪（touch grip wave），镜像触点严格对称响应。
//

#ifndef DKTopBarMotion_h
#define DKTopBarMotion_h

#include <math.h>
#include "../TabBar/DKDockMotion.h"
#include "../TabBar/DKSiriaiDockMotion.h"
#include "../TabBar/DKFeedDockPresentation.h"

typedef enum {
    DKTopBarCollapseModeOff = 0,
    DKTopBarCollapseModeFollowDock = 1,
    DKTopBarCollapseModeTikTok = 2,
    DKTopBarCollapseModeSiriai = 3,
} DKTopBarCollapseMode;

// 底栏动态收缩枚举值（与 DKTabBarCollapseSide 对齐）：4 = tiktok交互，5 = Siriai交互，6 = Apple 原生交互（顶栏跟随底栏时保持关闭，不介入系统行为）。
static inline DKTopBarCollapseMode DKTopBarResolveEffectiveMode(DKTopBarCollapseMode topMode, int dockSide) {
    switch (topMode) {
        case DKTopBarCollapseModeTikTok:
            return DKTopBarCollapseModeTikTok;
        case DKTopBarCollapseModeSiriai:
            return DKTopBarCollapseModeSiriai;
        case DKTopBarCollapseModeFollowDock:
            if (dockSide == 4) return DKTopBarCollapseModeTikTok;
            if (dockSide == 5) return DKTopBarCollapseModeSiriai;
            return DKTopBarCollapseModeOff;
        case DKTopBarCollapseModeOff:
        default:
            return DKTopBarCollapseModeOff;
    }
}

typedef struct {
    double containerWidth;   // AWEFeedTopBarContainer 宽（如 440pt）
    double containerHeight;  // AWEFeedTopBarContainer 高（如 44pt）
    double capsuleX;         // 中间胶囊静息左缘 X（容器坐标）
    double capsuleWidth;     // 中间胶囊静息宽（如 192pt）
    double capsuleHeight;    // 中间胶囊静息高（如 44pt）
    double leftCenterX;      // 左圆钮静息中心 X（容器坐标，如 34pt）
    double rightCenterX;     // 右圆钮静息中心 X（容器坐标，如 406pt）
    double circleDiameter;   // 左右圆钮静息直径（如 44pt）
    int hasLeft;             // 是否存在左圆钮
    int hasRight;            // 是否存在右圆钮
} DKTopBarRestMetrics;

typedef struct {
    // 中间频道胶囊
    double capsuleCenterX;
    double capsuleCenterY;
    double capsuleWidth;
    double capsuleHeight;
    double capsuleScaleX;
    double capsuleScaleY;
    double cornerRadius;

    // 频道条内容（文字 + 选中块 + 右箭头）：始终等比 1:1 缩放，绝不横向压扁字形
    double contentScale;
    double contentAlpha;
    double pillAlpha;

    // 左侧圆钮（严格 1:1 正圆）
    double leftCenterX;
    double leftCenterY;
    double leftScale;
    double leftDiameter;
    double leftAlpha;

    // 右侧圆钮（严格 1:1 正圆，与左圆钮严格水平镜像对称）
    double rightCenterX;
    double rightCenterY;
    double rightScale;
    double rightDiameter;
    double rightAlpha;

    // SiriAI 玻璃↔顶部通透细条交接
    double glassAlpha;
    double whiteAmount;
    double surfaceAlpha;
    double luminousSheen;

    // 边缘光学高光与三体触点微浪（容器坐标纵向微偏移，静息精确 0）
    double rimOpacity;
    double topEdgeSheen;
    double bottomEdgeSheen;
    double leftLagY;
    double centerLagY;
    double rightLagY;

    // 触控迟滞使能（1 = 可点击）
    int capsuleInteractive;
    int leftInteractive;
    int rightInteractive;
    int siriaiLineInteractive;
} DKTopBarGeometry;

static inline DKTopBarGeometry DKTopBarRestGeometry(DKTopBarRestMetrics rest) {
    DKTopBarGeometry g = {0};
    double midX = rest.containerWidth * 0.5;
    double midY = rest.containerHeight * 0.5;
    g.capsuleCenterX = midX;
    g.capsuleCenterY = midY;
    g.capsuleWidth = rest.capsuleWidth;
    g.capsuleHeight = rest.capsuleHeight;
    g.capsuleScaleX = 1.0;
    g.capsuleScaleY = 1.0;
    g.cornerRadius = 0.5 * fmin(rest.capsuleWidth, rest.capsuleHeight);
    g.contentScale = 1.0;
    g.contentAlpha = 1.0;
    g.pillAlpha = 1.0;
    g.leftCenterX = rest.leftCenterX;
    g.leftCenterY = midY;
    g.leftScale = 1.0;
    g.leftDiameter = rest.hasLeft ? rest.circleDiameter : 0.0;
    g.leftAlpha = rest.hasLeft ? 1.0 : 0.0;
    g.rightCenterX = rest.rightCenterX;
    g.rightCenterY = midY;
    g.rightScale = 1.0;
    g.rightDiameter = rest.hasRight ? rest.circleDiameter : 0.0;
    g.rightAlpha = rest.hasRight ? 1.0 : 0.0;
    g.glassAlpha = 1.0;
    g.whiteAmount = 0.0;
    g.surfaceAlpha = 1.0;
    g.capsuleInteractive = 1;
    g.leftInteractive = rest.hasLeft ? 1 : 0;
    g.rightInteractive = rest.hasRight ? 1 : 0;
    g.siriaiLineInteractive = 0;
    return g;
}

// 顶栏 TikTok 三体液态紧凑解算器：
// - p=0 精确归静息，p=1 紧凑三体悬浮在安全区下方（胶囊略窄略矮、左右正圆同频等比缩放并轻幅向心靠拢）；
// - 全程单调低加加速度（无中段倒冲），两端 C1 切线衔接越界呼吸；
// - 严格保持：leftCenterX + rightCenterX == containerWidth，且三体间始终保留 >= 6pt 净距（绝不碰撞）。
static inline DKTopBarGeometry DKTopBarTikTokShape(DKTopBarRestMetrics rest,
                                                   DKDockFrame frame,
                                                   int reduceMotion) {
    DKTopBarGeometry g = DKTopBarRestGeometry(rest);
    if (!isfinite(rest.containerWidth) || rest.containerWidth <= 1.0
        || !isfinite(rest.capsuleWidth) || rest.capsuleWidth <= 1.0
        || !isfinite(rest.capsuleHeight) || rest.capsuleHeight <= 1.0) {
        return g;
    }

    double pRaw = isfinite(frame.progress) ? frame.progress : 0.0;
    if (reduceMotion) pRaw = DKDockLimit(pRaw, 0.0, 1.0);
    double softP = DKTikTokSoftOvertravel(pRaw);
    double u = DKTikTokScaleProgress(softP);
    double u01 = DKDockLimit(u, 0.0, 1.0);
    double b = isfinite(frame.directionBlend) ? DKDockLimit(frame.directionBlend, 0.0, 1.0) : 0.0;

    // 单调平顺的宽度、高度与顶部收拢曲线（C1 连续贯穿 p=0 与 p=1 越界区间，无中段倒冲）。
    double wCurve;
    if (u <= 0.0) wCurve = 0.86 * u;
    else if (u >= 1.0) wCurve = 1.0 + 0.94 * (u - 1.0);
    else wCurve = u * (0.86 + u * (0.34 - 0.20 * u));

    double hCurve;
    if (u <= 0.0) hCurve = 0.82 * u;
    else if (u >= 1.0) hCurve = 1.0 + 0.94 * (u - 1.0);
    else hCurve = u * (0.82 + u * (0.42 - 0.24 * u));

    double tuckCurve;
    if (u <= 0.0) tuckCurve = 0.80 * u;
    else if (u >= 1.0) tuckCurve = 1.0 + 0.88 * (u - 1.0);
    else tuckCurve = u * (0.80 + u * (0.48 - 0.28 * u));

    // 方向编排差异：展开中段略早舒展宽度，收起中段内聚顺滑，两端精确归零。
    double midBell = 4.0 * u01 * (1.0 - u01);
    double expandBloomX = reduceMotion ? 1.0 : (1.0 + 0.018 * b * midBell);
    double expandBloomY = reduceMotion ? 1.0 : (1.0 + 0.009 * b * midBell);

    // 紧凑态目标比例：保持频道可读性与优雅比例（不压窄到低于 2.15 * 胶囊高）。
    double minCompactW = fmin(rest.capsuleWidth, fmax(rest.capsuleHeight * 2.15, rest.capsuleWidth * 0.84));
    double compactSx = DKDockLimit(minCompactW / rest.capsuleWidth, 0.74, 1.0);
    const double compactSy = 0.80;

    double sx = DKDockLimit((1.0 + (compactSx - 1.0) * wCurve) * expandBloomX, 0.62, 1.12);
    double sy = DKDockLimit((1.0 + (compactSy - 1.0) * hCurve) * expandBloomY, 0.65, 1.12);

    double curCapW = rest.capsuleWidth * sx;
    double curCapH = rest.capsuleHeight * sy;
    double baseScale = rest.capsuleHeight / 44.0;
    double midX = rest.containerWidth * 0.5;
    double midY = rest.containerHeight * 0.5;

    // 上滑紧凑时整体轻柔上贴 2.2pt（与底栏下沉 2.4pt 遥相呼应，向外释放视频画面空间）。
    double shellShift = reduceMotion ? 0.0 : DKDockLimit(0.58 * frame.shellY, -3.6, 3.2);
    double tuckY = -2.2 * tuckCurve * baseScale;
    double centerY = midY + tuckY + shellShift;

    // 接触点水平微浪（触碰左侧则左圆先动，触碰中间则胶囊先动并向两侧对称扩散）。
    double leftWave = reduceMotion ? 0.0 : DKDockLimit(-0.85 * frame.leftStrain, -1.6, 1.6);
    double centerWave = reduceMotion ? 0.0 : DKDockLimit(-0.85 * frame.centerStrain, -1.6, 1.6);
    double rightWave = reduceMotion ? 0.0 : DKDockLimit(-0.85 * frame.rightStrain, -1.6, 1.6);

    // 左右圆钮严格 1:1 等比正圆，随中间胶囊内收做柔和对称向心靠拢（保证与胶囊净距 >= 6pt）。
    double circleScale = sy;
    double curCircleD = rest.circleDiameter * circleScale;
    double curCircleR = curCircleD * 0.5;
    double deltaHalfW = (rest.capsuleWidth - curCapW) * 0.5;
    double deltaRadius = (rest.circleDiameter - curCircleD) * 0.5;
    double desiredInward = 0.26 * deltaHalfW + 0.16 * deltaRadius;

    double restOuterOffset = midX - rest.leftCenterX; // 对称基准：默认 rest.rightCenterX == containerWidth - rest.leftCenterX
    if (rest.hasLeft && rest.hasRight) {
        restOuterOffset = 0.5 * ((midX - rest.leftCenterX) + (rest.rightCenterX - midX));
    } else if (rest.hasRight && !rest.hasLeft) {
        restOuterOffset = rest.rightCenterX - midX;
    }
    const double minGap = 6.0;
    double maxAllowedInward = fmax(0.0, (restOuterOffset - curCircleR) - (curCapW * 0.5 + minGap));
    double inward = DKDockLimit(desiredInward, -4.0, maxAllowedInward);

    g.capsuleCenterX = midX;
    g.capsuleCenterY = centerY + centerWave;
    g.capsuleWidth = curCapW;
    g.capsuleHeight = curCapH;
    g.capsuleScaleX = sx;
    g.capsuleScaleY = sy;
    g.cornerRadius = 0.5 * fmin(curCapW, curCapH);

    // 频道文字与选中块按 min(sx, sy) 保持严格 1:1 清晰不压扁。
    g.contentScale = fmin(sx, sy);
    g.contentAlpha = 1.0 - 0.08 * u01;
    g.pillAlpha = 1.0;

    g.leftCenterX = rest.hasLeft ? (midX - (restOuterOffset - inward)) : rest.leftCenterX;
    g.rightCenterX = rest.hasRight ? (midX + (restOuterOffset - inward)) : rest.rightCenterX;
    g.leftCenterY = centerY + leftWave;
    g.rightCenterY = centerY + rightWave;
    g.leftScale = rest.hasLeft ? circleScale : 1.0;
    g.rightScale = rest.hasRight ? circleScale : 1.0;
    g.leftDiameter = rest.hasLeft ? curCircleD : 0.0;
    g.rightDiameter = rest.hasRight ? curCircleD : 0.0;
    g.leftAlpha = rest.hasLeft ? 1.0 : 0.0;
    g.rightAlpha = rest.hasRight ? 1.0 : 0.0;

    g.glassAlpha = 1.0;
    g.whiteAmount = 0.0;
    g.surfaceAlpha = 1.0;

    double activity = reduceMotion ? 0.0 : DKDockLimit(frame.highlight, 0.0, 1.0);
    g.rimOpacity = 0.38 * activity;
    g.topEdgeSheen = 0.70 + 0.25 * tanh(2.0 * frame.strain);
    g.bottomEdgeSheen = 1.40 - g.topEdgeSheen;
    g.leftLagY = leftWave;
    g.centerLagY = centerWave;
    g.rightLagY = rightWave;

    g.capsuleInteractive = 1;
    g.leftInteractive = rest.hasLeft ? 1 : 0;
    g.rightInteractive = rest.hasRight ? 1 : 0;
    g.siriaiLineInteractive = 0;
    return g;
}

// 顶栏 SiriAI 三体向心收敛解算器：
// - 收起（p=0→1）：左右圆钮严格 1:1 等比缩小并沿镜像弧线向胶囊两翼平滑靠拢融隐（全程保证与胶囊净距 >= 2pt），
//   频道文字在胶囊收窄至字宽前淡出，中间胶囊随后收敛为贴近顶部安全区的居中通透细条；
// - 展开（p=1→0，directionBlend→1）：细条先水平舒展成玻璃胶囊，随后两侧圆钮从两翼优雅滑出回到静息位置；
// - 支持与底栏一致的越界回弹呼吸、明暗自适应细条及可选自动隐藏细条。
static inline DKTopBarGeometry DKTopBarSiriaiShape(DKTopBarRestMetrics rest,
                                                   DKDockFrame frame,
                                                   double materialProgress,
                                                   int reduceMotion) {
    DKTopBarGeometry g = DKTopBarRestGeometry(rest);
    if (!isfinite(rest.containerWidth) || rest.containerWidth <= 1.0
        || !isfinite(rest.capsuleWidth) || rest.capsuleWidth <= 1.0
        || !isfinite(rest.capsuleHeight) || rest.capsuleHeight <= 1.0) {
        return g;
    }

    double pRaw = isfinite(frame.progress) ? frame.progress : 0.0;
    if (reduceMotion) pRaw = DKDockLimit(pRaw, 0.0, 1.0);
    double p01 = DKDockLimit(pRaw, 0.0, 1.0);
    double overtravel = pRaw - p01;
    double b = isfinite(frame.directionBlend) ? DKDockLimit(frame.directionBlend, 0.0, 1.0) : 0.0;
    double mat = isfinite(materialProgress) ? materialProgress : 1.0;

    double midX = rest.containerWidth * 0.5;
    double midY = rest.containerHeight * 0.5;

    // 顶部细条终态尺寸与安全落位（位于 AWEFeedTopBarContainer 内偏上方，绝不侵入灵动岛/状态栏）。
    double lineW = DKDockLimit(rest.containerWidth * 0.132, 44.0, 60.0);
    if (lineW > rest.capsuleWidth * 0.65) lineW = rest.capsuleWidth * 0.65;
    double lineH = DKDockLimit(rest.capsuleHeight * 0.075, 2.6, 3.6);
    double endCenterY = fmax(lineH * 0.5 + 3.0, rest.containerHeight * 0.16);

    // 复用 SiriAI C1 Hermite 几何进度，并引入方向编排差异（展开先宽后高，收起柔和收束，两端精确一致）。
    double hP = DKSiriaiGeometryProgress(p01);
    double q = hP * (1.16 - 0.16 * hP);
    double midBell = 4.0 * p01 * (1.0 - p01);
    double wPhase = DKDockLimit(q - 0.055 * b * midBell, 0.0, 1.0);
    double hPhase = DKDockLimit(q * (0.88 + 0.12 * q) + 0.025 * b * midBell, 0.0, 1.0);
    double yPhase = hPhase * (0.45 + 0.55 * q);

    double curCapW = rest.capsuleWidth + (lineW - rest.capsuleWidth) * wPhase;
    double curCapH = rest.capsuleHeight + (lineH - rest.capsuleHeight) * hPhase;
    double curCenterY = midY + (endCenterY - midY) * yPhase;

    // 越界弹性呼吸（两端 C1 衔接，不穿透顶部安全边界）。
    if (!reduceMotion && fabs(overtravel) > 1e-6) {
        double elastic = overtravel < 0.0 ? 0.52 : 1.15;
        double sOver = DKDockLimit(1.0 - elastic * overtravel, 0.84, 1.08);
        curCapW = fmax(lineW * 0.82, curCapW * sOver);
        curCapH = fmax(lineH * 0.82, curCapH * sOver);
        curCenterY = fmax(curCapH * 0.5 + 1.0, curCenterY - 2.0 * overtravel);
    }

    // 接触弹性位移仅在玻璃可见段生效，细条态不抖动。
    double glassFraction = DKDockLimit((curCapH - 4.0) / 16.0, 0.0, 1.0);
    double shellShift = reduceMotion ? 0.0 : DKDockLimit(0.55 * frame.shellY * glassFraction, -3.5, 3.2);
    curCenterY = fmax(curCapH * 0.5 + 0.5, curCenterY + shellShift);

    double sx = curCapW / rest.capsuleWidth;
    double sy = curCapH / rest.capsuleHeight;

    // 左右圆钮镜像向心吸收：
    // 收起阶段圆钮比中心胶囊更早收敛隐入（q ∈ [0.0, 0.62]），避免末端残留两颗孤立小圆点；
    // 展开阶段（b=1）略微延后浮出，呈现「中心舒展 → 两翼展开」的优雅主次节奏。
    double circleLead = DKDockLimit(q * (1.0 + 0.14 * (1.0 - b)) - 0.04 * b * midBell, 0.0, 1.0);
    double circleShrink = DKSiriaiSmoothstep(0.0, 0.68, circleLead);
    double circleScale = DKDockLimit(1.0 - 0.82 * circleShrink, 0.16, 1.08);
    if (!reduceMotion && overtravel < 0.0) {
        circleScale = DKDockLimit(circleScale * (1.0 - 0.52 * overtravel), 0.16, 1.08);
    }
    double curCircleD = rest.circleDiameter * circleScale;
    double curCircleR = curCircleD * 0.5;

    double restOuterOffset = midX - rest.leftCenterX;
    if (rest.hasLeft && rest.hasRight) {
        restOuterOffset = 0.5 * ((midX - rest.leftCenterX) + (rest.rightCenterX - midX));
    } else if (rest.hasRight && !rest.hasLeft) {
        restOuterOffset = rest.rightCenterX - midX;
    }

    // 目标停靠在实时胶囊外沿外侧动态净距处，绝不撞入胶囊内部。
    double dynamicGap = 6.0 * (1.0 - 0.55 * circleShrink);
    double flankOffset = curCapW * 0.5 + curCircleR + dynamicGap;
    double inwardEase = DKSiriaiSmoothstep(0.0, 0.72, circleLead);
    double targetOffset = restOuterOffset + (flankOffset - restOuterOffset) * inwardEase;
    double safeOffset = fmax(curCapW * 0.5 + curCircleR + 2.0, targetOffset);

    double circleAlpha = 1.0 - DKSiriaiSmoothstep(0.14, 0.58, circleLead);
    double contentAlpha = 1.0 - DKSiriaiSmoothstep(0.14, 0.54, q);
    double pillAlpha = 1.0 - DKSiriaiSmoothstep(0.18, 0.58, q);

    // 液态玻璃 ↔ 通透顶栏细条平滑重叠交接：与底栏 DKSiriaiLiquidShape 采用完全一致的进度带宽、方向融合与隐退曲线，
    // 确保顶栏与底栏 SiriAI 交互细线在同一帧同步显影、同一帧同步隐退，绝不出现一快一慢。
    double e01 = 1.0 - p01;
    double b01 = DKDockLimit(frame.directionBlend, 0.0, 1.0);
    double lineBand = DKSiriaiSmoothstep(0.82, 0.98, p01);
    double geoWhiteCollapse = 0.38 * DKSiriaiFadeCurve(0.88, 1.0, p01);
    double geoWhiteExpand = 0.38 * (1.0 - DKSiriaiFadeCurve(0.02, 0.18, e01));
    double geoWhite = (geoWhiteCollapse + (geoWhiteExpand - geoWhiteCollapse) * b01) * lineBand;
    double matWhite = DKSiriaiSmoothstep(1.0, DKSiriaiWhiteProgress, mat) * lineBand;
    double whiteAmount = DKDockLimit(geoWhite + (1.0 - geoWhite) * matWhite, 0.0, 1.0);
    double hideBand = DKSiriaiSmoothstep(0.85, 0.96, p01);
    double surfaceAlpha = 1.0 - hideBand * DKSiriaiSmoothstep(DKSiriaiWhiteProgress, DKSiriaiHiddenProgress, mat);
    double glassAlpha = DKDockLimit(surfaceAlpha * (1.0 - whiteAmount), 0.0, 1.0);

    double leftWave = reduceMotion ? 0.0 : DKDockLimit(-0.70 * frame.leftStrain * circleAlpha, -1.4, 1.4);
    double centerWave = reduceMotion ? 0.0 : DKDockLimit(-0.70 * frame.centerStrain * glassFraction, -1.4, 1.4);
    double rightWave = reduceMotion ? 0.0 : DKDockLimit(-0.70 * frame.rightStrain * circleAlpha, -1.4, 1.4);

    g.capsuleCenterX = midX;
    g.capsuleCenterY = curCenterY + centerWave;
    g.capsuleWidth = curCapW;
    g.capsuleHeight = curCapH;
    g.capsuleScaleX = sx;
    g.capsuleScaleY = sy;
    g.cornerRadius = 0.5 * fmin(curCapW, curCapH);

    g.contentScale = fmax(0.28, fmin(sx, sy));
    g.contentAlpha = contentAlpha;
    g.pillAlpha = pillAlpha;

    g.leftCenterX = rest.hasLeft ? (midX - safeOffset) : rest.leftCenterX;
    g.rightCenterX = rest.hasRight ? (midX + safeOffset) : rest.rightCenterX;
    g.leftCenterY = curCenterY + leftWave;
    g.rightCenterY = curCenterY + rightWave;
    g.leftScale = rest.hasLeft ? circleScale : 1.0;
    g.rightScale = rest.hasRight ? circleScale : 1.0;
    g.leftDiameter = rest.hasLeft ? curCircleD : 0.0;
    g.rightDiameter = rest.hasRight ? curCircleD : 0.0;
    g.leftAlpha = rest.hasLeft ? circleAlpha : 0.0;
    g.rightAlpha = rest.hasRight ? circleAlpha : 0.0;

    g.glassAlpha = glassAlpha;
    g.whiteAmount = whiteAmount;
    g.surfaceAlpha = surfaceAlpha;
    g.luminousSheen = reduceMotion ? 0.0 : DKDockLimit(0.45 * frame.highlight + 0.35 * fabs(frame.strain), 0.0, 1.0);

    double activity = reduceMotion ? 0.0 : DKDockLimit(frame.highlight, 0.0, 1.0) * glassAlpha;
    g.rimOpacity = 0.28 * activity;
    g.topEdgeSheen = 0.65 + 0.30 * tanh(2.0 * frame.strain);
    g.bottomEdgeSheen = 1.30 - g.topEdgeSheen;
    g.leftLagY = leftWave;
    g.centerLagY = centerWave;
    g.rightLagY = rightWave;

    g.capsuleInteractive = (contentAlpha >= 0.20 && curCapH >= 18.0) ? 1 : 0;
    g.leftInteractive = (rest.hasLeft && circleAlpha >= 0.22 && curCircleD >= 18.0) ? 1 : 0;
    g.rightInteractive = (rest.hasRight && circleAlpha >= 0.22 && curCircleD >= 18.0) ? 1 : 0;
    g.siriaiLineInteractive = (p01 >= 0.72) ? 1 : 0;
    return g;
}

#endif /* DKTopBarMotion_h */
