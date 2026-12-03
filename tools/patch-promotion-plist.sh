#!/usr/bin/env bash
#
# patch-promotion-plist.sh
# Pre-sign helper for unpacked iOS host .app bundles (before IPA re-signing).
# Sets, checks, or reverts CADisableMinimumFrameDurationOnPhone in the host
# app's Info.plist without modifying Dye.plist or signed on-device bundles.
#
# Usage:
#   bash tools/patch-promotion-plist.sh --check  /path/to/Aweme.app
#   bash tools/patch-promotion-plist.sh --apply  /path/to/Aweme.app
#   bash tools/patch-promotion-plist.sh --revert /path/to/Aweme.app
#

set -euo pipefail

usage() {
    cat >&2 <<'EOF'
Usage: patch-promotion-plist.sh <--check|--apply|--revert> <AppBundle.app | Info.plist>
EOF
    exit 2
}

[[ $# -eq 2 ]] || usage
mode="$1"
target="$2"

if [[ -d "$target" && -f "$target/Info.plist" ]]; then
    plist="$target/Info.plist"
elif [[ -f "$target" ]]; then
    plist="$target"
else
    echo "error: Info.plist not found at: $target" >&2
    exit 1
fi

case "$mode" in
    --check|--apply|--revert) ;;
    *) usage ;;
esac

python3 - "$mode" "$plist" <<'PY'
import plistlib
import sys

mode, path = sys.argv[1], sys.argv[2]
KEY = "CADisableMinimumFrameDurationOnPhone"

with open(path, "rb") as f:
    raw = f.read()

fmt = plistlib.FMT_BINARY if raw.startswith(b"bplist") else plistlib.FMT_XML
data = plistlib.loads(raw)
if not isinstance(data, dict):
    print(f"error: root of {path} is not a plist dictionary", file=sys.stderr)
    sys.exit(1)

if mode == "--check":
    val = data.get(KEY)
    if val is True:
        print(f"OK: {path} has {KEY} = true")
        sys.exit(0)
    print(f"MISSING_OR_FALSE: {path} has {KEY} = {val!r}")
    sys.exit(1)

if mode == "--apply":
    data[KEY] = True
    with open(path, "wb") as f:
        plistlib.dump(data, f, fmt=fmt, sort_keys=False)
    with open(path, "rb") as f:
        verify = plistlib.load(f)
    if verify.get(KEY) is not True:
        print(f"error: verification failed for {path}", file=sys.stderr)
        sys.exit(1)
    print(f"APPLIED: {path} now has {KEY} = true (remember to re-sign the .app/.ipa)")
    sys.exit(0)

if mode == "--revert":
    if KEY in data:
        del data[KEY]
        with open(path, "wb") as f:
            plistlib.dump(data, f, fmt=fmt, sort_keys=False)
        print(f"REVERTED: removed {KEY} from {path}")
    else:
        print(f"UNCHANGED: {KEY} was not present in {path}")
    sys.exit(0)
PY
