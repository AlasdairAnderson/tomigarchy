# Issue #56 acceptance verification

**Overall verdict: INCOMPLETE**, as computed by the installed completion gate. **The required daemon-suite criterion failed.** Feature-focused runtime checks passed, but this is not a verified completion and does not authorize publication or closure.

Sources: [delivery #56](https://github.com/AlasdairAnderson/tomigarchy/issues/56), native parent [specification #52](https://github.com/AlasdairAnderson/tomigarchy/issues/52), repository AGENTS.md and referenced agent docs, CONTEXT.md, applicable ADRs 0004–0007, README verification commands. Fresh issue bodies/comments are retained in [issue-56.json](issue-56.json) and [issue-52.json](issue-52.json); both have no comments. Parent sibling features such as speech bubbles and New chat provisioning are outside this delivery's scope.

## Candidate, review and environment

- Branch `t3/implement-issue-56`; HEAD `076a639acba7f3eb8532b3a82a497ed767cdd289`; Git tree `a92b919f067d83c790044f2f604de76dad55c475`.
- Base `origin/main` / merge base `96de2b2d8069d3e5a6b394a3e6a799f577b9d51a`.
- Candidate includes six uncommitted implementation/test files. [candidate.patch](candidate.patch) SHA-256: `93054edba5687079162277325cbedab72b5ea1e3e53fc24b84b27ae8b49f3e81`. Identity also recorded in [candidate.json](candidate.json), with [before](status-before.txt) and [after](status-after.txt) status snapshots. No implementation bytes changed during this attempt; patch digest and status were checked after execution.
- Latest independent review in this conversation: Standards **0**, Spec **0**, of this exact dirty patch. [review-record.json](review-record.json) records this assertion and the limitation that no valid final planHash-bound review object can be produced without an authoritative plan. Resolution lineage: [latest report](../../../resolve-findings/issue-56/review-drafts/report.md).
- Verification time: 2026-11-17, approximately 19:27–19:34 UTC. Linux/Omarchy, Node v26.13.0, pnpm 12.18.0, Quickshell 0.3.2 revision `2b4501a282689792b62e94f3fb30d8f512324fe6`.
- Runtime target: candidate TypeScript executed through repository test/CLI entry points, and candidate QML copied by the test scripts into isolated temporary directories. No older installed daemon/deployment is used as candidate evidence. The UI fixture mocks the CLI response; the daemon/live-engine tests use the bundled real engine with controlled provider fixtures. No real external agent account or production interaction was required.

## Acceptance matrix

PASS below means directly observed local candidate behavior, not completion-gate approval. AC IDs split the issue's compound requirements. `npm test` ran all companion test files; its sole failure is outside thread-history.test.ts, so all four history tests passed in this attempt.

| ID / source | Observable expected result and scenario | Method and evidence | Status |
| --- | --- | --- | --- |
| AC01 / #56 §1, acceptance 1 | Menu contains running/attention/unread chats, ordered attention → failed → unread → running; acknowledged idle and historical chats hidden | Candidate Quickshell fixture inspects rendered menu order and hidden labels; [plugin.log](plugin.log), [ui-probe-final.log](ui-probe-final.log) | PASS |
| AC02 / §3, acceptance 2 | Selecting an active menu entry opens that chat's single pane | Temporary boundary probe clicks the visible active-chat title, asserts selected subject, then sees history; `VERIFY: clicked active chat menu entry` in [ui-probe-final.log](ui-probe-final.log) | PASS |
| AC03 / §3, acceptance 2 | Back returns to active menu | Probe clicks rendered Back rectangle and asserts selection cleared/menu visible; [ui-probe-final.log](ui-probe-final.log) | PASS |
| AC04 / §2–3, acceptance 2 | Both user and assistant text renders as markdown | Probe asserts both visible message Text nodes use `Text.MarkdownText`; [ui-probe-final.log](ui-probe-final.log) | PASS |
| AC05 / §2–3, acceptance 2 | Tools collapse to one elided line; attention records appear inline | Candidate fixture asserts tool `maximumLineCount`/elision; probe observes inline approval heading alongside messages; [plugin.log](plugin.log), [ui-probe-final.log](ui-probe-final.log) | PASS |
| AC06 / §2, acceptance 4 | Read-only socket history returns recent bounded turns and older cursor pages | Four thread-history tests cover daemon Unix-socket responses, normalized cursor, connected real-engine 12-turn history, latest-page exclusion of oldest turn, and older-page retrieval; [npm-test.log](npm-test.log). Live smoke also reads getHistory via the socket: [smoke.log](smoke.log) | PASS |
| AC07 / §3, acceptance 2 | Load older turns fetches and prepends older data | Probe clicks rendered Load older turns; fixture then asserts merged order and end-of-history. Mock CLI invocation/cursor is checked by shell harness; [ui-probe-final.log](ui-probe-final.log) | PASS |
| AC08 / §3, acceptance 3 | Card-scoped previous/next shortcuts work with wrap-around; unfocused card ignores input and plain typing stays in composer | Candidate Qt key/mouse tests exercise focus isolation and cycling; temporary probe also executes real Alt+Left/Right for wrap-around; [plugin.log](plugin.log), [ui-probe-final.log](ui-probe-final.log). Vendor/source inspection found no added global shortcut registration; this static check complements actual focus events | PASS |
| AC09 / §2, acceptance 4; parent snapshot invariant | Secrets redacted; multiline markdown preserved only in on-demand responses; snapshot/state files exclude transcript bodies | History tests assert multiline redaction, one-line tool/attention summaries, disk snapshots unchanged after queries, and live-engine state/snapshot exclusion. Plugin shell separately scans snapshot/settings for distinctive history/draft strings; [npm-test.log](npm-test.log), [plugin.log](plugin.log). Engine-owned history storage is distinct from plugin/daemon status persistence | PASS |
| AC10 / §4, acceptance 5 | Per-chat drafts survive Back/chat cycling and dock/detach; detached edits appear in retained docked composer; submission clears both views without clearing another chat | Candidate regression uses actual Qt key/mouse events, a retained production presenter and a created/destroyed presenter matching real lifetimes, plus production detach/dock calls. Assertions read displayed composer text; [plugin.log](plugin.log), [ui-probe-final.log](ui-probe-final.log). Live smoke separately instantiates actual docked/detached surfaces | PASS |
| AC11 / §4 “when plugin restarts” | Drafts are transient and do not restore from persistence after restart | Supplemental probe types a draft, unloads the widget/presenter, creates a new widget/presenter against the same XDG fixtures, waits for initialization and observes an empty composer: [ui-probe-restart.log](ui-probe-restart.log), marker `VERIFY: draft cleared after plugin widget unload/reload`. Settings/snapshot scans also exclude drafts. This verifies plugin unload/reload, not recovery from a deliberately persisted draft file | PASS |
| AC12 / regression from review | Completion revision received during an in-flight latest fetch eventually updates visible conversation | Candidate delayed mock-CLI scenario observes final rendered reply without extra navigation/revision; wrap-around scheduling keeps the first delayed query in the intended window; [plugin.log](plugin.log), [ui-probe-final.log](ui-probe-final.log) | PASS |
| AC13 / acceptance 6 | All daemon unit/integration tests pass | `npm test` exit **1**: 7/8 companion files, **65/66 tests pass**; external-local disconnect retention test times out with empty subjects; [npm-test.log](npm-test.log) | **FAIL** |
| AC14 / acceptance 6 | Quickshell plugin smoke passes | `npm run test:plugin`, exit 0; [plugin.log](plugin.log) | PASS |
| AC15 / README required checks | Typecheck, Python, packaging/lifecycle and live smoke pass; vendor stays untouched | Fresh typecheck exit 0 [typecheck.log](typecheck.log); Python 14/14 [python.log](python.log); packaging [packaging.log](packaging.log); real engine/daemon/live socket history and desktop smoke [smoke.log](smoke.log); vendor status empty and diff whitespace check clean | PASS |
| AC16 / boundary diagnostic | Invalid subject ID rejects cleanly without fetching history | `./bin/tomigarchy companion history invalid-id` exits 1 with validation/usage error; [cli-invalid.log](cli-invalid.log) | PASS |
| G01 / completion protocol | Owner-maintained plan/governance, actual CI adapter where applicable, exact committed candidate and plan-bound review are available for final acceptance | Repository/config discovery found no applicable profile/governance/CI adapter. Candidate is dirty. Installed completion gate returns INCOMPLETE, allowed:false; [completion-gate.json](completion-gate.json) | BLOCKED |

## Observed failure and attribution

**F01 / AC13 — required integration test fails.** Reproduce with `npm test` or `pnpm --dir vendor/t3code --filter @tomigarchy/companion run test test/t3-engine-integration.test.ts`.

Test: “connects to an explicitly configured external-local T3 server without reading ~/.t3 and marks retained subjects stale on disconnect”. After the external engine is shut down, expected: the existing subject remains and is marked stale. Actual: the companion disconnects but its snapshot has `subjects: []`, so the predicate times out. The fresh failed attempt and final snapshot are in [npm-test.log](npm-test.log). No retry was used to erase or override this failure.

The previous resolution pass reproduced this same failure after temporarily restoring the adapter's exact HEAD bytes: [baseline evidence](../../../resolve-findings/issue-56/review-076a639/baseline-integration.log). That comparison is inherited diagnostic evidence and supports that the failure predates the uncommitted remediations. It does **not** establish a clean origin/main baseline. This verification attempt does not attribute the failure to a particular change or repair it.

Required action: diagnose why external-engine shutdown yields an empty authoritative subject set, resolve the defect or obtain a justified requirements-owner disposition, review affected changes, then rerun the test and acceptance checks. The checked requirement cannot be waived merely because the failure is pre-existing.

## Collector and completion limitations

The installed `agent-verification` is v1.2.3 at immutable installation `d46ac5787935c51d2e143874aa182f5cd554b900`. No owner-maintained profile/governance or repository CI adapter was found in the checkout, repository Git configuration, or relevant user agent/config files. A verifier-authored replacement profile was not presented as owner approval.

The public installed `completionGate` was invoked for read-only action `report`, with a requirements-refresh boundary that explicitly reports those missing authoritative inputs. Reproducible harness: [completion-gate.mjs](completion-gate.mjs). Machine output: [completion-gate.json](completion-gate.json); human report: [completion-gate.md](completion-gate.md). It returns **INCOMPLETE**, `allowed:false`, `pauseWrites:true`, `preserveWork:true`. Because no owner plan could be resolved, the gate's own checks array is empty and it does not aggregate the local test logs. The local observed FAIL in AC13 is preserved above rather than being hidden by that infrastructure gap.

The completion protocol requires a clean committed candidate and planHash-bound approved review. This verification request alone does not authorize committing the fixes, claiming ownership, or creating owner approval. The supplemental [review-record.json](review-record.json) is explicitly provisional, with `planHash:null`; it cannot satisfy final completion authorization. Source is identifiable here even though the gate cannot bind it to a missing plan.

To unblock final completion: supply the current owner-maintained profile/governance and any required CI adapter; obtain authorization to commit the reviewed fixes; resolve a plan for that exact clean candidate, record approved review/resolution against its planHash, and invoke the installed collector/completion gate. Also resolve F01. No completion mutation was attempted.

## Commands, evidence and cleanup

Fresh commands and exits are recorded in [exit-statuses.json](exit-statuses.json). `npm test` stopped at the companion failure, so its later stages were explicitly executed as `npm run test:python`, `npm run test:plugin`, `npm run test:packaging`, and `npm run test:smoke`; each exited 0. The temporary UI probe ran three times: initial clicks/markdown; added menu selection and keyboard wrap-around; then added explicit draft unload/reload. All three passed. The latest run is [ui-probe-restart.log](ui-probe-restart.log); its preceding source is preserved in [ui-probe-before-restart.qml](ui-probe-before-restart.qml). Probe source [ui-probe.qml](ui-probe.qml) and runner [ui-probe.sh](ui-probe.sh) supplement the candidate fixture; production code was not patched.

Original collector/probe artifacts remain outside the checkout at `/tmp/tomigarchy-verify-56-jPUrvO`; this directory preserves durable copies for review. [evidence-manifest.json](evidence-manifest.json) binds their copied bytes. The copied probe runner intentionally references the original external probe source; use the original location or update only that test-artifact path when replaying elsewhere.

Test scripts used isolated temporary HOME/XDG directories, ephemeral engines/sockets and controlled provider fixtures. Their traps removed created test environments and stopped their processes. Live smoke observed socket cleanup on SIGTERM. Pre-existing services, implementation changes and scratch artifacts were preserved; only new verification evidence was added. Node/Quickshell warnings about absent Hyprland socket, duplicate fixture IPC handlers and upstream compiler suggestions were retained in logs; the corresponding asserted checks still passed.

No new implementation change needs review. Any later fix for F01, commit, or change of governing plan invalidates the relevant final-candidate evidence and requires renewed review/verification. Next step is resolution of the failing required integration test and completion prerequisites, not publication.

## Installed gate human report (verbatim)

# INCOMPLETE

Candidate: unavailable
Source: unavailable
Plan: unavailable
Generated: 2026-11-17T19:30:11.106Z

## Checks


## Failures


## Gaps

- plan: No requirements-owner-maintained verification profile/governance or repository CI adapter was found. Final candidate has uncommitted fixes; no exact committed-candidate plan/review record can be resolved.
