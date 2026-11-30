#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
work="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dye-original-playback-tests"
mkdir -p "$work"
cc -std=c11 -Wall -Wextra -Werror -pedantic tests/original_video_playback_state_test.c -lm -o "$work/playback-state-test"
"$work/playback-state-test"

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo 'Original-video playback runtime tests require macOS Foundation and Network.framework.' >&2
    exit 1
fi
version=$(awk -F': *' '$1 == "Version" { print $2; exit }' control)
if [[ -z "$version" || ! "$version" =~ ^[0-9A-Za-z.+~_-]+$ ]]; then
    echo 'Unable to read a valid test version from control.' >&2
    exit 1
fi
xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Wextra -Werror \
    "-DDK_VERSION=@\"${version}\"" \
    -Wno-deprecated-declarations -Wno-unused-variable -Wno-unused-parameter \
    -I src/Features/VideoQuality -I src/Shared \
    tests/original_video_playback_test.m \
    src/Features/VideoQuality/DKVideoQualityRuntime.m \
    src/Features/VideoQuality/DKOriginalVideoTypes.m \
    src/Features/VideoQuality/DKOriginalVideoProtocol.m \
    -framework Foundation -framework Network -o "$work/playback-test"
"$work/playback-test"
