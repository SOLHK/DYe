#include <assert.h>
#include <math.h>
#include <stdio.h>
#include "../src/Features/Flame/DKFlamePolicy.h"
#include "../src/Shared/DKSheetGeometry.h"
#include "../src/Features/TabBar/DKSiriaiDockMotion.h"
#include "../src/Features/TabBar/DKTikTokDockLiquid.h"

static void flameParticipantsPolicy(void) {
    // Populated participantsMap must contain both account and peer.
    assert(DKFlameDirectParticipantsValid(true, true, true, true, false, false));
    assert(!DKFlameDirectParticipantsValid(true, true, false, true, true, true));
    assert(!DKFlameDirectParticipantsValid(true, false, true, true, true, true));
    assert(!DKFlameDirectParticipantsValid(true, false, false, true, true, true));

    // Empty/unexpanded participantsMap falls back to currentUser + 1-to-1 cid match.
    assert(DKFlameDirectParticipantsValid(false, false, false, true, true, true));
    assert(!DKFlameDirectParticipantsValid(false, false, false, false, true, true));
    assert(!DKFlameDirectParticipantsValid(false, false, false, true, true, false));
    assert(!DKFlameDirectParticipantsValid(false, false, false, true, false, true));

    // Default plain-text messageType matches Douyin TIMX/IESIM text format.
    assert(kDKFlameDefaultTextMessageType == 7);
}

static void floatingSheetCentering(void) {
    // Normal 440pt screen: side inset is 10pt, floating panel width is 420pt,
    // centered x = (440 - 420) * 0.5 = 10pt.
    double hostW = 440.0;
    double side = DKSheetSide(hostW);
    double panelW = hostW - 2.0 * side;
    assert(fabs(side - 10.0) < 1e-6);
    assert(fabs(panelW - 420.0) < 1e-6);
    assert(fabs((hostW - panelW) * 0.5 - side) < 1e-6);
}

static void tiktokDockMonotonic(void) {
    DKTikTokDockGeometry start = DKTikTokDockShapeLiquid(
        271.0, 56.0, 219.51, 0.0, 0.0, 1.0, 75.0, 0.0, 0.0, 0.0, 1, 0, 0, NULL);
    DKTikTokDockGeometry end = DKTikTokDockShapeLiquid(
        271.0, 56.0, 219.51, 0.0, 0.0, 1.0, 75.0, 1.0, 0.0, 0.0, 1, 0, 0, NULL);
    assert(fabs(start.captionAlpha - 1.0) < 1e-6);
    assert(fabs(end.captionAlpha - 0.0) < 1e-6);
    assert(end.capsuleWidth < start.capsuleWidth);
}

int main(void) {
    flameParticipantsPolicy();
    floatingSheetCentering();
    tiktokDockMonotonic();
    printf("dye316_test passed\n");
    return 0;
}
