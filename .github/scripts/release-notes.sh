#!/usr/bin/env bash

set -euo pipefail

notes_file=${1:-release-notes.md}
version=$(awk -F': *' '$1 == "Version" { print $2; exit }' control)
name=$(awk -F': *' '$1 == "Name" { print $2; exit }' control)
release_sha=${RELEASE_SHA:-${GITHUB_SHA:-HEAD}}

if [[ -z "${version}" || -z "${name}" ]]; then
    echo "Unable to read Name or Version from control." >&2
    exit 1
fi

cat > "${notes_file}" <<NOTES
## ${name} ${version}

- Commit: \`${release_sha}\`
- Rootful: \`${name}_${version}_arm-rootful.deb\`
- Rootless: \`${name}_${version}_arm64-rootless.deb\`
- Roothide: \`${name}_${version}_arm64e-roothide.deb\`
- Dylib: \`${name}_${version}.dylib\`
NOTES

if [[ -f CHANGELOG.md ]]; then
    awk -v version="$version" '$0 == "## " version { active=1; next } active && /^## / { exit } active { print }' CHANGELOG.md >> "$notes_file"
fi
