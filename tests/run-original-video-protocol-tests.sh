#!/usr/bin/env bash
set -euo pipefail

# Foundation-only executable: run the production parser on a macOS CI runner.
# Linux cannot execute Apple Foundation; absence of Xcode is a failure, never a pass.
build_dir="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dye-original-protocol-tests"
mkdir -p "$build_dir"
xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Wextra -Werror \
    -I src/Features/VideoQuality \
    tests/original_video_protocol_test.m src/Features/VideoQuality/DKOriginalVideoProtocol.m \
    src/Features/VideoQuality/DKOriginalVideoTypes.m \
    -framework Foundation -framework CoreFoundation -o "$build_dir/original-protocol-test"
"$build_dir/original-protocol-test"
