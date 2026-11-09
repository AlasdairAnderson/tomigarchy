# Terminal Focus acceptance probe

From an unlocked, awake Omarchy session with the supported Lua Hyprland
interface, install workspace dependencies (`pnpm install:workspace`), then run:

```sh
python3 tests/probes/terminal_focus.py --output .scratch/verification/issue-25/live-$(date +%s)
```

The output directory must be new. Keep failed attempts for diagnosis. The probe
exits nonzero on setup, product or cleanup failure; `probe.json` also records its
verdict. It records HEAD, any tracked implementation diff, desktop/tool versions,
CLI responses and independent native read-back. For delivery evidence, run on a
committed candidate. `native.jsonl` contains transparent native process-boundary
logging; no successful command responses are simulated.

The probe creates an isolated companion HOME/XDG state and a short private
runtime directory linked to the existing Hyprland connection. It starts the
candidate daemon, two owned foot windows and one uniquely named default-server
tmux session. It moves the target to a temporary named workspace and starts from
the other window/workspace, tmux window and pane. Assertions cover exact focus,
window-only operation without tmux execution, a real missing pane, lease expiry,
restart without authority, renewed registration, approval rejection and a closed
window with no pane-selection effect. CLI failures must preserve watched work.
Deterministic native failures and unsafe inputs are covered by
`companion/test/terminal-focus-command.test.ts` through the CLI/socket contract.

Only owned fixture processes and the uniquely named tmux session are stopped.
Temporary directories are removed and the previous focus is restored when the
window still exists. A desktop lock or concurrent user focus change can prevent
the read-back assertions; failures remain failures and are recorded. The probe
does not change desktop configuration or certify other Hyprland versions,
package-manager transactions or pointer-driven tray interaction.
