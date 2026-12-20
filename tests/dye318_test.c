#include <assert.h>
#include <math.h>
#include <stdio.h>
#include "../src/Features/Flame/DKFlamePolicy.h"
#include "../src/Shared/DKSheetGeometry.h"

int main(void) {
    /* 1. Comment floating height: never pin bottom edge during downward drag or dismiss */
    /* Native full-width docked at bottom (440x956, safe=34, y=290, h=666 -> trims 17pt to 649) */
    assert(fabs(DKCommentFloatingHeight(0.0, 956.0, 34.0, 290.0, 666.0, 1) - 649.0) < 0.001);
    /* Already floating width dragged down 10pt (y=300, h=649, isFullWidth=0 -> preserves 649, zero squish!) */
    assert(fabs(DKCommentFloatingHeight(0.0, 956.0, 34.0, 300.0, 649.0, 0) - 649.0) < 0.001);
    /* Already floating width dragged down 17pt (crossing maxY==956 -> still preserves 649!) */
    assert(fabs(DKCommentFloatingHeight(0.0, 956.0, 34.0, 307.0, 649.0, 0) - 649.0) < 0.001);
    /* Native full-width dismiss animation off-screen (y=956, h=666 -> constant floating height 649) */
    assert(fabs(DKCommentFloatingHeight(0.0, 956.0, 34.0, 956.0, 666.0, 1) - 649.0) < 0.001);
    /* Native full-width expanded upward (y=150, h=806 -> trims 17pt to 789) */
    assert(fabs(DKCommentFloatingHeight(0.0, 956.0, 34.0, 150.0, 806.0, 1) - 789.0) < 0.001);

    /* 2. Floating share sheet lifted clear of bottom bezel (safeBottom=34 -> 38pt gap) */
    assert(fabs(DKShareSheetRestY(956.0, 396.0, 560.0, 34.0, 59.0) - 358.0) < 0.001);
    assert(fabs(DKShareSheetRestY(956.0, 622.0, 334.0, 34.0, 59.0) - 584.0) < 0.001);

    /* 3. Horizontal share row whole-item layout inside 420pt floating panel */
    DKShareRowLayout r420 = DKShareHorizontalRowLayout(420.0, 68.0, 12.0, 6.0);
    assert(r420.visibleCount == 5);
    assert(fabs(r420.frameX - 12.0) < 0.001);
    assert(fabs(r420.frameWidth - 396.0) < 0.001);
    assert(fabs(r420.spacing - 14.0) < 0.001);
    /* 6th item starts strictly past frameWidth (396 + 14 = 410 > 396) so 0pt peeks in */
    assert(r420.visibleCount * (68.0 + r420.spacing) > r420.frameWidth + 1.0);

    /* 3.2.0: 18pt horizontal breathing room inside 420pt floating panel still fits 5 x 68pt items cleanly */
    DKShareRowLayout r420_18 = DKShareHorizontalRowLayout(420.0, 68.0, 18.0, 6.0);
    assert(r420_18.visibleCount == 5);
    assert(fabs(r420_18.frameX - 18.0) < 0.001);
    assert(fabs(r420_18.frameWidth - 384.0) < 0.001);
    assert(fabs(r420_18.spacing - 11.0) < 0.001);

    /* Smaller iPhone (393pt screen -> 373pt floating panel) */
    DKShareRowLayout r373 = DKShareHorizontalRowLayout(373.0, 68.0, 12.0, 6.0);
    assert(r373.visibleCount == 4);
    assert(r373.spacing <= 20.0 + 0.001);
    assert(fabs((r373.frameX * 2.0 + r373.frameWidth) - 373.0) < 0.001);
    assert(r373.visibleCount * (68.0 + r373.spacing) > r373.frameWidth + 1.0);

    /* 4. Auto-flame always sends regardless of last message sender; manual never skips */
    assert(DKFlameTodayNeedsSend(false, false, true));
    assert(DKFlameTodayNeedsSend(true, false, true));
    assert(DKFlameTodayNeedsSend(true, false, false));
    assert(DKFlameTodayNeedsSend(true, true, true));

    assert(!DKFlameShouldSkipExisting(true, true, true));
    assert(!DKFlameShouldSkipExisting(true, true, false));
    assert(!DKFlameShouldSkipExisting(false, false, false));
    assert(!DKFlameShouldSkipExisting(false, true, false)); /* legacy "今日已互动" or "失败" never blocks */
    assert(DKFlameShouldSkipExisting(false, true, true));   /* scheduled skips already sent/pending */

    printf("dye318_test passed\n");
    return 0;
}
