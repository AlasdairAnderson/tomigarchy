# Issue #65 — renewed behavioral verification

**Verdict: INCOMPLETE — reviewed working tree, uncommitted.** No product failure was reproduced in this attempt. V65-1's two original failure scenarios now pass, and the runtime presentation checks pass. Required desktop interaction remains unverified because native desktop-control APIs are disabled; the two-display interaction also remains blocked in a one-display session. Passing automated checks do not close those behavioral gaps.

## Candidate and scope

- Ticket: [#65](https://github.com/AlasdairAnderson/tomigarchy/issues/65), parent [#64](https://github.com/AlasdairAnderson/tomigarchy/issues/64). Refetched full bodies/comments: [ticket](renewed-2026-11-20/issue-65.json), [parent](renewed-2026-11-20/issue-64.json). Repository instructions, domain/ADR context, previous verification, and Round 8 resolution handoff were read.
- Repository `AlasdairAnderson/tomigarchy`, branch `t3/8969fb9f`; HEAD `3b031c9abb55855fff648f802d1140d749c9d757` plus existing implementation changes. Original review base: `452e77861513434197c0d8592217a3bb874e83b5`.
- Exact [candidate patch](renewed-2026-11-20/candidate.patch) SHA256: `7c018858864ecd458db523e88f5290654218ef8d1614913d93d0aa7bee388022`. Includes four untracked code/test files. It matches the Round 8 candidate reviewed in the preceding Standards/Spec review, which reported no findings. [Identity record](renewed-2026-11-20/candidate.json).
- Runtime provenance: source loaded/copied directly from this working tree into isolated managed-engine and Quickshell fixtures, not an older installed plugin. Verification date: 2026-11-20 UTC, starting around 07:17. Linux/Wayland, one exposed display, Quickshell 0.3.2 revision `2b4501a282689792b62e94f3fb30d8f512324fe6`; Omarchy Commons/Ui from `/usr/share/omarchy/shell`. Node 26.13.0 and pnpm 12.14.0 selected per command via mise. No system config changes or dependency installs.
- Scope is local behavioral acceptance, not formal completion, release/deployment approval, issue closure or PR merge testing. The repository does not adopt a formal collector gate.

## Independently observed acceptance matrix

**QML harness** below means actual current Qt/Quickshell components were instantiated and their actions/signals and visible properties exercised programmatically. It is useful presentation evidence, but does not establish physical pointer targeting, keyboard entry, focus, pixel appearance or the complete native desktop journey. Those remain explicitly blocked under UI-J1.

| ID / source | Expected behavior and journey | Method / observed result | Evidence | Status |
| --- | --- | --- | --- | --- |
| AC1 / #65 AC1 | Docked Chats defaults correctly; three tabs separate avatar/provider controls from Chats | QML harness checks visible tabs/default view, invokes Avatars/Settings/Chats actions and checks corresponding views | [Presentation log](renewed-2026-11-20/presentation.log), [executed fixture](renewed-2026-11-20/presentation-probe.qml) | PASS at component boundary; UI-J1 remains blocked |
| AC2a / #65 AC2 | Detached operational header/Chats omit Avatars and Settings; Dock/New Chat remain available | QML harness detaches, checks hidden tabs and operational header, attempts forbidden tab selection and tests drawer round trips | Same presentation log/fixture | PASS at component boundary |
| AC2b / #65 detached monitor header | Monitor switcher is hidden on one screen and cycles screen selection with multiple outputs | Actual Quickshell inventory reports one output; hidden control assertion passes. Multi-output click branch cannot execute | `VERIFY SCREEN COUNT 1`; `MULTIMONITOR CLICK BLOCKED` | One-screen PASS; multi-screen **BLOCKED** |
| AC3a / #65 AC3 | Healthy snapshots hide provider alert; unauthenticated/error/rate_limited snapshots show it; alert opens Settings | QML harness cycles provider snapshots, invokes alert click from detached mode, observes docking and Settings | Presentation log/fixture | PASS at component boundary |
| AC3b / #65 AC3; ADR-0006 §6 | Provider/quota changes after startup propagate without an admin request/restart | Original controlled quota scenario now passes: ready→exhausted projects rate_limited. Original real-engine scenario now passes: independent engine stream and companion both expose the updated provider label | [Runtime summary](renewed-2026-11-20/runtime-summary.log), [quota result](renewed-2026-11-20/live-quota.log), [unaltered engine-stream result](renewed-2026-11-20/provider-wire.log) | **PASS — V65-1 no longer reproduces** |
| AC4 / #65 AC4 | A selected chat replaces the list with one conversation pane; Back returns on both surfaces | QML harness invokes chat-card and Back actions in docked and detached states, checks selection/pane visibility | Presentation log | PASS at component boundary |
| AC5a / #65 AC5 | No RGB literals remain in presentation QML | Scanner runs against candidate plugin copy: 18 QML files, zero literals | Presentation log | PASS |
| AC5b / #65 AC5 | Existing presentation instances respond to live Commons colors/spacing | Change real accent/urgent/background/spacing singleton properties in isolated Quickshell process, inspect connection/unread components without recreating them, restore values | `VERIFY THEME PROPAGATION PASS` in presentation log | PASS for token propagation; theme-file switching/native appearance under UI-J1 not exercised |
| AC6 / #65 AC6 | Headless Wayland plugin smoke succeeds | Standard smoke plus theme, monitor-visibility and reload probes run to completion | Presentation runner exit 0; `SMOKE PASS (VERIFICATION EXTENDED)` | PASS |
| BODY1 / #65 Settings | Chime opt-in and developer-tool fields persist and reload privately | Harness toggles/edits settings, reads actual settings.json and mode 0600, creates a new widget, waits for reload and checks soundEnabled/terminal/diff | `VERIFY SETTINGS RELOAD PASS`; persisted read-back in presentation log | PASS at component/persistence boundary; physical typing and audible output not established |
| BODY2 / #65 Avatars | Avatar selector/studio view is placed in the docked-only Avatars tab | Tab/gallery visibility assertions run in harness; no interactive generation claim | Presentation log | PASS for allocated #65 view placement |
| UI-J1 / verification skill's required UI method | Real pointer/keyboard journey on the running native candidate: navigate tabs, select/back, detach/dock, edit/save/reload | No native desktop-control tool is enabled. Browser preview tools cannot drive this native QML surface. Alternative QML harness ran, with limits above | Tool capability assessment; see gaps below | **BLOCKED** |
| SCOPE / prior reviewed decomposition | Transcript/history/drafts, launcher consumers and interactive avatar builder | #56, #60/#67 and #69 own those implementations; reviewed resolution dispositions preserve that boundary | Governing scope in resolution report | N/A |

## What the runtime probes establish

Ran independently on this reviewed candidate:

```bash
mise exec node@26.13.0 pnpm@12.14.0 -- python3 .scratch/verification/issue-65/renewed-2026-11-20/run-runtime-probes.py
python3 .scratch/verification/issue-65/renewed-2026-11-20/run-presentation-probe.py
```

Both commands exit 0. The first runner temporarily places the saved probes under `companion/test` so the existing runtime/test toolchain can load them, then removes them in `finally`.

- The quota scenario retains the real engine, transport and companion but supplies controlled provider quota records at the RPC client boundary. It offers a providerStatuses event after startup, with no companion admin action. The assertion now observes `rate_limited`. This tests runtime delivery/projection, not real Claude quota acquisition or receipt from an exhausted external account.
- The complementary real-engine scenario does **not replace any RPC requests, responses or streams**. It seeds an isolated disabled provider, starts the runtime, independently observes upstream `subscribeServerConfig`, changes its saved engine label from `Before update` to `After update`, and checks the companion read-back agrees with the emitted engine record. The formerly failing assertion passes.
- The presentation runner copies the candidate plugin into an isolated fixture and uses real Omarchy singleton bindings. It also reads persisted settings and checks them after widget recreation. Its programmatic Qt actions do not substitute for the missing native input journey.

## Supporting automated checks — separate from the behavioral verdict

README's **Verification & Test Suite** section explicitly asks for repository tests, typecheck, live smoke and vendor integrity. These checks were freshly executed here; they are not inferred from the previous implementer's summary.

| Check | Command / result | Evidence |
| --- | --- | --- |
| Full repository suite | `mise exec node@26.13.0 pnpm@12.14.0 -- npm test`: exit 0. 10 companion files / 51 tests; 14 Python tests; plugin smoke; packaging/systemd/lifecycle; live end-to-end smoke | [Full log](renewed-2026-11-20/tests.log) |
| Typecheck | `mise exec node@26.13.0 pnpm@12.14.0 -- npm run typecheck`: exit 0, companion and upstream workspace | [Log](renewed-2026-11-20/typecheck.log) |
| Live smoke | Covered by the same `./tests/test_live_smoke.sh` invocation inside `npm test`; ends `All Live Smoke Tests PASSED` | Full log |
| Vendor / patch integrity | Vendor diff from original base empty; `git diff --check` exit 0; final implementation patch unchanged | Candidate record and final status |

The suite includes the real CLI/recording-socket identity test, daemon profile-preservation/external-settings projection test, and quota stream recovery/exhaustion/reset-expiry test. Those supporting tests pass, including reset expiry without another event. They do not exercise physical native input or a two-output session.

Logs retain isolated-Hyprland/overlapping-handler warnings during fixture reload, informational upstream schema suggestions, and an npm update notice. No new product error was established from those diagnostics. Historical external-engine disconnect-test intermittency is preserved in prior reports; this run passes that test, but does not demonstrate that its historical cause was repaired. No PR/merge-gate status or deployment readiness is asserted.

## Findings and unblock actions

**No confirmed product failure in this attempt.** V65-1's failed evidence remains in the prior verification artifacts, and its passing replacement evidence is saved separately under `renewed-2026-11-20`.

1. **UI-J1 — native interaction BLOCKED.** The [verify-implementation skill](/home/kingbooty/.agents/skills/verify-implementation/SKILL.md) requires: “use the host's prescribed browser/computer or device tools to interact with the running candidate.” Native computer APIs are disabled in this session; available preview/browser controls cannot operate the native plugin. This is a tool limitation, not a skill requirement to ask permission or change scope. Unblock by providing a desktop-control-capable session for this candidate, or a witnessed manual run of the native journey: click Chats/Avatars/Settings; select a chat and Back; detach/dock; enter an override; toggle chime; reopen/reload and confirm persistence; inspect actual rendering/focus and live theme change. Retain the source candidate hash when launching it—an older installed plugin is insufficient.
2. **AC2b — two-display interaction BLOCKED.** Expose at least two outputs in the verification Wayland session/compositor; do not assume code inspection establishes the click path. Then run:

```bash
python3 .scratch/verification/issue-65/renewed-2026-11-20/run-presentation-probe.py
```

Expected additional evidence: `VERIFY MULTIMONITOR CLICK PASS`, a changed target screen, and the native interaction checks above. The one-screen hidden-control path already passed.

No code change, new review or repeated CI pipeline is needed merely to close these environment gaps. If the missing journeys expose a defect, route that finding through resolution, affected-code review and renewed verification.

## Cleanup and final state

Temporary probe files were removed, managed runtimes disposed, isolated directories cleaned up, and no test processes remain. Existing services, desktop configuration, credentials and implementation files were preserved. Only scratch evidence/report files were written. [Final status](renewed-2026-11-20/final-status.txt).

The previous failed verification report is preserved at [prior-report.md](renewed-2026-11-20/prior-report.md); its original candidate/evidence remain under `current`. It is historical, not the current verdict. The current verdict is **INCOMPLETE**, with the backend failure resolved and two explicit behavioral evidence gaps remaining. Verification did not close/comment on tickets, commit, push, merge, deploy or invoke another review.
