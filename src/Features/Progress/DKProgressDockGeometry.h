// Pure geometry for the native progress track and the moving feed Dock.
#ifndef DKProgressDockGeometry_h
#define DKProgressDockGeometry_h

#include <math.h>

// Keep symmetric breathing room above and below the track while staying
// outside the Dock's tightened 6pt top touch margin and preventing high float.
static const double DKProgressDockGap = 8.0;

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
static inline DKProgressDockGeometry DKProgressDockSolve(
    double nativeProgressBottom, double nativeProgressHeight, double dockTop,
    double upperContentBottom, double explicitProgressLift, double relatedLift) {
    DKProgressDockGeometry out = {0};
    if (!isfinite(nativeProgressBottom) || !isfinite(nativeProgressHeight)
        || nativeProgressHeight <= 0.0 || !isfinite(dockTop)
        || !isfinite(explicitProgressLift) || !isfinite(relatedLift)
        || (!isnan(upperContentBottom) && !isfinite(upperContentBottom))) return out;

    double automaticBottom = dockTop - DKProgressDockGap;
    double automaticUpperBottom = automaticBottom - nativeProgressHeight - DKProgressDockGap;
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

#endif
