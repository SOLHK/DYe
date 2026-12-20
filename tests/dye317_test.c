#include <assert.h>
#include <math.h>
#include <stdio.h>
#include "../src/Features/Flame/DKFlamePolicy.h"
#include "../src/Shared/DKSheetGeometry.h"

int main(void) {
    /* 1. Flame receipt status acceptance: absent, 0 (TIMX SEND_SUCCEED), 200 (HTTP/IESIM OK) */
    assert(DKFlameReceiptStatusAccepted(false, false, 0));
    assert(DKFlameReceiptStatusAccepted(true, true, 0));
    assert(DKFlameReceiptStatusAccepted(true, true, 200));
    assert(!DKFlameReceiptStatusAccepted(true, false, 0));
    assert(!DKFlameReceiptStatusAccepted(true, true, 403));
    assert(!DKFlameReceiptStatusAccepted(true, true, 1001));

    /* 2. Flame receipt confirmation */
    assert(DKFlameReceiptConfirmed(true, false, true, 999, 1001, 1001, true, false));
    assert(DKFlameReceiptConfirmed(true, false, true, 999, 1001, 0, true, false));
    assert(DKFlameReceiptConfirmed(true, false, true, 0, 1001, 1001, true, true));
    assert(!DKFlameReceiptConfirmed(true, false, true, 0, 1001, 1001, true, false));
    assert(!DKFlameReceiptConfirmed(true, false, true, 999, 1001, 2002, true, true));
    assert(!DKFlameReceiptConfirmed(true, true, true, 999, 1001, 1001, true, true));
    assert(!DKFlameReceiptConfirmed(false, false, true, 999, 1001, 1001, true, true));
    assert(!DKFlameReceiptConfirmed(true, false, false, 999, 1001, 1001, true, true));
    /* Non-our messages (passive textType learning) require sender == account and serverID > 0 */
    assert(DKFlameReceiptConfirmed(true, false, true, 999, 1001, 1001, false, false));
    assert(!DKFlameReceiptConfirmed(true, false, true, 999, 1001, 0, false, false));
    assert(!DKFlameReceiptConfirmed(true, false, true, 0, 1001, 1001, false, true));

    /* 3. Today interaction check: always needs send regardless of last message sender/time */
    assert(DKFlameTodayNeedsSend(false, true, false));
    assert(DKFlameTodayNeedsSend(true, true, false));
    assert(DKFlameTodayNeedsSend(true, true, true));
    assert(DKFlameTodayNeedsSend(true, false, false));
    assert(DKFlameTodayNeedsSend(true, false, true));

    /* 4. Share panel floating sheet Y geometry */
    /* Docked at bottom on 440x956 with safeBottom=34, safeTop=59: lifts by 38pt (safeBottom+4) */
    assert(fabs(DKShareSheetRestY(956.0, 396.0, 560.0, 34.0, 59.0) - 358.0) < 0.001);
    /* Keyboard raised (maxY < height - 2): does not lift further */
    assert(fabs(DKShareSheetRestY(956.0, 150.0, 500.0, 34.0, 59.0) - 150.0) < 0.001);
    /* Dragging down to dismiss (maxY > height + 2): tracks finger untouched */
    assert(fabs(DKShareSheetRestY(956.0, 520.0, 560.0, 34.0, 59.0) - 520.0) < 0.001);
    /* Non-notched device (safeBottom=0): minimum 16pt bottom margin */
    assert(fabs(DKShareSheetRestY(667.0, 267.0, 400.0, 0.0, 20.0) - 251.0) < 0.001);

    printf("dye317_test passed\n");
    return 0;
}
