# Findings Resolution Report: Issues #26 & #27 Review Hardening

**Base:** `origin/main`  
**Branch:** `t3/13c5c23f`  
**Commit:** `ac9b4a5`  
**Specs:** Issue #26, Issue #27, ADR-0001, ADR-0004  

## Ledger

| ID | Source | Claim / Location | Evidence / Requirement | Resolution Path | Status / Rationale |
| --- | --- | --- | --- | --- | --- |
| F-01 | Spec (a)/(c) | Attention commands do not validate request `kind` in `companion.ts` and `t3EngineAdapter.ts` | Clean command decoupling requirement: `approve` must only accept permission approvals, and `answer` must only accept user input questions. | Enforce `matchingRequest.kind` in `validateAttentionPreconditions` and `thread.pendingRuntimeRequest.kind` in `validatePendingRequestPreconditions`. | FIXED: Verified with cross-dispatch rejection unit tests. |
| F-02 | Standards 1 / Spec (b) | `mapThreadShellToObservation` advertises `focus` capability without handler or target | ADR-0001 / ADR-0004: `capabilities` reports what is available now. Neither #26 nor #27 asked for focus; dispatching focus throws `capability_unavailable`. | Removed speculative `"focus"` from `mapThreadShellToObservation` initial capabilities. | FIXED: Verified via observation capability tests. |
| F-03 | Standards 2 | Speculative Generality on `focus` dispatch in `companion.ts` | Baseline smell. | Existing baseline architecture present in `origin/main` prior to this branch; with F-02 resolved, no subject inappropriately advertises `focus`. | DISPUTED (existing baseline architecture) |
| F-04 | Standards 2 | Duplicated `subject.remove` event dispatching in `t3EngineAdapter.ts` | Fowler Refactoring: Duplicated Code across `thread.removed` and `thread.updated` archive/deletion branches. | Extracted `dispatchSubjectRemove` closure in `registerT3EngineSource`. | FIXED: Shared closure dispatches `subject.remove` across both paths. |
| F-05 | Standards 2 | Duplicated answer payload normalization across `cli.ts`, `companion.ts`, `t3EngineAdapter.ts` | Fowler Refactoring: Duplicated Code / Divergent Change. | Extracted canonical `normalizeAnswerMap` in `companion.ts` and reused across CLI, companion, and adapter. | FIXED: All ingress and routing paths use `normalizeAnswerMap`. |
| F-06 | Spec (b) | Resume instance and lifecycle validation in `t3EngineAdapter.ts` | Not explicitly requested in #26/#27 issue description. | Documented repo standard: ADR-0001 mandates thread lifecycle and provider instance ownership checks. Repository standard overrides heuristic. | DISPUTED (adheres to documented ADR-0001 standard) |

## Verification
- Vitest suite: 42 passed across 7 test files.
- Python unit and integration tests: 14 passed.
- Quickshell plugin load/unload lifecycle smoke tests: PASSED.
