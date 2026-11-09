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
TEST_DIR=$(mktemp -d -p /tmp tg-plugin-XXXXXX)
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

node -e "
const fs = require('fs');
const p = '$TEST_DIR/home/.local/state/tomigarchy/snapshot.json';
const data = JSON.parse(fs.readFileSync(p, 'utf8'));
data.generatedAt = new Date().toISOString();
data.subjects[0].title = '<img src=\"https://example.invalid/tracker\">';
data.subjects[0].workspaceLabel = data.subjects[0].title;
data.subjects[0].coverage = 'observed';
data.subjects[0].capabilities = ['focus'];
fs.writeFileSync(p, JSON.stringify(data, null, 2));
"

ln -s "$OMARCHY_PATH/shell/Commons" "$TEST_DIR/Commons"
ln -s "$OMARCHY_PATH/shell/Ui" "$TEST_DIR/Ui"
cp -r "${TOMIGARCHY_PLUGIN_DIR:-$REPO_DIR/plugin}"/* "$TEST_DIR/"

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

    // --- Cycle 1: First instantiation ---
    console.log("Cycle 1: Instantiating CompanionWidget...");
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

    if (instance1.activeFocus) {
      console.error("SMOKE FAIL: CompanionWidget stole active focus in cycle 1!");
      harness.passed = false;
    }

    console.log("Cycle 1: Destroying / unloading CompanionWidget...");
    instance1.destroy();

    // --- Cycle 2: Repeatable reload ---
    console.log("Cycle 2: Re-instantiating CompanionWidget...");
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

    if (instance2.activeFocus) {
      console.error("SMOKE FAIL: CompanionWidget stole active focus in cycle 2!");
      harness.passed = false;
    }

    // Build lazy tray content while keeping its window closed and focus untouched.
    var markup = '<img src="https://example.invalid/tracker">';
    instance2.snapshot = { engine: {}, subjects: [{
      id: "external", title: markup, workspaceLabel: markup,
      coverage: "observed", freshness: "current", execution: "running",
      attention: [], capabilities: ["focus"]
    }] };
    var tray = null;
    for (var i = 0; i < instance2.data.length; i++) {
      if (typeof instance2.data[i].ensureContent === "function") {
        tray = instance2.data[i];
        tray.ensureContent();
        break;
      }
    }
    Qt.callLater(function() {
      var matches = 0;
      function inspect(item) {
        if (item.text === markup) {
          matches++;
          if (item.textFormat !== Text.PlainText) harness.passed = false;
        }
        var children = item.children || [];
        for (var j = 0; j < children.length; j++) inspect(children[j]);
      }
      if (tray && tray.loadedContent) inspect(tray.loadedContent);
      else console.error("SMOKE FAIL: no loaded tray");
      if (matches !== 2) {
        console.error("SMOKE FAIL: expected two literal markup labels; found " + matches);
        harness.passed = false;
      }
      if (instance2.activeFocus) harness.passed = false;
      instance2.destroy();
      if (harness.passed)
        console.log("COMPANION PLUGIN SMOKE PASS (LOAD/UNLOAD AND LITERAL MARKUP VERIFIED)");
      else console.error("COMPANION PLUGIN SMOKE FAIL");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
    });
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
