# Mid-turn steering, stop capability, and Tomigarchy / chat vocabulary

## Status

**Accepted (partially superseded by [ADR-0010](0010-sessions-vocabulary-and-archive-restore-lifecycle.md))** — amends and extends [ADR-0005](0005-t3code-engine-orchestration-and-omarchy-companion.md) and aligns presentation terminology alongside [ADR-0006](0006-claude-code-and-multi-account-management.md). See [ADR-0010](0010-sessions-vocabulary-and-archive-restore-lifecycle.md) for the subsequent UI rename from **Chat** to **Session** and the addition of `settle` / `unsettle` capabilities.

## Context

Under [ADR-0005](0005-t3code-engine-orchestration-and-omarchy-companion.md), the Companion Aggregator (`companion/`) initially defined a closed six-capability union (`acknowledge`, `prompt`, `approve`, `answer`, `start`, `resume`) and referred to the user-facing character and surfaces as **Companion** and **Desktop Pet**, with conversations labeled as **Threads** or **Sessions**.

Operationalizing live interactive steering against the headless T3 Code engine (`vendor/t3code`) highlighted three gaps:
1. **Explicit Non-Restarting Turn Termination**: Users need an immediate **Stop** action for a running thread (including any delegated subagent tasks) without deleting or restarting the thread, settling the run cleanly as `interrupted`.
2. **Explicit Mid-Turn Prompt Routing (`steer` vs `queue`)**: Sending a prompt while a turn is running must distinguish whether to steer the currently executing turn immediately or queue a follow-up for after the active run settles—without ever restarting an active run.
3. **Clear UI vs. Domain Vocabulary**: In the Omarchy desktop UI, calling the character **"Tomigarchy"** (**Docked Tomigarchy** and **Detached Tomigarchy**) and labeling active conversations as **chats** improves clarity for end users, while retaining `Thread` and `Companion` inside domain contracts, daemon symbols, and technical package identifiers preserves API and plugin compatibility.

## Decision

1. **Add `"stop"` to `SubjectCapability` and `SubjectCommand` (Amending ADR-0005 §1–2)**:
   - The subject capability union is extended to include `"stop"`:
     ```typescript
     export type SubjectCapability =
       | "acknowledge"
       | "prompt"
       | "stop"
       | "approve"
       | "answer"
       | "start"
       | "resume";
     ```
   - `"stop"` is advertised dynamically on managed subjects only while `execution === "running"` and is omitted on idle, historical, observed, or stale subjects.
   - Dispatching `stop` (`SubjectCommand` / socket `"stop"`) invokes T3 Engine's `orchestration.dispatchCommand` with `type: "thread.stop"` and `stopDelegatedTasks: true`, without a UI confirmation dialog.
   - When the Engine settles the stopped turn, `mapThreadShellToObservation` projects `status === "interrupted"` into `turnOutcome` (`result: "interrupted"`) so it surfaces cleanly as an unread outcome until acknowledged.

2. **Explicit Mid-Turn `prompt` Delivery Modes (`steer` vs `queue`)**:
   - Extend the `prompt` command contract with optional `deliveryMode?: "steer" | "queue"`.
   - When the target thread has an active run (`activeRunId != null`):
     - `deliveryMode === "queue"` dispatches `{ type: "queue_after_active" }`.
     - Otherwise (`"steer"`, default), dispatches `{ type: "steer_active", targetRunId: thread.activeRunId }`.
   - When the target thread is idle, dispatches `{ type: "start_immediately" }`. Active runs are never restarted by `prompt`.
   - In the Quickshell tray input for a running chat, `Enter` dispatches `steer` and `Shift+Enter` dispatches `queue`, backed by explicit action affordances (`Steer ↵`, `Queue ⇧↵`), while preserving backward-compatible 2-arg `ShellIpc.prompt(subjectId, text)` alongside `promptWithMode(subjectId, text, deliveryMode)`.

3. **Presentation vs. Domain Vocabulary Boundary**:
   - **User-facing surfaces & metadata** (`plugin/`, `omarchy-plugin.json` display fields, avatar pack descriptions, status tooltips, user-facing action labels) refer to the character as **Tomigarchy**, the two desktop modes as **Docked Tomigarchy** and **Detached Tomigarchy**, and conversations as **chats** (retiring `"companion"`, `"pet"`, `"thread"`, and `"session"` from UI strings).
   - **Domain models, daemon internals, and technical identifiers** retain `Thread` (e.g., `agent-thread`, `ThreadId`), `WatchedSubject`, `Companion`, and canonical compatibility IDs (`tomigarchy.companion`, CLI binary/service identifiers).

## Consequences

- **ADR/Glossary Alignment**: Eliminates ambiguity between [CONTEXT.md](../../CONTEXT.md), [ADR-0005](0005-t3code-engine-orchestration-and-omarchy-companion.md), and the live companion/Quickshell implementation.
- **Unpatched Upstream Seam Preserved**: `vendor/t3code` remains 100% unmodified; `stop`, `steer_active`, and `queue_after_active` rely exclusively on upstream `orchestration.dispatchCommand` contracts.
- **Safe Incremental Evolution**: UI copy changes stay decoupled from internal TypeScript domain types and daemon IPC compatibility.
