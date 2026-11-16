# Resolve Findings Ledger: Issue #54

**Issue Reference**: [Issue #54: Core Contracts & Generalized Provider Admin / Auth](https://github.com/AlasdairAnderson/tomigarchy/issues/54)  
**Parent Issue**: [Issue #51](https://github.com/AlasdairAnderson/tomigarchy/issues/51)  
**Pull Request**: [#75](https://github.com/AlasdairAnderson/tomigarchy/pull/75) (`t3/14367570`)  
**Review Base**: `origin/main` (`452e77861513434197c0d8592217a3bb874e83b5`)  
**Original Candidate**: `bfd05ef7cdeb7e5dd9ac04008f6d7850caef58da`  
**Date**: 2026-11-16T21:38:00Z  

---

## 1. Findings Accounting & Resolution Ledger

| ID / Source | Claim / Location | Evidence / Requirement | Resolution Path | Status / Rationale |
|---|---|---|---|---|
| **STD-1** (Standards — Hard Violation) | `plugin/CompanionWidget.qml:68-70, 391-401` & `plugin/CompanionTrayContent.qml:336, 368` omit `providerId`/`instanceId` and hardcode `"Use Codex CLI"`. | ADR-0006 §4 & §7; `CONTEXT.md`. Neither QML file was modified in PR #75. Quickshell UI provider cards, profile badging, and IPC wiring are explicitly scoped to **Issue #59** (blocked by #57 & #58). | Verify sibling issue scope (#59) and PR diff scope. | **DISPUTED**: Out of scope for Issue #54; Quickshell UI and QML IPC updates are tracked in [Issue #59](https://github.com/AlasdairAnderson/tomigarchy/issues/59). |
| **STD-2** (Standards — Hard Violation) | `companion/src/t3EngineAdapter.ts:1111-1116` (`start`) rejects `providerId !== "codex"` and lacks persistent default instance fallback. | ADR-0006 §2. Default instance fallback is scoped to **Issue #55** and `claudeAgent` thread lifecycle/`start` is scoped to **Issue #57** (both blocked by #54). Existing integration test `companion/test/t3-engine-integration.test.ts:111-118` explicitly requires `start` with `claudeAgent` to reject with `capability_unavailable` before #57. | Verify sibling issues #55 and #57 and integration test contract. | **DISPUTED**: Intentionally deferred to [Issue #55](https://github.com/AlasdairAnderson/tomigarchy/issues/55) and [Issue #57](https://github.com/AlasdairAnderson/tomigarchy/issues/57) (both blocked by #54). |
| **STD-3** (Standards — Hard Violation) | `companion/src/types.ts:185-207` omits `authStatus` and includes `authLogout` contrary to ADR-0006 §4. | ADR-0006 §4 listed `authStatus`, while Issue #54 AC specifies `authStart`, `authCancel`, and configuration commands; upstream `vendor/t3code/packages/contracts/src/rpc.ts:439-449` has no `provider.auth.status` RPC (`server.getConfig`/`refreshProviders` + `snapshot.json` / socket `status`). | Surface Decision Brief to engineer via `ask_question`; update ADR-0006 §4 on choice. | **FIXED**: Engineer decided to keep `ProviderAdminCommand` aligned with Issue #54 AC (omit `authStatus`; read status via `snapshot.json` and socket `status`). Updated `docs/adr/0006-claude-code-and-multi-account-management.md` §4 to clarify the boundary. |
| **STD-4** (Standards — Smell: Duplicated Code) | `companion/src/t3EngineAdapter.ts:1324-1425` repeats `resolvedInstanceId = input.instanceId ?? input.providerId; instanceId = ProviderInstanceId.make(resolvedInstanceId);` across 4 handlers. | Inspected `configureProvider`, `authStart`, `authCancel`, `authLogout`. Also noticed raw `SchemaError` would leak on invalid `instanceId` slugs. | Extract `resolveTargetInstance(input: ProviderTarget)` wrapping `ProviderInstanceId.make` in `CompanionCommandError("identity_mismatch", ...)`. | **FIXED**: Extracted `resolveTargetInstance` in `companion/src/t3EngineAdapter.ts` and called it from all 4 provider admin handlers. |
| **STD-5** (Standards — Smell: Data Clumps) | `companion/src/types.ts:196-207, 260-275` repeats `{ readonly providerId: string; readonly instanceId?: string; }` across admin commands, results, and handlers. | Inspected `ProviderAdminCommand`, `CompanionCommandResult`, and `ProviderAdminCommandHandlers`. | Define and export `ProviderTarget` in `companion/src/types.ts` and `companion/src/index.ts`. | **FIXED**: Extracted `ProviderTarget` interface and composed it across `ProviderAdminCommand`, `CompanionCommandResult`, and `ProviderAdminCommandHandlers`. |
| **STD-6** (Standards — Smell: Middle Man) | `plugin/CompanionWidget.qml:391-401` acts as parameter-stripping middle man to `dispatchCli(["auth", ...])`. | Same root cause as **STD-1**: `plugin/CompanionWidget.qml` is untouched in PR #75 and deferred to Issue #59. | Link to primary finding **STD-1**. | **DUPLICATE** of **STD-1** (and **DISPUTED** as out of scope for #54, tracked in #59). |
| **SPEC-1** (Spec — Missing/Partial) | Claimed `companion/test` has no test files and no integration or snapshot serialization tests pass with instance-aware provider status arrays. | Partially false (ignored `companion/test/codex-threads-and-auth.test.ts:1477-1760`), but **valid gap**: `t3-engine-integration.test.ts` did not verify live `engine.providers` or generalized admin dispatch, and `snapshot-persistence.test.ts` did not test `engine.providers` disk persistence. | Add integration assertions in `t3-engine-integration.test.ts`, disk serialization test in `snapshot-persistence.test.ts`, and regression tests in `codex-threads-and-auth.test.ts`. | **FIXED**: Added live headless engine checks for `engine.providers`, `configureProvider("claudeAgent", "claude-work")`, and `authCancel`, plus `snapshot.json` persistence test for multi-instance `engine.providers`. |
| **SPEC-2** (Spec — Missing/Partial) | `start` in `t3EngineAdapter.ts` rejects non-Codex and `cli.ts` hardcodes `providerId: "codex"` on `start`. | Same root cause as **STD-2**: `start` for `claudeAgent` and default instance fallback belong to Issue #55 and Issue #57 (blocked by #54). | Link to **STD-2**. | **DUPLICATE** of **STD-2** (**DISPUTED**, deferred to #55 and #57). |
| **SPEC-3** (Spec — Missing/Partial) | `configureProvider` only implements `upsert`, omitting `create`/`remove`, `displayName`, and env vars. | Verified in [Issue #55](https://github.com/AlasdairAnderson/tomigarchy/issues/55) ("Multi-Account Profile Settings Mutation & Default Instance Fallback", blocked by #54): `create`/`upsert`/`remove`, display labels, and `ANTHROPIC_API_KEY`/env vars are #55's exact acceptance criteria. | Verify Issue #55 AC. | **DISPUTED**: Explicitly scoped to [Issue #55](https://github.com/AlasdairAnderson/tomigarchy/issues/55), which is blocked by #54. |
| **SPEC-4** (Spec — Missing/Partial) | `authStatus` omitted from `ProviderAdminCommand` in `types.ts` and aggregator routing. | Duplicate of **STD-3** on Spec axis (ADR-0006 §4 vs Issue #54 AC). | Link to **STD-3** and engineer decision. | **DUPLICATE** of **STD-3** (**FIXED** via engineer decision + ADR-0006 §4 clarification). |
| **SPEC-5** (Spec — Scope Creep) | Claimed `subscriptionSharing?: boolean` on `CompanionProviderStatus` is unrequested scope creep. | `git show origin/main:companion/src/types.ts` line 97 and `codex-threads-and-auth.test.ts` lines 82, 93 confirm `subscriptionSharing` pre-existed in `origin/main` before #54. | Verify `origin/main` baseline. | **DISPUTED**: Pre-existing contract field preserved for backwards compatibility with existing callers/tests. |
| **SPEC-6** (Spec — Scope Creep) | Claimed `authLogout` is unrequested scope creep. | `git show origin/main:companion/src/types.ts` lines 225, 286 confirm `authLogout` pre-existed in `origin/main` before #54 and was generalized from `"codex"` to `ProviderTarget`. | Verify `origin/main` baseline. | **DISPUTED**: Pre-existing command generalized for backwards compatibility rather than dropped. |
| **SPEC-7** (Spec — Wrong Implementation) | `T3EngineAdapter.authStart` inspects `authState.url`, whereas `ProviderAuthState` uses `authorizationUrl` and `interaction.url`. | Verified `vendor/t3code/packages/contracts/src/providerSetup.ts:27-40, 108-124`: `ProviderAuthState` has `authorizationUrl: string \| null` and `interaction?: { url: string }` (`browser`/`deviceCode`). Checking only `authState.url` never opens OAuth browser or returns `authUrl`. | Extract `extractProviderAuthUrl` checking `authorizationUrl`, `interaction?.url`, then legacy `url`; call it in `authStart` and add unit tests. | **FIXED**: Implemented `extractProviderAuthUrl` in `companion/src/t3EngineAdapter.ts`, exported in `companion/src/index.ts`, wired into `authStart`, and covered in `codex-threads-and-auth.test.ts`. |
| **SPEC-8** (Spec — Wrong Implementation) | `fetchProviderStatus`, `inferProviderId`, and `mapServerProviderToCompanionStatus` retain hardcoded `"codex"` fallbacks/branching. | Verified `t3EngineAdapter.ts:217-300, 845-875, 986`. Upstream `CodexProvider` / `CodexManagedProvider` already emit `auth: { type: "chatgpt", label: "ChatGPT" }`. Fabricating a fake `codex` stub when `config.providers` is empty masks unconfigured/empty engine state. | Return `[]` in `fetchProviderStatus` when unpopulated/errored; remove `providerId === "codex"` branching in mapper; change `inferProviderId` empty fallback to `"unknown"` and skip unknown `thread.removed`; add unit tests. | **FIXED**: Removed all hardcoded `"codex"` fallbacks and branching across `fetchProviderStatus`, `mapServerProviderToCompanionStatus`, `inferProviderId`, and `thread.removed`. |

---

## 2. Decisions & Approved Scope Clarifications

- **STD-3 / SPEC-4 (`authStatus` in `ProviderAdminCommand`)**:
  - **Engineer Decision**: Keep `ProviderAdminCommand` aligned with Issue #54 AC (`configureProvider`, `authStart`, `authCancel`, `authLogout`) and keep status queries on `snapshot.json` and the daemon `status` socket command.
  - **Rationale**: Issue #54 AC explicitly scopes `ProviderAdminCommand` to `authStart`, `authCancel`, and configuration commands (plus pre-existing `authLogout`), and upstream `vendor/t3code` does not define a `provider.auth.status` RPC (`server.getConfig` and `server.refreshProviders` drive `snapshot.engine.providers`). Updated `docs/adr/0006-claude-code-and-multi-account-management.md` §4 to reflect this boundary.

---

## 3. Fixes & Verification Evidence

### Changed Files (Remediation Pass)
- `companion/src/types.ts`: Extracted `ProviderTarget` interface and reused it in `ProviderAdminCommand`, `CompanionCommandResult`, and `ProviderAdminCommandHandlers`.
- `companion/src/index.ts`: Exported `ProviderTarget` and `extractProviderAuthUrl`.
- `companion/src/t3EngineAdapter.ts`:
  - Added `resolveTargetInstance` (validating `ProviderInstanceId` cleanly into `CompanionCommandError("identity_mismatch", ...)`).
  - Added `extractProviderAuthUrl` (`authorizationUrl ?? interaction?.url ?? url`) and wired it into `authStart`.
  - Removed hardcoded `"codex"` stub in `fetchProviderStatus`, `"codex"` branching in `mapServerProviderToCompanionStatus`, `"codex"` default in `inferProviderId`, and `"codex"` guess on unknown `thread.removed`.
- `companion/test/codex-threads-and-auth.test.ts`: Fixed `exactOptionalPropertyTypes`/`noUncheckedIndexedAccess` diagnostics and added unit regression tests for `extractProviderAuthUrl` and generic `mapServerProviderToCompanionStatus` fallback.
- `companion/test/snapshot-persistence.test.ts`: Added `snapshot.json` persistence test for multi-instance `engine.providers` including `rateLimitResetAt`.
- `companion/test/t3-engine-integration.test.ts`: Added live headless engine checks for `engine.providers` population, generalized `configureProvider("claudeAgent", "claude-work")`, and `authCancel("claudeAgent", "claude-work")`. (Confirmed upstream `ProviderInstanceId` requires slug pattern `^[a-zA-Z][a-zA-Z0-9_-]*$`.)
- `docs/adr/0006-claude-code-and-multi-account-management.md`: Clarified §4 `ProviderAdminCommand` vs read-only status projection.

### Checks Executed
- `npm run typecheck`: Passed with 0 diagnostics across `@tomigarchy/companion` and `vendor/t3code`.
- `npm run test:companion`: Passed 7/7 test files, 51/51 tests (including live headless & external-local integration tests).
- `npm test`: Passed all 5 test gates (Vitest companion suite, Python state machine tests, Quickshell headless Wayland smoke test, packaging/systemd tests, and live end-to-end smoke test).
- `git status vendor/t3code`: Clean (100% untouched).

---

## 4. Next Steps

1. Commit remediation changes on branch `t3/14367570` and push to `origin/t3/14367570` (updating PR #75).
2. Re-run `code-review` on the updated diff (`origin/main...HEAD`), followed by `verify-implementation` as the final completion gate.
