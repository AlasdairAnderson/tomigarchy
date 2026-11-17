# Verification Report: Issue #53 (Mid-Turn Steering, Stop Capability & Tomigarchy / Chat UI Naming)

**Issue Reference**: [Issue #53: Mid-turn steering (steer vs queue), stop capability, and Tomigarchy / chat UI naming](https://github.com/AlasdairAnderson/tomigarchy/issues/53)  
**Parent Issue**: [Issue #52](https://github.com/AlasdairAnderson/tomigarchy/issues/52)  
**Pull Request**: [PR #76](https://github.com/AlasdairAnderson/tomigarchy/pull/76) (`t3/10b38940` vs base `origin/main` `452e77861513434197c0d8592217a3bb874e83b5`)  
**Specification & Architecture References**: [ADR-0007](docs/adr/0007-mid-turn-steering-stop-and-tomigarchy-vocabulary.md), [CONTEXT.md](CONTEXT.md), [Issue #53 Spec](https://github.com/AlasdairAnderson/tomigarchy/issues/53)  
**Candidate Revision**: Commit `1f98352d290e18218a3b96930400c90bc1d9f505` + uncommitted working-tree remediation and documentation updates (17 modified tracked files + untracked `docs/adr/0007-mid-turn-steering-stop-and-tomigarchy-vocabulary.md`)  
**Remote PR Head**: `1f98352d290e18218a3b96930400c90bc1d9f505` (`statusCheckRollup: []`; local fixes/docs not yet committed or pushed)  
**Vendor Seam**: `vendor/t3code/` 100% clean and unpatched (`git diff vendor/t3code` and `git status --short vendor/t3code` empty)  
**Environment**: Linux (Omarchy / Wayland), `quickshell`, pnpm/Node workspace (`@tomigarchy/companion`), isolated XDG sandboxes  
**Verification Timestamp**: 2026-11-17T05:56:45Z  
**Verdict**: **VERIFIED**

---

## 1. Candidate & Scope Summary

All verification checks below were executed directly against the final working-tree candidate (`1f98352` plus uncommitted fixes from `$resolve-findings` and `ADR-0007`/`CONTEXT.md` updates). No inherited implementer or prior-commit test runs are relied upon as acceptance evidence:

1. **Typecheck Gate (`npm run typecheck`)**: `vp run: 31/31 successful`, including `@tomigarchy/companion` (`effect-tsgo tsrs --noEmit`) with `0` diagnostics.
2. **Full Repository Suite (`npm test`, [npm-test.log](npm-test.log))**: Exited `0` across all 5 stages:
   - Vitest `@tomigarchy/companion`: `7/7` test files, `52/52` tests passed (`19.25s`).
   - Python daemon/state suite: `14/14` tests passed (`0.213s`).
   - Quickshell plugin smoke test (`./tests/test_omarchy_plugin.sh`): `PASSED` (`omarchy-plugin-validate` + live Wayland Quickshell dual-surface compilation & lifecycle).
   - Packaging & systemd lifecycle suite (`./tests/test_packaging_and_service.sh`): `PASSED`.
   - Live end-to-end smoke suite (`./tests/test_live_smoke.sh`): `PASSED` (real headless T3 engine + daemon socket + live UI/IPC assertions).
3. **Interactive Quickshell Wayland Probe ([quickshell-interactive-probe.log](quickshell-interactive-probe.log))**: Executed `CompanionTrayContent.qml`, `CompanionPetWindow.qml`, and `CompanionWidget.qml` under Wayland Quickshell with `QtTest` real `QKeyEvent` and pointer click simulation (`ISSUE 53 INTERACTIVE QUICKSHELL PROBE PASS`).
4. **Static Audit**: Verified zero user-facing `"companion"`, `"pet"`, `"thread"`, or `"session"` strings across UI labels and metadata, and verified `vendor/t3code/` remains completely unmodified.

---

## 2. Acceptance Matrix

| ID / Source | Observable Expected Result | Scenario / Inputs | Method | Evidence | Status |
|---|---|---|---|---|---|
| **AC-1a** (Issue #53 §1) | UI character & surfaces use **Tomigarchy**, **Docked Tomigarchy**, and **Detached Tomigarchy**, retiring `"companion"` and `"pet"` from user-facing copy. | Render `CompanionWidget.qml`, `CompanionTrayContent.qml`, `CompanionPetWindow.qml`; inspect manifest & starter avatar metadata. | Quickshell dual-surface smoke + interactive Wayland probe + `rg` audit | [dual_surface_smoke.qml](../../../tests/fixtures/dual_surface_smoke.qml#L44-L72) verifies `"Docked Tomigarchy"` / `"Detached Tomigarchy"` tooltips; [quickshell-interactive-probe.log](quickshell-interactive-probe.log#L11-L15) captures `"Tomigarchy Sentinel"` & `"Detached Tomigarchy"`; [omarchy-plugin.json](../../../omarchy-plugin.json#L4-L16) & [avatar.json](../../../plugin/avatars/starter/avatar.json#L9) updated (retaining technical ID/aliases `tomigarchy.companion`). | **PASS** |
| **AC-1b** (Issue #53 §1) | UI labels conversations as **chats** (`NEW CHAT`, `New Chat`, `WATCHED CHATS`, `No active or watched chats.`, `Approve for Chat`), retiring `"thread"` and `"session"` in UI copy while keeping `Thread` in domain/code. | Inspect rendered tray texts in Quickshell and TypeScript/QML source files. | Interactive Wayland Quickshell probe + `rg` audit | [quickshell-interactive-probe.log](quickshell-interactive-probe.log#L11) confirms rendered labels `"NEW CHAT"`, `"New Chat"`, `"WATCHED CHATS"`, `"No active or watched chats."`; [t3EngineAdapter.ts](../../../companion/src/t3EngineAdapter.ts#L334) maps `"Approve for Chat"`; domain types keep `Thread`/`agent-thread`. | **PASS** |
| **AC-2** (Issue #53 §2) | Managed running threads dynamically expose `stop` capability in `snapshot.subjects`; idle, historical, observed, and stale threads omit `stop`. | Transition subject `idle` → `running` → `idle`, plus live idle thread in engine smoke & live running thread in engine integration test. | Unit test + live engine integration + live socket smoke | [companion-aggregator.test.ts](../../../companion/test/companion-aggregator.test.ts#L316-L390) asserts `stop` added only on `running` & removed on `idle`; [companion.ts](../../../companion/src/companion.ts#L103-L132) (`normalizeCapabilities`) & [t3EngineAdapter.ts](../../../companion/src/t3EngineAdapter.ts#L369-L372) enforce `stop` only when `coverage === "managed" && execution === "running" && !disconnected`; [npm-test.log](npm-test.log#L351-L452) confirms idle `stop` rejection (`capability_unavailable`). | **PASS** |
| **AC-3a** (Issue #53 §2) | Stop button appears on running chats (`capabilities.includes("stop")`) and is hidden on idle chats; clicking **Stop** dispatches immediately without confirmation. | Render `CompanionTrayContent.qml` with `chat-running` (`capabilities: ["prompt", "stop"]`) and `chat-idle` (`capabilities: ["prompt"]`); click Stop `MouseArea`. | Interactive Wayland Quickshell probe + QML inspection | [CompanionTrayContent.qml](../../../plugin/CompanionTrayContent.qml#L714-L742) gates `stopBtn.visible` on `capabilities.indexOf("stop") !== -1` and invokes `root.submitStop(...)` directly on click; [quickshell-interactive-probe.log](quickshell-interactive-probe.log#L12-L13) records `visible=1 hidden=1` and immediate `{"fn":"stopSubject","subjectId":"env:agent-thread:codex:codex:chat-running"}`. | **PASS** |
| **AC-3b** (Issue #53 §2) | `stop` command via `ShellIpc`, daemon dispatch, or Unix socket invokes Engine `thread.stop` (`stopDelegatedTasks: true`), settles turn as `interrupted` (`unreadOutcome`), and returns single-frame errors on invalid `subjectId`. | Run `ShellIpc` check, invalid-`subjectId` live socket test, idle-thread socket rejection, and live headless Engine active-turn `stop` test. | Vitest socket & unit tests + live headless Engine integration + live smoke | [cli.ts](../../../companion/src/cli.ts#L334-L343) + [codex-threads-and-auth.test.ts](../../../companion/test/codex-threads-and-auth.test.ts) verify single error frame on invalid `subjectId`; [t3EngineAdapter.ts](../../../companion/src/t3EngineAdapter.ts#L1149-L1164) dispatches `thread.stop` with `stopDelegatedTasks: true`; [t3-engine-integration.test.ts](../../../companion/test/t3-engine-integration.test.ts#L622-L654) & [npm-test.log](npm-test.log#L345-L361) confirm `turn/interrupt` RPC, `execution: "idle"`, `stop` capability removed, and `unreadOutcome: { result: "interrupted", unread: true }`. | **PASS** |
| **AC-4a** (Issue #53 §3) | `prompt` accepts `deliveryMode?: "steer" \| "queue"`: running thread dispatches `steer_active` (default/`"steer"`) or `queue_after_active` (`"queue"`) without restarting active run; idle dispatches `start_immediately`. | Dispatch `steer`, `queue`, and default prompts against running/idle threads via CLI decoder, socket, and live T3 Engine. | Unit decoder tests + live socket smoke + live headless Engine integration | [t3EngineAdapter.ts](../../../companion/src/t3EngineAdapter.ts#L1119-L1147) selects `steer_active`, `queue_after_active`, or `start_immediately`; [t3-engine-integration.test.ts](../../../companion/test/t3-engine-integration.test.ts#L569-L621) confirms 1 `turn/start`, 1 `turn/steer` on live active turn, and `queue` held without starting a second turn; [smoke_question_verification.ts](../../../tests/smoke_question_verification.ts#L156-L176) verifies socket `steer`/`queue` dispatch. | **PASS** |
| **AC-4b** (Issue #53 §3) | Running chat prompt input binds `Enter` → `steer` and `Shift+Enter` → `queue`, shows `"Steer ↵"` / `"Queue ⇧↵"` affordances (and `"Send"` on idle), and preserves backward-compatible `ShellIpc.prompt` + `ShellIpc.promptWithMode`. | Send real `Qt.Key_Return` (`NoModifier` & `ShiftModifier`) and button clicks on running and idle cards under Wayland Quickshell; inspect `ShellIpc`. | Interactive Wayland Quickshell `QtTest` probe | [CompanionTrayContent.qml](../../../plugin/CompanionTrayContent.qml#L1112-L1190) & [CompanionWidget.qml](../../../plugin/CompanionWidget.qml#L89-L91); [quickshell-interactive-probe.log](quickshell-interactive-probe.log#L11-L15) confirms exact dispatched payloads (`steer` on `Enter` & `Steer ↵`, `queue` on `Shift+Enter` & `Queue ⇧↵`, `null` on idle `Enter` & `Send`) and `ShellIpc` method functions. | **PASS** |
| **AC-5** (Issue #53 §5 & Seam) | Workspace typechecks clean; deterministic daemon tests, live headless Engine integration tests, and Quickshell plugin smoke test pass; `vendor/t3code/` stays unpatched. | Run `npm run typecheck`, `npm test`, and `git diff vendor/t3code`. | Full workspace typecheck + 5-stage `npm test` + git seam check | `npm run typecheck` exited `0` (`31/31` tasks, `0` diagnostics); `npm test` exited `0` ([npm-test.log](npm-test.log#L363-L477): `7/7` Vitest / `52` tests, `14/14` Python, Quickshell, packaging, live smoke); `vendor/t3code/` diff empty. | **PASS** |
| **AC-6** (Repo Standards) | `CONTEXT.md` and `ADR-0007` accurately document `stop`, `steer`/`queue`, and UI-vs-domain vocabulary boundary. | Inspect `CONTEXT.md` and `docs/adr/0007-mid-turn-steering-stop-and-tomigarchy-vocabulary.md`. | Documentation inspection | [ADR-0007](../../../docs/adr/0007-mid-turn-steering-stop-and-tomigarchy-vocabulary.md) and [CONTEXT.md](../../../CONTEXT.md#L1-L78) align cleanly with implemented contracts. | **PASS** |

---

## 3. Empirical Command & Fixture Notes

- **Workspace Typecheck (`npm run typecheck`)**: Exited `0`, `vp run: 31/31 successful` (`@tomigarchy/companion`: `effect-tsgo tsrs --noEmit`, `0` diagnostics).
- **Full Test Suite (`npm test`, [npm-test.log](npm-test.log))**: Exited `0`:
  - `pnpm --dir vendor/t3code --filter @tomigarchy/companion run test`: `Test Files  7 passed (7)`, `Tests  52 passed (52)`.
  - `python3 -m unittest discover -s tests -v`: `Ran 14 tests in 0.213s — OK`.
  - `./tests/test_omarchy_plugin.sh`: `Manifest valid` + `COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (REPEATABLE LOAD/UNLOAD VERIFIED)` (`0` QML errors).
  - `./tests/test_packaging_and_service.sh`: `All Packaging, Systemd, and Lifecycle Tests PASSED`.
  - `./tests/test_live_smoke.sh`: `All Live Smoke Tests PASSED`.
- **Interactive Quickshell Wayland Probe ([quickshell-interactive-probe.log](quickshell-interactive-probe.log))**: Exited `0`, logged `ISSUE 53 INTERACTIVE QUICKSHELL PROBE PASS`.
- **Explicit Mock / Boundary Disclosures**:
  1. **Mock `codex` app-server binary in [t3-engine-integration.test.ts](../../../companion/test/t3-engine-integration.test.ts)**: Exercises the real T3 Code Engine SQLite store, V2 `Orchestrator`, `EffectWorker`, and `orchestration.subscribeShell` / `orchestration.dispatchCommand` RPC boundary against an offline stub Codex process (`mockCodexScript`) rather than live OpenAI network credentials.
  2. **Mock QML controller spy in [quickshell-interactive-probe.log](quickshell-interactive-probe.log)**: Exercises real `CompanionTrayContent.qml`, `CompanionPetWindow.qml`, and `CompanionWidget.qml` rendering, `QtTest` real keyboard/mouse events, and `ShellIpc` signatures under Wayland; end-to-end socket command delivery from CLI/socket to the live T3 Engine is separately covered by `tests/test_live_smoke.sh`.
  3. **`stopDelegatedTasks: true` propagation**: Verified at the T3 Engine command call site ([t3EngineAdapter.ts:1156](../../../companion/src/t3EngineAdapter.ts#L1156)) and exercised end-to-end on a live running turn against the T3 Orchestrator in [t3-engine-integration.test.ts](../../../companion/test/t3-engine-integration.test.ts#L622-L654); no isolated multi-subagent child tree was spawned in this suite to observe secondary task cancellation independently.

---

## 4. Verdict, Cleanup & Next Steps

- **Verdict**: **VERIFIED** — All acceptance criteria pass with fresh empirical evidence against the final candidate, zero failing or blocked checks, and `vendor/t3code/` unpatched.
- **Workspace State / Cleanup**: All temporary probe directories auto-cleaned via `trap`; verification logs are saved under `.scratch/verification/issue-53/`. No background processes or temp fixtures remain.
- **Next Step**: Local remediation edits (`SPEC-*`, `STD-*`) and documentation updates ([CONTEXT.md](../../../CONTEXT.md), [ADR-0007](../../../docs/adr/0007-mid-turn-steering-stop-and-tomigarchy-vocabulary.md)) are currently uncommitted in the working tree above `1f98352` ([PR #76](https://github.com/AlasdairAnderson/tomigarchy/pull/76)). When ready, commit and push them to `t3/10b38940` (and run a final `$code-review` on the delta if desired before merging).
