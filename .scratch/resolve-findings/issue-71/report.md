# Resolve Findings Ledger — Issue #71

- **Originating Spec**: `AlasdairAnderson/tomigarchy#71` (part of `#70`)
- **Review Base**: `672f1ea7b04490dba363754a73c8dd603bf8af3c` (`origin/main`)
- **Reviewed Candidate**: `a7a929a513b198986138b207c3868ac53b8350b9` (`t3/implement-issue-71`)
- **Resolved Candidate**: `8e65b0e493076aeab8a8246a0189d3763b30bb4d` (`t3/implement-issue-71`, remediation diff `a7a929a..8e65b0e`)

## Findings Ledger

| ID / source | Claim / location | Evidence / requirement | Resolution path | Status / rationale |
| --- | --- | --- | --- | --- |
| **Standards-(b)-1** (Standards smell: Duplicated Code) | Validation/resolution duplicated between `companion/src/avatarPack.ts` and `plugin/AvatarLoader.js` (`isSafeRelativePath`, `isValidAnimationDef`, `formatResolvedAnimation`, `findAnimationWithUnreadAlias`, `resolve*`). | Accepted cross-runtime boundary: `plugin/` is symlinked raw into Omarchy and loaded by Quickshell using QML `.pragma library` (a `SyntaxError` in Node), while `companion/` compiles TypeScript in `vendor/t3code` Node workspace. Both remain covered by parallel tests in `avatar-pack.test.ts` and `dual_surface_smoke.qml`. | Document rationale (judgement call, no hard violation). | **DISPUTED** (design boundary justified by Node TS vs QML `.pragma library` runtimes; keeping separate). |
| **Standards-(b)-2** (Standards smell: Duplicated Code) | Repeated `shouldAnimate` timer sync in `plugin/CompanionAvatar.qml`, duplicated `useSmoothScaling` logic vs `AvatarLoader.js`, and hardcoded `524288` in `plugin/CompanionWidget.qml` vs `MAX_AVATAR_SOUND_BYTES`. | Small cleanup within `plugin/`. Extracted `syncAnimTimer()` in `CompanionAvatar.qml`; exported `isSmoothScaling(manifest)` and `MAX_AVATAR_SOUND_BYTES` from `AvatarLoader.js` and reused both in `CompanionAvatar.qml` and `CompanionWidget.qml`. | Direct small fix. | **FIXED** (committed in `8e65b0e`; verified via `./tests/test_omarchy_plugin.sh` and `npm test`). |
| **Standards-(b)-3** (Standards smell: Primitive Obsession) | Inline `indexOf(":")` / `.split(":")[0]` base-state extraction repeated in `avatarPack.ts`, `AvatarLoader.js`, and `CompanionAvatar.qml`. | Extracted `extractBaseState(stateKey)` in `companion/src/avatarPack.ts` and exported `extractBaseState(stateKey)` from `plugin/AvatarLoader.js` for reuse in `CompanionAvatar.qml`. | Direct small fix. | **FIXED** (committed in `8e65b0e`; verified via Vitest + Quickshell smoke). |
| **Spec-(a)-1** (Spec partial) | `plugin/AvatarLoader.js` (`validateManifest`) silently omits invalid non-`idle` `animationDef` entries instead of returning `null`, unlike TS `validateAvatarManifest`. | AC-1 requires JSON Schema, TS validator, and QML loader to validate extended `animationDef` properties. Updated `validateManifest` loop to `return null` if `!isValidAnimationDef(anims[key])`, and added regression assertion in `tests/fixtures/dual_surface_smoke.qml` Cycle 4. | Clear defect fix. | **FIXED** (committed in `8e65b0e`; verified via `./tests/test_omarchy_plugin.sh`). |
| **Spec-(a)-2** (Spec partial — Engineering Tradeoff) | `plugin/CompanionWidget.qml` (`verifyPackSoundsAndAdd`) strips failing `sounds` entries (missing, symlink escape, `> 524288` bytes) and loads the pack, whereas TS `validateAvatarManifest({ checkFileExists: true })` / `discoverAvatarPacks` rejects the pack. | User selected **Option A (Strict pack rejection)** via `ask_question`. Updated `verifyPackSoundsAndAdd` in `plugin/CompanionWidget.qml` so `addPack` only runs when `code === 0` and every declared sound key returns `"1"`, matching TS `discoverAvatarPacks` parity. | User-authorized fix. | **FIXED** (committed in `8e65b0e`; verified with live Quickshell probe `STRICT SOUND REJECTION PASS`). |
| **Spec-(c)-minor** (Spec minor note) | `avatars/schema.json` `sounds` pattern matched lowercase `\.(ogg|wav)$` only and omitted Windows drive (`C:`) and URI (`://`) rejections checked by TS/QML validators. | Updated pattern in `avatars/schema.json` to `^(?![\\\\/])(?![a-zA-Z]:)(?!.*://)(?!.*(?:^|[\\\\/])\\.\\.(?:[\\\\/]|$)).+\\.(?:[oO][gG][gG]|[wW][aA][vV])$` and added regex assertions in `companion/test/avatar-pack.test.ts`. | Direct small fix. | **FIXED** (committed in `8e65b0e`; verified via `avatar-pack.test.ts`). |

