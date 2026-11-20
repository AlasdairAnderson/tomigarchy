# Resolve Findings — Issue #65, Round 10 (autonomous desktop checks)

The two previous environment gaps are now **FIXED as evidence gaps**: an isolated two-output Hyprland session and native Wayland pointer/keyboard clients were used to complete the journeys without human testing. Native testing found a new small defect, **V65-2**, which was fixed and checked. No VM stack was installed; the setup used its own compositor/socket/output state and left the live desktop unchanged.

| ID / source | Evidence / requirement | Resolution | Status |
| --- | --- | --- | --- |
| UI-J1 / latest verification | Signal-only QML checks did not establish native hit testing, focus, typing or appearance. | Real Wayland pointer/button and virtual-keyboard events exercised actual candidate components; rendered screenshots, controller state and persisted JSON were read back. | **FIXED** — native navigation, typing/reload, chat/back, detach/dock and alert routing pass. |
| AC2b / latest verification | One exposed output prevented checking Screen selection. | Isolated compositor exposed two 1280×800 outputs. Native Screen click changed selection and compositor layer read-back placed the pet on that output. | **FIXED** — no physical second monitor or user display configuration change required. |
| V65-2 / new native verification finding | Detach target had width 0; caller clamps to implicitWidth while shared component only defined width. #65 requires an operable detach/dock control. | Preserve screenshot/component; add a non-zero pointer-target assertion and observe failure. Define content-based implicitWidth; rerun assertion and actual native detach/dock clicks. | **FIXED**, pending review — updated regression and native journeys pass. |

Initial candidate was `3b031c9abb55855fff648f802d1140d749c9d757` plus existing dirty changes, original review base `452e77861513434197c0d8592217a3bb874e83b5`, patch SHA256 `7c018858864ecd458db523e88f5290654218ef8d1614913d93d0aa7bee388022`. Final candidate remains on the same HEAD/branch, with patch SHA256 `64d2d971ed6a884d21e4fa2dd7616386e324ec5a09dcb7742207acd3fb29e71a`. Only the surface-toggle sizing and smoke assertion are new implementation changes in this pass; prior work is preserved.

- [Behavioral verification report](../../verification/issue-65/report.md) contains the complete final acceptance matrix, evidence boundaries, setup attempts, source/candidate references and cleanup.
- [Incremental repair](../../verification/issue-65/autonomous-desktop/detach-fix.patch), [full final candidate](../../verification/issue-65/autonomous-desktop/candidate.patch), [identity](../../verification/issue-65/autonomous-desktop/candidate.json).
- [Failing regression](../../verification/issue-65/autonomous-desktop/detach-baseline.log), [passing regression](../../verification/issue-65/autonomous-desktop/detach-regression.log), [native journey log](../../verification/issue-65/autonomous-desktop/native-journey.log), [input/state trace](../../verification/issue-65/autonomous-desktop/native-actions.jsonl), [persisted settings](../../verification/issue-65/autonomous-desktop/native-settings-readback.json).
- Full `npm test` under installed Node 26.13.0/pnpm 12.14.0 passes: 51 companion tests, 14 Python tests, plugin, packaging/lifecycle and live smoke. [Log](../../verification/issue-65/autonomous-desktop/final-tests.log). Typecheck log: [final-typecheck.log](../../verification/issue-65/autonomous-desktop/final-typecheck.log). Vendor unchanged; diff whitespace check passes.
- [Cleanup](../../verification/issue-65/autonomous-desktop/cleanup.json) confirms the own compositor stopped, its runtime removed, and host outputs unchanged.

No requirement decision, deferral, manual task or environment blocker remains for these findings. The fixed V65-2 code/geometry changes invalidate the prior review only for those affected hunks; they need a focused review. Native behavior was rerun after the fix. This fixing-agent assessment does not replace independent code review or authorize issue completion, commit/push/merge/deployment. The source report's old limitations are preserved below as history, not current blockers.

---

# Earlier resolution history (preserved)

# Resolve Findings — Issue #65, Round 9 (environment gaps)

**No new product defect was reported by the latest verification. Two behavioral evidence gaps remain BLOCKED.** This pass provides a runnable native manual fixture and concrete evidence checklist; it does not mark unperformed checks as fixed or accepted.

## Context and candidate

