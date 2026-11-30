//
//  DKVideoQualityLogic.h
//  视频默认播放画质与下载视频编码格式的纯 C 核心决策、校验与排序规则（无 UIKit/Foundation 依赖，便于跨平台单测）。
//

#ifndef DKVideoQualityLogic_h
#define DKVideoQualityLogic_h

#include <stddef.h>
#include <stdint.h>
#include <ctype.h>
#include <math.h>

typedef enum {
    DKVideoQualityFollowDouyin = 0,
    DKVideoQualityDouyinHighest = 1,
    DKVideoQualityOriginalDirect = 2,
} DKVideoQualityMode;

typedef enum {
    DKDownloadVideoCodecDefault = 0,
    DKDownloadVideoCodecH264 = 1,
    DKDownloadVideoCodecH265 = 2,
    DKDownloadVideoCodecOriginalDirect = 3,
} DKDownloadVideoCodecMode;

typedef struct {
    long long area;      // w * h（若缺失则按 gearName 分辨率估算）
    long long bitrate;   // 码率（bps）
    int codec;           // 0 = H.264, 1 = ByteVC1 (HEVC), 2 = ByteVC2, -1 = 未知
    int hasValidURL;     // 1 = 至少存在 1 条有效无水印播放地址
    int fps;             // 帧率（如 30 / 60 / 120，未知为 0）
    int isHDR;           // 1 = HDR 档位，0 = SDR
    int isOriginal;      // 1 = 抖音透传原画档（original_* / origin_* 或 quality_type == 10000）
    int isDashOnly;      // 1 = format 为 "dash"（单轨无音频分片流），0 = 完整封装 mp4 流
    int isColdCDN;       // 1 = 仅含 cold 归档慢节点地址，0 = 正常热边缘 CDN
} DKVideoGearMetric;

static inline DKVideoQualityMode DKVideoQualityNormalizeMode(long long raw) {
    if (raw == DKVideoQualityDouyinHighest) return DKVideoQualityDouyinHighest;
    if (raw == DKVideoQualityOriginalDirect) return DKVideoQualityOriginalDirect;
    return DKVideoQualityFollowDouyin;
}

static inline DKDownloadVideoCodecMode DKDownloadVideoCodecNormalizeMode(long long raw) {
    if (raw == DKDownloadVideoCodecH264) return DKDownloadVideoCodecH264;
    if (raw == DKDownloadVideoCodecH265) return DKDownloadVideoCodecH265;
    if (raw == DKDownloadVideoCodecOriginalDirect) return DKDownloadVideoCodecOriginalDirect;
    return DKDownloadVideoCodecDefault;
}

// 依据「默认播放画质」「原画仅 Wi-Fi」以及当前是否处于非计费 Wi-Fi 得出实际生效档位。
// 移动/计费网络（含个人热点、低数据模式）下原画直链自动回退「抖音最高档」。
static inline DKVideoQualityMode DKVideoQualityResolveEffective(DKVideoQualityMode configured,
                                                                int wifiOnly,
                                                                int isUnmeteredWiFi) {
    if (configured == DKVideoQualityOriginalDirect) {
        return (wifiOnly && !isUnmeteredWiFi) ? DKVideoQualityDouyinHighest : DKVideoQualityOriginalDirect;
    }
    if (configured == DKVideoQualityDouyinHighest) {
        return DKVideoQualityDouyinHighest;
    }
    return DKVideoQualityFollowDouyin;
}

// 校验抖音 video_id（play_addr.uri）：仅允许 12..64 位 ASCII 字母/数字/下划线/连字符，
// 防止非法字符、URL 注入或空串拼进服务端直链接口。
static inline int DKVideoIDIsValid(const char *vid, size_t len) {
    if (!vid || len < 12 || len > 64) return 0;
    int hasAlpha = 0;
    int hasDigit = 0;
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)vid[i];
        if (isalpha(c)) {
            hasAlpha = 1;
        } else if (isdigit(c)) {
            hasDigit = 1;
        } else if (c != '_' && c != '-') {
            return 0;
        }
    }
    return hasAlpha && hasDigit;
}

// 仅识别抖音声明的 original 标签；不是作者未重编码的证据（如 "original_1080_0"、"original_2160_1" 或 quality_type == 10000）。
static inline int DKVideoGearIsOriginal(const char *gearName, long long qualityType) {
    if (qualityType == 10000) return 1;
    if (!gearName) return 0;
    const char *prefix1 = "original";
    int match1 = 1;
    for (int i = 0; prefix1[i]; i++) {
        if (tolower((unsigned char)gearName[i]) != prefix1[i]) {
            match1 = 0;
            break;
        }
    }
    if (match1 && (gearName[8] == '_' || gearName[8] == '\0')) return 1;

    const char *prefix2 = "origin";
    int match2 = 1;
    for (int i = 0; prefix2[i]; i++) {
        if (tolower((unsigned char)gearName[i]) != prefix2[i]) {
            match2 = 0;
            break;
        }
    }
    if (match2 && (gearName[6] == '_' || gearName[6] == '\0')) return 1;
    return 0;
}

