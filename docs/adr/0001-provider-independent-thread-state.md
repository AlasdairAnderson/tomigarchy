# Provider-independent thread state with Codex and Claude Code first

> **Status: Superseded by [ADR-0005](0005-t3code-engine-orchestration-and-omarchy-companion.md)** (previously refined by [ADR-0004](0004-headless-t3-engine-and-omarchy-companion.md)).

Initial provider scope is narrowed to Codex first, and refined by [ADR-0004](0004-headless-t3-engine-and-omarchy-companion.md): an upstream-tracked headless T3 engine owns managed agent threads while Tomigarchy's companion seam wraps thread state in a `WatchedSubject` envelope (`agent-thread` now, `application` monitors later) for the Omarchy avatar and panel.

Initial provider scope is **Codex using ChatGPT authentication and Claude Code**. The companion owns a provider-independent thread model; adapters translate native observations into it. This lets the desktop remain consistent as providers are added without making the first provider's protocol the permanent model. Ordinary ChatGPT web/app conversation discovery is outside this initial integration pending a verified supported interface. Evidence and authentication constraints are recorded in [the research report](../research/agent-companion.md).

## Architectural shape

A local broker module owns thread identity, state reconciliation, attention requests, unread outcomes and persistence. Each provider adapter owns native discovery, event interpretation, authentication integration and focus targets. The Omarchy plugin consumes presentation snapshots and sends explicit focus/acknowledgement commands; it does not interpret native provider events or hold credentials.

The initial experience is status and focus. Codex managed execution can follow as a separate capability. Claude Code starts with observation of user-run sessions through configured hooks. Launching, resuming, sending prompts and answering approvals are optional capabilities, not assumptions baked into every adapter. Authentication remains specific to the supported provider route; a shared thread model does not imply interchangeable subscription access.

## Thread-state contract

The following is a proposed logical schema, not a choice of implementation language or an implemented protocol:

```typescript
type ThreadKey = {
  environmentId: string;
  providerId: string;          // open identifier: initially "codex", "claude-code"
  providerInstanceId: string; // isolates account/configuration instances
  nativeThreadId: string;
};

type ThreadSnapshot = {
  schemaVersion: 1;
  key: ThreadKey;
  parent?: ThreadKey;         // only if the provider establishes the relationship
  coverage: "managed" | "observed" | "historical";
  freshness: "current" | "stale" | "unknown";
  execution: "running" | "idle" | "unknown";
  currentTurnId?: string;
  lastOutcome?: {
    turnId: string;
    result: "completed" | "failed" | "interrupted";
    unread: boolean;
  };
  attention: Array<{
    requestId: string;
    kind: "approval" | "answer";
    turnId?: string;
  }>;
  observedAt?: string;
  capabilities: Array<"focus" | "resume" | "prompt" | "approve">;
};
```

Display metadata such as a redacted title/workspace and an opaque focus target accompanies the snapshot; credentials, transcripts, native payloads and executable focus commands do not. The adapter resolves the focus target internally. `capabilities` reports what is available for this thread now; account eligibility and ownership can change it. Observation is always possible only within the adapter's declared coverage.

Execution, outcome and attention are independent. A thread can be running with an unanswered question, or running a new turn while retaining an unread earlier result. Losing observation preserves the last execution/outcome but marks freshness stale. A historical thread begins unknown. Quiet output, a live process, or a history entry never establishes idle or successful completion.

## Adapter seam and ordering

The adapter interface opens an observation stream for a provider instance, with a fresh snapshot followed by changes, and accepts capability-gated commands addressed by `ThreadKey`. Native listing, pagination, hook buffering and protocol details stay inside the adapter. Stream setup reports coverage limitations; failure is explicit and makes affected observations stale.

Every internal change carries a schema version, adapter epoch, monotonic sequence and event ID. These are adapter/broker metadata, not claims that all providers supply ordered events. The broker rejects obsolete epochs, deduplicates events, and accepts turn-scoped changes only for their matching turn. It commits state and the consumed position together. Gaps trigger reconciliation and stale status until resolved. Adapters reconcile events received during discovery before declaring a snapshot current; when a hook source cannot recover missed activity, freshness remains unknown/stale rather than inventing a fresh snapshot.

Capabilities also need operation-specific preconditions. A future resume command must check ownership immediately before execution; historical discovery alone is insufficient. A future approval command must bind environment, provider instance, thread, turn and native request identity, and reject expired requests. Acknowledgement only changes companion-owned unread state. It never answers a question or grants permission.

The broker supplies a revisioned presentation snapshot to the plugin, so the plugin can reconnect by replacing its view rather than replaying provider events. Broker restart restores records as stale until reconciled. Provider authentication or transport errors describe integration health separately from a confirmed failed turn.

## Initial adapter mapping

- **Codex:** map app-server thread/turn/item events for sessions owned by the adapter. Translate native waiting flags into correlated attention requests. History imports remain historical until observed; another process's unloaded thread is not assumed idle. Authentication and cross-process observation require the validation identified in the research report.
- **Claude Code:** map configured lifecycle hooks for registered native sessions. Prompt submission establishes running; a stop is a turn observation whose meaning depends on continuation/background work. Only authoritative request-resolution evidence clears attention. Missing hooks or observer disconnection cannot establish completion. Focus returns the user to the owning session.
- **Future providers:** implement the same observation interface and advertise supported commands. Keep additional native details inside their adapters. Add a shared field only when its meaning is useful across providers; unknown native states map conservatively to unknown, with diagnostics available outside the companion UI.

No dynamically loaded third-party adapter system is required initially. Two built-in adapters exercise the seam without introducing a plugin runtime for broker code.

## Consequences and validation

Compared with a single status enum, this model needs explicit freshness, request and turn tracking. It prevents disconnected sessions from appearing finished and prevents provider differences from spreading into QML. The initial broker can persist current state and cursor metadata; a full event-sourced orchestration system is not required.

Implementation should verify concurrent providers with colliding native IDs, delayed old-turn events, duplicate/out-of-order events, observation gaps, broker restart, attention during active work, unread completion followed by a new turn, and focus on the correct account/environment. Acceptance requires both real provider adapters to demonstrate the shared semantics. This ADR records the architecture; implementation specifications and work items belong in GitHub Issues under this repository's tracker convention.
