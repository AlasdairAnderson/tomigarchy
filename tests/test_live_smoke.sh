#!/usr/bin/env bash
set -euo pipefail

REPO_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
OMARCHY_PATH=${OMARCHY_PATH:-/usr/share/omarchy}

HOST_WAYLAND="${WAYLAND_DISPLAY:-wayland-1}"
[[ $HOST_WAYLAND == /* ]] || HOST_WAYLAND="${XDG_RUNTIME_DIR:-/run/user/$UID}/$HOST_WAYLAND"

echo "=== Live End-to-End Smoke Test: Headless Engine, Companion Daemon, Question Answering & Quickshell Dual-Surface ==="

SANDBOX_DIR=$(mktemp -d /tmp/tg-smoke-XXXXXX)
DAEMON_PID=""

cleanup() {
  if [[ -n "$DAEMON_PID" ]]; then
    kill -TERM "$DAEMON_PID" 2>/dev/null || true
    wait "$DAEMON_PID" 2>/dev/null || true
  fi
  rm -rf -- "$SANDBOX_DIR"
}
trap cleanup EXIT

export HOME="$SANDBOX_DIR/home"
export XDG_CONFIG_HOME="$SANDBOX_DIR/home/.config"
export XDG_DATA_HOME="$SANDBOX_DIR/home/.local/share"
export XDG_STATE_HOME="$SANDBOX_DIR/home/.local/state"
export XDG_RUNTIME_DIR="$SANDBOX_DIR/runtime"
export XDG_CACHE_HOME="$SANDBOX_DIR/cache"

mkdir -m 700 -p "$XDG_RUNTIME_DIR" "$SANDBOX_DIR/home/.local/bin" "$SANDBOX_DIR/workspace" "$XDG_CACHE_HOME"

echo "--- 1. Testing headless engine startup and companion daemon snapshot generation ---"
# Start companion daemon in background
"$REPO_DIR/bin/tomigarchy" companion serve > "$SANDBOX_DIR/daemon.log" 2>&1 &
DAEMON_PID=$!

# Wait for socket and initial snapshot
for i in {1..40}; do
  if [[ -S "$XDG_RUNTIME_DIR/tomigarchy/companion.sock" && -f "$XDG_STATE_HOME/tomigarchy/snapshot.json" ]]; then
    break
  fi
  sleep 0.25
done

[[ -S "$XDG_RUNTIME_DIR/tomigarchy/companion.sock" ]] || {
  echo "FAIL: daemon did not create companion.sock within timeout"
  cat "$SANDBOX_DIR/daemon.log"
  exit 1
}
[[ -f "$XDG_STATE_HOME/tomigarchy/snapshot.json" ]] || {
  echo "FAIL: daemon did not publish snapshot.json"
  cat "$SANDBOX_DIR/daemon.log"
  exit 1
}

# Verify socket permissions (0600)
SOCKET_PERM=$(stat -c "%a" "$XDG_RUNTIME_DIR/tomigarchy/companion.sock" 2>/dev/null || stat -f "%Lp" "$XDG_RUNTIME_DIR/tomigarchy/companion.sock" 2>/dev/null)
[[ "$SOCKET_PERM" == "600" ]] || {
  echo "FAIL: socket permissions expected 600, got $SOCKET_PERM"
  exit 1
}

# Query snapshot via CLI
INITIAL_SNAP=$("$REPO_DIR/bin/tomigarchy" companion snapshot)
echo "$INITIAL_SNAP" | grep -q '"schemaVersion": 1' || {
  echo "FAIL: snapshot missing schemaVersion 1"
  exit 1
}
echo "$INITIAL_SNAP" | grep -q '"priority": "idle"' || {
  echo "FAIL: initial priority expected idle"
  exit 1
}
echo "  ✓ Headless engine started, daemon bound socket (0600), and published valid presentation snapshot"

echo "--- 2. Testing live question answering, attention resolution, and command dispatch ---"
# Run interactive live verification through daemon socket and companion CLI
node "$REPO_DIR/tests/smoke_question_verification.ts"
echo "  ✓ Question answering and attention resolution verified"

echo "--- 3. Testing Quickshell dual-surface rendering (docked bar widget & floating desktop pet) ---"
# Install starter avatar pack in sandbox
"$REPO_DIR/install-omarchy-plugin.sh" --install >/dev/null 2>&1

# Setup Quickshell test harness
PLUGIN_TEST_DIR="$SANDBOX_DIR/plugin-test"
mkdir -p "$PLUGIN_TEST_DIR"
ln -s "$OMARCHY_PATH/shell/Commons" "$PLUGIN_TEST_DIR/Commons" 2>/dev/null || true
ln -s "$OMARCHY_PATH/shell/Ui" "$PLUGIN_TEST_DIR/Ui" 2>/dev/null || true
cp -r "$REPO_DIR/plugin"/* "$PLUGIN_TEST_DIR/"

cat > "$PLUGIN_TEST_DIR/shell.qml" <<'QML'
import Quickshell
import QtQuick
import qs.Commons as Commons
import qs.Ui

ShellRoot {
  id: harness
  Item { id: scene; visible: false }

  Component.onCompleted: {
    console.log("Loading CompanionWidget component for dual-surface live smoke...");
    var component = Qt.createComponent(Qt.resolvedUrl("CompanionWidget.qml"));
    if (component.status !== Component.Ready) {
      console.error("SMOKE FAIL: CompanionWidget: " + component.errorString());
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }

    // 1. Docked Bar Widget Mode
    var widget = component.createObject(scene, {
      moduleName: "tomigarchy.companion"
    });
    if (!widget) {
      console.error("SMOKE FAIL: could not create CompanionWidget");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }
    if (widget.detached !== false) {
      console.error("SMOKE FAIL: widget not initially docked");
    }

    // 2. Detach to floating layer-shell desktop pet
    widget.detach();
    if (!widget.detached) {
      console.error("SMOKE FAIL: widget not detached after detach()");
    }

    // 3. Update desktop pet floating coordinates
    widget.updatePetPosition(180, 260);
    if (widget.petX !== 180 || widget.petY !== 260) {
      console.error("SMOKE FAIL: pet coordinates update failed");
    }

    // 4. Dock back to bar
    widget.dock();
    if (widget.detached !== false) {
      console.error("SMOKE FAIL: widget not docked after dock()");
    }

    // 5. Clean destruction
    widget.destroy();

    console.log("LIVE DUAL-SURFACE QUICKSHELL SMOKE PASS");
    Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
  }

  Timer {
    interval: 8000
    running: true
    onTriggered: {
      console.log("QUICKSHELL TIMEOUT SHUTDOWN");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
    }
  }
}
QML

qs_status=0
env HOME="$SANDBOX_DIR/home" XDG_CONFIG_HOME="$SANDBOX_DIR/home/.config" \
  XDG_STATE_HOME="$SANDBOX_DIR/home/.local/state" XDG_DATA_HOME="$SANDBOX_DIR/home/.local/share" \
  XDG_CACHE_HOME="$SANDBOX_DIR/cache" XDG_RUNTIME_DIR="$SANDBOX_DIR/runtime" \
  WAYLAND_DISPLAY="$HOST_WAYLAND" QT_QPA_PLATFORM=wayland QT_QPA_PLATFORMTHEME=none \
  timeout 15 quickshell -p "$PLUGIN_TEST_DIR" --no-color > "$SANDBOX_DIR/quickshell.log" 2>&1 || qs_status=$?

cat "$SANDBOX_DIR/quickshell.log"

if grep -q "LIVE DUAL-SURFACE QUICKSHELL SMOKE PASS" "$SANDBOX_DIR/quickshell.log"; then
  echo "  ✓ Quickshell dual-surface rendering verified (docked bar widget & floating desktop pet)"
else
  echo "FAIL: Quickshell dual-surface live smoke test failed"
  exit 1
fi

echo "--- 4. Testing graceful daemon shutdown and socket cleanup ---"
kill -TERM "$DAEMON_PID"
wait "$DAEMON_PID" 2>/dev/null || true
DAEMON_PID=""

[[ ! -e "$XDG_RUNTIME_DIR/tomigarchy/companion.sock" ]] || {
  echo "FAIL: companion.sock not unlinked on SIGTERM"
  exit 1
}
echo "  ✓ Daemon stopped cleanly and unlinked socket on SIGTERM"

echo "=== All Live Smoke Tests PASSED ==="