- Source: [renewed verification report](../../verification/issue-65/report.md), UI-J1 (native pointer/keyboard journey unavailable) and AC2b (two-display interaction unavailable). Its V65-1 runtime scenarios, presentation harness and full repository checks pass.
- Requirements: [#65](https://github.com/AlasdairAnderson/tomigarchy/issues/65), parent [#64](https://github.com/AlasdairAnderson/tomigarchy/issues/64), unchanged scope/ADR decisions recorded in prior rounds.
- Initial/final HEAD `3b031c9abb55855fff648f802d1140d749c9d757`, branch `t3/8969fb9f`, plus the existing dirty implementation. Original review base `452e77861513434197c0d8592217a3bb874e83b5`.
- Exact candidate SHA256 remains `7c018858864ecd458db523e88f5290654218ef8d1614913d93d0aa7bee388022`, matching the reviewed Round 8 candidate and latest verification. [Identity](round-9/candidate.json), [status](round-9/final-status.txt); full code patch remains [Round 8 candidate.patch](round-8/candidate.patch). **No implementation diff in this pass.** Only scratch handoff/evidence artifacts were added.

## Complete findings ledger

| ID / source | Claim / evidence | Resolution path | Status / rationale |
| --- | --- | --- | --- |
| UI-J1 / verification method gap | Actual pointer/keyboard journey could not be performed because native desktop automation APIs are disabled. QML signal/property checks do not establish input targeting, focus, typing or physical appearance. | Prepared a native Quickshell fixture using actual candidate components, exact candidate guard, isolated XDG state, command recording and a manual checklist. No plugin installation, real daemon/account action or system configuration change. A human or desktop-control-capable session must still perform and record the journeys. | **BLOCKED** — the native automation capability remains unavailable; no human observation has been supplied. The launcher smoke proves loading only. |
| AC2b / verification environment gap | Only one Quickshell screen was exposed, so multi-output click/movement could not be checked. | Preserve single-screen coverage and provide MON-1 plus the existing executable monitor probe for a two-output session. | **BLOCKED** — fresh isolated fixture also reports `screens=1`. No display/WM configuration was changed and no second output was fabricated. |

No scope change, engineering decision, deferral, or source-code repair is needed to describe these gaps. They must not be treated as coding bugs or acceptance passes.

## Concrete handoff and checks

Run from the repository root:

```bash
python3 .scratch/resolve-findings/issue-65/round-9/run-manual-ui.py
```

Follow [manual-checklist.md](round-9/manual-checklist.md). It names the real component actions and the fixture controls separately, covers docked/detached navigation, chat/back, typing/focus, settings reload, alert routing, live token visibility, and multi-output selection. Record observations in [manual-results.json](round-9/manual-results.json). The fixture saves its captured command log/settings/session identity without marking results accepted.

The fixture uses copied current `plugin/` components and real Omarchy Commons/Ui modules. Its own host panel is verification scaffolding, not a replacement implementation or proof of the installed Omarchy bar. Provider states are controlled snapshot inputs; agent command intentions are logged, not delivered, and audio is suppressed. These boundaries are explicit in the checklist. A full installed-bar or live-account journey would require separate scoped evidence.

Independent work completed:

- `python3 .scratch/resolve-findings/issue-65/round-9/run-manual-ui.py --load-smoke`: exit 0; actual native fixture instantiated, reported `MANUAL FIXTURE READY; screens=1`, and shut down automatically. [Launcher log](round-9/launcher-smoke.log), [Quickshell log](round-9/load-smoke.log), [session identity](round-9/load-smoke-session.json). **This is not a manual acceptance run.**
- Exact implementation patch hash checked before/after: unchanged. `git diff --check` passes. No full suite was rerun because no implementation changed; the latest matching-candidate verification already independently reran and passed it.
- Temporary runtime/state directories and the smoke process were cleaned up. The known isolated Hyprland-socket warning was present; the fixture loaded successfully. No production services, desktop files, provider credentials, source files, commits, PRs or issues were changed.

The [verification skill](/home/kingbooty/.agents/skills/verify-implementation/SKILL.md) requires “use the host's prescribed browser/computer or device tools to interact with the running candidate.” The current tool surface exposes browser control, not native desktop control. The absence of that capability explains the still-blocked native journey; the skill does not require an approval prompt, and this pass does not invent one.

## Next action and evidence freshness

Run the provided native fixture in a session where the remaining human/desktop interaction can be observed, with at least two outputs for MON-1. Capture results and then request renewed verification of those gaps. Silence, a fixture load or an unfilled results template is not completion.

Current verification remains **INCOMPLETE**. No additional code review is needed for unchanged product code solely because this scratch handoff was prepared. If the manual journey reveals a product failure, preserve its evidence and return it through resolution, affected-code review and verification. All original requirements and prior passing/failing evidence remain intact.

---

# Earlier resolution history (preserved)

# Resolve Findings — Issue #65, Round 8 (V65-1)

2026-11-17–18: **V65-1 FIXED**, pending review and renewed acceptance verification. Both original failing verification probes now pass. The multi-monitor interaction gap remains **BLOCKED** because only one display was available; it is not marked resolved by this backend fix.

## Sources and candidate

- Source: [implementation verification report](../../verification/issue-65/report.md), finding V65-1 / AC3b (provider state remains at startup value). It records a controlled quota transition and an unmodified real engine status stream showing stale companion state.
- Requirements: [#65](https://github.com/AlasdairAnderson/tomigarchy/issues/65) active provider alert behavior, parent [#64](https://github.com/AlasdairAnderson/tomigarchy/issues/64), ADR-0005 reactive projection boundary and ADR-0006 §6 quota/reset projection. Repository instructions and original requirements remain unchanged.
- Original review base: `452e77861513434197c0d8592217a3bb874e83b5`.
- Initial/final HEAD: `3b031c9abb55855fff648f802d1140d749c9d757`, branch `t3/8969fb9f`; remediation remains uncommitted.
- Initial complete code candidate: verification [candidate patch](../../verification/issue-65/current/candidate.patch), SHA256 `9b29e5740a0369fef9baa09a8aec18153c4911a5aeeaa025c1b47513eea69a04`. Additional initial records: [tracked patch](round-8/before.patch), [status](round-8/before-status.txt), pre-existing untracked [provider test](round-8/provider-admin-runtime.before.ts), [quota test](round-8/quota-projection-runtime.before.ts). All pre-existing work was preserved.
- Incremental remediation: [remediation.patch](round-8/remediation.patch), SHA256 `bba67a43ad88829ab7f511850a5a2b85a0fe5a9c0a477e0a9a924c634cdfcd2f`. This treats the two pre-existing untracked tests as existing files.
- Final full candidate, including all four untracked code/test files: [candidate.patch](round-8/candidate.patch), SHA256 `7c018858864ecd458db523e88f5290654218ef8d1614913d93d0aa7bee388022`; [final status](round-8/final-status.txt). Scratch evidence is excluded from the code patch.

## Findings ledger

| ID / source | Original claim / location | Evidence / requirement | Resolution path | Status / rationale |
| --- | --- | --- | --- | --- |
| V65-1 / verification AC3b, P2 | Adapter reads provider config at initial shell snapshot and on admin actions, but never subscribes to engine provider-status updates (`t3EngineAdapter.ts`, reviewed 834/902). New quota exhaustion stays ready; real engine metadata changes leave the startup record visible. | #65 requires active provider alerts; ADR-0005/0006 require reactive engine status projection. Both original probes fail on the initial candidate. | Subscribe to upstream `subscribeServerConfig`; project its initial snapshot, providerStatuses and settingsUpdated events into one retained provider config. Remove the one-shot status fetch tied to shell startup. Keep admin read-back with a version/disposal guard so stale in-flight requests cannot overwrite newer stream data. Re-evaluate cached quota windows at the next published reset boundary. Interrupt the subscription and clear its timer on startup failure/disposal. | **FIXED** — original controlled quota and unmodified real-stream probes pass. Permanent tests cover external engine profile/mode changes through daemon socket read-back, stream-driven quota recovery/exhaustion, and expiry without another engine event/admin request. |
| V65-MON / verification AC2b environment gap | Multi-monitor click behavior could not execute on a one-screen Wayland environment. | Previous independent probe observed exactly one screen and verified the switcher hidden; no evidence establishes the two-screen interaction. | Preserve the gap. Next action: rerun the saved presentation probe in a session/compositor exposing at least two outputs, then confirm monitor selection changes via the control. | **BLOCKED** — requires a second exposed display. No desktop configuration or acceptance criterion was changed to bypass it. |

## Fix and runtime evidence

- Original failing evidence preserved: [quota baseline](round-8/baseline-quota.log), [real-stream baseline](round-8/baseline-wire.log). They show ready→ready with no provider subscription, and engine label `After update` versus companion `Before update`.
- Reran the exact verification runner against the fixed candidate: `python3 .scratch/verification/issue-65/current/run-runtime-probes.py`, **exit 0**, both tests pass. [Summary](round-8/original-probes.log), [quota result](round-8/probe-quota.log), [real engine result](round-8/probe-wire.log). Passing logs were copied here and original failing logs restored to the verification evidence directory, so the historical failed verification report still links to its original evidence.
- Permanent regression command: `pnpm --dir vendor/t3code --filter @tomigarchy/companion exec vp test run test/quota-projection-runtime.test.ts test/provider-admin-runtime.test.ts`, **PASS**, two tests. [Log](round-8/regressions.log). These ran before the overnight toolchain selection change.
- `provider-admin-runtime.test.ts` now changes the isolated engine settings file externally and waits for the daemon socket snapshot to publish the changed label and setup mode, without calling a companion admin action.
- `quota-projection-runtime.test.ts` retains the real engine/transport, substitutes quota records consistently at both getConfig and config-stream RPC boundaries, and uses real engine settings notifications to drive status events. It verifies exhaustion→recovery→exhaustion, then a five-second reset expiry with no further event. Provider quota acquisition is controlled; no live account or LLM operation is used.
- Provider status timers are unreferenced and cleared on disposal; stream events and admin refreshes check disposal state. A guarded admin refresh preserves the most recent stream update rather than unconditionally replacing it.

## Repository checks

- Initial resumed `npm run typecheck` and `npm test` attempts: **environment failure before checks executed**. Overnight active Node changed to 26.13.1, whose mise pnpm command was unavailable. [Typecheck attempt](round-8/typecheck.log), [test attempt](round-8/tests.log). Installed Node 26.13.0 and pnpm 12.14.0 were selected per-command; no install or system configuration edit was needed.
- `mise exec node@26.13.0 pnpm@12.14.0 -- npm run typecheck`: **PASS**, companion and upstream workspace. [Log](round-8/typecheck-pinned.log).
- `mise exec node@26.13.0 pnpm@12.14.0 -- npm test`: **PASS**, exit 0. 10 companion files / 51 tests, 14 Python tests, Quickshell/plugin checks, packaging/systemd/lifecycle checks and live end-to-end smoke all pass. [Log](round-8/tests-pinned.log).
- `git diff --check`: **PASS**. `git diff 452e77861513434197c0d8592217a3bb874e83b5 -- vendor`: empty. No vendored source edits, commits, pushes, tracker writes, deployment, credential changes or new review agents.

## Freshness, limitations and next step

The original failed acceptance report applies to the initial candidate; the passing reruns here demonstrate the V65-1 correction but are the fixing agent's evidence, not independent acceptance verification. The previous report and its failing evidence are preserved.

All verification evidence depending on provider stream delivery, quota transitions/reset expiry, provider settings projection and lifecycle cleanup must be refreshed on this final candidate. Presentation files are unchanged by this remediation, so the earlier navigation/theme/settings behavior evidence is unaffected at source level; final acceptance should still run the required presentation smoke and close the multi-monitor environment gap.

Earlier intermittent external-engine disconnect failures remain historical evidence. No targeted repair of that separate scenario is claimed, even if the current full suite passes it.

Next: code review of the affected adapter lifecycle/stream/timer code and regression changes, followed by renewed `verify-implementation`. No engineering choice, requirement amendment or source-code blocker remains for V65-1. This invocation performs resolution only and does not start an automatic review/verification loop or claim issue completion.

---

# Earlier resolution history (preserved)

# Resolve Findings — Issue #65, Round 7

2026-11-17: **2 FIXED**, pending the next review/acceptance stage. Full typecheck and test suite pass on this candidate. Earlier intermittent external-engine disconnect failures remain recorded below and are not claimed repaired.

## Sources and candidate

- Source report: preceding two-axis `$code-review`, Standards P2 (remaining helper-only CLI coverage) and Spec P2 (actual quota windows not projected). The report accepted the profile-preservation fix and runtime socket regression.
- Requirements: [#65](https://github.com/AlasdairAnderson/tomigarchy/issues/65) provider alert/banner behavior; parent [#64](https://github.com/AlasdairAnderson/tomigarchy/issues/64) Testing Decisions requiring observable runtime seams; ADR-0006 §6 quota state/reset projection; repository/domain instructions retained in prior rounds.
- Original review base: `452e77861513434197c0d8592217a3bb874e83b5`.
- Initial/final HEAD: `3b031c9abb55855fff648f802d1140d749c9d757`, branch `t3/8969fb9f`. Initial candidate was the Round 6 dirty tree; all changes remain uncommitted and existing user work was preserved.
- Initial state: [tracked patch](round-7/before.patch), [status](round-7/before-status.txt), pre-existing untracked [provider runtime test](round-7/provider-admin-runtime.before.ts) and [input component](round-7/CompanionTextInput.before.qml).
- This pass: [remediation.patch](round-7/remediation.patch), SHA256 `238a499cbf82d8128e6fecf1cb04f2cae2495db782df5dacfb8fc39df1bf21d5`.
- Complete final code candidate, including all four untracked code/test files: [candidate.patch](round-7/candidate.patch), SHA256 `9b29e5740a0369fef9baa09a8aec18153c4911a5aeeaa025c1b47513eea69a04`; [final status](round-7/final-status.txt). Scratch reports/logs are excluded from that patch.

## Ledger

| ID / source | Original claim / location | Evidence / requirement | Resolution path | Status / rationale |
| --- | --- | --- | --- | --- |
| R7-STD-1 / Standards P2 | `codex-threads-and-auth.test.ts` 1471–1505 directly tests `buildAuthSocketPayload`; real CLI argument parsing/socket dispatch at `cli.ts` 661–670 remains untested. | #64 Testing Decisions requires observable CLI/socket dispatch instead of private-helper assertions. Previous runtime regression started at the socket, while the QML harness intercepted CLI arguments; neither covered the intervening CLI. | Add `auth-cli.test.ts`: start a recording Unix socket and execute the actual `bin/tomigarchy companion auth ...` child process. Assert the received payload and parsed CLI response for status, setup (managed identity and legacy CLI mode), instance-only login, targeted logout, and legacy login. Assert invalid subcommands fail without reaching the socket. Remove direct builder assertions/import and make the builder private. | **FIXED** — real CLI test passes, verifying all six payloads and invalid-command rejection. No daemon account/authentication mutation occurs; the recording server replies with an acknowledgement. The original coverage gap is archived in the initial patch; there was no observed CLI functional failure to reproduce. |
| R7-SPEC-1 / Spec P2 | Mapper (`t3EngineAdapter.ts`, reviewed 483) recognizes nonexistent top-level `rate_limited`/`rateLimitResetAt` rather than actual `usageLimits.windows[].usedPercent` and `resetsAt`. Authenticated Claude may report `ready` at 100%, hiding the alert and reset time. | Upstream `ServerProviderState` only permits ready/warning/error/disabled; `ClaudeProvider.ts` returns ready with usage windows. `@t3tools/shared/usageLimits` `exhaustedUsageWindow` defines exhaustion and handles elapsed resets. ADR-0006 §6 and #65 require rate-limit projection/banner behavior. New runtime snapshot test fails on the original mapper. | Reuse upstream `exhaustedUsageWindow(provider, Date.now())` and publish `rate_limited` plus the selected active window's `resetsAt` as `rateLimitResetAt`. Remove nonexistent top-level fields. Retain installed/auth precedence and existing quota-warning fallback. Type the projection input from upstream ServerConfig, replacing the permissive ad-hoc provider shape. Guard unknown instance config when deriving setup mode. | **FIXED** — same runtime regression fails before and passes after the mapper change. It verifies ready+100% future reset → rate_limited with reset; 99% → ready; elapsed reset → ready; exhausted with unknown reset → rate_limited without invented timestamp; signed-out → unauthenticated without reset. |

## Evidence and limits

- `pnpm --dir vendor/t3code --filter @tomigarchy/companion exec vp test run test/quota-projection-runtime.test.ts` before production change: **FAIL as expected**; the runtime publishes healthy status for exhausted fixtures. [Baseline log](round-7/baseline-quota.log).
- Same command after change: **PASS**. [Log](round-7/quota.log). The test starts the real isolated managed engine and companion runtime, retains the actual transport, and substitutes only the `server.getConfig` RPC result with upstream-shaped provider records at the RPC client boundary. Assertions inspect published companion snapshots; no private production mapper is exported/called. This establishes projection behavior, not live Claude quota acquisition or continuous update delivery.
- `pnpm --dir vendor/t3code --filter @tomigarchy/companion exec vp test run test/auth-cli.test.ts`: **PASS**. [Log](round-7/cli.log). Uses an isolated Unix socket and actual CLI process, not the payload builder.
- `npm run typecheck`: **PASS**, companion and upstream workspace. [Log](round-7/typecheck.log). Earlier companion-only typing errors from tightening the provider-instance/config types were corrected; [superseded log](round-7/companion-typecheck.log) retained.
- `npm test`: **PASS**, exit 0: 10 companion files / 51 tests, 14 Python tests, Quickshell dual-surface/token/settings smoke, packaging/systemd/lifecycle checks and live engine/daemon/plugin smoke. [Full log](round-7/tests.log). This includes the previously intermittent disconnect test passing on this run.
- `git diff --check`: **PASS**. `git diff 452e77861513434197c0d8592217a3bb874e83b5 -- vendor`: empty. No vendor patch, commit, push, issue comment, deployment, or live credential mutation.

## Decisions and next stage

No requirements, scope or architecture decisions changed; no source finding remains OPEN, BLOCKED, or DECISION NEEDED. The source findings have relevant passing evidence and are ready for review.

Historical R6-CHECK-1 remains a known intermittent validation concern: the external-engine disconnect scenario failed in full-suite runs before this pass and before the preceding remediation, and passed alone. It now also passes in the full suite. No targeted repair was made, so neither that failure history nor its root-cause investigation is closed by this passing run.

Next: `code-review` the final dirty candidate and incremental remediation. Then refresh `verify-implementation` evidence for provider quota projection/banner behavior, reset handling, real CLI identity dispatch, profile preservation, both presentation surfaces and the known disconnect scenario. Include ongoing engine status-update delivery/reset expiry in acceptance checks; this pass's quota regression specifically exercises projection of getConfig responses. The fixing agent's suite is not independent acceptance verification. No automatic review/deployment/tracker completion was started by this resolution invocation.

---

# Earlier resolution history (preserved)

# Resolve Findings — Issue #65, Round 6

2026-11-17: both findings from the latest two-axis code review are **FIXED**, pending review and acceptance verification. No engineering or scope decisions were required. All work remains uncommitted.

## Sources and candidate

- Source report: immediately preceding `$code-review` response, Standards P2 (provider helper-only tests) and Spec P1 (profile replacement on authentication-mode change). The reviewers accepted the earlier structural and sibling-scope dispositions; they did not identify additional missing #65 requirements.
- Requirements: [#65](https://github.com/AlasdairAnderson/tomigarchy/issues/65) under [#64](https://github.com/AlasdairAnderson/tomigarchy/issues/64), particularly the parent's Testing Decisions; `CONTEXT.md`; ADR-0005 and ADR-0006 §§2–4. Repository instruction sources and prior scope evidence are retained below.
- Original review base: `452e77861513434197c0d8592217a3bb874e83b5`.
- Initial/final committed HEAD: `3b031c9abb55855fff648f802d1140d749c9d757`, branch `t3/8969fb9f`. Initial candidate was the Round 5 dirty tree. Pre-existing work was preserved.
- Initial dirty state: [tracked patch](round-6/before.patch), [untracked input component](round-6/CompanionTextInput.before.qml), [status](round-6/before-status.txt).
- Incremental remediation: [remediation.patch](round-6/remediation.patch), SHA256 `fda1b540eaef7f8296d4fc44738351df3f7291ab958e9658937df3e54cefe41f`.
- Complete final candidate against original base, including both untracked code files: [candidate.patch](round-6/candidate.patch), SHA256 `3e2de525f436566b29206bb0ebebcdb7ccffd24a7fda60fffbb1c4818fd70e5e`; [final status](round-6/final-status.txt). Scratch reports/logs are not part of that code patch.

## Ledger

| ID / source | Original claim / location | Evidence / requirement | Resolution path | Status / rationale |
| --- | --- | --- | --- | --- |
| R6-STD-1 / Standards P2 | New provider identity/projection tests call `decodeProviderAdminTarget` and `mapServerProvidersToCompanionStatuses` directly (`codex-threads-and-auth.test.ts`, reviewed 1503–1523 and 1655–1731); map helper exported through package index. Tests could pass with broken socket routing or snapshot publication. | #64 Testing Decisions explicitly requires observable external behavior through existing seams rather than private implementation helpers. Both new tests only exercised extracted functions. | Replace them with `provider-admin-runtime.test.ts`: start the real daemon in isolated XDG directories, seed engine provider settings, send commands over its Unix socket, assert persisted engine settings and daemon-published snapshots. Remove unused package exports of the decoder/projector; keep internal implementations available only where production code needs them. | **FIXED** — runtime test passes for opaque instance-only targeting, multi-provider/multi-instance projection, unknown/mismatched targets with no persisted writes, explicit new-profile creation, legacy Codex defaults, and exclusion of environment/credential reference details from the snapshot. |
| R6-SPEC-1 / Spec P1 | `configureProvider` constructs replacement instance from driver/enabled/new configuration (`t3EngineAdapter.ts`, reviewed 1329–1338); Settings only sends mode/identity. Switching modes loses label, environment/credential references and existing home/binary/launch configuration. | ADR-0006 §§2–4 requires separate account identities, credentials and instance settings. Upstream `serverSettings.ts` `applyProviderInstanceMutation` assigns `providerInstances[id] = mutation.instance`; it does not merge. Reproduced through real daemon socket and saved engine settings. | Use fresh `server.getConfig` instance as the upsert envelope, merge its existing configuration object with the requested mode/explicit overrides, and keep existing enabled state. Only new profiles default to enabled. Leave secret lifecycle and redacted-value/reference handling with upstream. | **FIXED** — the same regression fails before the production fix and passes after it. It asserts preservation of displayName, accentColor, enabled=false, environment marker, secret reference, binaryPath, homePath, shadowHomePath, launchArgs, and the untouched sibling profile. |

## Reproduction and validation

- Added the runtime regression before production changes. Ran `pnpm --dir vendor/t3code --filter @tomigarchy/companion exec vp test run test/provider-admin-runtime.test.ts`: **failed as expected**, with the saved profile missing metadata/environment/paths and enabled changed from false to true. [Baseline log](round-6/baseline-runtime.log).
- Applied the merge fix and reran the same command: **PASS**, one runtime test. [Log](round-6/runtime.log). Seed profiles are disabled and point to `/bin/false`; the newly created profile also uses that inert binary. No real account credentials, authentication flow or LLM turn is used.
- `npm run typecheck`: **PASS** (companion and upstream workspace). [Log](round-6/typecheck.log). The earlier companion-only attempt found an `unknown` socket-response typing error in the new test; this was corrected before the full successful typecheck. [Earlier log](round-6/companion-typecheck.log) is retained as superseded evidence.
- First `npm test`: **FAIL**, 48 passed / 1 failed. The existing external-local engine disconnect test timed out waiting for a retained subject: engine disconnected, but `subjects` was empty. The new runtime regression passed. [First-run log](round-6/tests-first.log).
- Isolated `pnpm --dir vendor/t3code --filter @tomigarchy/companion exec vp test run test/t3-engine-integration.test.ts`: **PASS**, both existing engine tests. [Log](round-6/engine-recheck.log). This does not erase the preceding intermittent failure.
- Full `npm test` rerun: **FAIL**, same existing external-engine disconnect scenario; 48 passed / 1 failed. [Rerun log](round-6/tests-rerun.log). No clean full-suite pass is claimed.
- Companion suite excluding the new test: **FAIL**, same disconnect timeout. [Log](round-6/without-new-test.log). This rules out the new test as a necessary trigger.
- Reconstructed pre-remediation companion code in an isolated temporary directory from HEAD plus `before.patch`, omitted the new runtime test, linked existing dependencies/vendor, and ran `pnpm exec vp test run`: **FAIL**, same disconnect timeout and empty subjects. [Baseline suite log](round-6/baseline-companion-suite.log). This also reported a missing bundled-avatar fixture because the temporary layout omitted `plugin/`; that separate fixture failure is a reproduction-layout limitation, not a candidate finding. The matching disconnect failure was independently observed in the real workspace without that limitation.
- Ran the repository checks skipped by the failed `npm test` chain separately: `python3 -m unittest discover -s tests -v` **PASS** (14 tests), `./tests/test_omarchy_plugin.sh` **PASS**, `./tests/test_packaging_and_service.sh` **PASS**, `./tests/test_live_smoke.sh` **PASS**. Logs: [Python](round-6/python.log), [plugin](round-6/plugin.log), [packaging/lifecycle](round-6/packaging.log), [live smoke](round-6/live-smoke.log).
- `git diff --check`: **PASS**. Vendor source remains unchanged. No commits, pushes, tracker writes or desktop deployment.

## Decisions, remaining work and next stage

No requirements changed, no source findings were deferred, and no engineering decisions are pending. Both source findings have implemented fixes and relevant passing runtime evidence.

**Outstanding validation item R6-CHECK-1 — OPEN:** the existing external-local engine disconnect test fails in the full companion suite while passing in isolation. It also fails before this remediation and with the new test excluded. Next action: investigate retained-subject loss or the disconnect test's suite-order dependency before claiming a clean full-suite acceptance gate. No claim is made that this failure was repaired or that final acceptance passes. This pre-existing scenario is outside the two review findings; it was preserved rather than hidden by retries or test exclusions.

Next: review the final dirty candidate, focusing on provider-record/configuration preservation and the runtime regression replacing helper-only tests. Then refresh acceptance verification for provider administration and status projection, plus the existing external-engine disconnect scenario. Historical Round 5 evidence about helper-only coverage is superseded by this runtime coverage; historical acceptance evidence from commit `210cec0` remains stale for the current candidate.

This request authorizes resolution, so no new review agents, issue closure, commits, pushes or deployment were initiated. Earlier ledgers below remain history rather than current acceptance claims.

---

# Earlier resolution history (preserved)

# Resolve Findings — Issue #65, Round 5

Resolution pass on 2026-11-17. **4 FIXED, 9 DISPUTED, 1 DUPLICATE** across all 14 source findings. No pending engineering decision or concrete blocker. Disputes require the next reviewer's assessment; this pass does not establish acceptance or issue completion.

## Sources and candidate identity

- Source: the latest supplied two-axis “Code Review — #65 (`452e778…` → Working Tree)” in the conversation handoff (ordinal 16). Its original locations and claims are retained in the ledger below. IDs are namespaced `R5` to distinguish repeated reviewer IDs in earlier rounds.
- Governing issue: [#65](https://github.com/AlasdairAnderson/tomigarchy/issues/65), fetched with comments (none). Read `AGENTS.md`, all three `docs/agents/` instruction files, `CONTEXT.md`, ADR-0005 and ADR-0006.
- Related scope verified from current issue bodies: [#56](https://github.com/AlasdairAnderson/tomigarchy/issues/56) conversation history; [#60](https://github.com/AlasdairAnderson/tomigarchy/issues/60) artifact/diff launchers; [#67](https://github.com/AlasdairAnderson/tomigarchy/issues/67) terminal/editor/file-manager shortcuts, which explicitly depends on #65; [#69](https://github.com/AlasdairAnderson/tomigarchy/issues/69) Avatar Builder.
- Original review base: `452e77861513434197c0d8592217a3bb874e83b5`.
- Initial and final HEAD: `3b031c9abb55855fff648f802d1140d749c9d757`, branch `t3/8969fb9f`. All remediation is uncommitted. Pre-existing tracked and untracked work was preserved.
- Initial dirty tracked changes: [before.patch](round-5/before.patch); initial untracked input component: [CompanionTextInput.before.qml](round-5/CompanionTextInput.before.qml); [initial status](round-5/before-status.txt).
- This pass alone: [remediation.patch](round-5/remediation.patch), SHA256 `defe4d61cc26c914496c6a3a3f8c163a1219ad296a34e22c55d5d88d2aa94fa2`. This incremental patch treats the pre-existing untracked input component as an existing file.
- Final candidate from the original review base, including `CompanionTextInput.qml`: [candidate.patch](round-5/candidate.patch), SHA256 `59066be360490f0c42b2f563b58656ad73ab6df6bf893da45256a4c7f669789f`; [final status](round-5/final-status.txt). Scratch reports/logs are excluded from the code patch. No vendor changes, commits, pushes, or tracker writes.

## Complete source ledger

| ID / source | Original claim / location | Evidence / requirement | Resolution path | Status / rationale |
| --- | --- | --- | --- | --- |
| R5-STD-A1 / Standards (a), fallback judgment | `decodeProviderAdminTarget` (`cli.ts`, original 195–203) and `configureProvider` (`t3EngineAdapter.ts`, original 1282–1295) default to Codex even for another provider's instance, e.g. `claude:work`. | ADR-0006 §4 requires generalized instance administration. Confirmed: an instance-only request decoded to `{providerId: "codex", instanceId: "claude:work"}`, and configuration used that driver in an upsert. | Shared `resolveProviderAdminTarget` resolves opaque instance IDs from engine records; unknown instance-only or conflicting driver requests reject. CLI uses projected providers; adapter validates again against fresh `server.getConfig` settings and provider records before mutation. No string-prefix inference. No-target legacy requests still default to Codex. | **FIXED** — regression covers opaque Claude ID, unknown ID, conflicting provider, explicit new profile, and legacy default; typecheck and suite pass. The fresh-config/upsert branch is typechecked. Existing live engine smoke exercises the adapter runtime, but does not authenticate or reconfigure a live Claude account. |
| R5-STD-B1 / Standards (b) 1, Speculative Generality | Four external-tool settings rendered/persisted without launcher consumers (`CompanionWidget.qml` 49–55, Settings 354–359). | Same behavior as R5-SPEC-A2. #65 explicitly requires command override settings; #67 explicitly consumes them and is blocked by #65. | Link to scope finding rather than remove required settings or introduce later-issue launchers. | **DUPLICATE** of R5-SPEC-A2, inheriting its disputed disposition and next-review dependency. |
| R5-STD-B2 / Standards (b) 2, Shotgun Surgery | Four keys duplicated in `externalToolKeys`, typed properties, save payload and Settings model (`CompanionWidget.qml` 360–370, Settings 354–359). | Confirmed bounded repetition, but each site currently has a distinct role: permitted keys, observable QML properties, persisted JSON, and field labels/placeholders. No documented standard mandates a schema abstraction; no divergent key or broken save/reload was shown. | Retain current four-field interface. A shared schema plus dynamic storage would change QML binding and persistence interfaces without correcting an observed issue. Existing save/reload smoke remains the relevant safeguard. | **DISPUTED** — generic smell is valid input, not proof of a defect. No deferral or acceptance claimed; reviewer can challenge with a concrete inconsistent field or required change scenario. |
| R5-STD-B3 / Standards (b) 3, Middle Man | Tray wraps controller navigation and re-exposes Chats properties/signals (`CompanionTrayContent.qml` 34–68). | Tray owns docked/detached tab policy and supports a null controller using `_localTab`/`_localSelectedSubjectId`; shared controller state coordinates both surfaces. The reported forwarding methods implement that boundary. | Retain surface composition/navigation façade. Deleting it moves controller awareness into more child callers and removes standalone fallback behavior. | **DISPUTED** — demonstrated responsibility exists; no routing failure or redundant lifecycle owner was identified. Same concern and rationale appear in earlier resolution rounds; no new architecture decision is inferred from them. |
| R5-STD-B4 / Standards (b) 4, Message Chains & Duplicated Code | Both Chats (20–22) and Settings (13–15) project `snapshot.engine.providers` with null guards. | Two null-safe reads of the documented snapshot shape; no divergent normalization or mutations. Children already receive snapshots as presentation inputs under ADR-0005. | Retain direct read. A new provider service or controller dependency for two pure reads has no demonstrated correctness or maintenance benefit here. | **DISPUTED** — bounded projection repetition, no documented rule violation or observable failure. |
| R5-STD-B5 / Standards (b) 5, Duplicated Code | Five badge `Rectangle`/`Text` blocks repeat size/font and subject guards (`CompanionSubjectBadges.qml` 18–133). | Blocks share visual tokens but have separate visibility, text, semantic color, emphasis, and state dependencies. Inspected current file has six badges including provider/profile. All dimensions/colors already use theme tokens. | Retain explicit small semantic blocks. An abstraction would need nearly all differing fields as parameters; no drift or theme failure was demonstrated. | **DISPUTED** — a reusable badge is defensible but not required by #65 or repo standards; no unapproved broad refactor. |
| R5-STD-B6 / Standards (b) 6, Divergent Change | Widget mixes polling, avatar loading, chime spawning, settings, navigation and bar UI (`CompanionWidget.qml` 49–55). | Widget is the plugin's composition/controller root. Individual visual views are already separate components; shared state must survive dock/detach changes. No change coupling that causes a defect was demonstrated. | Retain ownership and lifecycle. Splitting it requires a separate interface/lifecycle design, not a mechanical correction to #65. | **DISPUTED** — no hard standard violation; structural preference remains available to the next reviewer, not silently deferred work. |
| R5-SPEC-A1 / Spec (a) 1 | Avatar Studio is only a static directory hint, no interactive studio/import UI (`CompanionAvatarsView.qml` 148–181), despite “selector and studio view.” | Confirmed static card. #65 acceptance specifies relocating avatar selection into its tab. #69 explicitly owns the builder composer, isolated studio workspace, presets and generation; #65 does not specify import controls. | Preserve selector/studio placement and the separately specified builder boundary. This is a source-based dispute, not an approved change to acceptance criteria. | **DISPUTED** — implementing #69 inside #65 would collapse independently specified scope. The static card is not represented as a completed interactive builder. |
| R5-SPEC-A2 / Spec (a) 2 | Tool overrides persist but no launcher invokes them (Settings 353–391, Widget 263–267). | Confirmed. #65 requires settings; #67 explicitly specifies the shortcuts and consumption of saved commands and is blocked by #65. #60 also owns external diff/artifact launching. | Keep settings and persistence; do not add downstream launcher flows to this navigation issue. Corrects earlier reports' incomplete reference to #60 alone. | **DISPUTED** — absence of downstream consumers is expected at this dependency boundary, not missing settings behavior. |
| R5-SPEC-A3 / Spec (a) 3 | Conversation view has metadata/status, attention cards and prompt, but no message transcript (`CompanionChatDetailView.qml` 156–205; `WatchedSubject` 50–67). | Confirmed. #65 specifies single-pane navigation/back action; #56 explicitly owns paginated on-demand markdown history, memory-only transcript channel and drafts. ADR-0005 preserves a presentation snapshot seam. | Preserve drill-down; do not put transcripts into status snapshots or implement #56 implicitly. | **DISPUTED** — navigation is distinct from the rich history channel specified in #56. No full conversation-history completion claimed. |
| R5-SPEC-B1 / Spec (b) 1 | Generalized provider/instance CLI and adapter status projection exceed #65's navigation/rate-limit scope (`cli.ts` 195–258, `types.ts` 207–234, adapter 418–485). | Accepted ADR-0006 §4 expressly requires instance-aware generalized admin/status contracts, including `oauth`, `api_key`, reset time and instance identity. Provider cards depend on those contracts. | Retain ADR compliance and correct the concrete fallback problem under R5-STD-A1. | **DISPUTED** — removing the contract would contradict an accepted ADR; no new provider execution driver or patched vendor code was introduced. |
| R5-SPEC-C1 / Spec (c) 1 | Unbounded provider title in `Row` can push status pill outside card (Settings 77–110). | Reproduced with a long profile label. Baseline geometry probe fails; title lacked both width and elision. | Bound title width to row width minus pill and spacing; enable `Text.ElideRight`. Keep status text fully visible at supported panel width. | **FIXED** — baseline fails geometry assertion, revised Quickshell smoke passes. |
| R5-SPEC-C2 / Spec (c) 2 | `_ignoreNextEditingFinished` latch can swallow the next edit when no immediate finish signal follows Return (`CompanionTextInput.qml` 69–82). | Deliberately omitted finish signal, then edited and emitted finish; baseline skipped the new value. Baseline also duplicated a submission with stale external text after repeated finish signals. Synthetic signal-order probes establish handler behavior, not a claim about which Qt version emits each sequence. | Replace one-shot signal latch with last-submitted-value deduplication. `textEdited` clears deduplication for new edits. Return still submits prompt inputs normally; focus-out persists settings only when changed and not already submitted. | **FIXED** — both signal sequences and unchanged external-value suppression pass; controller save/reload checks remain green. |
| R5-SPEC-C3 / Spec (c) 3 | Typed IPC methods now require new identity args, breaking 0/1-argument calls (Widget 104–106). | Commons `IpcRegistry.call` explicitly requires exact argument count. Original reviewed methods take 3/2/2 args. Regression calls using original 1/0/0 arities fail on baseline. | Restore original `configureProvider(setupMode)`, `authLogin()`, `authLogout()` slots. Expose explicit `configureProviderInstance(setupMode, instanceId, providerId)`, `authLoginInstance(instanceId, providerId)`, `authLogoutInstance(...)` slots. Existing Settings calls target root JS methods and keep instance targeting. | **FIXED** — actual registry routes all six methods and produces expected CLI payloads using a fixture subclass that captures dispatch (no real account mutations). |

## Evidence and limitations

- `npm run typecheck > .scratch/resolve-findings/issue-65/round-5/typecheck.log 2>&1`: exit 0, companion plus upstream workspace checks. Upstream emits existing informational Effect schema suggestions; no failure. [Log](round-5/typecheck.log).
- `npm test > .scratch/resolve-findings/issue-65/round-5/tests.log 2>&1`: exit 0. 7 companion files / 50 tests, 14 Python tests, plugin smoke and settings permission checks, packaging/systemd/lifecycle suite and live engine/daemon/Quickshell smoke all passed. [Log](round-5/tests.log).
- `./tests/test_omarchy_plugin.sh`: standalone exit 0 as well. Regression coverage resides in `tests/fixtures/dual_surface_smoke.qml` and `companion/test/codex-threads-and-auth.test.ts`.
- Baseline reproduction: reconstructed the six tracked remediation files from HEAD plus `before.patch` in an isolated temporary Git directory; copied `CompanionTextInput.before.qml`; retained the new smoke fixture. Added object names only to the old provider header/title/pill to measure unchanged geometry. `bash tests/test_omarchy_plugin.sh` exited 1, showing legacy IPC rejection, input signal-order failures and label overflow. [Baseline log](round-5/baseline-plugin.log). New `*Instance` IPC names are intentionally absent from baseline; their baseline failures are not additional original defects.
- `git diff --check`: exit 0. `git diff 452e77861513434197c0d8592217a3bb874e83b5 -- vendor`: empty.
- Quickshell logs retain environment warnings about the isolated Hyprland socket and overlapping handler registration during deferred destruction/reload. The registry dispatch assertions run with one active handler and pass. These warnings are not represented as failures or as warning-free execution.
- No production desktop settings, live provider credentials, or deployed accounts were changed. Tests use isolated XDG directories. No browser verification was requested or performed.

## Decisions, unresolved items and next stage

No requirement amendments, deferrals or new architectural decisions were made. The nine disputed findings have concrete source/code rationales above; they are not reviewer acceptance. There are no OPEN, BLOCKED or DECISION NEEDED entries in this resolution pass.

Next: run `code-review` on the final dirty candidate using the original base and this remediation patch. Review should assess the four fixes and explicitly settle or challenge the nine disputes. If a recurring structural/scope disagreement cannot be settled from the issue/ADRs, surface that specific engineering decision instead of repeating an automatic fix/review loop.

Then run `verify-implementation` when authorized. The historical verification report applies to `210cec0`, not this candidate: refresh provider administration identity/IPC routing, settings input/save/reload, long-label layout, dual-surface navigation and theme-token checks. The fixing agent's passing suite does not replace independent review or acceptance verification. This invocation authorizes resolution only, so no additional review agents or tracker completion actions were started.

---

# Earlier resolution history (preserved)

# Resolve Findings Ledger — Issue #65

- **Originating Issue**: `AlasdairAnderson/tomigarchy#65` (Part of `#64`)
- **Review Base**: `452e77861513434197c0d8592217a3bb874e83b5` (`git merge-base main HEAD`)
- **Latest Committed Head**: `3b031c9` (`fix: generalize providerId admin commands, fix rate-limited badge, and deduplicate surface toggle (#65)`)
- **Working Tree Candidate**: `3b031c9` + Round 2, 3, & 4 uncommitted remediation changes

---

## Round 4 Resolution Ledger (`$code-review` on `452e778` → Working Tree)

### Standards Axis (7 findings)

| ID | Claim / Location | Evidence / Standard | Resolution Path | Status |
| --- | --- | --- | --- | --- |
| `Standards-(a)-1` | `CompanionProviderStatus.instanceId` optional in `companion/src/types.ts`; `CompanionWidget.qml` `ShellIpc` slots forwarded `("", "")`. | `ADR-0006 §4` defines required `instanceId: string` and generalized `(instanceId, providerId)` auth commands. | Changed `CompanionProviderStatus.instanceId` to required `readonly instanceId: string` (updated 3 legacy fixtures in `companion/test/codex-threads-and-auth.test.ts`), and generalized `ShellIpc` slots (`configureProvider`, `authLogin`, `authLogout`) to accept `(instanceId, providerId)`. | **FIXED** |
| `Standards-(a)-2` | `providerAlertSummary` (`plugin/AvatarLoader.js`) and `CompanionSettingsView.qml` fell back to `.toUpperCase()` (rendering `CLAUDEAGENT`). | `ADR-0006 §7` requires human-readable provider/profile formatting (`Claude`, `Codex`). | Switched both sites to `p.label` / `formatProviderName(providerId)` and verified `"Codex"` + `"Claude"` alert formatting in `tests/fixtures/dual_surface_smoke.qml`. | **FIXED** |
| `Standards-(a)-3` | UI uses `"Chats"` / `"+ New Chat"` while internal props use `"Thread"` / `"Subject"`. | `CONTEXT.md` & `docs/agents/domain.md` (`"Chat"` is user-facing surface copy for `Agent Thread`, distinct from rejected `"Task"`). | Minor UI copy choice matching issue `#65` prompt (`Chats` tab, `+ New Chat`, `Back to Chats`). | **DISPUTED (UI Copy Scope)** |
| `Standards-(b)-1` | `providerAlertKind` (`plugin/AvatarLoader.js`) checked speculative `quotaStatus`, `"rate-limited"`, `"exhausted"`, and `rateLimited`. | Fowler baseline: Speculative Generality. | Removed speculative branches so `providerAlertKind` checks canonical `status` (`"rate_limited"`, `"unauthenticated"`, `"error"`), and updated `dual_surface_smoke.qml` Test 5 to use canonical `status: "rate_limited"`. | **FIXED** |
| `Standards-(b)-2` | `CompanionTrayContent.qml` `selectTab` duplicated `resolveEffectiveTab` logic; `t3EngineAdapter.ts` `configureProvider` repeated `resolveProviderInstanceId` inline. | Fowler baseline: Duplicated Code. | Simplified `selectTab` to delegate directly to `Helpers.resolveEffectiveTab(root.detached, tabName)` and reused `resolveProviderInstanceId(input)` in `configureProvider`. | **FIXED** |
| `Standards-(b)-3` | `plugin/AvatarLoader.js` mixes avatar pack validation with status/provider/tab helpers. | Fowler baseline: Mysterious Name / Divergent Change. | `.pragma library` already documents combined helper role; splitting into multiple files would add churn across 8 QML imports with no functional gain in `#65`. | **DISPUTED (Low ROI Churn)** |
| `Standards-(b)-4` | `CompanionTrayContent.qml` `selectSubject`, `clearSelectedSubject`, and `openSettings` relay signals onward. | Fowler baseline: Middle Man. | Maintains standalone testability fallback (`_localTab` / `_localSelectedSubjectId`) when `CompanionTrayContent` is instantiated without `CompanionWidget`. | **DISPUTED (Standalone Testability)** |

### Spec Axis (6 findings)

| ID | Claim / Location | Originating Scope / Evidence | Resolution Path | Status |
| --- | --- | --- | --- | --- |
| `Spec-(a)-1` | Persisted `externalToolOverrides` have no launcher consumer yet. | Open sibling Issue `#60` owns external diff/terminal/editor launchers. | Preserved persisted settings cleanly in `#65`; consumer remains scoped to `#60`. | **DISPUTED (Sibling Scope `#60`)** |
| `Spec-(a)-2` | Spec Subagent could not run commands to verify smoke pass status. | Parent runtime runs `npm run typecheck && npm test` directly after edits. | Re-run and record full verification summary after Round 4 fixes. | **VERIFIED IN PARENT** |
| `Spec-(b)-1` | `companion/` CLI/admin generalization (`--instance-id`, `--provider-id`, `mapServerProvidersToCompanionStatuses`). | Accepted `ADR-0006 §4` contract requirement. | Retain ADR-0006 contract alignment. | **DISPUTED (ADR-0006)** |
| `Spec-(b)-2` | `CompanionSubjectBadges.qml` provider/profile badge. | Accepted `ADR-0006 §7` UX requirement. | Retain `Codex (Main)` / `Claude (Work)` badge. | **DISPUTED (ADR-0006)** |
| `Spec-(c)-1` | `CompanionTrayContent.qml` hero title `Text` set `elide: Text.ElideRight` inside a `Row` without an explicit bounded width. | Confirmed QML layout bug: long avatar name would fail to elide and push `CompanionConnectionBadge` out of the header. | Bound hero title `width` to `Math.min(implicitWidth, Math.max(0, heroTitleRow.width - heroConnBadge.width - heroTitleRow.spacing))`. | **FIXED** |
| `Spec-(c)-2` | `CompanionSettingsView.qml` hid `Sign Out` when `status === "error"`, and `providerAlertSummary` used raw `providerId.toUpperCase()` while ignoring `provider.label`. | Confirmed UX defects on `error` state cards and alert banner text. | Added `canSignIn` / `canSignOut` so `error` preserves both `Sign In` and `Sign Out` (with wrapping `Flow`), switched alert banner to `p.label` / `formatProviderName`, and verified both in `dual_surface_smoke.qml`. | **FIXED** |

---

## Round 3 Resolution Ledger (`$code-review` on `452e778` → Working Tree)

### Standards Axis

| ID | Claim / Location | Evidence / Standard | Resolution Path | Status |
| --- | --- | --- | --- | --- |
| `Standards-(a)-1` | `fetchProviderStatus` (`companion/src/t3EngineAdapter.ts`) only looked up `driver === "codex"`, dropping non-Codex providers and extra account instances. | `ADR-0006 §4` requires `CompanionProviderStatus` to mirror all T3 `server.getConfig` provider instances. | Extracted `mapServerProvidersToCompanionStatuses` projecting all `config.providers` entries with per-instance `setupMode`/`authMethod` (retaining empty/error fallback) and exported/tested it in `companion/test/codex-threads-and-auth.test.ts`. | **FIXED** |
| `Standards-(b)-1` | `import "AvatarLoader.js" as Loader` shadowed QtQuick's built-in `Loader` type (used in `CompanionWidget.qml` `Loader { id: petLoader }`). | Fowler baseline / QML clarity: Mysterious/shadowed name. | Renamed `import "AvatarLoader.js" as Loader` to `as Helpers` across all 8 QML files (`CompanionAttentionSection.qml`, `CompanionAvatar.qml`, `CompanionChatDetailView.qml`, `CompanionChatsView.qml`, `CompanionSettingsView.qml`, `CompanionSubjectBadges.qml`, `CompanionTrayContent.qml`, `CompanionWidget.qml`). | **FIXED** |
| `Standards-(b)-2` | `CompanionAttentionSection.qml` duplicated the 5-argument `answerSubject(...)` call between choice buttons and freeform submission. | Fowler baseline: Duplicated Code. | Extracted `attnCard.submitAnswer(value)` in `plugin/CompanionAttentionSection.qml`. | **FIXED** |
| `Standards-(b)-3` | `companion/src/cli.ts` (`runDaemon`) and `companion/src/t3EngineAdapter.ts` (`authStart`/`authCancel`/`authLogout`) repeated `(providerId, instanceId)` decoding and status refresh logic. | Fowler baseline: Duplicated Code. | Extracted `decodeProviderAdminTarget` in `companion/src/cli.ts` and `resolveProviderInstanceId` / `refreshProviderStatus` in `companion/src/t3EngineAdapter.ts`. | **FIXED** |
| `Standards-(b)-4` | Unused `clearOnSubmit` property/branch on `plugin/CompanionTextInput.qml`. | Fowler baseline: Speculative Generality. | Deleted unused `clearOnSubmit` property and dead clear branch in `plugin/CompanionTextInput.qml`. | **FIXED** |
| `Standards-(b)-5` | `dockOnly` prop in `plugin/CompanionSurfaceToggleButton.qml` vs `CompanionTrayContent.qml` pass-throughs / `ShellIpc` flat args. | Fowler baseline: Speculative Generality / Middle Man / Data Clumps. | `dockOnly` guarantees idempotent `dock()` vs double-click toggle in detached detail view; `_localTab`/`_localSelectedSubjectId` preserve standalone QML component testability; `ShellIpc` flat typed signatures are required by Quickshell IPC. | **DISPUTED** |

### Spec Axis

| ID | Claim / Location | Originating Scope / Evidence | Resolution Path | Status |
| --- | --- | --- | --- | --- |
| `Spec-(c)-1` | `CompanionSettingsView.qml` hid `Sign Out` and showed `Sign In` whenever `modelData.status !== "ready"`, misclassifying `rate_limited` authenticated providers. | Confirmed logic bug in `CompanionSettingsView.qml` provider card actions. | Added `provCard.isAuthenticated` (`status === "ready" || status === "rate_limited"`), bound `Sign Out` to `isAuthenticated` and `Sign In` to `!isAuthenticated`, and added smoke assertions in `tests/fixtures/dual_surface_smoke.qml`. | **FIXED** |
| `Spec-(c)-2` | `CompanionTextInput.qml` emitted `submitted` twice on Return when `syncExternalText: true` (`onAccepted` + Qt's automatic `onEditingFinished`) and re-submitted unchanged text on focus loss. | Confirmed Qt `TextInput` signal ordering bug for tool override fields. | Added `_ignoreNextEditingFinished` suppression in `onAccepted` and guarded `onEditingFinished` with `input.text !== root.externalText`; added regression check in `tests/fixtures/dual_surface_smoke.qml`. | **FIXED** |
| `Spec-(c)-3` | `fetchProviderStatus` omitted non-Codex providers from Settings/alert projection. | `ADR-0006 §4` / multi-provider presentation. | Fixed alongside `Standards-(a)-1` via `mapServerProvidersToCompanionStatuses`. | **FIXED** |
| `Spec-(a)/(c)-scope` | Static `AVATAR STUDIO` card (`#69`), 1-line conversation summary (`#56`), external tool launcher consumer (`#60`). | Open sibling issues `#69`, `#56`, `#60`. | Intentionally out of scope for `#65`. | **DISPUTED (Sibling Scope)** |

---

## Round 2 Resolution Ledger (`$code-review` on `452e778...3b031c9`)

### Standards Axis (6 findings)

| ID | Claim / Location | Evidence / Standard | Resolution Path | Status |
| --- | --- | --- | --- | --- |
| `Standards-(a)-1` | `CompanionProviderStatus` (`companion/src/types.ts`) & `fetchProviderStatus` (`companion/src/t3EngineAdapter.ts`) missing `instanceId`, `label`, `rateLimitResetAt`, `"rate_limited"`, and `"oauth" \| "api_key"`. | `ADR-0006 §4` explicitly defines those fields/unions on `CompanionProviderStatus`. | Extended `CompanionProviderStatus` in `companion/src/types.ts`, populated `instanceId`, `label`, `rateLimitResetAt`, and `"rate_limited"` in `fetchProviderStatus`, and added Vitest coverage in `companion/test/codex-threads-and-auth.test.ts` (keeping `instanceId?: string` optional to preserve fixture compatibility). | **FIXED** |
| `Standards-(a)-2` | `CompanionSubjectBadges.qml` rendered `CODEX:main` instead of `"Codex (Main)"` / `"Claude (Work)"`. | `ADR-0006 §7` requires human-readable provider/profile badges (`Claude (Work)`, `Codex (Personal)`). | Added `capitalizeWord`, `formatProviderName`, and `formatProviderBadge` in `plugin/AvatarLoader.js`, wired into `plugin/CompanionSubjectBadges.qml`, and updated `tests/fixtures/dual_surface_smoke.qml` assertion (`"Codex (Main)"`). | **FIXED** |
| `Standards-(b)-3` | Duplicated inline `Rectangle + TextInput + placeholder Text` across 4 QML files and repeated 3-branch provider tone ternary in `CompanionSettingsView.qml`. | Fowler baseline: Duplicated Code. | Extracted `plugin/CompanionTextInput.qml` across `CompanionChatsView.qml`, `CompanionPromptComposer.qml`, `CompanionAttentionSection.qml`, and `CompanionSettingsView.qml`; extracted `isReady` and `statusToneColor` on `provCard` in `CompanionSettingsView.qml`. | **FIXED** |
| `Standards-(b)-4` | `ShellIpc` and QML callbacks pass flat positional arguments (`providerId`, `instanceId`, `setupMode`). | Fowler baseline: Data Clumps. | Quickshell `ShellIpc` exposes CLI-invokable flat typed arguments; bundling into an object breaks Quickshell IPC invocation. | **DISPUTED** |
| `Standards-(b)-5` | `CompanionTrayContent.qml` maintains `_localTab` / `_localSelectedSubjectId` pass-throughs. | Fowler baseline: Middle Man. | Preserves standalone component testability when rendered without a full `CompanionWidget` controller. | **DISPUTED** |
| `Standards-(b)-6` | Coordinated edits span `companion/` and `plugin/`. | Fowler baseline: Shotgun Surgery. | Expected cross-boundary contract updates between headless companion daemon and QML UI per `ADR-0005`/`ADR-0006`. | **DISPUTED** |

### Spec Axis (7 findings)

| ID | Claim / Location | Originating Scope / Evidence | Resolution Path | Status |
| --- | --- | --- | --- | --- |
| `Spec-(a)-1` | `AVATAR STUDIO` panel in `CompanionAvatarsView.qml` shows placeholder info rather than an interactive avatar generator. | Sibling Issue `#69` (`OPEN`) owns Agent Avatar Studio (`+ Generate New Tomigarchy`); `#65` moves the existing selector/studio view into the `Avatars` tab. | Keep current static studio card in `#65`; interactive generation stays scoped to `#69`. | **DISPUTED (Sibling Scope `#69`)** |
| `Spec-(b)-1` | `companion/` generalized `ProviderAdminCommand` (`providerId` / `instanceId`). | Required directly by accepted `ADR-0006 §4`. | Retain generalization. | **DISPUTED (ADR-0006)** |
| `Spec-(b)-2` | Provider/profile badge in `CompanionSubjectBadges.qml` + Detached `Connected`/`Offline` badge & close button. | Required by `ADR-0006 §7` and detached HUD UX. | Retain. | **DISPUTED (ADR-0006 / HUD UX)** |
| `Spec-(c)-1a` | `CompanionChatDetailView.qml` header spacer subtracted `detachedRightActions.width` even when `!root.detached`. | Confirmed QML layout math left excess gap in docked conversation header. | Gated `detachedRightActions.width + Commons.Style.space(8)` subtraction on `root.detached` in `plugin/CompanionChatDetailView.qml`. | **FIXED** |
| `Spec-(c)-1b` | `CONVERSATION` card renders 1-line subject summary rather than full markdown message history. | Sibling Issue `#56` (`OPEN`) owns markdown conversation view and on-demand message history loading. | Keep 1-line summary in `#65`; rich conversation history stays scoped to `#56`. | **DISPUTED (Sibling Scope `#56`)** |
| `Spec-(c)-2a` | Tool override `TextInput` (`CompanionSettingsView.qml`) assigned `text:` directly, breaking live reload sync once edited by the user. | Confirmed QML binding breakage on manual input followed by external `settings.json` update. | Replaced inline `TextInput` with `CompanionTextInput` (`syncExternalText: true`, syncing `externalText` whenever `!input.activeFocus`) and added edit + reload regression check in `tests/fixtures/dual_surface_smoke.qml`. | **FIXED** |
| `Spec-(c)-2b` | Persisted external tool overrides (`terminalCommand`, `editorCommand`, `fileManagerCommand`, `diffCommand`) have no launcher consumer yet. | Sibling Issue `#60` (`OPEN`) owns external artifact/diff/terminal launchers consuming those overrides. | Keep persisted override settings cleanly in `#65`; launcher consumer stays scoped to `#60`. | **DISPUTED (Sibling Scope `#60`)** |

---

## Round 1 Historical Ledger (`210cec0..a7a7543`, committed prior to `3b031c9`)

- `Spec-(c)-2` (Round 1): QML `+ New Chat` two-way binding break -> **FIXED** in `a7a7543`.
- `Spec-(c)-1` (Round 1): `instanceId` pass-through in auth admin commands -> **FIXED** in `a7a7543` (`providerId` generalized in `3b031c9`).
- `Spec-(b)-1,2` / `Standards-3` (Round 1): Dead `petLocked` and `openAvatarsTab()` removed -> **FIXED** in `a7a7543`.
- `Spec-(a)-2` (Round 1): Non-token pixel literals replaced with `Commons.Style.space(...)` -> **FIXED** in `a7a7543`.
- `Spec-(a)-1` (Round 1): Opt-in attention chime playback + `requestId` deduplication -> **FIXED** in `a7a7543`.
- `Standards-2` (Round 1): Extracted `filterLiveAttention`, `CompanionConnectionBadge.qml`, `CompanionCloseButton.qml`, `CompanionSubjectHeader.qml` -> **FIXED** in `a7a7543`.

---

## Verification Summary (Current Working Tree on `3b031c9`)

- `npm run typecheck`: **PASSED** (`@tomigarchy/companion` + `vendor/t3code`)
- Vitest (`@tomigarchy/companion`): **PASSED** (`7` test files, `49` tests passed)
- Python `unittest` (`tests/`): **PASSED** (`14` tests passed in `0.266s`)
- `./tests/test_omarchy_plugin.sh`: **PASSED** (`18` QML files, `0` hardcoded RGB literals, `COMPANION PLUGIN DUAL-SURFACE SMOKE PASS`, `settings.json` mode `600`, `Codex (Main)` badge, `"Codex"` / `"Claude"` alert banner labels, `rate_limited` `Sign Out` + `error` `Sign In`/`Sign Out` visibility, & duplicate `editingFinished` suppression verified)
- `./tests/test_packaging_and_service.sh`: **PASSED**
- `./tests/test_live_smoke.sh`: **PASSED**
- `git diff -- vendor/t3code`: `0` bytes (`vendor/t3code/` untouched)
