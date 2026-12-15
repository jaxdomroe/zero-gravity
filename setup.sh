#!/bin/bash
# Sets up Zero Gravity on this Mac. Run it again at any time to update or repair.
#
#   ./setup.sh
#
# It needs no administrator password and installs nothing outside of this folder, the app itself and
# ~/Library/Application Support/Zero Gravity. Apple's command line tools are the one exception, if missing.
set -euo pipefail
source "$(dirname "$0")/scripts/common.sh"

printf '\n%sZero Gravity%s\nSay what you want done, and watch it happen.\n\n' "$BOLD" "$RESET"

step "Checking this Mac"
[ "$(uname -s)" = Darwin ] || fail "Zero Gravity only runs on a Mac."
[ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = 1 ] || fail "Zero Gravity needs a Mac with Apple silicon (M1 or newer)."
[ "$(uname -m)" = arm64 ] || exec arch -arm64 /bin/bash "$0" "$@"
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || fail "Zero Gravity needs macOS 14 or newer." "You can update in System Settings > General > Software Update."
mkdir -p "$SUPPORT"
free_gb=$(($(df -k "$SUPPORT" | awk 'NR==2 {print $4}') / 1048576))
[ "$free_gb" -ge 4 ] || fail "There is not enough free space: 4 GB is needed and $free_gb GB is available."
if ! xcrun --find clang++ >/dev/null 2>&1; then
  note "Apple's command line tools are missing. Click “Install” in the window that opens now."
  xcode-select --install >/dev/null 2>&1 || true
  until xcrun --find clang++ >/dev/null 2>&1; do sleep 5; done
fi
done_ "macOS $(sw_vers -productVersion), $free_gb GB free"

step "Getting the building blocks"
if [ ! -x "$NODE" ]; then
  mkdir -p "$TOOLS"
  archive="$TOOLS/node.tar.gz"
  curl --fail --location --silent --show-error --retry 4 --output "$archive" \
    "https://nodejs.org/dist/v$NODE_VERSION/node-v$NODE_VERSION-darwin-arm64.tar.gz" ||
    fail "Node.js could not be downloaded." "Check your internet connection and run setup again."
  echo "$NODE_SHA256  $archive" | shasum -a 256 --check --status || fail "The download of Node.js was damaged." "Run setup again to repeat it."
  rm -rf "$TOOLS/node-v$NODE_VERSION"
  tar -xzf "$archive" -C "$TOOLS"
  mv "$TOOLS/node-v$NODE_VERSION-darwin-arm64" "$TOOLS/node-v$NODE_VERSION"
  rm "$archive"
fi
PATH="$(dirname "$NODE"):$PATH"
export PATH
(cd "$ROOT/agent" && npm ci --silent --no-audit --no-fund) ||
  fail "The packages for the agent could not be installed." "Check your internet connection and run setup again."
done_ "Ready"

step "Getting speech recognition (600 MB, only the first time)"
bash "$ROOT/scripts/fetch-model.sh"
done_ "Ready. It runs on this Mac, so recordings of your voice are never sent anywhere."

step "Building the app"
mkdir -p "$ROOT/build"
if ! bash "$ROOT/scripts/bundle.sh" >"$ROOT/build/setup.log" 2>&1; then
  tail -n 15 "$ROOT/build/setup.log" >&2
  fail "The app could not be built." "The full log is in $ROOT/build/setup.log"
fi
done_ "Built"

step "Installing"
APP="$(app_path)"
BUILT="$ROOT/build/Zero Gravity.app"
fingerprint() { codesign -dvvv "$1" 2>&1 | awk -F= '/^CDHash=/ {print $2}'; }
quit_app "$APP"
if [ "$(fingerprint "$APP")" != "$(fingerprint "$BUILT")" ]; then
  if [ -e "$APP" ]; then
    # macOS ties permissions to the exact build. Old entries would look switched on without working.
    for permission in Accessibility ScreenCapture Microphone; do tccutil reset "$permission" "$BUNDLE_ID" >/dev/null 2>&1 || true; done
    note "This is a new version, so macOS will ask for its permissions once more."
  fi
  mkdir -p "$(dirname "$APP")"
  rm -rf "$APP"
  ditto "$BUILT" "$APP"
fi
done_ "$APP"

if [ "${1:-}" != --no-open ]; then
  open "$APP"
  printf '\n%sDone.%s The Zero Gravity window shows what is left: a few permissions, and signing in to Claude.\n' "$BOLD" "$RESET"
  printf 'After that, hold the %sright Option key (⌥)%s and say “Open Safari and go to wikipedia.org”.\n\n' "$BOLD" "$RESET"
fi
