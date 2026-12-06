//
//  DKContextSearchPolicy.h
//  DYKiller / Dye
//
//  全局上下文搜索策略（纯 C11 可单测逻辑）：
//   - 页面上下文类型定义（严禁仅依赖 Tab 序号，综合可见控制器、导航栈、业务类型、Modal 与转场态判定）
//   - 3 级路由优先级决策（页面原生入口 → 业务模块搜索路由 → 全局兜底）
//   - 防重入、防转场冲突与连续点击去抖状态机
//

#ifndef DKContextSearchPolicy_h
#define DKContextSearchPolicy_h

#include <math.h>
#include <stddef.h>
#include <string.h>

typedef enum {
    DKSearchContextUnknown = 0,
    DKSearchContextHomeDoubleColumn = 1, // INS Home 原生双列图文/经验频道
    DKSearchContextReels = 2,            // 单列推荐/好友视频流
    DKSearchContextFollow = 3,           // 关注流
    DKSearchContextMessages = 4,         // 消息页（Direct）
    DKSearchContextSelfProfile = 5,      // 自己的主页
    DKSearchContextOtherProfile = 6,     // 他人主页（作者主页）
    DKSearchContextShowcaseMall = 7,     // 商品橱窗 / 商城页
    DKSearchContextGeneric = 8,          // 其他业务页
} DKSearchPageContext;

typedef enum {
    DKSearchRouteTierNone = 0,
    DKSearchRouteTierNativeEntrance = 1, // 1. 当前页面真实原生搜索入口（按钮/搜索栏/组件）
    DKSearchRouteTierModuleRoute = 2,    // 2. 当前业务模块原生搜索 selector / 模块路由
    DKSearchRouteTierGlobalFallback = 3, // 3. 抖音全局搜索兜底
} DKSearchRouteTier;

typedef struct {
    int hasActiveModalSearch;        // 当前顶层已经是搜索页（AWESearchViewController）
    int isTransitioning;             // 当前导航控制器或根视图正在转场
    int hasBlockingModal;            // 存在非搜索业务 Modal（如支付/发布/系统弹窗）正在呈现或关闭
    int hasDoubleColumnFeed;         // 当前最上层可见控制器属于原生双列图文/经验/精选瀑布流
    int hasReelsVideoFeed;           // 当前最上层可见控制器属于单列推荐/好友视频流
    int hasFollowFeed;               // 当前最上层可见控制器属于关注流
    int hasMessagesPage;             // 当前最上层可见控制器属于消息列表/IM
    int hasProfilePage;              // 当前最上层可见控制器属于个人主页
    int profileIsCurrentUser;        // 主页是否为自己
    int hasShowcaseOrMall;           // 当前最上层可见控制器或选中子页属于商品橱窗/商城
} DKSearchContextSignals;

typedef struct {
    double lastTriggerTime;
    double debounceInterval;
    int inFlight;
    DKSearchPageContext lastContext;
    DKSearchRouteTier lastTier;
} DKContextSearchGuard;

static inline void DKContextSearchGuardReset(DKContextSearchGuard *g) {
    if (!g) return;
    g->lastTriggerTime = -10.0;
    g->debounceInterval = 0.45;
    g->inFlight = 0;
    g->lastContext = DKSearchContextUnknown;
    g->lastTier = DKSearchRouteTierNone;
}

/// 综合可见控制器、导航栈与业务信号推导当前页面上下文（绝不仅看 Tab 下标）。
static inline DKSearchPageContext DKContextSearchResolve(DKSearchContextSignals s) {
    if (s.hasShowcaseOrMall) return DKSearchContextShowcaseMall;
    if (s.hasProfilePage) {
        return s.profileIsCurrentUser ? DKSearchContextSelfProfile : DKSearchContextOtherProfile;
    }
    if (s.hasMessagesPage) return DKSearchContextMessages;
    if (s.hasDoubleColumnFeed) return DKSearchContextHomeDoubleColumn;
    if (s.hasFollowFeed) return DKSearchContextFollow;
    if (s.hasReelsVideoFeed) return DKSearchContextReels;
    return DKSearchContextGeneric;
}

/// 判定本次搜索点击是否允许触发（防重入、防连续点击、防转场冲突、防已在搜索页重复弹起）。
static inline int DKContextSearchCanTrigger(DKContextSearchGuard *g,
                                            DKSearchContextSignals s,
                                            double now) {
    if (!g || !isfinite(now)) return 0;
    if (s.hasActiveModalSearch || s.isTransitioning || s.hasBlockingModal) return 0;
    if (g->inFlight && (now - g->lastTriggerTime) < 1.20) return 0;
    double interval = g->debounceInterval > 0.05 ? g->debounceInterval : 0.45;
    if (g->lastTriggerTime > -1.0 && (now - g->lastTriggerTime) >= 0.0 && (now - g->lastTriggerTime) < interval) {
        return 0;
    }
    return 1;
}

static inline void DKContextSearchMarkBegin(DKContextSearchGuard *g,
                                            DKSearchPageContext ctx,
                                            double now) {
    if (!g) return;
    g->lastTriggerTime = now;
    g->inFlight = 1;
    g->lastContext = ctx;
    g->lastTier = DKSearchRouteTierNone;
}

static inline void DKContextSearchMarkFinish(DKContextSearchGuard *g, DKSearchRouteTier tier) {
    if (!g) return;
    g->inFlight = 0;
    g->lastTier = tier;
}

/// 按严格 3 级优先级决定可执行层级：1. 页面原生入口 > 2. 业务模块搜索 > 3. 全局搜索兜底。
static inline DKSearchRouteTier DKContextSearchPickTier(int nativeEntranceAvailable,
                                                        int moduleRouteAvailable,
                                                        int globalFallbackAvailable) {
    if (nativeEntranceAvailable) return DKSearchRouteTierNativeEntrance;
    if (moduleRouteAvailable) return DKSearchRouteTierModuleRoute;
    if (globalFallbackAvailable) return DKSearchRouteTierGlobalFallback;
    return DKSearchRouteTierNone;
}

static inline const char *DKContextSearchName(DKSearchPageContext ctx) {
    switch (ctx) {
        case DKSearchContextHomeDoubleColumn: return "home_double_column";
        case DKSearchContextReels:            return "reels_feed";
        case DKSearchContextFollow:           return "follow_feed";
        case DKSearchContextMessages:         return "messages";
        case DKSearchContextSelfProfile:      return "self_profile";
        case DKSearchContextOtherProfile:     return "other_profile";
        case DKSearchContextShowcaseMall:     return "showcase_mall";
        case DKSearchContextGeneric:          return "generic";
        default:                              return "unknown";
    }
}

static inline const char *DKContextSearchTierName(DKSearchRouteTier tier) {
    switch (tier) {
        case DKSearchRouteTierNativeEntrance: return "native_entrance";
        case DKSearchRouteTierModuleRoute:    return "module_route";
        case DKSearchRouteTierGlobalFallback: return "global_fallback";
        default:                              return "none";
    }
}

#endif /* DKContextSearchPolicy_h */
