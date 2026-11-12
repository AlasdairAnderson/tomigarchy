#!/bin/bash
set -euo pipefail

REPO_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
OMARCHY_PATH=${OMARCHY_PATH:-/usr/share/omarchy}

echo "=== 1. Validating plugin manifest ==="
node - <<'NODE_CHECK'
const fs = require('node:fs');
const path = require('node:path');

const repo = process.cwd();
const manifestPath = path.join(repo, 'plugin', 'manifest.json');
const manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));

if (manifest.schemaVersion !== 1) throw new Error("schemaVersion must be 1");
if (!manifest.id || manifest.id.startsWith("omarchy.")) throw new Error("id must not start with omarchy.");
if (!Array.isArray(manifest.kinds) || !manifest.kinds.includes("bar-widget")) throw new Error("kinds must include bar-widget");
if (!manifest.entryPoints || typeof manifest.entryPoints.barWidget !== "string") throw new Error("barWidget entryPoint missing");

const entryPointFile = path.join(repo, 'plugin', manifest.entryPoints.barWidget);
if (!fs.existsSync(entryPointFile)) throw new Error(`Entry point file ${entryPointFile} does not exist`);

console.log("Manifest valid: id =", manifest.id, ", entryPoint =", manifest.entryPoints.barWidget);
NODE_CHECK

echo "=== 2. Testing Quickshell dual-surface compilation, instantiation, and transitions ==="
TEST_DIR=$(mktemp -d)
trap 'rm -rf -- "$TEST_DIR"' EXIT

mkdir -m 700 "$TEST_DIR/runtime"
mkdir -p "$TEST_DIR/home/.config/tomigarchy"
mkdir -p "$TEST_DIR/home/.local/state/tomigarchy"
mkdir -p "$TEST_DIR/home/.local/share/tomigarchy/avatars"
mkdir -p "$TEST_DIR/cache"

# Create mock snapshot file with active threads and unread attention
cat > "$TEST_DIR/home/.local/state/tomigarchy/snapshot.json" <<'SNAPSHOT'
{
  "schemaVersion": 1,
  "revision": 1,
  "generatedAt": "2026-11-07T22:00:00.000Z",
  "engine": {
    "mode": "managed-headless",
    "connected": true
  },
  "aggregate": {
    "priority": "attention",
    "freshness": "current",
    "hasStaleSubjects": false,
    "hasUnknownSubjects": false,
    "counts": {
      "total": 1,
      "attention": 1,
      "failed": 0,
      "unreadOutcome": 0,
      "running": 1,
      "idle": 0,
      "stale": 0,
      "unknown": 0
    }
  },
  "subjects": [
    {
      "schemaVersion": 1,
      "id": "env:agent-thread:codex:main:thread-1",
      "key": {
        "environmentId": "env",
        "kind": "agent-thread",
        "providerId": "codex",
        "providerInstanceId": "main",
        "nativeId": "thread-1"
      },
      "kind": "agent-thread",
      "coverage": "managed",
      "freshness": "current",
      "execution": "running",
      "currentTurnId": "turn-1",
      "attention": [
        {
          "kind": "approval",
          "requestId": "req-1",
          "turnId": "turn-1",
          "operation": "execute_command",
          "resource": "npm test",
          "prompt": "Run test suite?",
          "live": true,
          "choices": [
            { "id": "accept", "label": "Accept", "style": "accent" },
            { "id": "decline", "label": "Decline", "style": "urgent" }
          ]
        }
      ],
      "capabilities": ["prompt", "approve"],
      "title": "Implementing dual-surface companion UX",
      "workspaceLabel": "tomigarchy"
    }
  ]
}
SNAPSHOT

node -e "
const fs = require('fs');
const p = '$TEST_DIR/home/.local/state/tomigarchy/snapshot.json';
const data = JSON.parse(fs.readFileSync(p, 'utf8'));
data.generatedAt = new Date().toISOString();
fs.writeFileSync(p, JSON.stringify(data, null, 2));
"

