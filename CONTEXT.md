# Tomigarchy (ADR-0005 / ADR-0007 / ADR-0010)

A native Linux / Omarchy desktop awareness and interactive steering surface (**Tomigarchy** in UI copy; **Companion** in daemon/code modules) across agent threads running on an upstream-tracked headless T3 Code engine (`vendor/t3code`).

## Architectural Authority

Follows [ADR-0005](docs/adr/0005-t3code-engine-orchestration-and-omarchy-companion.md), [ADR-0006](docs/adr/0006-claude-code-and-multi-account-management.md), [ADR-0007](docs/adr/0007-mid-turn-steering-stop-and-tomigarchy-vocabulary.md), [ADR-0008](docs/adr/0008-isolated-verification-sandbox.md), [ADR-0009](docs/adr/0009-vendor-overlay-and-upstream-refresh.md), and [ADR-0010](docs/adr/0010-sessions-vocabulary-and-archive-restore-lifecycle.md), superseding ADR-0001, ADR-0002, and ADR-0003, and deepening ADR-0004:
- **T3 Code Engine (`vendor/t3code/`)**: The authoritative headless orchestrator, tracked strictly from the latest stable release (`v*.*.*`) of upstream `pingdotgg/t3code`. Owns thread creation, model execution loops, turn settlement, workspace directory normalization, and runtime request resolution. Orchestration, provider execution, and runtime logic remain 100% unmodified from upstream; only the tracked **Vendor Overlay** (workspace wiring, Tier 1 XDG isolation & identity, Tier 2 branding hygiene) is applied via `npm run sync:vendor` (ADR-0009).
- **Companion Aggregator (`companion/`)**: A reactive headless daemon (`@tomigarchy/companion`). Connects to the T3 engine via Effect RPC / Unix socket, projects live thread states into a unified presentation `snapshot.json`, and routes UI commands (`start`, `prompt`, `stop`, `approve`, `answer`, `resume`, `settle`, `unsettle`, `auth`) back to the engine.
- **Omarchy Presentation Plugin (`plugin/`)**: Native Quickshell plugin. Renders swappable avatar animations based on aggregate priority (`attention` > `failed` > `unread_outcome` > `running` > `idle`) across dual desktop surfaces (**Docked Tomigarchy** bar widget and **Detached Tomigarchy** floating surface).

## Retired Seams

- **Retire Window Focus Jumping**: Window-address tracking, foreign CLI hook multiplexing, and window-focus jumping across Hyprland are retired from the core companion model.
- **Strict Capability Set**: Capabilities are strictly `acknowledge`, `prompt`, `stop`, `approve`, `answer`, `start`, `resume`, `settle`, and `unsettle` (`stop` is exposed on managed subjects only while `execution === "running"`; `settle` is exposed on managed, non-running Active subjects; `unsettle` is exposed on settled subjects).
- **Decoupled Request Contracts**: Permission approvals (`approve`) and user-input questions (`answer`) are cleanly decoupled, turn-bound, and schema-key mapped.
- **No Active-Run Restart on `prompt`**: Prompting a running thread dispatches `steer` (default, `steer_active`) or `queue` (`queue_after_active`); interrupting work is explicit via `stop`.

## Language & Domain Concepts

**Tomigarchy** (UI / user-facing) / **Companion** (internal daemon & codebase):
The user's desktop character and attention surface across watched agent threads. User-facing plugin strings, tooltips, and metadata refer to the character as **Tomigarchy**; internal daemon APIs, symbols, and technical plugin IDs (`tomigarchy.companion`) retain **Companion**.
_Avoid_: ChatGPT clone; avoid `"companion"` or `"pet"` in user-facing UI labels.

**Avatar**:
A replaceable character pack whose animations express Tomigarchy's highest-priority state.
_Avoid_: Theme, skin

**Starter Tomigarchy**:
The bundled default avatar shipped with Tomigarchy, based on the repository's retro CRT character. Always available as the non-deletable fallback when no custom avatar is selected.
_Avoid_: Starter Sentinel, mascot (in UI or spec copy)

