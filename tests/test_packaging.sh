#!/bin/bash
set -euo pipefail
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
sandbox=$(mktemp -d -p /tmp tg-pkg-XXXXXX)
trap 'rm -rf -- "$sandbox"' EXIT
"$repo/packaging/install-runtime.sh" "$sandbox/stage"
export XDG_CONFIG_HOME="$sandbox/config"
export XDG_DATA_HOME="$sandbox/data"
export XDG_STATE_HOME="$sandbox/state"
export TOMIGARCHY_PLUGIN_SOURCE="$sandbox/stage/usr/lib/tomigarchy/plugin"
installer="$sandbox/stage/usr/bin/tomigarchy-plugin"
"$installer" install
"$installer" install
plugin="$XDG_CONFIG_HOME/omarchy/plugins/tomigarchy.companion"
[[ $(readlink -- "$plugin") == "$TOMIGARCHY_PLUGIN_SOURCE" ]]
# Load the staged CLI, not the development checkout.
node "$sandbox/stage/usr/lib/tomigarchy/bin/tomigarchy-companion" help | rg -q 'observe'
node "$sandbox/stage/usr/lib/tomigarchy/bin/tomigarchy-companion" avatars | rg -q 'starter'
if command -v systemd-analyze >/dev/null; then
  # ExecStart resolves against DESTDIR only during staging; verify other unit semantics.
  sed "s|/usr/bin/tomigarchy-companion|$sandbox/stage/usr/bin/tomigarchy-companion|" \
    "$sandbox/stage/usr/lib/systemd/user/tomigarchy-companion.service" > "$sandbox/tomigarchy-companion.service"
  systemd-analyze --user verify "$sandbox/tomigarchy-companion.service"
fi
# Start the actual installed headless runtime with private, empty account storage.
python3 - "$sandbox" <<'DAEMON_CHECK'
import json
import os
from pathlib import Path
import socket
import stat
import subprocess
import sys
import time

root = Path(sys.argv[1])
runtime = root / "runtime"
runtime.mkdir(mode=0o700)
home = root / "home"
home.mkdir()
env = dict(os.environ, HOME=str(home), XDG_RUNTIME_DIR=str(runtime), XDG_CACHE_HOME=str(root / "cache"))
cli = root / "stage/usr/lib/tomigarchy/bin/tomigarchy-companion"
address = runtime / "tomigarchy/companion.sock"
with (root / "daemon.log").open("w+") as log:
    process = subprocess.Popen(["node", str(cli), "daemon"], cwd=home, env=env, stdout=log, stderr=log)
    try:
        deadline = time.monotonic() + 40
        while not address.exists():
            if process.poll() is not None or time.monotonic() >= deadline:
                log.seek(0)
                raise AssertionError("Staged daemon did not start: " + log.read())
            time.sleep(0.1)
        assert stat.S_IMODE(address.stat().st_mode) == 0o600
        def command(payload):
            with socket.socket(socket.AF_UNIX) as client:
                client.settimeout(5)
                client.connect(str(address))
                client.sendall((json.dumps(payload) + "\n").encode())
                with client.makefile() as stream:
                    response = json.loads(stream.readline())
                assert response["ok"], response
                return response
        snapshot = command({"command": "getSnapshot"})["snapshot"]
        assert snapshot["engine"]["connected"], snapshot["engine"]
        command({"command": "observe", "observation": {
            "sessionId": "package-smoke", "providerId": "codex", "execution": "running", "attention": True,
        }})
        snapshot = command({"command": "getSnapshot"})["snapshot"]
        assert snapshot["aggregate"]["priority"] == "attention"
        assert any(s["coverage"] == "observed" for s in snapshot["subjects"])
        command({"command": "observe", "observation": {"sessionId": "package-smoke", "event": "exit"}})
    finally:
        process.terminate()
        try:
            process.wait(timeout=15)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
    assert process.returncode == 0, process.returncode
    assert not address.exists(), "Shutdown left the socket behind"
print("Staged headless daemon startup, observation and shutdown passed")
DAEMON_CHECK
# Exercise Quickshell load/unload from the installed plugin with isolated settings.
TOMIGARCHY_PLUGIN_DIR="$plugin" "$repo/tests/test_omarchy_plugin.sh"
mkdir -p "$XDG_DATA_HOME/tomigarchy/avatars/custom"
printf 'keep\n' > "$XDG_DATA_HOME/tomigarchy/avatars/custom/marker"
"$installer" uninstall
"$installer" uninstall
[[ ! -e $plugin && ! -L $plugin ]]
[[ -f $XDG_DATA_HOME/tomigarchy/avatars/custom/marker ]]
mkdir -p "$plugin"
printf 'keep\n' > "$plugin/marker"
if "$installer" install; then echo 'Unexpectedly replaced an existing plugin' >&2; exit 1; fi
if "$installer" uninstall; then echo 'Unexpectedly removed an existing plugin' >&2; exit 1; fi
[[ -f $plugin/marker ]]
echo 'Packaging install/update/uninstall verification passed'
