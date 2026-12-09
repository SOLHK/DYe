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
    "packages/${name}_arm64.dylib"
    "packages/${name}_arm64e.dylib"
)

for asset in "${expected_assets[@]}"; do
    if [[ ! -f "${asset}" ]]; then
        echo "Missing expected asset: ${asset}" >&2
        find packages -maxdepth 1 -type f -print 2>/dev/null | sort >&2
        exit 1
    fi
done

deb_count=$(find packages -maxdepth 1 -type f -name '*.deb' | wc -l | tr -d ' ')
dylib_count=$(find packages -maxdepth 1 -type f -name '*.dylib' | wc -l | tr -d ' ')
if [[ "${deb_count}" != 3 || "${dylib_count}" != 2 ]]; then
    echo "Expected 3 deb files and 2 dylib files, found ${deb_count} deb and ${dylib_count} dylib." >&2
    find packages -maxdepth 1 -type f -print | sort >&2
    exit 1
fi

for arch in arm64 arm64e; do
    asset="packages/${name}_${arch}.dylib"
    header=$(od -An -N16 -tx1 "${asset}" | tr -d '[:space:]')
    if [[ "${arch}" == arm64 ]]; then subtype=000000; else subtype=020000; fi
    if [[ "${header}" != cffaedfe0c000001"${subtype}"??06000000 ]]; then
        echo "Expected a single-architecture ${arch} Mach-O dylib: ${asset}" >&2
        exit 1
    fi
done

printf 'Verified asset: %s\n' "${expected_assets[@]}"
