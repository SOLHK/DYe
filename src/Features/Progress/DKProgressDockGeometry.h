// Pure geometry for the native progress track and the moving feed Dock.
#ifndef DKProgressDockGeometry_h
#define DKProgressDockGeometry_h

#include <math.h>

// Keep compact symmetric breathing room above and below the track while staying
// outside the Dock's top touch margin and eliminating excessive caption-to-dock gaps.
static const double DKProgressDockGap = 5.0;

// Balanced breathing room above and below the video progress track on detail pages
// (AWEAwemeDetailTableViewController) sitting above the bottom comment input bar.
static const double DKDetailProgressGap = 8.0;

// The incoming video's top edge can repeatedly cross the viewport during a
// single drag. Wait while all bottom controls are clipped. Begin at least a
// screen quarter early for tall controls, and never wait on an unknown layout.
static inline int DKProgressDockClippedBelow(double visibleHeight, double pageHeight, double firstControlY) {
    if (!(pageHeight > 0.0) || !(firstControlY > 0.0) || !isfinite(firstControlY)) return 0;
    return visibleHeight < fmin(0.25 * pageHeight, firstControlY - 0.25 * pageHeight);
}

// The native track grows upward on pause (2 -> 4 pt). Keep the space
// allocated to this video's HUD while letting the track itself resize.
static inline double DKVideoHUDTrackReserve(double mounted, double reserved, int sameTrack) {
    if (sameTrack && reserved >= 2.0 && reserved <= 4.0 && mounted >= 2.0 && mounted <= 4.0)
        return reserved;
    return mounted;
}

// Reserve the entire visible reply strip, including the emoji controls.
static inline double DKAuthorBottomAboveReply(double bottom, double replyTop, double rootHeight) {
    if (!isfinite(replyTop) || replyTop < 0.4 * rootHeight || replyTop >= rootHeight) return bottom;
    return fmin(bottom, replyTop - DKProgressDockGap);
}

// A vertical fade on the playback HUD must not drop its caption toward
// the speed hint. Horizontal transitions and upward shifts keep their path.
static inline int DKProgressHoldCaptionOnFade(double x, double y, double alpha) {
    return fabs(x) <= 0.01 && y > 0.01 && alpha < 0.99;
}

// A paging cell is already moving with the table. The host can also
// translate its HUD by a whole related-search row (36–44 pt).
static inline int DKProgressHoldPagingHUD(double x, double y, int paging, int comments) {
    return paging && !comments && fabs(x) <= 0.01 && fabs(y) > 0.01 && fabs(y) <= 44.0;
}

// Both edges already include the user's appearance transforms. Keep any
// extra upward adjustment, but never let a negative offset cross the name.
static inline double DKProgressActionLift(double textLift, double authorTop, double actionBottom,
                                          double manualLift, double minimumLift) {
    if (!isfinite(authorTop) || !isfinite(actionBottom)) return minimumLift;
    return fmax(minimumLift, textLift + actionBottom - authorTop + fmax(0.0, manualLift));
}

// A search detail HUD already ends above the native input bar.
static inline double DKSearchAuthorBottom(double hudHeight, double rowHeight) {
    return fmin(hudHeight, rowHeight) - 2.0 * DKProgressDockGap - 3.0;
}

// Detail-page author card bottom baseline reserving symmetric DKDetailProgressGap
// above and below the progress bar (3pt nominal track reserve keeps 2pt normal
// and 4pt paused/scrubbing tracks evenly balanced without jumping).
static inline double DKDetailAuthorBottom(double bottomAnchorTop) {
    return bottomAnchorTop - 2.0 * DKDetailProgressGap - 3.0;
}

// 搜索视频的 HUD 已扣除快捷评论栏。正负两个方向都按实际可见底边对齐，
// 测量值已包含用户的上移量，消掉它再算自动位移。
static inline double DKSearchDetailLift(double visibleBottom, double manualLift, double ceiling) {
    return visibleBottom + manualLift - ceiling;
}

// 详情页（搜索 / 合集 / 主页视频详情）右侧互动栈垂直落位：
// 关闭「听抖音」或进入收缩过高度的搜索/合集 HUD 时，右侧最低可见按钮按安全顶边（合集栏上方或进度条上方，
// 且绝不低于左下角可能存在的作者头像顶边）双向贴合对齐，消除右侧控件悬在半空「太靠上」的空洞感。
static inline double DKDetailRightRailLift(double visibleBottom,
                                           double manualLift,
                                           double ceiling,
                                           double leftAvatarTopLimit) {
    double effectiveCeiling = isfinite(leftAvatarTopLimit) ? fmin(ceiling, leftAvatarTopLimit) : ceiling;
    return visibleBottom + manualLift - effectiveCeiling;
}

