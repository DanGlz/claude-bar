#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
APP="$HOME/Applications/ClaudeBar.app"
PLIST="$HOME/Library/LaunchAgents/local.claudebar.plist"
if [ "${1:-}" = uninstall ]; then
  launchctl bootout "gui/$(id -u)/local.claudebar" 2>/dev/null || true
  rm -f "$PLIST"
  pkill -x ClaudeBar || true
  rm -rf "$APP"
  exit 0
fi
mkdir -p ClaudeBar.app/Contents/MacOS
swiftc -swift-version 5 -O Sources/*.swift -o ClaudeBar.app/Contents/MacOS/ClaudeBar
cat > ClaudeBar.app/Contents/Info.plist <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>local.claudebar</string>
    <key>CFBundleExecutable</key><string>ClaudeBar</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
EOF
codesign --force -s - ClaudeBar.app

if [ "${1:-}" = install ]; then
  pkill -x ClaudeBar || true
  mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
  rm -rf "$APP"
  cp -R ClaudeBar.app "$APP"
  cat > "$PLIST" <<EOF2
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>local.claudebar</string>
    <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/ClaudeBar</string></array>
    <key>RunAtLoad</key><true/>
</dict>
</plist>
EOF2
  launchctl bootstrap "gui/$(id -u)" "$PLIST" 2>/dev/null || launchctl kickstart -k "gui/$(id -u)/local.claudebar"
fi
