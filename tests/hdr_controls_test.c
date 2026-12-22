#include "../src/Features/HDR/DKHDRPolicy.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    unsigned checks = 0;
    for (unsigned mask = 0; mask < 64; ++mask) {
        for (unsigned i = 0; i < DKHDRCount; ++i) {
            assert(DKHDREnabledForRole(mask, (DKHDRRole)i) == ((mask & (1u << i)) != 0));
            ++checks;
        }
        for (unsigned state = 0; state < 16; ++state) {
            double x = DKHDRAutoExposure(mask && (state & 1), state & 2, state & 4, state & 8, 2.0);
            assert((mask && state == 15) ? (x > 1 && x <= 2) : x == 1);
            ++checks;
        }
    }
    // A visible sample-buffer view can still be awaiting its first frame or a decoder flush.
    assert(!DKHDRSampleBufferActive(0, 1, 0));
    assert(!DKHDRSampleBufferActive(1, 0, 0));
    assert(!DKHDRSampleBufferActive(1, 1, 1));
    int active = DKHDRSampleBufferActive(1, 1, 0);
    assert(DKHDRAutoExposure(1, 1, 1, active, 2.0) > 1.0);
    assert(DKHDRAutoExposure(1, 1, 0, active, 2.0) == 1.0);
    checks += 5;

    const double invalid[] = {NAN, -INFINITY, INFINITY, 0.0, 1.0, -1.0};
    for (unsigned i = 0; i < sizeof invalid / sizeof *invalid; ++i) {
        assert(DKHDRAutoExposure(1,1,1,1,invalid[i]) == 1.0);
        ++checks;
    }
    double last = 1;
    for (unsigned i = 1; i <= 100; ++i) {
        double h = 1.0 + i / 20.0;
        double value = DKHDRAutoExposure(1,1,1,1,h);
        assert(value >= last && value <= h && value <= 1.8);
        last = value;
        ++checks;
    }
    printf("PASS hdr_controls_test (%u checks)\n", checks);
    return 0;
}
