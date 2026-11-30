#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dye-original-quality-tests"
mkdir -p "$build_dir"
failed=0
if cc -std=c11 -Wall -Wextra -Werror -pedantic tests/video_quality_logic_test.c -lm -o "$build_dir/quality-logic-test" && "$build_dir/quality-logic-test"; then
  echo 'PASS suite: quality-logic'
else
  failed=1
fi
# Run every independent regression to collect actionable errors in one CI pass.
# The final nonzero status is a required publication gate in build.yml.
for suite in protocol service transport probe playback; do
  if bash "tests/run-original-video-${suite}-tests.sh"; then
    echo "PASS suite: original-video-${suite}"
  else
    echo "FAIL suite: original-video-${suite}" >&2
    failed=1
  fi
done
if bash tests/run-media-original-download-tests.sh; then
  echo 'PASS suite: media-original-download'
else
  failed=1
fi
exit "$failed"
