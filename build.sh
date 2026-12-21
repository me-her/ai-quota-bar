#!/usr/bin/env bash
set -euo pipefail

APP="/Applications/AIQuotaBar.app"
ROOT="$(cd "$(dirname "$0")" && pwd)"

echo "Building AIQuotaBar.app..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$ROOT/assets/openai_bw.png" "$APP/Contents/Resources/"
cp "$ROOT/assets/google.png" "$APP/Contents/Resources/"
cp "$ROOT/assets/claude.png" "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>AIQuotaBar</string>
    <key>CFBundleIdentifier</key>
    <string>dev.meher.AIQuotaBar</string>
    <key>CFBundleName</key>
    <string>AIQuotaBar</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
</dict>
</plist>
EOF

swiftc -O -parse-as-library \
  -framework SwiftUI -framework AppKit \
  "$ROOT/Sources/AIQuotaBar.swift" \
  -o "$APP/Contents/MacOS/AIQuotaBar"

if [[ "${1:-}" == "--login" ]]; then
  PLIST="$HOME/Library/LaunchAgents/dev.meher.AIQuotaBar.plist"
  cat > "$PLIST" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>dev.meher.AIQuotaBar</string>
    <key>ProgramArguments</key>
    <array>
        <string>/Applications/AIQuotaBar.app/Contents/MacOS/AIQuotaBar</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <false/>
</dict>
</plist>
EOF
  launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$PLIST"
  echo "Installed LaunchAgent at $PLIST"
else
  pkill -x AIQuotaBar 2>/dev/null || true
  open "$APP"
fi

echo "Done! AIQuotaBar is running in your menu bar."