// 从 gearName（如 "adapt_lowest_4_1"、"adapt_lowest_1440_1"、"normal_1080_0"、"origin_4k_0"）提取短边分辨率数值。
static inline long long DKVideoParseGearResolution(const char *gearName) {
    if (!gearName) return 0;
    long long best = 0;
    const char *p = gearName;
    while (*p) {
        if ((p[0] == '4' || p[0] == '2') && (p[1] == 'k' || p[1] == 'K')) {
            long long candidate = (p[0] == '4') ? 2160 : 1440;
            if (candidate > best) best = candidate;
            p += 2;
            continue;
        }
        if (isdigit((unsigned char)*p)) {
            long long val = 0;
            const char *start = p;
            while (isdigit((unsigned char)*p)) {
                if (val < 100000) val = val * 10 + (*p - '0');
                p++;
            }
            size_t digits = (size_t)(p - start);
            if (digits >= 3 && digits <= 4 && val >= 240 && val <= 4320 && val > best) {
                best = val;
            }
            continue;
        }
        p++;
    }
    // 抖音 4K 档命名缩写为 "*_4_1" / "*_4_0"（如 "adapt_lowest_4_1"、"ame_bvc1_adapt_lower_4_1"）。
    if (best == 0) {
        for (const char *q = gearName; *q; q++) {
            if (q[0] == '_' && q[1] == '4' &&
                (q[2] == '\0' || (q[2] == '_' && (q[3] == '0' || q[3] == '1' || q[3] == '2') && q[4] == '\0'))) {
                return 2160;
            }
        }
    }
    return best;
}

// 帧率分档：规避 29/30 整数取整抖动，严格区分 90/120fps 高刷、50/60fps 高帧率与常规 24~30fps。
static inline int DKVideoFpsTier(int fps) {
    if (fps >= 90) return 3;
    if (fps >= 48) return 2;
    return 1;
}

// 播放侧编码优先级：优先 iOS 硬件解码（ByteVC1 HEVC / H.264），同分辨率下避免强制选软解 ByteVC2 导致卡顿发热。
static inline int DKVideoPlaybackIsHardwareCodec(int codec) {
    return (codec == 0 || codec == 1) ? 1 : 0;
}

static inline int DKVideoPlaybackCodecRank(int codec) {
    if (codec == 1) return 3;
    if (codec == 0) return 2;
    if (codec == -1) return 1;
    return 0;
}

// Native ranking uses measurable dimensions first. Labels/CDN names never override
// resolution, frame rate, HDR or bitrate. Codec preference is only a final tie-break.
static inline int DKVideoGearCompareForPlaybackMode(DKVideoGearMetric a, DKVideoGearMetric b,
                                                    DKVideoQualityMode mode) {
    (void)mode;
    if (a.hasValidURL != b.hasValidURL) return a.hasValidURL ? -1 : 1;
    if (a.isDashOnly != b.isDashOnly) return a.isDashOnly ? 1 : -1;
    if (a.area != b.area) return a.area > b.area ? -1 : 1;
    int fpsA = DKVideoFpsTier(a.fps), fpsB = DKVideoFpsTier(b.fps);
    if (fpsA != fpsB) return fpsA > fpsB ? -1 : 1;
    if (a.isHDR != b.isHDR) return a.isHDR ? -1 : 1;
    int hwA = DKVideoPlaybackIsHardwareCodec(a.codec), hwB = DKVideoPlaybackIsHardwareCodec(b.codec);
    if (hwA != hwB) return hwA ? -1 : 1;
    if (a.bitrate != b.bitrate) return a.bitrate > b.bitrate ? -1 : 1;
    int rankA = DKVideoPlaybackCodecRank(a.codec), rankB = DKVideoPlaybackCodecRank(b.codec);
    if (rankA != rankB) return rankA > rankB ? -1 : 1;
    if (a.isColdCDN != b.isColdCDN) return a.isColdCDN ? 1 : -1;
    return 0;
}

static inline int DKVideoGearCompareForPlayback(DKVideoGearMetric a, DKVideoGearMetric b) {
    return DKVideoGearCompareForPlaybackMode(a, b, DKVideoQualityDouyinHighest);
}

