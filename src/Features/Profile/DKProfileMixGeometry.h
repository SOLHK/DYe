#pragma once

// Only compact the full-width slot whose entries were all classified as removed.
static inline double DKMixRemainingHeight(double listWidth, double slotWidth, double slotHeight) {
    return listWidth > 0 && slotWidth >= listWidth - 1 && slotHeight > 0 ? slotHeight : 0;
}

static inline double DKMixAdjustedY(double y, double slotY, double height) {
    return y >= slotY + height - 0.5 ? y - height : y;
}
