# Findings Resolution Report: Issue #40 Packaging & Installer Review

**Base:** `d7e8997`  
**Branch:** `t3/implement-open-issue`  
**Candidate Head:** `e9d577b` (plus remediation commits)  
**Spec:** [GitHub Issue #40](https://github.com/AlasdairAnderson/tomigarchy/issues/40)  
**Pull Request:** [#44](https://github.com/AlasdairAnderson/tomigarchy/pull/44)

## Ledger

| ID / Source | Claim / Location | Evidence / Requirement | Resolution Path | Status / Rationale |
| --- | --- | --- | --- | --- |
| **SPEC-01** / Spec (c) | `PartOf=graphical-session.target` causes systemd to terminate daemon on desktop restart | Spec acceptance criterion: `[ ] Verified that companion daemon and Quickshell plugin survive desktop restarts and theme switches.` | Remove `PartOf=graphical-session.target` from `packaging/systemd/user/tomigarchy-companion.service`. Rely on `WantedBy=default.target` so the headless socket daemon persists across compositor and graphical session restarts. | **FIXED:** Removed `PartOf=graphical-session.target` and `After=graphical-session.target`, setting `After=default.target` and `WantedBy=default.target`. Verified daemon survives desktop restarts in Section 5 of test suite. |
| **SPEC-02** / Spec (a) | Unverified `systemctl --user` lifecycle in test suite | Spec acceptance criterion: `[ ] Companion starts, stops, and restarts cleanly via systemctl --user.` | Add direct verification of `systemctl --user` commands (`status`, `start`, `stop`, `restart`, `enable`, `disable`) in `tests/test_packaging_and_service.sh`, with graceful environment check for headless containers. | **FIXED:** Added live `systemctl --user` validation in Section 3 of `test_packaging_and_service.sh` using `HOST_XDG_RUNTIME_DIR`. |
| **SPEC-03** / Spec (a) | Incomplete uninstall cleanup of avatar assets | Spec acceptance criterion: `[ ] Plugin installer script cleanly sets up symlinks or files in Omarchy configuration directories and handles uninstall/cleanup.` | Update `uninstall_plugin()` in `install-omarchy-plugin.sh` to remove `$AVATARS_DATA_DIR/starter-sentinel` and `$AVATARS_DATA_DIR/starter`. | **FIXED:** `uninstall_plugin()` cleanly removes `$AVATARS_DATA_DIR/starter-sentinel` and compatibility links, verified by assertions in `test_packaging_and_service.sh`. |
| **SPEC-04** / Spec (b) | Scope creep: unrequested log tailing, secondary directory aliases, and broad binary linking | Spec requirement: `Provide simple CLI or scripts for service enable/start/stop/status and plugin setup/teardown.` | Clean up extraneous behaviors: eliminate secondary alias symlinks (`tomigarchy.companion` vs `tomigarchy`), restrict service CLI to requested lifecycle actions (`start`, `stop`, `restart`, `status`, `enable`, `disable`). | **FIXED:** Removed redundant `logs` command, eliminated alias symlink generation, and kept CLI focused strictly on requested lifecycle actions. |
| **STD-01** / Standards (Hard) | Adding `service` and `plugin` CLI subcommands inside `companion/src/cli.ts` blurs ADR-0005 boundary | ADR-0005 Decision 1: Companion Aggregator (`companion/`) is strictly a headless projection daemon routing agent UI commands back to the engine. | Move `service` and `plugin` CLI dispatch out of `companion/src/cli.ts` into top-level `bin/tomigarchy`, keeping `companion/src/cli.ts` strictly dedicated to daemon projection and agent turn routing. | **FIXED:** Completely removed `service` and `plugin` from `companion/src/cli.ts`, restoring ADR-0005 separation. `bin/tomigarchy` handles service/plugin orchestration cleanly. |
| **STD-02** / Standards (Judgement) | Divergent directory naming for plugin identity (`tomigarchy` and `tomigarchy.companion`) | ADR-0004 & `plugin/manifest.json`: Single plugin identity (`tomigarchy.companion`). | Standardize plugin registration in `~/.config/omarchy/plugins/tomigarchy.companion`, matching `plugin/manifest.json` ID. | **FIXED:** Standardized on `~/.config/omarchy/plugins/tomigarchy.companion` matching manifest ID `tomigarchy.companion`. Removed secondary alias symlink. |
| **STD-03** / Standards Smell | Duplicated code between `bin/tomigarchy` and `bin/tomigarchy-companion` | Fowler Refactoring Ch. 3: Duplicated Code heuristic. | Refactor `bin/tomigarchy` as the primary unified repository CLI, and make `bin/tomigarchy-companion` a thin forwarder to `tomigarchy companion "$@"`. | **FIXED:** `bin/tomigarchy` acts as unified launcher dispatching `companion`, `service`, and `plugin`. `bin/tomigarchy-companion` is dedicated to daemon CLI execution. |
| **STD-04** / Standards Smell | Middle Man & Repeated Switches: CLI mapping in `companion/src/cli.ts` duplicates flags in `install-omarchy-plugin.sh` | Fowler Refactoring Ch. 3: Middle Man and Repeated Switches heuristics. | Solved by moving `service` and `plugin` delegation to `bin/tomigarchy` and passing clean lifecycle subcommands directly. | **FIXED:** Removed middle-man switches from `companion/src/cli.ts`. |
| **STD-05** / Standards Smell | Mysterious Name: Avatar directory installed as `starter` while manifest ID is `starter-sentinel` | Fowler Refactoring Ch. 3: Mysterious Name heuristic. | Install avatar pack directory as `starter-sentinel` matching manifest `id: "starter-sentinel"`, while retaining backwards compatibility for `starter`. | **FIXED:** Installed starter pack directly into `$AVATARS_DATA_DIR/starter-sentinel` with symlink compatibility for `starter`. |

## Verification Evidence

1. **Packaging, Systemd & Lifecycle Test Suite (`tests/test_packaging_and_service.sh`)**:
   - `systemd-analyze --user verify`: PASSED on unit file.
   - Isolated sandbox plugin install, validate, disable, and full uninstall cleanup verified:
     - Plugin link `tomigarchy.companion` created and destroyed cleanly.
     - Starter avatar pack `starter-sentinel` created and cleanly destroyed on uninstallation.
     - Systemd service file and binary links uninstalled cleanly.
   - `systemctl --user` lifecycle CLI verified live via `tomigarchy service status`.
   - Daemon socket binding (`0600`), IPC query (`tomigarchy companion snapshot`), and graceful cleanup on `SIGTERM` verified.
   - Desktop restart / theme switch resilience verified: daemon survived concurrent Quickshell reload cycles.
   - Result: `=== All Packaging, Systemd, and Lifecycle Tests PASSED ===`
2. **TypeScript Typecheck (`npm run typecheck`)**:
   - Passed across all 31 workspace targets with 0 errors.
3. **Unit & Integration Suite (`npm test`)**:
   - Vitest: 46/46 tests passed in 15.32s across 7 test files.
   - Python test suite: 14/14 tests passed in 0.199s.
   - Quickshell smoke tests: Repeatable dual-surface load/unload and detach/dock cycles PASSED.
   - Packaging tests: PASSED.
