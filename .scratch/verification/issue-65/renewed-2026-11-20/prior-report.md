# Implementation verification — Issue #65

**Verdict: FAILED — local working tree, uncommitted.** The companion does not ingest provider status changes after startup. A controlled quota transition remains `ready`; a complementary real-engine stream probe shows updated engine provider metadata while the companion retains its original value. Navigation, theme-token bindings, settings persistence/reload, and matching-candidate repository checks pass. Multi-monitor interaction is blocked by the one-display environment.

## Scope, requirements and candidate

- Issue: [#65](https://github.com/AlasdairAnderson/tomigarchy/issues/65), parent [#64](https://github.com/AlasdairAnderson/tomigarchy/issues/64). Full issue bodies/comments were fetched during this attempt: [#65](current/issue-65.json), [#64](current/issue-64.json); neither has comments. Read repository instructions, implementation handoff and relevant ADR-0005/0006 context.
- This is local behavior verification, not formal reviewed-candidate completion, release approval or tracker closure. Repository instructions do not adopt a formal collector gate. Latest Round 7 remediation has runtime check evidence but has not had a subsequent independent code review; no review was invoked by this task.
- Repository: `AlasdairAnderson/tomigarchy`; branch `t3/8969fb9f`.
- HEAD: `3b031c9abb55855fff648f802d1140d749c9d757` plus existing tracked/untracked implementation changes.
- Original review base: `452e77861513434197c0d8592217a3bb874e83b5`.
- Exact candidate: [patch](current/candidate.patch), SHA256 `9b29e5740a0369fef9baa09a8aec18153c4911a5aeeaa025c1b47513eea69a04`; [identity/time](current/candidate.json), [working-tree status](current/final-status.txt). Includes all four untracked code/test files. It is byte-identical to the Round 7 resolution candidate.
- Runtime: loaded/copied directly from this source candidate, not a previously installed desktop plugin or deployment. Linux, Node/Effect managed headless engine, active Wayland display, Quickshell 0.3.2 revision `2b4501a282689792b62e94f3fb30d8f512324fe6`, Omarchy `Commons`/`Ui` modules from `/usr/share/omarchy/shell`. Verification completed 2026-11-17 around 19:54 UTC.
- Fixtures isolate HOME/XDG state and use disabled profiles with `/bin/false`. No real provider account, credential, authentication flow or LLM turn is needed. No production source was edited.

## Acceptance matrix

Independent observations are marked **I**. Reused matching-candidate implementation evidence is marked **R**; it is not presented as an independently rerun suite.

| ID / source | Observable expected result | Scenario / method | Evidence | Status |
| --- | --- | --- | --- | --- |
| AC1 / #65 AC1 | Docked header shows Chats, Avatars, Settings; Chats is default; avatar/provider controls are outside Chats | I: instantiate current widgets, invoke tab clicks and inspect visible view/copy | [Presentation log](current/presentation.log), [fixture](current/presentation-probe.qml) | PASS |
| AC2a / #65 AC2 | Detached surface omits Avatars/Settings tabs and shows operational Chats header and Dock/+New Chat controls | I: detach, attempt settings-tab selection, drill down and return | Presentation smoke assertions in same log/fixture | PASS |
| AC2b / #65 body detached header | Monitor switcher is hidden on one display and cycles the target screen on multiple displays | I: Quickshell reports one screen; verify hidden control. Multiple-display click branch cannot run here | Log: `VERIFY SCREEN COUNT 1`; `MULTIMONITOR CLICK BLOCKED` | Single-display PASS; multi-display BLOCKED |
| AC3a / #65 AC3 | Healthy provider hides alert; unauthenticated/error/rate_limited snapshots display a banner that opens Settings | I: cycle presentation snapshots; click alert from detached state and observe docked Settings | Presentation smoke log/fixture | PASS for supplied snapshot states |
| AC3b / #65 AC3; ADR-0006 §6 | New engine provider/quota state reaches the companion so a rate-limited provider surfaces its alert during an ongoing session | I: offer ready→exhausted RPC status update without admin/restart; compare snapshot. Complement with an unmodified real engine provider stream/update and companion read-back | [Quota log](current/live-quota.log), [real-stream log](current/provider-wire.log); V65-1 below | **FAIL** |
| AC4 / #65 AC4 | Selecting a chat on either surface replaces list with conversation pane and Back to Chats returns | I: invoke card/back actions in docked and detached fixtures | Presentation smoke log | PASS |
| AC5a / #65 AC5 | No RGB literals remain in QML presentation files | I: repository scanner over current copied plugin | Presentation log: 18 QML files, zero hardcoded RGB literals | PASS |
| AC5b / #65 AC5 | Existing components update colors/spacing live from Commons tokens | I: mutate accent/urgent/background/spacing singleton tokens in the isolated Quickshell process; inspect connection/unread widgets without recreation; restore originals | `VERIFY THEME PROPAGATION PASS`; representative live checks paired with all-file static scan | PASS |
| AC6 / #65 AC6 | Headless Wayland Quickshell smoke test passes | I: standard smoke plus verification-only theme/monitor/reload assertions | Presentation script exit 0; final `SMOKE PASS (VERIFICATION EXTENDED)` | PASS |
| BODY1 / #65 Settings controls | Opt-in sound toggle and external tool overrides are available, saved with private permissions, and reload | I: UI toggle/edit, read settings.json mode 0600, instantiate new widget and wait for async reload; check soundEnabled/terminal/diff fields. Actual audio intentionally suppressed | `Settings persisted cleanly with 0600 permissions`; `VERIFY SETTINGS RELOAD PASS` | PASS |
| REG1 / recent profile-preservation remediation; ADR-0006 §§2–4 | Changing setup mode preserves profile metadata, environment/secret references, disabled state, configuration and sibling records | R: real daemon socket→engine settings→snapshot regression in matching-candidate suite | [Round 7 full suite](../../resolve-findings/issue-65/round-7/tests.log); `provider-admin-runtime.test.ts` | PASS, reused |
| REG2 / recent CLI remediation; #64 Testing Decisions | Actual CLI sends provider/instance flags through socket routing; invalid command is rejected | R: real CLI process against recording socket in matching-candidate suite | Same full suite plus [targeted CLI log](../../resolve-findings/issue-65/round-7/cli.log) | PASS, reused |
| REG3 / recent quota mapper remediation | Initial engine-shaped usage windows produce correct state/reset, including expired/no-reset/signed-out cases | R: runtime snapshot regression with controlled getConfig responses | Same suite plus [quota log](../../resolve-findings/issue-65/round-7/quota.log) | PASS for initial projection, reused; not continuous delivery |
| CHECK1 / README Validation, package scripts | Full typecheck passes | R: `npm run typecheck`, exit 0 on identical candidate | [Typecheck log](../../resolve-findings/issue-65/round-7/typecheck.log) | PASS, reused |
| CHECK2 / README Validation, package scripts | Complete repository suite passes | R: `npm test`, exit 0; 10 companion files/51 tests, 14 Python tests, plugin, packaging/lifecycle and live smoke | [Full log](../../resolve-findings/issue-65/round-7/tests.log); current candidate hash matches exactly | PASS on recorded run, reused; failure history retained below |
| CHECK3 / README Validation | Live end-to-end smoke passes | R: `npm test` invokes the same `./tests/test_live_smoke.sh` as `npm run test:smoke` | Full log ends `All Live Smoke Tests PASSED` | PASS, covered by CHECK2 |
| CHECK4 / candidate integrity | No whitespace errors, vendor patch or verification mutation of implementation | I: `git diff --check`, vendor diff, candidate patch comparison and temporary-probe cleanup | Candidate identity matches Round 7; vendor diff empty | PASS |
| SCOPE / decomposed requirements | Rich history/drafts, external launcher consumers, interactive builder | #56, #60/#67 and #69 respectively own these implementations; #65 is navigation/settings placement, per prior reviewed dispositions | Governing issue decomposition recorded in resolution ledger | N/A |

The full check evidence was reused because it was collected minutes earlier on a byte-identical candidate with the same local environment and covers the required commands. New independent probes target gaps those tests do not exercise. An engine production build is listed as a development command, not an additional Validation gate; these runtimes execute the candidate TypeScript directly. No root CI workflow or separate deployment acceptance gate was found.

## V65-1 — Provider state stays at its startup value

**Confirmed product failure, P2; AC3b FAIL.**

Expected: engine provider changes, including quota exhaustion, update `snapshot.engine.providers` so Chats can display the required provider alert without an unrelated administrative action or restart.

Observed in the controlled quota probe:

```text
before.status = ready
fixture then offers usedPercent = 100 and a future reset
5 seconds later: after.status = ready
server.getConfig reads = 1
subscribeServerConfig subscriptions = 0
```

The fixture retains the real managed engine/runtime and substitutes getConfig/status-stream data at the public RPC client boundary. It is a controlled integration test, not proof that a real Claude account exhausted its quota. Its log is [live-quota.log](current/live-quota.log).

To distinguish a synthetic-fixture limitation from a real missing integration, the complementary probe observes the **unaltered** engine RPC client and independently consumes the actual `subscribeServerConfig` stream. It seeds a disabled Codex profile with display name `Before update`, starts the companion, then changes only its isolated engine settings file to `After update`. The real stream emits the new provider record, while the companion retains the old record:

```text
REAL_ENGINE_STATUS_PROBE {"engineLabel":"After update","companionLabel":"Before update"}
```

That probe exits 1 at the companion assertion. No RPC response or stream is replaced in this second probe. See [provider-wire.log](current/provider-wire.log) and [source](current/live-provider-wire.test.ts).

Source inspection explains the observations: `companion/src/t3EngineAdapter.ts:834` reads status through getConfig, the initial shell snapshot invokes it at line 902, and admin actions explicitly refresh it. The runtime does not subscribe to upstream `subscribeServerConfig` provider-status events. The repaired mapper can classify a fetched exhausted window, but that does not cause a new engine status to be fetched or delivered. The presentation test separately establishes that a `ready` snapshot hides the alert; the stale snapshot therefore prevents the live alert transition. Reset-expiry/continuing-update delivery also needs coverage in the resolution pass.

### Reproduction

Run from the repository root:

```bash
python3 .scratch/verification/issue-65/current/run-runtime-probes.py
```

The runner temporarily places the saved probes under `companion/test`, runs them through the existing Vitest/Vite+ boundary, saves logs and removes them in `finally`. Both assertions currently fail. The real-stream probe is independent of the quota fixture. Existing services and implementation files are left untouched.

## Gaps and failure history

- **Multi-monitor interaction BLOCKED:** only one real Quickshell screen is exposed. Re-run `python3 .scratch/verification/issue-65/current/run-presentation-probe.py` in a Wayland session/compositor exposing at least two outputs. Expected additional line: `VERIFY MULTIMONITOR CLICK PASS`. This is an environment gap, not evidence of a broken switcher.
- Earlier external-engine disconnect tests failed in full suites and passed in isolation; the latest matching-candidate full suite passes that test. Original failures and baseline attribution remain in the resolution report. No root-cause repair has been demonstrated; do not erase those results or infer reliability from one green run.
- Actual live Claude quota fetching, audible sound playback, physical pointer gestures and theme-file watching were not exercised. Quota records are controlled inputs; theme checks mutate the real token singleton within the isolated process. These limits do not invalidate the demonstrated snapshot-propagation failure.
- No checks were stopped because of the confirmed product failure: the applicable validation commands have fresh matching-candidate evidence, and every criterion above has an explicit status.

## Cleanup and next step

Temporary test files were removed, test runtimes disposed, isolated XDG directories deleted and the presentation fixtures restored by process teardown. The exact implementation patch is unchanged. Reports/probe sources/logs remain in scratch. The earlier verification report for `210cec0` is preserved at [prior-report.md](current/prior-report.md) and does not verify this candidate.

Return V65-1 through `resolve-findings`, review affected fixes, then rerun these probes and applicable acceptance checks on the revised candidate. This verification invocation made no fixes and did not invoke review, comment on/close issues, commit, push, merge or deploy.
