#!/usr/bin/env bash
set -euo pipefail

build_dir="${RUNNER_TEMP}/dye-ui-test"
results="${RUNNER_TEMP}/dye-ui-results"
app="${build_dir}/DyeLayoutTests.app"
mkdir -p "$app" "$results"
cc -std=c11 -Wall -Wextra -Werror tests/smart_immersion_state_test.c -o "$build_dir/immersion-state"
"$build_dir/immersion-state"
cc -std=c11 -O2 -Wall -Wextra -Werror -pedantic tests/dock_motion_trajectory_test.c -lm -o "$build_dir/dock-motion"
"$build_dir/dock-motion" "$results/dock-frames.tsv" "$results/dock-summary.tsv"
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
includes=()
while IFS= read -r directory; do includes+=("-I${directory}"); done < <(find src -type d)
perl "$THEOS/vendor/logos/bin/logos.pl" -c generator=internal \
    src/Features/VideoFullscreen/DKProgressUnderline.xm > "$build_dir/DKProgressUnderline.mm"
cp src/Features/Interaction/DKInfoAppearance.xm "$build_dir/DKInfoAppearance.m"
perl "$THEOS/vendor/logos/bin/logos.pl" -c generator=internal \
    src/Features/Interaction/DKInteractionAppearance.xm > "$build_dir/DKInteractionAppearance.mm"
perl "$THEOS/vendor/logos/bin/logos.pl" -c generator=internal \
    src/Features/Interaction/DKElementStackHooks.xm > "$build_dir/DKElementStackHooks.mm"
perl "$THEOS/vendor/logos/bin/logos.pl" -c generator=internal \
    src/Features/Progress/DKProgressOffset.xm > "$build_dir/DKProgressOffset.mm"
perl "$THEOS/vendor/logos/bin/logos.pl" -c generator=internal \
    src/Features/Progress/DKRelatedBarOffset.xm > "$build_dir/DKRelatedBarOffset.mm"
perl "$THEOS/vendor/logos/bin/logos.pl" -c generator=internal \
    src/Features/Progress/DKProgressContainerHooks.xm > "$build_dir/DKProgressContainerHooks.mm"
perl "$THEOS/vendor/logos/bin/logos.pl" -c generator=internal \
    src/Features/Progress/DKStoryProgressHooks.xm > "$build_dir/DKStoryProgressHooks.mm"
perl "$THEOS/vendor/logos/bin/logos.pl" -c generator=internal \
    src/Features/SmartClean/DKSmartCleanChrome.xm > "$build_dir/DKSmartCleanChrome.mm"
perl "$THEOS/vendor/logos/bin/logos.pl" -c generator=internal \
    src/Features/PlaybackClean/DKPlaybackClean.xm > "$build_dir/DKPlaybackClean.mm"
perl "$THEOS/vendor/logos/bin/logos.pl" -c generator=internal \
    src/Features/PlaybackClean/DKPlaybackCatalogHooks.xm > "$build_dir/DKPlaybackCatalogHooks.mm"
perl "$THEOS/vendor/logos/bin/logos.pl" -c generator=internal \
    src/Features/Interaction/DKElementRowHiding.xm > "$build_dir/DKElementRowHiding.mm"
version=$(awk -F': *' '$1 == "Version" { print $2; exit }' control)
xcrun --sdk iphonesimulator clang -target "$(uname -m)-apple-ios26.0-simulator" \
    -isysroot "$sdk" -fobjc-arc -Wno-incomplete-implementation "-DDK_VERSION=@\"${version}\"" \
    "${includes[@]}" tests/playback_glass_test.m tests/playback_glass_author_fixture.mm "$build_dir/DKProgressUnderline.mm" \
    "$build_dir/DKInfoAppearance.m" "$build_dir/DKInteractionAppearance.mm" \
    "$build_dir/DKElementStackHooks.mm" \
    "$build_dir/DKProgressOffset.mm" "$build_dir/DKRelatedBarOffset.mm" \
    "$build_dir/DKProgressContainerHooks.mm" "$build_dir/DKStoryProgressHooks.mm" \
    "$build_dir/DKSmartCleanChrome.mm" src/Features/TabBar/DKTabBarPagePan.m \
    src/Features/Progress/DKFeedDockTextLayout.m \
    src/Features/PlaybackClean/DKRelatedBarBackground.m \
    src/Features/PlaybackClean/DKPlaybackCleanRules.m \
    "$build_dir/DKPlaybackClean.mm" "$build_dir/DKPlaybackCatalogHooks.mm" "$build_dir/DKElementRowHiding.mm" src/Features/PlaybackClean/DKPlaybackCatalog.m \
    src/Features/VideoFullscreen/DKFeedCardFit.m \
    src/Features/VideoFullscreen/DKVideoSearchGeometry.m \
    src/Features/Interaction/DKInteractionIconRules.m \
    src/Features/MediaSave/DKMediaSaveRuntime.m -Wl,-dead_strip \
    src/Features/SmartClean/DKSmartCleanPolicy.m \
    src/Features/SmartClean/DKSmartCleanRuntime.m \
    src/Features/TopBar/DKTopBarGlassPadSearch.m \
    src/Settings/DKSettingsValue.m src/Shared/DKColorHex.m src/Shared/DKSVGImage.m \
    src/Shared/DKViewAdjust.m \
    -framework UIKit -framework Foundation -framework QuartzCore -framework CoreGraphics -framework CoreText -framework ImageIO \
    -lc++ -o "$app/DyeLayoutTests"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.dye.layout-tests</string>
