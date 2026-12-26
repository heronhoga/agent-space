#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION_FILE="$ROOT_DIR/VERSION"
SWIFT_VERSION_FILE="$ROOT_DIR/Sources/AgentCore/AppVersion.swift"

validate_semver() {
    local v="$1"
    if [[ ! "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$ ]]; then
        echo "Invalid semantic version: '$v' (expected X.Y.Z, e.g. 1.0.0)" >&2
        exit 1
    fi
}

read_current_version() {
    if [ ! -f "$VERSION_FILE" ]; then
        echo "1.0.0"
        return
    fi
    tr -d '[:space:]' < "$VERSION_FILE"
}

read_build_number() {
    if [ -n "${BUILD_NUMBER:-}" ]; then
        echo "$BUILD_NUMBER"
        return
    fi
    if git -C "$ROOT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        local count
        count="$(git -C "$ROOT_DIR" rev-list --count HEAD 2>/dev/null || echo 1)"
        if [[ "$count" =~ ^[0-9]+$ ]] && [ "$count" -ge 1 ]; then
            echo "$count"
            return
        fi
    fi
    echo "1"
}

write_version() {
    local new_version="$1"
    validate_semver "$new_version"
    printf '%s\n' "$new_version" > "$VERSION_FILE"

    if [ -f "$SWIFT_VERSION_FILE" ]; then
        perl -0pi -e "s/public static let defaultShortVersion = \"[^\"]+\"/public static let defaultShortVersion = \"$new_version\"/g" "$SWIFT_VERSION_FILE"
    fi
}

print_usage() {
    cat <<'USAGE'
Usage: scripts/version.sh [command]

Commands:
  current                   Print the current version from VERSION (default)
  build-number              Print the resolved CFBundleVersion build number
  set <X.Y.Z>               Set an explicit semantic version
  bump <major|minor|patch>  Increment the version and sync fallback constants
USAGE
}

cmd="${1:-current}"
case "$cmd" in
    current)
        v="$(read_current_version)"
        validate_semver "$v"
        echo "$v"
        ;;
    build-number)
        read_build_number
        ;;
    set)
        if [ $# -lt 2 ]; then
            echo "Missing version argument." >&2
            print_usage >&2
            exit 1
        fi
        write_version "$2"
        echo "Version set to $2"
        ;;
    bump)
        part="${2:-patch}"
        cur="$(read_current_version)"
        validate_semver "$cur"
        base="${cur%%[-+]*}"
        IFS='.' read -r major minor patch <<< "$base"
        case "$part" in
            major)
                major=$((major + 1))
                minor=0
                patch=0
                ;;
            minor)
                minor=$((minor + 1))
                patch=0
                ;;
            patch)
                patch=$((patch + 1))
                ;;
            *)
                echo "Unknown bump target '$part' (expected major, minor, or patch)." >&2
                exit 1
                ;;
        esac
        next="${major}.${minor}.${patch}"
        write_version "$next"
        echo "Bumped version: $cur -> $next"
        ;;
    -h|--help|help)
        print_usage
        ;;
    *)
        echo "Unknown command: $cmd" >&2
        print_usage >&2
        exit 1
        ;;
esac
