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

echo "=== 1b. Verifying zero hardcoded RGB literals in QML presentation files ==="
node - <<'RGB_CHECK'
const fs = require('node:fs');
const path = require('node:path');

const pluginDir = path.join(process.cwd(), 'plugin');
const qmlFiles = fs.readdirSync(pluginDir).filter((f) => f.endsWith('.qml'));
const violations = [];

for (const file of qmlFiles) {
  const fullPath = path.join(pluginDir, file);
  const raw = fs.readFileSync(fullPath, 'utf8');
  const lines = raw.split(/\r?\n/);
  lines.forEach((line, idx) => {
    const code = line.replace(/\/\/.*$/, '');
    if (
      /Qt\.rgba\s*\(\s*[0-9.]/.test(code) ||
      /Qt\.rgb\s*\(/.test(code) ||
      /['"]#[0-9a-fA-F]{3,8}['"]/.test(code) ||
      /['"]rgba?\s*\(/.test(code)
    ) {
      violations.push(`${file}:${idx + 1}: ${line.trim()}`);
    }
  });
}

if (violations.length > 0) {
  console.error("Hardcoded RGB color literals found in plugin QML files:\n" + violations.join("\n"));
  process.exit(1);
}
console.log(`Theme token compliance verified across ${qmlFiles.length} QML files (0 hardcoded RGB literals).`);
RGB_CHECK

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

cp "$REPO_DIR/tests/fixtures/dual_surface_smoke.qml" "$TEST_DIR/shell.qml"

display=${WAYLAND_DISPLAY:-wayland-1}
[[ $display == /* ]] || display="${XDG_RUNTIME_DIR:-/run/user/$UID}/$display"

status=0
env HOME="$TEST_DIR/home" XDG_CONFIG_HOME="$TEST_DIR/home/.config" \
  XDG_STATE_HOME="$TEST_DIR/home/.local/state" XDG_DATA_HOME="$TEST_DIR/home/.local/share" \
  XDG_CACHE_HOME="$TEST_DIR/cache" XDG_RUNTIME_DIR="$TEST_DIR/runtime" \
  WAYLAND_DISPLAY="$display" QT_QPA_PLATFORM=wayland QT_QPA_PLATFORMTHEME=none \
  TOMIGARCHY_DISABLE_AUDIO=1 \
  timeout 15 quickshell -p "$TEST_DIR" --no-color >"$TEST_DIR/log" 2>&1 || status=$?

cat "$TEST_DIR/log"

if grep -q "COMPANION PLUGIN DUAL-SURFACE SMOKE PASS" "$TEST_DIR/log"; then
  echo "=== Plugin Quickshell Smoke Test PASSED ==="
else
  echo "=== Plugin Quickshell Smoke Test FAILED ==="
  exit 1
fi

echo "=== 3. Verifying persisted user settings and 0600 permissions ==="
SETTINGS_FILE="$TEST_DIR/home/.config/tomigarchy/settings.json"
[[ -f "$SETTINGS_FILE" ]] || { echo "FAIL: settings.json not created"; exit 1; }
SETTINGS_PERM=$(stat -c "%a" "$SETTINGS_FILE" 2>/dev/null || stat -f "%Lp" "$SETTINGS_FILE" 2>/dev/null)
[[ "$SETTINGS_PERM" == "600" ]] || { echo "FAIL: expected settings.json permissions 600, got $SETTINGS_PERM"; exit 1; }
node - "$SETTINGS_FILE" <<'SETTINGS_CHECK'
const fs = require('node:fs');
const conf = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
if (conf.soundEnabled !== true) throw new Error('Expected soundEnabled=true, got ' + conf.soundEnabled);
if ('petLocked' in conf) throw new Error('Unexpected out-of-scope petLocked key in settings.json');
if (conf.terminalCommand !== 'ghostty') throw new Error('Expected terminalCommand=ghostty, got ' + conf.terminalCommand);
if (conf.diffCommand !== 'meld') throw new Error('Expected diffCommand=meld, got ' + conf.diffCommand);
if (conf.petX !== 220 || conf.petY !== 340) throw new Error('Expected petX=220, petY=340');
console.log('Settings persisted cleanly with 0600 permissions:', JSON.stringify(conf));
SETTINGS_CHECK
