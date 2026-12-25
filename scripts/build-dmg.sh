#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${1:-release}"
APP_SRC="$ROOT_DIR/dist/AgentSpace.app"
DMG_OUT="$ROOT_DIR/dist/AgentSpace.dmg"

if [ ! -d "$APP_SRC" ] || [[ "${2:-}" == "--rebuild" ]]; then
    "$ROOT_DIR/scripts/build-app.sh" "$CONFIG"
fi

STAGING_DIR="$(mktemp -d /tmp/agentspace-dmg.XXXXXX)"
trap 'rm -rf "$STAGING_DIR"' EXIT

cp -R "$APP_SRC" "$STAGING_DIR/AgentSpace.app"
ln -s /Applications "$STAGING_DIR/Applications"

rm -f "$DMG_OUT"
hdiutil create \
  -volname "AgentSpace" \
  -srcfolder "$STAGING_DIR" \
  -ov \
  -format UDZO \
  "$DMG_OUT"

echo "Packaged macOS installer DMG at: $DMG_OUT"
