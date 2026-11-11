# Shared Codex owner with a minimal Omarchy panel first

> **Status: Superseded by [ADR-0005](0005-t3code-engine-orchestration-and-omarchy-companion.md)** (previously by [ADR-0004](0004-headless-t3-engine-and-omarchy-companion.md)).

Superseded by [ADR-0004](0004-headless-t3-engine-and-omarchy-companion.md), which selects an upstream-tracked headless T3 engine for managed threads alongside observed external sessions and a native Omarchy avatar companion.

Use a direct client of the same local shared Codex daemon/app-server as native Codex CLI, with a separate broker module and a minimal functional Omarchy panel as the first validation. The user requires companion-started and independently started threads, replies and approvals, accepts shared-daemon setup and exclusion of embedded/no-daemon sessions, and chose a panel immediately over a terminal-only proof. T3 Code is a source/design reference, not a runtime dependency.

This supersedes ADR-0002 as the integration direction; its transparent read-only bridge remains an experiment. Preserve ADR-0001's provider-independent thread-state seam, but the shared owner retains execution and native authentication. Launch origin does not imply execution ownership: both CLI and companion can initiate threads owned by the same daemon.

Source evidence makes this route a candidate, not a runtime guarantee. Warm joining the existing owner, reply routing, explicit supported approval responses, competing-decision handling and reconnect behavior must all be demonstrated through the panel before production build planning. Missing ownership/capability evidence means unavailable; a history resume through another owner is not an attachment fallback. Disconnects invalidate control availability, and owner restart invalidates native request identities.

The canonical decision and concrete proof criteria are recorded in [Choose the integration route and its smallest convincing validation](https://github.com/AlasdairAnderson/tomigarchy/issues/6). Implementation, installation, authentication entitlement and successful inference remain unverified.
