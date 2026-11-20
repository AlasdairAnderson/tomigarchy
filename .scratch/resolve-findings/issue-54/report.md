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

### Checks Executed (Pass 1)
- `npm run typecheck`: Passed with 0 diagnostics across `@tomigarchy/companion` and `vendor/t3code`.
- `npm run test:companion`: Passed 7/7 test files, 51/51 tests (including live headless & external-local integration tests).
- `npm test`: Passed all 5 test gates (Vitest companion suite, Python state machine tests, Quickshell headless Wayland smoke test, packaging/systemd tests, and live end-to-end smoke test).
- `git status vendor/t3code`: Clean (100% untouched).

---

## 4. Pass 2 Re-review Findings & Resolution Ledger (`origin/main..3aa1132`)

| ID / Source | Claim / Location | Evidence / Requirement | Resolution Path | Status / Rationale |
|---|---|---|---|---|
| **STD2-1** (Standards — Smell: Duplicated Code) | `companion/src/cli.ts:364-393` repeats `providerId: req.providerId ? String(req.providerId) : "codex"`, `instanceId: req.instanceId ? String(req.instanceId) : undefined`, and similar optional-string decoding across 4 daemon socket branches (`configureProvider`, `authStart`, `authCancel`, `authLogout`). | Inspected `runDaemon` socket dispatcher in `companion/src/cli.ts`; assigning `undefined` to optional properties also risked future `exactOptionalPropertyTypes` drift. | Extract `decodeProviderTarget(req)` returning `ProviderTarget` (defaulting omitted `providerId` to `"codex"` for pre-#59 QML IPC) and use conditional spreads for optional `configureProvider` string paths; collapse `authStart`/`authCancel`/`authLogout` dispatch. | **FIXED**: Extracted `decodeProviderTarget` in `companion/src/cli.ts` (exported via `companion/src/index.ts`), refactored `runDaemon`, and added unit tests. |
| **STD2-2** (Standards — Smell: Duplicated Code) | `companion/src/cli.ts:598-641` (`case "auth"`) duplicates `{ providerId, ...(instanceId ? { instanceId } : {}) }` payload assembly across 4 subcommands and mixes flag parsing with command dispatch. | Inspected `runCli` `case "auth"` and help text in `companion/src/cli.ts`. | Extract `parseAuthCliArgs(subcommand, restArgs)` building `ProviderTarget` once and mapping `login`/`cancel`/`logout` via `AUTH_SOCKET_COMMANDS`; update CLI help text to list `auth cancel` and `[--provider=ID] [--instance=ID]`. | **FIXED**: Extracted `parseAuthCliArgs` in `companion/src/cli.ts` (exported via `companion/src/index.ts`), refactored `case "auth"`, and updated help output. |
| **STD2-3** (Standards — Smell: Duplicated Code) | `companion/src/companion.ts:745-803` repeats `providerId: command.providerId` and `...(instanceId ? { instanceId } : {})` across 4 provider admin branches in `dispatch`. | Inspected `dispatch` in `companion/src/companion.ts`. | Extract local `toProviderTarget(target, fallbackInstanceId?)` helper inside `dispatch` and reuse across `configureProvider`, `authStart`, `authCancel`, and `authLogout`. | **FIXED**: Extracted `toProviderTarget` in `companion/src/companion.ts`. |
| **STD2-4** (Standards — Smell: Divergent Change) | `.scratch/resolve-findings/issue-54/report.md` is tracked in git inside the feature PR diff. | Verified via `git ls-files .scratch/`: this repo intentionally commits per-issue resolve-findings and verification ledgers alongside implementation PRs (e.g., `issue-27`, `issue-38`, `issue-39`, `issue-40`, `issue-41`, and `.scratch/verification/issue-*`). | Document repository convention in Pass 2 ledger. | **DISPUTED**: Follows established repository workflow (`git ls-files .scratch/` shows all prior issue ledgers committed on `origin/main`). |
| **SPEC2-1** (Spec — Scope Creep) | `.scratch/resolve-findings/issue-54/report.md` committed in PR diff. | Duplicate of **STD2-4** on Spec axis. | Link to **STD2-4**. | **DUPLICATE** of **STD2-4** (**DISPUTED**; standard committed audit ledger in this repository). |
| **SPEC2-2** (Spec — Scope Creep) | `companion/src/cli.ts` additions for `--provider=`, `--instance=`, `auth cancel`, and daemon socket pass-through were not explicitly listed in Issue #54 AC. | Inspected `companion/src/cli.ts` and `companion/test/codex-threads-and-auth.test.ts`: daemon socket IPC (`runDaemon`) and CLI (`tomigarchy auth`) form the local boundary exercising `ProviderAdminCommand` until Quickshell UI integration in Issue #59, while defaulting omitted `providerId` to `"codex"` for pre-#59 QML compatibility. | Retain minimal backwards-compatible pass-through; keep Issue #59 QML updates out of PR #75. | **DISPUTED**: Minimal backwards-compatible CLI/daemon boundary required to dispatch generalized `ProviderAdminCommand`s before Issue #59. |
| **SPEC2-3** (Spec — Scope Creep) | `docs/adr/0006-claude-code-and-multi-account-management.md:55` edited in PR #75. | Directly implements the engineer's explicit Pass 1 `ask_question` decision (**STD-3** / **SPEC-4**) reconciling ADR-0006 §4 with Issue #54 AC (`authStatus` omitted; status read via `snapshot.json` and socket `status`). | Preserve approved ADR clarification. | **DISPUTED**: Approved engineer decision from Pass 1 (`STD-3` / `SPEC-4`). |
| **SPEC2-4** (Spec — Wrong Implementation) | `companion/src/t3EngineAdapter.ts:810, 1431-1444`: `authCancel` falls back to global `currentAuthFlowId` when `authFlowIdsByInstance` has no entry for `resolvedInstanceId`, allowing cancellation of instance B to cancel and clear instance A's active OAuth flow. | Inspected `authStart` and `authCancel` in `companion/src/t3EngineAdapter.ts` (`git grep -n "currentAuthFlowId"` confirmed no external callers). | Remove global `currentAuthFlowId` and scope `authCancel` strictly to `authFlowIdsByInstance.get(resolvedInstanceId)`. | **FIXED**: Removed `currentAuthFlowId` completely from `companion/src/t3EngineAdapter.ts`. |
| **SPEC2-5** (Spec — Wrong Implementation) | `companion/src/t3EngineAdapter.ts:294, 870-875`: `mapServerProviderToCompanionStatus` checked `provider.enabled === false` but ignored `settingsInstance?.enabled === false`, and `fetchProviderStatus` fallback synthesized `status: "ready"` without forwarding `enabled: inst.enabled !== false`. | Verified `mapServerProviderToCompanionStatus` and `fetchProviderStatus` settings fallback in `companion/src/t3EngineAdapter.ts`. | Check `settingsInstance?.enabled === false` in `mapServerProviderToCompanionStatus`, forward `enabled: inst.enabled !== false` and `status: inst.enabled === false ? "unconfigured" : "ready"` in fallback, and add regression unit tests. | **FIXED**: Updated both sites in `companion/src/t3EngineAdapter.ts` and added unit tests in `companion/test/codex-threads-and-auth.test.ts`. |
| **SPEC2-6** (Spec — Wrong Implementation) | `companion/src/cli.ts:612-615`: `auth setup` read positional `args[2]` instead of non-flag args, so `tomigarchy auth setup --provider=claudeAgent managed` read `args[2] === "--provider=claudeAgent"` and silently forced `setupMode: "existing"`. | Verified `case "auth"` in `companion/src/cli.ts`. | Resolved via `parseAuthCliArgs` (**STD2-2**) collecting non-target tokens into `positionalArgs` before parsing `setupMode`, plus unit tests covering `--provider=...` before `managed` / `--managed` / `chatgpt` / `cli`. | **FIXED**: Implemented in `parseAuthCliArgs` in `companion/src/cli.ts` and covered by unit tests in `companion/test/codex-threads-and-auth.test.ts`. |

---

## 5. Pass 2 Fixes & Verification Evidence

### Changed Files (Pass 2 Remediation)
- `companion/src/t3EngineAdapter.ts`:
  - Removed global `currentAuthFlowId` fallback in `authCancel` so cancellations only affect the matching `resolvedInstanceId` (`SPEC2-4`).
  - Checked `settingsInstance?.enabled === false` in `mapServerProviderToCompanionStatus` and set `enabled: inst.enabled !== false` / `status: inst.enabled === false ? "unconfigured" : "ready"` in `fetchProviderStatus` settings fallback (`SPEC2-5`).
- `companion/src/cli.ts` & `companion/src/index.ts`:
  - Extracted and exported `decodeProviderTarget` and `parseAuthCliArgs` (eliminating socket/CLI `ProviderTarget` duplication and fixing `auth setup` flag ordering), refactored `runDaemon` and `runCli` `case "auth"`, and updated CLI `help` text (`STD2-1`, `STD2-2`, `SPEC2-6`).
- `companion/src/companion.ts`:
  - Extracted `toProviderTarget` inside `dispatch` across all 4 `ProviderAdminCommand` branches (`STD2-3`).
- `companion/test/codex-threads-and-auth.test.ts`:
  - Added regression tests for disabled settings/provider instances (`SPEC2-5`), `decodeProviderTarget` (`STD2-1`), and `parseAuthCliArgs` flag ordering across `setup`/`login`/`cancel`/`logout`/`status` (`STD2-2`, `SPEC2-6`).

### Checks Executed (Pass 2)
- `npm run typecheck`: Passed with 0 errors across `@tomigarchy/companion` and `vendor/t3code`.
- `npm test`: Passed all 5 test gates:
  1. Companion Vitest suite: 7/7 test files, 52/52 tests passed.
  2. Python state machine tests: 14/14 tests passed (`OK`).
  3. Quickshell dual-surface Wayland smoke test: `PASSED`.
  4. Packaging, systemd, and lifecycle tests: `PASSED`.
  5. Live end-to-end smoke test (headless engine, daemon, question answering, Quickshell dual-surface): `PASSED`.
- `git status vendor/t3code`: Clean (100% untouched).

---

## 6. Pass 3 Re-review Findings & Resolution Ledger (`origin/main..48b390f`)

| ID / Source | Claim / Location | Evidence / Requirement | Resolution Path | Status / Rationale |
|---|---|---|---|---|
| **STD3-1** (Standards — Smell: Duplicated Code) | `companion/src/cli.ts:197-209` (`decodeProviderTarget`): repeats `typeof`/null-check/trim coercion for `providerId` and `instanceId`. | Inspected `decodeProviderTarget` in `companion/src/cli.ts`. | Extract local `readTrimmedString(value: unknown)` helper and simplify `decodeProviderTarget`. | **FIXED**: Added `readTrimmedString` helper in `companion/src/cli.ts`. |
| **STD3-2** (Standards — Smell: Divergent Change) | `.scratch/resolve-findings/issue-54/report.md` committed alongside `companion/` and `docs/adr/0006-...`. | Same as **STD2-4** (`git ls-files .scratch/` confirms committed per-issue ledgers are repo convention). | Link to **STD2-4**. | **DUPLICATE** of **STD2-4** (**DISPUTED**: standard repo audit ledger convention). |
| **SPEC3-1** (Spec — Scope Creep) | `companion/src/cli.ts` adds `--provider=`, `--instance=`, `auth cancel`, and `decodeProviderTarget` daemon pass-through. | Same as **SPEC2-2**. | Link to **SPEC2-2**. | **DUPLICATE** of **SPEC2-2** (**DISPUTED**: minimal backwards-compatible CLI/daemon boundary pre-#59). |
| **SPEC3-2** (Spec — Scope Creep) | `companion/src/types.ts:95` adds `label?: string` on `CompanionProviderStatus`. | Verified `docs/adr/0006-claude-code-and-multi-account-management.md` §4 (`readonly label?: string;` in the `CompanionProviderStatus` specification). Issue #54 explicitly cites ADR-0006 as its Decision Reference. | Verify ADR-0006 §4 contract alignment. | **DISPUTED**: Explicitly specified in ADR-0006 §4, Issue #54's decision reference. |
| **SPEC3-3** (Spec — Scope Creep) | `docs/adr/0006-...md` (§4 clarification) and `.scratch/resolve-findings/issue-54/report.md` are outside runtime code. | Same as **SPEC2-3** and **STD2-4**. | Link to **SPEC2-3** and **STD2-4**. | **DUPLICATE** of **SPEC2-3** / **STD2-4** (**DISPUTED**). |
| **SPEC3-4** (Spec — Minor Edge Case) | `mapServerProviderToCompanionStatus` (`companion/src/t3EngineAdapter.ts:294`): `provider.auth?.status === "unauthenticated"` preceded `provider.status === "error"`, and `ServerProviderState` `"disabled"` relied on `enabled === false`. | Verified `vendor/t3code/packages/contracts/src/server.ts:53` (`ServerProviderState = ["ready", "warning", "error", "disabled"]`) and `ProviderRegistry.ts:722` (post-update refresh sets `status: "error"` while preserving prior `auth`). | Map `provider.status === "disabled"` to `"unconfigured"`, prioritize `provider.status === "error"` ahead of `provider.auth?.status === "unauthenticated"`, and add unit tests. | **FIXED**: Updated `mapServerProviderToCompanionStatus` in `companion/src/t3EngineAdapter.ts` and added regression tests in `companion/test/codex-threads-and-auth.test.ts`. |

---

## 7. Pass 3 Fixes & Verification Evidence

### Changed Files (Pass 3 Remediation)
- `companion/src/cli.ts`: Extracted `readTrimmedString` helper to deduplicate coercion in `decodeProviderTarget` (`STD3-1`).
- `companion/src/t3EngineAdapter.ts`: Mapped `provider.status === "disabled"` to `"unconfigured"` and checked `provider.status === "error"` before `provider.auth?.status === "unauthenticated"` in `mapServerProviderToCompanionStatus` (`SPEC3-4`).
- `companion/test/codex-threads-and-auth.test.ts`: Added unit tests covering `status: "disabled"` and `status: "error"` with `auth.status: "unauthenticated"` (`SPEC3-4`).

### Checks Executed (Pass 3)
- `npm run typecheck`: Passed with 0 errors across `@tomigarchy/companion` and `vendor/t3code`.
- `npm test`: Passed all 5 test gates:
  1. Companion Vitest suite: 7/7 test files, 52/52 tests passed.
  2. Python state machine tests: 14/14 tests passed (`OK`).
  3. Quickshell dual-surface Wayland smoke test: `PASSED`.
  4. Packaging, systemd, and lifecycle tests: `PASSED`.
  5. Live end-to-end smoke test (headless engine, daemon, question answering, Quickshell dual-surface): `PASSED`.
- `git status vendor/t3code`: Clean (100% untouched).

---

## 8. Next Steps

1. Commit Pass 3 remediation changes on branch `t3/14367570` and push to `origin/t3/14367570` (updating PR #75).
2. Proceed to `verify-implementation` (or re-run `code-review` if desired) as the completion gate for Issue #54.


