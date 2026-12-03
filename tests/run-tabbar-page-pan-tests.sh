#!/usr/bin/env bash
set -euo pipefail

build_dir="${RUNNER_TEMP}/dye-page-pan-test"
results="${RUNNER_TEMP}/dye-ui-results"
app="${build_dir}/DyePagePanTests.app"
mkdir -p "$app" "$results"
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun --sdk iphonesimulator clang -target "$(uname -m)-apple-ios26.0-simulator" \
    -isysroot "$sdk" -fobjc-arc -Wall -Wextra -Werror -Wno-deprecated-declarations \
    -I src/Features/TabBar -I src/Features/Progress -I src/Shared \
    tests/tabbar_page_pan_test.m src/Features/TabBar/DKTabBarPagePan.m \
    tests/feed_dock_text_layout_test.m src/Features/Progress/DKFeedDockTextLayout.m src/Shared/DKViewAdjust.m \
    -framework UIKit -framework Foundation -framework CoreGraphics -framework CoreText -framework QuartzCore -o "$app/DyePagePanTests"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.dye.page-pan-tests</string>
<key>CFBundleExecutable</key><string>DyePagePanTests</string>
<key>CFBundleName</key><string>DyePagePanTests</string>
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
xcrun simctl terminate "$device" dev.dye.page-pan-tests 2>/dev/null || true
container=$(xcrun simctl get_app_container "$device" dev.dye.page-pan-tests data)
rm -f "$container/Documents/page-pan-result.txt" "$container/Documents/feed-dock-text-result.txt" \
    "$container/Documents/"feed-dock-text-*.png "$results/feed-dock-text-result.txt"
xcrun simctl launch "$device" dev.dye.page-pan-tests
for attempt in {1..60}; do
    if [[ -f "$container/Documents/page-pan-result.txt" ]]; then break; fi
    sleep 1
done
if [[ ! -f "$container/Documents/page-pan-result.txt" ]]; then
    echo 'Multi-page TabBar pan UIKit test app produced no result' >&2
    exit 1
fi
cp "$container/Documents/page-pan-result.txt" "$results/"
for screenshot in "$container/Documents/"feed-dock-text-*.png; do
    if [[ -f "$screenshot" ]]; then cp "$screenshot" "$results/"; fi
done
cat "$results/page-pan-result.txt"
if [[ -f "$container/Documents/feed-dock-text-result.txt" ]]; then
    cp "$container/Documents/feed-dock-text-result.txt" "$results/"
    cat "$results/feed-dock-text-result.txt"
fi
grep -q '^PASS ' "$results/page-pan-result.txt"
grep -q '^PASS ' "$results/feed-dock-text-result.txt"
