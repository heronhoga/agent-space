#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${1:-release}"
APP_SRC="$ROOT_DIR/dist/AgentSpace.app"
EXPECTED_VERSION="${APP_VERSION:-$("$ROOT_DIR/scripts/version.sh" current)}"

NEED_BUILD=0
if [ ! -d "$APP_SRC" ] || [[ "${2:-}" == "--rebuild" ]]; then
    NEED_BUILD=1
elif [ -f "$APP_SRC/Contents/Info.plist" ]; then
    BUNDLED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_SRC/Contents/Info.plist" 2>/dev/null || true)"
    if [ "$BUNDLED_VERSION" != "$EXPECTED_VERSION" ]; then
        NEED_BUILD=1
    fi
fi

if [ "$NEED_BUILD" -eq 1 ]; then
    APP_VERSION="$EXPECTED_VERSION" "$ROOT_DIR/scripts/build-app.sh" "$CONFIG"
fi

APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_SRC/Contents/Info.plist" 2>/dev/null || echo "$EXPECTED_VERSION")"
DMG_VERSIONED="$ROOT_DIR/dist/AgentSpace-${APP_VERSION}.dmg"
DMG_LATEST="$ROOT_DIR/dist/AgentSpace.dmg"

STAGING_DIR="$(mktemp -d /tmp/agentspace-dmg.XXXXXX)"
trap 'rm -rf "$STAGING_DIR"' EXIT

cp -R "$APP_SRC" "$STAGING_DIR/AgentSpace.app"
ln -s /Applications "$STAGING_DIR/Applications"

rm -f "$DMG_VERSIONED" "$DMG_LATEST"
hdiutil create \
  -volname "AgentSpace ${APP_VERSION}" \
  -srcfolder "$STAGING_DIR" \
  -ov \
  -format UDZO \
  "$DMG_VERSIONED"

ln -sf "AgentSpace-${APP_VERSION}.dmg" "$DMG_LATEST"

echo "Packaged macOS installer DMG at: $DMG_VERSIONED"
echo "Latest DMG symlink updated at:   $DMG_LATEST"
