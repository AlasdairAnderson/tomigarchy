#!/usr/bin/env bash
# ==============================================================================
# install-omarchy-plugin.sh - Tomigarchy Companion Omarchy Plugin Installer
#
# Registers the Tomigarchy companion Quickshell plugin into Omarchy, configures
# XDG avatar assets, installs the systemd user service, and manages lifecycle.
# ==============================================================================

set -euo pipefail

# Determine repository root
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$SCRIPT_DIR"
PLUGIN_DIR="$REPO_DIR/plugin"
PACKAGING_DIR="$REPO_DIR/packaging/systemd/user"
AVATARS_SRC_DIR="$REPO_DIR/avatars"
VENDOR_T3CODE_DIR="$REPO_DIR/vendor/t3code"
VENDOR_LOCKFILE="$VENDOR_T3CODE_DIR/pnpm-lock.yaml"
VENDOR_WORKSPACE_FILE="$VENDOR_T3CODE_DIR/pnpm-workspace.yaml"
VENDOR_MODULES_STAMP="$VENDOR_T3CODE_DIR/node_modules/.modules.yaml"

# Resolve XDG directories
HOME_DIR="${HOME:-$(getent passwd "$UID" 2>/dev/null | cut -d: -f6)}"
XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME_DIR/.config}"
XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME_DIR/.local/share}"
BIN_DIR="${HOME_DIR}/.local/bin"

OMARCHY_PLUGINS_BASE="${XDG_CONFIG_HOME}/omarchy/plugins"
OMARCHY_PLUGIN_TARGET="${OMARCHY_PLUGINS_BASE}/tomigarchy"
OMARCHY_PLUGIN_ALIAS="${OMARCHY_PLUGINS_BASE}/tomigarchy.companion"

AVATARS_DATA_DIR="${XDG_DATA_HOME}/tomigarchy/avatars"
SYSTEMD_USER_DIR="${XDG_CONFIG_HOME}/systemd/user"
SERVICE_NAME="tomigarchy-companion.service"

show_help() {
  cat <<'HELP'
Usage: ./install-omarchy-plugin.sh [OPTIONS]

Installs, validates, and registers the Tomigarchy companion plugin and systemd
user service into Omarchy.

Options:
  --install, -i        Install or upgrade plugin, binaries, avatars, and service (default)
  --uninstall, -u      Remove plugin registration, systemd service, and binary links
  --enable, -e         Install/upgrade plugin and service, enable Omarchy bar widget, and enable/start service
  --disable, -d        Disable Omarchy bar widget and stop/disable background service
  --status, -s         Check installation and runtime status
  --validate, -v       Validate plugin manifest and structure against Omarchy schema
  --restart-shell      Force reloading the running Omarchy shell after install/enable (alias: --reload)
  --reload             Alias for --restart-shell
  --no-restart-shell   Skip restarting the running Omarchy shell on upgrade
  --no-install-deps    Skip syncing vendor/t3code workspace dependencies before restarting the daemon
  --help, -h           Show this help message
HELP
}

is_sandboxed() {
  [[ "${TOMIGARCHY_SANDBOX:-0}" == "1" ]]
}

is_ci() {
  [[ -n "${CI:-}" && "${CI:-}" != "0" && "${CI:-}" != "false" ]]
}

is_interactive_session() {
  ! is_ci && [[ -t 0 || -t 1 ]]
}

