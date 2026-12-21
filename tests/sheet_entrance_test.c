#include <assert.h>
#include <stdio.h>
#include "../src/Shared/DKSheetEntrance.h"

int main(void) {
    const double heights[] = {334, 396, 560, 649};
    for (int i = 0; i < 4; ++i) {
        double h = heights[i];
        DKSheetPose first = DKSheetPoseAt(h, 0);
        DKSheetPose peak = DKSheetPoseAt(h, 0.5);
        assert(first.y > 50 && first.y <= 96);
        assert(peak.y < 0 && peak.y >= -7);
        for (int hz = 30; hz <= 120; hz *= 2) {
            int frames = (int)round(hz * DKSheetRiseDuration);
            DKSheetPose last = first;
            for (int n = 1; n <= frames; ++n) {
                DKSheetPose p = DKSheetPoseAt(h, (double)n / frames);
                assert(n <= frames / 2 ? p.y < last.y : p.y > last.y);
                assert(p.scaleX >= last.scaleX && p.scaleY >= last.scaleY);
                assert(p.scaleX <= 1 && p.scaleY <= 1);
                last = p;
            }
            assert(last.y == 0 && last.scaleX == 1 && last.scaleY == 1);
        }
    }
    puts("PASS sheet entrance: 4 heights, 30/60/120 Hz, one peak and exact landing");
    return 0;
}
