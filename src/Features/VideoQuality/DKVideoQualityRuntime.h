//
//  DKVideoQualityRuntime.h
//  视频播放画质与下载编码运行时辅助：
//  1. NWPathMonitor 非计费 Wi-Fi 检测；
//  2. 线程重入绕过（供内部原始数据读取及媒体保存读取完整原始档位）；
//  3. 作品公开分享链接提取与已核验播放模型构建。
//

#ifndef DKVideoQualityRuntime_h
#define DKVideoQualityRuntime_h

#import <Foundation/Foundation.h>
#import "DKVideoQualityLogic.h"
@class DKOriginalVideoCandidate;

#ifdef __cplusplus
extern "C" {
#endif

/// 启动网络路径监听（幂等，仅初始化一次）。
void DKVideoQualityStartNetworkMonitor(void);
NSString *DKVideoQualityPathStatus(void);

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

/// 延迟预取按模型实例去重，避免调用宿主模型的 hash 或 isEqual:。
NSHashTable *DKVideoQualityCreateDeferredAwemeTable(void);

/// 从当前作品模型取得作品 ID；与视频流 video_id 分开使用。
NSString *DKVideoQualityAwemeID(id aweme);
/// 仅接受模型实际下发的公开分享地址，去除跟踪信息；没有分享证据返回 nil。
NSString *DKVideoQualityPublicShareURL(id aweme);
/// 为已实测候选构建全新的地址/码率/raw bundle，不复制原生流的缓存键或 checksum。
/// 模型不能逐字段验证时返回 nil，由调用方保留原生最高档。
NSDictionary *DKVideoQualityCreatePlaybackBundle(DKOriginalVideoCandidate *candidate, id nativeGear,
                                                 NSString *awemeID, NSString **reason);

/// 从 AWEURLModel（只读安全 KVC）提取合法 video_id（优先 URI，其次 query video_id 或 URLKey 前缀）。
NSString *DKVideoQualityExtractVideoIDFromURLModel(id urlModel);

/// 从字典形式地址（DKMediaResolver 输出）提取合法 video_id。
NSString *DKVideoQualityExtractVideoIDFromAddrDict(NSDictionary *addr);

#ifdef __cplusplus
}
#endif

#endif /* DKVideoQualityRuntime_h */
