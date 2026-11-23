# Verification Report — Issue #62

## 1. Verdict

**INCOMPLETE — working tree, uncommitted.** No failures observed. Every acceptance criterion that the sandbox can run end-to-end passed. Three behaviours were confirmed only by the Quickshell smoke harness, not by a live journey:

- detached off the focused monitor
- clicking a bubble to open its chat
- the audio chime

The reasons for each are listed under Gaps.

- Issue: [AlasdairAnderson/tomigarchy#62](https://github.com/AlasdairAnderson/tomigarchy/issues/62). Parent spec: #52.
- Scope: local behavioural acceptance of the reviewed working tree. Formal completion, PR or merge gates were not requested.

## 2. Candidate and environment

| Item | Value |
| --- | --- |
| Branch | `t3/implement-issue-62` |
| Base / HEAD | `f09ab7404f3b9e537170cf7e9a9ebeaf43fa7d33` |
| Working tree | Uncommitted changes in `plugin/AvatarLoader.js`, `CompanionAvatar.qml`, `CompanionPetWindow.qml`, `CompanionSettingsView.qml`, `CompanionWidget.qml`, `tests/test_omarchy_plugin.sh`. New files: `plugin/CompanionSpeechBubble.qml`, `tests/fixtures/speech_bubbles_62_smoke.qml` |
| Review state | Code-review pass 4 had 0 Spec findings and 1 trivial Standards nit (repeated `open_chat` literal in `buildBubbleChoices`, left as is) |
| Runtime | Verification Sandbox (`scripts/sandbox/tomigarchy-sandbox.sh run --with-daemon --with-shell`) running headless sway at 1920x1080 with a single output (`HEADLESS-1`). It ran a real `omarchy-shell`, a real companion daemon, the unpatched `vendor/t3code` engine and the fake `codex` shim. The plugin was installed from this working tree by the sandbox. |
| Verified at | 2026-11-23 ~19:11Z |

**Boundaries:**
- **Real:** the engine, daemon, snapshot, `omarchy-shell` plugin host, the Omarchy `notifications` IPC (`isDnd` / `setDnd`), layer-shell rendering and `grim` capture.
- **Mocked:** the provider (fake `codex` directives `[approve]`, `[question]`, `[fail]`, plain text). `notify-send` was intercepted by a shim in the sandbox `$SANDBOX_DIR/bin`, because the sandbox has no session D-Bus. The shim records the argv the plugin would send.
- **Unavailable:** a second monitor, Hyprland `focusedMonitor` (the sandbox uses sway), pointer input injection and audio output.

## 3. Acceptance matrix

| ID / source | Expected result | Scenario | Method | Evidence | Status |
| --- | --- | --- | --- | --- | --- |
| AC1 — detached + focused → bubbles | Attention, failed and completed events show as Speech Bubbles. No desktop notifications. | Detach. Start `[approve]`×2, `[question]`, `[fail]`, then a plain completed turn. | Live sandbox journey A, screenshot, `notify-send` shim count | [step-1-detached-overflow.png](/home/kingbooty/.t3/worktrees/tomigarchy/t3-73261d2c-7fd44a6a2531b0e9/.scratch/verification/issue-62/step-1-detached-overflow.png). Shim count stayed at **0** after all five events. | **PASS** |
| AC2a — docked → notify attention + failed | One desktop notification each for a new approval and a new failure | Dock. `[fail]`, then `[approve]`. | Live journey B, shim argv | [notify-send.log](/home/kingbooty/.t3/worktrees/tomigarchy/t3-73261d2c-7fd44a6a2531b0e9/.scratch/verification/issue-62/notify-send.log): `Tomigarchy · Failed: …` and `Tomigarchy · Approval: …` (count 1, then 2) | **PASS** |
| AC2b — docked → completed silent | No notification for a completed turn. Avatar/badge still updates. | Dock. Plain prompt completes. | Live journey B | Shim count unchanged at 2 | **PASS** |
| AC2c — detached off focused monitor → notify | Same routing as docked | Pet on monitor A, focus on monitor B | Smoke harness only (`focusedMonitorOverride`) | `speech_bubbles_62_smoke.qml` Test 3 | **PASS (harness only)** — see Gaps |
| AC3a — ≤3 bubbles + `+N` | 3 visible, overflow badge for the rest, ordered attention > failed | Four simultaneous events while detached | Live screenshot | Screenshot: three attention bubbles plus a `+1 more` badge. The failed bubble went to overflow, as the ordering requires. | **PASS** |
| AC3b — attention bubbles persist | Stay until resolved or dismissed | Unresolved approvals across several polls | Live screenshot + harness | Bubbles still present at capture time. Harness checks they persist past fade, are removed on resolution, and do not come back after dismissal. | **PASS** |
| AC3c — failed ~8s / completed ~4s fade with a completed animation | Ephemeral bubbles auto-fade. Completed turn fires the avatar one-shot. | Harness with shortened TTLs, plus defaults asserted (8000 / 4000 ms) | Smoke harness | Test 5. SPEC-2 / SPEC-2.1 regressions: the clip is preserved across the state change and resets afterwards. | **PASS (harness only)** — timing was not wall-clock measured live |
| AC4 — approval choices restricted | Only `Approve`, `Decline`, `Open chat`. Never `Approve for session`. | Engine offers `accept`, `acceptForSession` ("Approve for Chat"), `decline` | Live screenshot + snapshot read-back | The snapshot carries all three engine choices. The rendered bubbles show only the three allowed ones. | **PASS** |
| AC4b — 2–3 discrete answer options focusable | Options plus `Open chat` render inline and can take keyboard focus | `[question]` with ports 5432 / 8080 | Live screenshot + live IPC | Bubble shows `5432`, `8080`, `Open chat`. Live `omarchy-shell tomigarchy.companion focusBubbleChoices` returned `ok`. | **PASS** |
| AC5 — click opens chat | Clicking a bubble opens the card on that chat | Pointer click on the bubble | Smoke harness (MouseArea `clicked`) | Test 4: `overlayOpen` is true and the selected chat is set | **PASS (harness only)** — no pointer injection live |
| AC6a — DND suppresses notifications; avatar continues | No notifications while DND is on | `notifications setDnd on`, then `[approve]` and `[fail]` | Live journey C | `setDnd` returned `on`. Shim count stayed at 2. Bar badge kept incrementing. | **PASS** |
| AC6b — chime only for attention, only when DND is off, off by default | — | Harness with `TOMIGARCHY_DISABLE_AUDIO=1` (counter only) | Smoke harness | Tests 1–3 | **PASS (harness only)** — audio output not observable |
| AC7 — smoke tests pass | `npm run test:plugin` green | — | Automated | All 3 fixtures pass. The full `npm test` and `typecheck` passed earlier on this candidate. | **PASS** |

## 4. Findings

No product failures.

The first live attempt counted 0 docked notifications. This was **attributed to the harness, not the product**: the shim count was read 1.5 s after the event, but the plugin polls the snapshot every 3 s. With a 3.5 s settle the counts came out exactly as expected (1, 2, 2, 2). This is expected latency from the existing 3 s poll and is not a regression.

Observation, not in scope for #62: threads started through the CLI get the daemon default title "Companion thread", and that title appears in bubbles and notifications. The plugin only renders the engine-provided title. CONTEXT.md asks to avoid "companion" in UI copy, so this may be worth a separate ticket against the daemon's default title.

## 5. Gaps and next checks

1. **Off-focused-monitor routing (AC2c).** The sandbox exposes one output and uses sway, so `Hyprland.focusedMonitor` is unavailable. To unblock, run with a two-output headless Hyprland (`--compositor hyprland`, if the sandbox can provide two outputs). Then detach onto output A, focus output B, trigger `[approve]`, and expect one notify-send call and no bubble.
2. **Pointer click → open chat (AC5).** To unblock, use pointer injection in the sandbox (for example `wlrctl` or `ydotool` under the headless compositor), click the bubble body, then capture the overlay and expect the single-chat view for that subject.
3. **Audible chime (AC6b).** The audio path is deliberately disabled in tests. A live check would need PipeWire in the sandbox, or acceptance of harness counter evidence.

## 6. Cleanup and next step

- Sandbox runs were ephemeral (`run`), and the earlier `issue-62-verify` session was brought `down`. `sandbox list` shows nothing running. Superseded first-run screenshots were removed. Artifacts are kept in this directory and are not part of commits.
- **Merge note:** local `main` has moved to `7746418` (#85 / issue #61). That merge touches `CompanionWidget.qml`, `CompanionChatsView.qml`, `dual_surface_smoke.qml` and `test_omarchy_plugin.sh`, all of which overlap this change. Bringing in `main` will likely need conflict resolution. After that, re-run `npm run test:plugin` and this journey (`verify-journey.sh`) on the merged candidate.
- Review base for any further changes: `f09ab74`.
