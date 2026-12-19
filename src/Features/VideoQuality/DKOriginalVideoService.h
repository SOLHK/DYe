// Shared original-video & media resolver (https://parse.lxin.us.ci/?url=). Public share links only; no account/session state.
#import <Foundation/Foundation.h>
#import "DKVideoQualityLogic.h"

NS_ASSUME_NONNULL_BEGIN

@interface DKVideoQualityProfile : NSObject <NSCopying>
@property (nonatomic) NSInteger width;
@property (nonatomic) NSInteger height;
@property (nonatomic) double fps;
@property (nonatomic) long long bitrate; // video track bits/s, never aggregate container bitrate
@property (nonatomic) NSInteger codec; // 0 AVC, 1 HEVC, 2 ByteVC2, -1 unknown/unsupported
@property (nonatomic) NSInteger hdr; // -1 unknown, 0 SDR, 1 HDR
@property (nonatomic) double duration;
@property (nonatomic) long long bytes;
@property (nonatomic) NSInteger hasVideo; // -1 unknown, 0 absent, 1 present
@property (nonatomic) NSInteger hasAudio;
@property (nonatomic) long long audioBitrate;
@property (nonatomic, copy) NSString *audioCodecName;
@property (nonatomic) double audioSampleRate;
@property (nonatomic) NSInteger audioChannels;
@property (nonatomic) double audioDuration;
@property (nonatomic, copy, nullable) NSString *colorPrimaries;
@property (nonatomic, copy, nullable) NSString *transferFunction;
@property (nonatomic, copy, nullable) NSString *ycbcrMatrix;
@property (nonatomic, copy, nullable) NSString *colorSpace;
@property (nonatomic, copy, nullable) NSString *pixelFormat;
@property (nonatomic, copy, nullable) NSString *containerFormat;
@property (nonatomic) NSTimeInterval probedAt;
@property (nonatomic) BOOL measured; // actual AVAsset track metadata loaded
@property (nonatomic) BOOL complete; // local file packet scan reached AVAssetReaderStatusCompleted
@property (nonatomic, copy) NSString *codecName;
@property (nonatomic, copy) NSString *transcodeEvidence; // container hints, not a claim of original provenance
- (NSDictionary *)diagnosticFields;
@end

@interface DKOriginalVideoCandidate : NSObject <NSCopying>
@property (nonatomic, copy) NSArray<NSString *> *urls;
@property (nonatomic, copy) NSString *source; // native / third_party
@property (nonatomic, copy) NSString *gearName;
@property (nonatomic, copy) NSString *videoID; // media URI, never the numeric aweme ID
@property (nonatomic, strong) DKVideoQualityProfile *profile;
@property (nonatomic) BOOL separateTracks; // native DASH declarations protect quality but are not muxed downloads
@end

@interface DKOriginalParsedMedia : NSObject <NSCopying>
@property (nonatomic, copy) NSString *author;
@property (nonatomic, copy) NSString *uid;
@property (nonatomic, copy) NSString *signatureText;
@property (nonatomic, copy, nullable) NSString *avatarURL;
@property (nonatomic) long long likeCount;
@property (nonatomic) NSInteger width;
@property (nonatomic) NSInteger height;
@property (nonatomic, copy) NSString *quality;
@property (nonatomic) long long sizeBytes;
@property (nonatomic, copy) NSString *publishTime;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy, nullable) NSString *coverURL;
@property (nonatomic, copy, nullable) NSString *videoURL;
@property (nonatomic, copy) NSArray<NSString *> *imageURLs;
@property (nonatomic, copy) NSArray<NSString *> *liveVideoURLs; // aligned with imageURLs; "" when static image
@property (nonatomic, copy, nullable) NSString *musicTitle;
@property (nonatomic, copy, nullable) NSString *musicAuthor;
@property (nonatomic, copy, nullable) NSString *musicAvatarURL;
@property (nonatomic, copy, nullable) NSString *musicURL;
@property (nonatomic, copy) NSArray<DKOriginalVideoCandidate *> *videoCandidates;
@property (nonatomic, readonly) BOOL isGallery;
@property (nonatomic, readonly) BOOL hasLivePhotos;
@end

@interface DKOriginalVideoResult : NSObject
@property (nonatomic, strong, nullable) DKOriginalVideoCandidate *candidate; // nil => retain native highest
@property (nonatomic, strong, nullable) DKOriginalVideoCandidate *nativeBaseline;
@property (nonatomic, strong, nullable) DKOriginalParsedMedia *parsedMedia;
@property (nonatomic, copy) NSString *reason;
@property (nonatomic) BOOL cacheHit;
@property (nonatomic) NSTimeInterval elapsed;
@end

