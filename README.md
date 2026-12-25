# AgentSpace

Native macOS Touch Bar and split-inspector app that pins running coding agents (`Antigravity`, `Claude Code`, `OpenAI Codex`, `Gemini CLI`, `Aider`, and custom CLI workers) to the **left side of your Touch Bar** across all applications.

## What It Does

- **Left-Side Touch Bar Strip**: Displays active and recent agents flush on the left side of the Touch Bar (right next to `esc`) with an in-place `‹` fold/expand toggle, keeping the native macOS Control Strip clean on the right. You can yield or re-pin the Touch Bar anytime from the menu bar icon (`⌘T`) or the Inspector toolbar.
- **Clear Run States**: Distinguishes `Needs Input` (`?`, solid amber chip), `In Progress` (`>`, cobalt-bordered chip), `Complete` (`✓`, emerald-bordered chip), and `Failed` (`!`, crimson chip) using both symbol and text, never color alone.
- **Click-to-Inspect Window**: Tapping any agent chip on the Touch Bar opens the native macOS Split Inspector focused on that session, showing the blocking question or active tool step, original prompt, working directory, process/TTY, and recent step log, with quick links to open the workspace folder or session transcript.
- **Event-Driven Discovery**:
  1. Uses macOS `FSEvents` to react immediately when local transcripts (`~/.gemini/antigravity*/brain/*/`, `~/.claude/projects/`, `~/.codex/sessions/`) or hook files (`~/.agentspace/sessions/`) change, with a gentle low-frequency fallback reconcile (15s active / 30s idle) for standalone CLI processes.
  2. Includes optional one-click observational lifecycle hooks (`Hooks` button in the toolbar) and a bundled `agentspace` CLI for sub-second updates from any tool or custom script.

## Build and Install

### Option 1: Install script

```bash
chmod +x scripts/build-app.sh scripts/install.sh scripts/build-dmg.sh
./scripts/build-app.sh release
./scripts/install.sh --open
```

### Option 2: Drag-and-drop DMG installer

```bash
./scripts/build-dmg.sh release
open dist/AgentSpace.dmg
```

Drag `AgentSpace.app` into the `Applications` alias inside the mounted disk image.

Run in the background (Touch Bar + menu bar without opening the window at startup):

```bash
open -a /Applications/AgentSpace.app --args --background
```

## Companion CLI Usage

The companion binary is built at `dist/AgentSpace.app/Contents/MacOS/agentspace` (and symlinked into `~/.local/bin/agentspace` by `install.sh`):

```bash
# List detected local agents
./dist/AgentSpace.app/Contents/MacOS/agentspace list

# Preview all three Touch Bar states ([SIMULATED] Needs Input, In Progress, Complete)
./dist/AgentSpace.app/Contents/MacOS/agentspace simulate

# Clear simulated sessions
./dist/AgentSpace.app/Contents/MacOS/agentspace clear --simulated

# Push status from any custom OpenAI, Anthropic, or local script
./dist/AgentSpace.app/Contents/MacOS/agentspace report \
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
