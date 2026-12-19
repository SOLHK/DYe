#!/usr/bin/env bash

set -euo pipefail

theos_dir=${THEOS_DIR:-"${GITHUB_WORKSPACE}/theos"}
theos_src=${THEOS_SRC:-"https://github.com/roothide/theos"}
theos_sdks=${THEOS_SDKS:-"https://github.com/theos/sdks"}
theos_sdks_branch=${THEOS_SDKS_BRANCH:-"master"}

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "Dye CI builds require a macOS runner." >&2
    exit 1
fi

# Theos resolves `latest` to the newest SDK across Xcode and ${THEOS}/sdks, and the theos/sdks
# repo tops out at iPhoneOS16.5.sdk — so the effective SDK is whatever Xcode the runner ships.
# Fail here with one clear line instead of a wall of `use of undeclared identifier` later.
min_ios_sdk=${DYKILLER_MIN_IOS_SDK:-26}
sdk_version=$(xcrun --sdk iphoneos --show-sdk-version)
if [[ "${sdk_version%%.*}" -lt "${min_ios_sdk}" ]]; then
    echo "Dye requires an iOS ${min_ios_sdk}+ SDK (UIGlassEffect / UICornerConfiguration); Xcode provides ${sdk_version}." >&2
    echo "  runner: $(sw_vers -productVersion), xcode: $(xcodebuild -version | head -1)" >&2
    exit 1
fi

export HOMEBREW_NO_AUTO_UPDATE=1
export HOMEBREW_NO_INSTALL_CLEANUP=1
export HOMEBREW_NO_ENV_HINTS=1

if ! command -v gmake >/dev/null 2>&1; then
    brew install make
fi
if ! command -v 7z >/dev/null 2>&1; then
    brew install p7zip
fi

local_bin="${HOME}/.local/bin"
mkdir -p "${local_bin}"
if ! command -v ldid >/dev/null 2>&1; then
    ldid_arch="x86_64"
    if [[ "$(uname -m)" == "arm64" ]]; then
        ldid_arch="arm64"
    fi
    ldid_url="https://github.com/ProcursusTeam/ldid/releases/download/v2.1.5-procursus8/ldid_macosx_${ldid_arch}"
    curl --fail --location --retry 5 --retry-all-errors --retry-delay 2 --connect-timeout 20 "${ldid_url}" -o "${local_bin}/ldid"
    chmod +x "${local_bin}/ldid"
fi

gnu_make_path="$(brew --prefix make)/libexec/gnubin"
if [[ -n "${GITHUB_PATH:-}" ]]; then
    echo "${local_bin}" >> "${GITHUB_PATH}"
    echo "${gnu_make_path}" >> "${GITHUB_PATH}"
fi
if [[ -n "${GITHUB_ENV:-}" ]]; then
    echo "THEOS=${theos_dir}" >> "${GITHUB_ENV}"
fi
export THEOS="${theos_dir}"
export PATH="${local_bin}:${gnu_make_path}:${PATH}"

if [[ ! -d "${theos_dir}/.git" ]]; then
    rm -rf "${theos_dir}"
    git clone "${theos_src}" "${theos_dir}" --recursive
else
    git -C "${theos_dir}" submodule update --init --recursive
fi

# Use the Logos revision selected by the build workflow.
git -C "${theos_dir}/vendor/logos" fetch origin "${THEOS_LOGOS_REV:?THEOS_LOGOS_REV must be set}"
git -C "${theos_dir}/vendor/logos" checkout --detach "${THEOS_LOGOS_REV}"
echo "Dye Logos revision: $(git -C "${theos_dir}/vendor/logos" rev-parse HEAD)"

mkdir -p "${theos_dir}/sdks"
if ! find "${theos_dir}/sdks" -maxdepth 1 -type d -name '*.sdk' | grep -q .; then
    work_dir=$(mktemp -d)
    trap 'rm -rf "${work_dir}"' EXIT

    archive="${work_dir}/sdks.zip"
    curl --fail --location --retry 5 --retry-all-errors --retry-delay 2 --connect-timeout 30 "${theos_sdks}/archive/${theos_sdks_branch}.zip" -o "${archive}"
    7z x "${archive}" "-o${work_dir}/sdks"

    find "${work_dir}/sdks" -maxdepth 2 -type d -name '*.sdk' -exec cp -R {} "${theos_dir}/sdks/" \;
fi

mkdir -p "${theos_dir}/bin"
if [[ -x "${local_bin}/ldid" ]]; then
    cp -f "${local_bin}/ldid" "${theos_dir}/bin/ldid"
    chmod +x "${theos_dir}/bin/ldid"
fi

echo "Dye Theos environment is ready at ${theos_dir}."
