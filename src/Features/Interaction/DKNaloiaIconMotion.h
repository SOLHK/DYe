//
//  DKNaloiaIconMotion.h
//  DYKiller / Dye
//
//  Naloia 专属右侧交互图标的纯 C 几何与心弦动态心电波形引擎（88×88 viewBox / 108×108 矢量画布）。
//  无 UIKit 依赖，可直接由 C11 单元测试验证波形方向、边界安全、心跳幅度与颜色插值。
//

#ifndef DKNaloiaIconMotion_h
#define DKNaloiaIconMotion_h

#include <math.h>
#include <stddef.h>

// 统一 88×88 viewBox（映射到 108×108 矢量画布）及四款图标的精确光学居中微调，保证右侧四键视觉体量高度统一。
static const double DKNaloiaViewBoxSize = 88.0;
static const double DKNaloiaFavoriteOpticalDX = 1.6;
static const double DKNaloiaFavoriteOpticalDY = -2.4;
static const double DKNaloiaCommentOpticalDX = 0.0;
static const double DKNaloiaCommentOpticalDY = -1.2;
static const double DKNaloiaLikeOpticalDX = 0.0;
static const double DKNaloiaLikeOpticalDY = -2.2;
static const double DKNaloiaShareOpticalDX = 0.0;
static const double DKNaloiaShareOpticalDY = 1.0;

// 交互动画时长（秒）。
static const double DKNaloiaFavoriteOnDuration  = 0.48;
static const double DKNaloiaFavoriteOffDuration = 0.34;
static const double DKNaloiaCommentOpenDuration = 0.40;
static const double DKNaloiaCommentCloseDuration = 0.30;
static const double DKNaloiaLikeOnDuration      = 0.88;
static const double DKNaloiaLikeOffDuration     = 0.46;
static const double DKNaloiaShareOpenDuration   = 0.45;
static const double DKNaloiaShareCloseDuration  = 0.35;

// 激活态精确颜色（取自 Naloia_icon_reference.png 与 Naloia_heartbeat_reference.gif）。
// 收藏激活蓝：#349CFF；点赞激活红：#FF375F；默认纯白：#FFFFFF。
static const double DKNaloiaFavoriteBlueR = 52.0 / 255.0;
static const double DKNaloiaFavoriteBlueG = 156.0 / 255.0;
static const double DKNaloiaFavoriteBlueB = 255.0 / 255.0;
static const double DKNaloiaLikeRedR = 255.0 / 255.0;
static const double DKNaloiaLikeRedG = 55.0 / 255.0;
static const double DKNaloiaLikeRedB = 95.0 / 255.0;

// 动态心电图镂空采样点数与水平覆盖范围（like.svg 原始 64×64 子空间，+12 映射入 88×88）。
enum { DKNaloiaECGSampleCount = 49 };
static const double DKNaloiaECGMinX = 13.0;
static const double DKNaloiaECGMaxX = 52.0;

typedef struct {
    double r, g, b;
    double heartScaleX, heartScaleY;
    double waveCenter;     // 当前活跃波峰中心 x（原始 64 空间），用于诊断与单测校验
    double waveAmplitude;  // 当前活跃波幅
    double staticBlend;    // 0.0 = 纯扫描动态波，1.0 = 原始 like.svg 静态波
    double topY[DKNaloiaECGSampleCount];
    double bottomY[DKNaloiaECGSampleCount];
    double sampleX[DKNaloiaECGSampleCount];
} DKNaloiaLikeFrame;

static inline double DKNaloiaClamp01(double v) {
    if (!isfinite(v)) return 0.0;
    return v < 0.0 ? 0.0 : (v > 1.0 ? 1.0 : v);
}

static inline double DKNaloiaSmoothstep(double from, double to, double value) {
    if (!isfinite(value) || from == to) return 0.0;
    double t = DKNaloiaClamp01((value - from) / (to - from));
    return t * t * (3.0 - 2.0 * t);
}

