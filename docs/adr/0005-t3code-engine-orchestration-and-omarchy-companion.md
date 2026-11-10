# Upstream-tracked headless T3 engine with a native Omarchy desktop avatar companion

## Status

**Accepted** — supersedes [ADR-0001](0001-provider-independent-thread-state.md), [ADR-0002](0002-codex-first-stdio-observation.md), and [ADR-0003](0003-shared-codex-owner-with-omarchy-panel.md); deepens and operationalizes [ADR-0004](0004-headless-t3-engine-and-omarchy-companion.md).

## Context

Previous architecture specifications (ADR-0001 through ADR-0003) were drafted under the assumption that Tomigarchy was primarily a standalone desktop daemon attempting warm stdio attachment and process monitoring to foreign terminal CLIs (Codex, Claude Code) with window-focus jumping across Hyprland.

With ADR-0004, Tomigarchy adopted an **upstream-tracked headless T3 Code engine (`t3code`)** as its core orchestration authority. This fundamentally altered the system boundaries:
1. The **T3 Code engine** is the sole orchestration authority for agent threads, workspaces, turns, provider instances, run queues, and runtime requests (permission approvals and user input questions).
2. **Tomigarchy** is the native Linux / Omarchy desktop companion: a reactive daemon that connects to the T3 engine via Effect RPC / Unix socket, aggregates live thread priority into swappable avatar animations, and exposes a native Quickshell UI (tray bar widget and detachable/floating transparent desktop pet).
3. Legacy concepts like window `focus` jumping, external terminal hook reconciliation, and speculative process-level resume guards in the companion are no longer relevant for managed agent orchestration.

## Decision

1. **Clear Division of Authority**:
   - **T3 Code Engine (`vendor/t3code/`)**: Owns thread creation, run loops, provider integrations (Codex, etc.), workspace directory normalization, turn settlement, and runtime request resolution. Upstream code remains completely unmodified and unpatched.
   - **Companion Aggregator (`companion/`)**: A headless projection daemon. Connects to the T3 engine via supported RPC/event streams, maps reactive thread states into a unified presentation `snapshot.json`, and routes UI commands (`start`, `prompt`, `approve`, `answer`, `resume`, `auth`) back to the engine.
   - **Omarchy Presentation Plugin (`plugin/`)**: Native Quickshell plugin. Consumes `snapshot.json` exclusively, animates custom avatar packs according to aggregate priority (`attention` > `failed` > `unread_outcome` > `running` > `idle`), and provides interactive steering, prompt submission, and question/approval response cards.

2. **Retire Foreign Terminal Observation & Window Focus**:
   - Deprecate and remove terminal window-focus jumping (`focus` capability), window address tracking, and CLI hook multiplexing from the core companion model.
   - The thread capability union is strictly:
     ```typescript
     export type SubjectCapability =
       | "acknowledge"
       | "prompt"
       | "approve"
       | "answer"
       | "start"
       | "resume";
     ```
   - If an external application or desktop window navigation feature is needed in the future, it will be modeled as an Omarchy desktop extension, not conflated with agent thread state.

3. **Dual Surface Experience: Bar Widget & Detachable Transparent Avatar**:
   - **Docked by Default**: The avatar lives in the Omarchy top panel (alongside or integrated with the Omarchy Agents section), displaying a compact state icon and providing quick access to thread cards.
   - **Detachable Floating Pet**: The user can "tear off" or detach the avatar into a borderless, transparent layer-shell surface that can be dragged freely around the screen. Only the animated avatar renders without panel chrome, animating state live on the desktop. Clicking the floating avatar displays the companion card overlay; double-clicking or clicking "dock" returns it to the panel.

4. **Authoritative Lifecycle Delegation**:
   - Precondition checks on command dispatch (`approve`, `answer`, `resume`) validate turn-binding and request payload semantics at the companion ingress boundary, but delegate authoritative lifecycle state transitions to the T3 engine.
   - Redundant daemon-restart epoch reconciliation loops and speculative process ownership checks are retired in favor of T3 engine state events.

## Consequences

- **Radical Simplification**: Eliminates hundreds of lines of fragile window-address parsing, case normalization, and hook tracking across `companion/`.
- **Clean Contracts**: Command dispatch contracts (`approve` vs `answer`) are cleanly decoupled and mapped directly to T3 engine's runtime requests (`runtime-request.respond`).
- **Zero Vendor Seam Patching**: Completely satisfies ADR-0004's requirement that `vendor/t3code` remains an unpatched upstream seam.
- **Superior Desktop UX**: Users get a persistent, delightful companion avatar that can either nest unobtrusively in the Omarchy bar or float transparently on their desktop.
