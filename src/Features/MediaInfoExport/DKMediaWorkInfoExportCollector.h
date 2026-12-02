//
//  DKMediaWorkInfoExportCollector.h
//  从抖音实时作品模型与已有只读缓存收集作品数据与媒体技术参数（绝不触发额外下载或网络请求）。
//

#ifndef DKMediaWorkInfoExportCollector_h
#define DKMediaWorkInfoExportCollector_h

#import <Foundation/Foundation.h>
#import "DKMediaWorkInfoExport.h"

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

/// 从 AWEAwemeModel 只读提取作品公开元数据与统计。
DKWorkInfoRecord * _Nullable DKMediaWorkInfoCollectWork(id _Nullable aweme);

/// 从 AWEAwemeModel + DKMediaResolver + 已有播放器/文件探测只读缓存提取媒体技术参数（零网络请求）。
DKMediaInfoRecord * _Nullable DKMediaWorkInfoCollectMedia(id _Nullable aweme);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END

#endif /* DKMediaWorkInfoExportCollector_h */