// 估算 like.svg 外部爱心在原始 64 空间内的上下轮廓安全内边界，确保动态心电波形绝不刺穿爱心外缘。
static inline void DKNaloiaHeartSafeVerticalBounds(double x, double *minSafeY, double *maxSafeY) {
    double dx = fabs(x - 32.0);
    // 左/右心瓣顶峰约在 dx=12 (y≈14.2)，中心凹口 dx=0 (y=25.0)，外侧 dx=20 (y≈20.0)。
    double topContour;
    if (dx <= 12.0) {
        double u = dx / 12.0;
        topContour = 25.0 - 10.6 * sin(u * 1.5707963267948966);
    } else {
        double u = fmin(1.0, (dx - 12.0) / 14.0);
        topContour = 14.4 + 13.0 * u * u;
    }
    // 底部 V 形收敛：dx=0 处 y=57.0，dx=20 处 y≈39.5。
    double botContour = 57.0 - 0.85 * dx - 0.008 * dx * dx;
    if (minSafeY) *minSafeY = topContour + 2.2;
    if (maxSafeY) *maxSafeY = botContour - 2.2;
}

// 原始 like.svg 内部静态心电波形的中心线与半厚度（原始 64 空间），用于与扫描波形无跳变衔接。
static inline void DKNaloiaStaticECGProfile(double x, double *centerY, double *halfThick) {
    double y = 32.8;
    double h = 2.4;
    if (x < 21.0) {
        y = 33.0;
        h = 3.6;
    } else if (x < 30.0) {
        double u = (x - 21.0) / 9.0;
        y = 33.0 - 8.5 * u;
        h = 3.6 - 0.8 * u;
    } else if (x < 36.5) {
        double u = (x - 30.0) / 6.5;
        y = 24.5 + 14.2 * u;
        h = 2.8 - 0.1 * u;
    } else if (x < 43.0) {
        double u = (x - 36.5) / 6.5;
        y = 38.7 - 6.7 * u;
        h = 2.7 - 0.6 * u;
    } else {
        y = 32.0;
        h = 2.1;
    }
    if (centerY) *centerY = y;
    if (halfThick) *halfThick = h;
}

// 单个行进心电 QRS 复合波核函数：waveCenter 从左向右移动时，在波峰经过处产生 P 轻凹 -> R 急升 -> S 深降 -> T 微凸。
static inline double DKNaloiaQRSKernel(double x, double waveCenter) {
    double d = x - waveCenter;
    // R 峰在波前偏右还是偏左？扫描方向从左向右，Q 在左(-3.8)、R 主峰在(-1.3)、S 深谷在(+1.9)、T 回弹在(+5.2)。
    double qDip   =  1.7 * exp(-0.5 * ((d + 4.4) / 1.45) * ((d + 4.4) / 1.45));
    double rPeak  = -11.2 * exp(-0.5 * ((d + 1.3) / 1.55) * ((d + 1.3) / 1.55));
    double sTrough = 11.4 * exp(-0.5 * ((d - 1.9) / 1.65) * ((d - 1.9) / 1.65));
    double tBump  = -2.1 * exp(-0.5 * ((d - 5.4) / 1.95) * ((d - 5.4) / 1.95));
    return qDip + rPeak + sTrough + tBump;
}

// 外部爱心弹性心跳脉冲：波峰经过中心时同步产生扩张与轻度纵横弹性形变及回弹。
static inline void DKNaloiaHeartBeatPulse(double t, double centerT, double halfSpan,
                                          double peakX, double peakY,
                                          double *scaleX, double *scaleY) {
    double u = (t - centerT) / halfSpan;
    if (u <= -1.0 || u >= 1.5) return;
    double pulse = 0.0;
    if (u <= 0.0) {
        // 快速有力的起搏抬升
        double a = 1.0 + u;
        pulse = a * a * (3.0 - 2.0 * a);
    } else if (u <= 1.0) {
        // 带微幅弹性回落的舒张回弹
        double w = cos(u * 3.14159265358979323846 * 0.5);
        pulse = w * w - 0.14 * sin(u * 3.14159265358979323846) * (1.0 - u);
    } else {
        // 尾段柔和归零
        double a = (1.5 - u) / 0.5;
        pulse = -0.04 * a * a * sin((u - 1.0) * 2.0 * 3.14159265358979323846);
    }
    *scaleX += (peakX - 1.0) * pulse;
    *scaleY += (peakY - 1.0) * pulse;
}

