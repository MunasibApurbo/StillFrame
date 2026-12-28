#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

BUNDLE_ID="${BUNDLE_ID:-io.github.munasibapurbo.stillframe}"
[[ "$BUNDLE_ID" =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ ]] || { echo "Invalid bundle identifier" >&2; exit 1; }
swift build -c release --product Stillframe
bin_dir="$(swift build -c release --show-bin-path)"
mkdir -p build
stage="$(mktemp -d "$PWD/build/.package.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
bundle="$stage/Still Frame.app"
assets="$bundle/Contents/Resources"
mkdir -p "$bundle/Contents/MacOS" "$assets"
install -m 755 "$bin_dir/Stillframe" "$bundle/Contents/MacOS/Stillframe"
cp Resources/Info.plist "$bundle/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$bundle/Contents/Info.plist"
plutil -replace CFBundleURLTypes.0.CFBundleURLName -string "$BUNDLE_ID" "$bundle/Contents/Info.plist"
if [[ -n "${SUITE_RELEASE_URL:-}" ]]; then
    [[ "$SUITE_RELEASE_URL" == https://* ]] || { echo "Release URL requires HTTPS" >&2; exit 1; }
    plutil -replace SuiteReleasePage -string "$SUITE_RELEASE_URL" "$bundle/Contents/Info.plist"
fi
if [[ -n "${APP_BUILD:-}" ]]; then
    [[ "$APP_BUILD" =~ ^[1-9][0-9]*$ ]] || { echo "Invalid build number" >&2; exit 1; }
    plutil -replace CFBundleVersion -string "$APP_BUILD" "$bundle/Contents/Info.plist"
fi
find Sources/Stillframe/Assets -maxdepth 1 -type f ! -name '.*' -exec cp {} "$assets/" \;

generate_stillframe_icon() {
    cat Sources/Stillframe/UI/StillFrameLogo.swift Scripts/MakeIcon.swift | swift - "$1"
}
if xcrun --find actool >/dev/null 2>&1; then
    generate_stillframe_icon "$stage/Stillframe.icon"
    xcrun actool "$stage/Stillframe.icon" --compile "$assets" \
        --platform macosx --minimum-deployment-target 26.0 --app-icon Stillframe \
        --output-partial-info-plist "$stage/icon-info.plist" --output-format human-readable-text
    plutil -insert CFBundleIconName -string Stillframe "$bundle/Contents/Info.plist"
    test -s "$assets/Assets.car"
else
    echo "Full Xcode unavailable. Packaging the light icon only." >&2
    generate_stillframe_icon "$stage/Stillframe.iconset"
    iconutil -c icns "$stage/Stillframe.iconset" -o "$assets/Stillframe.icns"
fi
test -s "$assets/Stillframe.icns"

sign_identity="${CODESIGN_IDENTITY:--}"
flags=(--force --options runtime --entitlements Scripts/Stillframe.entitlements)
if [[ "$sign_identity" == "Developer ID Application:"* ]]; then flags+=(--timestamp); fi
codesign "${flags[@]}" --sign "$sign_identity" --identifier "$BUNDLE_ID" "$bundle"
codesign --verify --deep --strict "$bundle"
dest="build/Still Frame.app"
if [[ -e "$dest" ]]; then mv "$dest" "$stage/previous.app"; fi
if ! mv "$bundle" "$dest"; then
    trap - EXIT
    if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$dest"; fi
    exit 1
fi
echo "Built $dest (signed with: $sign_identity)"
