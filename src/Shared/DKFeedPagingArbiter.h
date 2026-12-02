//
//  DKFeedPagingArbiter.h
//  跨模块共享的作品流场景识别与翻页会话仲裁（纯 Foundation，可独立单测）。
//  负责协调智能内容过滤（自动跳过）与智能播放控制（自动下一条/自动翻页）：
//  同一作品会话只允许一个待执行翻页任务，用户操作最高优先，防递归、防重复、支持最大连续跳过上限与末尾安全停止。
//

#ifndef DKFeedPagingArbiter_h
#define DKFeedPagingArbiter_h

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, DKSmartFeedScene) {
    DKSmartFeedSceneUnknown = 0,
    DKSmartFeedSceneRecommend = 1,  // 首页推荐 (homepage_hot)
    DKSmartFeedSceneFollowing = 2,  // 关注流 (homepage_follow)
    DKSmartFeedSceneSearch = 3,     // 搜索结果流 (general_search / search_result)
    DKSmartFeedSceneProfile = 4,    // 个人主页作品流 (personal_homepage / others_homepage)
    DKSmartFeedSceneFriends = 5,    // 朋友页作品流 (homepage_familiar)
    DKSmartFeedSceneDetail = 6,     // 作品详情流 (合集/聊天/其他详情)
};

typedef NS_ENUM(NSInteger, DKFeedPagingSource) {
    DKFeedPagingSourceNone = 0,
    DKFeedPagingSourceFilterAutoSkip = 1,
    DKFeedPagingSourcePlaybackAutoNext = 2,
};

typedef NS_ENUM(NSInteger, DKFeedPagingStopReason) {
    DKFeedPagingStopReasonNone = 0,
    DKFeedPagingStopReasonDisabled,
    DKFeedPagingStopReasonUserCancelled,
    DKFeedPagingStopReasonInFlight,
    DKFeedPagingStopReasonDuplicate,
    DKFeedPagingStopReasonMaxConsecutiveSkips,
    DKFeedPagingStopReasonStaleSession,
    DKFeedPagingStopReasonStaleGeneration,
    DKFeedPagingStopReasonEndOfFeed,
    DKFeedPagingStopReasonGuardBlocked,
    DKFeedPagingStopReasonSupersededByFilter,
    DKFeedPagingStopReasonNoNextTarget,
};

@interface DKFeedPagingTicket : NSObject <NSCopying>
@property (nonatomic, readonly) NSUInteger sessionID;
@property (nonatomic, readonly) NSUInteger generation;
@property (nonatomic, copy, readonly) NSString *awemeID;
@property (nonatomic, readonly) DKFeedPagingSource source;
@property (nonatomic, readonly) DKSmartFeedScene scene;
@property (nonatomic, readonly) NSTimeInterval delaySeconds;
@property (nonatomic, readonly) NSTimeInterval scheduledAt;
@end

@interface DKFeedPagingArbiter : NSObject

+ (instancetype)shared;

@property (nonatomic, readonly) NSUInteger currentSessionID;
@property (nonatomic, readonly) NSUInteger currentGeneration;
@property (nonatomic, copy, readonly, nullable) NSString *currentAwemeID;
@property (nonatomic, readonly) DKSmartFeedScene currentScene;
@property (nonatomic, readonly) NSUInteger consecutiveSkipCount;
@property (nonatomic, assign) NSUInteger maxConsecutiveSkips; // 默认 5，最小 1，最大 20
@property (nonatomic, readonly) BOOL inFlight;
@property (nonatomic, readonly, nullable) DKFeedPagingTicket *pendingTicket;
@property (nonatomic, readonly) DKFeedPagingStopReason lastStopReason;

/// 切换或进入一个作品展示会话；kept=YES 表示该作品未被过滤（重置连续跳过计数）。
- (NSUInteger)beginWorkSessionWithAwemeID:(nullable NSString *)awemeID
                                    scene:(DKSmartFeedScene)scene
                                     kept:(BOOL)kept;

/// 标记当前会话作品保留（重置连续跳过计数）。
- (void)markCurrentWorkKept;

/// 取消待执行任务并递增 generation；reset=YES 时同步清零连续跳过计数。
- (void)cancelPendingWithReason:(DKFeedPagingStopReason)reason resetConsecutiveSkips:(BOOL)reset;

/// 仅当当前待执行任务与 ticket 的 (sessionID, generation, awemeID, source) 完全匹配时才取消，
/// 避免旧页延迟回调误取消已切到新页后排队的翻页任务。
- (BOOL)cancelTicketIfMatching:(nullable DKFeedPagingTicket *)ticket
                        reason:(DKFeedPagingStopReason)reason
         resetConsecutiveSkips:(BOOL)reset;

/// 仅按来源（及可选 awemeID）取消待执行任务，避免单条循环/播完停止等播放策略误取消智能过滤自动跳过任务。
- (BOOL)cancelPendingForSource:(DKFeedPagingSource)source
                       awemeID:(nullable NSString *)awemeID
                        reason:(DKFeedPagingStopReason)reason
         resetConsecutiveSkips:(BOOL)reset;

/// 用户发生主动滑动、点击暂停、展开评论/弹窗等交互时立即取消待执行翻页并清零连续跳过计数。
- (void)notifyUserInteraction;

/// 页面消失、切换 Tab 或控制器销毁时失效全部旧任务。
- (void)notifyPageDisappeared;

/// 申请一个翻页任务；同一会话只允许一个任务，FilterAutoSkip 优先于 PlaybackAutoNext。
- (nullable DKFeedPagingTicket *)requestPagingForAwemeID:(NSString *)awemeID
                                                   scene:(DKSmartFeedScene)scene
                                                  source:(DKFeedPagingSource)source
                                                   delay:(NSTimeInterval)delay
                                               outReason:(nullable DKFeedPagingStopReason *)outReason;

/// 在延迟到期真正触发翻页前执行二次校验（session/generation/awemeID/防重入/末尾越界检查）。
/// totalRows < 0 或 currentRow < 0 表示调用方无法提供行号（仅做会话/状态校验）。
- (BOOL)beginExecutionForTicket:(DKFeedPagingTicket *)ticket
                     currentRow:(NSInteger)currentRow
                      totalRows:(NSInteger)totalRows
                      outReason:(nullable DKFeedPagingStopReason *)outReason;

/// 翻页触发结束时释放 inFlight 锁。
- (void)finishExecutionSuccess:(BOOL)success;

/// 重置全部状态（主要用于测试或总开关关闭恢复）。
- (void)reset;

@end

#ifdef __cplusplus
extern "C" {
#endif

NSArray<NSNumber *> *DKSmartFeedSupportedScenes(void);
NSString *DKSmartFeedSceneID(DKSmartFeedScene scene);
NSString *DKSmartFeedSceneTitle(DKSmartFeedScene scene);
NSString *DKFeedPagingStopReasonName(DKFeedPagingStopReason reason);

/// 根据真实宿主来源字符串与控制器层次归类场景；未确认来源返回 DKSmartFeedSceneUnknown。
DKSmartFeedScene DKSmartFeedSceneClassify(NSString * _Nullable referString,
                                          NSString * _Nullable controllerClassName,
                                          BOOL isFamiliarAncestor,
                                          BOOL isDetailAncestor,
                                          BOOL isProfileContext);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END

#endif /* DKFeedPagingArbiter_h */
