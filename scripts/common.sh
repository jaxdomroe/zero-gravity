# shellcheck shell=bash disable=SC2034
# Shared by the scripts in this folder. Source it, do not run it.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOLS="$ROOT/.tools"
SUPPORT="$HOME/Library/Application Support/Zero Gravity"
MODEL="$SUPPORT/Models/parakeet-unified-en-0.6b"
BUNDLE_ID="dev.zerogravity.app"
NODE_VERSION="24.24.0"
NODE_SHA256="a729e07b7a04780eaf657544ab0a6d6c25a64a06f835cbc4caf50d9fe4126e14"
NODE="$TOOLS/node-v$NODE_VERSION/bin/node"

if [ -t 1 ]; then
  BOLD=$'\033[1m' DIM=$'\033[2m' ORANGE=$'\033[38;2;217;119;87m' RED=$'\033[31m' GREEN=$'\033[32m' RESET=$'\033[0m'
else
  BOLD='' DIM='' ORANGE='' RED='' GREEN='' RESET=''
fi

step() { printf '%s●%s %s\n' "$ORANGE" "$RESET" "$1"; }
done_() { printf '  %s✓ %s%s\n' "$GREEN" "$1" "$RESET"; }
note() { printf '  %s%s%s\n' "$DIM" "$1" "$RESET"; }
fail() {
  printf '\n%s✗ %s%s\n' "$RED" "$1" "$RESET" >&2
  [ $# -gt 1 ] && printf '  %s\n' "${@:2}" >&2
  exit 1
}

# Where the app is or will be installed.
app_path() {
  if [ -n "${ZERO_GRAVITY_APP_DIR:-}" ]; then
    echo "$ZERO_GRAVITY_APP_DIR/Zero Gravity.app"
  elif [ -w /Applications ]; then
    echo "/Applications/Zero Gravity.app"
  else
    echo "$HOME/Applications/Zero Gravity.app"
  fi
}

# Quits a running copy of the app at the given path. Other copies are left alone.
quit_app() {
  pkill -f "^$1/Contents/MacOS/ZeroGravity" 2>/dev/null && sleep 1
  return 0
}
