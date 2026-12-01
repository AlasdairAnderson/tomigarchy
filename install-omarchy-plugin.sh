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
  --install, -i     Install and register plugin, binaries, avatars, and service (default)
  --uninstall, -u   Remove plugin registration, systemd service, and binary links
  --enable, -e      Install plugin and service, enable Omarchy bar widget, and enable/start service
  --disable, -d     Disable Omarchy bar widget and stop/disable background service
  --status, -s      Check installation and runtime status
  --validate, -v    Validate plugin manifest and structure against Omarchy schema
  --help, -h        Show this help message
HELP
}

has_user_systemd() {
  command -v systemctl >/dev/null 2>&1 && (
    systemctl --user show-environment >/dev/null 2>&1 ||
    systemctl --user is-system-running >/dev/null 2>&1
  )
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

install_plugin() {
  validate_plugin

  echo "Installing Tomigarchy companion..."

  # 1. User binary in ~/.local/bin
  mkdir -p "$BIN_DIR"
  ln -sfn "$REPO_DIR/bin/tomigarchy" "$BIN_DIR/tomigarchy"
  chmod +x "$BIN_DIR/tomigarchy"
  echo "  ✓ Linked tomigarchy in $BIN_DIR"

  # 2. XDG Data Avatar directory and starter pack
  mkdir -m 700 -p "$AVATARS_DATA_DIR"
  if [[ -d "$AVATARS_SRC_DIR/starter" ]]; then
    mkdir -m 700 -p "$AVATARS_DATA_DIR/starter"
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

  # Reload systemd if available
  if has_user_systemd; then
    systemctl --user daemon-reload || true
    echo "  ✓ Reloaded systemd user daemon"
  fi

  # Trigger Omarchy shell rescan if running
  if command -v omarchy-shell >/dev/null 2>&1; then
    omarchy-shell shell rescanPlugins >/dev/null 2>&1 || true
    echo "  ✓ Triggered Omarchy shell plugin rescan"
  fi

  echo "Tomigarchy companion installation complete!"
}

uninstall_plugin() {
  echo "Uninstalling Tomigarchy companion..."

  # 1. Stop and disable service
  if systemctl --user is-active --quiet "$SERVICE_NAME" 2>/dev/null; then
    echo "  Stopping $SERVICE_NAME..."
    systemctl --user stop "$SERVICE_NAME" || true
  fi
  if systemctl --user is-enabled --quiet "$SERVICE_NAME" 2>/dev/null; then
    echo "  Disabling $SERVICE_NAME..."
    systemctl --user disable "$SERVICE_NAME" || true
  fi

  # 2. Remove service file
  if [[ -f "$SYSTEMD_USER_DIR/$SERVICE_NAME" ]]; then
    rm -f "$SYSTEMD_USER_DIR/$SERVICE_NAME"
    systemctl --user daemon-reload 2>/dev/null || true
    echo "  ✓ Removed $SYSTEMD_USER_DIR/$SERVICE_NAME"
  fi

  # 3. Disable plugin in Omarchy
  if command -v omarchy-plugin-disable >/dev/null 2>&1; then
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

  # Trigger Omarchy shell rescan
  if command -v omarchy-shell >/dev/null 2>&1; then
    omarchy-shell shell rescanPlugins >/dev/null 2>&1 || true
  fi

  echo "Tomigarchy companion uninstalled successfully."
}

enable_plugin() {
  install_plugin

  # Enable Omarchy plugin in the bar
  if command -v omarchy-plugin-enable >/dev/null 2>&1; then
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
}

disable_plugin() {
  if command -v omarchy-plugin-disable >/dev/null 2>&1; then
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
  if systemctl --user is-active --quiet "$SERVICE_NAME" 2>/dev/null; then
    echo "Service Status:     Active (running)"
  else
    echo "Service Status:     Inactive (stopped)"
  fi
}

ACTION="install"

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
