# Issue #56: resolution of review on 076a639

## Scope and identity

- Source: the Standards / Spec review in this conversation of `git diff origin/main...HEAD` at `076a639acba7f3eb8532b3a82a497ed767cdd289`.
- Requirements: [delivery #56](https://github.com/AlasdairAnderson/tomigarchy/issues/56), native [parent specification #52](https://github.com/AlasdairAnderson/tomigarchy/issues/52), including Testing Decisions. Neither issue has comments/amendments. Parent #52 has no parent. Only #56's delivery scope is included here.
- Repository instructions: AGENTS.md, docs/agents/{issue-tracker,domain,triage-labels}.md, CONTEXT.md, README.md, applicable ADR-0004 through ADR-0007. ADR-0007 governs current presentation vocabulary; the vendor seam remains unmodified.
- Original review base: `96de2b2d8069d3e5a6b394a3e6a799f577b9d51a` (`origin/main`). Branch: `t3/implement-issue-56`.
- Original and final HEAD: `076a639acba7f3eb8532b3a82a497ed767cdd289`. Final candidate is this HEAD **plus uncommitted changes** in the six files below. No commit, push, ticket update, or external publication was performed.
- Pre-existing untracked `.scratch/resolve-findings/issue-56/` and `.scratch/verification/issue-56/` artifacts are preserved. The earlier resolution report is not replaced by this pass.
- Remediation diff: `git diff HEAD -- companion/src/t3EngineAdapter.ts companion/test/thread-history.test.ts plugin/CompanionTrayContent.qml plugin/CompanionWidget.qml tests/fixtures/dual_surface_smoke.qml tests/test_omarchy_plugin.sh`, captured in [remediation.patch](remediation.patch). SHA-256: `01336990e777929c3911a97130854c46768d25386c6b5780edd8da6c7497c227`.

## Complete findings ledger

IDs below retain each original axis and its order within the source report; that report did not assign IDs beyond the Spec P2 severity.

| ID / source | Claim / original location | Evidence / requirement | Resolution path | Status / rationale |
| --- | --- | --- | --- | --- |
| CR2-Spec-1 / P2 | Completion updates lost during latest history fetch; CompanionWidget.qml:448 queues only during `loadingOlder`. | #56 requires rendered conversation messages. A revision received while `loading` returned immediately without setting a pending refresh; a delayed CLI regression reproduces the missing final reply. | Queue latest refreshes during either loading state, using the existing completion drain. | **FIXED**. The delayed reply regression now observes the final reply in rendered chat text without navigation or an additional revision. |
| CR2-Standards-1 / documented violation | `handleCardKey` assertions supply simulated focus/typing (fixture:782); direct filter/merge helper tests (fixture:497); mapper-only test (thread-history.test.ts:295). | #52 Testing Decisions: tests assert observable behavior “rather than private internal helper functions or implementation details.” | Replace simulated keyboard calls with QtTest events in a real Window; remove redundant filter/merge/mapper-only assertions and retain boundary coverage. | **FIXED**. Actual events verify unfocused-card isolation, bracket typing in the focused composer, and Alt+Left/Right cycling. Rendered menu text asserts filtering/order. Existing CLI pagination integration and live-engine/socket history tests cover history/redaction through boundaries. Direct mapper-only test removed, not counted as new boundary coverage. |
| CR2-Standards-2 / judgement call | Possible Duplicated Code / Data Clumps; t3EngineAdapter.ts:580 repeats `id`, `turnId`, `createdAt`, `status`. | Repeated entry metadata in the changed mapper branches; no overriding repository convention. | Small local extraction, preserving branch-specific status overrides. | **FIXED**. A shared metadata object is spread into entries. Relevant history tests and typecheck pass. |
| CR2-Standards-3 / judgement call | Possible Speculative Generality; CompanionTrayContent.qml:382 accepts optional `hasFocus` / `isTyping` overrides only for tests. | Production passes only key/modifiers; tests substituted state and bypassed Qt focus propagation. | Remove overrides alongside CR2-Standards-1. | **FIXED**. Keyboard handling reads actual focus/input state; real event-based plugin smoke passes. |

## Decisions and scope

These are small corrections within the existing requirements. No requirement change, architectural decision, accepted deferral, or engineer choice is needed. All four source findings have a resolution; there are no duplicates or disputed findings in this pass. Shared metadata extraction is local and does not add a new abstraction/interface.

The mapper-only test and standalone filter/merge assertions were removed because the governing spec explicitly chooses external seams. Existing daemon/socket/live-engine tests remain. The Quickshell smoke now uses QtTest (installed on this machine) for real keyboard delivery instead of production-only test overrides; QtTest is a test dependency, not a production plugin import.

## Reproduction and checks

- Preserved original refresh guard: [before-refresh.txt](before-refresh.txt).
- Before fixing the guard, `npm run test:plugin` with the delayed CLI response and actual keyboard events failed **only** at `completion refresh lost while latest history fetch was in flight`: [keyboard-before.log](keyboard-before.log). An earlier intermediate log also contains expected failures from the not-yet-migrated simulated keyboard assertions: [race-before.log](race-before.log).
- `npm run test:plugin` passed after the fix: [plugin-after.log](plugin-after.log). The regression was then strengthened to assert final **rendered text**, and rendered menu priority was added; the final plugin run also passed as part of the remaining-check command below.
- `npm run typecheck`: **PASS**, exit 0: [typecheck.log](typecheck.log). Upstream compiler suggestions remain nonfatal; there were no type errors.
- `npm test`: **FAIL**, twice: [tests.log](tests.log), [tests-retry.log](tests-retry.log). Companion results: 7/8 files pass, 65/66 tests pass, including all four remaining thread-history tests. The sole failure is the existing external-local-engine disconnect/stale-subject test in t3-engine-integration.test.ts. It times out after disconnect because the latest snapshot has no retained subject. The command stops before its later suite stages.
- Baseline confirmation: temporarily restored only the TypeScript adapter to exact HEAD bytes, ran `pnpm --dir vendor/t3code --filter @tomigarchy/companion run test test/t3-engine-integration.test.ts`, and restored the remediation bytes in a `finally` block. The unchanged HEAD adapter reproduces the **same** disconnect timeout (2/3 tests pass): [baseline-integration.log](baseline-integration.log). The remaining production changes are QML and cannot affect this TypeScript-only test. This supports classifying the full-suite failure as pre-existing; it does not resolve it.
- To run stages skipped by the failing aggregate command: `npm run test:python && npm run test:plugin && npm run test:packaging && npm run test:smoke`: **PASS**, exit 0. Python: 14/14; final Quickshell smoke (including rendered completion regression): pass; packaging/systemd/install/lifecycle: pass; live Engine/daemon/socket/history, Quickshell dual surface, shutdown: pass. The baseline adapter had already been restored before live smoke started.
- `git diff --check`: **PASS**. `git status --short vendor/t3code`: empty.

## Outstanding items and handoff

All four review findings are **FIXED**, pending independent review and acceptance verification. No engineering decisions are outstanding. A green full-suite acceptance gate is **BLOCKED** by the independently reproduced external-local disconnect timeout; investigate that failure before claiming complete verification.

Next: review the six-file remediation diff against HEAD using this ledger, then run fresh implementation verification against HEAD plus that diff. Earlier verification of clean `076a639` does not cover this dirty candidate: keyboard/focus handling, pagination concurrency/completion refresh, rendering, and history metadata evidence must be refreshed. No automatic follow-up review was launched by this resolution-only request.
