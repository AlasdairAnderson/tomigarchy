<p align="center">
  <img src="assets/readme-lockup.png" alt="Tomigarchy" width="520" />
</p>

# Tomigarchy

A native Linux / Omarchy desktop character and multi-chat steering surface for coding agents, featuring a dual-surface Quickshell UI (**Docked Tomigarchy** in the Omarchy panel and **Detached Tomigarchy** on the desktop) running above an **upstream-tracked headless T3 Code engine** (`vendor/t3code`).

Architectural authority is established by [ADR-0005](docs/adr/0005-t3code-engine-orchestration-and-omarchy-companion.md), [ADR-0006](docs/adr/0006-claude-code-and-multi-account-management.md), and [ADR-0007](docs/adr/0007-mid-turn-steering-stop-and-tomigarchy-vocabulary.md), superseding ADR-0001, ADR-0002, and ADR-0003, and operationalizing ADR-0004.

---

## Architecture Overview (ADR-0005 / ADR-0007)

Tomigarchy divides responsibilities cleanly across three layers:

```
┌─────────────────────────────────────────────────────────────┐
│                 Omarchy Presentation Plugin                 │
│           (Docked Tomigarchy & Detached Tomigarchy)         │
└──────────────────────────────┬──────────────────────────────┘
                               │ Reads snapshot.json
                               │ Sends socket commands
┌──────────────────────────────▼──────────────────────────────┐
│                      Tomigarchy Daemon                      │
│                  (@tomigarchy/companion)                    │
│   • Presentation Aggregator    • Priority State Machine     │
│   • Strict Turn & Action Gate  • Avatar Pack Resolver       │
└──────────────────────────────┬──────────────────────────────┘
                               │ Effect RPC / Unix Socket
                               │ (Zero Transcripts/Secrets)
┌──────────────────────────────▼──────────────────────────────┐
│                  Headless T3 Code Engine                    │
│                     (vendor/t3code)                         │
│   • Authoritative Orchestrator • Agent Threads & Turns      │
│   • Provider Integrations      • Runtime Requests           │
└─────────────────────────────────────────────────────────────┘
```

1. **Headless T3 Code Engine (`vendor/t3code/`)**:
   - The authoritative orchestration engine (MIT-licensed from `pingdotgg/t3code`, trimmed of Electron/React/mobile apps).
   - Manages threads, workspaces, turns, provider instances (Codex, Claude Code, etc.), and runtime requests (`user_input` questions and permission approvals).
   - Upstream vendor seam remains **100% clean and unpatched**.
2. **Tomigarchy Daemon (`companion/`)**:
   - Headless background daemon (`@tomigarchy/companion`).
   - Connects to the T3 engine via Effect RPC / WebSocket, projects live thread states into an atomic presentation `snapshot.json`, and routes UI commands (`start`, `prompt`, `stop`, `approve`, `answer`, `resume`, `auth`) back to the engine.
   - Enforces strict capability gating and turn binding. Decouples permission approvals (`approve`) and user-input questions (`answer`), binding responses to question schema keys.
   - Uses Tomigarchy's private XDG paths (`~/.config/tomigarchy/`, `~/.local/state/tomigarchy/`, `~/.local/share/tomigarchy/`, `$XDG_RUNTIME_DIR/tomigarchy/`) with `0700` directory and `0600` socket permissions.
3. **Omarchy Presentation Plugin (`plugin/`)**:
   - Native Quickshell plugin for Omarchy.
   - Dual-surface experience:
     - **Docked Tomigarchy**: Avatar and state badge embedded in the Omarchy top panel.
     - **Detached Tomigarchy**: Transparent, borderless layer-shell window displaying the animated character freely positioned and draggable on the desktop. Clicking opens the Tomigarchy card overlay; double-clicking or clicking "Dock" returns it to the panel.
   - Priority state animations: `attention` > `failed` > `unread_outcome` > `running` > `idle` (or `stale`).

