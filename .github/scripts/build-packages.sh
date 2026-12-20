#!/usr/bin/env bash

set -euo pipefail

# The two Theos targets share .theos and must run sequentially.
for arch in arm64 arm64e; do
    echo "Building Dye ${arch} with $(command -v make)"
    make "selfsign-${arch}" FINALPACKAGE=1
done
