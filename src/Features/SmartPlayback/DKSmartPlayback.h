//
//  DKSmartPlayback.h
//  智能播放控制与自动化（Smart Playback）：纯 Foundation 决策引擎、倍速与记忆、
//  三态互斥循环控制、多场景自动翻页、播放进度记忆与诊断（默认不开启新增自动化）。
//

#ifndef DKSmartPlayback_h
#define DKSmartPlayback_h

#import <Foundation/Foundation.h>
#import "DKFeedPagingArbiter.h"
#import "DKSettingsValue.h"

@class UITableView, UIViewController;

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, DKSmartPlaybackSpeedMemoryMode) {
    DKSmartPlaybackSpeedMemoryDefaultOnly = 0, // 仅使用默认倍速
    DKSmartPlaybackSpeedMemoryLastUsed = 1,    // 记忆上次切换倍速
    DKSmartPlaybackSpeedMemoryPerWork = 2,     // 按作品 ID 记忆倍速（有界缓存）
};

/// 循环控制与播完行为：三态严格互斥（加「跟随原生」作为默认安全态）。
typedef NS_ENUM(NSInteger, DKSmartPlaybackEndBehavior) {
    DKSmartPlaybackEndFollowNative = 0,        // 默认：跟随抖音原生，不开启新增自动化
    DKSmartPlaybackEndSingleLoop = 1,          // 单条循环
    DKSmartPlaybackEndStopAtEnd = 2,           // 播放结束停止
    DKSmartPlaybackEndAutoNext = 3,            // 播放结束自动下一条（自动连播/自动翻页）
};

typedef NS_OPTIONS(NSUInteger, DKSmartPlaybackGuardReason) {
    DKSmartPlaybackGuardNone = 0,
    DKSmartPlaybackGuardManualPause = 1 << 0,      // 用户手动暂停
    DKSmartPlaybackGuardUserDragging = 1 << 1,     // 用户正在拖动列表
    DKSmartPlaybackGuardCommentOpen = 1 << 2,      // 评论区展开（含全屏评论）
    DKSmartPlaybackGuardSheetOpen = 1 << 3,        // 分享弹窗/长按面板/系统弹窗展开
    DKSmartPlaybackGuardProgressSliding = 1 << 4,  // 用户正在拖动进度条
    DKSmartPlaybackGuardAudioInterrupted = 1 << 5, // 系统音频中断
    DKSmartPlaybackGuardAppBackgrounded = 1 << 6,  // 应用进入后台/非活跃
    DKSmartPlaybackGuardManualAutoPause = 1 << 7,  // 用户手动暂停自动翻页
    DKSmartPlaybackGuardPageDisappeared = 1 << 8,  // 页面/播放器已切换或销毁
};

typedef NS_ENUM(NSInteger, DKSmartPlaybackEndAction) {
    DKSmartPlaybackEndActionFollowNative = 0,
    DKSmartPlaybackEndActionKeepLooping = 1,
    DKSmartPlaybackEndActionPauseAtEnd = 2,
    DKSmartPlaybackEndActionScheduleAutoNext = 3,
};

@interface DKSmartPlaybackEndDecision : NSObject <NSCopying>
@property (nonatomic, assign) DKSmartPlaybackEndAction action;
@property (nonatomic, strong, nullable) DKFeedPagingTicket *pagingTicket;
@property (nonatomic, assign) NSTimeInterval delaySeconds;
@property (nonatomic, copy) NSString *reason;
@end

@interface DKSmartPlaybackProgressStore : NSObject
- (instancetype)initWithStore:(id<DKSettingsStore>)store;
@property (nonatomic, assign) NSUInteger capacity; // 默认 500，范围 50..5000
@property (nonatomic, assign) NSTimeInterval persistCoalesceInterval; // 合并写盘窗口（秒），默认 1.5s
@property (nonatomic, readonly) uint64_t revision;
@property (nonatomic, readonly) uint64_t persistedRevision;
- (void)recordPosition:(double)positionSeconds
              duration:(double)durationSeconds
            forAwemeID:(nullable NSString *)awemeID
                   now:(NSTimeInterval)now;