**Dual-Surface Tomigarchy UX**:
- **Docked Tomigarchy**: Tomigarchy avatar and activity indicators embedded cleanly in the Omarchy panel.
- **Detached Tomigarchy**: Transparent, borderless layer-shell window displaying the animated avatar freely positioned and draggable on the desktop (implemented internally by `CompanionPetWindow`). Clicking opens the Tomigarchy card overlay; double-clicking or docking returns it to the panel.

**Watched Subject**:
An agent thread whose activity, outcomes, and attention requests the companion tracks.

**Agent Provider**:
The agent product carrying out work (e.g. Codex, Claude Code, or Antigravity), supported behind the upstream-tracked engine seam. A model name or subscription plan is not an agent provider.

**Vendor Overlay**:
The tracked, conflict-checked set of non-orchestration edits (`scripts/vendor-overlay/t3code-overlay.mjs`) applied on top of upstream `pingdotgg/t3code` stable releases during `npm run sync:vendor`: headless workspace wiring, Tier 1 functional XDG/env/OAuth/deep-link isolation, and Tier 2 branding hygiene. Orchestration and provider runtime logic are never part of the overlay.

**Provider Instance (Account / Profile)**:
A configured instance of an agent provider with its own identity, credentials, environment, and rate limits (e.g., `claude:work`, `claude:personal`, `codex:default`). Bound to threads at creation.

**Thread** (domain & code) / **Session** (UI / user-facing):
A continuing conversation with one agent provider, containing successive turns and any explicitly linked child threads. Use **Thread** in domain models, daemon contracts, and tests; label threads as **sessions** in user-facing UI strings (retiring `"thread"` and `"chat"` in UI copy).
_Avoid_: Task (when referring to the conversation), Chat (in UI copy)

**Turn**:
One attempt by an agent to respond or carry out work within a thread. A finished turn does not establish that the user's whole task is complete. When a turn is interrupted via `stop`, it settles with an `interrupted` turn outcome.

**Prompt Delivery Mode (`steer` vs `queue`)**:
When `execution === "running"`, `prompt` accepts `deliveryMode: "steer"` (default, `Enter`, injects into the active turn via `steer_active`) or `"queue"` (`Shift+Enter`, queues a follow-up via `queue_after_active`). When `execution === "idle"`, `prompt` starts immediately (`start_immediately`).

**Attention Request**:
An unresolved request for user input (`answer`), permission (`approve`), or intervention associated with a watched subject. It can coexist with ongoing work.

**Managed Thread**:
A thread whose execution and runtime lifecycle are owned by the companion's authoritative T3 Code engine.

**Historical Thread** (domain & code) / **Historic Session** (UI / user-facing):
A session kept out of the **Active** list—either a managed thread explicitly settled via T3 Code's `thread.settle` (UI action: **Archive**) or an unobserved past conversation (`coverage: "historical"`). Clicking a Historic session opens its detail view for reading; sending a prompt or triggering **Restore** (`thread.unsettle` / `resume`) brings it back to **Active**.

**Freshness**:
The confidence that the last observation still describes current activity: `current`, `stale`, or `unknown`.

**Unread Outcome**:
A reported turn or subject result the user has not yet acknowledged (`completed`, `failed`, or `interrupted`). Acknowledging it does not resolve an attention request.

**Verification Sandbox**:
An isolated, self-contained runtime for exercising and visually inspecting Tomigarchy end-to-end without affecting the user's live desktop, companion service, or real agent threads.
_Avoid_: Dev container, VM, test env

**Developer Tools**:
The user's local desktop applications for inspecting a chat's workspace across four categories: **Terminal**, **Editor**, **File Manager**, and **Diff Viewer**. Terminal, Editor, and File Manager fall back to the desktop's system default when unset; Diff Viewer is opt-in and disabled when unset. Local tool choices are private to the user's machine and never appear in the shared daemon snapshot.
_Avoid_: "Developer Tool Overrides" in UI copy
