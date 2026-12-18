#!/usr/bin/env bash
set -euo pipefail

mode="${1:-run}"
app_name="WeComBotManager"
bundle_id="local.wecom.BotManager"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
bundle="$root/dist/$app_name.app"
installed="$HOME/Applications/$app_name.app"

cd "$root"
swift build
build_binary="$(swift build --show-bin-path)/$app_name"
swift "$root/script/quit_app.swift" "$bundle_id"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
install -m 755 "$build_binary" "$bundle/Contents/MacOS/$app_name"
install -m 644 "$root/Runtime/backend.mjs" "$bundle/Contents/Resources/backend.mjs"
install -m 644 "$root/Runtime/codex-stream.mjs" "$bundle/Contents/Resources/codex-stream.mjs"
install -m 644 "$root/Runtime/agents.mjs" "$bundle/Contents/Resources/agents.mjs"
install -m 644 "$root/Runtime/wecom-entry.mjs" "$bundle/Contents/Resources/wecom-entry.mjs"
install -m 644 "$root/Assets/AppIcon.icns" "$bundle/Contents/Resources/AppIcon.icns"
/usr/bin/ditto "$root/Runtime/channels" "$bundle/Contents/Resources/channels"

cat > "$bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>$app_name</string>
  <key>CFBundleIdentifier</key><string>$bundle_id</string>
  <key>CFBundleName</key><string>$app_name</string>
  <key>CFBundleDisplayName</key><string>机器人渠道管理</string>
  <key>CFBundleIconFile</key><string>AppIcon.icns</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>21</string>
  <key>CFBundleShortVersionString</key><string>1.10.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

case "$mode" in
  run) /usr/bin/open -n "$bundle" ;;
  --install)
    mkdir -p "$HOME/Applications"
    /usr/bin/ditto "$bundle" "$installed"
    touch "$installed"
    /usr/bin/open -n "$installed"
    ;;
  --verify)
    /usr/bin/open -n "$bundle"
    sleep 1
    /usr/bin/pgrep -x "$app_name"
    ;;
  --debug)
    /usr/bin/open -n "$bundle"
    lldb -n "$app_name" -w
    ;;
  --logs)
    /usr/bin/open -n "$bundle"
    /usr/bin/log stream --info --style compact --predicate "process == \"$app_name\""
    ;;
  --telemetry)
    /usr/bin/open -n "$bundle"
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$bundle_id\""
    ;;
  *) printf '用法: %s [--install|--verify|--debug|--logs|--telemetry]\n' "$0" >&2; exit 2 ;;
esac