// 计算点赞/取消点赞在归一化进度 progress ∈ [0, 1] 的完整帧状态（颜色、心跳缩放、透明镂空心电波上下轮廓）。
// fromR/G/B 支持动画中途打断反转时的平滑颜色衔接。
static inline DKNaloiaLikeFrame DKNaloiaEvalLikeFrame(double progress, int liked,
                                                      double fromR, double fromG, double fromB) {
    double t = DKNaloiaClamp01(progress);
    DKNaloiaLikeFrame f;
    f.heartScaleX = 1.0;
    f.heartScaleY = 1.0;
    f.waveCenter = 32.0;
    f.waveAmplitude = 0.0;
    f.staticBlend = 1.0;

    double targetR = liked ? DKNaloiaLikeRedR : 1.0;
    double targetG = liked ? DKNaloiaLikeRedG : 1.0;
    double targetB = liked ? DKNaloiaLikeRedB : 1.0;

    // 零延迟跟手显色：使用 ease-out 二次曲线，松手瞬间即刻起色而非慢启动 S 曲线。
    double colorWindow = liked ? 0.14 : 0.22;
    double cu = DKNaloiaClamp01(t / colorWindow);
    double colorT = 1.0 - (1.0 - cu) * (1.0 - cu);
    f.r = fromR + (targetR - fromR) * colorT;
    f.g = fromG + (targetG - fromG) * colorT;
    f.b = fromB + (targetB - fromB) * colorT;

    if (liked) {
        // 点赞（880ms）：零起手等待，两次完整的从左向右心电监护扫描 + 两次同步心跳（第一次即时有力、第二次柔和跟进）。
        double staticOut = 1.0 - DKNaloiaSmoothstep(0.0, 0.045, t);
        double staticIn  = DKNaloiaSmoothstep(0.87, 1.0, t);
        f.staticBlend = DKNaloiaClamp01(staticOut + staticIn);

        double scan1Wave = 0.0;
        double scan2Wave = 0.0;
        double c1 = 2.0, c2 = 2.0;
        if (t >= 0.005 && t <= 0.48) {
            double u1 = (t - 0.005) / 0.475;
            c1 = 3.0 + 58.0 * u1; // 3.0 -> 61.0：即刻从左侧进入、过中心 32.0、从右侧离开
            scan1Wave = 1.0;
            f.waveCenter = c1;
            f.waveAmplitude = 1.0;
        } else if (t >= 0.50 && t <= 0.92) {
            double u2 = (t - 0.50) / 0.42;
            c2 = 3.0 + 58.0 * u2; // 3.0 -> 61.0：第二次从左向右完整扫描
            scan2Wave = 0.86;
            f.waveCenter = c2;
            f.waveAmplitude = 0.86;
        }

        // 第一次心跳即时起搏（t=0.02 起势、t=0.21 达峰 ~185ms）；第二次心跳随第二波（t=0.69）柔和跟进。
        DKNaloiaHeartBeatPulse(t, 0.210, 0.190, 1.155, 1.120, &f.heartScaleX, &f.heartScaleY);
        DKNaloiaHeartBeatPulse(t, 0.690, 0.130, 1.080, 1.062, &f.heartScaleX, &f.heartScaleY);

        for (int i = 0; i < DKNaloiaECGSampleCount; i++) {
            double u = (double)i / (double)(DKNaloiaECGSampleCount - 1);
            double x = DKNaloiaECGMinX + (DKNaloiaECGMaxX - DKNaloiaECGMinX) * u;
            f.sampleX[i] = x;

            // 左右两端柔顺包络，确保心电波平滑进入/离开而不刺出爱心左右边缘。
            double edgeEnv = DKNaloiaSmoothstep(DKNaloiaECGMinX, DKNaloiaECGMinX + 7.5, x)
                           * (1.0 - DKNaloiaSmoothstep(DKNaloiaECGMaxX - 7.5, DKNaloiaECGMaxX, x));
            double dy = 0.0;
            if (scan1Wave > 0.0) dy += scan1Wave * DKNaloiaQRSKernel(x, c1);
            if (scan2Wave > 0.0) dy += scan2Wave * DKNaloiaQRSKernel(x, c2);
            double dynCenter = 32.8 + dy * edgeEnv;
            double dynHalf = 2.25;

            double minY, maxY;
            DKNaloiaHeartSafeVerticalBounds(x, &minY, &maxY);
            if (dynCenter - dynHalf < minY) dynCenter = minY + dynHalf;
            if (dynCenter + dynHalf > maxY) dynCenter = maxY - dynHalf;

            double statCenter, statHalf;
            DKNaloiaStaticECGProfile(x, &statCenter, &statHalf);

            double cy = dynCenter + (statCenter - dynCenter) * f.staticBlend;
            double hh = dynHalf + (statHalf - dynHalf) * f.staticBlend;
            f.topY[i] = cy - hh;
            f.bottomY[i] = cy + hh;
        }
    } else {
        // 取消点赞（460ms）：即时起手从左向右低幅度扫描 + 外部爱心轻微收缩并回弹 + 红回白。
        double staticOut = 1.0 - DKNaloiaSmoothstep(0.0, 0.07, t);
        double staticIn  = DKNaloiaSmoothstep(0.80, 1.0, t);
        f.staticBlend = DKNaloiaClamp01(staticOut + staticIn);

        double scanWave = 0.0;
        double c = 2.0;
        if (t >= 0.04 && t <= 0.84) {
            double u = (t - 0.04) / 0.80;
            c = 3.0 + 58.0 * u;
            scanWave = 0.56; // 低幅度单次从左向右扫描
            f.waveCenter = c;
            f.waveAmplitude = scanWave;
        }

        // 即时收缩（t=0.10 起势、t=0.36 达峰 ~165ms）并弹性回弹至 1.0。
        DKNaloiaHeartBeatPulse(t, 0.36, 0.26, 0.885, 0.900, &f.heartScaleX, &f.heartScaleY);

        for (int i = 0; i < DKNaloiaECGSampleCount; i++) {
            double u = (double)i / (double)(DKNaloiaECGSampleCount - 1);
            double x = DKNaloiaECGMinX + (DKNaloiaECGMaxX - DKNaloiaECGMinX) * u;
            f.sampleX[i] = x;

            double edgeEnv = DKNaloiaSmoothstep(DKNaloiaECGMinX, DKNaloiaECGMinX + 7.5, x)
                           * (1.0 - DKNaloiaSmoothstep(DKNaloiaECGMaxX - 7.5, DKNaloiaECGMaxX, x));
            double dy = scanWave > 0.0 ? (scanWave * DKNaloiaQRSKernel(x, c)) : 0.0;
            double dynCenter = 32.8 + dy * edgeEnv;
            double dynHalf = 2.25;

            double minY, maxY;
            DKNaloiaHeartSafeVerticalBounds(x, &minY, &maxY);
            if (dynCenter - dynHalf < minY) dynCenter = minY + dynHalf;
            if (dynCenter + dynHalf > maxY) dynCenter = maxY - dynHalf;

            double statCenter, statHalf;
            DKNaloiaStaticECGProfile(x, &statCenter, &statHalf);

            double cy = dynCenter + (statCenter - dynCenter) * f.staticBlend;
            double hh = dynHalf + (statHalf - dynHalf) * f.staticBlend;
            f.topY[i] = cy - hh;
            f.bottomY[i] = cy + hh;
        }
    }
    return f;
}

#endif /* DKNaloiaIconMotion_h */
