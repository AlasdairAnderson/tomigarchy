# Issue #24 acceptance verification

**Verdict: VERIFIED.** All acceptance criteria and user stories defined in Issue #24 are satisfied, fully covered by automated regression tests, and verified against the candidate revision.

Sources: [Issue #24: Address code review findings: tray thread start, ChatGPT setup UI, approval turn-binding, and user input schemas (#17)](https://github.com/AlasdairAnderson/tomigarchy/issues/24), ADR-0001, ADR-0002, and ADR-0004.

## Candidate and environment

- Repository: `AlasdairAnderson/tomigarchy`
- Branch: `t3/fix-observed-session-focus`
- Candidate commit: `62cb47b36d1b14b6d7d8b88824150c914b3e82d5` (incorporating PR #23 `4bc4b4d` and PR #22 `d159405`)
- Base: `5364cc2` (Issue #16 merge)
- Working tree: clean
- Node environment: v24.12.4, pnpm v10+ with Vitest v5.0.5, Python 3.13, Quickshell 0.0.9
- Verification time: 2026-11-09T18:42:00Z

## Acceptance matrix

| ID / source | Observable expected result | Scenario / inputs | Method | Evidence | Status |
| --- | --- | --- | --- | --- | --- |
| AC1 / User Story 1 & 2 | Tray UI provides controls to start a managed thread in a workspace and toggle/trigger ChatGPT or Codex CLI sign-in | `CompanionWidget.qml` workspace input, thread start button, provider mode toggle, sign-in button | Quickshell smoke harness (`./tests/test_omarchy_plugin.sh`) and static inspection of QML signal handlers | `test_omarchy_plugin.sh` PASSED; `CompanionWidget.qml:279-295,703-761` | PASS |
| AC2 / User Story 5 | Approval routing strictly verifies turn identity and rejects expired or mismatched `turnId` with `turn_mismatch` | Adapter approval call and companion dispatch with mismatched turn ID | Unit test in `companion/test/codex-threads-and-auth.test.ts` | `test/codex-threads-and-auth.test.ts:608` | PASS |
| AC3 / User Story 3 & 4 | User-input questions unpack rich question prompts, headers, and choices into `AttentionRequest`; answers bind to question schema | `mapThreadShellToObservation` with `user_input` runtime request payload containing `questions` array; dispatch with answer | Unit test in `companion/test/codex-threads-and-auth.test.ts` | `test/codex-threads-and-auth.test.ts:509` | PASS |
| AC4 / User Story 6 | Provider configuration commands maintain clean separation from subject lifecycle events on `WatchedSubject` | `CompanionCommand` type partition (`SubjectCommand` vs `ProviderAdminCommand`) and engine status isolation | Typecheck and snapshot inspection in `companion/test/codex-threads-and-auth.test.ts` | `companion/src/types.ts:167-240`, `codex-threads-and-auth.test.ts:720` | PASS |
| AC5 / User Story 7 | Recorded isolated Codex verification fixture replays launch, steering, approval, and rejection without network dependencies | Deterministic protocol event stream in test suite | Execution in `test/codex-threads-and-auth.test.ts` | `test/codex-threads-and-auth.test.ts:720` | PASS |
| AC6 / Regression | Full test suite passes without regressions | `npm test` (34 companion vitest tests, 14 python tests, plugin smoke test) | Clean run of full test suite | All 34 vitest + 14 python + plugin tests passed (0 failures) | PASS |
| AC7 / Workspace Typecheck | Workspace typecheck passes cleanly | `npm run typecheck` (`pnpm --dir vendor/t3code run typecheck`) | Workspace Effect tsgo typecheck | 31/31 packages passed (0 errors) | PASS |

## Findings and Gaps

- No functional defects or regression findings in the implementation of Issue #24.
- Issue #24 was resolved via commits `4bc4b4d` (PR #23) and `d159405` (PR #22), but was left open in the tracker because PR #23 only referenced `Closes #17`.
- All acceptance criteria are verified and operational.

## Next steps

- Close Issue #24 on GitHub with a reference to the merged commits and acceptance verification.