<key>CFBundleExecutable</key><string>DyeLayoutTests</string>
<key>CFBundleName</key><string>DyeLayoutTests</string>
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
for runtime, devices in json.load(open(sys.argv[1]))['devices'].items():
    if 'iOS-' not in runtime or int(runtime.split('iOS-')[-1].split('-')[0]) < 26:
        continue
    for device in sorted(devices, key=lambda d: 'Pro Max' not in d['name']):
        if device['isAvailable'] and device['name'].startswith('iPhone'):
            print(device['udid'])
            sys.exit(0)
raise SystemExit('No available iOS 26+ simulator')
PY
)
state=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; ident=sys.argv[1]; print(next(d["state"] for v in json.load(sys.stdin)["devices"].values() for d in v if d["udid"]==ident))' "$device")
if [[ "$state" != "Booted" ]]; then xcrun simctl boot "$device"; fi
xcrun simctl bootstatus "$device" -b
# Use a separate bundle for the synthetic player: these mock class names must not
# leak into the glass layout runner. Both exercise the shipping code via Logos.
session_app="$build_dir/DyePlaybackTests.app"
mkdir -p "$session_app"
sed -e 's/DyeLayoutTests/DyePlaybackTests/g' -e 's/dev.dye.layout-tests/dev.dye.playback-tests/g' \
    "$app/Info.plist" > "$session_app/Info.plist"
session_hooks=()
for source in DKSmartPlaybackHooks DKNativePressSpeed DKForegroundPause; do
    perl "$THEOS/vendor/logos/bin/logos.pl" -c generator=internal \
        "src/Features/SmartPlayback/$source.xm" > "$build_dir/$source.mm"
    session_hooks+=("$build_dir/$source.mm")
done
xcrun --sdk iphonesimulator clang -target "$(uname -m)-apple-ios26.0-simulator" \
    -isysroot "$sdk" -fobjc-arc -Wno-incomplete-implementation "-DDK_VERSION=@\"$version\"" \
    "${includes[@]}" tests/playback_session_test.m "${session_hooks[@]}" \
    src/Features/SmartPlayback/DKSmartPlaybackPolicy.m src/Features/SmartPlayback/DKPlaybackSession.m \
    src/Features/ContentFilter/DKContentFilterRuntime.m src/Shared/DKFeedPagingArbiter.m \
    src/Settings/DKSettingsValue.m src/Shared/DKColorHex.m src/Shared/DKSVGImage.m \
    -framework UIKit -framework Foundation -framework CoreFoundation -framework QuartzCore \
    -framework CoreGraphics -framework AVFAudio -framework ImageIO -lc++ -o "$session_app/DyePlaybackTests"
codesign --force --sign - "$session_app"
xcrun simctl install "$device" "$session_app"
session_data=$(xcrun simctl get_app_container "$device" dev.dye.playback-tests data)
rm -f "$session_data/Documents/result.txt"
xcrun simctl launch "$device" dev.dye.playback-tests
for attempt in {1..60}; do
    if [[ -f "$session_data/Documents/result.txt" ]]; then break; fi
    sleep 1
done
cp "$session_data/Documents/result.txt" "$results/playback-session.txt"
cat "$results/playback-session.txt"
xcrun simctl terminate "$device" dev.dye.playback-tests
grep -qx PASSED "$results/playback-session.txt"

xcrun simctl install "$device" "$app"
xcrun simctl terminate "$device" dev.dye.layout-tests 2>/dev/null || true
container=$(xcrun simctl get_app_container "$device" dev.dye.layout-tests data)
rm -f "$container/Documents/result.txt" "$container/Documents/playback-glass.png" \
    "$results/result.txt" "$results/playback-glass.png"
xcrun simctl launch "$device" dev.dye.layout-tests
for attempt in {1..60}; do
    if [[ -f "$container/Documents/result.txt" ]]; then break; fi
    sleep 1
done
if [[ -f "$container/Documents/playback-glass.png" ]]; then
    cp "$container/Documents/playback-glass.png" "$results/"
fi
if [[ ! -f "$container/Documents/result.txt" ]]; then
    echo 'UIKit test app produced no result' >&2
    exit 1
fi
cp "$container/Documents/result.txt" "$results/"
cat "$results/result.txt"
grep -q '^PASS ' "$results/result.txt"

for stage in seed light immersive native; do
    xcrun simctl terminate "$device" dev.dye.layout-tests
    rm -f "$container/Documents/result.txt"
    xcrun simctl launch "$device" dev.dye.layout-tests --clean-relaunch "$stage"
    for attempt in {1..45}; do
        if [[ -f "$container/Documents/result.txt" ]]; then break; fi
        sleep 1
    done
    cat "$container/Documents/result.txt"
    grep -q "^PASS cold launch $stage$" "$container/Documents/result.txt"
    cp "$container/Documents/result.txt" "$results/relaunch-$stage.txt"
done
