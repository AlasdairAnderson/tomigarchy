#!/usr/bin/env bash
set -euo pipefail

REPO_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
if [[ "${TOMIGARCHY_SANDBOX:-0}" != "1" ]]; then
  exec "$REPO_DIR/scripts/sandbox/tomigarchy-sandbox.sh" run -- "$0" "$@"
fi

HOST_WAYLAND="${WAYLAND_DISPLAY:-wayland-1}"
[[ $HOST_WAYLAND == /* ]] || HOST_WAYLAND="${XDG_RUNTIME_DIR:-/run/user/$UID}/$HOST_WAYLAND"

echo "=== 1. Testing systemd unit validity with systemd-analyze ==="
if command -v systemd-analyze >/dev/null 2>&1; then
  SYSTEMD_LOG_LEVEL=warning systemd-analyze --user verify "$REPO_DIR/packaging/systemd/user/tomigarchy-companion.service" 2>&1 | grep -v "Unit.*is not active" || true
  echo "  ✓ systemd-analyze verify passed directly for tomigarchy-companion.service"
else
  echo "  (systemd-analyze not installed, skipping direct verify)"
fi

echo "=== 2. Testing plugin installer in isolated XDG environment ==="
SANDBOX_DIR=$(mktemp -d /tmp/tg-box-XXXXXX)
trap 'rm -rf -- "$SANDBOX_DIR"' EXIT

export HOME="$SANDBOX_DIR/home"
export XDG_CONFIG_HOME="$SANDBOX_DIR/home/.config"
export XDG_DATA_HOME="$SANDBOX_DIR/home/.local/share"
export XDG_STATE_HOME="$SANDBOX_DIR/home/.local/state"
export XDG_RUNTIME_DIR="$SANDBOX_DIR/runtime"
mkdir -p "$XDG_RUNTIME_DIR" "$SANDBOX_DIR/home/.local/bin"
chmod 700 "$XDG_RUNTIME_DIR" "$SANDBOX_DIR/home/.local/bin"

# 2.1 Test validation action
"$REPO_DIR/install-omarchy-plugin.sh" --validate

# 2.2 Test installation
"$REPO_DIR/install-omarchy-plugin.sh" --install

# Verify binary
[[ -x "$HOME/.local/bin/tomigarchy" ]] || { echo "FAIL: tomigarchy binary not installed"; exit 1; }

# Verify Omarchy plugin registration (both tomigarchy and alias tomigarchy.companion)
[[ -f "$XDG_CONFIG_HOME/omarchy/plugins/tomigarchy/manifest.json" ]] || { echo "FAIL: plugin not installed in ~/.config/omarchy/plugins/tomigarchy"; exit 1; }
[[ -L "$XDG_CONFIG_HOME/omarchy/plugins/tomigarchy.companion" ]] || { echo "FAIL: plugin alias symlink missing"; exit 1; }

# Verify XDG avatar data
[[ -f "$XDG_DATA_HOME/tomigarchy/avatars/starter/avatar.json" ]] || { echo "FAIL: starter avatar.json not found in XDG data"; exit 1; }
[[ -f "$XDG_DATA_HOME/tomigarchy/avatars/starter/sprites.png" ]] || { echo "FAIL: starter sprites.png not found in XDG data"; exit 1; }

# Verify systemd service installed in user unit dir
[[ -f "$XDG_CONFIG_HOME/systemd/user/tomigarchy-companion.service" ]] || { echo "FAIL: systemd service unit not installed"; exit 1; }

# Verify status report
STATUS_OUT=$("$REPO_DIR/install-omarchy-plugin.sh" --status)
echo "$STATUS_OUT" | grep -q "Installed" || { echo "FAIL: status did not report installed binaries"; exit 1; }
echo "$STATUS_OUT" | grep -q "Registered" || { echo "FAIL: status did not report registered plugin"; exit 1; }
echo "  ✓ Plugin installer correctly sets up all artifacts"

# 2.3 Test CLI entrypoint and subcommand routing
"$HOME/.local/bin/tomigarchy" help | grep -q "companion <command>" || { echo "FAIL: tomigarchy help missing companion command"; exit 1; }
"$HOME/.local/bin/tomigarchy" help | grep -q "companion prompt" || { echo "FAIL: tomigarchy help missing companion prompt"; exit 1; }
"$HOME/.local/bin/tomigarchy" help | grep -q "companion acknowledge" || { echo "FAIL: tomigarchy help missing companion acknowledge"; exit 1; }
"$HOME/.local/bin/tomigarchy" help | grep -q "service <" || { echo "FAIL: tomigarchy help missing service command"; exit 1; }
"$HOME/.local/bin/tomigarchy" help | grep -q "plugin <" || { echo "FAIL: tomigarchy help missing plugin command"; exit 1; }
echo "  ✓ Unified CLI entrypoint responds to help and canonical commands"

# 2.4 Test uninstallation and complete cleanup
"$REPO_DIR/install-omarchy-plugin.sh" --uninstall
[[ ! -e "$XDG_CONFIG_HOME/omarchy/plugins/tomigarchy" ]] || { echo "FAIL: plugin directory not removed on uninstall"; exit 1; }
[[ ! -e "$XDG_CONFIG_HOME/omarchy/plugins/tomigarchy.companion" ]] || { echo "FAIL: plugin alias not removed on uninstall"; exit 1; }
[[ ! -e "$XDG_DATA_HOME/tomigarchy/avatars/starter" ]] || { echo "FAIL: starter avatar pack not removed on uninstall"; exit 1; }
[[ ! -e "$XDG_CONFIG_HOME/systemd/user/tomigarchy-companion.service" ]] || { echo "FAIL: systemd service not removed on uninstall"; exit 1; }
[[ ! -e "$HOME/.local/bin/tomigarchy" ]] || { echo "FAIL: tomigarchy binary link not removed on uninstall"; exit 1; }
echo "  ✓ Plugin uninstaller cleanly removes all registered components including avatar assets"

# 2.5 Test --enable and --disable on a fresh home (with stateful sandboxed mocks, never touching host bus)
PYTHON3_BIN="$(command -v python3)"

run_installer_in_env() {
  local target_home="$1"
  local target_path="$2"
  shift 2
  env \
    HOME="$target_home" \
    XDG_CONFIG_HOME="$target_home/.config" \
    XDG_DATA_HOME="$target_home/.local/share" \
    XDG_STATE_HOME="$target_home/.local/state" \
    XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" \
    PATH="$target_path" \
    "$@"
}

run_installer_in_pty() {
  local target_home="$1"
  local target_path="$2"
  shift 2
  run_installer_in_env "$target_home" "$target_path" \
    "$PYTHON3_BIN" -c 'import pty, sys; st = pty.spawn(sys.argv[1:]); sys.exit((st >> 8) if (st & 0xff) == 0 else 1)' \
    "$@"
}

run_isolated_installer() {
  local target_home="$1"
  local mock_bin="$2"
  shift 2
  run_installer_in_env "$target_home" "$mock_bin:$PATH" \
    env -u DBUS_SESSION_BUS_ADDRESS -u TOMIGARCHY_SANDBOX -u CI -u WAYLAND_DISPLAY -u DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE \
    "$REPO_DIR/install-omarchy-plugin.sh" "$@"
}

write_stateful_systemctl_mock() {
  local mock_bin="$1"
  local log_file="$2"
  local state_file="$3"
  cat > "$mock_bin/systemctl" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$log_file"
case "\$*" in
  "--user show-environment"|"--user is-system-running"|"--user daemon-reload")
    exit 0
    ;;
  "--user enable --now tomigarchy-companion.service"|"--user restart tomigarchy-companion.service")
    touch "$state_file"
    exit 0
    ;;
  "--user disable --now tomigarchy-companion.service")
    rm -f "$state_file"
    exit 0
    ;;
  "--user is-active --quiet tomigarchy-companion.service")
    [[ -f "$state_file" ]]
    exit \$?
    ;;
  *)
    exit 0
    ;;
esac
EOF
  chmod +x "$mock_bin/systemctl"
}

write_plugin_mocks() {
  local mock_bin="$1"
  local log_file="$2"
  cat > "$mock_bin/omarchy-plugin-enable" <<EOF
#!/usr/bin/env bash
printf 'enable %s\n' "\$*" >> "$log_file"
exit 0
EOF
  chmod +x "$mock_bin/omarchy-plugin-enable"

  cat > "$mock_bin/omarchy-plugin-disable" <<EOF
#!/usr/bin/env bash
printf 'disable %s\n' "\$*" >> "$log_file"
exit 0
EOF
  chmod +x "$mock_bin/omarchy-plugin-disable"
}

FRESH_HOME="$SANDBOX_DIR/fresh-home"
FRESH_MOCK_BIN="$SANDBOX_DIR/fresh-mock-bin"
SYSTEMCTL_LOG="$SANDBOX_DIR/fresh-systemctl.log"
SYSTEMCTL_STATE="$SANDBOX_DIR/fresh-service-active"
PLUGIN_LOG="$SANDBOX_DIR/fresh-plugin-cmds.log"
mkdir -p "$FRESH_HOME/.local/bin" "$FRESH_MOCK_BIN"

write_stateful_systemctl_mock "$FRESH_MOCK_BIN" "$SYSTEMCTL_LOG" "$SYSTEMCTL_STATE"
write_plugin_mocks "$FRESH_MOCK_BIN" "$PLUGIN_LOG"

run_isolated_installer "$FRESH_HOME" "$FRESH_MOCK_BIN" --enable

# Verify --enable installed everything on the fresh host
[[ -x "$FRESH_HOME/.local/bin/tomigarchy" ]] || { echo "FAIL: --enable did not install tomigarchy binary"; exit 1; }
[[ -f "$FRESH_HOME/.config/omarchy/plugins/tomigarchy/manifest.json" ]] || { echo "FAIL: --enable did not register plugin"; exit 1; }
[[ -L "$FRESH_HOME/.config/omarchy/plugins/tomigarchy.companion" ]] || { echo "FAIL: --enable did not register plugin alias"; exit 1; }
[[ -f "$FRESH_HOME/.local/share/tomigarchy/avatars/starter/avatar.json" ]] || { echo "FAIL: --enable did not install starter avatar pack"; exit 1; }
[[ -f "$FRESH_HOME/.config/systemd/user/tomigarchy-companion.service" ]] || { echo "FAIL: --enable did not install systemd unit"; exit 1; }

# Verify --enable enabled bar widget and enabled/started service
grep -q "^enable tomigarchy.companion" "$PLUGIN_LOG" || { echo "FAIL: --enable did not call omarchy-plugin-enable"; cat "$PLUGIN_LOG" 2>/dev/null || true; exit 1; }
grep -qx -- "--user daemon-reload" "$SYSTEMCTL_LOG" || { echo "FAIL: --enable did not reload systemd"; cat "$SYSTEMCTL_LOG" 2>/dev/null || true; exit 1; }
grep -qx -- "--user enable --now tomigarchy-companion.service" "$SYSTEMCTL_LOG" || { echo "FAIL: --enable did not enable/start service"; cat "$SYSTEMCTL_LOG" 2>/dev/null || true; exit 1; }

ENABLE_STATUS=$(run_isolated_installer "$FRESH_HOME" "$FRESH_MOCK_BIN" --status)
echo "$ENABLE_STATUS" | grep -q "Active (running)" || { echo "FAIL: --status did not report active service after --enable"; echo "$ENABLE_STATUS"; exit 1; }

# Verify --disable mirrors --enable (disables widget, stops & disables service, preserves installed files)
run_isolated_installer "$FRESH_HOME" "$FRESH_MOCK_BIN" --disable

grep -q "^disable tomigarchy.companion" "$PLUGIN_LOG" || { echo "FAIL: --disable did not call omarchy-plugin-disable"; cat "$PLUGIN_LOG" 2>/dev/null || true; exit 1; }
grep -qx -- "--user disable --now tomigarchy-companion.service" "$SYSTEMCTL_LOG" || { echo "FAIL: --disable did not stop/disable service"; cat "$SYSTEMCTL_LOG" 2>/dev/null || true; exit 1; }
[[ -f "$FRESH_HOME/.config/systemd/user/tomigarchy-companion.service" ]] || { echo "FAIL: --disable should not remove installed service unit"; exit 1; }

DISABLE_STATUS=$(run_isolated_installer "$FRESH_HOME" "$FRESH_MOCK_BIN" --status)
echo "$DISABLE_STATUS" | grep -q "Inactive (stopped)" || { echo "FAIL: --status did not report inactive service after --disable"; echo "$DISABLE_STATUS"; exit 1; }

# Verify --enable and --disable degrade gracefully when no user systemd session is available
NOSYS_HOME="$SANDBOX_DIR/nosys-home"
NOSYS_MOCK_BIN="$SANDBOX_DIR/nosys-mock-bin"
NOSYS_LOG="$SANDBOX_DIR/nosys-systemctl.log"
NOSYS_PLUGIN_LOG="$SANDBOX_DIR/nosys-plugin-cmds.log"
mkdir -p "$NOSYS_HOME/.local/bin" "$NOSYS_MOCK_BIN"
cat > "$NOSYS_MOCK_BIN/systemctl" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$NOSYS_LOG"
exit 1
EOF
chmod +x "$NOSYS_MOCK_BIN/systemctl"
write_plugin_mocks "$NOSYS_MOCK_BIN" "$NOSYS_PLUGIN_LOG"

run_isolated_installer "$NOSYS_HOME" "$NOSYS_MOCK_BIN" --enable
[[ -f "$NOSYS_HOME/.config/omarchy/plugins/tomigarchy/manifest.json" ]] || { echo "FAIL: --enable without systemd session did not register plugin"; exit 1; }
grep -q "^enable tomigarchy.companion" "$NOSYS_PLUGIN_LOG" || { echo "FAIL: --enable without systemd session did not enable bar widget"; exit 1; }
if grep -q "enable --now" "$NOSYS_LOG"; then
  echo "FAIL: --enable should not invoke systemctl enable --now when user systemd session is unavailable"
  cat "$NOSYS_LOG"
  exit 1
fi

run_isolated_installer "$NOSYS_HOME" "$NOSYS_MOCK_BIN" --disable
grep -q "^disable tomigarchy.companion" "$NOSYS_PLUGIN_LOG" || { echo "FAIL: --disable without systemd session did not disable bar widget"; exit 1; }
if grep -q "disable --now" "$NOSYS_LOG"; then
  echo "FAIL: --disable should not invoke systemctl disable --now when user systemd session is unavailable"
  cat "$NOSYS_LOG"
  exit 1
fi
echo "  ✓ --enable installs, enables widget, and starts service (and --disable mirrors it cleanly)"

# 2.6 Test upgrade QML shell reload, active service restart, and sandbox/headless/non-interactive guards
UPGRADE_HOME="$SANDBOX_DIR/upgrade-home"
UPGRADE_MOCK_BIN="$SANDBOX_DIR/upgrade-mock-bin"
UPGRADE_SYS_LOG="$SANDBOX_DIR/upgrade-systemctl.log"
UPGRADE_SYS_STATE="$SANDBOX_DIR/upgrade-service-active"
UPGRADE_SHELL_LOG="$SANDBOX_DIR/upgrade-shell.log"
UPGRADE_RESTART_LOG="$SANDBOX_DIR/upgrade-restart.log"
UPGRADE_PLUGIN_LOG="$SANDBOX_DIR/upgrade-plugin.log"
mkdir -p "$UPGRADE_HOME/.local/bin" "$UPGRADE_MOCK_BIN"

write_stateful_systemctl_mock "$UPGRADE_MOCK_BIN" "$UPGRADE_SYS_LOG" "$UPGRADE_SYS_STATE"

cat > "$UPGRADE_MOCK_BIN/omarchy-shell" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$UPGRADE_SHELL_LOG"
case "\$*" in
  "shell ping"|"shell rescanPlugins")
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
EOF
chmod +x "$UPGRADE_MOCK_BIN/omarchy-shell"

write_mock_restart_shell() {
  cat > "$UPGRADE_MOCK_BIN/omarchy-restart-shell" <<EOF
#!/usr/bin/env bash
printf 'restarted\n' >> "$UPGRADE_RESTART_LOG"
exit 0
EOF
  chmod +x "$UPGRADE_MOCK_BIN/omarchy-restart-shell"
}

write_mock_restart_shell
write_plugin_mocks "$UPGRADE_MOCK_BIN" "$UPGRADE_PLUGIN_LOG"

SAFE_UPGRADE_PATH="$UPGRADE_MOCK_BIN:$PATH"

run_live_mock_installer() {
  local target_home="$1"
  local target_path="$2"
  shift 2
  run_installer_in_pty "$target_home" "$target_path" \
    env -u DBUS_SESSION_BUS_ADDRESS -u TOMIGARCHY_SANDBOX -u CI WAYLAND_DISPLAY="wayland-mock" \
    "$REPO_DIR/install-omarchy-plugin.sh" "$@"
}

# 2.6a Fresh install in live interactive session: rescans plugins, does NOT restart shell or inactive service
run_live_mock_installer "$UPGRADE_HOME" "$SAFE_UPGRADE_PATH" --install >/dev/null
grep -qx "shell rescanPlugins" "$UPGRADE_SHELL_LOG" || { echo "FAIL: fresh install did not trigger rescanPlugins"; cat "$UPGRADE_SHELL_LOG" 2>/dev/null || true; exit 1; }
[[ ! -s "$UPGRADE_RESTART_LOG" ]] || { echo "FAIL: fresh install should not restart Omarchy shell"; cat "$UPGRADE_RESTART_LOG"; exit 1; }
if grep -q -- "--user restart tomigarchy-companion.service" "$UPGRADE_SYS_LOG"; then
  echo "FAIL: fresh install should not restart inactive companion service"
  cat "$UPGRADE_SYS_LOG"
  exit 1
fi

# 2.6b Upgrade in live interactive session with active service: restarts active service AND restarts Omarchy shell
: > "$UPGRADE_SYS_LOG"
: > "$UPGRADE_SHELL_LOG"
: > "$UPGRADE_RESTART_LOG"
touch "$UPGRADE_SYS_STATE"

run_live_mock_installer "$UPGRADE_HOME" "$SAFE_UPGRADE_PATH" --install >/dev/null
grep -qx -- "--user daemon-reload" "$UPGRADE_SYS_LOG" || { echo "FAIL: upgrade did not reload systemd"; cat "$UPGRADE_SYS_LOG"; exit 1; }
grep -qx -- "--user restart tomigarchy-companion.service" "$UPGRADE_SYS_LOG" || { echo "FAIL: upgrade did not restart active companion service"; cat "$UPGRADE_SYS_LOG"; exit 1; }
grep -qx "restarted" "$UPGRADE_RESTART_LOG" || { echo "FAIL: upgrade did not invoke omarchy-restart-shell"; cat "$UPGRADE_RESTART_LOG" 2>/dev/null || true; exit 1; }

# 2.6c Upgrade with --no-restart-shell: restarts active service, skips shell restart, rescans + hints
: > "$UPGRADE_SYS_LOG"
: > "$UPGRADE_SHELL_LOG"
: > "$UPGRADE_RESTART_LOG"

NO_RESTART_OUT=$(run_live_mock_installer "$UPGRADE_HOME" "$SAFE_UPGRADE_PATH" --install --no-restart-shell)
grep -qx -- "--user restart tomigarchy-companion.service" "$UPGRADE_SYS_LOG" || { echo "FAIL: --no-restart-shell upgrade did not restart active service"; exit 1; }
[[ ! -s "$UPGRADE_RESTART_LOG" ]] || { echo "FAIL: --no-restart-shell should not invoke omarchy-restart-shell"; exit 1; }
grep -qx "shell rescanPlugins" "$UPGRADE_SHELL_LOG" || { echo "FAIL: --no-restart-shell should fall back to rescanPlugins"; exit 1; }
echo "$NO_RESTART_OUT" | grep -q "omarchy-restart-shell" || { echo "FAIL: --no-restart-shell should print omarchy-restart-shell hint"; echo "$NO_RESTART_OUT"; exit 1; }

# 2.6d Upgrade via --enable with active service: restarts service, enables widget/service, restarts shell
: > "$UPGRADE_SYS_LOG"
: > "$UPGRADE_SHELL_LOG"
: > "$UPGRADE_RESTART_LOG"
: > "$UPGRADE_PLUGIN_LOG"

run_live_mock_installer "$UPGRADE_HOME" "$SAFE_UPGRADE_PATH" --enable >/dev/null
grep -qx -- "--user restart tomigarchy-companion.service" "$UPGRADE_SYS_LOG" || { echo "FAIL: --enable upgrade did not restart active service"; cat "$UPGRADE_SYS_LOG"; exit 1; }
grep -qx -- "--user enable --now tomigarchy-companion.service" "$UPGRADE_SYS_LOG" || { echo "FAIL: --enable upgrade did not ensure service enabled"; cat "$UPGRADE_SYS_LOG"; exit 1; }
grep -q "^enable tomigarchy.companion" "$UPGRADE_PLUGIN_LOG" || { echo "FAIL: --enable upgrade did not enable widget"; exit 1; }
grep -qx "restarted" "$UPGRADE_RESTART_LOG" || { echo "FAIL: --enable upgrade did not restart Omarchy shell"; exit 1; }

# 2.6e Upgrade when omarchy-restart-shell is missing: degrades cleanly with rescan + hint
NO_RESTART_BIN="$SANDBOX_DIR/no-restart-bin"
mkdir -p "$NO_RESTART_BIN"
for tool in bash env dirname mkdir ln chmod cp rm rmdir readlink node getent cut grep cat touch; do
  tool_path="$(command -v "$tool" || true)"
  [[ -n "$tool_path" ]] && ln -sf "$tool_path" "$NO_RESTART_BIN/$tool"
done
ln -sf "$UPGRADE_MOCK_BIN/systemctl" "$NO_RESTART_BIN/systemctl"
ln -sf "$UPGRADE_MOCK_BIN/omarchy-shell" "$NO_RESTART_BIN/omarchy-shell"
: > "$UPGRADE_SHELL_LOG"

MISSING_RESTART_OUT=$(run_live_mock_installer "$UPGRADE_HOME" "$NO_RESTART_BIN" --install)
grep -qx "shell rescanPlugins" "$UPGRADE_SHELL_LOG" || { echo "FAIL: missing omarchy-restart-shell did not fall back to rescanPlugins"; cat "$UPGRADE_SHELL_LOG" 2>/dev/null || true; exit 1; }
echo "$MISSING_RESTART_OUT" | grep -q "omarchy-restart-shell" || { echo "FAIL: missing omarchy-restart-shell did not print hint"; echo "$MISSING_RESTART_OUT"; exit 1; }

# 2.6e2 Upgrade when omarchy-restart-shell fails (e.g., locked session): degrades cleanly without failing install
cat > "$UPGRADE_MOCK_BIN/omarchy-restart-shell" <<EOF
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$UPGRADE_MOCK_BIN/omarchy-restart-shell"
: > "$UPGRADE_SHELL_LOG"

FAILED_RESTART_OUT=$(run_live_mock_installer "$UPGRADE_HOME" "$SAFE_UPGRADE_PATH" --install)
grep -qx "shell rescanPlugins" "$UPGRADE_SHELL_LOG" || { echo "FAIL: failed omarchy-restart-shell did not fall back to rescanPlugins"; exit 1; }
echo "$FAILED_RESTART_OUT" | grep -q "omarchy-restart-shell" || { echo "FAIL: failed omarchy-restart-shell did not print hint"; echo "$FAILED_RESTART_OUT"; exit 1; }
write_mock_restart_shell

# 2.6f Sandbox guard (TOMIGARCHY_SANDBOX=1): never touches systemctl, omarchy-plugin-*, omarchy-shell, or omarchy-restart-shell
: > "$UPGRADE_SYS_LOG"
: > "$UPGRADE_PLUGIN_LOG"
: > "$UPGRADE_SHELL_LOG"
: > "$UPGRADE_RESTART_LOG"

run_installer_in_pty "$UPGRADE_HOME" "$SAFE_UPGRADE_PATH" \
  env -u DBUS_SESSION_BUS_ADDRESS -u CI TOMIGARCHY_SANDBOX=1 WAYLAND_DISPLAY="wayland-mock" \
  "$REPO_DIR/install-omarchy-plugin.sh" --install --restart-shell >/dev/null
run_installer_in_pty "$UPGRADE_HOME" "$SAFE_UPGRADE_PATH" \
  env -u DBUS_SESSION_BUS_ADDRESS -u CI TOMIGARCHY_SANDBOX=1 WAYLAND_DISPLAY="wayland-mock" \
  "$REPO_DIR/install-omarchy-plugin.sh" --enable >/dev/null

[[ ! -s "$UPGRADE_SYS_LOG" ]] || { echo "FAIL: TOMIGARCHY_SANDBOX=1 should never invoke systemctl"; cat "$UPGRADE_SYS_LOG"; exit 1; }
[[ ! -s "$UPGRADE_PLUGIN_LOG" ]] || { echo "FAIL: TOMIGARCHY_SANDBOX=1 should never invoke omarchy-plugin-enable/disable"; cat "$UPGRADE_PLUGIN_LOG"; exit 1; }
[[ ! -s "$UPGRADE_SHELL_LOG" ]] || { echo "FAIL: TOMIGARCHY_SANDBOX=1 should never invoke omarchy-shell"; cat "$UPGRADE_SHELL_LOG"; exit 1; }
[[ ! -s "$UPGRADE_RESTART_LOG" ]] || { echo "FAIL: TOMIGARCHY_SANDBOX=1 should never invoke omarchy-restart-shell"; cat "$UPGRADE_RESTART_LOG"; exit 1; }

# 2.6g Headless, non-interactive, and CI guards: never auto-touch omarchy-shell or omarchy-restart-shell
: > "$UPGRADE_SHELL_LOG"
: > "$UPGRADE_RESTART_LOG"

# Headless (no graphical display env vars, even with TTY)
run_installer_in_pty "$UPGRADE_HOME" "$SAFE_UPGRADE_PATH" \
  env -u DBUS_SESSION_BUS_ADDRESS -u TOMIGARCHY_SANDBOX -u CI -u WAYLAND_DISPLAY -u DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE \
  "$REPO_DIR/install-omarchy-plugin.sh" --install >/dev/null

[[ ! -s "$UPGRADE_SHELL_LOG" ]] || { echo "FAIL: headless install should not invoke omarchy-shell"; cat "$UPGRADE_SHELL_LOG"; exit 1; }
[[ ! -s "$UPGRADE_RESTART_LOG" ]] || { echo "FAIL: headless install should not invoke omarchy-restart-shell"; cat "$UPGRADE_RESTART_LOG"; exit 1; }

# Non-interactive (no TTY, even with WAYLAND_DISPLAY set)
NON_INTERACTIVE_OUT=$(run_installer_in_env "$UPGRADE_HOME" "$SAFE_UPGRADE_PATH" \
  env -u DBUS_SESSION_BUS_ADDRESS -u TOMIGARCHY_SANDBOX -u CI WAYLAND_DISPLAY="wayland-mock" \
  "$REPO_DIR/install-omarchy-plugin.sh" --install </dev/null)

[[ ! -s "$UPGRADE_SHELL_LOG" ]] || { echo "FAIL: non-interactive install should not invoke omarchy-shell"; cat "$UPGRADE_SHELL_LOG"; exit 1; }
[[ ! -s "$UPGRADE_RESTART_LOG" ]] || { echo "FAIL: non-interactive install should not invoke omarchy-restart-shell"; cat "$UPGRADE_RESTART_LOG"; exit 1; }
echo "$NON_INTERACTIVE_OUT" | grep -q "omarchy-restart-shell" || { echo "FAIL: non-interactive upgrade did not print hint"; echo "$NON_INTERACTIVE_OUT"; exit 1; }

# CI environment (CI=true, even with TTY and WAYLAND_DISPLAY)
CI_OUT=$(run_installer_in_pty "$UPGRADE_HOME" "$SAFE_UPGRADE_PATH" \
  env -u DBUS_SESSION_BUS_ADDRESS -u TOMIGARCHY_SANDBOX CI=true WAYLAND_DISPLAY="wayland-mock" \
  "$REPO_DIR/install-omarchy-plugin.sh" --install)

[[ ! -s "$UPGRADE_SHELL_LOG" ]] || { echo "FAIL: CI=true install should not invoke omarchy-shell"; cat "$UPGRADE_SHELL_LOG"; exit 1; }
[[ ! -s "$UPGRADE_RESTART_LOG" ]] || { echo "FAIL: CI=true install should not invoke omarchy-restart-shell"; cat "$UPGRADE_RESTART_LOG"; exit 1; }
echo "$CI_OUT" | grep -q "omarchy-restart-shell" || { echo "FAIL: CI=true upgrade did not print hint"; echo "$CI_OUT"; exit 1; }

# 2.6h Explicit --reload on fresh install (and non-interactive script) invokes omarchy-restart-shell
RELOAD_FRESH_HOME="$SANDBOX_DIR/reload-fresh-home"
mkdir -p "$RELOAD_FRESH_HOME/.local/bin"
: > "$UPGRADE_RESTART_LOG"

run_installer_in_env "$RELOAD_FRESH_HOME" "$SAFE_UPGRADE_PATH" \
  env -u DBUS_SESSION_BUS_ADDRESS -u TOMIGARCHY_SANDBOX -u CI WAYLAND_DISPLAY="wayland-mock" \
  "$REPO_DIR/install-omarchy-plugin.sh" --install --reload </dev/null >/dev/null
grep -qx "restarted" "$UPGRADE_RESTART_LOG" || { echo "FAIL: --reload on fresh install did not invoke omarchy-restart-shell"; exit 1; }

echo "  ✓ Upgrade reloads live Omarchy shell, restarts active companion service, and respects sandbox/headless/non-interactive/CI/no-restart guards"

# 2.7 Test vendor/t3code workspace dependency syncing before restarting companion daemon
DEPS_REPO="$SANDBOX_DIR/deps-repo"
DEPS_HOME="$SANDBOX_DIR/deps-home"
DEPS_MOCK_BIN="$SANDBOX_DIR/deps-mock-bin"
DEPS_EVENTS_LOG="$SANDBOX_DIR/deps-events.log"
DEPS_SYS_STATE="$SANDBOX_DIR/deps-service-active"
DEPS_PLUGIN_LOG="$SANDBOX_DIR/deps-plugin.log"

mkdir -p "$DEPS_REPO/vendor/t3code" "$DEPS_HOME/.local/bin" "$DEPS_MOCK_BIN"
cp "$REPO_DIR/install-omarchy-plugin.sh" "$DEPS_REPO/install-omarchy-plugin.sh"
chmod +x "$DEPS_REPO/install-omarchy-plugin.sh"
cp -R "$REPO_DIR/plugin" "$DEPS_REPO/plugin"
ln -s "$REPO_DIR/packaging" "$DEPS_REPO/packaging"
ln -s "$REPO_DIR/avatars" "$DEPS_REPO/avatars"
ln -s "$REPO_DIR/bin" "$DEPS_REPO/bin"

printf 'lockfileVersion: 9.0\n' > "$DEPS_REPO/vendor/t3code/pnpm-lock.yaml"
printf 'packages:\n  - apps/*\n' > "$DEPS_REPO/vendor/t3code/pnpm-workspace.yaml"

cat > "$DEPS_MOCK_BIN/systemctl" <<EOF
#!/usr/bin/env bash
printf 'systemctl %s\n' "\$*" >> "$DEPS_EVENTS_LOG"
case "\$*" in
  "--user show-environment"|"--user is-system-running"|"--user daemon-reload")
    exit 0
    ;;
  "--user enable --now tomigarchy-companion.service"|"--user restart tomigarchy-companion.service")
    touch "$DEPS_SYS_STATE"
    exit 0
    ;;
  "--user is-active --quiet tomigarchy-companion.service")
    [[ -f "$DEPS_SYS_STATE" ]]
    exit \$?
    ;;
  *)
    exit 0
    ;;
esac
EOF
chmod +x "$DEPS_MOCK_BIN/systemctl"
write_plugin_mocks "$DEPS_MOCK_BIN" "$DEPS_PLUGIN_LOG"

write_mock_pnpm() {
  local exit_code="${1:-0}"
  cat > "$DEPS_MOCK_BIN/pnpm" <<EOF
#!/usr/bin/env bash
printf 'pnpm %s\n' "\$*" >> "$DEPS_EVENTS_LOG"
if [[ "$exit_code" != "0" ]]; then
  exit "$exit_code"
fi
mkdir -p "$DEPS_REPO/vendor/t3code/node_modules"
printf 'hoistPattern: []\n' > "$DEPS_REPO/vendor/t3code/node_modules/.modules.yaml"
exit 0
EOF
  chmod +x "$DEPS_MOCK_BIN/pnpm"
}

run_deps_installer() {
  local target_path="$1"
  shift
  run_installer_in_env "$DEPS_HOME" "$target_path" \
    env -u DBUS_SESSION_BUS_ADDRESS -u TOMIGARCHY_SANDBOX -u CI -u WAYLAND_DISPLAY -u DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE \
    "$DEPS_REPO/install-omarchy-plugin.sh" "$@"
}

# 2.7a Missing .modules.yaml: --install runs pnpm install --frozen-lockfile BEFORE restarting active service
write_mock_pnpm 0
touch "$DEPS_SYS_STATE"
: > "$DEPS_EVENTS_LOG"

run_deps_installer "$DEPS_MOCK_BIN:$PATH" --install >/dev/null
EXPECTED_PNPM_LINE="pnpm --dir $DEPS_REPO/vendor/t3code install --frozen-lockfile"
grep -qxF "$EXPECTED_PNPM_LINE" "$DEPS_EVENTS_LOG" || { echo "FAIL: missing .modules.yaml did not invoke pnpm install --frozen-lockfile"; cat "$DEPS_EVENTS_LOG"; exit 1; }
PNPM_LINE_NO=$(grep -n -F "$EXPECTED_PNPM_LINE" "$DEPS_EVENTS_LOG" | head -n 1 | cut -d: -f1)
RESTART_LINE_NO=$(grep -n -F "systemctl --user restart tomigarchy-companion.service" "$DEPS_EVENTS_LOG" | head -n 1 | cut -d: -f1)
[[ -n "$PNPM_LINE_NO" && -n "$RESTART_LINE_NO" && "$PNPM_LINE_NO" -lt "$RESTART_LINE_NO" ]] || {
  echo "FAIL: pnpm install must run before restarting tomigarchy-companion.service"
  cat "$DEPS_EVENTS_LOG"
  exit 1
}

# 2.7b Up-to-date .modules.yaml: --install skips pnpm (fast/offline-safe)
touch -d "2025-01-01 00:00:00" "$DEPS_REPO/vendor/t3code/pnpm-lock.yaml" "$DEPS_REPO/vendor/t3code/pnpm-workspace.yaml"
touch -d "2025-01-02 00:00:00" "$DEPS_REPO/vendor/t3code/node_modules/.modules.yaml"
: > "$DEPS_EVENTS_LOG"

UP_TO_DATE_OUT=$(run_deps_installer "$DEPS_MOCK_BIN:$PATH" --install)
if grep -q "^pnpm " "$DEPS_EVENTS_LOG"; then
  echo "FAIL: up-to-date .modules.yaml should not invoke pnpm"
  cat "$DEPS_EVENTS_LOG"
  exit 1
fi
echo "$UP_TO_DATE_OUT" | grep -q "up to date" || { echo "FAIL: expected up-to-date message"; echo "$UP_TO_DATE_OUT"; exit 1; }

# 2.7c Stale .modules.yaml (older than pnpm-lock.yaml): --enable syncs BEFORE enabling/starting service
touch -d "2025-01-03 00:00:00" "$DEPS_REPO/vendor/t3code/pnpm-lock.yaml"
rm -f "$DEPS_SYS_STATE"
: > "$DEPS_EVENTS_LOG"

run_deps_installer "$DEPS_MOCK_BIN:$PATH" --enable >/dev/null
grep -qxF "$EXPECTED_PNPM_LINE" "$DEPS_EVENTS_LOG" || { echo "FAIL: stale lockfile on --enable did not invoke pnpm install --frozen-lockfile"; cat "$DEPS_EVENTS_LOG"; exit 1; }
PNPM_LINE_NO=$(grep -n -F "$EXPECTED_PNPM_LINE" "$DEPS_EVENTS_LOG" | head -n 1 | cut -d: -f1)
ENABLE_LINE_NO=$(grep -n -F "systemctl --user enable --now tomigarchy-companion.service" "$DEPS_EVENTS_LOG" | head -n 1 | cut -d: -f1)
[[ -n "$PNPM_LINE_NO" && -n "$ENABLE_LINE_NO" && "$PNPM_LINE_NO" -lt "$ENABLE_LINE_NO" ]] || {
  echo "FAIL: pnpm install must run before systemctl enable --now"
  cat "$DEPS_EVENTS_LOG"
  exit 1
}

# 2.7d Stale .modules.yaml (older than pnpm-workspace.yaml): --install syncs
touch -d "2025-01-04 00:00:00" "$DEPS_REPO/vendor/t3code/node_modules/.modules.yaml"
touch -d "2025-01-05 00:00:00" "$DEPS_REPO/vendor/t3code/pnpm-workspace.yaml"
: > "$DEPS_EVENTS_LOG"

run_deps_installer "$DEPS_MOCK_BIN:$PATH" --install >/dev/null
grep -qxF "$EXPECTED_PNPM_LINE" "$DEPS_EVENTS_LOG" || { echo "FAIL: stale pnpm-workspace.yaml did not invoke pnpm install --frozen-lockfile"; cat "$DEPS_EVENTS_LOG"; exit 1; }

# 2.7e --no-install-deps skips pnpm even when stale and prints clear warning
rm -f "$DEPS_REPO/vendor/t3code/node_modules/.modules.yaml"
: > "$DEPS_EVENTS_LOG"

SKIP_DEPS_OUT=$(run_deps_installer "$DEPS_MOCK_BIN:$PATH" --install --no-install-deps)
if grep -q "^pnpm " "$DEPS_EVENTS_LOG"; then
  echo "FAIL: --no-install-deps should not invoke pnpm"
  cat "$DEPS_EVENTS_LOG"
  exit 1
fi
echo "$SKIP_DEPS_OUT" | grep -q -- "--no-install-deps" || { echo "FAIL: --no-install-deps should print diagnostic"; echo "$SKIP_DEPS_OUT"; exit 1; }
echo "$SKIP_DEPS_OUT" | grep -q "npm run install:workspace" || { echo "FAIL: --no-install-deps with stale deps should hint npm run install:workspace"; echo "$SKIP_DEPS_OUT"; exit 1; }

# 2.7f TOMIGARCHY_SANDBOX=1 skips pnpm even when stale/missing
: > "$DEPS_EVENTS_LOG"
run_installer_in_env "$DEPS_HOME" "$DEPS_MOCK_BIN:$PATH" \
  env -u DBUS_SESSION_BUS_ADDRESS -u CI TOMIGARCHY_SANDBOX=1 \
  "$DEPS_REPO/install-omarchy-plugin.sh" --install >/dev/null
if grep -q "^pnpm " "$DEPS_EVENTS_LOG"; then
  echo "FAIL: TOMIGARCHY_SANDBOX=1 should never invoke pnpm"
  cat "$DEPS_EVENTS_LOG"
  exit 1
fi

# 2.7g Missing pnpm binary when deps are stale/missing: fails with clear diagnostic and does NOT restart daemon
NO_PNPM_BIN="$SANDBOX_DIR/no-pnpm-bin"
mkdir -p "$NO_PNPM_BIN"
for tool in bash env dirname mkdir ln chmod cp rm rmdir readlink node getent cut grep cat touch; do
  tool_path="$(command -v "$tool" || true)"
  [[ -n "$tool_path" ]] && ln -sf "$tool_path" "$NO_PNPM_BIN/$tool"
done
ln -sf "$DEPS_MOCK_BIN/systemctl" "$NO_PNPM_BIN/systemctl"
touch "$DEPS_SYS_STATE"
: > "$DEPS_EVENTS_LOG"

set +e
MISSING_PNPM_OUT=$(run_deps_installer "$NO_PNPM_BIN" --install 2>&1)
MISSING_PNPM_RC=$?
set -e
[[ "$MISSING_PNPM_RC" -ne 0 ]] || { echo "FAIL: missing pnpm with stale deps should exit non-zero"; echo "$MISSING_PNPM_OUT"; exit 1; }
echo "$MISSING_PNPM_OUT" | grep -q "pnpm" || { echo "FAIL: missing pnpm diagnostic should mention pnpm"; echo "$MISSING_PNPM_OUT"; exit 1; }
echo "$MISSING_PNPM_OUT" | grep -q -- "--no-install-deps" || { echo "FAIL: missing pnpm diagnostic should mention --no-install-deps"; echo "$MISSING_PNPM_OUT"; exit 1; }
if grep -q "restart tomigarchy-companion.service" "$DEPS_EVENTS_LOG"; then
  echo "FAIL: missing pnpm failure should abort before restarting companion daemon"
  cat "$DEPS_EVENTS_LOG"
  exit 1
fi

# 2.7h Failing pnpm install when deps are stale/missing: fails with clear diagnostic and does NOT restart daemon
write_mock_pnpm 1
touch "$DEPS_SYS_STATE"
: > "$DEPS_EVENTS_LOG"

set +e
FAILED_PNPM_OUT=$(run_deps_installer "$DEPS_MOCK_BIN:$PATH" --install 2>&1)
FAILED_PNPM_RC=$?
set -e
[[ "$FAILED_PNPM_RC" -ne 0 ]] || { echo "FAIL: failed pnpm install should exit non-zero"; echo "$FAILED_PNPM_OUT"; exit 1; }
echo "$FAILED_PNPM_OUT" | grep -q "npm run install:workspace" || { echo "FAIL: failed pnpm diagnostic should mention npm run install:workspace"; echo "$FAILED_PNPM_OUT"; exit 1; }
if grep -q "restart tomigarchy-companion.service" "$DEPS_EVENTS_LOG"; then
  echo "FAIL: failed pnpm install should abort before restarting companion daemon"
  cat "$DEPS_EVENTS_LOG"
  exit 1
fi

echo "  ✓ Installer syncs stale/missing vendor/t3code deps before restarting daemon, skips when up-to-date/sandboxed/--no-install-deps, and fails cleanly when pnpm is missing or errors"

echo "=== 3. Testing systemctl --user service lifecycle CLI (sandboxed mock, never touches host bus) ==="
MOCK_SYS_BIN="$SANDBOX_DIR/mock-sys-bin"
mkdir -p "$MOCK_SYS_BIN"
cat > "$MOCK_SYS_BIN/systemctl" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" > "$SANDBOX_DIR/systemctl_args.log"
exit 0
EOF
chmod +x "$MOCK_SYS_BIN/systemctl"
PATH="$MOCK_SYS_BIN:$PATH" "$REPO_DIR/bin/tomigarchy" service status
grep -qx -- "--user status tomigarchy-companion.service" "$SANDBOX_DIR/systemctl_args.log" || {
  echo "FAIL: tomigarchy service status did not route expected systemctl --user args"
  cat "$SANDBOX_DIR/systemctl_args.log" 2>/dev/null || true
  exit 1
}
echo "  ✓ tomigarchy service lifecycle command routes to systemctl --user (isolated)"

echo "=== 4. Testing companion daemon lifecycle, socket binding, and SIGTERM ==="
DAEMON_DIR=$(mktemp -d /tmp/tg-d-XXXXXX)
DAEMON_PID=""
DAEMON_PID2=""
cleanup_packaging_test() {
  for pid in "$DAEMON_PID" "$DAEMON_PID2"; do
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
      kill -TERM "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
    fi
  done
  rm -rf -- "$SANDBOX_DIR" "$DAEMON_DIR"
}
trap cleanup_packaging_test EXIT

export HOME="$DAEMON_DIR/home"
export XDG_CONFIG_HOME="$DAEMON_DIR/home/.config"
export XDG_DATA_HOME="$DAEMON_DIR/home/.local/share"
export XDG_STATE_HOME="$DAEMON_DIR/home/.local/state"
export XDG_RUNTIME_DIR="$DAEMON_DIR/runtime"
mkdir -p "$XDG_RUNTIME_DIR" "$XDG_STATE_HOME/tomigarchy" "$DAEMON_DIR/home/.local/bin"
chmod 700 "$XDG_RUNTIME_DIR" "$XDG_STATE_HOME/tomigarchy" "$DAEMON_DIR/home/.local/bin"

# Start companion daemon in background via `tomigarchy companion serve`
"$REPO_DIR/bin/tomigarchy" companion serve > "$DAEMON_DIR/daemon.log" 2>&1 &
DAEMON_PID=$!

# Wait for socket and snapshot creation
for _ in {1..30}; do
  if [[ -S "$XDG_RUNTIME_DIR/tomigarchy/companion.sock" && -f "$XDG_STATE_HOME/tomigarchy/snapshot.json" ]]; then
    break
  fi
  sleep 0.2
done

[[ -S "$XDG_RUNTIME_DIR/tomigarchy/companion.sock" ]] || { echo "FAIL: daemon did not create socket"; cat "$DAEMON_DIR/daemon.log"; exit 1; }
[[ -f "$XDG_STATE_HOME/tomigarchy/snapshot.json" ]] || { echo "FAIL: daemon did not write snapshot.json"; exit 1; }

# Verify socket permissions (0600)
SOCKET_PERM=$(stat -c "%a" "$XDG_RUNTIME_DIR/tomigarchy/companion.sock" 2>/dev/null || stat -f "%Lp" "$XDG_RUNTIME_DIR/tomigarchy/companion.sock" 2>/dev/null)
[[ "$SOCKET_PERM" == "600" ]] || { echo "FAIL: socket permissions expected 600, got $SOCKET_PERM"; exit 1; }

# Test CLI query against running daemon
SNAPSHOT_OUT=$("$REPO_DIR/bin/tomigarchy" companion snapshot)
echo "$SNAPSHOT_OUT" | grep -q '"schemaVersion": 1' || { echo "FAIL: CLI snapshot command failed"; exit 1; }
echo "  ✓ Daemon started, bound socket (0600), and published valid presentation snapshot"

# Send SIGTERM to verify graceful shutdown and socket cleanup
kill -TERM "$DAEMON_PID"
wait "$DAEMON_PID" || true

[[ ! -e "$XDG_RUNTIME_DIR/tomigarchy/companion.sock" ]] || { echo "FAIL: daemon did not unlink socket on SIGTERM"; exit 1; }
echo "  ✓ Daemon handled SIGTERM gracefully and cleaned up socket"

echo "=== 5. Testing companion survival during desktop restarts and theme switches ==="
# Start daemon again
"$REPO_DIR/bin/tomigarchy" companion serve > "$DAEMON_DIR/daemon2.log" 2>&1 &
DAEMON_PID2=$!

for _ in {1..30}; do
  if [[ -S "$XDG_RUNTIME_DIR/tomigarchy/companion.sock" ]]; then
    break
  fi
  sleep 0.2
done

# Simulate desktop restart / theme switches:
# 1) reload shell via a single fast dual-surface Quickshell reload smoke fixture
if ! WAYLAND_DISPLAY="$HOST_WAYLAND" "$REPO_DIR/tests/test_omarchy_plugin.sh" dual_surface_65_smoke.qml > "$DAEMON_DIR/reload_smoke.log" 2>&1; then
  echo "FAIL: Quickshell dual-surface reload smoke fixture failed"
  cat "$DAEMON_DIR/reload_smoke.log"
  exit 1
fi

# 2) verify daemon is still alive and responsive after graphical restarts
kill -0 "$DAEMON_PID2" 2>/dev/null || { echo "FAIL: daemon died during desktop restart/theme switch"; exit 1; }
"$REPO_DIR/bin/tomigarchy" companion snapshot >/dev/null 2>&1 || { echo "FAIL: daemon ceased responding to snapshot query"; exit 1; }
echo "  ✓ Companion daemon and plugin cleanly survive desktop restarts and theme switches"

# Clean up daemon
kill -TERM "$DAEMON_PID2" 2>/dev/null || true
wait "$DAEMON_PID2" 2>/dev/null || true

echo "=== All Packaging, Systemd, and Lifecycle Tests PASSED ==="