// 下载侧相册兼容档位排序（ByteVC2 与单轨 dash 已在上游剔除）：
// - 默认 / 原画直链回退链：分辨率面积降序 -> 高帧率降序 -> HDR -> 码率降序；
// - H264：优先 codec==0，再按分辨率面积降序 -> 高帧率降序 -> 码率降序（无 H264 时自然回退 H265）；
// - H265：优先 codec==1，再按分辨率面积降序 -> 高帧率降序 -> 码率降序（无 H265 时自然回退 H264）。
static inline int DKVideoGearCompareForDownload(DKVideoGearMetric a, DKVideoGearMetric b,
                                                DKDownloadVideoCodecMode mode) {
    if (a.hasValidURL != b.hasValidURL) return a.hasValidURL ? -1 : 1;
    if (a.isDashOnly != b.isDashOnly) return a.isDashOnly ? 1 : -1;
    if (mode == DKDownloadVideoCodecH264) {
        int matchA = (a.codec == 0) ? 1 : 0;
        int matchB = (b.codec == 0) ? 1 : 0;
        if (matchA != matchB) return matchA > matchB ? -1 : 1;
    } else if (mode == DKDownloadVideoCodecH265) {
        int matchA = (a.codec == 1) ? 1 : 0;
        int matchB = (b.codec == 1) ? 1 : 0;
        if (matchA != matchB) return matchA > matchB ? -1 : 1;
    }
    if (a.area != b.area) return a.area > b.area ? -1 : 1;
    int fpsA = DKVideoFpsTier(a.fps);
    int fpsB = DKVideoFpsTier(b.fps);
    if (fpsA != fpsB) return fpsA > fpsB ? -1 : 1;
    if (a.isHDR != b.isHDR) return a.isHDR ? -1 : 1;
    if (a.bitrate != b.bitrate) return a.bitrate > b.bitrate ? -1 : 1;
    return 0;
}

// Actual track evidence. Unknown values never become proof of original quality.
typedef struct {
    int width, height;
    double fps;
    long long bitrate;
    int codec; // 0 AVC, 1 HEVC, other unsupported
    int hdr; // -1 unknown, 0 SDR, 1 HDR
    double duration;
    long long bytes;
    int hasVideo, hasAudio; // -1 unknown
    int measured, complete;
} DKVideoQualityEvidence;

typedef enum {
    DKQualityAccept = 0,
    DKQualityUnverified, DKQualityIncomplete, DKQualityMissingTracks,
    DKQualityUnsupportedCodec, DKQualityUnknownBaseline, DKQualityResolutionLoss,
    DKQualityFrameRateLoss, DKQualityHDRLoss, DKQualityBitrateLoss,
    DKQualityDurationMismatch, DKQualityInvalidFileSize
} DKVideoQualityDecision;

// Refuse tradeoffs rather than guessing cross-codec visual quality. A higher
// resolution does not license lower fps/HDR/bitrate. Only 1000/1001 fps jitter
// and small metadata rounding (2% bitrate) are tolerated.
static inline DKVideoQualityDecision DKVideoQualityEvaluate(DKVideoQualityEvidence c,
                                                            DKVideoQualityEvidence n,
                                                            int requireComplete) {
    if (!c.measured || c.width <= 0 || c.height <= 0 || !isfinite(c.fps) || c.fps <= 0 ||
        !isfinite(c.duration) || c.duration <= 0 || c.bitrate <= 0 || c.hdr < 0)
        return DKQualityUnverified;
    if (requireComplete && !c.complete) return DKQualityIncomplete;
    if (c.hasVideo != 1 || c.hasAudio != 1) return DKQualityMissingTracks;
    if (c.codec != 0 && c.codec != 1) return DKQualityUnsupportedCodec;
    if (n.width <= 0 || n.height <= 0 || !isfinite(n.fps) || n.fps <= 0 ||
        n.bitrate <= 0 || n.hdr < 0 || !isfinite(n.duration) || n.duration <= 0)
        return DKQualityUnknownBaseline;
    int cs = c.width < c.height ? c.width : c.height;
    int cl = c.width > c.height ? c.width : c.height;
    int ns = n.width < n.height ? n.width : n.height;
    int nl = n.width > n.height ? n.width : n.height;
    if (cs < ns || cl < nl) return DKQualityResolutionLoss;
    if (c.fps + fmax(0.06, n.fps * 0.002) < n.fps) return DKQualityFrameRateLoss;
    if (n.hdr == 1 && c.hdr != 1) return DKQualityHDRLoss;
    if ((double)c.bitrate < (double)n.bitrate * 0.98) return DKQualityBitrateLoss;
    if (fabs(c.duration - n.duration) > fmax(0.35, n.duration * 0.005)) return DKQualityDurationMismatch;
    if (c.bytes > 0 && ((double)c.bytes * 8.0 < c.duration * (double)c.bitrate * 0.90))
        return DKQualityInvalidFileSize;
    if (requireComplete && c.bytes <= 0) return DKQualityInvalidFileSize;
    return DKQualityAccept;
}

static inline const char *DKVideoQualityDecisionReason(DKVideoQualityDecision d) {
    switch (d) {
        case DKQualityAccept: return "verified_no_regression";
        case DKQualityUnverified: return "unverified_track_metadata";
        case DKQualityIncomplete: return "file_integrity_unverified";
        case DKQualityMissingTracks: return "missing_audio_or_video";
        case DKQualityUnsupportedCodec: return "unsupported_codec";
        case DKQualityUnknownBaseline: return "native_baseline_incomplete";
        case DKQualityResolutionLoss: return "resolution_regression";
        case DKQualityFrameRateLoss: return "fps_regression";
        case DKQualityHDRLoss: return "hdr_regression";
        case DKQualityBitrateLoss: return "bitrate_regression";
        case DKQualityDurationMismatch: return "duration_mismatch";
        case DKQualityInvalidFileSize: return "invalid_file_size";
    }
    return "unknown_decision";
}

#endif /* DKVideoQualityLogic_h */
