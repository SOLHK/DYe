#!/usr/bin/env bash

set -euo pipefail

rm -rf packages
mkdir -p packages

for scheme in rootful rootless roothide; do
    if [[ "${GITHUB_REF_NAME:-}" == test ]]; then
        for arch in arm64 arm64e; do
            make "package-${scheme}" FINALPACKAGE=1 DYKILLER_PACKAGE_ARCH="${arch}"
        done
    else
        make "package-${scheme}" FINALPACKAGE=1
    fi
done
