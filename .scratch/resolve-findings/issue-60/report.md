# Resolve Findings Report — Issue #60

- **Issue:** [AlasdairAnderson/tomigarchy#60](https://github.com/AlasdairAnderson/tomigarchy/issues/60) (*In-chat full approval/diff inspection and external artifact and diff launchers*)
- **Parent Spec:** [AlasdairAnderson/tomigarchy#52](https://github.com/AlasdairAnderson/tomigarchy/issues/52)
- **Source Reports:**
  - Round 1: Two-axis `code-review` on `44a6abe7b7f342f695f528fe2bf20070cb0285b7...ae3935459556e8764853f285e3d75020e0f8c51e`
  - Round 2: Two-axis `code-review` on `44a6abe7b7f342f695f528fe2bf20070cb0285b7...c79f4d7ddc36b5c07d2aa48a3825cbf5c8a0d229`
  - Round 3: Two-axis `code-review` on `44a6abe7b7f342f695f528fe2bf20070cb0285b7...0809f87605d2950b56d58cb4b43897ff0148590b`
  - Round 4: Two-axis `code-review` on `44a6abe7b7f342f695f528fe2bf20070cb0285b7...d18bc6463c81c8e112557ebce3b28ae8b4f124c1`
  - Round 5: Two-axis `code-review` on `44a6abe7b7f342f695f528fe2bf20070cb0285b7...201c67b57c986429dfb68a5ac7b4e22893df05a8`
  - Round 6: Two-axis `code-review` on `44a6abe7b7f342f695f528fe2bf20070cb0285b7...6a8081228f59e9638106ad18811cc2cd7a98e7b7`
  - Verification Round 1: `verify-implementation` on `f1d887f23f03d64c1c30af6310bdaabf655b8165` (`.scratch/verification/issue-60/report.md`)
  - Round 8: Two-axis `code-review` on `44a6abe7b7f342f695f528fe2bf20070cb0285b7...7a5f1063eab2444ea2176df2dec8cdfccb891f68`
- **Branch:** `t3/implement-issue-60`
- **Original Review Base:** `44a6abe7b7f342f695f528fe2bf20070cb0285b7`
- **Round 1 Candidate:** `c79f4d7ddc36b5c07d2aa48a3825cbf5c8a0d229` (`ae39354..c79f4d7`)
- **Round 2 Candidate:** `0809f87605d2950b56d58cb4b43897ff0148590b` (`c79f4d7..0809f87`)
- **Round 3 Candidate:** `d18bc6463c81c8e112557ebce3b28ae8b4f124c1` (`0809f87..d18bc64`)
- **Round 4 Candidate:** `201c67b57c986429dfb68a5ac7b4e22893df05a8` (`d18bc64..201c67b`)
- **Round 5 Candidate:** `6a8081228f59e9638106ad18811cc2cd7a98e7b7` (`201c67b..6a80812`)
- **Round 6 Candidate:** `f1d887f23f03d64c1c30af6310bdaabf655b8165` (`6a80812..f1d887f`)
- **Post-Verification Candidate:** `7a5f1063eab2444ea2176df2dec8cdfccb891f68` (`f1d887f..7a5f106`)
- **Final Candidate (Round 8):** `8092c0b580a54fa4702a615b677cc15d6f1f02d7` (clean working tree; `vendor/t3code` untouched)
- **Round 8 Remediation Diff:** `7a5f1063eab2444ea2176df2dec8cdfccb891f68..8092c0b580a54fa4702a615b677cc15d6f1f02d7`

## Round 1 Findings Ledger

| ID / Source | Claim / Location | Evidence / Requirement | Resolution Path | Status / Rationale |
| --- | --- | --- | --- | --- |
| `SPEC-C1` (Spec c.1) | `Open diff` stays visible after removing `diffCommand` from `settings.json` because `buildSnapshot()` cached `diffCommandConfigured: true` in `snapshot.json` without watching `settings.json`, and `hasConfiguredDiffCommand` ORed both sources (`companion/src/companion.ts`, `plugin/AvatarLoader.js`). | Issue #60: *"The `Open diff` button is visible and launches the configured diff command in the thread's workspace when configured, and is hidden when unconfigured."* | Clear defect fix | **FIXED** — Removed `diffCommandConfigured` from `snapshot.json`; `~/.config/tomigarchy/settings.json` is now the sole source of truth for `diffCommand`. `CompanionWidget.qml` watches `settings.json` live and atomically merges UI keys on disk in `performSaveSettings()` so concurrent edits to `diffCommand` are never clobbered. Added regression tests in `thread-inspection-and-launchers.test.ts` and `dual_surface_smoke.qml` proving adding and removing `diffCommand` immediately shows/hides `Open diff` and enables/rejects `openDiff`. |
| `SPEC-B1` (Spec b) | Unrequested second `diffCommand` store in `companion-settings.json` + `setDiffCommand` socket command + `config diff-command` CLI (`companion/src/companion.ts`, `companion/src/cli.ts`, `bin/tomigarchy`). | Issue #60: *"Read an optional user-configured diff command from Tomigarchy's user configuration."* | Clear defect / scope cleanup | **FIXED** — Removed `diffCommand` from `CompanionSettings`, `setDiffCommand` command/socket decoder, and `config diff-command` CLI. Daemon reads `diffCommand` fresh on demand from `userSettingsFile` (`~/.config/tomigarchy/settings.json`). |
| `SPEC-C2` (Spec c.2) | In `getDetail`, an active uncheckpointed `turnId` fell back to `checkpoints.length`, querying `getTurnDiff` for an earlier turn (`companion/src/t3EngineAdapter.ts`). | Issue #60: *"Users can expand an attention request or turn change inside the chat view to read the full command or diff fetched on demand into memory."* | Clear defect fix | **FIXED** — Extracted `resolveCheckpointDiffQuery()` in `t3EngineAdapter.ts` so `turnId`, `itemId`, and `requestId` lookups only query `getTurnDiff` when a checkpoint explicitly matches that target's `runId`/`checkpointId`; `getFullThreadDiff` is used only for thread-wide inspection. Added regression test in `thread-inspection-and-launchers.test.ts`. |
| `STD-1` (Standards b.1) | Duplicated workspace verification in `openArtifact`/`openDiff` (`companion/src/companion.ts`) and duplicated artifact chip markup (`plugin/CompanionTrayContent.qml`). | Smell baseline: Duplicated Code | Focused refactoring | **FIXED** — Extracted `resolveVerifiedWorkspaceDir()` in `companion.ts` and shared `component ArtifactChip` in `CompanionTrayContent.qml`. |
| `STD-2` (Standards b.2) | Positional `(subjectId, itemId, requestId, turnId)` data clump across `AvatarLoader.js`, `CompanionWidget.qml`, and `CompanionTrayContent.qml`. | Smell baseline: Data Clumps | Focused refactoring | **FIXED** — Replaced positional parameters with a `{ subjectId, itemId, requestId, turnId }` target object across `detailCacheKey`, `isDetailExpanded`, `getDetailState`, `toggleDetail`, and `fetchDetail`. |
| `STD-3` (Standards b.3) | Repeated `item.type` switch/if-cascades across `t3EngineAdapter.ts`. | Smell baseline: Repeated Switches | Focused refactoring | **FIXED** — Consolidated extraction behind a single `extractItemPayload()` helper and `INSPECTABLE_TOOL_ITEM_TYPES` set shared by artifact extraction, linked attention detail, item detail, and turn-wide aggregation. |
| `STD-4` (Standards b.4) | Filesystem-path and diff-command parsing mixed into secret-redaction module `companion/src/privacy.ts`. | Smell baseline: Divergent Change | Focused refactoring | **FIXED** — Extracted path/artifact normalization, user-config diff-command reading, and desktop launcher helpers into `companion/src/launchers.ts`; restored `companion/src/privacy.ts` to secret redaction and display-label sanitization only. |
| `STD-5` (Standards b.5) | `setDiffCommand` threw `"identity_mismatch"` for an empty diff command (`companion/src/companion.ts`). | Smell baseline: Mysterious Name | Resolved via `SPEC-B1` | **OBSOLETE** — Removed along with `setDiffCommand` in `SPEC-B1`. |

## Round 2 Findings Ledger

| ID / Source | Claim / Location | Evidence / Requirement | Resolution Path | Status / Rationale |
| --- | --- | --- | --- | --- |
| `R2-SPEC-1` (Spec Medium) | `settingsView` (`FileView`) in `plugin/CompanionWidget.qml` only reloaded on `Component.onCompleted` and `onFileChanged`, which can miss updates when `~/.config/tomigarchy/settings.json` did not exist at startup or is replaced via atomic rename (including `performSaveSettings()` and editors that save via temp+rename). | Issue #60: *"The `Open diff` button is visible and launches the configured diff command in the thread's workspace when configured, and is hidden when unconfigured."* | Clear defect fix | **FIXED** — Triggered `settingsView.reload()` on `snapshotPollTimer.onTriggered`, `openChat()`, and `performSaveSettings()`'s `proc.onExited`. Updated `tests/fixtures/dual_surface_smoke.qml` to update/clear `settings.json` via atomic rename (`mv "$1.tmp" "$1"`) and open the chat without calling `reloadUserSettings()`, verifying live sync. |
| `R2-SPEC-2` (Spec Low) | `launchDesktopArtifact` and `launchExternalDiffCommand` in `companion/src/launchers.ts` attached `child.on("error", () => {})` and returned immediately, so missing binaries (`ENOENT`) still returned `{ ok: true }`. | Issue #60: reliable external artifact and diff launcher error reporting when the opener or configured command cannot spawn. | Clear defect fix | **FIXED** — Extracted `spawnDetachedVerified()` awaiting `"spawn"` (then `child.unref()`) or `"error"` (rejecting with `CompanionCommandError("capability_unavailable", ...)`). Added socket regression tests in `companion/test/thread-inspection-and-launchers.test.ts` verifying missing binaries in `diffCommand` and `TOMIGARCHY_ARTIFACT_OPENER` return `{ ok: false }`. |
| `R2-STD-0` (Standards judgement call) | Not-found error message in `companion/src/t3EngineAdapter.ts` contained `"thread"`, which could surface in the chat UI. | `CONTEXT.md` / ADR-0007 §3: UI copy should never say `thread`. | Clear vocabulary cleanup | **FIXED** — Changed not-found message in `extractThreadInspectionDetail()` to `"Requested inspection target was not found."`. |
| `R2-STD-1` (Standards smell) | Repeated `typeof rawRow === "object" && "item" in rawRow ? rawRow.item : rawRow` unwrapping in `companion/src/t3EngineAdapter.ts`. | Smell baseline: Duplicated Code | Focused refactoring | **FIXED** — Extracted `unwrapTurnItem()` and used it across all 6 call sites in `t3EngineAdapter.ts`. |
| `R2-STD-2` (Standards smell) | Duplicated connected-adapter + managed-subject lookup across `getHistory`, `getDetail`, and `resolveVerifiedWorkspaceDir` in `companion/src/companion.ts`. | Smell baseline: Duplicated Code | Focused refactoring | **FIXED** — Extracted `requireConnectedSubject(subjectKey, actionLabel)` shared across all three methods. |
| `R2-STD-3` (Standards smell) | Unused duplicate `isDetailExpanded()` and `getDetailState()` wrappers in `plugin/CompanionWidget.qml`. | Smell baseline: Dead / Duplicated Code | Focused refactoring | **FIXED** — Removed unused wrappers from `CompanionWidget.qml`. |
| `R2-STD-4` (Standards smell) | Repeated `COMMAND` / `DIFF` / `OUTPUT` code-block cards inside `InspectionDetailPanel` in `plugin/CompanionTrayContent.qml`. | Smell baseline: Duplicated Code | Focused refactoring | **FIXED** — Extracted shared `component DetailCodeBlock` and replaced all three repeated blocks. |
| `R2-STD-5` (Standards smell) | Repeated `{ itemId?, requestId?, turnId? }` selector fields across `types.ts`, `cli.ts`, and `t3EngineAdapter.ts`. | Smell baseline: Data Clumps | Focused refactoring | **FIXED** — Extracted `ThreadDetailTarget` interface in `companion/src/types.ts` (re-exported in `companion/src/index.ts`), extended by `GetThreadDetailInput`, and reused in `t3EngineAdapter.ts` and `cli.ts`. |

## Round 3 Findings Ledger

| ID / Source | Claim / Location | Evidence / Requirement | Resolution Path | Status / Rationale |
| --- | --- | --- | --- | --- |
| `R3-SPEC-A` (Spec minor) | Two unit tests in `companion/test/thread-inspection-and-launchers.test.ts` called internal adapter helpers (`extractThreadInspectionDetail`, `resolveCheckpointDiffQuery`, `mapTurnItemsToHistoryEntries`) directly instead of observable `getDetail`/socket behavior. | Governing Spec #52 `Testing Decisions`: *"Tests must assert observable external behavior — state snapshots, socket command responses, Engine RPC dispatches, and rendered UI state transitions — rather than private internal helper functions or implementation details."* | Test refactoring | **FIXED** — Replaced the two internal-helper unit tests with an expanded 2-turn git-backed live headless T3 engine test exercising `runtime.companion.getHistory()` and `runtime.companion.getDetail()` directly (proving real Turn 1 checkpoint diff resolution, active uncheckpointed Turn 2 isolation for `itemId`/`turnId`/`requestId`, thread-wide checkpoint diff, out-of-workspace `/etc/shadow` filtering, linked multi-line approval redaction, and zero disk leaks). Made `extractThreadInspectionDetail` and `resolveCheckpointDiffQuery` private in `t3EngineAdapter.ts` and removed them from `companion/src/index.ts`. |
| `R3-STD-0` (Standards judgement call) | `getDetail` projection error string in `companion/src/t3EngineAdapter.ts` (`Failed to load thread projection for inspection: ...`) could surface `"thread"` verbatim in `InspectionDetailPanel`. | `CONTEXT.md` / ADR-0007 §3: UI copy should never say `thread`. | Clear vocabulary cleanup | **FIXED** — Updated error copy to `"Failed to load inspection details: ..."`. |
| `R3-STD-1` / `R3-SPEC-B` (Standards smell / Spec minor) | Unused one-line wrapper `reloadUserSettings()` in `plugin/CompanionWidget.qml`. | Smell baseline: Middle Man / Speculative Generality | Cleanup | **FIXED** — Removed `reloadUserSettings()` from `plugin/CompanionWidget.qml`. |
| `R3-STD-2` (Standards smell) | Repeated `input.checkpoints.find((c) => c?.runId === ...)` lookup in `resolveCheckpointDiffQuery` (`companion/src/t3EngineAdapter.ts`). | Smell baseline: Duplicated Code | Focused refactoring | **FIXED** — Extracted local `queryByRunId(runId)` helper inside `resolveCheckpointDiffQuery`. |
| `R3-STD-3` (Standards smell) | Repeated 4-type `item.type` summary/kind dispatch between `extractItemPayload` and `extractThreadInspectionDetail` (`companion/src/t3EngineAdapter.ts`). | Smell baseline: Repeated Switches | Focused refactoring | **FIXED** — Computed `detailKind` and `summaryRaw` once inside `extractItemPayload` and reused them in `extractThreadInspectionDetail`. |
| `R3-STD-4` (Standards smell) | ~40-line duplicated active-menu priority & wrap-around check block across Phase 3 and Phase 8 in `tests/fixtures/dual_surface_smoke.qml`. | Smell baseline: Duplicated Code | Focused refactoring | **FIXED** — Extracted shared `verifyActiveMenuAndCycling()` helper in `tests/fixtures/dual_surface_smoke.qml`. |

## Round 4 Findings Ledger

| ID / Source | Claim / Location | Evidence / Requirement | Resolution Path | Status / Rationale |
| --- | --- | --- | --- | --- |
| `R4-STD-1` (Standards smell) | Duplicated four-clause `Path.relative` workspace containment check in `companion/src/launchers.ts` (`normalizeWorkspaceRelativePath`) and `companion/src/companion.ts` (`openArtifact`). | Smell baseline: Duplicated Code | Focused refactoring | **FIXED** — Extracted `relativePathWithinRoot(rootDir, targetPath)` in `companion/src/launchers.ts` and shared it between `normalizeWorkspaceRelativePath` and `companion.ts:openArtifact`. |
| `R4-STD-2` (Standards smell) | `extractArtifactsFromTurnItem` in `companion/src/t3EngineAdapter.ts` was a one-line wrapper around `extractItemPayload(item, workspaceDir).artifacts`, unnecessarily constructing diffs and stringifying tool inputs/outputs during compact history mapping. | Smell baseline: Middle Man | Focused refactoring | **FIXED** — Moved lightweight artifact path extraction directly into `extractArtifactsFromTurnItem` (no diff/JSON work during history mapping) and had `extractItemPayload` delegate artifact collection to it. |
| `R4-STD-3` (Standards smell) | Cross-runtime duplication between `AvatarLoader.js:isNonEmptyDiffCommand` / `launchers.ts:normalizeDiffCommand` and `CompanionWidget.qml:performSaveSettings` inline `node -e` / `AvatarLoader.js:mergeSettingsPayload`. | Smell baseline: Duplicated Code (low priority, cross-runtime boundary) | Intentional boundary | **WONTFIX (intentional runtime boundary)** — QML `.pragma library` JS cannot execute in Node and Node/TS modules cannot be imported directly into QML; `mergeSettingsPayload` is actively used for in-memory state updates (`CompanionWidget.qml:346`) while the inline `node -e` performs atomic on-disk read-modify-write. |

## Round 5 Findings Ledger

| ID / Source | Claim / Location | Evidence / Requirement | Resolution Path | Status / Rationale |
| --- | --- | --- | --- | --- |
| `R5-STD-1` (Standards smell) | Two separate `switch (item.type)` cascades between `extractArtifactsFromTurnItem` and `extractItemPayload` in `companion/src/t3EngineAdapter.ts`. | Smell baseline: Repeated Switches | Focused refactoring | **FIXED** — Replaced both switches with a single per-type `TURN_ITEM_EXTRACTORS` map (`extractArtifacts` + `extractPayload` per item type) and derived `INSPECTABLE_TOOL_ITEM_TYPES` from `Object.keys(TURN_ITEM_EXTRACTORS)`. |
| `R5-STD-2` (Standards smell) | Repeated `sanitizeDisplayLabel` / `redactSecrets` calls across 4 return paths in `extractThreadInspectionDetail` (`companion/src/t3EngineAdapter.ts`). | Smell baseline: Duplicated Code | Focused refactoring | **FIXED** — Added a single local `finalizeDetail(...)` helper inside `extractThreadInspectionDetail` used by all four return paths. |
| `R5-STD-3` (Standards smell) | `plugin/AvatarLoader.js` mixes avatar helpers with chat/inspection/settings helpers (`hasConfiguredDiffCommand`, `detailCacheKey`, `mergeSettingsPayload`). | Smell baseline: Divergent Change | Intentional precedent / scope | **WONTFIX (precedent & packaging scope)** — Follows the Issue #56 precedent of keeping QML `.pragma library` JS helpers in `plugin/AvatarLoader.js`; splitting out a new plugin JS file and updating packaging manifests is outside Issue #60 scope. |

## Round 6 Findings Ledger

| ID / Source | Claim / Location | Evidence / Requirement | Resolution Path | Status / Rationale |
| --- | --- | --- | --- | --- |
| `R6-STD-1` (Standards smell) | Duplicate detail redaction/sanitization between `t3EngineAdapter.ts:finalizeDetail` and `companion.ts:sanitizeInspectionDetail`. | Smell baseline: Duplicated Code | Focused refactoring | **FIXED** — Exported `sanitizeInspectionDetail` from `companion/src/companion.ts` (with optional `summaryFallback` and `workspaceDir`) and delegated `finalizeDetail` in `companion/src/t3EngineAdapter.ts` directly to it. |
| `R6-STD-2` (Standards smell) | Duplicate map-clone-and-toggle logic in `CompanionWidget.qml:toggleDetail` and `CompanionTrayContent.qml:toggleDetail`. | Smell baseline: Duplicated Code | Focused refactoring | **FIXED** — Added pure `withToggledKey(existingMap, key)` to `plugin/AvatarLoader.js` and reused it in both `CompanionWidget.qml` and `CompanionTrayContent.qml`. |

## Verification Findings Ledger (from `.scratch/verification/issue-60/report.md`)

| ID / Source | Claim / Location | Evidence / Requirement | Resolution Path | Status / Rationale |
| --- | --- | --- | --- | --- |
| `FINDING-1` (`AC-3` FAIL, High) | Inline `ArtifactChip`s never rendered on collapsed tool rows in live Qt6 Quickshell because `Array.isArray(entryItem.modelData.artifacts)` returns `false` for Qt6 `QVariantList` sequence objects (`plugin/CompanionTrayContent.qml:1922`, `plugin/CompanionTrayContent.qml:170`, `plugin/AvatarLoader.js:463`). | Issue #60 AC 3: *"Clicking an artifact action opens the real workspace file via the desktop's default file opener."* | Clear runtime defect fix | **FIXED** — Added QML-safe `toList(raw)` in `plugin/AvatarLoader.js` and used it in `isNonEmptyDiffCommand`, `InspectionDetailPanel.artifactsList`, and `toolRow.entryArtifacts`. Strengthened `tests/fixtures/dual_surface_smoke.qml` to assert `"↗ src/helper.ts"` (the rendered `ArtifactChip`, not the summary). |
| `FINDING-2` (`AC-4b` FAIL, Critical) | Bundled T3 Engine (`vendor/t3code/apps/server/src/config.ts:164`) owns and watches `~/.config/tomigarchy/settings.json` and overwrites it with its strict `ServerSettings` schema (`projectSettingsFolded`, `idleCompaction`), silently stripping `diffCommand` (and UI keys) while `tomigarchy companion serve` runs (`companion/src/cli.ts:71-72`, `plugin/CompanionWidget.qml:23`). | Issue #60 AC 4: *"The `Open diff` button is visible and launches the configured diff command in the thread's workspace when configured, and is hidden when unconfigured."* | Clear runtime defect fix | **FIXED** — Unified Tomigarchy's user/plugin configuration on `~/.config/tomigarchy/companion-settings.json` (kept separate from T3 Engine's schema-enforced `settings.json`): updated `cli.ts` (`userSettingsPath = companionSettingsPath`), `companion.ts` (`openDiff` falls back to `options.settingsFile`, and `persistSettings` merges existing disk keys to preserve `diffCommand` and plugin UI keys), and `CompanionWidget.qml` (`settingsPath = xdgConfigHome + "/tomigarchy/companion-settings.json"`). Updated `thread-inspection-and-launchers.test.ts` (live test now uses real default `homeDir/.config/tomigarchy/companion-settings.json` alongside live T3 Engine and verifies `setDefaultProviderInstance` preserves `diffCommand`) and `test_omarchy_plugin.sh`. |

## Round 8 Findings Ledger

| ID / Source | Claim / Location | Evidence / Requirement | Resolution Path | Status / Rationale |
| --- | --- | --- | --- | --- |
| `R8-STD-1` (Standards smell) | Redundant `userSettingsPath` / `CompanionOptions.userSettingsFile` alias after unifying on `companion-settings.json` (`cli.ts`, `types.ts`, `companion.ts`). | Smell baseline: Speculative Generality | Cleanup | **FIXED** — Removed `userSettingsPath` and `CompanionOptions.userSettingsFile`; `openDiff()` reads `options.settingsFile` (`~/.config/tomigarchy/companion-settings.json`) directly. Updated tests in `thread-inspection-and-launchers.test.ts`. |
| `R8-STD-2` (Standards smell) | Repeated row-lookup predicates in `resolveCheckpointDiffQuery` and `extractThreadInspectionDetail` (`companion/src/t3EngineAdapter.ts`). | Smell baseline: Duplicated Code | Focused refactoring | **FIXED** — Extracted `unwrapTurnItems`, `findTurnItemById`, and `findAttentionTurnItemByRequestId` shared by both functions (ensuring consistent `sourceItemId` matching for `requestId` as well). |
| `R8-STD-3` (Standards smell) | `plugin/AvatarLoader.js` utility growth. | Smell baseline: Divergent Change | Intentional precedent / scope | **WONTFIX** — Consistent with `R5-STD-3` (Issue #56 QML helper library precedent). |
| `R8-SPEC-NOTE` (Spec minor note) | Stale `settings.json` comments/log text in `tests/fixtures/dual_surface_smoke.qml`. | Clarity | Cleanup | **FIXED** — Updated comments and failure messages to `companion-settings.json`. |

## Decisions & Approved Scope Changes

- **Config file isolation (`FINDING-2`):** Kept `vendor/t3code` 100% unpatched (T3 Engine retains `~/.config/tomigarchy/settings.json` as asserted by `engine-identity-and-xdg.test.ts:193`) and placed Tomigarchy's user/plugin configuration (`diffCommand`, `defaultProviderInstanceId`, `avatarPack`, `detached`, `petX`, `petY`, `petScreenName`) in `~/.config/tomigarchy/companion-settings.json` with atomic key-preserving merges on both daemon and plugin writes.

## Verification & Regression Evidence (Final Candidate `8092c0b580a54fa4702a615b677cc15d6f1f02d7`)

1. **Companion typecheck + inspection suite + Quickshell plugin smoke test** (`pnpm --dir vendor/t3code --filter @tomigarchy/companion run typecheck && pnpm --dir vendor/t3code --filter @tomigarchy/companion exec vp test run test/thread-inspection-and-launchers.test.ts && ./tests/test_omarchy_plugin.sh`):
   - `effect-tsgo tsrs --noEmit`: **PASS**
   - `test/thread-inspection-and-launchers.test.ts`: **5/5 tests PASS** (including live 2-turn git-checkpoint headless T3 engine test)
   - `./tests/test_omarchy_plugin.sh`: **PASS**
2. **Vendor seam integrity** (`git status -sb vendor/t3code`):
   - Clean (0 changes).

## Unresolved Items

- None (`R4-STD-3`, `R5-STD-3`/`R8-STD-3` closed as intentional boundaries/scope).

## Next Step

- Run renewed `$verify-implementation` on final candidate `8092c0b580a54fa4702a615b677cc15d6f1f02d7` (full `npm run typecheck && npm test` + live end-to-end acceptance journey).
