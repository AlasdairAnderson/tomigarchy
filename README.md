# Tomigarchy

A native Omarchy avatar companion for managed Codex threads and configured external
terminal sessions. A headless, upstream-tracked T3 engine owns managed execution;
`companion/` combines revisioned `WatchedSubject` snapshots and capability-gated
actions, and `plugin/` renders custom avatars and the activity tray in Quickshell.
See [ADR-0004](docs/adr/0004-headless-t3-engine-and-omarchy-companion.md).

## Install on Omarchy

Requires Node >=24.10, pnpm >=12, Hyprland, Quickshell and the Omarchy shell.
Codex must be installed for managed threads. The VCS Arch package installs a
self-contained source runtime and the complete locked workspace dependencies under `/usr/lib/tomigarchy`;
no development checkout is needed after installation. T3's MIT notice is retained.

```bash
cd packaging
makepkg -si
# Run the following as your desktop user:
tomigarchy-plugin install
omarchy-shell shell rescanPlugins
omarchy plugin enable tomigarchy.companion --section right
systemctl --user daemon-reload
systemctl --user enable --now tomigarchy-companion.service
```

`tomigarchy-plugin install` is repeatable; its symlink follows package updates.
Rebuild/reinstall the package to update, then restart the user service. The
service belongs to the graphical session and inherits its environment; if focus
fails, check that `HYPRLAND_INSTANCE_SIGNATURE` reaches the user service manager.
Use `systemctl --user import-environment HYPRLAND_INSTANCE_SIGNATURE WAYLAND_DISPLAY`
from your desktop terminal before restarting the service if needed.

To remove, disable the widget while it is still installed, then stop the daemon,
remove the user plugin link and uninstall the package:

```bash
omarchy plugin disable tomigarchy.companion
systemctl --user disable --now tomigarchy-companion.service
tomigarchy-plugin uninstall
omarchy-shell shell rescanPlugins
sudo pacman -R tomigarchy-git
```

Config, private state, authentication and custom avatars are retained. The
installer refuses to overwrite or remove an unrelated plugin directory. Files
under `/usr/share/omarchy` are never modified.

## Managed Codex threads

```bash
tomigarchy-companion auth setup cli   # reuse your installed Codex login
# Or: auth setup chatgpt, then auth login, for isolated ChatGPT plan sharing
tomigarchy-companion start --workspace="$PWD" --prompt="Explain this project"
tomigarchy-companion snapshot
```

The tray supports new threads, setup, quick replies/steers and request-bound
approval/answer actions where capabilities permit. Only Codex execution is enabled.
The public API also supports an explicitly authenticated `external-local` engine
endpoint instead of launching its own headless server. No Electron UI is shipped.

## Observe external terminal sessions

Configure lifecycle hooks in the owning agent or terminal to send **complete**
status observations to the local daemon. This is an explicit hook adapter;
Herdr auto-discovery and terminal scraping are not enabled. Registration does
not take control of the external agent or grant inline approval authority.

```bash
tomigarchy-companion observe '{"sessionId":"terminal-123","providerId":"codex","execution":"running","attention":false,"title":"External Codex","windowAddress":"0x123abc"}'
# Send the full status again at least every 15 seconds while observation is healthy.
# When input is required, set attention:true, retaining the actual execution state.
# On a confirmed terminal/session exit:
tomigarchy-companion observe '{"sessionId":"terminal-123","event":"exit"}'
```

JSON may instead arrive on stdin. Generate JSON with a serializer rather than
interpolating titles into shell strings. Use unique session IDs (letters, digits,
`_`, `.`, `-`, maximum 128 characters); they must not be reused by another live
session. `providerId` follows the same format. `execution` is `running`, `idle`,
or `unknown`; `attention` is a separate boolean. Optional `title` and
`workspaceLabel` are display labels of at most 256 characters. Send no transcripts,
prompts, tokens or credentials. Extra fields are discarded. Hooks are processed
in delivery order; the owning integration must serialize updates per session.

Obtain the owning window's address from `hyprctl activewindow -j` **when the
session starts in that terminal**, not when a background heartbeat happens.
Optionally include `tmuxPane` (such as `%7`) for a pane in that terminal's tmux
session. Focus validates that the window still exists, selects the tmux window
and pane when specified, then asks Hyprland to focus that exact window. Without
an address, observation still works but focus is unavailable. The tray's Focus
button and `tomigarchy-companion focus <subjectId>` use the same route. Observed
attention is displayed with instructions to return to the terminal; approval and
reply controls are capability-gated.

A hook lease lasts 30 seconds. Missing updates mark the subject stale, preserving
its last execution rather than reporting completion. A complete new observation
renews the lease. Only an explicit exit removes the session. Stale targets can
still be focused after the window is checked; after daemon restart, retained
subjects remain stale and cannot focus until their hooks register again.

## Custom avatars and privacy

Install a pack's `avatar.json` and sprite sheet under
`${XDG_DATA_HOME:-~/.local/share}/tomigarchy/avatars/<pack-id>/`, then choose it in
the tray. See [the avatar contract](avatars/README.md) for animation rows,
validation and fallback behavior. The starter avatar ships with both daemon and
plugin. User packs take precedence over bundled packs with the same ID.

Tomigarchy keeps isolated XDG config/data/state/runtime paths with private
`0700` directories and `0600` state, secrets and socket files. Quickshell receives
normalized, redacted presentation metadata rather than tokens or transcripts.
The atomic checkpoint restores known subjects as stale after a daemon restart.
A disconnected managed engine retains stale state; restart the daemon to reconnect.

## Develop and verify

```bash
pnpm run install:workspace
pnpm run typecheck
pnpm --dir vendor/t3code --filter @tomigarchy/companion run typecheck
pnpm run test
# Individual checks:
pnpm run test:companion
pnpm run test:plugin
pnpm run test:packaging
```

The full suite includes deterministic companion tests, historical Python bridge
regressions, live Quickshell load/unload in an isolated home, and staged runtime
install/update/uninstall checks against the installed Omarchy host. Packaging
checks copy runtime dependencies into a temporary directory and need disk space.
They do not change your active bar, enable services, or install a system package.
For a manual desktop check, follow the installation steps, register a real
terminal window via the hook, set attention, click Focus, stop hook updates for
30 seconds, then send exit and follow the removal steps. Live Codex inference
requires your configured login and is not part of the offline test suite.

The previous root Python bridge is retained until its protocol behavior is fully
replaced. It is an earlier read-only experiment, documented in
[the archive](docs/archive/stdio-bridge.md), and is not launched by the packaged daemon.
