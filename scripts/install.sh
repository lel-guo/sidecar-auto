#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$HOME/.local/share/sidecar-auto/SidecarAuto.app"
LABEL="dev.sidecarauto.agent"
BUNDLE_ID="dev.sidecarauto.app"
STATE_DIR="$HOME/Library/Application Support/SidecarAuto"
LOG_FILE="$HOME/Library/Logs/sidecar-auto.log"
MODE="wired"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --app-dir) APP_DIR="$2"; shift 2 ;;
    --label) LABEL="$2"; shift 2 ;;
    --bundle-id) BUNDLE_ID="$2"; shift 2 ;;
    --state-dir) STATE_DIR="$2"; shift 2 ;;
    --log) LOG_FILE="$2"; shift 2 ;;
    --mode) MODE="$2"; shift 2 ;;
    -h|--help)
      echo "Usage: install.sh [--mode wired|auto|wireless] [--app-dir PATH] [--label LABEL] [--bundle-id ID] [--state-dir DIR] [--log PATH]"
      exit 0
      ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

echo "==> Building release binary"
cd "$ROOT_DIR"
swift build -c release --product sidecar-auto

BIN_SRC="$ROOT_DIR/.build/release/sidecar-auto"
APP_NAME="$(basename "$APP_DIR" .app)"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

echo "==> Packaging $APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$STATE_DIR" "$(dirname "$LOG_FILE")"
cp "$BIN_SRC" "$APP_DIR/Contents/MacOS/$APP_NAME"
chmod 755 "$APP_DIR/Contents/MacOS/$APP_NAME"

cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>100</string>
    <key>LSUIElement</key>
    <true/>
</dict>
</plist>
PLIST

codesign --force --sign - --identifier "$BUNDLE_ID" "$APP_DIR"

echo "==> Installing LaunchAgent $PLIST"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${LABEL}</string>
  <key>ProgramArguments</key>
  <array>
    <string>${APP_DIR}/Contents/MacOS/${APP_NAME}</string>
    <string>run</string>
    <string>--mode</string>
    <string>${MODE}</string>
    <string>--state-dir</string>
    <string>${STATE_DIR}</string>
    <string>--log</string>
    <string>${LOG_FILE}</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>ProcessType</key>
  <string>Background</string>
  <key>StandardOutPath</key>
  <string>${LOG_FILE}.out</string>
  <key>StandardErrorPath</key>
  <string>${LOG_FILE}.out</string>
</dict>
</plist>
EOF

UID_NUM="$(id -u)"
launchctl bootout "gui/${UID_NUM}/${LABEL}" 2>/dev/null || true
launchctl bootstrap "gui/${UID_NUM}" "$PLIST"
launchctl kickstart -k "gui/${UID_NUM}/${LABEL}"

echo "==> Installed and started ${LABEL} (mode=${MODE})"
echo "    Status: ${APP_DIR}/Contents/MacOS/${APP_NAME} status --state-dir \"${STATE_DIR}\""
echo "    Optional layer-3 alert dismisser: open -n \"${APP_DIR}\" --args request-ax"
