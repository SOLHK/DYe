#!/usr/bin/env bash

set -euo pipefail

version=$(awk -F': *' '$1 == "Version" { print $2; exit }' control)
name=$(awk -F': *' '$1 == "Name" { print $2; exit }' control)
if [[ -z "${version}" || -z "${name}" ]]; then
    echo "Unable to read Name or Version from control." >&2
    exit 1
fi

expected_assets=(
    "packages/${name}_${version}_arm-rootful.deb"
    "packages/${name}_${version}_arm64-rootless.deb"
    "packages/${name}_${version}_arm64e-roothide.deb"
    "packages/${name}_${version}.dylib"
)
expected_deb_count=3
expected_dylib_count=1
if [[ "${GITHUB_REF_NAME:-}" == test || "${SOURCE_HEAD_BRANCH:-}" == test || -f "packages/${name}_${version}_rootful-arm64.deb" ]]; then
    expected_assets=()
    for arch in arm64 arm64e; do
        for scheme in rootful rootless roothide; do
            expected_assets+=("packages/${name}_${version}_${scheme}-${arch}.deb")
        done
        expected_assets+=("packages/${name}_${version}_${arch}.dylib")
    done
    expected_deb_count=6
    expected_dylib_count=2
fi

for asset in "${expected_assets[@]}"; do
    if [[ ! -f "${asset}" ]]; then
        echo "Missing expected asset: ${asset}" >&2
        find packages -maxdepth 1 -type f -print 2>/dev/null | sort >&2
        exit 1
    fi
done

deb_count=$(find packages -maxdepth 1 -type f -name '*.deb' | wc -l | tr -d ' ')
dylib_count=$(find packages -maxdepth 1 -type f -name '*.dylib' | wc -l | tr -d ' ')
if [[ "${deb_count}" != "${expected_deb_count}" || "${dylib_count}" != "${expected_dylib_count}" ]]; then
    echo "Expected ${expected_deb_count} deb files and ${expected_dylib_count} dylib files, found ${deb_count} deb and ${dylib_count} dylib." >&2
    find packages -maxdepth 1 -type f -print | sort >&2
    exit 1
fi

printf 'Verified asset: %s\n' "${expected_assets[@]}"
