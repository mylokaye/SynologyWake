#!/usr/bin/env bash
set -euo pipefail

mode="${1:-run}"
case "$mode" in
  run|--debug|--logs|--telemetry|--verify) ;;
  *)
    printf 'Usage: %s [run|--debug|--logs|--telemetry|--verify]\n' "$0" >&2
    exit 2
    ;;
esac

if [[ "$(uname -s)" != Darwin ]]; then
  printf 'Synology Wake requires macOS 14 or newer and Xcode command line tools.\n' >&2
  exit 1
fi

app_name="SynologyWake"
bundle_id="com.mylokaye.SynologyWake"
root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
bundle="$root_dir/dist/$app_name.app"
binary="$bundle/Contents/MacOS/$app_name"

cd "$root_dir"
pkill -x "$app_name" >/dev/null 2>&1 || true

swift build --product "$app_name"
build_binary="$(swift build --show-bin-path)/$app_name"
staging="$(mktemp -d "${TMPDIR:-/tmp}/SynologyWake-build.XXXXXX")"
trap 'find "$staging" -depth -delete' EXIT
staged_bundle="$staging/$app_name.app"
contents="$staged_bundle/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
/usr/bin/install -m 755 "$build_binary" "$contents/MacOS/$app_name"
cp "$root_dir/Resources/AppIcon.icns" "$contents/Resources/AppIcon.icns"
cp "$root_dir/licenses/MBPopup.txt" "$contents/Resources/MBPopup-LICENSE.txt"

cat > "$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$app_name</string>
  <key>CFBundleIdentifier</key>
  <string>$bundle_id</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon.icns</string>
  <key>CFBundleName</key>
  <string>Synology Wake</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSLocalNetworkUsageDescription</key>
  <string>Synology Wake uses your local network to connect to and wake your DiskStation.</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

/usr/bin/codesign --force --sign - "$staged_bundle"
/usr/bin/codesign --verify --strict "$staged_bundle"
/usr/bin/ditto --norsrc "$staged_bundle" "$bundle"

open_app() {
  /usr/bin/open -n "$bundle"
}

case "$mode" in
  run)
    open_app
    ;;
  --debug)
    lldb -- "$binary"
    ;;
  --logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$app_name\""
    ;;
  --telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$bundle_id\""
    ;;
  --verify)
    open_app
    sleep 1
    pgrep -x "$app_name" >/dev/null
    ;;
esac
