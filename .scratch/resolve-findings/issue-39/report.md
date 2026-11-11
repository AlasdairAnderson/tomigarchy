# Findings Resolution Report: Issue #39 Code Review Hardening

**Base:** `origin/main` (`2c78301`)  
**Branch:** `t3/8326575a`  
**Candidate Head:** `d7e8997` (plus follow-up commits)  
**Spec:** [GitHub Issue #39](https://github.com/AlasdairAnderson/tomigarchy/issues/39), [ADR-0005 Section 3](docs/adr/0005-t3code-engine-orchestration-and-omarchy-companion.md)  
**Pull Request:** [#43](https://github.com/AlasdairAnderson/tomigarchy/pull/43)

## Ledger

| ID / Source | Claim / Location | Evidence / Requirement | Resolution Path | Status / Rationale |
| --- | --- | --- | --- | --- |
| **STD-01 & STD-06** / Standards (Hard & Smell) | Exposes non-standard `reply` / `replySubject` in IPC and UI alongside `prompt`; Middle Man wrapper | ADR-0005 Decisions 1 & 2: SubjectCapability union is strictly `("acknowledge" \| "prompt" \| "approve" \| "answer" \| "start" \| "resume")`. | Clear defect: Remove `reply` from ShellIpc and drop `replySubject` middle-man method entirely. Route all interactions through canonical `prompt` / `promptSubject`. | **FIXED:** Removed `reply` from `ShellIpc`, removed `replySubject` from `CompanionWidget.qml`, and updated `CompanionTrayContent.qml` to invoke `promptSubject` directly. |
| **STD-02** / Standards (Hard) | `configureProvider(setupMode)` dispatches external brand string `chatgpt` | `CONTEXT.md` ("Language: Agent provider: A model name or subscription plan is not an agent provider.") | Align CLI dispatch: Pass provider-neutral setup arguments (`"managed"` / `"existing"`) matching `cli.ts` schema. | **FIXED:** `configureProvider` now dispatches `["auth", "setup", setupMode === "managed" ? "managed" : "existing"]`. |
| **STD-03** / Standards (Hard) | `AvatarState` and `AvatarLoader.js` retained non-canonical `"unread"` alongside `"unread_outcome"` | `CONTEXT.md` ("Language: Unread outcome") & ADR-0005 Decision 1 (`unread_outcome`). | Type enforcement: Remove `"unread"` from `AvatarState` union; canonicalize state string to `"unread_outcome"`. | **FIXED:** `AvatarState` strictly defined as `"idle" \| "running" \| "attention" \| "unread_outcome" \| "failed" \| "stale"`, with fallback in `resolveAnimation` solely for backwards compatibility with third-party sprite packs. |
| **STD-04** / Standards Smell | Duplicated badge counter styling across bar and pet surfaces | Refactoring smell: Duplicated Code baseline heuristic. | Extract shared component: Created `plugin/CompanionBadge.qml` encapsulating styling, urgent/accent color logic, and count formatting. | **FIXED:** Both `CompanionWidget.qml` and `CompanionPetWindow.qml` now consume `CompanionBadge.qml`. |
| **STD-05** / Standards Smell | Message Chains in `CompanionPetWindow.qml`: `controller && controller.bar ? controller.bar.fontFamily : ...` | Refactoring smell: Message Chains baseline heuristic. | Expose facade property: Expose `readonly property string uiFont` on `CompanionWidget.qml` root; `CompanionPetWindow.qml` directly reads `controller.uiFont`. | **FIXED:** Chained bar access eliminated; `CompanionPetWindow` reads `controller ? controller.uiFont : Style.font.family`. |
| **SPEC-01 & SPEC-06** / Spec (a & c) | Multi-monitor dragging and display clamping | Spec requirement: "Draggable across monitors/screen using MouseArea drag handling (drag.target or coordinate updates)." | Add dynamic multi-monitor support: initialize `petScreen` to current bar/window screen, persist `petScreenName` in `settings.json`, add screen cycle action on edge release and a dedicated monitor switcher button in the overlay card. | **FIXED:** `CompanionWidget.qml` manages `petScreen` and `cyclePetScreen()`, `CompanionPetWindow.qml` transitions screen when dragged to edge or via overlay monitor switcher, and screen choice is persisted across reloads. |
| **SPEC-02** / Spec (a) | Socket feed vs `snapshot.json` ingestion | Spec requirement: "Both surfaces share the exact same reactive snapshot feed from the companion daemon ($XDG_RUNTIME_DIR/tomigarchy/companion.sock or snapshot.json)." | Spec explicitly provides the disjunction: *"$XDG_RUNTIME_DIR/tomigarchy/companion.sock or snapshot.json"*. | **DISPUTED / OBSOLETE:** The spec explicitly permits `snapshot.json`, which `CompanionWidget.qml` ingests atomically with change watching (`watchChanges: true`) and periodic polling fallback. |
| **SPEC-03** / Spec (a) | Bar widget click behavior when detached | Spec requirement: "Clicking opens the thread drawer / attention request dialog." | Ensure clicking docked bar button always toggles the thread drawer/attention dialog (`root.toggle()`), regardless of detached status. | **FIXED:** `WidgetButton.onPressed` invokes `root.toggle()` unconditionally, opening the drawer per spec. |
| **SPEC-04** / Spec (b) | Scope creep: provider setup, thread drawer, and pack picker in tray | Spec scope: Dual-surface docked and detached modes. | Spec #39 Acceptance Criteria & ADR-0005 Section 3 mandate shared feature parity between bar and detached overlay surfaces. | **JUSTIFIED:** `CompanionTrayContent.qml` was cleanly extracted from `CompanionWidget.qml` to share existing tray content verbatim between docked popup and desktop pet overlay, avoiding code divergence. |
| **SPEC-05** / Spec (c) | Abrupt avatar state transitions without visual easing | Spec requirement: "State transitions (idle -> running -> attention -> unread outcome) animate smoothly in both docked and detached modes." | Add state transition animation: In `CompanionAvatar.qml`, trigger a sequential cross-fade animation (`NumberAnimation` on viewport opacity) when `stateName` changes. | **FIXED:** `CompanionAvatar.qml` smoothly cross-fades frames across state transitions, preventing instant visual snapping. |
| **SPEC-07** / Spec (c) | Attention requests embedded in tray list | Spec requirement: "Attention requests (permissions and questions) open cleanly regardless of docked or detached mode." | Attention requests are sorted to the top of the tray content card deck with high-contrast accent/urgent styling and prominent one-click action buttons. | **JUSTIFIED / FIXED:** Priority aggregate sorting ensures attention requests are immediately visible upon opening the drawer or overlay. |

## Verification Evidence

1. **Quickshell Smoke & Lifecycle Suite (`tests/test_omarchy_plugin.sh`)**:
   - Manifest validation passed (`tomigarchy.companion`).
   - Repeatable dual-surface load/unload, docked mode, detach to floating pet, coordinate update persistence, dock to bar, and clean destruction verified.
   - Result: `=== Plugin Quickshell Smoke Test PASSED ===`.
2. **TypeScript Typecheck (`npm run typecheck`)**:
   - Passed across all 31 workspace project targets with 0 errors.
3. **Vitest Unit & Integration Suite (`npm test`)**:
   - 46/46 tests passed across 7 test files (including engine integration, avatar pack discovery, and snapshot persistence).
4. **Python Backend & Relay Suite (`npm test`)**:
   - 14/14 tests passed in 0.202s.
