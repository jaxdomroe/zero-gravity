#!/bin/bash
# Finds out why Zero Gravity is not working.
set -uo pipefail
source "$(dirname "$0")/common.sh"

problems=0
check() {
  if eval "$2" >/dev/null 2>&1; then done_ "$1"; else
    printf '  %s✗ %s%s\n    %s\n' "$RED" "$1" "$RESET" "$3"
    problems=$((problems + 1))
  fi
}
APP="$(app_path)"
# shellcheck disable=SC2034 # used by the check below
CLAUDE="$APP/Contents/Helpers/claude"

step "The app"
check "Installed at $APP" '[ -x "$APP/Contents/MacOS/ZeroGravity" ]' "Run ./setup.sh"
check "Complete and unchanged" 'codesign --verify --strict "$APP"' "Run ./setup.sh"
check "Running" 'pgrep -f "^$APP/Contents/MacOS/ZeroGravity"' "Open Zero Gravity from your Applications folder."

step "Speech recognition"
check "Model downloaded and undamaged" '(cd "$MODEL" && shasum -a 256 --check --status "$ROOT/scripts/speech-model.sha256")' "Run ./setup.sh"

step "Claude"
check "Claude can be reached" 'curl --silent --max-time 10 --output /dev/null https://api.anthropic.com' "Check your internet connection, VPN or firewall."
check "Signed in" '"$CLAUDE" auth status | grep -q "\"loggedIn\": *true"' "Open Zero Gravity again from your Applications folder and click “Sign In…”."

step "Permissions"
note "Open Zero Gravity again from your Applications folder. Every permission in its window should have a green tick."
note "If one is switched on in System Settings but has no tick, remove Zero Gravity from that list with “−” and allow it again."

LOG="$HOME/Library/Logs/Zero Gravity.log"
if [ -s "$LOG" ]; then
  step "Last messages in the log"
  tail -n 10 "$LOG"
fi
[ "$problems" = 0 ] && printf '\nEverything that can be checked from here looks good.\n'
exit "$problems"
