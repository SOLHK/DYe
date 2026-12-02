//
//  DKMediaWorkInfoExport.h
//  复制视频信息（媒体技术参数）与复制作品数据（作品元数据及统计）核心序列化器（纯 Foundation）。
//  严格区分服务端模型声明、实际播放器观测、远端轨道实测与完整下载文件检测来源；
//  缺失字段明确输出 null，严格剔除 Cookie/Token/设备标识/沙盒路径/带签名播放 URL。
//

#ifndef DKMediaWorkInfoExport_h
#define DKMediaWorkInfoExport_h

#import <Foundation/Foundation.h>
#import "DKOriginalVideoService.h"
#import "DKSettingsValue.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, DKMediaWorkInfoScope) {
    DKMediaWorkInfoScopeVideoInfoOnly = 0, // 仅视频媒体技术信息
    DKMediaWorkInfoScopeWorkDataOnly = 1,  // 仅作品元数据及统计
    DKMediaWorkInfoScopeFullInfo = 2,      // 完整信息（合并 work + media）
};

typedef NS_ENUM(NSInteger, DKMediaWorkInfoFormat) {
    DKMediaWorkInfoFormatPlainText = 0,    // 纯文本
    DKMediaWorkInfoFormatJSON = 1,         // 合法 JSON (schema_version: 1)
};

@interface DKWorkInfoRecord : NSObject <NSCopying>
@property (nonatomic, copy, nullable) NSString *awemeID;         // 强制字符串，防精度损失
@property (nonatomic, copy, nullable) NSString *shareURL;        // 仅允许规范化公开分享链接
@property (nonatomic, copy, nullable) NSString *descriptionText;
@property (nonatomic, strong, nullable) NSNumber *createTimeUnix; // 秒级 Unix 时间戳
@property (nonatomic, copy, nullable) NSString *workType;        // video / photo / live / article / unknown
@property (nonatomic, copy, nullable) NSString *authorNickname;
@property (nonatomic, copy, nullable) NSString *authorUID;
@property (nonatomic, copy, nullable) NSString *authorSecUID;
@property (nonatomic, copy, nullable) NSString *authorUniqueID;
@property (nonatomic, strong, nullable) NSNumber *durationMs;
@property (nonatomic, strong, nullable) NSNumber *playCount;     // 仅可信正值，不可信/未下发为 nil
@property (nonatomic, strong, nullable) NSNumber *diggCount;
@property (nonatomic, strong, nullable) NSNumber *commentCount;
@property (nonatomic, strong, nullable) NSNumber *collectCount;
@property (nonatomic, strong, nullable) NSNumber *shareCount;
@property (nonatomic, copy) NSArray<NSString *> *hashtags;
@property (nonatomic, copy, nullable) NSString *musicTitle;
@property (nonatomic, copy, nullable) NSString *musicAuthor;
@property (nonatomic, copy, nullable) NSString *mixID;
@property (nonatomic, copy, nullable) NSString *mixName;
@property (nonatomic, strong, nullable) NSNumber *mixCurrentEpisode;
@property (nonatomic, strong, nullable) NSNumber *mixTotalEpisode;
@end

@interface DKMediaInfoRecord : NSObject <NSCopying>
@property (nonatomic, copy, nullable) NSString *awemeID;
@property (nonatomic, copy, nullable) NSString *videoID;
@property (nonatomic, copy, nullable) NSString *declaredSourceType; // native / native_dash / third_party / unknown
@property (nonatomic, copy, nullable) NSString *declaredGearName;
@property (nonatomic, copy, nullable) NSString *declaredContainerFormat;
@property (nonatomic, strong, nullable) DKVideoQualityProfile *declaredProfile;

/// 实际播放器引擎观测快照（来自 DKVideoQualityLastPlayerObservation，不含签名 URL）。
@property (nonatomic, copy, nullable) NSDictionary *playerObservation;

/// 已有远端轨道实测候选（来自 DKOriginalVideoService 缓存，绝不为复制触发网络请求）。
@property (nonatomic, strong, nullable) DKOriginalVideoCandidate *remoteProbedCandidate;

/// 已有完整下载文件实测快照（来自 DKOriginalVideoService completeFileProbes 缓存）。
@property (nonatomic, copy, nullable) NSDictionary *completeFileProbe;

@property (nonatomic, assign) NSTimeInterval collectedAt;
@end

#ifdef __cplusplus
extern "C" {
#endif

extern NSString *const DKMediaInfoExportSettingsKey;
extern NSString *const DKMediaInfoExportFormatKey;     // 0 纯文本 / 1 JSON
extern NSString *const DKMediaInfoExportVideoEntryKey; // 长按面板「复制视频信息」开关
extern NSString *const DKMediaInfoExportWorkEntryKey;  // 长按面板「复制作品数据」开关
extern NSString *const DKMediaInfoExportFullEntryKey;  // 长按面板「复制完整信息」开关

NSArray<DKSettingsValue *> *DKMediaInfoExportBackupValues(void);
DKMediaWorkInfoFormat DKMediaInfoExportConfiguredFormat(id<DKSettingsStore> _Nullable store);

/// 构建严格清洗后的结构化字典（按 scope 隔离模块，缺失字段用 NSNull.null）。
NSDictionary *DKMediaWorkInfoBuildPayload(DKWorkInfoRecord * _Nullable work,
                                          DKMediaInfoRecord * _Nullable media,
                                          DKMediaWorkInfoScope scope);

/// 递归清洗敏感键与敏感值（Cookie、Authorization、Token、设备标识、沙盒路径、带签名播放 URL）。
id DKMediaWorkInfoSanitizeObject(id _Nullable object, NSString * _Nullable keyHint);

/// 校验字符串是否包含敏感信息（用于审计与单测）。
BOOL DKMediaWorkInfoContainsSensitiveLeak(NSString *text);

/// 序列化为纯文本或合法 JSON 字符串。
NSString * _Nullable DKMediaWorkInfoRender(DKWorkInfoRecord * _Nullable work,
                                           DKMediaInfoRecord * _Nullable media,
                                           DKMediaWorkInfoScope scope,
                                           DKMediaWorkInfoFormat format);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END

#endif /* DKMediaWorkInfoExport_h */
