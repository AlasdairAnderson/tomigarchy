# Claude Code provider integration and multi-account management

## Status

**Accepted** — deepens [ADR-0005](0005-t3code-engine-orchestration-and-omarchy-companion.md).

## Context

Following ADR-0005, Tomigarchy established a clean boundary with an upstream-tracked, unpatched headless T3 Code engine (`vendor/t3code`), orchestrating Codex agent threads while projecting aggregate state to a native Quickshell desktop companion.

Users need to run both Codex and Claude Code, and frequently switch between different accounts or organizations (e.g. personal vs. work accounts, OAuth subscriptions vs. API keys). Previously, the companion layer modeled provider status and administration commands (`CompanionProviderStatus`, `ProviderAdminCommand`) with Codex-specific, single-instance assumptions (`authMethod?: "cli" | "chatgpt"`).

Upstream T3 Code natively supports multiple provider backends (including `ClaudeProvider` via `@anthropic-ai/claude-agent-sdk` with CLI fallback) and multi-account instance management through `ProviderInstanceRegistry` and `serverUpdateSettings` RPCs.

## Decision

1. **Unpatched Upstream Seam & Driver Probe**:
   - `vendor/t3code` remains 100% unpatched.
   - Claude Code execution is delegated entirely to upstream's native `ClaudeProvider` driver (`driver: "claudeAgent"`), supporting both the managed SDK process and system `claude` CLI via upstream's built-in environment probe.
   - Threads map deterministically into `SubjectKey`:
     ```typescript
     export interface SubjectKey {
       readonly environmentId: string;
       readonly kind: "agent-thread";
       readonly providerId: string;         // e.g. "claudeAgent", "codex"
       readonly providerInstanceId: string; // e.g. "claude:work", "codex:default"
       readonly nativeId: string;           // T3 ThreadId
     }
     ```

2. **Discrete Provider Instances & Per-Thread Binding**:
   - Multi-account identity is modeled as discrete `ProviderInstanceId` profiles matching upstream's `ServerProvider.instanceId`.
   - Each thread binds to a specific `providerInstanceId` at launch (`start` command). Multiple threads can execute concurrently against different accounts and providers without cross-thread credential mutation.
   - The companion aggregator maintains a persistent preferred default instance fallback when `start` omits `providerInstanceId`.

3. **Instance Management via Engine Settings RPC**:
   - Creating, modifying, or removing account profiles routes directly through T3 Code's native `serverUpdateSettings` RPC using `providerInstanceMutation` (`create`, `upsert`, `remove`), specifying the driver, display label, and environment variables (e.g., `ANTHROPIC_API_KEY`).
   - All credential and secret lifecycles remain delegated to T3 Code's `ProviderAuthService` and `SecretResolver`. No companion-side keyring daemon or token storage is introduced.

4. **Generalized Companion Admin & Status Contracts**:
   - `CompanionProviderStatus` in `snapshot.json` mirrors T3's instance-based records:
     ```typescript
     export interface CompanionProviderStatus {
       readonly instanceId: string;
       readonly providerId: string;
       readonly label?: string;
       readonly setupMode: "existing" | "managed";
       readonly status: "ready" | "unconfigured" | "unauthenticated" | "rate_limited" | "error";
       readonly authMethod?: "cli" | "oauth" | "api_key" | "chatgpt";
       readonly accountLabel?: string;
       readonly message?: string;
       readonly rateLimitResetAt?: string;
     }
     ```
   - `ProviderAdminCommand` is generalized from `providerId: "codex"` to accept arbitrary `providerId` and optional `instanceId` across admin actions (`configureProvider`, `authStart`, `authCancel`, `authLogout`); status reads remain on `snapshot.json` and the daemon `status` socket query (upstream T3 Code exposes `server.getConfig` / `server.refreshProviders` rather than a `provider.auth.status` RPC).

5. **Decoupled Request Normalization & Session Approvals**:
   - Claude Code tool permissions (bash command execution, file modifications, web fetching) map directly to Tomigarchy's existing decoupled `approve` and `answer` contracts.
   - Claude tool approvals support `acceptForSession` alongside single-turn `accept` and `decline` to prevent desktop notification fatigue during multi-step runs.

6. **Quota Exhaustion & Rate-Limit Degradation**:
   - Quota exhaustion and rate limits are projected in `snapshot.engine.providers` with reset timers.
   - Affected threads surface non-fatal attention cards recommending either waiting or cleanly forking the thread context to an alternative account profile via T3 engine's `t3_thread_transfer` (`action: "fork"`). Live threads are never mutated in-place.

7. **Unified Presentation UX**:
   - The dual-surface desktop companion (top-panel widget and detachable desktop pet) continues to project a single unified avatar priority (`attention` > `failed` > `unread_outcome` > `running` > `idle`) across all active threads.
   - Quickshell UI thread cards display clear provider and profile badges (e.g., `Claude (Work)`, `Codex (Personal)`).

## Consequences

- **Extensibility**: Makes onboarding additional providers and accounts consistent, relying on T3's native `ProviderInstanceRegistry`.
- **Zero Drift**: Avoids custom account storage or credential handling outside the authoritative engine.
- **Safety**: Thread-bound accounts and fork-based migration prevent mid-flight credential corruption and thread race conditions.
