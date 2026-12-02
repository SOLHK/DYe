#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "SKIP: Smart Feed Filter Foundation tests require macOS" >&2
    exit 77
fi
build_dir="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dye-smart-feed-filter-tests"
mkdir -p "$build_dir"
xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Wextra -Werror \
    -I src/Features/ContentFilter -I src/Shared -I src/Settings \
    tests/smart_feed_filter_test.m \
    src/Features/ContentFilter/DKSmartFeedFilterPolicy.m \
    src/Shared/DKFeedPagingArbiter.m \
    src/Settings/DKSettingsValue.m \
    src/Shared/DKColorHex.m \
    src/Shared/DKSVGImage.m \
    -framework Foundation -framework CoreFoundation -framework CoreGraphics -framework ImageIO \
    -o "$build_dir/smart-feed-filter-test"
"$build_dir/smart-feed-filter-test"
