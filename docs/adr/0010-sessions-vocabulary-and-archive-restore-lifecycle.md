# Sessions UI vocabulary and Archive / Restore lifecycle (`settle` / `unsettle`)

## Status

**Accepted** — amends [ADR-0005](0005-t3code-engine-orchestration-and-omarchy-companion.md) (§1–2 capability union) and partially supersedes [ADR-0007](0007-mid-turn-steering-stop-and-tomigarchy-vocabulary.md) (§3 presentation vocabulary).

## Context

Under [ADR-0007](0007-mid-turn-steering-stop-and-tomigarchy-vocabulary.md), user-facing UI strings standardized on **Chat(s)** and retired `"session"`, while `SubjectCapability` remained a closed seven-member union (`acknowledge`, `prompt`, `stop`, `approve`, `answer`, `start`, `resume`). Meanwhile, historical conversations were buried inside the New Chat drawer and only covered unobserved threads (`coverage === "historical"`), leaving no way to move finished active work out of sight without deleting or archiving it permanently.

Upstream `vendor/t3code` already provides a first-class settlement lifecycle (`thread.settle` / `thread.unsettle`, projected via `settledOverride` and `settledAt` on `OrchestrationV2ThreadShell`) that separates active work from past/settled threads while keeping full history readable and resumable.

## Decision

1. **UI Vocabulary: `Session` / `Sessions` and `Historic` (Superseding ADR-0007 §3 conversation term)**:
   - All user-facing UI surfaces (`plugin/`, tabs, section headers, action menus, empty states, toasts, and formatted error text) label conversations as **Session** / **Sessions** (retiring `"chat"` and `"thread"` from UI copy).
   - Past or settled conversations are labeled **Historic** in UI filters, pills, and empty states, with **Archive** and **Restore** as the user-facing lifecycle actions.
   - Internal domain models, daemon contracts, and technical identifiers retain `Thread` (`agent-thread`, `ThreadId`, `WatchedSubject`) and `Companion`.

2. **Extend `SubjectCapability` and `SubjectCommand` with `"settle"` and `"unsettle"` (Amending ADR-0005 §1–2 & ADR-0007 §1)**:
   - Extend the closed capability union to include `"settle"` and `"unsettle"`:
     ```typescript
     export type SubjectCapability =
       | "acknowledge"
       | "prompt"
       | "stop"
       | "approve"
       | "answer"
       | "start"
       | "resume"
       | "settle"
       | "unsettle";
     ```
   - `t3EngineAdapter` projects `settledOverride` and `settledAt` from `OrchestrationV2ThreadShell` onto watched subjects.
   - `"settle"` (UI: **Archive**) is advertised on managed, non-running Active threads and dispatches upstream `thread.settle`.
   - `"unsettle"` (UI: **Restore**) is advertised on settled threads and dispatches upstream `thread.unsettle` (`reason: "user"`).
   - **Historic** in the UI unifies both T3-settled threads (`settledOverride === "settled"`) and unobserved historical threads (`coverage === "historical"`). Clicking a Historic session opens its detail view for reading without immediately restoring it; sending a prompt or triggering **Restore** (`unsettle` or `resume`) moves it back to **Active**.

## Consequences

- **Unpatched Upstream Seam Preserved**: `vendor/t3code` remains unmodified; Archive and Restore rely strictly on upstream `thread.settle` and `thread.unsettle` commands.
- **Unified Historical UX**: Historical browsing moves out of the `+ New Session` drawer into a single Sessions list with a 3-way filter (`Active | Historic | All`, defaulting to `Active`).
- **Clear Term Boundary**: `CONTEXT.md` and UI copy align on **Session** / **Historic** / **Archive** / **Restore**, while daemon/protocol contracts stay backward-compatible on `Thread` and `settle` / `unsettle`.
