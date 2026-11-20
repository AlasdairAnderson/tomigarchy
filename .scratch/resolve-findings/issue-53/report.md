# Resolve Findings Ledger: Issue #53

**Issue Reference**: [Issue #53: Mid-turn steering (steer vs queue), stop capability, and Tomigarchy / chat UI naming](https://github.com/AlasdairAnderson/tomigarchy/issues/53)  
**Parent Issue**: [Issue #52](https://github.com/AlasdairAnderson/tomigarchy/issues/52)  
**Pull Request**: [#76](https://github.com/AlasdairAnderson/tomigarchy/pull/76)  
**Review Base**: `origin/main`  
**Original Reviewed Candidate**: `1f98352` (`t3/10b38940`)  
**Current Remediated Candidate**: `1f98352` + uncommitted working-tree remediation (awaiting user decision on `STD-H1`/`STD-H2` before commit/push)  
**Date**: 2026-11-16T21:42:00Z  

---

## 1. Findings Accounting & Resolution Ledger

| ID / Source | Claim / Location | Evidence / Requirement | Resolution Path | Status / Rationale |
|---|---|---|---|---|
| **SPEC-C1** (Spec — Wrong) | Socket `stop` handler double-writes on invalid `subjectId` in [`createDaemonSocketServer`](companion/src/cli.ts#L280-L355) (formerly inline in `runDaemon`). | `req.command === "stop"` called `requireSocketSubject()` inside `handleDispatch(...)`; on missing/invalid `subjectId`, `requireSocketSubject()` wrote `{"ok":false,"error":"invalid_subject_id"}` and returned `null`, causing `handleDispatch` to write a second `{"ok":true}` frame. | Extract top-level `createDaemonSocketServer`, call `requireSocketSubject()` before `handleDispatch(...)` on `"stop"`, and add a regression test against a live socket server. | **FIXED**: Verified in [companion/src/cli.ts](companion/src/cli.ts#L334-L343) and regression test in [companion/test/codex-threads-and-auth.test.ts](companion/test/codex-threads-and-auth.test.ts). |
| **SPEC-C2** (Spec — Wrong) | `ShellIpc.prompt` changed from 2 args to 3 required args in [plugin/CompanionWidget.qml](plugin/CompanionWidget.qml#L88-L89), breaking backwards-compatible 2-arg IPC calls. | Quickshell QML does not support default values on typed function parameters (`Type annotations on default parameters are not supported`). Removing the 2-arg signature broke existing `ShellIpc.prompt(subjectId, text)` callers. | Restore 2-arg `function prompt(subjectId: string, text: string): void` and add `function promptWithMode(subjectId: string, text: string, deliveryMode: string): void` in `ShellIpc`. | **FIXED**: Verified with `./tests/test_omarchy_plugin.sh` (0 QML warnings/errors). |
| **SPEC-A1** (Spec — Missing/Partial) | Leftover `"companion"` user-facing strings in [omarchy-plugin.json](omarchy-plugin.json#L4-L16) and starter avatar metadata ([plugin/avatars/starter/avatar.json](plugin/avatars/starter/avatar.json#L9), [avatars/starter/avatar.json](avatars/starter/avatar.json#L9)). | Criterion: *"User-facing UI strings refer to the character as Tomigarchy and to threads as chats, without 'companion', 'pet', or 'session' labels."* | Update `name`, `description`, `barWidget.displayName`, and `barWidget.description` in `omarchy-plugin.json` (preserving technical `id` and compatibility `aliases`) and update `description` in both `avatar.json` copies. | **FIXED**: Verified manifest validation (`omarchy-plugin-validate` and `./tests/test_omarchy_plugin.sh`). |
| **SPEC-A2** (Spec — Missing/Partial) | Live running-turn `steer`, `queue`, and `stop` → `interrupted` flow was untested against the live headless T3 engine (`t3-engine-integration.test.ts` only tested `stop` rejection and `prompt` on an idle thread). | Criteria: *"Invoking stop from the UI or socket dispatches thread stop (including delegated tasks) to the Engine without a confirmation prompt and records an interrupted outcome."* & *"Deterministic daemon tests, live headless Engine integration tests, and the Quickshell plugin smoke test pass."* | Add live headless engine test using a mock `codex` app-server binary in [companion/test/t3-engine-integration.test.ts](companion/test/t3-engine-integration.test.ts#L347-L639). Also fixed a live bug exposed by this test in [`handleStreamItem`](companion/src/t3EngineAdapter.ts#L846-L928): `orchestration.subscribeShell` coalesces events across 50ms windows so `item.sequence` legitimately jumps; treating `item.sequence > lastEngineSequence + 1` as a disconnect gap previously dropped newly launched live threads! | **FIXED**: Live integration test passes (`turn/start` → active `running` with `stop` capability → `steer` → `queue` without new turn → `stop` / `turn/interrupt` → `interrupted` unread outcome & `stop` capability removed). |
| **SPEC-B1** (Spec — Scope Creep) | Unrequested `req.mode` and `--mode=steer`/`--mode=queue` aliases in [`decodePromptRequest`](companion/src/cli.ts) and `runCli`. | Spec asked to extend `prompt` with explicit delivery mode (`deliveryMode`) rather than introducing alternate `mode` aliases. | Remove `req.mode` fallback in `decodePromptRequest` and `--mode=steer`/`--mode=queue` flags in `runCli`, keeping canonical `deliveryMode` (`--steer`/`--queue` CLI flags and `deliveryMode` socket field). | **FIXED**: Verified in [companion/src/cli.ts](companion/src/cli.ts) and CLI/socket unit tests in [companion/test/codex-threads-and-auth.test.ts](companion/test/codex-threads-and-auth.test.ts). |
| **STD-S1** (Standards — Baseline Smell) | Duplicated 18-line thread lookup/archive/environment validation block across `prompt` and `stop` in [companion/src/t3EngineAdapter.ts](companion/src/t3EngineAdapter.ts#L1032-L1160). | Fowler *Duplicated Code* baseline smell in adjacent command handlers. | Extract shared `requireManagedThread(subjectKey)` helper and call it from both `prompt` and `stop`. | **FIXED**: Verified via `effect-tsgo tsrs --noEmit` (0 diagnostics) and `npm test`. |
| **STD-S2** (Standards — Baseline Smell) | Repeated ownership/capability/adapter-handler guard cascade across `prompt`, `stop`, and `resume` in [`dispatch`](companion/src/companion.ts#L934-L1015). | Fowler *Duplicated Code* baseline smell across `dispatch` command branches. | Extract shared `requireManagedHandler(capability, messages)` helper used by `prompt`, `stop`, and `resume`. | **FIXED**: Verified via typecheck and full unit/integration suite. |
| **STD-S3** (Standards — Baseline Smell) | Duplicated `triggerSteer`/`triggerQueue`/`triggerSend` helpers, `Keys.onPressed`/`onAccepted` branching, and three action buttons in [plugin/CompanionTrayContent.qml](plugin/CompanionTrayContent.qml#L1108-L1190). | Fowler *Duplicated Code* baseline smell in QML prompt controls. | Consolidate prompt submission into `promptInput.submitMode(deliveryMode)` and render action buttons with a single `Repeater`. | **FIXED**: Verified with `./tests/test_omarchy_plugin.sh` and `./tests/test_live_smoke.sh` (0 QML warnings/errors). |
| **STD-H1** (Standards — Hard Documented Violation) | `"stop"` capability and command added outside the strict capability/command set documented in [CONTEXT.md](CONTEXT.md#L9-L16) and [ADR-0005](docs/adr/0005-t3code-engine-orchestration-and-omarchy-companion.md#L20-L35). | [docs/agents/domain.md](docs/agents/domain.md#L26-L29) requires flagging ADR contradictions; `CONTEXT.md` (*Strict Capability Set*) and ADR-0005 Decision §1–2 enumerate strictly `acknowledge`, `prompt`, `approve`, `answer`, `start`, and `resume`. | Escalated via Decision Brief grouped with `STD-H2`. User approved **Option A**: update [CONTEXT.md](CONTEXT.md) and create [ADR-0007](docs/adr/0007-mid-turn-steering-stop-and-tomigarchy-vocabulary.md) amending ADR-0005. | **FIXED**: Updated [CONTEXT.md](CONTEXT.md) (`Strict Capability Set`, `stop` command, `steer`/`queue` semantics) and authored [docs/adr/0007-mid-turn-steering-stop-and-tomigarchy-vocabulary.md](docs/adr/0007-mid-turn-steering-stop-and-tomigarchy-vocabulary.md). |
| **STD-H2** (Standards — Hard Documented Violation) | User-facing UI/CLI/test vocabulary shifts from `Companion`, `Watched Subject`, `Thread`, `Detached Surface (Desktop Pet)` to **Tomigarchy**, **Docked Tomigarchy**, **Detached Tomigarchy**, and **chat**. | [docs/agents/domain.md](docs/agents/domain.md#L17-L24) mandates using `CONTEXT.md` terms and updating glossary docs when concepts evolve; [CONTEXT.md](CONTEXT.md#L20-L43) still defined the legacy terms. | Escalated via Decision Brief grouped with `STD-H1`. User approved **Option A**: ratify presentation vs. domain naming boundary in [CONTEXT.md](CONTEXT.md) and [ADR-0007](docs/adr/0007-mid-turn-steering-stop-and-tomigarchy-vocabulary.md). | **FIXED**: Updated [CONTEXT.md](CONTEXT.md) and [ADR-0007](docs/adr/0007-mid-turn-steering-stop-and-tomigarchy-vocabulary.md) to codify **Tomigarchy** (**Docked Tomigarchy** / **Detached Tomigarchy**) and **chat** for UI copy alongside `Thread` and `Companion` in domain/daemon internals. |

---

## 2. Recorded Decisions

- **`STD-H1` & `STD-H2` (Option A — User Approved)**: Update [CONTEXT.md](CONTEXT.md) and create [docs/adr/0007-mid-turn-steering-stop-and-tomigarchy-vocabulary.md](docs/adr/0007-mid-turn-steering-stop-and-tomigarchy-vocabulary.md) amending [ADR-0005](docs/adr/0005-t3code-engine-orchestration-and-omarchy-companion.md) to ratify `"stop"`, `prompt` delivery modes (`steer` vs `queue`), and the UI (**Tomigarchy**, **Docked Tomigarchy**, **Detached Tomigarchy**, **chat**) vs. domain (`Thread`, `Companion`, `WatchedSubject`) terminology boundary.

---

## 3. Verification of Fixes (Post-Remediation)

All checks ran cleanly on the remediated code/test/QML/manifest edits above `1f98352` (followed by pure-Markdown updates to `CONTEXT.md` and `docs/adr/0007-...md`):

1. **TypeScript / Effect Typecheck**:
   - Command: `pnpm --dir vendor/t3code --filter @tomigarchy/companion run typecheck` (`effect-tsgo tsrs --noEmit`)
   - Result: Exit code `0`, `0` diagnostics.
2. **Targeted Integration Suite (`SPEC-A2`)**:
   - Command: `pnpm --dir vendor/t3code --filter @tomigarchy/companion test test/t3-engine-integration.test.ts`
   - Result: Exit code `0`, `3/3` tests passed (including live `launchThread` → `turn/start` → `steer` (`turn/steer`) → `queue` → `stop` (`turn/interrupt`) → `interrupted` outcome).
3. **Full Repository Gate (`npm test`)**:
   - Vitest companion suite: `7/7` files, `52/52` tests passed.
   - Python unit/state suite (`python3 -m unittest discover -s tests -v`): `14/14` tests passed.
   - Quickshell plugin test (`./tests/test_omarchy_plugin.sh`): PASSED, `0` QML errors/warnings.
   - Packaging & systemd suite (`./tests/test_packaging_and_service.sh`): PASSED.
   - Live end-to-end smoke suite (`./tests/test_live_smoke.sh`): PASSED.
4. **Unpatched Vendor Seam Check**:
   - Command: `git diff vendor/t3code && git status --short vendor/t3code`
   - Result: Empty (`0` changes in `vendor/t3code/`).

---

## 4. Next Step

All **10/10** review findings (`SPEC-C1`, `SPEC-C2`, `SPEC-A1`, `SPEC-A2`, `SPEC-B1`, `STD-S1`, `STD-S2`, `STD-S3`, `STD-H1`, `STD-H2`) are **FIXED**. Remaining workflow steps: run `$code-review` on the remediated diff (`origin/main...working-tree`) and `$verify-implementation` before committing/pushing to [PR #76](https://github.com/AlasdairAnderson/tomigarchy/pull/76).