has_graphical_session() {
  [[ -n "${WAYLAND_DISPLAY:-}" || -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" || -n "${DISPLAY:-}" ]]
}

is_plugin_installed() {
  [[ -e "$OMARCHY_PLUGIN_TARGET/manifest.json" || -e "$OMARCHY_PLUGIN_ALIAS/manifest.json" || -L "$OMARCHY_PLUGIN_TARGET" || -L "$OMARCHY_PLUGIN_ALIAS" ]]
}

has_user_systemd() {
  if is_sandboxed; then
    return 1
  fi
  command -v systemctl >/dev/null 2>&1 && (
    systemctl --user show-environment >/dev/null 2>&1 ||
    systemctl --user is-system-running >/dev/null 2>&1
  )
}

is_omarchy_shell_running() {
  if is_sandboxed || ! has_graphical_session; then
    return 1
  fi
  command -v omarchy-shell >/dev/null 2>&1 &&
    OMARCHY_SHELL_IPC_TIMEOUT="${OMARCHY_SHELL_IPC_TIMEOUT:-1s}" omarchy-shell shell ping >/dev/null 2>&1
}

rescan_omarchy_plugins() {
  OMARCHY_SHELL_IPC_TIMEOUT="${OMARCHY_SHELL_IPC_TIMEOUT:-1s}" omarchy-shell shell rescanPlugins >/dev/null 2>&1 || true
}

reload_omarchy_shell() {
  local was_installed="$1"

  if is_sandboxed; then
    if [[ "$was_installed" == "1" || "$RESTART_SHELL_MODE" == "force" ]]; then
      echo "  ! Sandbox detected (TOMIGARCHY_SANDBOX=1); skipping Omarchy shell reload"
    fi
    return 0
  fi

  if [[ "$RESTART_SHELL_MODE" != "force" ]] && ! is_interactive_session; then
    if [[ "$was_installed" == "1" ]]; then
      echo "  ! Non-interactive or CI session detected; skipping Omarchy shell reload (run 'omarchy-restart-shell' or pass --restart-shell to apply updated QML)"
    fi
    return 0
  fi

  if ! is_omarchy_shell_running; then
    if [[ "$was_installed" == "1" || "$RESTART_SHELL_MODE" == "force" ]]; then
      echo "  ! Omarchy shell is not running in this session; skipping shell reload"
    fi
    return 0
  fi

  local should_restart=0
  if [[ "$RESTART_SHELL_MODE" == "force" ]]; then
    should_restart=1
  elif [[ "$RESTART_SHELL_MODE" == "auto" && "$was_installed" == "1" ]]; then
    should_restart=1
  fi

  if [[ "$should_restart" == "1" ]]; then
    if command -v omarchy-restart-shell >/dev/null 2>&1; then
      if omarchy-restart-shell; then
        echo "  ✓ Restarted Omarchy shell to reload updated QML"
      else
        rescan_omarchy_plugins
        echo "  ! Could not restart Omarchy shell automatically; run 'omarchy-restart-shell' to apply updated QML"
      fi
    else
      rescan_omarchy_plugins
      echo "  ✓ Triggered Omarchy shell plugin rescan"
      echo "  ! omarchy-restart-shell not found; run 'omarchy-restart-shell' or log out/in to reload updated QML"
    fi
    return 0
  fi

  rescan_omarchy_plugins
  echo "  ✓ Triggered Omarchy shell plugin rescan"
  if [[ "$was_installed" == "1" && "$RESTART_SHELL_MODE" == "never" ]]; then
    echo "  ! Skipped Omarchy shell restart (--no-restart-shell); run 'omarchy-restart-shell' to reload updated QML"
  fi
}

validate_plugin() {
  echo "Validating plugin manifest and files..."
  if command -v omarchy-plugin-validate >/dev/null 2>&1; then
    omarchy-plugin-validate "$PLUGIN_DIR"
    echo "  ✓ Validated with omarchy-plugin-validate"
  else
    # Fallback manifest validation
    if [[ ! -f "$PLUGIN_DIR/manifest.json" ]]; then
      echo "Error: $PLUGIN_DIR/manifest.json not found" >&2
      exit 1
    fi
    node - <<'NODE_VAL'
const fs = require('fs');
const path = require('path');
const p = path.resolve(process.env.PLUGIN_DIR, 'manifest.json');
const manifest = JSON.parse(fs.readFileSync(p, 'utf8'));
if (manifest.schemaVersion !== 1) throw new Error("Invalid schemaVersion");
if (manifest.id !== "tomigarchy.companion") throw new Error("Invalid id");
if (!manifest.entryPoints || !manifest.entryPoints.barWidget) throw new Error("Missing barWidget entryPoint");
const ep = path.resolve(process.env.PLUGIN_DIR, manifest.entryPoints.barWidget);
if (!fs.existsSync(ep)) throw new Error("Entry point file missing: " + ep);
console.log("  ✓ Manifest valid: id =", manifest.id);
NODE_VAL
  fi
}

vendor_deps_need_sync() {
  if [[ ! -d "$VENDOR_T3CODE_DIR" || ! -f "$VENDOR_LOCKFILE" ]]; then
    return 1
  fi

  if [[ ! -f "$VENDOR_MODULES_STAMP" ]]; then
    return 0
  fi

  if [[ "$VENDOR_LOCKFILE" -nt "$VENDOR_MODULES_STAMP" ]]; then
    return 0
  fi

  if [[ -f "$VENDOR_WORKSPACE_FILE" && "$VENDOR_WORKSPACE_FILE" -nt "$VENDOR_MODULES_STAMP" ]]; then
    return 0
  fi

  return 1
}

sync_workspace_dependencies() {
  if [[ ! -d "$VENDOR_T3CODE_DIR" || ! -f "$VENDOR_LOCKFILE" ]]; then
    return 0
  fi

  if [[ "$INSTALL_DEPS_MODE" == "never" ]]; then
    if vendor_deps_need_sync; then
      echo "  ! Skipped vendor/t3code dependency sync (--no-install-deps); dependencies appear missing or out of date (run 'npm run install:workspace' before restarting the daemon)"
    else
      echo "  ! Skipped vendor/t3code dependency sync (--no-install-deps)"
    fi
    return 0
  fi

  if is_sandboxed; then
    echo "  ! Sandbox detected (TOMIGARCHY_SANDBOX=1); skipping vendor/t3code dependency sync"
    return 0
  fi

  if ! vendor_deps_need_sync; then
    echo "  ✓ vendor/t3code workspace dependencies are up to date"
    return 0
  fi

  if ! command -v pnpm >/dev/null 2>&1; then
    echo "Error: vendor/t3code workspace dependencies are missing or out of date, but 'pnpm' was not found in PATH." >&2
    echo "Install pnpm and run 'pnpm --dir \"$VENDOR_T3CODE_DIR\" install --frozen-lockfile' (or 'npm run install:workspace')," >&2
    echo "or re-run with --no-install-deps to skip dependency syncing." >&2
    return 1
  fi

  echo "  Syncing vendor/t3code workspace dependencies..."
  if ! pnpm --dir "$VENDOR_T3CODE_DIR" install --frozen-lockfile; then
    echo "Error: Failed to sync vendor/t3code workspace dependencies via 'pnpm --dir \"$VENDOR_T3CODE_DIR\" install --frozen-lockfile'." >&2
    echo "Run 'npm run install:workspace' to resolve workspace dependencies, or re-run with --no-install-deps to skip dependency syncing." >&2
    return 1
  fi

  if [[ -f "$VENDOR_MODULES_STAMP" ]] && vendor_deps_need_sync; then
    touch "$VENDOR_MODULES_STAMP"
  fi
  echo "  ✓ Synced vendor/t3code workspace dependencies"
}

install_core_artifacts() {
  validate_plugin

  echo "Installing Tomigarchy companion..."

  # 0. Sync vendor/t3code workspace dependencies before restarting the daemon
  sync_workspace_dependencies

  # 1. User binary in ~/.local/bin
  mkdir -p "$BIN_DIR"
  ln -sfn "$REPO_DIR/bin/tomigarchy" "$BIN_DIR/tomigarchy"
  chmod +x "$BIN_DIR/tomigarchy"
  echo "  ✓ Linked tomigarchy in $BIN_DIR"

  # 2. XDG Data Avatar directory and starter pack
  mkdir -p "$AVATARS_DATA_DIR"
  chmod 700 "$AVATARS_DATA_DIR"
  if [[ -d "$AVATARS_SRC_DIR/starter" ]]; then
    mkdir -p "$AVATARS_DATA_DIR/starter"
    chmod 700 "$AVATARS_DATA_DIR/starter"
    cp -u "$AVATARS_SRC_DIR/starter/avatar.json" "$AVATARS_DATA_DIR/starter/" 2>/dev/null || cp "$AVATARS_SRC_DIR/starter/avatar.json" "$AVATARS_DATA_DIR/starter/"
    cp -u "$AVATARS_SRC_DIR/starter/sprites.png" "$AVATARS_DATA_DIR/starter/" 2>/dev/null || cp "$AVATARS_SRC_DIR/starter/sprites.png" "$AVATARS_DATA_DIR/starter/"
    echo "  ✓ Installed starter avatar pack to $AVATARS_DATA_DIR/starter"
  fi

  # 3. Omarchy Plugin Registration in ~/.config/omarchy/plugins/tomigarchy
  mkdir -p "$OMARCHY_PLUGINS_BASE"
  ln -sfn "$PLUGIN_DIR" "$OMARCHY_PLUGIN_TARGET"
  ln -sfn "$PLUGIN_DIR" "$OMARCHY_PLUGIN_ALIAS"
  echo "  ✓ Registered plugin at $OMARCHY_PLUGIN_TARGET (alias $OMARCHY_PLUGIN_ALIAS)"

  # 4. Systemd User Service installation
  mkdir -p "$SYSTEMD_USER_DIR"
  if [[ -f "$PACKAGING_DIR/$SERVICE_NAME" ]]; then
    cp "$PACKAGING_DIR/$SERVICE_NAME" "$SYSTEMD_USER_DIR/$SERVICE_NAME"
    echo "  ✓ Installed systemd service to $SYSTEMD_USER_DIR/$SERVICE_NAME"
  fi

  # Reload systemd and restart active service if available
  if has_user_systemd; then
    systemctl --user daemon-reload || true
    echo "  ✓ Reloaded systemd user daemon"
    if systemctl --user is-active --quiet "$SERVICE_NAME" 2>/dev/null; then
      systemctl --user restart "$SERVICE_NAME"
      echo "  ✓ Restarted active $SERVICE_NAME"
    fi
  fi
}

install_plugin() {
  local was_installed=0
  if is_plugin_installed; then
    was_installed=1
  fi

  install_core_artifacts
  reload_omarchy_shell "$was_installed"

  echo "Tomigarchy companion installation complete!"
}

uninstall_plugin() {
  echo "Uninstalling Tomigarchy companion..."

  # 1. Stop and disable service
  if has_user_systemd; then
    if systemctl --user is-active --quiet "$SERVICE_NAME" 2>/dev/null; then
      echo "  Stopping $SERVICE_NAME..."
      systemctl --user stop "$SERVICE_NAME" || true
    fi
    if systemctl --user is-enabled --quiet "$SERVICE_NAME" 2>/dev/null; then
      echo "  Disabling $SERVICE_NAME..."
      systemctl --user disable "$SERVICE_NAME" || true
    fi
  fi

  # 2. Remove service file
  if [[ -f "$SYSTEMD_USER_DIR/$SERVICE_NAME" ]]; then
    rm -f "$SYSTEMD_USER_DIR/$SERVICE_NAME"
    if has_user_systemd; then
      systemctl --user daemon-reload 2>/dev/null || true
    fi
    echo "  ✓ Removed $SYSTEMD_USER_DIR/$SERVICE_NAME"
  fi

  # 3. Disable plugin in Omarchy
  if ! is_sandboxed && command -v omarchy-plugin-disable >/dev/null 2>&1; then
    omarchy-plugin-disable "tomigarchy.companion" 2>/dev/null || true
  fi

  # 4. Remove plugin links
  if [[ -L "$OMARCHY_PLUGIN_TARGET" || -d "$OMARCHY_PLUGIN_TARGET" ]]; then
    rm -rf "$OMARCHY_PLUGIN_TARGET"
    echo "  ✓ Removed $OMARCHY_PLUGIN_TARGET"
  fi
  if [[ -L "$OMARCHY_PLUGIN_ALIAS" || -d "$OMARCHY_PLUGIN_ALIAS" ]]; then
    rm -rf "$OMARCHY_PLUGIN_ALIAS"
    echo "  ✓ Removed $OMARCHY_PLUGIN_ALIAS"
  fi

  # 5. Remove avatar data
  if [[ -d "$AVATARS_DATA_DIR/starter" ]]; then
    rm -rf "$AVATARS_DATA_DIR/starter"
    echo "  ✓ Removed $AVATARS_DATA_DIR/starter"
  fi
  if [[ -d "$AVATARS_DATA_DIR/starter-sentinel" ]]; then
    rm -rf "$AVATARS_DATA_DIR/starter-sentinel"
  fi
  if [[ -d "$AVATARS_DATA_DIR/starter-tomigarchy" ]]; then
    rm -rf "$AVATARS_DATA_DIR/starter-tomigarchy"
  fi
  rmdir "$AVATARS_DATA_DIR" 2>/dev/null || true

  # 6. Remove binary symlink if pointing to this repo
  if [[ -L "$BIN_DIR/tomigarchy" ]]; then
    target="$(readlink "$BIN_DIR/tomigarchy" || true)"
    if [[ "$target" == *"$REPO_DIR"* ]]; then
      rm -f "$BIN_DIR/tomigarchy"
      echo "  ✓ Removed $BIN_DIR/tomigarchy"
    fi
  fi
  if [[ -L "$BIN_DIR/tomigarchy-companion" ]]; then
    target="$(readlink "$BIN_DIR/tomigarchy-companion" || true)"
    if [[ "$target" == *"$REPO_DIR"* ]]; then
      rm -f "$BIN_DIR/tomigarchy-companion"
    fi
  fi

  # Trigger Omarchy shell rescan when a live shell is running
  if is_omarchy_shell_running; then
    rescan_omarchy_plugins
  fi

  echo "Tomigarchy companion uninstalled successfully."
}

enable_plugin() {
  local was_installed=0
  if is_plugin_installed; then
    was_installed=1
  fi

  install_core_artifacts

  # Enable Omarchy plugin in the bar
  if ! is_sandboxed && command -v omarchy-plugin-enable >/dev/null 2>&1; then
    omarchy-plugin-enable "tomigarchy.companion" --section right 2>/dev/null || omarchy-plugin-enable "tomigarchy.companion" 2>/dev/null || true
    echo "  ✓ Enabled plugin in Omarchy bar"
  fi

  # Enable and start systemd user service when a user systemd session is available
  if has_user_systemd; then
    systemctl --user enable --now "$SERVICE_NAME"
    echo "  ✓ Enabled and started $SERVICE_NAME"
  else
    echo "  ! User systemd session unavailable; skipping $SERVICE_NAME enable/start"
  fi

  reload_omarchy_shell "$was_installed"

  echo "Tomigarchy companion installation complete!"
}

disable_plugin() {
  if ! is_sandboxed && command -v omarchy-plugin-disable >/dev/null 2>&1; then
    omarchy-plugin-disable "tomigarchy.companion" 2>/dev/null || true
    echo "  ✓ Disabled plugin in Omarchy bar"
  fi

  if has_user_systemd; then
    systemctl --user disable --now "$SERVICE_NAME" 2>/dev/null || true
    echo "  ✓ Stopped and disabled $SERVICE_NAME"
  else
    echo "  ! User systemd session unavailable; skipping $SERVICE_NAME stop/disable"
  fi
}

check_status() {
  echo "=== Tomigarchy Companion Status ==="
  
  # Binaries
  if [[ -x "$BIN_DIR/tomigarchy" ]]; then
    echo "Binaries:           Installed ($BIN_DIR/tomigarchy)"
  else
    echo "Binaries:           Not found in $BIN_DIR"
  fi

  # Omarchy Plugin
  if [[ -e "$OMARCHY_PLUGIN_TARGET/manifest.json" || -e "$OMARCHY_PLUGIN_ALIAS/manifest.json" ]]; then
    echo "Omarchy Plugin:     Registered ($OMARCHY_PLUGIN_TARGET)"
  else
    echo "Omarchy Plugin:     Not registered"
  fi

  # Avatar Assets
  if [[ -d "$AVATARS_DATA_DIR/starter" || -d "$AVATARS_DATA_DIR/starter-tomigarchy" || -d "$AVATARS_DATA_DIR/starter-sentinel" ]]; then
    echo "Avatar Packs:       Available ($AVATARS_DATA_DIR)"
  else
    echo "Avatar Packs:       Not found in $AVATARS_DATA_DIR"
  fi

  # Systemd Service Unit
  if [[ -f "$SYSTEMD_USER_DIR/$SERVICE_NAME" ]]; then
    echo "Systemd Unit:       Installed ($SYSTEMD_USER_DIR/$SERVICE_NAME)"
  else
    echo "Systemd Unit:       Not installed"
  fi

  # Service Runtime
  if has_user_systemd && systemctl --user is-active --quiet "$SERVICE_NAME" 2>/dev/null; then
    echo "Service Status:     Active (running)"
  else
    echo "Service Status:     Inactive (stopped)"
  fi
}

ACTION="install"
RESTART_SHELL_MODE="auto"
INSTALL_DEPS_MODE="auto"

while (( $# > 0 )); do
  case "$1" in
    --install|-i)
      ACTION="install"
      shift
      ;;
    --uninstall|-u)
      ACTION="uninstall"
      shift
      ;;
    --status|-s)
      ACTION="status"
      shift
      ;;
    --enable|-e)
      ACTION="enable"
      shift
      ;;
    --disable|-d)
      ACTION="disable"
      shift
      ;;
    --validate|-v)
      ACTION="validate"
      shift
      ;;
    --restart-shell|--reload)
      RESTART_SHELL_MODE="force"
      shift
      ;;
    --no-restart-shell)
      RESTART_SHELL_MODE="never"
      shift
      ;;
    --no-install-deps)
      INSTALL_DEPS_MODE="never"
      shift
      ;;
    --help|-h)
      show_help
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      show_help
      exit 1
      ;;
  esac
done

export PLUGIN_DIR

case "$ACTION" in
  install)
    install_plugin
    ;;
  uninstall)
    uninstall_plugin
    ;;
  status)
    check_status
    ;;
  enable)
    enable_plugin
    ;;
  disable)
    disable_plugin
    ;;
  validate)
    validate_plugin
    ;;
esac
