#!/usr/bin/env bash
set -euo pipefail
build_dir="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dye-original-service-tests"
mkdir -p "$build_dir"
xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Wextra -Werror \
  -I src/Features/VideoQuality -I src/Shared \
  tests/original_video_service_test.m src/Features/VideoQuality/DKOriginalVideoService.m \
  src/Features/VideoQuality/DKOriginalVideoTypes.m src/Features/VideoQuality/DKOriginalVideoProtocol.m \
  -framework Foundation -framework CoreFoundation -o "$build_dir/original-service-test"
"$build_dir/original-service-test"
