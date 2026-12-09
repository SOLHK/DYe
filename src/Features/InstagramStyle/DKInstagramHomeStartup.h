#ifndef DKInstagramHomeStartup_h
#define DKInstagramHomeStartup_h

#include <stdbool.h>
#include <stddef.h>

static inline size_t DKInsHomeStartupRowCount(bool imageOnly) {
    return imageOnly ? 6u : 3u;
}

static inline bool DKInsHomeShouldLoadStartupPage(bool active, bool loading, bool imageOnly,
                                                  size_t rows, size_t automaticLoads) {
    return active && !loading && rows < DKInsHomeStartupRowCount(imageOnly)
        && automaticLoads < (imageOnly ? 4u : 1u);
}

#endif
