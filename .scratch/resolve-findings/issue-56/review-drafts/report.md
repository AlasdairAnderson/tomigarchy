# Issue #56 — follow-up draft and test findings

## Candidate and requirements

- Source: the latest two-axis review in this conversation: Standards P3 direct decoder assertion and Spec P2 stale draft in the retained docked composer.
- Governing sources: [issue #56](https://github.com/AlasdairAnderson/tomigarchy/issues/56), parent [specification #52](https://github.com/AlasdairAnderson/tomigarchy/issues/52), AGENTS.md and docs/agents/, CONTEXT.md, applicable ADRs 0004–0007. No requirement changes or new engineering decisions.
- Review base: `origin/main`, `96de2b2d8069d3e5a6b394a3e6a799f577b9d51a`.
- Branch: `t3/implement-issue-56`; original and final HEAD: `076a639acba7f3eb8532b3a82a497ed767cdd289`. This pass remains **uncommitted**.
- Original candidate: HEAD plus the six-file dirty diff preserved as [before.patch](before.patch), SHA-256 `01336990e777929c3911a97130854c46768d25386c6b5780edd8da6c7497c227`. This is the previous resolution candidate; its [report](../review-076a639/report.md) and all prior scratch artifacts are preserved.
- Final candidate: HEAD plus [remediation.patch](remediation.patch), SHA-256 `93054edba5687079162277325cbedab72b5ea1e3e53fc24b84b27ae8b49f3e81`. Reproduce with `git diff HEAD`; combined feature diff is `git diff origin/main` (origin/main is also the merge base).
- This pass changes only `plugin/CompanionTrayContent.qml`, `companion/test/thread-history.test.ts`, and `tests/fixtures/dual_surface_smoke.qml` beyond the original dirty candidate. Prior changes to the adapter, widget history queue and mock CLI are retained. No commits, pushes, tracker updates, or other publication.

## Findings ledger

| ID / source | Claim / original location | Evidence / requirement | Resolution path | Status / rationale |
| --- | --- | --- | --- | --- |
| CR3-Spec-1 / P2 | Composer sync only at creation/selected-chat changes; CompanionTrayContent.qml:1708. Docked X survives detached edit Y, overwriting Y on next edit; detached submission leaves stale text. | #56: preserve drafts across Docked/Detached transitions, clear on submission/restart. Actual KeyboardPanel keeps its content Loader active through `contentRequested`. Regression reproduces stale displayed text and subsequent edit/submission failures. | Observe the current saved draft reactively in each composer; synchronize when it changes, suppress feedback writes, avoid assigning identical text. | **FIXED**. `savedDraft` binds through `getDraft` to root state and selected ID. `onSavedDraftChanged` updates retained presenters; equality and `syncingDraft` guards avoid cursor resets and recursive writes. Real Qt event regression verifies X → detached Y → docked edit, submission clears both views, and another chat's displayed draft survives. |
| CR3-Standards-1 / P3 | Direct `decodeGetHistoryRequest` assertion, thread-history.test.ts:344. | #52 Testing Decisions requires observable external behavior instead of helper assertions. | Remove helper import/assertion; assert normalization through actual Unix-socket request/response. | **FIXED**. The older-page socket request sends a padded cursor. The registered source returns the older reply only for the exact normalized cursor; the public response assertion proves trimming occurred. |

## Changes and reproduction

Before the production fix, `npm run test:plugin` with the retained-composer regression failed: [before.log](before.log). It reports stale docked text, loss of the detached edit, and stale text after submission. The first version also used an overly strict unrelated-chat text assertion after the earlier bracket-typing test; that assertion was corrected to compare the displayed text with the captured draft. The actual stale-text failures independently demonstrate CR3-Spec-1.

The regression uses two instances of the production tray component in a real Qt Window: one remains loaded while hidden, and the other is created/destroyed around production `detach()` / `dock()` calls. This deliberately mirrors the inspected panel/Loader lifetimes. Keyboard and mouse events edit/submit text; assertions inspect the actual composer text. This is not a claim that the two test presenters occupy distinct native windows. Existing live smoke continues to instantiate the actual docked/detached surfaces.

The earlier wrap-around assertions were moved just before the history completion regression so its first running-chat fetch starts there, rather than completing during the longer draft test. The existing queued-refresh regression still asserts the final rendered reply.

## Validation

- `npm run test:plugin`: **PASS** after fixing draft synchronization, [after.log](after.log). After strengthening the other-chat check to inspect rendered composer text, the final fixture also passed: [plugin-final.log](plugin-final.log).
- `pnpm --dir vendor/t3code --filter @tomigarchy/companion run test test/thread-history.test.ts`: **PASS**, 4/4, including cursor normalization through the socket and live engine pagination/redaction: [history.log](history.log).
- `npm run typecheck`: **PASS**, exit 0, no type errors: [typecheck.log](typecheck.log). Existing upstream compiler suggestions are nonfatal.
- `npm run test:smoke`: **PASS**, engine/daemon/socket history, real surface lifecycle and shutdown: [smoke.log](smoke.log). The final fixture's additional other-chat display assertions were checked separately by the final plugin run above.
- `git diff --check`: **PASS**. Vendor status remains clean.

The full `npm test` aggregate was not rerun: the prior pass twice reproduced the existing external-local disconnect timeout and confirmed it with the unchanged HEAD adapter; see the [previous validation record](../review-076a639/report.md). This limitation is retained, not described as a pass. The current targeted changes do not alter that engine/disconnect path. Python and packaging checks from the prior pass remain applicable because their implementation was not changed here.

## Handoff

Both source findings are **FIXED**, pending independent review and refreshed acceptance verification. No decisions, disputes, or deferrals are outstanding. Full-suite acceptance still has the previously recorded disconnect-test blocker; its concrete next action is to diagnose the external-local engine's empty subject snapshot after shutdown.

Next: review the incremental change between the two preserved candidate patches, then verify the final dirty candidate. Refresh evidence for displayed draft restoration, submission clearing, navigation, focus/keyboard behavior and socket cursor normalization. Earlier verification of clean HEAD does not cover these fixes. This resolution-only request did not launch another review or claim acceptance completion.
