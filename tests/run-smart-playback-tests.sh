#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "SKIP: Smart Playback Foundation tests require macOS" >&2
    exit 77
fi
build_dir="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dye-smart-playback-tests"
mkdir -p "$build_dir"
cc -std=c11 -O2 -Wall -Wextra -Werror -pedantic tests/playback_timing_test.c -lm -o "$build_dir/playback-timing"
"$build_dir/playback-timing"
xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Wextra -Werror \
    -I src/Features/SmartPlayback -I src/Shared -I src/Settings \
    tests/smart_playback_test.m \
    src/Features/SmartPlayback/DKSmartPlaybackPolicy.m \
    src/Shared/DKFeedPagingArbiter.m \
    src/Settings/DKSettingsValue.m \
    src/Shared/DKColorHex.m \
    src/Shared/DKSVGImage.m \
    -framework Foundation -framework CoreFoundation -framework CoreGraphics -framework ImageIO \
    -o "$build_dir/smart-playback-test"
"$build_dir/smart-playback-test"
