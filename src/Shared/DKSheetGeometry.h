#pragma once
#include <math.h>

static inline double DKSheetSide(double width) {
    return fmax(10., (width - 420.) * .5);
}
static inline double DKSheetRadius(double width, double height, double inset, double safe) {
    double radius = 34. + fmin(safe, 40.) * .25 + fmin(inset, 16.) * .25;
    return fmin(fmin(width, height) * .5, radius);
}
static inline double DKMenuRestY(double height, double panel, double safe, double top) {
    return fmax(top, height - panel - fmax(14., safe + 4.));
}
static inline double DKSheetBottom(double height, double safe) {
    return height - fmax(10., safe * .5);
}
static inline double DKShareSheetRestY(double height, double panelY, double panelH, double safeBottom, double safeTop) {
    double gap = fmax(16., safeBottom + 4.);
    if (fabs((panelY + panelH) - height) <= 2.0 && panelH < height - safeTop - gap) {
        return fmax(safeTop + 8., panelY - gap);
    }
    return panelY;
}
static inline double DKCommentFloatingHeight(double svMinY, double svHeight, double safeBottom,
                                             double rawY, double rawH, int isFullWidth) {
    if (rawH <= 0.) return 0.;
    if (!isFullWidth) return rawH;
    double svMaxY = svMinY + svHeight;
    double bottom = svMinY + DKSheetBottom(svHeight, safeBottom);
    double rawMaxY = rawY + rawH;
    if (fabs(rawMaxY - svMaxY) <= 2.0) {
        return fmax(0., bottom - rawY);
    }
    if (rawMaxY > svMaxY + 2.0) {
        return fmax(0., rawH - (svMaxY - bottom));
    }
    return rawH;
}
typedef struct {
    double frameX;
    double frameWidth;
    double spacing;
    int visibleCount;
} DKShareRowLayout;
static inline DKShareRowLayout DKShareHorizontalRowLayout(double containerWidth, double itemWidth,
                                                          double minSideInset, double minGap) {
    DKShareRowLayout out = { 0., containerWidth, minGap, 1 };
    if (containerWidth <= 0. || itemWidth <= 0.) return out;
    double avail = containerWidth - 2. * minSideInset;
    if (avail < itemWidth) {
        out.frameX = 0.;
        out.frameWidth = containerWidth;
        out.spacing = minGap;
        out.visibleCount = 1;
        return out;
    }
    int count = (int)floor((avail + minGap) / (itemWidth + minGap));
    if (count < 1) count = 1;
    out.visibleCount = count;
    if (count == 1) {
        out.frameWidth = itemWidth;
        out.frameX = (containerWidth - itemWidth) * .5;
        out.spacing = minGap;
        return out;
    }
    double gap = (avail - count * itemWidth) / (double)(count - 1);
    if (gap < minGap) gap = minGap;
    if (gap > 20.) {
        gap = 20.;
        double used = count * itemWidth + (count - 1) * gap;
        out.frameWidth = used;
        out.frameX = (containerWidth - used) * .5;
    } else {
        out.frameX = minSideInset;
        out.frameWidth = avail;
    }
    out.spacing = gap;
    return out;
}
// The circle is inset inside its cell. Align the circle itself to the field
// and distribute whole cells between the two stack margins.
static inline DKShareRowLayout DKShareActionRow(double width, double item, double fieldX, double iconX) {
    double side = fmax(0., fieldX - iconX);
    DKShareRowLayout row = DKShareHorizontalRowLayout(width, item, side, 6.);
    row.frameX = side;
    row.frameWidth = width - 2. * side;
    if (row.visibleCount > 1) {
        row.spacing = (row.frameWidth - row.visibleCount * item) / (row.visibleCount - 1);
    }
    return row;
}
// The field and the action stack may retain the full-screen coordinates
// independently of their already resized Swift container.
static inline double DKSheetFieldWidth(double width, double margin) {
    return fmax(0., width - 2. * margin);
}
static inline double DKSheetActionX(double width, double textInset, double actions) {
    return fmax(0., width - textInset - actions);
}
static inline double DKEditorLift(double middleBottom, double accessoryTop) {
    return middleBottom - accessoryTop + 14.;
}

// Continuous corners are slightly fuller than a circular quarter arc.
static inline int DKSheetHit(double x, double y, double w, double h, double r) {
    if (x < 0 || y < 0 || x > w || y > h) return 0;
    double dx = r - fmin(x, w - x), dy = r - fmin(y, h - y);
    return dx <= 0 || dy <= 0 || pow(dx/r, 2.4) + pow(dy/r, 2.4) <= 1.;
}

// Coordinates are local to the inner comment sheet, measured at touch-down.
static inline int DKCommentSideGap(double x, double y, double width, double height, double radius) {
    return width > 0. && y >= 0. && y < height && (x >= width || !DKSheetHit(x, y, width, height, radius));
}
static inline int DKCommentDismissPan(double dx, double dy, int sideGap) {
    double travel = sideGap ? fabs(dx) : dx;
    return travel >= 24. && travel > fabs(dy) * 1.5;
}

// Only convert the host's full-width resting bar. Preserve native travel and keyboard frames.
static inline int DKCommentRestingBarRequest(double width, double bottom, double barWidth,
                                             double barHeight, double barBottom) {
    return width >= 280. && fabs(barWidth - width) < .5 && barHeight > 0. && barHeight <= 136.
        && fabs(barBottom - bottom) <= 2.;
}
