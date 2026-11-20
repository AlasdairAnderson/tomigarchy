# Issue #56 — verification findings resolution

## Sources and candidate

- Source verification: [INCOMPLETE report](../../../verification/issue-56/final-dirty-93054edb/report.md), finding **F01 / AC13** (required integration test fails) and **G01** (completion prerequisites unavailable).
- Requirements: [#56](https://github.com/AlasdairAnderson/tomigarchy/issues/56), parent [#52](https://github.com/AlasdairAnderson/tomigarchy/issues/52), repository instructions/CONTEXT, ADRs 0004–0007 and README's required tests. The vendor seam remains unpatched.
- Branch `t3/implement-issue-56`; HEAD remains `076a639acba7f3eb8532b3a82a497ed767cdd289`; review base `96de2b2d8069d3e5a6b394a3e6a799f577b9d51a` (`origin/main`).
- Original candidate: HEAD plus six dirty files, [before.patch](before.patch), SHA-256 `93054edba5687079162277325cbedab72b5ea1e3e53fc24b84b27ae8b49f3e81`.
- Final implementation candidate: HEAD plus [remediation.patch](remediation.patch), SHA-256 `8e223c0f7a244b48f2fa6e2cc92cdcd5108c9b1b141d131c44ac0f613ca65664`. Reproduce with `git diff HEAD`; combined feature diff `git diff origin/main`. Only an eight-line branch in `companion/src/t3EngineAdapter.ts` is added beyond the previously reviewed dirty candidate. All existing edits and scratch evidence are preserved. No commits, pushes, ticket mutations or publication.

## Ledger

| ID / source | Claim / location | Evidence / requirement | Resolution path | Status / rationale |
| --- | --- | --- | --- | --- |
| F01 / verification AC13 | External-local integration test times out after disconnect because the watched subject disappears. | Required daemon suite must pass. Fresh full-suite reproduction fails 65/66; trace records a second snapshot with no threads before disconnect. | Respect upstream's tagged project-metadata snapshot semantics instead of treating every snapshot as authoritative thread replacement. | **FIXED**. Tagged snapshots now merge projects and return without clearing thread maps, changing epochs or deleting companion records. Full `npm test` passes, including all 66 companion tests, Python, plugin, packaging and live smoke. Pending independent review/verification. |
| G01/profile / completion prerequisites | No owner-maintained profile/governance/CI adapter was found; no valid plan-bound completion approval can be produced. | Installed verification skill/completion protocol, distinct from product acceptance. Previous gate returned INCOMPLETE after its requirements callback explicitly reported missing inputs. | Prepare concrete draft inputs and an owner decision, without impersonating approval or waiving requirements. | **FIXED** for the missing policy-source/owner decision. The user explicitly adopted the seven-check profile and supporting governance/environment unchanged. See [adoption.json](adoption.json) and [active profile](profile.json). Actual immutable execution preparation remains outstanding; adoption does not authorize committing or publication. |
| G01/candidate / completion prerequisites | Candidate remains dirty; final protocol requires a clean committed candidate and review bound to its plan. | Completion protocol's exact-candidate requirement; no commit authorization in this request. | Preserve work; require separate authorization for a local commit and then review that candidate/plan. | **BLOCKED** for final completion. Local fixes and tests are complete. No commit or external action is inferred from this resolution request. |

## Diagnosis and causal evidence

The failure has a tight full-suite reproduction. Running just the external-local test passed, and its three-test integration file also passed: [before.log](before.log), [grouped-before.log](grouped-before.log). Those passes do not invalidate the earlier full-suite failure; they establish that the grouped run's asynchronous event timing is load-bearing.

Ranked hypotheses were presented before instrumentation: leaked server state between tests, unfinished cleanup, or an asynchronous shutdown/stream update deleting records. The adapter was instrumented temporarily with `[DEBUG-56]` markers for full snapshot counts, explicit thread removals and disconnects. [traced-full.log](traced-full.log) reproduces the failure: an initial empty snapshot, a later empty snapshot, then disconnect with zero threads; no explicit `thread.removed` caused the loss. The original adapter bytes were preserved in [adapter-before.ts](adapter-before.ts). All temporary instrumentation was removed before the final test run.

Upstream inspection explains the empty payload without blaming shutdown itself:

- `vendor/t3code/apps/server/src/orchestration-v2/ShellStream.ts`, `shellStreamItemFromEnrichmentRefresh`, emits `kind: "snapshot"` with `threads: []`, tagged by `resolvedRepositoryIdentityRoots`.
- `shellStreamItemsFromInitialSnapshot` may similarly emit an authoritative snapshot followed by a tagged project-metadata snapshot.
- `vendor/t3code/apps/server/src/ws.ts`, `subscribeOrchestrationV2Shell`, merges these enrichment refreshes into the stream.

The adapter previously cleared `threadsById`, advanced its epoch and called `ingestSourceSnapshot` for both forms. `companion.ingestSourceSnapshot` correctly removes records absent from an authoritative snapshot, so the adapter's misclassification deleted subjects before the disconnect handler could mark them stale. Full-suite timing exposed the pending enrichment delivery; single-file success was not evidence that the product path was correct.

The fix uses the existing upstream discriminant `resolvedRepositoryIdentityRoots !== undefined`. It updates only the included project metadata for that form. Untagged full snapshots still replace all project/thread state, including legitimate empty full snapshots; explicit thread removals are unchanged. No timeout increase, test exclusion, empty-snapshot heuristic or vendor patch is used.

The original live integration test already exercises the correct public boundary and fails on this bug in the full suite; it remains the regression. No helper-only test or implementation seam was added.

## Checks

- Failing reproduction: `npm test` with temporary tracing, exit 1, **65/66** companion tests: [traced-full.log](traced-full.log).
- Final original reproduction and required repository check: `npm test`, exit **0**, **8/8 files and 66/66 companion tests**, **14/14 Python tests**, plugin smoke, packaging/systemd/install/lifecycle and live engine/socket/QML/shutdown smoke all pass: [after-full.log](after-full.log).
- `npm run typecheck`, exit **0**: [typecheck.log](typecheck.log). Existing upstream suggestions are nonfatal.
- `git diff --check`: pass. `git status --short vendor/t3code`: empty. No `[DEBUG-56]` remains in `companion/src` or `companion/test`.
- Draft profile validation: installed verification v1.2.3 `resolvePlan` accepted [profile.draft.json](profile.draft.json), [governance.draft.json](governance.draft.json) and [environment.draft.json](environment.draft.json), resolving seven checks. This was validation of an **unapproved draft**, not execution or a final acceptance claim. Its diagnostic plan hash is `800c54d565f32c646f7ce9f1130fc40bf3932b777a2f317c51674422ceb53282`; subsequent scratch-file movement means it is not a reusable current-candidate plan. Resolve again after owner choice and candidate pinning.

## Decisions, limits and next steps

No product requirement or architecture change was needed for F01. G01 is correctly separated from that defect: making tests green does not by itself supply an authoritative completion plan. The subsequent explicit user decision adopts the profile/governance/environment unchanged; [adoption.json](adoption.json) records that approval. No old failure record is erased or invalidated.

The owner-plan choice is resolved by explicit adoption. Independent product fixes and required checks are complete; final completion remains blocked by clean-candidate preparation, execution isolation preparation and plan-bound review. Clean collector execution must also resolve actual dependency/input isolation for this repository; the draft does not assert a validated CI adapter or immutable execution recipe.

Next: independent code review of the eight-line adapter change, followed by renewed verification on the agreed final candidate. Prior zero-finding reviews and the prior INCOMPLETE verification report refer to the previous patch digest and must not be relabelled as approval of this fix. The relevant evidence to refresh includes authoritative-vs-metadata snapshot handling, disconnect retention, history access and the required suite. This resolution request alone did not authorize automatically invoking review, committing or publishing.
