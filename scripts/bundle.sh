#!/bin/bash
# Builds everything and puts it together as a self-contained app: build/Zero Gravity.app
set -euo pipefail
source "$(dirname "$0")/common.sh"
PATH="$(dirname "$NODE"):$PATH"
export PATH

cd "$ROOT/agent"
npm run --silent build
make --silent -C "$ROOT/native" -j"$(sysctl -n hw.ncpu)"

APP="$ROOT/build/Zero Gravity.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$ROOT/native/resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/native/resources/AppIcon.icns" "$ROOT/build/agent/agent.mjs" "$ROOT/LICENSE" "$ROOT/NOTICE" "$APP/Contents/Resources/"
cp "$ROOT/build/native/ZeroGravity" "$APP/Contents/MacOS/"
cp "$NODE" "$APP/Contents/Helpers/node"
# Claude Code stays exactly as Anthropic ships it, with their signature.
cp "$ROOT/agent/node_modules/@anthropic-ai/claude-agent-sdk-darwin-arm64/claude" "$APP/Contents/Helpers/claude"
codesign --verify --strict "$APP/Contents/Helpers/claude" || fail "The Claude Code program that came with the Agent SDK is damaged." "Delete agent/node_modules and run setup again."

# Signed for this Mac only. That is enough for macOS to remember which permissions it was given.
codesign --force --sign - --identifier "$BUNDLE_ID" "$APP" 2>/dev/null
codesign --verify --strict "$APP"
