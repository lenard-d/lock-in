#!/bin/sh
set -eu

cd "$(dirname "$0")"
app_name="$(/usr/bin/plutil -extract CFBundleDisplayName raw Info.plist)"
app_path="$PWD/dist/$app_name.app"
swift build -c release
release_path="$(swift build -c release --show-bin-path)"
icon_metadata="$(mktemp -d "$PWD/.build/icon-metadata.XXXXXX")"
trap 'rm -r "$icon_metadata"' EXIT
mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Resources"
/usr/bin/install -m 755 "$release_path/ExamPreparation" "$app_path/Contents/MacOS/ExamPreparation"
/usr/bin/install -m 644 Info.plist "$app_path/Contents/Info.plist"
/usr/bin/xcrun actool \
    --compile "$app_path/Contents/Resources" \
    --platform macosx \
    --minimum-deployment-target "$(/usr/bin/plutil -extract LSMinimumSystemVersion raw Info.plist)" \
    --app-icon LockInIcon \
    --output-partial-info-plist "$icon_metadata/Info.plist" \
    LockInIcon.icon
/usr/libexec/PlistBuddy -c "Merge '$icon_metadata/Info.plist'" "$app_path/Contents/Info.plist"
/usr/bin/plutil -lint "$app_path/Contents/Info.plist"
/usr/bin/codesign --force --sign - "$app_path"
/usr/bin/codesign --verify --strict "$app_path"
