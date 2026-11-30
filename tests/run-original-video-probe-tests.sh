#!/usr/bin/env bash
set -euo pipefail
build_dir="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dye-original-probe-tests"
mkdir -p "$build_dir"
# Production supports iOS 14. The asynchronous ObjC AVFoundation accessors used
# for that deployment target are deprecated by newer SDKs, not removed.
xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-deprecated-declarations \
    -I src/Features/VideoQuality \
    tests/original_video_probe_test.m src/Features/VideoQuality/DKOriginalVideoProbe.m \
    src/Features/VideoQuality/DKOriginalVideoTypes.m \
    -framework Foundation -framework CoreFoundation -framework AVFoundation -framework CoreMedia -framework CoreVideo \
    -o "$build_dir/original-probe-test"
"$build_dir/original-probe-test"