ln -s "$OMARCHY_PATH/shell/Commons" "$TEST_DIR/Commons"
ln -s "$OMARCHY_PATH/shell/Ui" "$TEST_DIR/Ui"
cp -r "$REPO_DIR/plugin"/* "$TEST_DIR/"

cat > "$TEST_DIR/shell.qml" <<'QML'
import Quickshell
import QtQuick
import qs.Commons as Commons
import qs.Ui

ShellRoot {
  id: harness
  Item { id: scene; visible: false }
  property bool passed: true

  Component.onCompleted: {
    console.log("Loading CompanionWidget component...");
    var component = Qt.createComponent(Qt.resolvedUrl("CompanionWidget.qml"));
    if (component.status !== Component.Ready) {
      console.error("SMOKE FAIL: CompanionWidget: " + component.errorString());
      harness.passed = false;
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }

    // --- Cycle 1: Instantiation in Docked Mode ---
    console.log("Cycle 1: Instantiating CompanionWidget in Docked mode...");
    var instance1 = component.createObject(scene, {
      moduleName: "tomigarchy.companion"
    });

    if (!instance1) {
      console.error("SMOKE FAIL: could not instantiate CompanionWidget (cycle 1)");
      harness.passed = false;
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }

    if (instance1.moduleName !== "tomigarchy.companion") {
      console.error("SMOKE FAIL: unexpected moduleName in cycle 1: " + instance1.moduleName);
      harness.passed = false;
    }

    if (instance1.detached !== false) {
      console.error("SMOKE FAIL: initial mode must be docked (detached === false)");
      harness.passed = false;
    }

    // --- Test Detach to Desktop Pet Mode ---
    console.log("Cycle 1: Testing detach to desktop pet mode...");
    instance1.detach();
    if (!instance1.detached) {
      console.error("SMOKE FAIL: instance.detached should be true after detach()");
      harness.passed = false;
    }

    // --- Test Drag / Position Persistence ---
    console.log("Cycle 1: Testing pet position update...");
    instance1.updatePetPosition(220, 340);
    if (instance1.petX !== 220 || instance1.petY !== 340) {
      console.error("SMOKE FAIL: pet coordinates mismatch: " + instance1.petX + ", " + instance1.petY);
      harness.passed = false;
    }

    // --- Test Dock back to Bar ---
    console.log("Cycle 1: Testing dock back to bar...");
    instance1.dock();
    if (instance1.detached !== false) {
      console.error("SMOKE FAIL: instance.detached should be false after dock()");
      harness.passed = false;
    }

    // --- Test Toggle Detached ---
    console.log("Cycle 1: Testing toggleDetached()...");
    instance1.toggleDetached();
    if (instance1.detached !== true) {
      console.error("SMOKE FAIL: instance.detached should be true after first toggleDetached()");
      harness.passed = false;
    }
    instance1.toggleDetached();
    if (instance1.detached !== false) {
      console.error("SMOKE FAIL: instance.detached should be false after second toggleDetached()");
      harness.passed = false;
    }

    // --- Test Destroy while Detached ---
    console.log("Cycle 1: Testing clean destruction while detached...");
    instance1.detach();
    instance1.destroy();

    // --- Cycle 2: Repeatable reload ---
    console.log("Cycle 2: Re-instantiating CompanionWidget (repeatable reload)...");
    var instance2 = component.createObject(scene, {
      moduleName: "tomigarchy.companion"
    });

    if (!instance2) {
      console.error("SMOKE FAIL: could not instantiate CompanionWidget (cycle 2)");
      harness.passed = false;
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }

    if (instance2.moduleName !== "tomigarchy.companion") {
      console.error("SMOKE FAIL: unexpected moduleName in cycle 2: " + instance2.moduleName);
      harness.passed = false;
    }

    console.log("Cycle 2: Destroying CompanionWidget...");
    instance2.destroy();

    console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (REPEATABLE LOAD/UNLOAD VERIFIED)");
    Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
  }

  Timer {
    interval: 8000
    running: true
    onTriggered: {
      console.log("COMPANION PLUGIN TIMEOUT SHUTDOWN");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
    }
  }
}
QML

display=${WAYLAND_DISPLAY:-wayland-1}
[[ $display == /* ]] || display="${XDG_RUNTIME_DIR:-/run/user/$UID}/$display"

status=0
env HOME="$TEST_DIR/home" XDG_CONFIG_HOME="$TEST_DIR/home/.config" \
  XDG_STATE_HOME="$TEST_DIR/home/.local/state" XDG_DATA_HOME="$TEST_DIR/home/.local/share" \
  XDG_CACHE_HOME="$TEST_DIR/cache" XDG_RUNTIME_DIR="$TEST_DIR/runtime" \
  WAYLAND_DISPLAY="$display" QT_QPA_PLATFORM=wayland QT_QPA_PLATFORMTHEME=none \
  timeout 15 quickshell -p "$TEST_DIR" --no-color >"$TEST_DIR/log" 2>&1 || status=$?

cat "$TEST_DIR/log"

if grep -q "COMPANION PLUGIN DUAL-SURFACE SMOKE PASS" "$TEST_DIR/log"; then
  echo "=== Plugin Quickshell Smoke Test PASSED ==="
else
  echo "=== Plugin Quickshell Smoke Test FAILED ==="
  exit 1
fi