### Retired Legacy Seams
Foreign terminal window-focus jumping (`focus` capability), window-address tracking, and external CLI hook tracking from earlier explorations are completely retired. Thread capabilities are strictly: `acknowledge`, `prompt`, `stop`, `approve`, `answer`, `start`, and `resume`. (The earlier Python stdio bridge remains solely as an archival reference).

---

## Quickstart under Omarchy

### 1. Build & Test

Prerequisites: Linux (Omarchy / Arch Linux), Node.js v22+, pnpm.

```bash
# Install dependencies across the workspace
npm run install:workspace

# Compile TypeScript companion & check type soundness
npm run typecheck

# Build headless T3 engine
npm run build:engine

# Run the complete test suite (Vitest, Python, Quickshell harness, packaging, smoke)
npm test
```

### 2. Install & Register Omarchy Plugin

Run the automated installer script:

```bash
# Register plugin, install starter avatar pack, link user binaries, and install user service
# (without enabling the bar widget or starting the service)
./install-omarchy-plugin.sh --install

# Or install everything above, enable the Omarchy bar widget, and enable/start the background service
./install-omarchy-plugin.sh --enable

# Upgrading an existing install automatically restarts an active companion service and reloads
# a live Omarchy shell so QML updates take effect immediately (use --no-restart-shell to skip
# the shell restart, or --reload / --restart-shell to force it)
./install-omarchy-plugin.sh --install --no-restart-shell
```

Check installation status:

```bash
./install-omarchy-plugin.sh --status
# Or via CLI
tomigarchy plugin status
```

To disable the bar widget and stop/disable the background service without uninstalling:

```bash
./install-omarchy-plugin.sh --disable
```

To uninstall and cleanly remove all components:

```bash
./install-omarchy-plugin.sh --uninstall
```

### 3. Systemd Background Service

The Tomigarchy Daemon runs as a systemd user service (`packaging/systemd/user/tomigarchy-companion.service`), binding to `$XDG_RUNTIME_DIR/tomigarchy/companion.sock` and writing `$XDG_STATE_HOME/tomigarchy/snapshot.json`:

```bash
# Start / stop / restart / check status via CLI
tomigarchy service start
tomigarchy service status
tomigarchy service restart
tomigarchy service stop

# Or standard systemctl commands
systemctl --user status tomigarchy-companion.service
```

### 4. Dual-Surface Tomigarchy Usage

- **Docked Tomigarchy**: Tomigarchy lives in the Omarchy panel. The avatar animates based on active chat priority, and the badge indicates unread outcomes or pending attention requests. Clicking opens the card for starting chats, steering or queueing follow-ups, stopping running turns, approving permissions, and answering questions.
- **Detached Tomigarchy**: Click "Detach to Desktop" in the card header. Tomigarchy detaches into a transparent, borderless layer-shell character on your desktop. Drag it anywhere.
- **Interact with Detached Tomigarchy**:
  - **Single Click**: Opens the active-chat card overlay anchored to Tomigarchy.
  - **Double Click** or **Click "Dock to Bar"**: Returns Tomigarchy to the Omarchy panel.

### 5. Global Hotkey (Hyprland)

Tomigarchy exposes a single contextual global shortcut IPC target (`omarchy-shell tomigarchy.companion hotkey`). Add a suggested keybinding to `~/.config/hypr/bindings.conf`:

```ini
bindd = SUPER SHIFT, T, Tomigarchy, exec, omarchy-shell tomigarchy.companion hotkey
```

Pressing the shortcut evaluates context in order:
1. **Unfocused Speech Bubble (2–3 discrete options):** Focuses the bubble's inline choices (`Arrow` keys navigate, `Enter` accepts, `Esc` releases focus, `Open chat` or a second press opens the chat).
2. **Most recent unresolved item:** Opens the card directly into the chat for the most recent unresolved attention request or unread outcome with keyboard focus in its response control or prompt field. After resolving it, pressing the shortcut again advances to the next unresolved item.
3. **No unresolved items:** Opens (or toggles closed) the card to the active-chat menu with **New chat** preselected and ready for immediate keyboard input.

### 6. CLI Commands

