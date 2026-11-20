# Issue #65 — autonomous native desktop verification

**VERIFIED — local behavioral checks on the final uncommitted working tree.** The formerly blocked native-input and multi-monitor journeys were completed in an isolated Hyprland desktop with two virtual Wayland outputs. A zero-width detach control was discovered, repaired and retested. That new one-line repair and its regression assertion still need affected-change code review; this verdict is behavioral evidence, not merge/release approval or independent review of the repair.

Revalidated 2026-11-20 at 21:22 UTC: the current implementation patch matches the native-tested candidate byte for byte, and issue #65 and parent #64 are unchanged. Existing native journeys and full test/typecheck results therefore remain applicable; this invocation did not rerun them or edit implementation files. [Revalidation record](autonomous-desktop/revalidation.json).

## Candidate and environment

- Scope/requirements: [#65](https://github.com/AlasdairAnderson/tomigarchy/issues/65), parent [#64](https://github.com/AlasdairAnderson/tomigarchy/issues/64), and the reviewed scope/ADR decisions in the resolution ledger. Rich history, launchers and interactive avatar generation remain sibling scope.
- HEAD `3b031c9abb55855fff648f802d1140d749c9d757`, branch `t3/8969fb9f`; original review base `452e77861513434197c0d8592217a3bb874e83b5`.
- Final [candidate patch](autonomous-desktop/candidate.patch) SHA256 `64d2d971ed6a884d21e4fa2dd7616386e324ec5a09dcb7742207acd3fb29e71a`. [Identity](autonomous-desktop/candidate.json). Compared with the previously reviewed candidate, only `CompanionSurfaceToggleButton.qml` sizing and its smoke assertion changed; the [incremental patch](autonomous-desktop/detach-fix.patch) records both.
- Verified 2026-11-20, approximately 19:22–19:35 UTC. Running plugin source was copied from the identified candidate; the repaired component was copied into the same isolated fixture and Quickshell reloaded it before the successful journeys.
- No ready VM, QEMU or libvirt installation was found. Instead, a separate Hyprland 0.56.2 compositor used its own HOME/XDG paths, IPC signature and Wayland socket. Two 1280×800 virtual outputs, `VERIFY-2` and `VERIFY-1`, were exposed to the actual candidate. They are real Wayland outputs as seen by Quickshell; this was not a mocked `screens.length` or a VM claim.
- Native input: a small client of the standard wlr virtual-pointer protocol sent pointer motion/button events to that compositor; `wtype` sent Wayland virtual-keyboard events. These traversed the compositor and Qt input/hit-testing paths. Verification IPC was read-only state/geometry inspection and fixture cleanup, not direct invocation of product click handlers. `grim` captured the rendered isolated outputs; screenshots were inspected.
- The candidate card was hosted in a verification window using its actual components. The actual detached pet/HUD and product KeyboardPanel also ran. Provider states were controlled fixture inputs, agent commands were recorded rather than sent, and audio was suppressed. No live account/credential mutation or LLM turn was required.

## Acceptance matrix — observed journeys

| ID / requirement | Actual journey and observed result | Evidence | Status |
| --- | --- | --- | --- |
| AC1 — docked three tabs/default Chats | Native pointer selects Avatars, Settings and Chats; default Chats excludes avatar/provider administration. Gallery, provider cards and fields render in their allocated tabs | [Native journey log](autonomous-desktop/native-journey.log), [avatars screenshot](autonomous-desktop/native-avatars.png), [settings screenshot](autonomous-desktop/native-settings.png) | PASS |
| AC2 — detached operational HUD | Native click on repaired detach target changes detached state and hides tabs. Native click on floating avatar opens actual HUD; Dock to Bar restores docked mode | [Action/read-back trace](autonomous-desktop/native-actions.jsonl), [actual pet HUD](autonomous-desktop/native-pet-hud.png), [final docked screenshot](autonomous-desktop/native-docked-final.png) | PASS |
| AC2b — multi-monitor switch | Native Screen click changes selected output; compositor layer inventory confirms `tomigarchy-pet` on selected output; output screenshot shows the pet | [Journey log](autonomous-desktop/native-journey.log), [layer read-back](autonomous-desktop/native-layers.json), [second-output screenshot](autonomous-desktop/native-second-output.png) | PASS — two virtual outputs |
| AC3 — provider banner/Settings routing | Healthy state hides banner. Injected error state shows it; native banner click while detached docks and opens the actual product Settings popup. Outside click on the other output dismisses that popup | Native trace/log, [actual Settings popup](autonomous-desktop/after-alert.png) | PASS for presentation journey |
| AC3b — live provider delivery | Earlier V65-1 fix and independently renewed controlled-quota/real-engine stream scenarios pass. Backend source is unchanged by the detach repair; final full suite reruns its stream/reset regressions | [Renewed provider probes](renewed-2026-11-20/runtime-summary.log), [final full suite](autonomous-desktop/final-tests.log) | PASS |
| AC4 — chat/back on both surfaces | Native card click selects a subject and opens one conversation; native Back returns. Repeated in detached mode and directly on the actual floating HUD | Native trace/log, [docked conversation](autonomous-desktop/native-conversation.png), [actual HUD conversation](autonomous-desktop/native-pet-conversation.png) | PASS |
| AC5 — live tokens/zero RGB literals | Native fixture token-control click changes rendered existing card accent/spacing. Existing independent token assertions and fresh full-suite all-file scanner pass | [Rendered token change](autonomous-desktop/native-theme.png), [final suite](autonomous-desktop/final-tests.log) | PASS for candidate bindings; global theme manager itself not changed/tested |
| AC6 — Wayland smoke | Updated smoke succeeds after failing on zero-sized detach target before the repair | [Before](autonomous-desktop/detach-baseline.log), [after](autonomous-desktop/detach-regression.log), final suite | PASS |
| Settings body requirement | Native pointer focuses Terminal; virtual keyboard enters `native-final-check` and Return. Native chime toggle works; native Reload recreates widget and both values survive. Saved settings read-back agrees | [Persisted JSON](autonomous-desktop/native-settings-readback.json), native trace/log | PASS; audible output intentionally suppressed |
| New Chat header | Native click opens drawer, another click closes it; screenshot/read-back agree | [Drawer screenshot](autonomous-desktop/native-new-chat.png), native log | PASS |
| UI-J1 — native input evidence gap | Actual Wayland pointer and keyboard events, rendered capture, state and persisted read-backs replaced prior signal-only evidence | [Native result](autonomous-desktop/native-result.json), trace and screenshots | PASS — earlier blocker closed |

## Defect discovered and resolved: V65-2

The detach control rendered with width 0 and was absent from pointer targets. `CompanionChatsView` clamps its width to `implicitWidth`, but `CompanionSurfaceToggleButton` supplied only a concrete `width` binding; the implicit width remained zero.

Preserved evidence: [initial rendering](autonomous-desktop/initial-headless.png), [original component](autonomous-desktop/CompanionSurfaceToggleButton.before.qml), and a new non-zero-pointer-target smoke assertion that **failed before the fix**. The repair changes the component's content-based size from `width` to `implicitWidth`, allowing callers to clamp it correctly. The assertion then passes, and native clicks now detach and dock both the host card and the actual pet HUD. The successful target was 114×22 in the docked fixture and 78×22 in detached mode.

This small correction was within the ongoing authorized finding resolution. No requirement changed. The repair remains uncommitted and requires review; no new review agent or tracker update was started automatically.

## Supporting automated results

- `mise exec node@26.13.0 pnpm@12.14.0 -- npm test`: **PASS**, exit 0 on the repaired candidate: 10 companion files / 51 tests, 14 Python tests, plugin/geometry checks, packaging/lifecycle and live end-to-end smoke. [Log](autonomous-desktop/final-tests.log).
- `mise exec node@26.13.0 pnpm@12.14.0 -- npm run typecheck`: **PASS**, companion and upstream workspace. [Log](autonomous-desktop/final-typecheck.log).
- `git diff --check`: PASS. Vendor seam unchanged. Earlier intermittent engine-disconnect failures remain historical; this run passing is not a claim that their underlying cause was specifically repaired.
- No PR/CI/merge readiness or deployment is asserted by these local results.

## Setup attempts and limits

The first pure-headless launch failed to initialize its rendering backend. A nested Wayland output initially had stalled frame delivery, so it was replaced with two headless outputs in the same isolated compositor. An initial screenshot attempt was terminated; later headless screenshots succeeded. Those setup failures were not classified as product bugs. Logs and scripts remain in [autonomous-desktop](autonomous-desktop/desktop-session.py).

The first native journey script tried to click fixture controls after provider-alert navigation opened the real product popup above them. It was corrected to dismiss the popup through a native outside click before continuing. The initial failed harness attempt is preserved at [native-journey-initial.log](autonomous-desktop/native-journey-initial.log); the final journey log ends `NATIVE JOURNEY PASS`.

Physical monitor hardware, an installed Omarchy bar, live provider authentication, actual LLM command execution and audible sound playback were not required or claimed by these fixture journeys. Display selection used two exposed outputs, not merely object mutation. Candidate theme bindings were exercised; the unmodified desktop theme service itself was outside the candidate change.

## Cleanup and next step

The fixture and compositor were shut down and their temporary HOME/runtime directories removed. Host output inventory still contains only the original `eDP-1`; no host display configuration, user bindings or production desktop files were changed. [Cleanup record](autonomous-desktop/cleanup.json).

The earlier [INCOMPLETE report](autonomous-desktop/prior-report.md) is superseded for the two environment gaps: native interaction and two-output selection have now been observed. Product behavior passes locally. Next: review the V65-2 one-line fix and its new regression; preserve these results as the behavioral evidence for the identified candidate. No human manual test is being handed back, and no commit/push/merge/deployment or issue closure was performed.
