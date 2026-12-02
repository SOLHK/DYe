#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "SKIP: Smart Modules Integration tests require macOS" >&2
    exit 77
fi
build_dir="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dye-smart-integration-tests"
mkdir -p "$build_dir"
xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Wextra -Werror \
    -I src/Features/ContentFilter -I src/Features/SmartPlayback -I src/Features/MediaInfoExport \
    -I src/Features/VideoQuality -I src/Shared -I src/Settings \
    tests/smart_integration_test.m \
    src/Features/ContentFilter/DKSmartFeedFilterPolicy.m \
    src/Features/SmartPlayback/DKSmartPlaybackPolicy.m \
    src/Features/MediaInfoExport/DKMediaWorkInfoExport.m \
    src/Features/VideoQuality/DKOriginalVideoTypes.m \
    src/Features/VideoQuality/DKOriginalVideoProtocol.m \
    src/Shared/DKFeedPagingArbiter.m \
    src/Settings/DKSettingsValue.m \
    src/Shared/DKColorHex.m \
    src/Shared/DKSVGImage.m \
    -framework Foundation -framework CoreFoundation -framework CoreGraphics -framework ImageIO \
    -o "$build_dir/smart-integration-test"
"$build_dir/smart-integration-test"
