#!/usr/bin/env bash
# Builds, optionally Developer ID-signs, packages into a compressed DMG, and
# optionally notarizes Still Frame v2.1.
#
# Environment variables:
#   CODESIGN_IDENTITY   Optional signing identity (e.g. "Developer ID Application: Name (TEAMID)")
#   NOTARY_PROFILE      Optional xcrun notarytool keychain profile name (requires Developer ID cert)
#   DMG_PATH            Optional output DMG path (default: build/StillFrame-v2.1.dmg)
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
DMG_PATH="${DMG_PATH:-build/StillFrame-v${VERSION}.dmg}"
APP_BUNDLE="build/Still Frame.app"
SIGN_IDENTITY="${CODESIGN_IDENTITY:-}"

if [[ -n "${NOTARY_PROFILE:-}" && "${CODESIGN_IDENTITY:-}" != "Developer ID Application:"* ]]; then
  echo "Notarization requires a Developer ID Application identity." >&2
  exit 1
fi

bash Scripts/build.sh

codesign --verify --deep --strict "$APP_BUNDLE"

[[ "$DMG_PATH" == *.dmg && ! -d "$DMG_PATH" ]] || { echo "Expected a DMG file" >&2; exit 1; }
mkdir -p "$(dirname "$DMG_PATH")"
stage="$(mktemp -d "$(dirname "$DMG_PATH")/.stillframe.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/files"
ditto "$APP_BUNDLE" "$stage/files/Still Frame.app"
ln -s /Applications "$stage/files/Applications"
image="$stage/StillFrame.dmg"
hdiutil create -volname "Still Frame" -srcfolder "$stage/files" -format UDZO "$image"
hdiutil verify "$image" >/dev/null
if [[ -n "$SIGN_IDENTITY" && "$SIGN_IDENTITY" != "-" ]]; then
  flags=(--force --sign "$SIGN_IDENTITY")
  if [[ "$SIGN_IDENTITY" == "Developer ID Application:"* ]]; then flags+=(--timestamp); fi
  codesign "${flags[@]}" "$image"
  codesign --verify --strict "$image"
fi
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  xcrun notarytool submit "$image" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$image"
  xcrun stapler validate "$image"
  spctl --assess --type open --context context:primary-signature "$image"
  spctl --assess --type execute "$APP_BUNDLE"
else
  echo "Local testing only. Notarization skipped."
fi
mv -f "$image" "$DMG_PATH"
shasum -a 256 "$DMG_PATH"