// The host may round its slider or revise its native inset after the first
// stable layout. Compute an absolute visual correction from its actual edge.
static inline double DKProgressDockTrackTranslation(double targetBottom, double measuredBottom, double currentTranslation) {
    return targetBottom - (measuredBottom - currentTranslation);
}

// Native collection/cell bounds can differ by one @3x pixel. The outer 23pt
// touch container or an empty placeholder cannot stand in for a 3pt track.
static inline int DKProgressDockSameRailHeight(double collectionHeight, double cellHeight) {
    return isfinite(collectionHeight) && isfinite(cellHeight) && collectionHeight > 0 && cellHeight > 0
        && fabs(collectionHeight - cellHeight) <= 1.0 / 3.0 + 0.0001;
}

// Solve for the HUD as if its cell occupied the viewport. UIKit then carries
// the completed HUD through the page travel once, with the video itself.
static inline double DKProgressDockPageTop(double dockWindowY, double viewportWindowY,
                                           double rootInCellY, double cellBoundsY, double rootBoundsY) {
    return dockWindowY - viewportWindowY - rootInCellY + cellBoundsY + rootBoundsY;
}

// Offscreen / newly reused feed cells initially lay out their 200pt progress
// container against the full 956pt cell height before HUD pinning shrinks root
// to 873pt. Detect un-laid-out bottom overhang (+83pt) so we normalize the
// immediate visual placement and refuse to latch a poisoned nativeTrackBottom
// that would strand the slider ~83pt too high (above the author avatar).
static inline int DKProgressDockContainerMatchesRoot(double containerBottomInRoot, double rootHeight) {
    if (!isfinite(containerBottomInRoot) || !isfinite(rootHeight) || rootHeight <= 80.0) return 0;
    return containerBottomInRoot >= (rootHeight - 28.0) && containerBottomInRoot <= (rootHeight + 2.0);
}

static inline double DKProgressDockNormalizeUnlaidOutBottom(double measuredTrackBottom,
                                                            double containerBottomInRoot,
                                                            double rootHeight) {
    if (!isfinite(measuredTrackBottom) || !isfinite(containerBottomInRoot)
        || !isfinite(rootHeight) || rootHeight <= 80.0) {
        return measuredTrackBottom;
    }
    if (containerBottomInRoot > rootHeight + 2.0) {
        return measuredTrackBottom - (containerBottomInRoot - rootHeight);
    }
    return measuredTrackBottom;
}

static inline int DKProgressDockNativeBottomPlausible(double nativeTrackBottom, double rootHeight) {
    if (!isfinite(nativeTrackBottom) || !isfinite(rootHeight) || rootHeight <= 80.0) return 0;
    return nativeTrackBottom >= (rootHeight - 44.0) && nativeTrackBottom <= (rootHeight + 6.0);
}

// Detect when left / right / bottom HUD stacks still carry 956pt-era Masonry
// coordinates after DKVideoGeometry pre-clamped the HUD root view to 873pt.
static inline int DKProgressDockStackOverhangsRoot(double stackMaxYInRoot, double rootHeight) {
    if (!isfinite(stackMaxYInRoot) || !isfinite(rootHeight) || rootHeight <= 80.0) return 0;
    return stackMaxYInRoot > (rootHeight + 2.0);
}

// Native bottomContainerView (e.g. AWEPlayInteractionSearchAnchorView "相关搜索")
// legitimately sits 36..44pt below the pinned HUD root (e.g. y=791.67..831.67 in
// a 791pt root), whereas an un-laid-out 956pt-era overhang sits +83..+123pt low.
static inline int DKProgressDockRelatedOverhangsRoot(double relatedMaxYInRoot, double rootHeight) {
    if (!isfinite(relatedMaxYInRoot) || !isfinite(rootHeight) || rootHeight <= 80.0) return 0;
    return relatedMaxYInRoot > (rootHeight + 54.0);
}

static inline int DKProgressDockUpperBottomPlausible(double nativeUpperBottom, double rootHeight) {
    if (isnan(nativeUpperBottom)) return 1;
    if (!isfinite(nativeUpperBottom) || !isfinite(rootHeight) || rootHeight <= 80.0) return 0;
    return nativeUpperBottom <= (rootHeight + 6.0);
}

static inline int DKProgressDockUpperBottomPlausibleWithRelated(double nativeUpperBottom,
                                                                double rootHeight,
                                                                int hasRelated) {
    if (isnan(nativeUpperBottom)) return 1;
    if (!isfinite(nativeUpperBottom) || !isfinite(rootHeight) || rootHeight <= 80.0) return 0;
    return nativeUpperBottom <= (rootHeight + (hasRelated ? 52.0 : 6.0));
}

static inline double DKProgressDockNormalizeUnlaidOutUpperBottom(double nativeUpperBottom,
                                                                 double maxStackBottomInRoot,
                                                                 double rootHeight) {
    if (!isfinite(nativeUpperBottom) || !isfinite(maxStackBottomInRoot)
        || !isfinite(rootHeight) || rootHeight <= 80.0) {
        return nativeUpperBottom;
    }
    if (maxStackBottomInRoot > rootHeight + 2.0) {
        return nativeUpperBottom - (maxStackBottomInRoot - rootHeight);
    }
    return nativeUpperBottom;
}

