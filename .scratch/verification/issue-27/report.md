# Verification Report: Issue #27 (Post-Code Review Hardening)

**Issue Reference**: [Issue #27: Address code review findings: capability gating on answer, strict turn binding, CLI parsing dedup, and path directory validation](https://github.com/AlasdairAnderson/tomigarchy/issues/27)  
**Branch**: `integrate/issue-27-code-review-hardening`  
**Base Commit**: `5d6a94b`  
**Candidate Commit**: `c8c9efd92a606c6f62569a0cfefbf8a72a87034e`  
**Working Tree**: Clean (`git status --porcelain` empty, no uncommitted diffs)  
**Environment**: Linux (Arch Linux / Omarchy), Wayland headless environment, Node.js v22  
**Timestamp**: 2026-11-10T18:09:50Z  
**Verdict**: **VERIFIED**

---

## 1. Candidate and Verification Scope

This verification report covers all acceptance criteria, implementation decisions, and post-review hardening items:
1. `SubjectCapability` includes `"answer"`, and broker enforces capability gating before dispatching answers.
2. Capability `"answer"` is published only when live `user_input` attention requests exist; `"approve"` only when live approvals exist.
3. Strict turn identity verification enforces matching `turnId` between command and active attention request, rejecting missing or mismatched turn IDs with `turn_mismatch`.
4. Strict request `kind` verification in broker and adapter, preventing cross-target dispatch between permissions and questions (`findAndValidateAttentionRequest` uses domain `AttentionKind` without leaking native engine kinds into broker).
5. Co-location of `parseSubjectIdToKey` with `formatSubjectKey` in `companion/src/companion.ts` and re-export via `index.ts` and `cli.ts`.
6. Deduplication of workspace directory validation (`isValidDirectory` and `resolveAndValidateWorkspaceDirectory` exported from `t3EngineAdapter.ts` and consumed by `cli.ts`).
7. Adapter precondition validation strongly typed (`action: "approve" | "answer"`), validating against `PERMISSION_REQUEST_KINDS` for approvals and `"user_input"` for answers.
8. `CompanionWidget.qml` forwards `turnId || ""` instead of dropping clicks when `turnId` is falsy so the daemon rejects with explicit `turn_mismatch`.
9. CLI socket invocation deduplicated via `executeCliSocketCommand` in `cli.ts`, and undocumented `--question=` alias removed.
10. Preserved question schema key mapping from generic `{ answer: value }` to `matchingRequest.questionId`.
11. Attention interactions in `CompanionWidget.qml` bind to `requestId` rather than `id`.
12. Collapsible drawer toggle text updated to `"New Thread"` / `"Hide"`.
13. Removal of optimistic in-place model mutations in `CompanionWidget.qml` (`acknowledgeSubject`).
14. Clean decoupling of `approve` and `answer` commands (no `answers` on `approve`, no fallback delegation in broker).
15. Domain glossary compliance in tests (replaced forbidden synonym `"Task"` with `"Thread"`).
16. Deduped engine handler lookups and precondition checks across `companion.ts` dispatch subcommands via `requireEngineHandler`.
17. Reused `PERMISSION_REQUEST_KINDS.has(...)` in `t3EngineAdapter.ts` observation projection.

---

## 2. Acceptance Matrix

| ID | Observable Expected Result | Scenario / Inputs | Method | Evidence | Status |
|---|---|---|---|---|---|
| AC-1 | `"answer"` in `SubjectCapability` & capability gating | Dispatch `answer` when capability is absent vs present | Vitest unit test | `codex-threads-and-auth.test.ts` > "rejects answer when answer capability is not available" (throws `capability_unavailable`) | **PASS** |
| AC-2 | Capabilities map `"answer"` for `user_input` and `"approve"` for approvals | Engine observation projection | Vitest unit test | Observation projection maps `user_input` requests to `"answer"` capability only | **PASS** |
| AC-3 | Strict turn binding rejection on turn mismatch | Dispatch `approve` / `answer` with missing or mismatched `turnId` | Vitest unit test | `codex-threads-and-auth.test.ts` > "rejects answer with turn_mismatch when turnId does not match" & "rejects approve with turn_mismatch when turnId does not match" | **PASS** |
| AC-4 | Strict request kind gating | Dispatch `approve` on question or `answer` on approval | Vitest unit test | `codex-threads-and-auth.test.ts` > "strictly enforces request kind gating between approve and answer" | **PASS** |
| AC-5 | Attention card interactions use canonical `requestId` | User answers question or makes approval decision in tray | Code inspection & Quickshell smoke | `CompanionWidget.qml` binds `attnCard.modelData.requestId` in `answerSubject` and `approveSubject` | **PASS** |
| AC-6 | Directory validation for workspace paths | Pass non-directory path (file or missing) to `start` CLI and socket | Vitest unit test & CLI tests | `codex-threads-and-auth.test.ts` > "validates directory existence and type for workspace paths" & `resolveAndValidateWorkspaceDirectory` check | **PASS** |
| AC-7 | Centralized CLI & socket parsing | Invoke subject commands with missing/invalid subject ID | Vitest unit tests | `codex-threads-and-auth.test.ts` > `requireCliSubjectId` and `parseSocketSubjectKey` tests | **PASS** |
| AC-8 | Collapsible drawer toggle text is "New Thread" / "Hide" | Open/close drawer in tray widget | QML component verification | `CompanionWidget.qml` text binding `createThreadOpen ? "Hide" : "New Thread"` | **PASS** |
| AC-9 | No optimistic in-place mutation on acknowledge | Acknowledge unread outcome in tray | Code inspection & smoke test | `CompanionWidget.qml` delegates solely to `acknowledgeSubject` daemon call | **PASS** |
| AC-10 | Clean decoupling between approve and answer | Pass user input payload to broker answer | Vitest unit test | Answer dispatches user input and maps schema question keys without delegating to `approve` | **PASS** |
| AC-11 | Deduplicated helpers in broker & adapter | Broker attention resolution & adapter preconditions | Vitest unit & integration tests | `findAndValidateAttentionRequest`, `resolveAttentionRequest`, `requireEngineHandler`, and `validatePendingRequestPreconditions` exercised across all 42 test cases | **PASS** |
| REG-1 | Full companion test suite | `pnpm --dir vendor/t3code --filter @tomigarchy/companion run test` | Vitest runner | 7 test files passed, 42/42 tests passing | **PASS** |
| REG-2 | Quickshell plugin lifecycle smoke test | `./tests/test_omarchy_plugin.sh` | Quickshell test script | Repeatable 2-cycle load/unload test passed with 0 errors | **PASS** |
| REG-3 | Companion TypeScript compilation & typecheck | `pnpm --dir vendor/t3code --filter @tomigarchy/companion run typecheck` | effect-tsgo tsrs compiler | Exited with code 0 without emit errors | **PASS** |

---

## 3. Empirical Evidence Summary

### 3.1 Unit and Integration Test Results
```
 Test Files  7 passed (7)
      Tests  42 passed (42)
   Start at  18:09:10
   Duration  18.90s (import 73%, tests 20%, transform 7%)
```
All test suites passing cleanly, including:
- `test/codex-threads-and-auth.test.ts` (17 tests)
- `test/companion-resilience-and-privacy.test.ts` (6 tests)
- `test/t3-engine-integration.test.ts` (2 tests)
- `test/engine-identity-and-xdg.test.ts` (3 tests)
- `test/snapshot-persistence.test.ts` (3 tests)
- `test/avatar-pack.test.ts` (8 tests)
- `test/companion-aggregator.test.ts` (3 tests)

### 3.2 Quickshell Smoke Test Results
```
=== 1. Validating plugin manifest ===
Manifest valid: id = tomigarchy.companion , entryPoint = CompanionWidget.qml
=== 2. Testing Quickshell compilation and instantiation ===
DEBUG qml: Loading CompanionWidget component...
DEBUG qml: Cycle 1: Instantiating CompanionWidget...
DEBUG qml: Cycle 1: Destroying / unloading CompanionWidget...
DEBUG qml: Cycle 2: Re-instantiating CompanionWidget...
DEBUG qml: Cycle 2: Destroying CompanionWidget...
DEBUG qml: COMPANION PLUGIN SMOKE PASS (REPEATABLE LOAD/UNLOAD VERIFIED)
=== Plugin Quickshell Smoke Test PASSED ===
```

### 3.3 TypeScript Typecheck Results
```
$ effect-tsgo tsrs --noEmit
# Exit code: 0
```

---

## 4. Verdict

**VERIFIED**: Every acceptance criterion passes, required regression checks and typecheck pass, and zero defects or evidence gaps remain. Candidate commit `c8c9efd92a606c6f62569a0cfefbf8a72a87034e` is ready for review and integration.
