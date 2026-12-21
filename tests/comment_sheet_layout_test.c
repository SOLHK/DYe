#include <assert.h>
#include <math.h>
#include <stdio.h>
#include "../src/Shared/DKSheetGeometry.h"

int main(void) {
    // 41.6: 440 x 956 root, 420 x 640.08 floating panel, 82pt collapsed bar.
    assert(DKCommentRestingBarRequest(440., 956., 440., 82., 956.));
    assert(!DKCommentRestingBarRequest(440., 956., 420., 82., 946.));
    assert(!DKCommentRestingBarRequest(440., 956., 440., 82., 1038.));
    assert(!DKCommentRestingBarRequest(440., 956., 440., 82., 920.));
    assert(!DKCommentRestingBarRequest(440., 956., 440., 418., 956.));
    assert(!DKCommentRestingBarRequest(440., 956., 440., 0., 956.));

    // Drag, cancel, then close. A second pass over the floating width must preserve travel.
    const double offsets[] = {0., 8., 80., 0., 650.08};
    for (size_t i = 0; i < sizeof offsets / sizeof offsets[0]; ++i) {
        double y = 305.92 + offsets[i];
        double height = DKCommentFloatingHeight(0., 956., 20., y, 650.08, 1);
        assert(fabs(y + height - 82. - (864. + offsets[i])) < .001);
        assert(DKCommentFloatingHeight(0., 956., 20., y, height, 0) == height);
    }
    puts("Comment sheet drag, cancellation, exit and editor geometry passed");
    return 0;
}
