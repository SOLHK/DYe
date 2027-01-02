#!/usr/bin/env bash
set -euo pipefail

build_dir="${RUNNER_TEMP}/dye-refresh-rate-test"
results="${RUNNER_TEMP}/dye-ui-results"
app="${build_dir}/DyeRefreshRateTests.app"
mkdir -p "$app" "$results"

# 1. Pure C11 policy, classification, intent, and ring-buffer tests.
cc -std=c11 -O2 -Wall -Wextra -Werror -pedantic tests/refresh_rate_policy_test.c -lm -o "$build_dir/refresh-policy"
"$build_dir/refresh-policy"

# 2. Pre-sign Info.plist helper verification (--check, --apply, --check, --revert, --check).
mock_app="${build_dir}/MockHost.app"
mkdir -p "$mock_app"
cat > "$mock_app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.ss.iphone.ugc.Aweme</string>
</dict></plist>
PLIST
if bash tools/patch-promotion-plist.sh --check "$mock_app" >/dev/null 2>&1; then
    echo "Expected --check to fail before --apply" >&2
    exit 1
fi
bash tools/patch-promotion-plist.sh --apply "$mock_app"
bash tools/patch-promotion-plist.sh --check "$mock_app"
bash tools/patch-promotion-plist.sh --revert "$mock_app"
if bash tools/patch-promotion-plist.sh --check "$mock_app" >/dev/null 2>&1; then
    echo "Expected --check to fail after --revert" >&2
    exit 1
fi

# 3. iOS 26 simulator UIKit runtime test for DKRefreshRateCoordinator.
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
version=$(awk -F': *' '$1 == "Version" { print $2; exit }' control)
xcrun --sdk iphonesimulator clang -target "$(uname -m)-apple-ios26.0-simulator" \
    -isysroot "$sdk" -I src/Shared/ThirdParty -c src/Shared/ThirdParty/fishhook.c -o "$build_dir/fishhook.o"
xcrun --sdk iphonesimulator clang -target "$(uname -m)-apple-ios26.0-simulator" \
    -isysroot "$sdk" -fobjc-arc -Wall -Wextra -Werror -Wno-deprecated-declarations \
    "-DDK_VERSION=@\"${version}\"" \
    -I src/Features/RefreshRate -I src/Debug -I src/Shared -I src/Shared/ThirdParty -I src/Settings -I src/Headers \
    tests/refresh_rate_coordinator_test.m \
    src/Features/RefreshRate/DKRefreshRateCoordinator.m \
    "$build_dir/fishhook.o" \
    -framework UIKit -framework Foundation -framework QuartzCore -framework AVFoundation -framework CoreFoundation \
    -o "$app/DyeRefreshRateTests"

cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.dye.refresh-rate-tests</string>
<key>CFBundleExecutable</key><string>DyeRefreshRateTests</string>
<key>CFBundleName</key><string>DyeRefreshRateTests</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSRequiresIPhoneOS</key><true/>
<key>UILaunchScreen</key><dict/>
<key>UIDeviceFamily</key><array><integer>1</integer></array>
<key>UISupportedInterfaceOrientations</key><array><string>UIInterfaceOrientationPortrait</string></array>
</dict></plist>
PLIST

codesign --force --sign - "$app"
xcrun simctl list devices available -j > "$build_dir/devices.json"
device=$(python3 - "$build_dir/devices.json" <<'PY'
import json, sys
candidates = []
for runtime, devices in json.load(open(sys.argv[1]))['devices'].items():
    if 'iOS-' not in runtime or int(runtime.split('iOS-')[-1].split('-')[0]) < 26:
        continue
    candidates.extend(d for d in devices if d['isAvailable'] and d['name'].startswith('iPhone'))
if not candidates:
    raise SystemExit('No available iOS 26+ simulator')
print(sorted(candidates, key=lambda d: (d['state'] != 'Booted', 'Pro Max' not in d['name']))[0]['udid'])
PY
)
state=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; ident=sys.argv[1]; print(next(d["state"] for v in json.load(sys.stdin)["devices"].values() for d in v if d["udid"]==ident))' "$device")
if [[ "$state" != "Booted" ]]; then xcrun simctl boot "$device"; fi
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
xcrun simctl terminate "$device" dev.dye.refresh-rate-tests 2>/dev/null || true
container=$(xcrun simctl get_app_container "$device" dev.dye.refresh-rate-tests data)
rm -f "$container/Documents/refresh-rate-result.txt" "$results/refresh-rate-result.txt"
xcrun simctl launch "$device" dev.dye.refresh-rate-tests
for attempt in {1..60}; do
    if [[ -f "$container/Documents/refresh-rate-result.txt" ]]; then break; fi
    sleep 1
done
if [[ ! -f "$container/Documents/refresh-rate-result.txt" ]]; then
    echo 'Refresh-rate UIKit test app produced no result' >&2
    exit 1
fi
cp "$container/Documents/refresh-rate-result.txt" "$results/"
cat "$results/refresh-rate-result.txt"
grep -q '^PASS ' "$results/refresh-rate-result.txt"
