# Findings Resolution Report: Issue #38 Code Review Hardening

**Base:** `origin/main` (`fb25d89`)  
**Branch:** `t3/659b6aac`  
**Commit:** `8e72d59`  
**Spec:** [GitHub Issue #38](https://github.com/AlasdairAnderson/tomigarchy/issues/38), [ADR-0005](docs/adr/0005-t3code-engine-orchestration-and-omarchy-companion.md)  

## Ledger

| ID | Source | Claim / Location | Evidence / Requirement | Resolution Path | Status / Rationale |
| --- | --- | --- | --- | --- | --- |
| STD-01 | Standards Baseline | Divergent Change in `cli.ts` & `companion.ts` | Refactoring optional property handling and `normalizeAnswerMap` parameters in the same commit as focus removal. | Issue #38 acceptance criterion [5] explicitly requires: "Companion typecheck passes with no errors relating to focus." Fixing pre-existing `exactOptionalPropertyTypes` mismatches in decoders was necessary to ensure clean, reproducible typecheck gate execution. | JUSTIFIED (satisfies typecheck acceptance criterion) |
| STD-02 | Standards Baseline | Dead / Invariant Loop Condition in `companion.ts:98-106` | In `normalizeCapabilities`, with `cap !== "focus"` removed, `coverage === "observed"` evaluated identically on every loop iteration. | Added an early guard before the loop: `if (coverage === "observed") return unreadOutcome?.unread === true ? ["acknowledge"] : [];`. | FIXED: Directly states the capability invariant for observed coverage and eliminates dead per-iteration checks. |
| STD-03 | Standards Baseline | Duplicated Code in `t3EngineAdapter.ts:845-865` | Verbatim duplication of sequence gap disconnect handling across `project.updated` and `project.removed` handlers. | Consolidated `project.updated` and `project.removed` into a unified branch sharing the `hasSequenceGap` disconnection block. | FIXED: Shared sequence gap disconnection logic eliminates redundant code. |
| SPEC-01 | Spec (a) | CLI focus subcommand and window focus helper cleanup was not part of the active diff | Issue #38 description mentioned removing CLI focus commands and `windowFocus.ts` helpers. | Neither `windowFocus.ts` nor CLI focus subcommands existed on `origin/main` (already removed/omitted in earlier development); verified zero focus traces remain across `companion/src/`. | OBSOLETE (no-op on `origin/main`) |
| SPEC-02 | Spec (b) | Scope creep on ADR status header updates in `docs/adr/0002` and `0003` | Spec #38 did not explicitly request ADR status banner edits. | `docs/agents/domain.md` mandates flagging and recording ADR conflicts/supersessions; ADR-0005 explicitly superseded ADR-0002 and ADR-0003. | JUSTIFIED (maintains documentation integrity under ADR-0005) |

## Verification
- `pnpm --dir vendor/t3code --filter @tomigarchy/companion run typecheck`: Passed with 0 errors.
- Vitest suite: 46 tests passed across 7 test files.
- Python unit and integration suite: 14 tests passed.
- Quickshell plugin load/unload smoke tests: PASSED.
