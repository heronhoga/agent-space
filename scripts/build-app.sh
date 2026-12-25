#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${1:-release}"

SWIFT_CACHE="/tmp/swift-module-cache"
CLANG_CACHE="/tmp/agentspace-clang-cache"
SPM_CACHE="/tmp/agentspace-spm-cache"
mkdir -p "$SWIFT_CACHE" "$CLANG_CACHE" "$SPM_CACHE"

export CLANG_MODULE_CACHE_PATH="$CLANG_CACHE"
export SWIFTPM_MODULECACHE_OVERRIDE="$SWIFT_CACHE"
export TMPDIR="/tmp"

echo "Building AgentSpace ($CONFIG)..."
swift build \
  --disable-sandbox \
  --package-path "$ROOT_DIR" \
  --cache-path "$SPM_CACHE" \
  -c "$CONFIG" \
  -Xswiftc -module-cache-path -Xswiftc "$SWIFT_CACHE" \
  -Xcc "-fmodules-cache-path=$CLANG_CACHE"

BIN_DIR="$(swift build \
  --disable-sandbox \
  --package-path "$ROOT_DIR" \
  --cache-path "$SPM_CACHE" \
  -c "$CONFIG" \
  -Xswiftc -module-cache-path -Xswiftc "$SWIFT_CACHE" \
  -Xcc "-fmodules-cache-path=$CLANG_CACHE" \
  --show-bin-path)"

APP_DIR="$ROOT_DIR/dist/AgentSpace.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_DIR/AgentSpace" "$MACOS_DIR/AgentSpace"
cp "$BIN_DIR/agentspace" "$MACOS_DIR/agentspace"
chmod +x "$MACOS_DIR/AgentSpace" "$MACOS_DIR/agentspace"

if [ -x "$BIN_DIR/agentspace-verify" ]; then
    "$BIN_DIR/agentspace-verify" --generate-icns "$RESOURCES_DIR/AppIcon.icns"
fi

cat > "$CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>AgentSpace</string>
    <key>CFBundleExecutable</key>
    <string>AgentSpace</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.hoga.agentspace</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>AgentSpace</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

if command -v codesign >/dev/null 2>&1; then
    codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true
fi

echo "Packaged macOS app bundle at: $APP_DIR"
echo "Bundled companion CLI at:     $MACOS_DIR/agentspace"
