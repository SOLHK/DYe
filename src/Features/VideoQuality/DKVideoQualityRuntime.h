//
//  DKVideoQualityRuntime.h
//  视频播放画质与下载编码运行时辅助：NWPathMonitor 非计费 Wi-Fi 检测、线程重入绕过、video_id 解析与原画直链构造。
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

#ifdef __cplusplus
}
#endif

#endif /* DKVideoQualityRuntime_h */
