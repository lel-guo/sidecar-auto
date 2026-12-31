#!/usr/bin/env bash
set -euo pipefail

APP_DIR="$HOME/.local/share/sidecar-auto/SidecarAuto.app"
LABEL="dev.sidecarauto.agent"
STATE_DIR="$HOME/Library/Application Support/SidecarAuto"
LOG_FILE="$HOME/Library/Logs/sidecar-auto.log"
PURGE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --app-dir) APP_DIR="$2"; shift 2 ;;
    --label) LABEL="$2"; shift 2 ;;
    --state-dir) STATE_DIR="$2"; shift 2 ;;
    --log) LOG_FILE="$2"; shift 2 ;;
    --purge) PURGE=1; shift ;;
    -h|--help)
      echo "Usage: uninstall.sh [--app-dir PATH] [--label LABEL] [--state-dir DIR] [--log PATH] [--purge]"
      exit 0
      ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

UID_NUM="$(id -u)"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

launchctl bootout "gui/${UID_NUM}/${LABEL}" 2>/dev/null || true
rm -f "$PLIST"
rm -rf "$APP_DIR"

if [[ "$PURGE" -eq 1 ]]; then
  rm -rf "$STATE_DIR"
  rm -f "$LOG_FILE" "${LOG_FILE}.out"
fi

echo "Removed ${LABEL} and ${APP_DIR}."
