# AgentSpace

Native macOS Touch Bar and split-inspector app that pins running coding agents (`Antigravity`, `Claude Code`, `OpenAI Codex`, `Gemini CLI`, `Aider`, and custom CLI workers) to the **left side of your Touch Bar** across all applications.

## What It Does

- **Left-Side Touch Bar Strip**: Displays active and recent agents flush on the left side of the Touch Bar (right next to `esc`) with an in-place `‹` fold/expand toggle, keeping the native macOS Control Strip clean on the right. You can yield or re-pin the Touch Bar anytime from the menu bar icon (`⌘T`) or the Inspector toolbar.
- **Clear Run States**: Distinguishes `Needs Input` (`?`, solid amber chip), `In Progress` (`>`, cobalt-bordered chip), `Complete` (`✓`, emerald-bordered chip), and `Failed` (`!`, crimson chip) using both symbol and text, never color alone.
- **Click-to-Inspect Window**: Tapping any agent chip on the Touch Bar opens the native macOS Split Inspector focused on that session, showing the blocking question or active tool step, original prompt, working directory, process/TTY, and recent step log, with quick links to open the workspace folder or session transcript.
- **Event-Driven Discovery**:
  1. Uses macOS `FSEvents` to react immediately when local transcripts (`~/.gemini/antigravity*/brain/*/`, `~/.claude/projects/`, `~/.codex/sessions/`) or hook files (`~/.agentspace/sessions/`) change, with a gentle low-frequency fallback reconcile (15s active / 30s idle) for standalone CLI processes.
  2. Includes optional one-click observational lifecycle hooks (`Hooks` button in the toolbar) and a bundled `agentspace` CLI for sub-second updates from any tool or custom script.

## Versioning

The canonical release version lives in `VERSION` (starting at `1.0.0`). Both the `.app` bundle (`Info.plist`), the macOS window/menu bar/About panel, the companion `agentspace` CLI, and versioned `.dmg` builds read from it automatically:

```bash
# Show current version and build number
./scripts/version.sh current
./scripts/version.sh build-number

# Bump semantic version (updates VERSION and fallback constant)
./scripts/version.sh bump patch   # 1.0.0 -> 1.0.1
./scripts/version.sh bump minor   # 1.0.1 -> 1.1.0
./scripts/version.sh bump major   # 1.1.0 -> 2.0.0

# Or set an explicit version
./scripts/version.sh set 1.2.0
```

## Build and Install

### Option 1: Install script

```bash
chmod +x scripts/version.sh scripts/build-app.sh scripts/install.sh scripts/build-dmg.sh
./scripts/build-app.sh release
./scripts/install.sh --open
```

### Option 2: Drag-and-drop DMG installer

```bash
./scripts/build-dmg.sh release
open dist/AgentSpace.dmg   # symlink to dist/AgentSpace-<version>.dmg
```

Drag `AgentSpace.app` into the `Applications` alias inside the mounted disk image.

Run in the background (Touch Bar + menu bar without opening the window at startup):

```bash
open -a /Applications/AgentSpace.app --args --background
```

## Companion CLI Usage

The companion binary is built at `dist/AgentSpace.app/Contents/MacOS/agentspace-cli` (and symlinked into `~/.local/bin/agentspace` by `install.sh`):

```bash
# Print CLI and bundle version
./dist/AgentSpace.app/Contents/MacOS/agentspace-cli --version

# List detected local agents
./dist/AgentSpace.app/Contents/MacOS/agentspace-cli list

# Preview all three Touch Bar states ([SIMULATED] Needs Input, In Progress, Complete)
./dist/AgentSpace.app/Contents/MacOS/agentspace-cli simulate

# Clear simulated sessions
./dist/AgentSpace.app/Contents/MacOS/agentspace-cli clear --simulated

# Push status from any custom OpenAI, Anthropic, or local script
./dist/AgentSpace.app/Contents/MacOS/agentspace-cli report \
  --id my-agent \
  --provider openai \
  --name "etl-worker" \
  --status needs_input \
  --task "Backfill December ledger partitions" \
  --step "Approve writing 4 partitions to staging?" \
  --cwd "$PWD"
```

## Run Automated Tests

```bash
CLANG_MODULE_CACHE_PATH=/tmp/agentspace-clang-cache \
SWIFTPM_MODULECACHE_OVERRIDE=/tmp/swift-module-cache \
swift run --disable-sandbox \
  -Xswiftc -module-cache-path -Xswiftc /tmp/swift-module-cache \
  -Xcc -fmodules-cache-path=/tmp/agentspace-clang-cache \
  agentspace-verify
```
