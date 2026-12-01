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
contents="$bundle/Contents"
binary="$contents/MacOS/$app_name"

cd "$root_dir"
pkill -x "$app_name" >/dev/null 2>&1 || true

swift build --product "$app_name"
build_binary="$(swift build --show-bin-path)/$app_name"
mkdir -p "$contents/MacOS"
cp "$build_binary" "$binary"
chmod +x "$binary"

cat > "$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$app_name</string>
  <key>CFBundleIdentifier</key>
  <string>$bundle_id</string>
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
