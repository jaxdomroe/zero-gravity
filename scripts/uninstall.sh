#!/bin/bash
# Removes Zero Gravity, its speech model and its settings. Your Claude sign-in is shared with Claude Code and stays.
set -euo pipefail
source "$(dirname "$0")/common.sh"

APP="$(app_path)"
printf 'This removes:\n  %s\n  %s\n' "$APP" "$SUPPORT"
read -r -p "Continue? [y/N] " answer
[[ "$answer" =~ ^[Yy] ]] || exit 0

quit_app "$APP"
for permission in Accessibility ScreenCapture Microphone AppleEvents; do tccutil reset "$permission" "$BUNDLE_ID" >/dev/null 2>&1 || true; done
rm -rf "$APP" "$SUPPORT" "$HOME/Library/Logs/Zero Gravity.log"
done_ "Removed. You can now delete this folder as well."
