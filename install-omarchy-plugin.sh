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
OMARCHY_PLUGIN_TARGET="${OMARCHY_PLUGINS_BASE}/tomigarchy.companion"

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
  --enable, -e      Enable and start systemd service and Omarchy bar widget
  --disable, -d     Stop and disable systemd service and Omarchy bar widget
  --status, -s      Check installation and runtime status
  --validate, -v    Validate plugin manifest and structure against Omarchy schema
  --help, -h        Show this help message
HELP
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

  # 1. User binaries in ~/.local/bin
  mkdir -p "$BIN_DIR"
  ln -sfn "$REPO_DIR/bin/tomigarchy" "$BIN_DIR/tomigarchy"
  ln -sfn "$REPO_DIR/bin/tomigarchy-companion" "$BIN_DIR/tomigarchy-companion"
  chmod +x "$BIN_DIR/tomigarchy" "$BIN_DIR/tomigarchy-companion"
  echo "  ✓ Linked binaries in $BIN_DIR"

  # 2. XDG Data Avatar directory and starter pack
  mkdir -m 700 -p "$AVATARS_DATA_DIR"
  if [[ -d "$AVATARS_SRC_DIR/starter" ]]; then
    mkdir -m 700 -p "$AVATARS_DATA_DIR/starter-sentinel"
    cp -u "$AVATARS_SRC_DIR/starter/avatar.json" "$AVATARS_DATA_DIR/starter-sentinel/" 2>/dev/null || cp "$AVATARS_SRC_DIR/starter/avatar.json" "$AVATARS_DATA_DIR/starter-sentinel/"
    cp -u "$AVATARS_SRC_DIR/starter/sprites.png" "$AVATARS_DATA_DIR/starter-sentinel/" 2>/dev/null || cp "$AVATARS_SRC_DIR/starter/sprites.png" "$AVATARS_DATA_DIR/starter-sentinel/"
    ln -sfn "$AVATARS_DATA_DIR/starter-sentinel" "$AVATARS_DATA_DIR/starter"
    echo "  ✓ Installed starter avatar pack to $AVATARS_DATA_DIR/starter-sentinel"
  fi

  # 3. Omarchy Plugin Registration in ~/.config/omarchy/plugins
  mkdir -p "$OMARCHY_PLUGINS_BASE"
  ln -sfn "$PLUGIN_DIR" "$OMARCHY_PLUGIN_TARGET"
  echo "  ✓ Registered plugin at $OMARCHY_PLUGIN_TARGET"

  # 4. Systemd User Service installation
  mkdir -p "$SYSTEMD_USER_DIR"
  if [[ -f "$PACKAGING_DIR/$SERVICE_NAME" ]]; then
    cp "$PACKAGING_DIR/$SERVICE_NAME" "$SYSTEMD_USER_DIR/$SERVICE_NAME"
    echo "  ✓ Installed systemd service to $SYSTEMD_USER_DIR/$SERVICE_NAME"
  fi

  # Reload systemd if available
  if systemctl --user is-system-running >/dev/null 2>&1 || systemctl --user status >/dev/null 2>&1; then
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

  # 4. Remove plugin link
  if [[ -L "$OMARCHY_PLUGIN_TARGET" || -d "$OMARCHY_PLUGIN_TARGET" ]]; then
    rm -rf "$OMARCHY_PLUGIN_TARGET"
    echo "  ✓ Removed $OMARCHY_PLUGIN_TARGET"
  fi

  # 5. Remove avatar data
  if [[ -L "$AVATARS_DATA_DIR/starter" ]]; then
    rm -f "$AVATARS_DATA_DIR/starter"
  elif [[ -d "$AVATARS_DATA_DIR/starter" ]]; then
    rm -rf "$AVATARS_DATA_DIR/starter"
  fi
  if [[ -d "$AVATARS_DATA_DIR/starter-sentinel" ]]; then
    rm -rf "$AVATARS_DATA_DIR/starter-sentinel"
    echo "  ✓ Removed $AVATARS_DATA_DIR/starter-sentinel"
  fi
  rmdir "$AVATARS_DATA_DIR" 2>/dev/null || true

  # 6. Remove binary symlinks if pointing to this repo
  for bin in tomigarchy tomigarchy-companion; do
    if [[ -L "$BIN_DIR/$bin" ]]; then
      target="$(readlink "$BIN_DIR/$bin" || true)"
      if [[ "$target" == *"$REPO_DIR"* ]]; then
        rm -f "$BIN_DIR/$bin"
        echo "  ✓ Removed $BIN_DIR/$bin"
      fi
    fi
  done

  # Trigger Omarchy shell rescan
  if command -v omarchy-shell >/dev/null 2>&1; then
    omarchy-shell shell rescanPlugins >/dev/null 2>&1 || true
  fi

  echo "Tomigarchy companion uninstalled successfully."
}

enable_plugin() {
  # Enable Omarchy plugin
  if command -v omarchy-plugin-enable >/dev/null 2>&1; then
    omarchy-plugin-enable "tomigarchy.companion" --section right 2>/dev/null || omarchy-plugin-enable "tomigarchy.companion" 2>/dev/null || true
    echo "  ✓ Enabled plugin in Omarchy bar"
  fi

  # Enable and start systemd service
  if systemctl --user daemon-reload 2>/dev/null; then
    systemctl --user enable --now "$SERVICE_NAME" || true
    echo "  ✓ Enabled and started $SERVICE_NAME"
  fi
}

disable_plugin() {
  if command -v omarchy-plugin-disable >/dev/null 2>&1; then
    omarchy-plugin-disable "tomigarchy.companion" 2>/dev/null || true
    echo "  ✓ Disabled plugin in Omarchy bar"
  fi

  if systemctl --user status "$SERVICE_NAME" >/dev/null 2>&1; then
    systemctl --user disable --now "$SERVICE_NAME" || true
    echo "  ✓ Stopped and disabled $SERVICE_NAME"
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
  if [[ -e "$OMARCHY_PLUGIN_TARGET/manifest.json" ]]; then
    echo "Omarchy Plugin:     Registered ($OMARCHY_PLUGIN_TARGET)"
  else
    echo "Omarchy Plugin:     Not registered"
  fi

  # Avatar Assets
  if [[ -d "$AVATARS_DATA_DIR/starter-sentinel" || -d "$AVATARS_DATA_DIR/starter" ]]; then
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
ENABLE_FLAG=false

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
      ENABLE_FLAG=true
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
    if [[ "$ENABLE_FLAG" == true ]]; then
      enable_plugin
    fi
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
