// 媒体保存单元：一次保存里的一项内容及其候选下载地址。
#ifndef DKMediaSaveItem_h
#define DKMediaSaveItem_h

#import <Foundation/Foundation.h>
@class DKVideoQualityProfile, DKOriginalVideoCandidate;

typedef NS_ENUM(NSInteger, DKMediaKind) {
    DKMediaKindVideo,
    DKMediaKindImage,
    DKMediaKindLivePhoto,
    DKMediaKindAnimated,
    DKMediaKindAudio,
};

// 一个候选：同一份内容的若干镜像地址，按顺序重试。tag 描述编码或模板，供诊断显示。
@interface DKMediaCandidate : NSObject
@property (nonatomic, copy) NSArray<NSString *> *urls;
@property (nonatomic, copy) NSString *tag;
@property (nonatomic, copy) NSString *source;
@property (nonatomic, copy) NSString *awemeID;
@property (nonatomic, copy) NSString *downloadFallbackReason;
// 未测量的原生声明仅供排序；下载后必须读取实际轨道重新验证。
@property (nonatomic, strong) DKVideoQualityProfile *qualityProfile;
@property (nonatomic, assign) long long declaredArea; // 排序提示，绝不作为实际测量
+ (instancetype)candidateWithURLs:(NSArray<NSString *> *)urls tag:(NSString *)tag;
@end

@interface DKMediaSaveItem : NSObject
@property (nonatomic, assign) DKMediaKind kind;
// 视频、图片、动图、音频的地址；实况的照片地址。按优先级排列。
@property (nonatomic, copy) NSArray<DKMediaCandidate *> *primary;
// 实况的视频地址。
@property (nonatomic, copy) NSArray<DKMediaCandidate *> *paired;
// 视频缺音轨时补用的背景音乐地址。
@property (nonatomic, copy) NSArray<DKMediaCandidate *> *music;
@property (nonatomic, copy) NSString *awemeID;
@property (nonatomic, copy) NSString *shareURL;
@property (nonatomic, assign) NSInteger albumIndex;
@property (nonatomic, assign) BOOL originalRequested;
@property (nonatomic, copy) NSArray<DKOriginalVideoCandidate *> *nativeCandidates;
@property (nonatomic, strong) DKVideoQualityProfile *nativeQualityFloor;
@property (nonatomic, copy) NSString *originalFallbackReason;
+ (instancetype)itemWithKind:(DKMediaKind)kind primary:(NSArray<DKMediaCandidate *> *)primary;
@end

#ifdef __cplusplus
extern "C" {
#endif

NSString *DKMediaKindName(DKMediaKind kind);

#ifdef __cplusplus
}
#endif

#endif
