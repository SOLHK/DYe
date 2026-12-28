#!/usr/bin/env bash

# Publish one immutable build. Test releases must never become the stable Latest.
set -euo pipefail

version=$(awk -F': *' '$1 == "Version" { print $2; exit }' control)
name=$(awk -F': *' '$1 == "Name" { print $2; exit }' control)
branch=${SOURCE_HEAD_BRANCH:?SOURCE_HEAD_BRANCH must name the built branch}
source_sha=${RELEASE_TARGET_SHA:?RELEASE_TARGET_SHA must identify the built commit}

if [[ "$name" != "Dye" || ! "$version" =~ ^[0-9]+(\.[0-9]+)*((R|beta)[1-9][0-9]*)?$ ]]; then
    echo "Invalid Dye release name/version: ${name} ${version}" >&2
    exit 1
fi
if [[ ! "$source_sha" =~ ^[a-f0-9]{40}$ || "$(git rev-parse HEAD)" != "$source_sha" ]]; then
    echo "Release must be published from the exact built commit." >&2
    exit 1
fi

release_flags=()
case "$branch" in
    test)
        release_flags+=(--prerelease --latest=false)
        ;;
    main)
        if [[ "$version" =~ (R|beta)[1-9][0-9]*$ ]]; then
            echo "R-numbered or beta-numbered test versions cannot be published from main." >&2
            exit 1
        fi
        release_flags+=(--latest)
        ;;
    *)
        echo "Release publishing is limited to main and test." >&2
        exit 1
        ;;
esac

bash .github/scripts/verify-assets.sh
tag="${name}_${version}"
title="${name} ${version}"
remote_tag=$(git ls-remote --tags origin "refs/tags/${tag}")
if [[ "$branch" == test && -n "$remote_tag" ]]; then
    git fetch --no-tags origin "refs/tags/${tag}"
    if [[ "$(git rev-parse 'FETCH_HEAD^{commit}')" != "$source_sha" ]]; then
        tag="${tag}-test-${source_sha:0:7}"
        title="${title} (test ${source_sha:0:7})"
        remote_tag=$(git ls-remote --tags origin "refs/tags/${tag}")
    fi
fi
# Preserve the immutable test tag/artifacts when main promotes the same version.
# Build and publish an independent stable tag pointing at the verified main commit.
if [[ "$branch" == main && -n "$remote_tag" ]]; then
    existing_prerelease=$(gh release view "$tag" --json isPrerelease --jq .isPrerelease 2>/dev/null || true)
    if [[ "$existing_prerelease" == true ]]; then
        tag="${tag}-stable"
        remote_tag=$(git ls-remote --tags origin "refs/tags/${tag}")
    fi
fi
if gh release view "$tag" >/dev/null 2>&1; then
    echo "Release ${tag} already exists; refusing to replace it or its assets." >&2
    exit 1
fi

if [[ -n "$remote_tag" ]]; then
    git fetch --no-tags origin "refs/tags/${tag}"
    if [[ "$(git rev-parse 'FETCH_HEAD^{commit}')" != "$source_sha" ]]; then
        echo "Tag ${tag} already points to a different commit; refusing to move it." >&2
        exit 1
    fi
else
    # Push the commit directly as a lightweight tag; no local or remote force update.
    git push origin "${source_sha}:refs/tags/${tag}"
fi

gh release create "$tag" \
    "packages/${name}_${version}_arm64.dylib" \
    "packages/${name}_${version}_arm64e.dylib" \
    --verify-tag \
    --target "$source_sha" \
    --title "$title" \
    --notes-file release-notes.md \
    "${release_flags[@]}"
