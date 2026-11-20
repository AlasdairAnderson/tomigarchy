# Verification Report: Issue #54 — Core Contracts & Generalized Provider Admin / Auth

**Verdict**: **VERIFIED**  
**Issue Reference**: [Issue #54: Core Contracts & Generalized Provider Admin / Auth](https://github.com/AlasdairAnderson/tomigarchy/issues/54)  
**Parent Issue**: [Issue #51](https://github.com/AlasdairAnderson/tomigarchy/issues/51)  
**Decision Reference**: [ADR-0006](/home/kingbooty/.t3/worktrees/tomigarchy/t3-14367570-30963444775580a7/docs/adr/0006-claude-code-and-multi-account-management.md)  
**Pull Request**: [AlasdairAnderson/tomigarchy#75](https://github.com/AlasdairAnderson/tomigarchy/pull/75) (`t3/14367570`)  
**Review Base**: `origin/main` (`452e77861513434197c0d8592217a3bb874e83b5`)  
**Candidate Commit**: `aeaa2dce3e81089975351ec4b3ab455c9034fc47` (branch `t3/14367570`, clean working tree at verification start; `.scratch/verification/issue-54/report.md` created as local verification artifact)  
**Resolve-Findings Ledger**: [report.md](/home/kingbooty/.t3/worktrees/tomigarchy/t3-14367570-30963444775580a7/.scratch/resolve-findings/issue-54/report.md)  
**Environment**: Linux (Arch Linux / Omarchy), Node.js / Vite-Plus (`vp`), pnpm, Wayland  
**Timestamp**: `2026-11-17T06:26:00Z`

---

## 1. Candidate & Scope Summary

- **Candidate Identity**: Commits `bfd05ef` -> `3aa1132` -> `48b390f` -> `aeaa2dc` on branch `t3/14367570`.
- **Vendor Seam**: `vendor/t3code/` is 100% untouched (`git status --porcelain vendor/t3code` empty; `git diff --stat origin/main...HEAD -- vendor/t3code` empty).
- **Approved Scope Boundaries (Sibling Issues under #51 & ADR-0006 §4 Clarification)**:
  - **Issue #55** (blocked by #54): Multi-account profile create/remove, displayName/env-var mutations, and default instance fallback.
  - **Issue #57** (blocked by #54): `claudeAgent` thread lifecycle / `start` command enablement (`enabledProviders: ["codex"]` remains in this build).
  - **Issue #59** (blocked by #57 & #58): Quickshell UI provider cards, badges, and QML IPC updates.
  - **ADR-0006 §4 (Pass 1 Decision)**: `ProviderAdminCommand` covers `configureProvider`, `authStart`, `authCancel`, and `authLogout`; status reads stay on `snapshot.json` and the daemon `status` socket query.

---

## 2. Acceptance Matrix

| ID / Source | Observable Expected Result | Scenario / Inputs | Method | Evidence | Status |
|---|---|---|---|---|---|
| **AC-1** (Issue #54 AC #1) | `CompanionProviderStatus` in `snapshot.json` represents individual provider instances with `instanceId`, `providerId`, `setupMode`, `status` (`ready`, `unconfigured`, `unauthenticated`, `rate_limited`, `error`), `authMethod`, `accountLabel`, `message`, and optional `rateLimitResetAt`. | Project multi-instance Codex + Claude providers (`codex:personal`, `claude:work`) with `rateLimitResetAt`, `disabled`, and `error`+`unauthenticated` states; persist and read `snapshot.json` on live daemon and unit tests. | Contract check + live daemon `snapshot.json` read-back + Vitest snapshot/mapper suites. | [types.ts:83-104](/home/kingbooty/.t3/worktrees/tomigarchy/t3-14367570-30963444775580a7/companion/src/types.ts:83-104), [snapshot-persistence.test.ts:141-190](/home/kingbooty/.t3/worktrees/tomigarchy/t3-14367570-30963444775580a7/companion/test/snapshot-persistence.test.ts:141-190), [codex-threads-and-auth.test.ts:1712-1820](/home/kingbooty/.t3/worktrees/tomigarchy/t3-14367570-30963444775580a7/companion/test/codex-threads-and-auth.test.ts:1712-1820), plus live daemon probe writing `claude-work` (`providerId: "claudeAgent"`, `setupMode: "managed"`, `authMethod: "oauth"`) alongside `claudeAgent` and `codex` into `snapshot.json`. | **PASS** |
| **AC-2** (Issue #54 AC #2) | `ProviderAdminCommand` union generalizes from `providerId: "codex"` to arbitrary `providerId` strings (`claudeAgent`, `codex`, etc.) and optional `instanceId` across `authStart`, `authCancel`, and configuration commands. | Typecheck & dispatch `configureProvider`, `authStart`, `authCancel`, `authLogout` with `providerId: "claudeAgent"` and both present/omitted `instanceId`; exercise CLI `auth setup` / `auth cancel` with `--provider=claudeAgent --instance=claude-work`. | TypeScript strict check (`effect-tsgo tsrs --noEmit`) + Vitest aggregator/CLI tests + live CLI probe. | [types.ts:190-217](/home/kingbooty/.t3/worktrees/tomigarchy/t3-14367570-30963444775580a7/companion/src/types.ts:190-217), [codex-threads-and-auth.test.ts:1630-1710](/home/kingbooty/.t3/worktrees/tomigarchy/t3-14367570-30963444775580a7/companion/test/codex-threads-and-auth.test.ts:1630-1710), [codex-threads-and-auth.test.ts:1862-1948](/home/kingbooty/.t3/worktrees/tomigarchy/t3-14367570-30963444775580a7/companion/test/codex-threads-and-auth.test.ts:1862-1948), live CLI `auth setup` and `auth cancel` returning `ok: true`. | **PASS** |
| **AC-3** (Issue #54 AC #3) | `T3EngineAdapter` and `CompanionAggregator` route generalized provider admin commands to the engine without hardcoded Codex branching. | Inspect and execute `CompanionAggregator.dispatch`, `T3EngineAdapter.configureProvider` / `authStart` / `authCancel` / `authLogout`, `fetchProviderStatus`, and `mapServerProviderToCompanionStatus` for `claudeAgent` + `claude-work` against live headless T3 engine. | Live CLI/daemon probe + headless integration test (`t3-engine-integration.test.ts`) + unit tests. | [companion.ts:746-805](/home/kingbooty/.t3/worktrees/tomigarchy/t3-14367570-30963444775580a7/companion/src/companion.ts:746-805), [t3EngineAdapter.ts:257-335](/home/kingbooty/.t3/worktrees/tomigarchy/t3-14367570-30963444775580a7/companion/src/t3EngineAdapter.ts:257-335), [t3EngineAdapter.ts:1320-1465](/home/kingbooty/.t3/worktrees/tomigarchy/t3-14367570-30963444775580a7/companion/src/t3EngineAdapter.ts:1320-1465), [t3-engine-integration.test.ts:124-155](/home/kingbooty/.t3/worktrees/tomigarchy/t3-14367570-30963444775580a7/companion/test/t3-engine-integration.test.ts:124-155), live probe `configureProvider` & `authCancel` succeeding against headless server. | **PASS** |
| **AC-4** (Issue #54 AC #4) | Integration and snapshot serialization tests pass with instance-aware provider status arrays. | Run `npm run test:companion` (directly on `aeaa2dc`) and full `npm test` (5 gates on final runtime code of `aeaa2dc`). | Vitest (`vp test`) + full 5-gate repo suite. | `npm run test:companion` passed 7/7 test files, 52/52 tests on `aeaa2dc`; `npm test` passed all 5 gates (Vitest 52/52, Python 14/14, Quickshell Wayland smoke, Packaging/systemd, Live E2E smoke). | **PASS** |
| **AC-5** (Arch Invariant) | Upstream vendor seam `vendor/t3code/` remains 100% untouched. | Inspect working tree and `origin/main...HEAD` diff for `vendor/t3code`. | `git status` & `git diff --stat`. | `git status --porcelain vendor/t3code` empty; `git diff --stat origin/main...HEAD -- vendor/t3code` empty on `aeaa2dc`. | **PASS** |
| **AC-6** (Quality Gate) | Strict workspace typecheck passes with zero diagnostics on final candidate `aeaa2dc`. | Run `npm run typecheck` (`@tomigarchy/companion` + `vendor/t3code`). | `effect-tsgo tsrs --noEmit`. | Exited 0 with 0 errors on `aeaa2dc`. | **PASS** |
| **AC-7** (Live Boundary Probe) | Live CLI -> Unix socket -> Companion daemon -> headless T3 engine -> `snapshot.json` persists configured `claudeAgent` instance (`claude-work`) and routes `auth cancel`. | Isolated `/tmp/tg-verify-*` XDG sandbox running `node ./bin/tomigarchy companion daemon` + CLI `auth status`, `auth setup --provider=claudeAgent --instance=claude-work managed`, `auth cancel`, and `snapshot.json` read-back. | Live process & Unix socket IPC execution + JSON disk verification. | Initial `auth status` connected (`mode: "managed-headless"`, 10 providers); `auth setup` returned `provider_configured` (`setupMode: "managed"`); `auth cancel` returned `auth_cancelled`; `snapshot.json` on disk recorded `claude-work` (`providerId: "claudeAgent"`, `setupMode: "managed"`, `authMethod: "oauth"`). Clean SIGTERM cleanup. | **PASS** |

---

## 3. Independently Executed Checks & Observed Outputs

### 3.1 Candidate & Vendor Seam Check (Direct Execution on `aeaa2dc`)
```text
$ git rev-parse HEAD
aeaa2dce3e81089975351ec4b3ab455c9034fc47
$ git status --porcelain
(empty prior to writing this verification report)
$ git diff --stat origin/main...HEAD -- vendor/t3code
(empty)
```

### 3.2 Strict Typecheck & Companion Suite (Direct Execution on `aeaa2dc`)
```text
$ npm run typecheck && npm run test:companion
> effect-tsgo tsrs --noEmit   (exit 0, 0 errors across @tomigarchy/companion and vendor/t3code)

 Test Files  7 passed (7)
      Tests  52 passed (52)
   Start at  06:25:35
   Duration  15.35s
```

### 3.3 Full 5-Gate Suite (Executed Prior to `aeaa2dc` Commit on Identical Runtime/Test Code)
- Companion Vitest suite: **7/7 files, 52/52 tests passed**
- Python state machine tests: **14/14 tests OK**
- Quickshell dual-surface Wayland smoke test: **PASSED**
- Packaging, systemd, and lifecycle tests: **PASSED**
- Live end-to-end smoke test: **PASSED**

### 3.4 Isolated Live CLI / Daemon / `snapshot.json` Probe (Direct Execution on `aeaa2dc`)
Executed in `/tmp/tg-verify-ncaLNO` (short `/tmp` socket path avoids Linux's 107-byte `sun_path` `EINVAL` limit observed under long `$TMPDIR` paths):
- `node ./bin/tomigarchy companion auth status`: `{"ok": true, "engine": {"mode": "managed-headless", "connected": true, "providers": [ ...10 instances... ]}}`
- `node ./bin/tomigarchy companion auth setup --provider=claudeAgent --instance=claude-work managed`:
  `{"ok": true, "result": {"type": "provider_configured", "providerId": "claudeAgent", "instanceId": "claude-work", "setupMode": "managed"}}`
- `node ./bin/tomigarchy companion auth cancel --provider=claudeAgent --instance=claude-work`:
  `{"ok": true, "result": {"type": "auth_cancelled", "providerId": "claudeAgent", "instanceId": "claude-work"}}`
- `snapshot.json` read-back confirmed `claude-work` persisted alongside `claudeAgent` and `codex` with `setupMode: "managed"`, `authMethod: "oauth"`, and `status: "unconfigured"` (reflecting the expected pre-Issue-#57 `This Tomigarchy build enables only Codex.` engine gate). Daemon exited cleanly on `SIGTERM` and sandbox directory was removed.

---

## 4. Findings & Gaps

- **Confirmed Product Failures**: **None.**
- **Environment Observation (Non-product)**: Placing `XDG_RUNTIME_DIR` inside Antigravity's long `$TMPDIR` caused `connect EINVAL` due to Linux's 107-byte `AF_UNIX` `sun_path` limit; re-running under `/tmp/tg-verify-*` succeeded cleanly (matching `tests/test_live_smoke.sh`).
- **Deferred Sibling Work**: `claudeAgent` engine enablement (`enabledProviders`) and `start` routing belong to [Issue #57](https://github.com/AlasdairAnderson/tomigarchy/issues/57); multi-account profile CRUD & default instance fallback belong to [Issue #55](https://github.com/AlasdairAnderson/tomigarchy/issues/55); Quickshell UI provider cards/IPC belong to [Issue #59](https://github.com/AlasdairAnderson/tomigarchy/issues/59).

---

## 5. Verdict & Next Step

**VERIFIED** — All acceptance criteria (`AC-1` through `AC-4`) and repository invariants (`AC-5` through `AC-7`) pass with fresh, reproducible runtime and test evidence on candidate `aeaa2dc`.

**Next step**: Ready for human review / merge on PR [#75](https://github.com/AlasdairAnderson/tomigarchy/pull/75) (`t3/14367570`).
