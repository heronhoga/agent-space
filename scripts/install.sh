#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_SRC="$ROOT_DIR/dist/AgentSpace.app"
EXPECTED_VERSION="${APP_VERSION:-$("$ROOT_DIR/scripts/version.sh" current)}"

NEED_BUILD=0
BUNDLED_BIN="$APP_SRC/Contents/MacOS/AgentSpace"
if [ ! -d "$APP_SRC" ] || [ ! -x "$BUNDLED_BIN" ]; then
    NEED_BUILD=1
elif [ -f "$APP_SRC/Contents/Info.plist" ]; then
    BUNDLED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_SRC/Contents/Info.plist" 2>/dev/null || true)"
    if [ "$BUNDLED_VERSION" != "$EXPECTED_VERSION" ]; then
        NEED_BUILD=1
    elif [ -n "$(find "$ROOT_DIR/Sources" "$ROOT_DIR/Package.swift" "$ROOT_DIR/VERSION" "$ROOT_DIR/scripts/build-app.sh" -newer "$BUNDLED_BIN" -print -quit 2>/dev/null)" ]; then
        NEED_BUILD=1
    fi
fi

if [ "$NEED_BUILD" -eq 1 ]; then
    APP_VERSION="$EXPECTED_VERSION" "$ROOT_DIR/scripts/build-app.sh" release
fi

if [ -w "/Applications" ]; then
    DEST_DIR="/Applications"
else
    DEST_DIR="$HOME/Applications"
    mkdir -p "$DEST_DIR"
fi

DEST_APP="$DEST_DIR/AgentSpace.app"

# Quit any running instance (including legacy Agent TouchBar or launchd-spawned copies) before replacing the bundle.
osascript -e 'tell application "AgentSpace" to quit' >/dev/null 2>&1 || true
osascript -e 'tell application "Agent TouchBar" to quit' >/dev/null 2>&1 || true
sleep 0.3
pkill -x AgentSpace >/dev/null 2>&1 || true

rm -rf "$DEST_APP"
cp -R "$APP_SRC" "$DEST_APP"
xattr -cr "$DEST_APP" >/dev/null 2>&1 || true

mkdir -p "$HOME/.local/bin"
ln -sf "$DEST_APP/Contents/MacOS/agentspace-cli" "$HOME/.local/bin/agentspace"

INSTALLED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DEST_APP/Contents/Info.plist" 2>/dev/null || echo "$EXPECTED_VERSION")"
INSTALLED_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$DEST_APP/Contents/Info.plist" 2>/dev/null || echo "1")"

echo "Installed app to: $DEST_APP (v${INSTALLED_VERSION}, build ${INSTALLED_BUILD})"
echo "Linked CLI to:    $HOME/.local/bin/agentspace"

if [[ "${1:-}" == "--open" ]]; then
    open "$DEST_APP"
fi
