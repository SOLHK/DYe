#pragma once

// 仅移除已确认的入口。分区中还有其他项目时保留它们的间距。
static inline int DKMixTargetsItem(long slot, long item, long count) {
    return slot >= 0 && slot < count && (item < 0 ? count == 1 : item == slot);
}

// 按固定区域的实际前沿限制分类栏，宽度来自原生布局。
static inline double DKProfileCategoryWidth(double x, double nativeWidth, double fixedX) {
    return fixedX > x && fixedX < x + nativeWidth ? fixedX - x : nativeWidth;
}

static inline double DKMixLeadingReservation(double top, double height) {
    return top >= -0.5 && top <= 0.5 && height > 0.5 ? height : 0.;
}