The unified `tomigarchy` CLI provides complete control from any terminal:

```bash
# Inspect current presentation snapshot
tomigarchy companion snapshot

# Start a managed agent thread in a workspace
tomigarchy companion start --workspace=/path/to/project --prompt="Refactor login flow"

# Send prompt or steering to a running thread
tomigarchy companion prompt <subjectId> "Please run tests before committing"

# Answer an interactive user question (e.g. choice or freeform answer)
tomigarchy companion answer <subjectId> <requestId> <turnId> "5432" --question-id=port

# Approve a pending permission request (e.g. command execution or file edit)
tomigarchy companion approve <subjectId> <requestId> <turnId> accept

# Acknowledge an unread outcome
tomigarchy companion acknowledge <subjectId>

# Resume a historical thread
tomigarchy companion resume <subjectId> "Continue where we left off"

# Check or configure agent provider authentication
tomigarchy companion auth status
tomigarchy companion auth setup chatgpt
tomigarchy companion auth login
```

---

## Avatar Pack Format

Custom avatar packs allow swapping the visual character and animation styling.

### Directory Structure

Avatar packs are discovered in user and bundled directories:
- **User Packs**: `$XDG_DATA_HOME/tomigarchy/avatars/<pack-id>/` (default: `~/.local/share/tomigarchy/avatars/<pack-id>/`)
- **Bundled Packs**: `plugin/avatars/<pack-id>/`

Each avatar pack directory contains:
```
~/.local/share/tomigarchy/avatars/my-avatar/
├── avatar.json      # Manifest defining sprite grid, dimensions, and animations
└── sprites.png      # Combined sprite sheet image
```

### `avatar.json` Manifest Specification

```json
{
  "schemaVersion": 1,
  "id": "starter",
  "name": "Tomigarchy Starter",
  "version": "1.0.0",
  "author": "Tomigarchy Team",
  "license": "MIT",
  "description": "Default pixel character for Omarchy",
  "spriteSheet": "sprites.png",
  "frameWidth": 32,
  "frameHeight": 32,
  "fps": 6,
  "animations": {
    "idle": {
      "row": 0,
      "frameCount": 4,
      "fps": 3,
      "loop": true
    },
    "running": {
      "row": 1,
      "frameCount": 4,
      "fps": 6,
      "loop": true
    },
    "attention": {
      "row": 2,
      "frameCount": 4,
      "fps": 5,
      "loop": true
    },
    "unread_outcome": {
      "row": 3,
      "frameCount": 4,
      "fps": 4,
      "loop": true
    },
    "failed": {
      "row": 4,
      "frameCount": 2,
      "fps": 2,
      "loop": true
    },
    "stale": {
      "row": 0,
      "frameCount": 1,
      "fps": 1,
      "loop": true
    }
  }
}
```

### Animation States & Priority Hierarchy

Tomigarchy evaluates all watched threads and animates the highest priority state:
1. **`attention`**: A thread has a pending permission approval or question waiting for user interaction.
2. **`failed`**: A thread encountered a fatal execution or tool failure.
3. **`unread_outcome`**: A thread completed work that has not yet been acknowledged by the user.
4. **`running`**: An agent thread is actively executing a turn or tool call.
5. **`idle`**: All active threads are quiet or waiting for new prompts.
6. **`stale`**: Engine connection lost or subjects expired without live status.

If an optional animation state is omitted from the pack, the renderer gracefully falls back to `idle`.

---

## Verification & Test Suite

Run the full verification suite across all layers:

```bash
# 1. Full companion and repository test suite
npm test

# 2. Strict companion TypeScript typecheck
npm run typecheck

# 3. Live end-to-end smoke test (Engine, Daemon, Question Answering & Quickshell Dual-Surface)
npm run test:smoke

# 4. Verify unpatched vendor seam integrity
git status vendor/t3code
```

All commands must exit 0 with clean diagnostics and an untouched vendor seam.

See the comprehensive [Parent Issue #37 Verification Report](docs/verification/issue-37-parent-verification.md) for full acceptance evidence across all sub-tickets.
