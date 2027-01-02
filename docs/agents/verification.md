# Verification

All runtime, UI, and end-to-end verification in this repository MUST run inside the **Verification Sandbox** (`scripts/sandbox/tomigarchy-sandbox.sh`, [ADR-0008](../adr/0008-isolated-verification-sandbox.md)).

## Hard isolation rules

- **Never** attach Quickshell or `omarchy-shell` to the host `WAYLAND_DISPLAY`.
- **Never** start, stop, or probe the host `systemctl --user` bus or live companion daemon.
- **Never** use real host provider credentials (`codex` / `claude`) during verification unless the user explicitly authorizes `--live-provider <provider>`.
- **Never** patch `vendor/t3code/` to stub providers; use the sandbox's `PATH`-level fake `codex` shim.

## Fresh-worktree prerequisite

Before running any Verification Sandbox command or test suite in a fresh git worktree, install the vendored T3 Code workspace dependencies:

```bash
npm run install:workspace
```

Fresh worktrees do not carry `vendor/t3code/node_modules`, so skipping this step causes Companion daemon and Verification Sandbox runs to fail with missing-package errors.

## Running verification journeys

### Multi-step interactive & visual verification (preferred for `verify-implementation`)

```bash
# 1. Boot an isolated headless sway + companion daemon + real omarchy-shell session
npm run sandbox -- up --session <work-id> --with-daemon --with-shell

# 2. Run commands, inspect IPC, or drive journeys inside the sandbox
npm run sandbox -- exec --session <work-id> -- tomigarchy companion snapshot
npm run sandbox -- exec --session <work-id> -- "$OMARCHY_PATH/bin/omarchy-shell" shell listPlugins

# 3. Capture visual evidence (PNG via grim) into the verification scratch dir
npm run sandbox -- screenshot --session <work-id> .scratch/verification/<work-id>/step-1.png

# 4. Always tear down when done (optionally preserving logs + snapshot.json)
npm run sandbox -- down --session <work-id> --artifacts-dir .scratch/verification/<work-id>/sandbox-artifacts
```

Use `--output-mode <WxH@RHz>` and `--output-scale <scale>` on `up` / `run` when verifying HiDPI or alternate display geometries.

### Triggering deterministic provider states

The sandbox's fake `codex` shim drives the unpatched `vendor/t3code` engine deterministically:

- **Prompt directives** (usable directly from CLI or UI composer):
  - `[approve]` — emits a command-execution approval Attention Request
  - `[question]` — emits a structured user-input Attention Request (`kind: "answer"`)
  - `[slow]` — keeps the turn `running` (advertising `stop`) until steered with `[complete]` or stopped (`interrupted`)
  - `[fail]` — settles the turn as `failed`
  - Any other text — completes cleanly with an echoed assistant reply
- **Scenario files**: pass `--scenario <path.json>` to `up` or `run` for multi-turn scripted sequences.

### One-shot automated & supporting suites

- Full-stack E2E (`omarchy-shell` + `grim` + unpatched engine + fake `codex`): `npm run test:e2e`
- Full isolated test suite (companion, Python, plugin, packaging, smoke): `TMPDIR=/tmp npm test`
- Typecheck gate: `npm run typecheck`

## Evidence & cleanup

- Store verification reports (`report.md`) and screenshots in `.scratch/verification/<work-id>/` (kept out of commits unless explicitly requested).
- Always run `npm run sandbox -- down --session <work-id>` on exit so no headless compositor, daemon, or shell process is left running.
