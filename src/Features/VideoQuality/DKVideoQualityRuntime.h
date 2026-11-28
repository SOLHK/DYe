//
//  DKVideoQualityRuntime.h
//  视频播放画质与下载编码运行时辅助：
//  1. NWPathMonitor 非计费 Wi-Fi 检测；
//  2. 线程重入绕过（供媒体保存读取完整原始档位）；
//  3. 异步非阻塞 302 原画直链预解析、MP4 头与大小校验及失败/卡顿熔断缓存。
//

#ifndef DKVideoQualityRuntime_h
#define DKVideoQualityRuntime_h

#import <Foundation/Foundation.h>
#import "DKVideoQualityLogic.h"

#ifdef __cplusplus
extern "C" {
#endif

/// 启动网络路径监听（幂等，仅初始化一次）。
void DKVideoQualityStartNetworkMonitor(void);

/// 当前网络是否为非计费 Wi-Fi（已连接 Wi-Fi 且非 isExpensive、非 isConstrained）。
BOOL DKVideoQualityIsUnmeteredWiFi(void);

/// 设置项读取。
DKVideoQualityMode DKVideoQualityConfiguredMode(void);
BOOL DKVideoQualityWifiOnlyEnabled(void);
DKVideoQualityMode DKVideoQualityEffectiveMode(void);
DKDownloadVideoCodecMode DKDownloadVideoCodecConfiguredMode(void);

/// 当前线程绕过播放画质 Hook（供 DKMediaResolver 读取完整原始 bitrateModels / playURL / h264URL）。
void DKVideoQualityBypassBegin(void);
void DKVideoQualityBypassEnd(void);
BOOL DKVideoQualityIsBypassed(void);

/// 校验 video_id 并拼装服务端原画播放直链；无效返回 nil。
NSString *DKVideoQualityOriginalPlayURLForVideoID(NSString *videoID);

/// 从 AWEURLModel（只读安全 KVC）提取合法 video_id（优先 URI，其次 URLKey 前缀或 query video_id）。
NSString *DKVideoQualityExtractVideoIDFromURLModel(id urlModel);

/// 从字典形式地址（DKMediaResolver 输出）提取合法 video_id。
NSString *DKVideoQualityExtractVideoIDFromAddrDict(NSDictionary *addr);

/// 非阻塞查询并按需触发后台 4KB Range 302 预解析：
/// - 若已验证可用且未过期，立即返回最终解析后的直链 URL（并可选输出实际总字节数）；
/// - 若仍在探测中或已失败/熔断，立即返回 nil（调用方零等待走抖音最高档热节点 CDN，绝不卡顿）。
NSString *DKVideoQualityLookupOrProbeOriginalURL(NSString *videoID, long long bestGearBytes, long long *outTotalBytes);

/// 仅查询当前内存缓存中已就绪且未熔断的原画直链（不触发新探测）。
NSString *DKVideoQualityCachedOriginalURL(NSString *videoID, long long *outTotalBytes);

/// 将指定 video_id 标记为原画直链失败/卡顿熔断（默认 10 分钟内自动回退抖音最高档热节点）。
void DKVideoQualityMarkOriginalFailed(NSString *videoID);

#ifdef __cplusplus
}
#endif

#endif /* DKVideoQualityRuntime_h */
