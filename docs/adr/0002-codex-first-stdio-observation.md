# Codex first through a transparent harness connection

> **Status: Superseded by [ADR-0005](0005-t3code-engine-orchestration-and-omarchy-companion.md)** (previously by [ADR-0003](0003-shared-codex-owner-with-omarchy-panel.md)).

Superseded as the expanded companion's integration direction by [ADR-0003](0003-shared-codex-owner-with-omarchy-panel.md). The read-only bridge remains an existing experiment; it does not implement the newly required shared-owner control path.

The initial implementation supports Codex with the owning harness's authentication only; Claude is deferred. This narrows the initial provider scope in ADR-0001 while preserving its provider-independent thread state. ChatGPT web/app conversations are excluded by product scope, rather than an integration discovery goal.

Use a transparent stdio bridge around the harness's app-server command. Observing the authoritative connection preserves native sign-in and approval handling without pretending that a separate observer can attach to every running session. The trade-off is explicit harness configuration and connection-scoped coverage. The bridge owns no agent commands, so it advertises no control capabilities.

Each bridge publishes a separate atomic snapshot with an epoch and expiring connection lease. A single ordered transport avoids introducing a durable event bus; malformed or oversized observation frames permanently mark that epoch incomplete. The presentation consumer must preserve competing observations rather than arbitrarily merging two owners. A broker with authoritative multi-connection reconciliation remains future work.

Native waiting flags are retained separately from correlated attention requests, because a status notification does not necessarily identify a request. Provider-specific flags remain in the Codex adapter's mapping. State currently records the latest unread outcome; acknowledgement is deferred.
