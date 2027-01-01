#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="release"
APP_VERSION="${APP_VERSION:-}"
BUILD_NUM="${BUILD_NUMBER:-}"

while [ $# -gt 0 ]; do
    case "$1" in
        debug|release)
            CONFIG="$1"
            shift
            ;;
        --version)
            APP_VERSION="${2:-}"
            shift 2
            ;;
        --build)
            BUILD_NUM="${2:-}"
            shift 2
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Usage: scripts/build-app.sh [debug|release] [--version X.Y.Z] [--build N]" >&2
            exit 1
            ;;
    esac
done

if [ -z "$APP_VERSION" ]; then
    APP_VERSION="$("$ROOT_DIR/scripts/version.sh" current)"
elif [[ ! "$APP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$ ]]; then
    echo "Invalid semantic version: '$APP_VERSION'" >&2
    exit 1
fi

if [ -z "$BUILD_NUM" ]; then
    BUILD_NUM="$("$ROOT_DIR/scripts/version.sh" build-number)"
fi

SWIFT_CACHE="/tmp/swift-module-cache"
CLANG_CACHE="/tmp/agentspace-clang-cache"
SPM_CACHE="/tmp/agentspace-spm-cache"
mkdir -p "$SWIFT_CACHE" "$CLANG_CACHE" "$SPM_CACHE"

export CLANG_MODULE_CACHE_PATH="$CLANG_CACHE"
export SWIFTPM_MODULECACHE_OVERRIDE="$SWIFT_CACHE"
export TMPDIR="/tmp"

echo "Building AgentSpace v${APP_VERSION} (build ${BUILD_NUM}, ${CONFIG})..."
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
cp "$BIN_DIR/agentspace-cli" "$MACOS_DIR/agentspace-cli"
chmod +x "$MACOS_DIR/AgentSpace" "$MACOS_DIR/agentspace-cli"

if [ -x "$BIN_DIR/agentspace-verify" ]; then
    "$BIN_DIR/agentspace-verify" --generate-icns "$RESOURCES_DIR/AppIcon.icns"
fi

cat > "$CONTENTS_DIR/Info.plist" <<PLIST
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
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUM}</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSMultipleInstancesProhibited</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

if command -v codesign >/dev/null 2>&1; then
    codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true
fi

echo "Packaged macOS app bundle at: $APP_DIR (v${APP_VERSION}, build ${BUILD_NUM})"
echo "Bundled companion CLI at:     $MACOS_DIR/agentspace-cli"
