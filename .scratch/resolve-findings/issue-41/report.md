# Resolve Findings Ledger: Issue #41

**Issue Reference**: [Issue #41: End-to-end integration verification, documentation, and typecheck gate](https://github.com/AlasdairAnderson/tomigarchy/issues/41)  
**Parent Issue**: [Issue #37: Spec: Native Omarchy Desktop Companion for Headless T3 Code Engine (ADR-0005)](https://github.com/AlasdairAnderson/tomigarchy/issues/37)  
**Pull Request**: [#45](https://github.com/AlasdairAnderson/tomigarchy/pull/45)  
**Candidate Commit**: `aed4cba`  
**Date**: 2026-11-15T19:59:00Z  

---

## 1. Findings Accounting & Resolution Ledger

| ID / Source | Claim / Location | Evidence / Requirement | Resolution Path | Status / Rationale |
|---|---|---|---|---|
| **STD-1** (Standards) | Duplicated code in `tests/smoke_question_verification.ts:7-23` | Re-implements socket connect/buffer/timeout instead of reusing `sendSocketCommand` | Export `sendSocketCommand` from `companion/src/index.ts` and reuse in `smoke_question_verification.ts` | **FIXED**: Reused centralized `sendSocketCommand`, removed duplicated networking code. |
| **STD-2** (Standards) | Duplicated code between `tests/test_live_smoke.sh` and `tests/test_omarchy_plugin.sh` | Embedded inline Quickshell test harness duplicated verbatim | Extract shared QML test to `tests/fixtures/dual_surface_smoke.qml` | **FIXED**: Created fixture and updated both scripts to copy and run `tests/fixtures/dual_surface_smoke.qml`. |
| **STD-3** (Standards) | Primitive obsession in `tests/smoke_question_verification.ts` | Untyped `Record<string, unknown>` and `(statusResp.engine as any).mode` cast | Type response with `SocketResponse` and domain types from `companion/src/types.ts` | **FIXED**: Strictly typed status query and snapshot responses using domain models. |
| **STD-4** (Standards) | Dead import in `tests/smoke_question_verification.ts:4` | `normalizeAnswerMap` imported but not called | Clean up unused import | **FIXED**: Unused import removed. |
| **SPEC-1** (Spec) | Parent Issue #37 verification report missing | Criterion: *"Verification report document or summary confirms all criteria in parent Issue #37 are met"* | Create `docs/verification/issue-37-parent-verification.md` | **FIXED**: Created detailed parent verification report covering #38, #39, #40, and #41. |
| **SPEC-2** (Spec) | Live question answering flow partial | Criterion: *"demonstrating headless engine startup, companion daemon snapshot generation, question answering..."* | Enhance `smoke_question_verification.ts` to start live managed thread on headless engine, steer via prompt, and verify snapshot projection | **FIXED**: `smoke_question_verification.ts` now creates live thread via socket, sends prompt, verifies snapshot, and asserts turn-bound question rejection. |
| **SPEC-3** (Spec) | Companion typecheck gate misconfigured | Criterion: *"Ensure npm run typecheck passes with zero diagnostics across all companion source and test files"* | Update root `package.json` `typecheck` script to explicitly invoke companion `typecheck` (`effect-tsgo tsrs --noEmit`) | **FIXED**: Root `typecheck` updated to `pnpm --dir vendor/t3code --filter @tomigarchy/companion run typecheck && pnpm --dir vendor/t3code run typecheck`. |
| **SPEC-4** (Spec) | Vendor seam modification claim | Reviewer claimed candidate touched `vendor/t3code` | Verify `git diff origin/main...HEAD vendor/t3code` and `git status vendor/t3code` | **DISPUTED**: Candidate commit `aed4cba` left `vendor/t3code` 100% clean and untouched. The pnpm workspace linkage was established in PR #19 (`592f0e4`). |

---

## 2. Verification of Changes

1. `npm run typecheck` passed with 0 diagnostics.
2. `npm test` passed 100% green across all 5 stages (Vitest companion unit tests, Python state machine tests, Quickshell harness tests, packaging/systemd tests, and live smoke test).
3. `vendor/t3code` remains 100% clean and untouched.