- (double)resumePositionForAwemeID:(nullable NSString *)awemeID duration:(double)durationSeconds;
- (void)clearPositionForAwemeID:(nullable NSString *)awemeID;
- (NSUInteger)count;
// 切换作品只排队写最新快照。退后台、清空和显式保存仍使用同步 flush。
- (void)requestFlush;
- (void)flush;
- (void)clearAll;
@end

@interface DKSmartPlaybackEngine : NSObject

+ (instancetype)shared;
- (instancetype)initWithStore:(id<DKSettingsStore>)store;

@property (nonatomic, readonly) id<DKSettingsStore> store;
@property (nonatomic, readonly) DKSmartPlaybackProgressStore *progressStore;
@property (nonatomic, readonly) NSUInteger configVersion;

/// 运行时探测到的播放器真实能力（未验证前保持保守默认）。
@property (nonatomic, assign) BOOL speedControlVerified;
@property (nonatomic, assign) BOOL seekCapabilityVerified;
@property (nonatomic, assign) double minSupportedSpeed; // 配置下限 0.25
@property (nonatomic, assign) double maxSupportedSpeed; // 配置上限 10，不能代表设备已实测
@property (nonatomic, copy) NSString *verifiedSpeedSelector;
@property (nonatomic, copy) NSString *verifiedSeekSelector;

/// 本次会话手动暂停/继续自动翻页状态（不持久化）。
@property (nonatomic, assign) BOOL manualAutoScrollPaused;

- (BOOL)isEnabled;
- (double)defaultSpeed;
- (double)pressSpeedForAwemeID:(nullable NSString *)workID manualRate:(double)manualRate;
- (BOOL)keepsPausedOnReturn;
- (BOOL)allowsSegments;
- (nullable NSArray<NSNumber *> *)segmentForWork:(NSString *)workID;
- (void)saveSegmentFrom:(double)a to:(double)b work:(NSString *)workID;
- (void)clearSegments;
- (BOOL)automaticallyAppliesSavedSpeed;
- (DKSmartPlaybackSpeedMemoryMode)speedMemoryMode;
- (BOOL)isQuickSpeedMenuEnabled;
- (DKSmartPlaybackEndBehavior)endBehavior;
- (BOOL)isAutoScrollSceneEnabled:(DKSmartFeedScene)scene;
- (NSTimeInterval)autoScrollDelaySeconds;
- (BOOL)isProgressMemoryEnabled;
- (NSUInteger)progressMemoryCapacity;

/// 标准倍速预设：0.25 至 2 每档 0.25，之后每档 0.5 至 10。
+ (NSArray<NSNumber *> *)standardSpeedPresets;

/// 按当前配置与记忆模式计算该作品应使用的真实倍速（关闭时恒为 1.0x）。
- (double)targetSpeedForAwemeID:(nullable NSString *)awemeID;

/// 记录用户主动切换的倍速，并按记忆模式持久化。
- (double)applyUserSelectedSpeed:(double)requestedSpeed forAwemeID:(nullable NSString *)awemeID;

/// 校验并钳制倍速到配置区间。
- (double)clampSpeed:(double)speed;

/// 播放结束回调核心决策：严格保证循环三态互斥、直播/图文例外、守护中断与翻页仲裁互斥。
- (DKSmartPlaybackEndDecision *)evaluatePlaybackEndedForAwemeID:(nullable NSString *)awemeID
                                                          scene:(DKSmartFeedScene)scene
                                                         isLive:(BOOL)isLive
                                                        isPhoto:(BOOL)isPhoto
                                                  isSpecialCard:(BOOL)isSpecialCard
                                                   activeGuards:(DKSmartPlaybackGuardReason)guards
                                                        arbiter:(DKFeedPagingArbiter *)arbiter;

