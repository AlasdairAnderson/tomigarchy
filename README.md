# Tomigarchy

An Omarchy agent companion in development. The first implemented increment is a
**read-only Codex app-server bridge**, supplying thread state for a future desktop
companion. It integrates with the agent/harness, not ChatGPT web conversations.
Claude and other providers are deferred; the shared state module is provider-independent.

The expanded companion now runs above an **upstream-tracked headless T3 engine**
(`vendor/t3code`, MIT-licensed from `pingdotgg/t3code` without Electron/React/mobile/marketing
apps) paired with the `@tomigarchy/companion` `WatchedSubject` aggregator (`companion/`),
recorded in [ADR-0004](docs/adr/0004-headless-t3-engine-and-omarchy-companion.md)
(superseding [ADR-0003](docs/adr/0003-shared-codex-owner-with-omarchy-panel.md)).
The headless engine and companion use Tomigarchy's own identity (`tomigarchy` / `Tomigarchy`,
`tomigarchy://pair`, and private `0700`/`0600` XDG paths under `tomigarchy/`), never reading
`~/.t3` directly unless explicitly pointed at a running local server endpoint.

```bash
pnpm run install:workspace
pnpm run typecheck
pnpm run test
pnpm run build:engine
```

The companion package exports `createCompanion()` for deterministic state aggregation
and `startCompanionRuntime()` for the default headless engine. Pass an engine configuration
with `mode: "external-local"`, `endpoint`, and an explicit `bearerToken` or `bootstrapToken`
to connect to an existing local server. Only Codex execution is enabled in this increment.
The runtime writes a private atomic companion checkpoint under Tomigarchy's XDG state
folder, preserving acknowledgements and restoring retained subjects as stale until a
fresh engine snapshot arrives. Standalone `createCompanion()` is in memory unless given
`stateFile`. A disconnected runtime retains stale subjects; recreate the runtime to reconnect.

The Python stdio bridge below remains an earlier read-only experiment.

## Use with a harness

Requires Linux, Python 3.11+ and an installed Codex CLI. No Python dependencies.
The first integration was checked with `codex-cli 0.165.0`.

Configure your harness's app-server executable/arguments to run this command
from this checkout, instead of its usual `codex app-server`:

```bash
python -m tomigarchy bridge -- codex app-server --stdio
```

For a harness running elsewhere, use an absolute Python executable and set
`PYTHONPATH` to this checkout. The harness must support configuring its app-server
command; this repo does not automatically reconfigure T3 Code, the Codex TUI,
or the desktop app. No desktop settings have been changed.

The bridge passes input/output bytes through unchanged. The harness remains
responsible for initialization, model requests, sign-in, permissions, and sandbox
configuration. Sign into Codex normally using its supported ChatGPT sign-in;
the bridge does not access credential files or introduce a separate inference API.
It does not itself log in, start turns, resume history or answer approvals.
An existing API-key configuration also remains unchanged; the bridge cannot
turn API billing into subscription billing.

Inspect status from another terminal:

```bash
python -m tomigarchy status
```

Snapshots live in `${XDG_STATE_HOME:-~/.local/state}/tomigarchy/observations/`.
Use `--state-dir /absolute/private/path` before `bridge` or `status` to override.
New snapshot directories are mode 0700 and files are mode 0600. When choosing an
existing directory, keep its ownership and permissions private.

Each bridge process publishes one atomic, versioned JSON file with an epoch,
sequence, revision, connection health, expiry and thread observations. Multiple
connections have separate files: consumers must not pick an arbitrary connection's
view as authoritative for the same thread. `--environment` identifies the machine;
`--instance` identifies the account/configuration scope and defaults to a hash of
the resolved `CODEX_HOME` path. Use separate Codex configuration directories or
explicit instance IDs for separate accounts; account switching within a running
bridge is not supported.

Consumers must honor `expiresAt` on every read, including when the file stops
changing. The `status` command applies expiry. A new bridge uses a new epoch;
old records stay stale until removed by the user. Shutdown marks observations
stale, and leases expire after ten seconds if the process is killed abruptly.
Unchanged quiet turns stay running while their connection is healthy.
When the harness closes stdin, the bridge allows up to five seconds for app-server
to drain before terminating the child process group; signals are also handled.

## Observation contract

The bridge observes only messages delivered on **its own app-server connection**.
It does not scan transcripts, attach to unrelated sessions, call private ChatGPT
endpoints or discover web chats. Configure the owning harness to use the bridge
before expecting live status. Suppressed notifications reduce coverage: the
harness must allow thread status/lifecycle, turn lifecycle and request-resolution
notifications for accurate observations.

The adapter retains thread/turn IDs, execution, latest outcome, pending request
identities and waiting flags. An attention request can coexist with running work;
completion does not clear a question without a resolution event. Status flags can
indicate waiting even when the underlying request ID is unavailable. A failed
turn differs from an integration error. `notLoaded` or lost connectivity means
stale, never successful completion. The latest result is retained across a new
turn; this first increment has no acknowledgement/control interface.

No titles, workspace paths, prompts, command bodies, tool output or tokens are
written to snapshots. Raw JSONL frames are observed only in memory with a 2 MiB
limit. Oversized/invalid frames still pass through, but make observation health
false and all state stale for that connection until restart. Snapshot publication
failure emits a fixed stderr diagnostic and leaves protocol forwarding running;
prior leases expire. Codex's own stderr is inherited unchanged.

This increment supplies the full dual-surface desktop companion (bar widget + detachable floating pet),
packaged with a systemd user service and Omarchy plugin registration script.

## Desktop Companion Packaging & Installation

### 1. Install & Register Plugin

Register the Quickshell plugin into Omarchy and install the background systemd user service:

```bash
# Register plugin, install starter avatar pack, link user binaries, and install user service
./install-omarchy-plugin.sh

# Or install and immediately enable in Omarchy bar and start background service
./install-omarchy-plugin.sh --enable
```

To inspect installation status:

```bash
./install-omarchy-plugin.sh --status
# Or via CLI
tomigarchy plugin status
```

To clean up / uninstall:

```bash
./install-omarchy-plugin.sh --uninstall
```

### 2. Systemd User Service & Background Daemon

The companion runs as a systemd user service (`packaging/systemd/user/tomigarchy-companion.service`), binding to `$XDG_RUNTIME_DIR/tomigarchy/companion.sock` and writing `$XDG_STATE_HOME/tomigarchy/snapshot.json`:

```bash
# Start / stop / restart / check status via CLI
tomigarchy service start
tomigarchy service status
tomigarchy service restart
tomigarchy service stop

# Or standard systemctl commands
systemctl --user status tomigarchy-companion.service
systemctl --user restart tomigarchy-companion.service
```

### 3. Foreground / Manual Companion Execution

```bash
# Run daemon in the foreground
tomigarchy companion serve

# Query live snapshot
tomigarchy snapshot
```

## Verify

```bash
python -m unittest discover -s tests -v
python scripts/smoke_codex.py
```

The smoke check initializes the real installed app-server and creates an ephemeral
thread without starting a model turn. It verifies protocol compatibility and the
status feed, not inference entitlement or a paid subscription. Tests exercise
turns, approvals, disconnects, framing, privacy and subprocess forwarding without
network inference.

See [issue #1](https://github.com/AlasdairAnderson/tomigarchy/issues/1),
[the state architecture](docs/adr/0001-provider-independent-thread-state.md), and
[the bridge decision](docs/adr/0002-codex-first-stdio-observation.md).
Protocol source: [official Codex app-server documentation](https://learn.chatgpt.com/docs/app-server).
