# Tomigarchy (ADR-0005)

Tomigarchy is a native Linux / Omarchy desktop character that provides persistent awareness and interactive steering across agent threads running on an upstream-tracked headless T3 Code engine (`vendor/t3code`).

## Architectural Authority

Follows [ADR-0005](docs/adr/0005-t3code-engine-orchestration-and-omarchy-companion.md) as amended by [ADR-0006](docs/adr/0006-tomigarchy-steering-and-on-demand-conversation.md), superseding ADR-0001, ADR-0002, and ADR-0003, and deepening ADR-0004:
- **T3 Code Engine (`vendor/t3code/`)**: The authoritative headless orchestrator. Owns thread creation, model execution loops, turn settlement, workspace directory normalization, and runtime request resolution. The vendor seam remains 100% untouched and unpatched.
- **Tomigarchy Daemon (`companion/`)**: A reactive headless daemon (`@tomigarchy/companion`). Connects to the T3 engine via Effect RPC / Unix socket, projects live thread states into a unified presentation `snapshot.json`, and routes UI commands (`start`, `prompt`, `approve`, `answer`, `resume`, `stop`, `auth`) back to the engine. Serves conversation content to the plugin on demand, in memory only (ADR-0006).
- **Omarchy Presentation Plugin (`plugin/`)**: Native Quickshell plugin. Renders swappable avatar animations based on aggregate priority (`attention` > `failed` > `unread_outcome` > `running` > `idle`) for docked and detached Tomigarchy.

## Retired Seams

- **Retire Window Focus Jumping**: Window-address tracking, foreign CLI hook multiplexing, and window-focus jumping across Hyprland are retired from the core model.
- **Strict Capability Set**: Capabilities are strictly `acknowledge`, `prompt`, `approve`, `answer`, `start`, `resume`, and `stop` (ADR-0006).
- **Decoupled Request Contracts**: Permission approvals (`approve`) and user-input questions (`answer`) are cleanly decoupled, turn-bound, and schema-key mapped.

## Language & Domain Concepts

**Tomigarchy**:
The user's desktop character: the attention and steering surface across watched agent threads. It can show a watched thread's conversation and carry the user's messages into it, but never talks to a model itself; every message goes to that thread's agent provider.
_Avoid_: Companion, pet, desktop pet, ChatGPT clone

**Tomigarchy Daemon**:
The background process that watches the engine on Tomigarchy's behalf and carries the user's commands back to it.
_Avoid_: Companion, aggregator

**Avatar**:
A replaceable character pack whose animations express Tomigarchy's highest-priority state.
_Avoid_: Theme, skin

**Docked / Detached Tomigarchy**:
- **Docked Tomigarchy**: Tomigarchy embedded in the Omarchy panel.
- **Detached Tomigarchy**: Tomigarchy torn off the panel and placed freely on the desktop, showing only the avatar. Clicking opens its card; docking returns it to the panel.

**Watched Subject**:
An agent thread whose activity, outcomes, and attention requests Tomigarchy tracks.

**Agent Provider**:
The agent product carrying out work, initially Codex (supporting both existing CLI login and managed ChatGPT subscription modes), with additional providers following behind the engine seam. A model name or subscription plan is not an agent provider.

**Thread**:
A continuing conversation with one agent provider, containing successive turns and any explicitly linked child threads. Shown to users as a **chat**.
_Avoid_: Task (when referring to the conversation); Session (collides with session-scoped approval)

**Turn**:
One attempt by an agent to respond or carry out work within a thread. A finished turn does not establish that the user's whole task is complete.

**Attention Request**:
An unresolved request for user input (`answer`), permission (`approve`), or intervention associated with a watched subject. It can coexist with ongoing work.

**Managed Thread**:
A thread whose execution and runtime lifecycle are owned by the engine.

**Historical Thread**:
A known conversation for which no current execution observation has been established. Can be resumed via `resume`.

**Freshness**:
The confidence that the last observation still describes current activity: `current`, `stale`, or `unknown`.

**Unread Outcome**:
A reported turn or subject result the user has not yet acknowledged in Tomigarchy. Acknowledging it does not resolve an attention request.

**Steer**:
A user message delivered into the turn that is currently running, redirecting it without waiting for it to settle. The default when the user sends to a running thread.

**Queued Follow-up**:
A user message held until the running turn settles, then started as the next turn. Chosen explicitly by the user instead of a steer.
_Avoid_: Restart (discarding the running turn is not offered by Tomigarchy)

**Stop**:
The user ending a thread's running turn (and any delegated work under it). The turn's outcome becomes `interrupted`; the engine, not Tomigarchy, is responsible for leaving the workspace in a safe state.
_Avoid_: Cancel (reserved for declining an attention request)

**Engine**:
The headless orchestrator that runs every managed thread. It ships with Tomigarchy and is always present.
_Avoid_: T3 Code (when meaning the engine)

**T3 Code App**:
The separate T3 Code desktop or web application. Optional: the user may not have it installed, and nothing in Tomigarchy assumes or links to it.

**Speech Bubble**:
A notification spoken by the detached avatar when it is visible on the focused monitor, in place of a desktop notification. Carries the thread's title and a one-line summary.
_Avoid_: Toast, popup
