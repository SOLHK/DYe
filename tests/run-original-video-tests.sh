#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dye-original-quality-tests"
mkdir -p "$build_dir"
cc -std=c11 -Wall -Wextra -Werror -pedantic tests/video_quality_logic_test.c -lm -o "$build_dir/quality-logic-test"
"$build_dir/quality-logic-test"
bash tests/run-original-video-protocol-tests.sh
bash tests/run-original-video-service-tests.sh
bash tests/run-original-video-transport-tests.sh
bash tests/run-original-video-probe-tests.sh
bash tests/run-original-video-playback-tests.sh
bash tests/run-media-original-download-tests.sh
