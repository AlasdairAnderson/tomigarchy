# Upstream-tracked headless T3 engine with a native Omarchy avatar companion

> **Status: Refined and operationalized by [ADR-0005](0005-t3code-engine-orchestration-and-omarchy-companion.md)**. Supersedes [ADR-0003](0003-shared-codex-owner-with-omarchy-panel.md).

Use an upstream-tracked headless `t3code` server/provider engine (MIT) to own **managed threads**—starting with Codex via both existing CLI authentication and OpenAI's local open-source ChatGPT plan-sharing sign-in—and pair it with a separate Tomigarchy companion aggregator, swappable custom **avatar** packs, and a native Omarchy Quickshell plugin. Treat independently started terminal sessions and future local applications as **observed** watched subjects (`status`, `attention`, and `focus`) or imported **historical threads**, rather than requiring shared-daemon warm attachment. This supersedes [ADR-0003](0003-shared-codex-owner-with-omarchy-panel.md) and refines [ADR-0001](0001-provider-independent-thread-state.md).

## Why

Shared-daemon warm-join is a fragile, Codex-specific path that conflicts with OpenAI's isolated managed token-sharing runtime, Omarchy's per-account `CODEX_HOME` wrappers, and non-Codex agent harnesses (Claude Code, ACP, OpenCode) that run as owned child processes. Reusing T3's headless server and provider packages avoids reimplementing thousands of lines of protocol normalization, PKCE registration, token refresh, turn steering, approval correlation, and recovery, while keeping Electron out of the desktop experience.

Keeping `t3code` as an upstream-tracked headless engine rather than hard-forking and stripping its orchestrator preserves clean upstream merges as agent CLIs change. Placing Tomigarchy's companion seam above that engine isolates avatar packs, priority reduction, Hyprland window focus, and future application monitors from T3's internal event store, and allows optionally connecting to an already-running local T3 Code server.

## Consequences and boundaries

- **Two distinct seams:** The **agent-harness seam** stays inside the upstream-tracked T3 engine for managed agent threads, turns, prompts, and approvals. Above it, the **companion seam** exposes normalized `WatchedSubject` snapshots (`kind: "agent-thread"` initially, extensible to `"application"` later) with independent execution/activity, attention requests, unread outcomes, freshness, and capability-gated actions (`focus`, `acknowledge`, `prompt`, `approve`).
- **Own identity and storage:** MIT licenses T3's code (retaining T3 Tools Inc.'s copyright notice), not its product identity or vendor agreements. Tomigarchy must use its own client metadata, OAuth registration identity, and isolated XDG config/state/secret directories, and never expose tokens or raw transcripts in Quickshell snapshots.
- **Provider-specific subscription validation:** Codex launches first; additional providers (Claude, ACP, OpenCode) remain gated on verifying each provider's unmodified-binary or third-party authentication rules before enabling subscription routes.