@interface DKOriginalVideoRequest : NSObject
- (void)cancel; // cancels this consumer; shared request survives other consumers
@end

@interface DKOriginalVideoService : NSObject
+ (instancetype)shared;
// nativeCandidates must be the unmodified native list, best first. Completion on main queue.
- (DKOriginalVideoRequest *)resolveAwemeID:(NSString *)awemeID
                                shareURL:(NSString *)shareURL
                        nativeCandidates:(NSArray<DKOriginalVideoCandidate *> *)nativeCandidates
                                 purpose:(NSString *)purpose
                              completion:(void (^)(DKOriginalVideoResult *result))completion;
// Nonblocking memory lookup, already probed. Caller must compare against current native baseline.
- (nullable DKOriginalVideoCandidate *)cachedCandidateForAwemeID:(NSString *)awemeID;
// Nonblocking read-only cache for complete downloaded file probes (never stores file paths or signed URLs).
- (void)recordCompleteFileProfile:(DKVideoQualityProfile *)profile
                       forAwemeID:(NSString *)awemeID
                           source:(nullable NSString *)source
                         gearName:(nullable NSString *)gearName;
- (nullable NSDictionary *)cachedCompleteFileProbeForAwemeID:(NSString *)awemeID;
- (void)invalidateAwemeID:(NSString *)awemeID;
@end

#ifdef __cplusplus
extern "C" {
#endif
// Only recognized public Douyin video/note/slides share URLs. Drops tracking/query/fragment; ID mismatch => nil.
NSString * _Nullable DKOriginalCanonicalShareURL(NSString * _Nullable shareURL, NSString *awemeID);
// Validates optional quality tier: nil/"" => regular default; origin / 1080p / 720p / 540p / 480p => normalized tier.
NSString * _Nullable DKOriginalNormalizeQualityParam(NSString * _Nullable quality, BOOL * _Nullable validOut);
// Builds fixed-origin https://parse.lxin.us.ci/?url=<encoded>[&quality=<tier>] URL; nil if shareURL or quality invalid.
NSString * _Nullable DKOriginalBuildRequestURLString(NSString *shareURL, NSString * _Nullable quality);
// Actual remote track metadata (bounded timeout) or local packet integrity scan. Completion off main.
DKOriginalVideoRequest *DKOriginalProbeURL(NSURL *URL, BOOL fullFile,
    void (^completion)(DKVideoQualityProfile * _Nullable profile, NSString * _Nullable reason));
// nil means acceptable. Unknown actual evidence, resolution/fps/HDR/bitrate loss => reason.
NSString * _Nullable DKOriginalQualityRejection(DKVideoQualityProfile *candidate,
                                              DKVideoQualityProfile *baseline,
                                              BOOL requireComplete);
void DKVideoQualityLog(NSString *event, NSString * _Nullable awemeID, NSDictionary *fields);
NSString *DKVideoQualityDiagnostics(void);
/// 只读记录/查询最近一次播放器引擎实测观测（按 aweme_id 索引，绝不存签名 URL 或强引用播放器）。
void DKVideoQualityRecordPlayerObservation(NSString * _Nullable awemeID, NSDictionary *observation);
NSDictionary * _Nullable DKVideoQualityLastPlayerObservation(NSString * _Nullable awemeID);
// Validates https://parse.lxin.us.ci/ {code:200,msg,data} schema for video, gallery (图集), LivePhoto (实况图) & music.
DKOriginalParsedMedia * _Nullable DKOriginalParseMediaResponse(NSData *data, NSInteger status,
    NSString *awemeID, NSString * _Nullable * _Nullable reason);
NSArray<DKOriginalVideoCandidate *> *DKOriginalParseResponse(NSData *data, NSInteger status,
    NSString *awemeID, NSString * _Nullable * _Nullable reason);
// Coalesced gallery / LivePhoto / metadata resolution against https://parse.lxin.us.ci/. Completion on main queue.
DKOriginalVideoRequest *DKOriginalResolveParsedMedia(NSString *awemeID, NSString *shareURL,
    NSString * _Nullable quality,
    void (^completion)(DKOriginalParsedMedia * _Nullable media, NSString * _Nullable reason));
#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