/// 判断在当前守护状态下是否允许自动起播（手动暂停时恒返回 NO）。
- (BOOL)shouldAllowAutoStartWithGuards:(DKSmartPlaybackGuardReason)guards;

/// 记录播放进度（仅具备稳定 awemeID 且开关开启时写入，完播自动清除）。
- (void)observeProgressForAwemeID:(nullable NSString *)awemeID
                   elapsedSeconds:(double)elapsed
                     totalSeconds:(double)total
                              now:(NSTimeInterval)now;

/// 完播时清除对应作品进度记忆。
- (void)markCompletedAwemeID:(nullable NSString *)awemeID;

/// 主动将挂起的异步进度记忆立即落盘（切作品/退后台/结束时调用）。
- (void)flushProgressStore;

/// 仅在开关开启、具备稳定 awemeID 且 seek 能力已验证时返回可恢复位置（秒）；否则安全返回 0。
- (double)safeResumePositionForAwemeID:(nullable NSString *)awemeID duration:(double)durationSeconds;

- (void)invalidateConfiguration;
- (void)resetAllSettings;
- (NSString *)diagnosticsSummary;

@end

#ifdef __cplusplus
extern "C" {
#endif

extern NSString *const DKSmartPlaybackSettingsKey;
extern NSString *const DKSmartPlaybackEnabledKey;
extern NSString *const DKSmartPlaybackAutoApplySpeedKey;
extern NSString *const DKSmartPlaybackDefaultSpeedX100Key;      // 整数：25..1000（100 = 1.0x）
extern NSString *const DKSmartPlaybackSpeedMemoryModeKey;       // 0 默认 / 1 上次 / 2 按作品
extern NSString *const DKSmartPlaybackLastSpeedX100Key;         // 记忆的上次倍速（x100）
extern NSString *const DKSmartPlaybackQuickSpeedMenuKey;        // 长按菜单快捷倍速入口开关
extern NSString *const DKSmartPlaybackEndBehaviorKey;           // 0 跟随原生 / 1 单条循环 / 2 播完停止 / 3 自动下一条
extern NSString *const DKSmartPlaybackAutoScrollDelayTenthsKey; // 0..100（单位 0.1 秒，默认 5 = 0.5s）
extern NSString *const DKSmartPlaybackScenePrefix;              // 前缀 + sceneID -> BOOL (默认全部 0)
extern NSString *const DKSmartPlaybackProgressEnabledKey;       // 播放进度记忆开关（默认 0）
extern NSString *const DKSmartPlaybackProgressCapacityKey;      // 进度记忆上限（默认 500）
extern NSString *const DKSmartPlaybackProgressStorageKey;       // 纯本地进度记录，不随备份上传

extern NSString *const DKPBPressModeKey;
extern NSString *const DKPBPressRateKey;
extern NSString *const DKPBKeepPausedKey;
extern NSString *const DKPBSegmentsKey;
extern NSString *const DKPBRememberSegmentsKey;
NSString *DKPBRateText(double rate);
double DKPBParseSpeed(NSString * _Nullable text);
double DKPBParseTime(NSString * _Nullable text);
BOOL DKPBBlocksPaging(NSString * _Nullable workID);
void DKPBUserPlay(UIViewController * _Nullable page);
BOOL DKPBReturnHeldOnPage(UIViewController * _Nullable page);
void DKPBWillDisplayWork(UIViewController *page);
void DKPBResetSegments(void);
void DKPBRefreshOptions(void);
NSArray<DKSettingsValue *> *DKSmartPlaybackBackupValues(void);
NSString *DKSmartPlaybackSceneKey(DKSmartFeedScene scene);
NSString *DKSmartPlaybackEndBehaviorTitle(DKSmartPlaybackEndBehavior behavior);
NSString *DKSmartPlaybackDiagnostics(void);
void DKSmartPlaybackRefreshCurrentPlayer(void);
void DKNativeAutoPlayPreferencesDidChange(void);
void DKNativeAutoPlayFeedDidAppear(UITableView * _Nullable table);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END

#endif /* DKSmartPlayback_h */
