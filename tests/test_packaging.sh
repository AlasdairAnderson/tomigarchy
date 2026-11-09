#!/bin/bash
set -euo pipefail
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
sandbox=$(mktemp -d)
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
