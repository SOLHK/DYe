//
//  DKVideoQualityLogic.h
//  视频默认播放画质与下载视频编码格式的纯 C 核心决策、校验与排序规则（无 UIKit/Foundation 依赖，便于跨平台单测）。
//

#ifndef DKVideoQualityLogic_h
#define DKVideoQualityLogic_h

#include <stddef.h>
#include <stdint.h>
#include <ctype.h>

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

// 校验探测到的前 12+ 字节是否为合法 ISO-BMFF MP4 头（剔除 HTML/JSON/403 错页）。
static inline int DKVideoIsValidMP4Header(const unsigned char *bytes, size_t len) {
    if (!bytes || len < 12) return 0;
    if (bytes[4] != 'f' || bytes[5] != 't' || bytes[6] != 'y' || bytes[7] != 'p') return 0;
    uint32_t boxSize = ((uint32_t)bytes[0] << 24) | ((uint32_t)bytes[1] << 16)
                     | ((uint32_t)bytes[2] << 8)  | (uint32_t)bytes[3];
    return boxSize >= 12 && boxSize <= 4096;
}

// 校验原画直链返回的文件总大小是否合理：
// 1. 低于 32KB 视为异常/空壳响应直接拒绝；
// 2. 若已知抖音最高档字节数且直链反而不到最高档的 65%，说明服务端降档了，回退抖音最高档避免反向降画质。
static inline int DKVideoOriginalSizeAcceptable(long long directBytes, long long bestGearBytes) {
    if (directBytes > 0 && directBytes < 32768LL) return 0;
    if (directBytes > 0 && bestGearBytes > 0) {
        if (directBytes < (bestGearBytes * 65LL) / 100LL) return 0;
    }
    return 1;
}

// 从 gearName（如 "normal_1080_0"、"adapt_lowest_720_1"、"lower_540_0"、"4k_2160_0"）提取分辨率档位数值。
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
    return best;
}

// 播放侧编码优先级：优先 iOS 硬件解码（ByteVC1 HEVC / H.264），同分辨率下避免强制选软解 ByteVC2 导致卡顿发热。
static inline int DKVideoPlaybackIsHardwareCodec(int codec) {
    return (codec == 0 || codec == 1) ? 1 : 0;
}

static inline int DKVideoPlaybackCodecRank(int codec) {
    if (codec == 1) return 3;
    if (codec == 0) return 2;
    if (codec == 2) return 1;
    return 0;
}

// 返回 <0 表示 a 优于 b（排在前面），>0 表示 b 优于 a，0 表示等价。
static inline int DKVideoGearCompareForPlayback(DKVideoGearMetric a, DKVideoGearMetric b) {
    if (a.hasValidURL != b.hasValidURL) return a.hasValidURL ? -1 : 1;
    if (a.area != b.area) return a.area > b.area ? -1 : 1;
    int hwA = DKVideoPlaybackIsHardwareCodec(a.codec);
    int hwB = DKVideoPlaybackIsHardwareCodec(b.codec);
    if (hwA != hwB) return hwA ? -1 : 1;
    if (a.bitrate != b.bitrate) return a.bitrate > b.bitrate ? -1 : 1;
    int rankA = DKVideoPlaybackCodecRank(a.codec);
    int rankB = DKVideoPlaybackCodecRank(b.codec);
    if (rankA != rankB) return rankA > rankB ? -1 : 1;
    return 0;
}

// 下载侧相册兼容档位排序（ByteVC2 已在上游剔除）：
// - 默认 / 原画直链回退链：按分辨率面积降序 → 码率降序；
// - H264：优先 codec==0，再按分辨率面积降序 → 码率降序（无 H264 时自然回退 H265）；
// - H265：优先 codec==1，再按分辨率面积降序 → 码率降序（无 H265 时自然回退 H264）。
static inline int DKVideoGearCompareForDownload(DKVideoGearMetric a, DKVideoGearMetric b,
                                                DKDownloadVideoCodecMode mode) {
    if (a.hasValidURL != b.hasValidURL) return a.hasValidURL ? -1 : 1;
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
    if (a.bitrate != b.bitrate) return a.bitrate > b.bitrate ? -1 : 1;
    return 0;
}

#endif /* DKVideoQualityLogic_h */
