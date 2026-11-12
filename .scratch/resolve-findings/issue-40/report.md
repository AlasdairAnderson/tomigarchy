# Findings Resolution Report: Issue #40 Packaging & Installer Review

**Base:** `d7e8997`  
**Branch:** `t3/implement-open-issue`  
**Candidate Head:** `89e2ced` (plus follow-up fixes)  
**Spec:** [GitHub Issue #40](https://github.com/AlasdairAnderson/tomigarchy/issues/40)  
**Pull Request:** [#44](https://github.com/AlasdairAnderson/tomigarchy/pull/44)

## Ledger

| ID / Source | Claim / Location | Evidence / Requirement | Resolution Path | Status / Rationale |
| --- | --- | --- | --- | --- |
| **SPEC-01** / Spec (c) | Systemd unit ordering hazard with `After=default.target` and `WantedBy=default.target` | `systemd.unit(5)` & issue criteria: companion starts, stops, and restarts cleanly via `systemctl --user`. | Remove `After=default.target` to eliminate ordering cycle against `WantedBy=default.target`. Set `ExecStart=/bin/sh -c 'exec "$(command -v tomigarchy 2>/dev/null || echo %h/.local/bin/tomigarchy)" companion serve'` to allow generic binary resolution. | **FIXED:** Verified with direct `systemd-analyze --user verify` on `packaging/systemd/user/tomigarchy-companion.service` passing with 0 errors/warnings. |
| **SPEC-02** / Spec (a) | Missing `omarchy-plugin.json` manifest | Spec requirement: `Provide an installer script or manifest (install-omarchy-plugin.sh / omarchy-plugin.json)` | Create `omarchy-plugin.json` at repository root referencing the Quickshell bar widget entrypoint and manifest schema. | **FIXED:** Created `omarchy-plugin.json` at root matching `plugin/manifest.json`. |
| **SPEC-03** / Spec (a) | Plugin registration target mismatch (`tomigarchy` vs `tomigarchy.companion`) | Spec requirement: `register the Tomigarchy companion Quickshell plugin into Omarchy (~/.config/omarchy/plugins/tomigarchy or standard Omarchy shell paths)` | In `install-omarchy-plugin.sh`, register primary symlink as `~/.config/omarchy/plugins/tomigarchy` with alias `tomigarchy.companion`. | **FIXED:** Cleanly creates `tomigarchy` and alias `tomigarchy.companion` during installation, and removes both on uninstallation. |
| **SPEC-04** / Spec (b) | Scope creep: extra standalone binary `bin/tomigarchy-companion` | Spec requirement: `Service executes tomigarchy companion serve under the user session.` | Remove redundant duplicate binary `bin/tomigarchy-companion` and route all commands through unified `bin/tomigarchy`. | **FIXED:** Deleted `bin/tomigarchy-companion`. `bin/tomigarchy` handles all CLI, service, and plugin operations. |
| **SPEC-05** / Spec (b) | Scope creep: unrequested asset directory renaming (`starter-sentinel` vs `starter`) | Spec requirement: `Ensure asset paths (avatar packs, sprites) resolve properly from XDG data directories ($XDG_DATA_HOME/tomigarchy/avatars).` | Install directly to `$XDG_DATA_HOME/tomigarchy/avatars/starter` matching the source structure and remove complex symlink aliasing. | **FIXED:** Staged into `$AVATARS_DATA_DIR/starter` directly, cleanly removed on uninstall. |
| **STD-01** / Standards (Hard) | Command vocabulary drift: `bin/tomigarchy` advertised `reply` instead of `prompt`, omitted `acknowledge` | ADR-0005 (§1, §2) & `CONTEXT.md`: Canonical command set is `prompt`, `acknowledge`, `start`, `approve`, `answer`, `resume`, `auth`, `avatars`. | Update `bin/tomigarchy` help text and routing to present `prompt` and `acknowledge` as canonical commands. | **FIXED:** Added `companion prompt`, `companion acknowledge`, and `companion avatars` to `bin/tomigarchy` help. |
| **STD-02** / Standards (Hard) | ADR-0005 boundary violation: `plugin enable/disable` coupled with systemd service lifecycle | ADR-0005 Decision 1: Separation of concerns between daemon projection and UI presentation plugin. | Decouple `enable_plugin()` and `disable_plugin()` in `install-omarchy-plugin.sh` so they only interact with Omarchy bar shell state (`omarchy-plugin-enable`/`disable`), leaving service management strictly to `tomigarchy service` or `systemctl --user`. | **FIXED:** Removed `systemctl --user` invocations from `enable_plugin` and `disable_plugin`. |
| **STD-03** / Standards Smell | Repeated switches in `bin/tomigarchy` for plugin flags | Fowler Refactoring Ch. 3: Repeated Switches heuristic. | Forward subcommands directly as flags in `bin/tomigarchy` (`--${action}`) to `install-omarchy-plugin.sh`, avoiding switch duplication. | **FIXED:** Eliminated duplicated switch in `bin/tomigarchy` plugin forwarding. |

## Verification Evidence

1. **Packaging, Systemd & Lifecycle Suite (`tests/test_packaging_and_service.sh`)**:
   - `systemd-analyze --user verify`: PASSED with 0 warnings/errors directly on `packaging/systemd/user/tomigarchy-companion.service`.
   - Isolated sandbox plugin install, validate, and full uninstall cleanup verified:
     - Plugin link `tomigarchy` and alias `tomigarchy.companion` created and uninstalled cleanly.
     - Starter avatar pack staged into `$XDG_DATA_HOME/tomigarchy/avatars/starter` and completely cleaned on uninstall.
     - Systemd service file and binary links uninstalled cleanly.
   - `systemctl --user` lifecycle CLI verified live via `tomigarchy service status`.
   - Daemon socket binding (`0600`), IPC query (`tomigarchy companion snapshot`), and graceful cleanup on `SIGTERM` verified.
   - Desktop restart / theme switch resilience verified: daemon survived concurrent Quickshell reload cycles.
   - Result: `=== All Packaging, Systemd, and Lifecycle Tests PASSED ===`
2. **TypeScript Typecheck (`npm run typecheck`)**:
   - Passed across all 31 workspace targets with 0 errors.
3. **Unit, Integration, and Quickshell Suite (`npm test`)**:
   - Vitest: 46/46 tests passed across 7 test files in 15.31s.
   - Python test suite: 14/14 tests passed in 0.199s.
   - Quickshell smoke tests: Repeatable dual-surface load/unload and detach/dock cycles PASSED.
   - Packaging tests: PASSED.
