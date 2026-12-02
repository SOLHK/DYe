//
//  DKSmartFeedFilterModel.h
//  从抖音真实作品模型安全提取智能内容过滤快照与作者稳定身份（ABI 签名校验，只读）。
//

#ifndef DKSmartFeedFilterModel_h
#define DKSmartFeedFilterModel_h

#import <Foundation/Foundation.h>
#import "DKSmartFeedFilter.h"

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

/// 安全提取作者稳定身份（uid / secUid）与展示昵称；不修改宿主模型。
void DKSmartFeedExtractAuthorIdentity(id _Nullable aweme,
                                      NSString * _Nullable * _Nullable uidOut,
                                      NSString * _Nullable * _Nullable secUIDOut,
                                      NSString * _Nullable * _Nullable nicknameOut);

/// 从 AWEAwemeModel 构建只读不可变过滤快照；读取视频元数据自动绕过原画质 Hook。
DKSmartFeedWorkSnapshot * _Nullable DKSmartFeedSnapshotFromAweme(id _Nullable aweme, DKSmartFeedScene scene);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END

#endif /* DKSmartFeedFilterModel_h */
