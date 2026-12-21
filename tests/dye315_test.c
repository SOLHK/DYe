#include <assert.h>
#include <math.h>
#include <stdio.h>
#include "../src/Shared/DKSheetGeometry.h"
#include "../src/Features/Flame/DKFlamePolicy.h"
#include "../src/Features/TabBar/DKSiriaiDockMotion.h"
#include "../src/Features/TabBar/DKTikTokDockLiquid.h"

static void restingInput(void) {
    // Douyin 41.6 captures 7868 and 9329. The middle view is already 420pt,
    // but the field and the trailing controls still use a 440pt coordinate space.
    double w = 440. - 2. * DKSheetSide(440.);
    double field = DKSheetFieldWidth(w, 12.);
    double stack = DKSheetActionX(w, 24., 104.);
    assert(w == 420. && field == 396. && stack == 292.);
    assert(12. + field == w - 12.);
    assert(stack + 104. == w - 24.);
    assert(stack - 8. - 24. == 260.);
    assert(DKSheetFieldWidth(440., 12.) == 416.);
    assert(DKSheetActionX(440., 24., 104.) == 312.);
}

static void dock(void) {
    for (int direction = 0; direction <= 1; direction++) {
        double lastTik = 1., lastSiri = 1.;
        for (int i = 0; i <= 120; i++) {
            double p = i / 120.;
            DKTikTokDockGeometry tik = DKTikTokDockShapeLiquid(271., 56., 219.51, 0., 0.,
                1., 75., p, 0., 0., direction, 0, 0, NULL);
            DKSiriaiLiquidGeometry siri = DKSiriaiLiquidShape(271., 56., 0., 0., 75., p, 1., direction, .75);
            DKSiriaiLiquidGeometry base = DKSiriaiLiquidShape(271., 56., 0., 0., 75., p, 1., direction, 0.);
            assert(siri.width == base.width && siri.height == base.height && siri.centerY == base.centerY);
            assert(tik.captionAlpha <= lastTik && siri.captionAlpha <= lastSiri);
            assert(tik.captionScale > 0. && siri.captionScale > 0.);
            assert(isfinite(tik.captionOffsetY) && isfinite(siri.captionOffsetY));
            if (i == 0) assert(tik.captionAlpha == 1. && siri.captionAlpha == 1.);
            if (i == 21) assert(tik.captionAlpha > 0. && tik.captionAlpha < 1. &&
                                 siri.captionAlpha > 0. && siri.captionAlpha < 1.);
            if (i == 120) {
                assert(tik.captionAlpha == 0. && siri.captionAlpha == 0.);
                assert(fabs(tik.iconOffsetY) < .001 && siri.iconAlpha == 0.);
            }
            lastTik = tik.captionAlpha;
            lastSiri = siri.captionAlpha;
        }
    }
}

int main(void) {
    restingInput();
    dock();
    assert(!DKFlameEligible(true, -1, 0, false));
    assert(DKFlameEligible(true, -1, 0, true));
    assert(!DKFlameEligible(false, -1, 0, true));
    assert(!DKFlameEligible(true, 0, 12, true));
    assert(DKFlameEligible(true, -1, 12, false));
    assert(!DKFlameMaySend(11, 12, 22, true, true, true, false, true));
    assert(!DKFlameMaySend(11, 11, 22, true, true, true, true, true));
    assert(!DKFlameMaySend(11, 11, 22, true, true, false, false, true));
    assert(!DKFlameMaySend(11, 11, 22, true, true, true, false, false));
    assert(!DKFlameMaySend(11, 11, 22, false, true, true, false, true));
    assert(DKFlameMaySend(11, 11, 22, true, true, true, false, true));
    puts("3.1.5 composer, TikTok/SiriAI captions and flame checks passed");
    return 0;
}