typedef struct {
    int valid;
    int hasUpper;
    // Positive lifts move up; negative automatic lifts follow a lowering Dock.
    double automaticProgressLift;
    double automaticRelatedLift;
    // Total lifts include the user's independent, final signed adjustments.
    double progressLift;
    double relatedLift;
    double progressTop;
    double progressBottom;
    double upperBottom;
} DKProgressDockGeometry;

// All coordinates must be in one unchanged coordinate system. Native baselines
// exclude both automatic and manual adjustments; passing an already moved frame
// would turn a layout update into an accumulating translation.
//
// A NaN upperContentBottom means no visible related content. Other nonfinite
// inputs and nonpositive track heights are invalid. Manual lifts may be
// negative because the user can extend the adjustment sliders below zero.
// On failure every output is zero and valid is false, so callers can restore
// only their automatic adjustment without sending NaN/Inf to UIKit.
//
// Automatic geometry reserves the same gap above and below the actual track.
// User lifts are applied AFTER that geometry and remain independent: a user
// can intentionally move just the progress line or just the related content.
static inline DKProgressDockGeometry DKProgressDockSolveWithGap(
    double nativeProgressBottom, double nativeProgressHeight, double dockTop,
    double upperContentBottom, double explicitProgressLift, double relatedLift, double gap) {
    DKProgressDockGeometry out = {0};
    if (!isfinite(nativeProgressBottom) || !isfinite(nativeProgressHeight)
        || nativeProgressHeight <= 0.0 || !isfinite(dockTop)
        || !isfinite(explicitProgressLift) || !isfinite(relatedLift)
        || !isfinite(gap) || gap < 0.0
        || (!isnan(upperContentBottom) && !isfinite(upperContentBottom))) return out;

    double automaticBottom = dockTop - gap;
    double automaticUpperBottom = automaticBottom - nativeProgressHeight - gap;
    out.automaticProgressLift = nativeProgressBottom - automaticBottom;
    out.progressLift = out.automaticProgressLift + explicitProgressLift;
    out.progressBottom = automaticBottom - explicitProgressLift;
    out.progressTop = out.progressBottom - nativeProgressHeight;
    out.hasUpper = !isnan(upperContentBottom);
    if (out.hasUpper) {
        out.automaticRelatedLift = upperContentBottom - automaticUpperBottom;
        out.relatedLift = out.automaticRelatedLift + relatedLift;
        out.upperBottom = automaticUpperBottom - relatedLift;
    }

    if (!isfinite(out.automaticProgressLift) || !isfinite(out.progressLift)
        || !isfinite(out.progressBottom) || !isfinite(out.progressTop)
        || !isfinite(out.automaticRelatedLift) || !isfinite(out.relatedLift)
        || !isfinite(out.upperBottom)) {
        DKProgressDockGeometry invalid = {0};
        return invalid;
    }
    out.valid = 1;
    return out;
}

static inline DKProgressDockGeometry DKProgressDockSolve(
    double nativeProgressBottom, double nativeProgressHeight, double dockTop,
    double upperContentBottom, double explicitProgressLift, double relatedLift) {
    return DKProgressDockSolveWithGap(nativeProgressBottom, nativeProgressHeight, dockTop,
                                      upperContentBottom, explicitProgressLift, relatedLift,
                                      DKProgressDockGap);
}

static inline DKProgressDockGeometry DKDetailProgressSolve(
    double nativeProgressBottom, double nativeProgressHeight, double bottomAnchorTop,
    double upperContentBottom, double explicitProgressLift, double relatedLift) {
    return DKProgressDockSolveWithGap(nativeProgressBottom, nativeProgressHeight, bottomAnchorTop,
                                      upperContentBottom, explicitProgressLift, relatedLift,
                                      DKDetailProgressGap);
}


// 硬性底边防重叠护栏：当多行 Emoji 文案（如 AppleColorEmoji 异步排版）、85% 缩放栈或右侧底部「玩同款」音乐碟片
// 的真实未平移可视底边超出目标安全上限 targetUpperBottom 时，补足精确上抬量，确保任何冷启动或异步重排场景零重叠。
static inline double DKProgressDockEnforceBottomClearance(double currentLift,
                                                          double untranslatedVisualBottom,
                                                          double targetUpperBottom) {
    if (!isfinite(currentLift)) currentLift = 0.0;
    if (!isfinite(untranslatedVisualBottom) || !isfinite(targetUpperBottom)) return currentLift;
    double requiredLift = untranslatedVisualBottom - targetUpperBottom;
    return requiredLift > currentLift ? requiredLift : currentLift;
}

#endif
