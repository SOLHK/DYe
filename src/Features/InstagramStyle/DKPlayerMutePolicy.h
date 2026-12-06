//
//  DKPlayerMutePolicy.h
//  DYKiller / Dye
//
//  播放器一键静音与播放控制统一状态机（纯 C11 可单测逻辑）：
//   - 严格区分：当前播放器真实静音态 / 用户期望静音偏好 / 记忆静音开关 / 播放器实例切换 / 媒体类型
//   - 关闭记忆：仅在当前播放会话内维持用户手动静音，切换作品/重启后恢复正常
//   - 开启记忆：跨作品、跨信息流、播放器重建及重启后持续同步用户静音偏好
//   - 明确区分普通视频、图文配乐、广告、直播、合集与不支持安全静音的播放器
//

#ifndef DKPlayerMutePolicy_h
#define DKPlayerMutePolicy_h

#include <stdint.h>

typedef enum {
    DKPlayerContentVideo = 0,
    DKPlayerContentPhotoMusic = 1,
    DKPlayerContentCollection = 2,
    DKPlayerContentAd = 3,
    DKPlayerContentLive = 4,
    DKPlayerContentUnsupported = 5,
} DKPlayerContentKind;

typedef struct {
    int muteButtonEnabled;         // 设置：显示一键静音按钮（默认开启 = 1）
    int rememberMute;              // 设置：记忆静音状态（默认关闭 = 0）
    int userPreferredMuted;        // 用户显式选择的静音偏好（记忆开启时持久化）
    int sessionItemMuted;          // 当前播放会话内该作品的临时静音状态（记忆关闭时使用）
    int actualPlayerMuted;         // 最近一次从真实播放器读回或写入确认的真实静音状态
    int activePlayerSupported;     // 当前播放器是否具备已通过 ABI 校验的安全静音接口
    DKPlayerContentKind contentKind;
    uint64_t activePlayerToken;    // 当前播放器实例唯一标识（指针哈希）
    uint64_t activeWorkHash;       // 当前作品 awemeID 哈希
    int isPaused;                  // 当前真实播放器是否处于暂停态
    int controlsTemporarilyAwake;  // 播放期间短暂呼出静音按钮标志
    double tempAwakeUntil;         // 短暂呼出自动隐藏截止时间
} DKPlayerMuteState;

typedef struct {
    int shouldApplyToPlayer;       // 是否需要向真实播放器写入静音状态
    int targetMuted;               // 期望写入的静音值（0/1）
    int displayMutedIcon;          // UI 应呈现的静音图标态（严格以真实播放器状态为准）
    int showPlayButton;            // 中央玻璃播放按钮是否应显示（仅暂停时显示）
    int showMuteButton;            // 独立静音按钮是否应显示（暂停时显示，或播放期短暂呼出，严禁常驻遮挡）
} DKPlayerControlPresentation;

static inline void DKPlayerMuteStateInit(DKPlayerMuteState *s,
                                         int muteButtonEnabled,
                                         int rememberMute,
                                         int persistedPreference) {
    if (!s) return;
    s->muteButtonEnabled = !!muteButtonEnabled;
    s->rememberMute = !!rememberMute;
    s->userPreferredMuted = s->rememberMute ? !!persistedPreference : 0;
    s->sessionItemMuted = 0;
    s->actualPlayerMuted = 0;
    s->activePlayerSupported = 0;
    s->contentKind = DKPlayerContentVideo;
    s->activePlayerToken = 0;
    s->activeWorkHash = 0;
    s->isPaused = 0;
    s->controlsTemporarilyAwake = 0;
    s->tempAwakeUntil = 0.0;
}

/// 判定某种媒体内容类型是否允许 DYe 主动写入静音偏好（直播流默认隔离，避免影响直播连麦/音画状态）。
static inline int DKPlayerContentSupportsAutoMute(DKPlayerContentKind kind) {
    switch (kind) {
        case DKPlayerContentVideo:
        case DKPlayerContentPhotoMusic:
        case DKPlayerContentCollection:
        case DKPlayerContentAd:
            return 1;
        case DKPlayerContentLive:
        case DKPlayerContentUnsupported:
        default:
            return 0;
    }
}

/// 计算当前有效目标静音态。
static inline int DKPlayerDesiredMuted(const DKPlayerMuteState *s) {
    if (!s || !s->activePlayerSupported) return 0;
    if (!DKPlayerContentSupportsAutoMute(s->contentKind)) return 0;
    return s->rememberMute ? s->userPreferredMuted : s->sessionItemMuted;
}

