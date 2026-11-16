# Agent Companion (ADR-0005)

A native Linux / Omarchy desktop companion that provides persistent awareness and interactive steering across agent threads running on an upstream-tracked headless T3 Code engine (`vendor/t3code`).

## Architectural Authority

Follows [ADR-0005](docs/adr/0005-t3code-engine-orchestration-and-omarchy-companion.md) and [ADR-0006](docs/adr/0006-claude-code-and-multi-account-management.md), superseding ADR-0001, ADR-0002, and ADR-0003, and deepening ADR-0004:
- **T3 Code Engine (`vendor/t3code/`)**: The authoritative headless orchestrator. Owns thread creation, model execution loops, turn settlement, workspace directory normalization, and runtime request resolution. The vendor seam remains 100% untouched and unpatched.
- **Companion Aggregator (`companion/`)**: A reactive headless daemon (`@tomigarchy/companion`). Connects to the T3 engine via Effect RPC / Unix socket, projects live thread states into a unified presentation `snapshot.json`, and routes UI commands (`start`, `prompt`, `approve`, `answer`, `resume`, `auth`) back to the engine.
- **Omarchy Presentation Plugin (`plugin/`)**: Native Quickshell plugin. Renders swappable avatar animations based on aggregate priority (`attention` > `failed` > `unread_outcome` > `running` > `idle`) across dual desktop surfaces (docked bar widget and detachable floating desktop pet).

## Retired Seams

- **Retire Window Focus Jumping**: Window-address tracking, foreign CLI hook multiplexing, and window-focus jumping across Hyprland are retired from the core companion model.
- **Strict Capability Set**: Capabilities are strictly `acknowledge`, `prompt`, `approve`, `answer`, `start`, and `resume`.
- **Decoupled Request Contracts**: Permission approvals (`approve`) and user-input questions (`answer`) are cleanly decoupled, turn-bound, and schema-key mapped.

## Language & Domain Concepts

**Companion**:
The user's desktop character and attention surface across watched agent threads.
_Avoid_: ChatGPT clone

**Avatar**:
A replaceable character pack whose animations express the companion's highest-priority state.
_Avoid_: Theme, skin

**Dual-Surface Companion UX**:
- **Docked Surface**: Companion avatar and activity indicators embedded cleanly in the Omarchy panel.
- **Detached Surface (Desktop Pet)**: Transparent, borderless layer-shell window displaying the animated avatar freely positioned and draggable on the desktop. Clicking opens the companion card overlay; double-clicking or docking returns it to the panel.

**Watched Subject**:
An agent thread whose activity, outcomes, and attention requests the companion tracks.

**Agent Provider**:
The agent product carrying out work (e.g. Codex or Claude Code), supported behind the unpatched engine seam. A model name or subscription plan is not an agent provider.

**Provider Instance (Account / Profile)**:
A configured instance of an agent provider with its own identity, credentials, environment, and rate limits (e.g., `claude:work`, `claude:personal`, `codex:default`). Bound to threads at creation.

**Thread**:
A continuing conversation with one agent provider, containing successive turns and any explicitly linked child threads.
_Avoid_: Task (when referring to the conversation)

**Turn**:
One attempt by an agent to respond or carry out work within a thread. A finished turn does not establish that the user's whole task is complete.

**Attention Request**:
An unresolved request for user input (`answer`), permission (`approve`), or intervention associated with a watched subject. It can coexist with ongoing work.

**Managed Thread**:
A thread whose execution and runtime lifecycle are owned by the companion's authoritative T3 Code engine.

**Historical Thread**:
A known conversation for which no current execution observation has been established. Can be resumed via `resume`.

**Freshness**:
The confidence that the last observation still describes current activity: `current`, `stale`, or `unknown`.

**Unread Outcome**:
A reported turn or subject result the user has not yet acknowledged in the companion. Acknowledging it does not resolve an attention request.
