#!/usr/bin/env bash
set -euo pipefail
build_dir="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dye-original-transport-tests"
mkdir -p "$build_dir"
xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Wextra -Werror \
    -I src/Features/VideoQuality \
    tests/original_video_transport_test.m src/Features/VideoQuality/DKOriginalVideoTransport.m \
    src/Features/VideoQuality/DKOriginalVideoTypes.m src/Features/VideoQuality/DKOriginalVideoProtocol.m \
    -framework Foundation -framework CoreFoundation -framework Network -o "$build_dir/original-transport-test"
"$build_dir/original-transport-test"
