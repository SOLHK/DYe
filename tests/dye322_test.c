#include <assert.h>
#include <math.h>
#include <stdio.h>
#include "../src/Shared/DKSheetGeometry.h"

static void checkShare(double width, int count) {
    DKShareRowLayout row = DKShareActionRow(width, 68., 18., 6.);
    assert(row.visibleCount == count);
    assert(fabs(row.frameX + 6. - 18.) < 0.001);
    double last = row.frameX + (count - 1) * (68. + row.spacing) + 6. + 56.;
    assert(fabs(last - (width - 18.)) < 0.001);
    assert(count * (68. + row.spacing) > row.frameWidth);
}

int main(void) {
    // 41.6 capture: 440 x 956 root, panel at (10, 305.92), radius 45.
    const double w = 420., h = 640.08;
    assert(DKCommentSideGap(5. - 10., 340. - 305.92, w, h, 45.));
    assert(DKCommentSideGap(435. - 10., 405. - 305.92, w, h, 45.));
    assert(DKCommentSideGap(4., 4., w, h, 45.));
    assert(!DKCommentSideGap(2., 200., w, h, 45.));
    assert(!DKCommentSideGap(210., 600., w, h, 45.));
    assert(!DKCommentSideGap(-3., -1., w, h, 45.));
    assert(!DKCommentSideGap(w + 4., h, w, h, 45.));
    assert(DKCommentDismissPan(32., 4., 1));
    assert(DKCommentDismissPan(-32., 4., 1));
    assert(!DKCommentDismissPan(15., 0., 1));
    assert(!DKCommentDismissPan(-38., 52., 1));
    assert(!DKCommentDismissPan(-42., 3., 0));
    assert(DKCommentDismissPan(42., 3., 0));

    checkShare(420., 5);
    checkShare(373., 4);
    checkShare(300., 3);
    assert(DKShareActionRow(420., 68., 18., 6.).spacing == 14.);
    puts("Dye 3.2.2 comment side gaps and share row passed");
    return 0;
}
