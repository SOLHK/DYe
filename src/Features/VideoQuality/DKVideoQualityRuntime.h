//
//  DKVideoQualityRuntime.h
//  视频播放画质与下载编码运行时辅助：
//  1. NWPathMonitor 非计费 Wi-Fi 检测；
//  2. 线程重入绕过（供内部原始数据读取及媒体保存读取完整原始档位）；
//  3. 下载侧 video_id 校验提取与服务端直链拼装。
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

/// 当前线程绕过播放画质 Hook（供内部读取及 DKMediaResolver 读取完整原始档位）。
void DKVideoQualityBypassBegin(void);
void DKVideoQualityBypassEnd(void);
BOOL DKVideoQualityIsBypassed(void);

/// 校验 video_id 并拼装下载兜底用服务端播放直链；无效返回 nil。
NSString *DKVideoQualityOriginalPlayURLForVideoID(NSString *videoID);

/// 从 AWEURLModel（只读安全 KVC）提取合法 video_id（优先 URI，其次 query video_id 或 URLKey 前缀）。
NSString *DKVideoQualityExtractVideoIDFromURLModel(id urlModel);

/// 从字典形式地址（DKMediaResolver 输出）提取合法 video_id。
NSString *DKVideoQualityExtractVideoIDFromAddrDict(NSDictionary *addr);

#ifdef __cplusplus
}
#endif

#endif /* DKVideoQualityRuntime_h */
