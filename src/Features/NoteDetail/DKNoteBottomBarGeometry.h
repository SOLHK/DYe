#ifndef DKNoteBottomBarGeometry_h
#define DKNoteBottomBarGeometry_h

#include <math.h>

typedef struct {
    int valid;
    double inputX;
    double inputY;
    double inputWidth;
    double inputHeight;
    double actionsX;
    double actionsY;
    double actionsWidth;
    double actionsHeight;
    double stackScale;
    double stackTx;
    double stackTy;
} DKNoteBottomCapsuleLayout;

static inline DKNoteBottomCapsuleLayout DKNoteComputeBottomCapsules(
    double barWidth,
    double rawInputX, double rawInputY, double rawInputW, double rawInputH,
    double rawStackX, double rawStackY, double rawStackW, double rawStackH) {
    DKNoteBottomCapsuleLayout out = {0};
    if (!isfinite(barWidth) || barWidth < 260.0 || !isfinite(rawInputW) || !isfinite(rawStackW)
        || rawInputW <= 20.0 || rawStackW <= 40.0) {
        return out;
    }
    (void)rawInputX;
    const double edge = 8.0;
    const double gap = 6.0;
    const double capH = 46.0;
    const double avail = barWidth - edge * 2.0 - gap;
    if (avail < 200.0) return out;

    double centerY = (rawInputH > 0.0 && isfinite(rawInputY + rawInputH))
        ? (rawInputY + rawInputH * 0.5)
        : (rawStackY + rawStackH * 0.5);
    if (!isfinite(centerY) || centerY <= 0.0) centerY = 28.5;
    double top = fmax(2.0, centerY - capH * 0.5);

    double actionsW = fmin(rawStackW + 6.0, fmax(192.0, avail * 0.54));
    if (avail - actionsW < 110.0) {
        actionsW = avail - 110.0;
    }
    double actionsX = barWidth - edge - actionsW;
    double inputX = edge;
    double inputW = actionsX - gap - inputX;
    if (inputW < 90.0 || actionsW < 120.0) return out;

    double innerAvail = fmax(40.0, actionsW - 4.0);
    double scale = fmin(1.0, innerAvail / rawStackW);
    double stackMidX = rawStackX + rawStackW * 0.5;
    double stackMidY = rawStackY + rawStackH * 0.5;
    double targetMidX = actionsX + actionsW * 0.5;
    double targetMidY = top + capH * 0.5;

    out.valid = 1;
    out.inputX = inputX;
    out.inputY = top;
    out.inputWidth = inputW;
    out.inputHeight = capH;
    out.actionsX = actionsX;
    out.actionsY = top;
    out.actionsWidth = actionsW;
    out.actionsHeight = capH;
    out.stackScale = scale;
    out.stackTx = targetMidX - stackMidX;
    out.stackTy = targetMidY - stackMidY;
    return out;
}

#endif
