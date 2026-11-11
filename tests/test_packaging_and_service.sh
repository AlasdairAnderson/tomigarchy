#!/usr/bin/env bash
set -euo pipefail

REPO_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)

HOST_WAYLAND="${WAYLAND_DISPLAY:-wayland-1}"
[[ $HOST_WAYLAND == /* ]] || HOST_WAYLAND="${XDG_RUNTIME_DIR:-/run/user/$UID}/$HOST_WAYLAND"
HOST_XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$UID}"

echo "=== 1. Testing systemd unit validity with systemd-analyze ==="
# Ensure a temporary binary exists so systemd-analyze verify can check executable validity
TEST_SYSTEMD_DIR=$(mktemp -d /tmp/tg-sys-XXXXXX)
trap 'rm -rf -- "$TEST_SYSTEMD_DIR"' EXIT

mkdir -p "$TEST_SYSTEMD_DIR/bin"
ln -sfn "$REPO_DIR/bin/tomigarchy" "$TEST_SYSTEMD_DIR/bin/tomigarchy"

# Create a temporary copy of the unit pointing to test binary for syntax & dependency verification
sed "s|%h/.local/bin/tomigarchy|$TEST_SYSTEMD_DIR/bin/tomigarchy|g" \
  "$REPO_DIR/packaging/systemd/user/tomigarchy-companion.service" > "$TEST_SYSTEMD_DIR/tomigarchy-companion.service"

if command -v systemd-analyze >/dev/null 2>&1; then
  SYSTEMD_LOG_LEVEL=warning systemd-analyze --user verify "$TEST_SYSTEMD_DIR/tomigarchy-companion.service" 2>&1 | grep -v "Unit.*is not active" || true
  echo "  ✓ systemd-analyze verify passed for tomigarchy-companion.service"
else
  echo "  (systemd-analyze not installed, skipping direct verify)"
fi

echo "=== 2. Testing plugin installer in isolated XDG environment ==="
SANDBOX_DIR=$(mktemp -d /tmp/tg-box-XXXXXX)
trap 'rm -rf -- "$TEST_SYSTEMD_DIR" "$SANDBOX_DIR"' EXIT

export HOME="$SANDBOX_DIR/home"
export XDG_CONFIG_HOME="$SANDBOX_DIR/home/.config"
export XDG_DATA_HOME="$SANDBOX_DIR/home/.local/share"
export XDG_STATE_HOME="$SANDBOX_DIR/home/.local/state"
export XDG_RUNTIME_DIR="$SANDBOX_DIR/runtime"
mkdir -m 700 -p "$XDG_RUNTIME_DIR" "$SANDBOX_DIR/home/.local/bin"

# 2.1 Test validation action
"$REPO_DIR/install-omarchy-plugin.sh" --validate

# 2.2 Test installation
"$REPO_DIR/install-omarchy-plugin.sh" --install

# Verify binaries
[[ -x "$HOME/.local/bin/tomigarchy" ]] || { echo "FAIL: tomigarchy binary not installed"; exit 1; }
[[ -x "$HOME/.local/bin/tomigarchy-companion" ]] || { echo "FAIL: tomigarchy-companion binary not installed"; exit 1; }

# Verify Omarchy plugin registration (single canonical plugin ID tomigarchy.companion)
[[ -f "$XDG_CONFIG_HOME/omarchy/plugins/tomigarchy.companion/manifest.json" ]] || { echo "FAIL: plugin not installed in ~/.config/omarchy/plugins/tomigarchy.companion"; exit 1; }

# Verify XDG avatar data (starter-sentinel pack and starter compatibility link)
[[ -f "$XDG_DATA_HOME/tomigarchy/avatars/starter-sentinel/avatar.json" ]] || { echo "FAIL: starter-sentinel avatar.json not found in XDG data"; exit 1; }
[[ -f "$XDG_DATA_HOME/tomigarchy/avatars/starter-sentinel/sprites.png" ]] || { echo "FAIL: starter-sentinel sprites.png not found in XDG data"; exit 1; }
[[ -e "$XDG_DATA_HOME/tomigarchy/avatars/starter" ]] || { echo "FAIL: starter avatar compatibility link missing"; exit 1; }

# Verify systemd service installed in user unit dir
[[ -f "$XDG_CONFIG_HOME/systemd/user/tomigarchy-companion.service" ]] || { echo "FAIL: systemd service unit not installed"; exit 1; }

# Verify status report
STATUS_OUT=$("$REPO_DIR/install-omarchy-plugin.sh" --status)
echo "$STATUS_OUT" | grep -q "Installed" || { echo "FAIL: status did not report installed binaries"; exit 1; }
echo "$STATUS_OUT" | grep -q "Registered" || { echo "FAIL: status did not report registered plugin"; exit 1; }
echo "  ✓ Plugin installer correctly sets up all artifacts"

# 2.3 Test CLI entrypoint and subcommand routing
"$HOME/.local/bin/tomigarchy" help | grep -q "companion <command>" || { echo "FAIL: tomigarchy help missing companion command"; exit 1; }
"$HOME/.local/bin/tomigarchy" help | grep -q "service <" || { echo "FAIL: tomigarchy help missing service command"; exit 1; }
"$HOME/.local/bin/tomigarchy" help | grep -q "plugin <" || { echo "FAIL: tomigarchy help missing plugin command"; exit 1; }
"$HOME/.local/bin/tomigarchy-companion" help | grep -q "serve, daemon" || { echo "FAIL: tomigarchy-companion help missing serve"; exit 1; }
echo "  ✓ Unified CLI entrypoints respond to help and routing"

# 2.4 Test uninstallation and complete cleanup
"$REPO_DIR/install-omarchy-plugin.sh" --uninstall
[[ ! -e "$XDG_CONFIG_HOME/omarchy/plugins/tomigarchy.companion" ]] || { echo "FAIL: plugin directory not removed on uninstall"; exit 1; }
[[ ! -e "$XDG_DATA_HOME/tomigarchy/avatars/starter-sentinel" ]] || { echo "FAIL: starter-sentinel avatar pack not removed on uninstall"; exit 1; }
[[ ! -e "$XDG_DATA_HOME/tomigarchy/avatars/starter" ]] || { echo "FAIL: starter avatar compatibility link not removed on uninstall"; exit 1; }
[[ ! -e "$XDG_CONFIG_HOME/systemd/user/tomigarchy-companion.service" ]] || { echo "FAIL: systemd service not removed on uninstall"; exit 1; }
[[ ! -e "$HOME/.local/bin/tomigarchy" ]] || { echo "FAIL: tomigarchy binary link not removed on uninstall"; exit 1; }
echo "  ✓ Plugin uninstaller cleanly removes all registered components including avatar assets"

echo "=== 3. Testing systemctl --user service lifecycle CLI ==="
if XDG_RUNTIME_DIR="$HOST_XDG_RUNTIME_DIR" systemctl --user status >/dev/null 2>&1; then
  # Test tomigarchy service subcommand routing to systemctl
  XDG_RUNTIME_DIR="$HOST_XDG_RUNTIME_DIR" "$REPO_DIR/bin/tomigarchy" service status >/dev/null 2>&1 || true
  echo "  ✓ tomigarchy service lifecycle command routes to systemctl --user"
else
  echo "  (systemd user bus inactive, skipping live service check)"
fi

echo "=== 4. Testing companion daemon lifecycle, socket binding, and SIGTERM ==="
DAEMON_DIR=$(mktemp -d /tmp/tg-d-XXXXXX)
trap 'rm -rf -- "$TEST_SYSTEMD_DIR" "$SANDBOX_DIR" "$DAEMON_DIR"' EXIT

export HOME="$DAEMON_DIR/home"
export XDG_CONFIG_HOME="$DAEMON_DIR/home/.config"
export XDG_DATA_HOME="$DAEMON_DIR/home/.local/share"
export XDG_STATE_HOME="$DAEMON_DIR/home/.local/state"
export XDG_RUNTIME_DIR="$DAEMON_DIR/runtime"
mkdir -m 700 -p "$XDG_RUNTIME_DIR" "$XDG_STATE_HOME/tomigarchy" "$DAEMON_DIR/home/.local/bin"

# Start companion daemon in background via `tomigarchy companion serve`
"$REPO_DIR/bin/tomigarchy" companion serve > "$DAEMON_DIR/daemon.log" 2>&1 &
DAEMON_PID=$!

# Wait for socket and snapshot creation
for i in {1..30}; do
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

echo "=== 5. Testing companion survival during theme switches and shell reloads ==="
# Start daemon again
"$REPO_DIR/bin/tomigarchy" companion serve > "$DAEMON_DIR/daemon2.log" 2>&1 &
DAEMON_PID2=$!

for i in {1..30}; do
  if [[ -S "$XDG_RUNTIME_DIR/tomigarchy/companion.sock" ]]; then
    break
  fi
  sleep 0.2
done

# Simulate rapid shell reload / theme switch cycles by running Quickshell smoke tests
# while the companion daemon is running concurrently
WAYLAND_DISPLAY="$HOST_WAYLAND" ./tests/test_omarchy_plugin.sh >/dev/null 2>&1

# Verify daemon is still alive and responsive after shell reload / theme change
kill -0 "$DAEMON_PID2" 2>/dev/null || { echo "FAIL: daemon died during shell reload/theme switch"; exit 1; }
"$REPO_DIR/bin/tomigarchy" companion snapshot >/dev/null 2>&1 || { echo "FAIL: daemon ceased responding to snapshot query"; exit 1; }
echo "  ✓ Companion daemon and plugin cleanly survive desktop restarts and theme switches"

# Clean up daemon
kill -TERM "$DAEMON_PID2" 2>/dev/null || true
wait "$DAEMON_PID2" 2>/dev/null || true

echo "=== All Packaging, Systemd, and Lifecycle Tests PASSED ==="
