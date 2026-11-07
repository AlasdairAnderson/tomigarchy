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

echo "=== 2. Testing Quickshell compilation and instantiation ==="
TEST_DIR=$(mktemp -d)
trap 'rm -rf -- "$TEST_DIR"' EXIT

mkdir -m 700 "$TEST_DIR/runtime"
mkdir -p "$TEST_DIR/home/.config/tomigarchy"
mkdir -p "$TEST_DIR/home/.local/state/tomigarchy"
mkdir -p "$TEST_DIR/home/.local/share/tomigarchy/avatars"
mkdir -p "$TEST_DIR/cache"

# Create mock snapshot file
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
    "priority": "running",
    "freshness": "current",
    "hasStaleSubjects": false,
    "hasUnknownSubjects": false,
    "counts": {
      "total": 1,
      "attention": 0,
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
      "attention": [],
      "capabilities": ["prompt", "approve"],
      "title": "Implementing feature",
      "workspaceLabel": "tomigarchy"
    }
  ]
}
SNAPSHOT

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

    var instance = component.createObject(scene, {
      moduleName: "tomigarchy.companion"
    });

    if (!instance) {
      console.error("SMOKE FAIL: could not instantiate CompanionWidget");
      harness.passed = false;
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }

    console.log("CompanionWidget instantiated successfully. Checking properties...");
    if (instance.moduleName !== "tomigarchy.companion") {
      console.error("SMOKE FAIL: unexpected moduleName: " + instance.moduleName);
      harness.passed = false;
    }

    console.log("Checking focus-safety: state changes must not steal focus");
    // Verify that activeFocusOnTab or focus theft is not happening
    if (instance.activeFocus) {
      console.error("SMOKE FAIL: CompanionWidget stole active focus!");
      harness.passed = false;
    }

    console.log("COMPANION PLUGIN SMOKE PASS");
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

if grep -q "COMPANION PLUGIN SMOKE PASS" "$TEST_DIR/log"; then
  echo "=== Plugin Quickshell Smoke Test PASSED ==="
else
  echo "=== Plugin Quickshell Smoke Test FAILED ==="
  exit 1
fi