---

## Decision Brief: `Spec-(a)-2` — QML On-Disk Sound Verification Failure Behavior

### Finding and basis
- **ID / Source**: `Spec-(a)-2` from Spec Code Review (`672f1ea...a7a929a`).
- **Location**: [`verifyPackSoundsAndAdd`](file:///home/kingbooty/.t3/worktrees/tomigarchy/t3-36c84765-16d8acf2e13cde6c/plugin/CompanionWidget.qml#L205-L241).
- **Requirement**: Issue `#71` §1 & AC-1 require checking sound files on disk (`<= 524288` bytes, regular file, inside pack directory). TypeScript [`validateAvatarManifest`](file:///home/kingbooty/.t3/worktrees/tomigarchy/t3-36c84765-16d8acf2e13cde6c/companion/src/avatarPack.ts#L254-L307) fails the entire manifest (`valid: false`, omitted by `discoverAvatarPacks`) if any sound file fails disk validation.

### Technical explanation
In `plugin/CompanionWidget.qml`, `loadManifestFromDir` first calls `Loader.validateManifest(raw, dirPath)` (which returns `null` immediately on syntax/path-traversal/extension violations), and then calls `verifyPackSoundsAndAdd(dirPath, validated, isBundled)`. Currently, `verifyPackSoundsAndAdd` runs a shell probe checking `readlink -f` containment and `stat -c %s <= 524288` per sound key, rebuilds `validated.sounds = safeSounds` with only passing entries (`"1"`), and then calls `addPack(validated, isBundled)`.

### Practical impact and uncertainty
- Leaving the current stripping behavior guarantees unsafe/oversized/missing sound files can never be retained in `activeAvatarManifest.sounds`, while allowing an avatar pack with a missing or >512 KB `.wav` file to still display its sprites in Quickshell. However, `discoverAvatarPacks` in Node TS rejects that same pack completely.
- Conversely, rejecting the entire pack in QML aligns 100% with TS `discoverAvatarPacks`, at the cost that a pack author dropping an oversized sound file sees no custom sprite pack at all (falls back to `starter-sentinel`).

### Options and tradeoffs
1. **Option A — Strict pack rejection in QML (match TS `discoverAvatarPacks`)**: In `verifyPackSoundsAndAdd`, only call `addPack` if `code === 0` and every declared sound key returned `"1"`; otherwise discard the pack.
   - *Benefit*: Exact parity between TS pack validation and QML pack loading.
   - *Cost*: Any missing or oversized optional `.wav`/`.ogg` disables the pack's visual sprites in QML.
2. **Option B — Graceful degradation (keep stripping invalid `sounds` entries)**: Keep filtering out failing sound entries in `verifyPackSoundsAndAdd` while still calling `addPack`.
   - *Benefit*: Pack remains visually usable even if an audio asset is missing or oversized, while unsafe/oversized sounds remain blocked from playback (`#74`).
   - *Cost*: QML loads packs that Node TS `discoverAvatarPacks` rejects.

### Recommendation
**Option A (Strict pack rejection in QML)** if strict cross-validator parity with AC-1 is desired (`discoverAvatarPacks` and `CompanionWidget` agree on valid packs); **Option B** is also safe if graceful visual fallback is preferred. Both are a ~5-line change + live Quickshell probe update.

---

## Independent Checks Performed on `8e65b0e`
- Live headless Quickshell probe (`STRICT SOUND REJECTION PASS`) — verified `good-pack` (`ok.ogg` 512 B + `max.wav` 524288 B) loaded and `bad-big-pack` (524289 B), `bad-sym-pack` (symlink escape), and `bad-miss-pack` (missing file) were rejected from `availablePacks`.
- `npm run typecheck && npm test` (background task `task-296`, `DONE`) — PASS (`@tomigarchy/companion` + `vendor/t3code` typecheck, Vitest suites, `./tests/test_omarchy_plugin.sh` including invalid non-`idle` `animationDef` Cycle 4 check, packaging/systemd tests, and `=== All Live Smoke Tests PASSED ===`).

**Next**: Re-run `$code-review` on remediation diff `a7a929a..8e65b0e` (or full branch `672f1ea..8e65b0e`), then run `$verify-implementation` on `8e65b0e`.
