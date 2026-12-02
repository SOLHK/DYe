#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "SKIP: Media & Work Info Export Foundation/AVFoundation tests require macOS" >&2
    exit 77
fi
build_dir="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dye-media-info-export-tests"
mkdir -p "$build_dir"
xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-deprecated-declarations \
    -I src/Features/MediaInfoExport -I src/Features/VideoQuality -I src/Shared -I src/Settings \
    tests/media_work_info_export_test.m \
    src/Features/MediaInfoExport/DKMediaWorkInfoExport.m \
    src/Features/VideoQuality/DKOriginalVideoTypes.m \
    src/Features/VideoQuality/DKOriginalVideoProtocol.m \
    src/Features/VideoQuality/DKOriginalVideoProbe.m \
    src/Settings/DKSettingsValue.m \
    src/Shared/DKColorHex.m \
    src/Shared/DKSVGImage.m \
    -framework Foundation -framework CoreFoundation -framework CoreGraphics -framework ImageIO \
    -framework AVFoundation -framework CoreMedia -framework CoreVideo \
    -o "$build_dir/media-work-info-export-test"
"$build_dir/media-work-info-export-test"