/// 当播放器实例切换、切换作品或从后台恢复时调用，决定是否重新同步真实播放器静音态。
static inline DKPlayerControlPresentation DKPlayerMuteOnContextSync(DKPlayerMuteState *s,
                                                                      uint64_t playerToken,
                                                                      uint64_t workHash,
                                                                      DKPlayerContentKind kind,
                                                                      int playerSupported,
                                                                      int nativeActualMuted,
                                                                      int isPaused,
                                                                      double now) {
    DKPlayerControlPresentation out = { 0, 0, 0, 0, 0 };
    if (!s) return out;

    int workChanged = (workHash != 0 && s->activeWorkHash != 0 && workHash != s->activeWorkHash);
    int playerChanged = (playerToken != 0 && playerToken != s->activePlayerToken);

    s->activePlayerToken = playerToken;
    s->activeWorkHash = workHash;
    s->contentKind = kind;
    s->activePlayerSupported = (playerSupported && DKPlayerContentSupportsAutoMute(kind)) ? 1 : 0;
    s->isPaused = !!isPaused;

    // 关闭记忆模式时，切换新作品后清除上一作品的临时静音；同一作品内播放器重建仍保持会话静音。
    if (!s->rememberMute && workChanged) {
        s->sessionItemMuted = 0;
    }

    int desired = DKPlayerDesiredMuted(s);
    if (s->activePlayerSupported) {
        if (desired != !!nativeActualMuted || (playerChanged && desired)) {
            out.shouldApplyToPlayer = 1;
            out.targetMuted = desired;
            s->actualPlayerMuted = desired;
        } else {
            s->actualPlayerMuted = !!nativeActualMuted;
        }
        // 开启记忆且新视频处于静音起播时，短暂显示静音提示（2.2s），随后自动隐藏不遮挡画面。
        if (!s->isPaused && s->actualPlayerMuted && (workChanged || playerChanged)) {
            s->controlsTemporarilyAwake = 1;
            s->tempAwakeUntil = now + 2.2;
        }
    } else {
        // 播放器不支持安全静音：绝不伪造静音图标，保持真实状态。
        s->actualPlayerMuted = !!nativeActualMuted;
    }

    int tempVisible = (!s->isPaused && s->controlsTemporarilyAwake && now < s->tempAwakeUntil);
    out.displayMutedIcon = s->actualPlayerMuted;
    out.showPlayButton = s->isPaused ? 1 : 0;
    out.showMuteButton = (s->muteButtonEnabled && s->activePlayerSupported && (s->isPaused || tempVisible)) ? 1 : 0;
    return out;
}

/// 用户点击独立静音按钮。若播放器不支持安全静音，拒绝伪改 UI 状态。
static inline DKPlayerControlPresentation DKPlayerMuteOnUserToggle(DKPlayerMuteState *s, double now) {
    DKPlayerControlPresentation out = { 0, 0, 0, 0, 0 };
    if (!s) return out;
    if (!s->activePlayerSupported || !DKPlayerContentSupportsAutoMute(s->contentKind)) {
        out.displayMutedIcon = s->actualPlayerMuted;
        out.showPlayButton = s->isPaused ? 1 : 0;
        out.showMuteButton = 0;
        return out;
    }
    int nextMuted = !s->actualPlayerMuted;
    if (s->rememberMute) {
        s->userPreferredMuted = nextMuted;
    } else {
        s->sessionItemMuted = nextMuted;
    }
    out.shouldApplyToPlayer = 1;
    out.targetMuted = nextMuted;
    // 注意：真实写入完成后调用方应以 DKPlayerMuteConfirmWrite 确认；先同步预期值供返回结构使用。
    s->actualPlayerMuted = nextMuted;

    if (!s->isPaused) {
        s->controlsTemporarilyAwake = 1;
        s->tempAwakeUntil = now + 2.6;
    }
    out.displayMutedIcon = s->actualPlayerMuted;
    out.showPlayButton = s->isPaused ? 1 : 0;
    out.showMuteButton = s->muteButtonEnabled ? 1 : 0;
    return out;
}

/// 真实播放器写入结果回执：若写入失败，回滚 UI 静音态，确保图标永远与真实声音一致。
static inline void DKPlayerMuteConfirmWrite(DKPlayerMuteState *s, int succeeded, int actualAfterWrite) {
    if (!s) return;
    if (!succeeded) {
        s->actualPlayerMuted = !!actualAfterWrite;
        if (!s->rememberMute) s->sessionItemMuted = s->actualPlayerMuted;
    } else {
        s->actualPlayerMuted = !!actualAfterWrite;
    }
}

/// 播放状态变化（暂停 <-> 播放）及自动隐藏截止评估。
static inline DKPlayerControlPresentation DKPlayerMuteEvaluatePresentation(DKPlayerMuteState *s,
                                                                           int isPaused,
                                                                           double now) {
    DKPlayerControlPresentation out = { 0, 0, 0, 0, 0 };
    if (!s) return out;
    s->isPaused = !!isPaused;
    if (s->isPaused) {
        s->controlsTemporarilyAwake = 0;
    } else if (s->controlsTemporarilyAwake && now >= s->tempAwakeUntil) {
        s->controlsTemporarilyAwake = 0;
    }
    int tempVisible = (!s->isPaused && s->controlsTemporarilyAwake && now < s->tempAwakeUntil);
    out.displayMutedIcon = s->actualPlayerMuted;
    out.showPlayButton = s->isPaused ? 1 : 0;
    out.showMuteButton = (s->muteButtonEnabled && s->activePlayerSupported && (s->isPaused || tempVisible)) ? 1 : 0;
    return out;
}

/// 播放期间用户主动短暂呼出静音按钮（如轻触控制区域）。
static inline DKPlayerControlPresentation DKPlayerMuteWakeTemporarily(DKPlayerMuteState *s,
                                                                        double now,
                                                                        double duration) {
    if (s && !s->isPaused && s->muteButtonEnabled && s->activePlayerSupported) {
        s->controlsTemporarilyAwake = 1;
        s->tempAwakeUntil = now + (duration > 0.4 ? duration : 2.6);
    }
    return DKPlayerMuteEvaluatePresentation(s, s ? s->isPaused : 0, now);
}

#endif /* DKPlayerMutePolicy_h */
