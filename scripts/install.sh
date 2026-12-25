#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_SRC="$ROOT_DIR/dist/AgentSpace.app"

if [ ! -d "$APP_SRC" ]; then
    "$ROOT_DIR/scripts/build-app.sh" release
fi

if [ -w "/Applications" ]; then
    DEST_DIR="/Applications"
else
    DEST_DIR="$HOME/Applications"
    mkdir -p "$DEST_DIR"
fi

DEST_APP="$DEST_DIR/AgentSpace.app"

# Quit any running instance (including legacy Agent TouchBar) before replacing the bundle.
osascript -e 'tell application "AgentSpace" to quit' >/dev/null 2>&1 || true
osascript -e 'tell application "Agent TouchBar" to quit' >/dev/null 2>&1 || true

rm -rf "$DEST_APP"
cp -R "$APP_SRC" "$DEST_APP"
xattr -cr "$DEST_APP" >/dev/null 2>&1 || true

mkdir -p "$HOME/.local/bin"
ln -sf "$DEST_APP/Contents/MacOS/agentspace" "$HOME/.local/bin/agentspace"

echo "Installed app to: $DEST_APP"
echo "Linked CLI to:    $HOME/.local/bin/agentspace"

if [[ "${1:-}" == "--open" ]]; then
    open "$DEST_APP"
fi
