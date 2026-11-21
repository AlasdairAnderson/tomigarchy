# Isolated Verification Sandbox for Headless Wayland, Omarchy Shell, and Scripted Providers

## Status

**Accepted** — complements [ADR-0005](0005-t3code-engine-orchestration-and-omarchy-companion.md), [ADR-0006](0006-claude-code-and-multi-account-management.md), and [ADR-0007](0007-mid-turn-steering-stop-and-tomigarchy-vocabulary.md).

## Context

Previously, Tomigarchy's shell test scripts (`tests/test_omarchy_plugin.sh`, `tests/test_live_smoke.sh`, and `tests/test_packaging_and_service.sh`) isolated `HOME` and `XDG_*` directories, but still coupled verification to the developer's live host session:

- Quickshell harnesses attached directly to the live host `WAYLAND_DISPLAY`, flashing surfaces and risking focus interference on the user's desktop.
- Packaging checks probed the live host `systemctl --user` bus.
- There was no deterministic, offline way to exercise full-stack turn lifecycles (`running`, `approve`, `answer`, `steer`, `queue`, `stop`, `failed`, `completed`) through the unpatched `vendor/t3code` engine, nor a reusable visual/interactive environment for agent-driven or manual verification.

## Decision

Establish a unified **Verification Sandbox** in repo tooling (`scripts/` + `package.json` scripts, kept strictly out of the production `bin/tomigarchy` CLI) with the following boundaries:

1. **Lightweight Host-Level Isolation**:
   - Each sandbox instance allocates ephemeral `HOME`, `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `XDG_STATE_HOME`, `XDG_CACHE_HOME`, and `XDG_RUNTIME_DIR` directories, isolates audio (`TOMIGARCHY_DISABLE_AUDIO=1`) and host session D-Bus/systemd side effects, and cleans up its entire process group on teardown.
   - Reuses host `sway`, `quickshell`, `/usr/share/omarchy`, and `node` binaries rather than maintaining container/VM images.

2. **Dedicated Headless Wayland Compositor (`sway` primary, nested `Hyprland` fallback)**:
   - UI and visual tests run inside a per-sandbox headless `sway` instance (`WLR_BACKENDS=headless`, `WLR_LIBINPUT_NO_DEVICES=1`) with a minimal self-contained config, a deterministic `1920x1080@60` (scale `1`) virtual output (overridable for HiDPI/multi-monitor checks), and a deterministic seeded `XDG_CONFIG_HOME/omarchy/` theme and `shell.json`.
   - `Hyprland 0.56.2` (Aquamarine 0.15.1) cannot initialize purely headless while a live desktop session holds the DRM seat (`libseat: Device or resource busy` → `Cannot open backend: no allocator available`), so headless `sway` provides true offscreen `wlr-layer-shell-unstable-v1`, `wlr-screencopy`, and `virtual-keyboard` isolation with zero windows on the host desktop. If `sway` is unavailable, the sandbox can fall back to nested `Hyprland` when a host Wayland display exists.
   - Visual verification uses `grim` PNG captures paired with Quickshell/Omarchy IPC introspection and `swaymsg`/`wtype` input where needed.

3. **Two-Tier Quickshell Verification**:
   - **Fast component/plugin tests** (`test:plugin`) keep a minimal `shell.qml` harness with direct `snapshot.json` + mock CLI fixture injection inside the headless compositor.
   - **Full-stack E2E verification** (`test:e2e`) runs the real `omarchy-shell` (`quickshell -n -p "$OMARCHY_PATH/shell"`) inside the headless compositor so plugin discovery, bar docking, and Detached Tomigarchy layer-shell stacking match production.

4. **Two-Tier Fake Provider Seam (Preserving Unpatched `vendor/t3code`)**:
   - To keep `vendor/t3code/` 100% unpatched (ADR-0005), full-stack E2E runs prepend a scripted fake `codex` CLI shim to the sandbox `PATH` that speaks the `codex app-server` protocol.
   - The shim supports both **JSON scenario files** (for deterministic automated E2E suites) and lightweight **prompt directives** (`[approve]`, `[question]`, `[slow]`, `[fail]`) for interactive and agent-driven UI testing.
   - Host provider credentials (`~/.codex`, `~/.claude`, API keys) are blocked by default. Explicit `--live-provider <provider>` opt-in forwards only that single provider's auth into an ephemeral workspace and is never invoked by `npm test`.

5. **Lifecycle, `npm test` Migration, and Diagnostics**:
   - Supports both **ephemeral, parallel-safe one-shot runs** (default for `npm test` and concurrent worktrees) and **managed keep-alive sessions** (`up` / `exec` / `screenshot` / `down`) for multi-step interactive or agent verification.
   - `test:plugin`, `test:smoke`, and `test:packaging` are migrated onto the Verification Sandbox so `npm test` never touches the host Wayland display or host `systemctl --user` bus.
   - Passing ephemeral runs remove their temp directory; failing runs and `--artifacts-dir` runs preserve a structured diagnostic bundle (`screenshots/*.png`, `hyprland.log`, `daemon.log`, `quickshell.log`, `fake-provider.log`, `snapshot.json`).

## Considered Options

- **Docker / `systemd-nspawn` / VM**: Rejected due to heavy image maintenance, GPU/Wayland passthrough complexity, and slower feedback loops compared to reusing host Omarchy/Wayland/Quickshell binaries.
- **Standalone headless `Hyprland`**: Investigated first, but Hyprland 0.56.2 (Aquamarine 0.15.1) cannot initialize purely headless while a live desktop session holds the DRM seat (`libseat: Device or resource busy` → `Cannot open backend: no allocator available`). Using headless `sway` (`WLR_BACKENDS=headless`) gives true invisible offscreen rendering with full `wlr-layer-shell` and `grim` support, with nested `Hyprland` retained only as a fallback.
- **Patching a fake driver into `vendor/t3code`**: Rejected because ADR-0005 mandates an unpatched upstream vendor seam; a `PATH`-level fake CLI shim exercises the real engine protocol with zero vendor diffs.
- **Live provider CLIs in `npm test`**: Rejected due to non-determinism, latency, token cost, and risk of touching real user accounts/credentials.

## Consequences

- `npm test` becomes 100% isolated from the developer's live Omarchy desktop, live companion daemon, and real agent provider accounts.
- Agents and developers gain a reproducible, screenshot-capable, interactive sandbox for verifying Docked and Detached Tomigarchy flows end-to-end.
- Maintaining the fake `codex` CLI shim requires keeping pace with `codex app-server` protocol changes when `vendor/t3code` is upgraded (and adding a fake `claude` shim later if Claude-specific E2E protocol coverage is needed).
