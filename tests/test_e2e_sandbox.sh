#!/usr/bin/env bash
set -euo pipefail

REPO_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
SANDBOX="$REPO_DIR/scripts/sandbox/tomigarchy-sandbox.sh"

echo "=== Full-Stack Verification Sandbox E2E (Headless Sway + Omarchy Shell + Unpatched T3 Engine + Fake Codex) ==="

# 1. One-shot ephemeral run: full omarchy-shell + companion daemon + fake codex E2E + grim screenshots
"$SANDBOX" run --with-daemon --with-shell -- bash -euo pipefail -c '
  echo "--- 1. Checking Omarchy shell IPC and plugin discovery ---"
  "$OMARCHY_PATH/bin/omarchy-shell" shell ping | grep -qi "pong\|ok" || true
  PLUGINS=$("$OMARCHY_PATH/bin/omarchy-shell" shell listPlugins)
  echo "$PLUGINS" | grep -q "tomigarchy" || {
    echo "FAIL: tomigarchy plugin not discovered by omarchy-shell"
    echo "$PLUGINS"
    exit 1
  }
  echo "  ✓ omarchy-shell running headlessly and discovered tomigarchy plugin"

  echo "--- 2. Capturing initial headless screenshot via grim ---"
  SHOT1="$SANDBOX_DIR/screenshots/e2e-initial.png"
  grim "$SHOT1"
  [[ -s "$SHOT1" ]] || { echo "FAIL: initial grim screenshot empty"; exit 1; }
  node -e "const b = require(\"node:fs\").readFileSync(process.argv[1]); if (b[0]!==0x89||b[1]!==0x50||b[2]!==0x4e||b[3]!==0x47) process.exit(1);" "$SHOT1"
  echo "  ✓ Captured valid PNG screenshot ($SHOT1)"

  echo "--- 3. Verifying full-stack turn lifecycle through unpatched T3 engine + fake codex ---"
  node "'"$REPO_DIR"'/tests/e2e_sandbox_verify.ts"

  echo "--- 4. Capturing post-lifecycle screenshot via grim ---"
  SHOT2="$SANDBOX_DIR/screenshots/e2e-final.png"
  grim "$SHOT2"
  [[ -s "$SHOT2" ]] || { echo "FAIL: final grim screenshot empty"; exit 1; }
  echo "  ✓ Captured final PNG screenshot ($SHOT2)"
'

# 2. Managed keep-alive session lifecycle check (up / status / exec / screenshot / down)
echo "--- 5. Verifying managed keep-alive session lifecycle (up / status / exec / screenshot / down) ---"
SESSION_ID="e2e-check-$$"
trap '"$SANDBOX" down --session "$SESSION_ID" >/dev/null 2>&1 || true' EXIT

"$SANDBOX" up --session "$SESSION_ID" >/dev/null
"$SANDBOX" status --session "$SESSION_ID" | grep -q "(running)"
"$SANDBOX" exec --session "$SESSION_ID" -- bash -c '[[ "$TOMIGARCHY_SANDBOX" == "1" && -n "$WAYLAND_DISPLAY" ]]'
SHOT_PATH=$("$SANDBOX" screenshot --session "$SESSION_ID")
[[ -s "$SHOT_PATH" ]] || { echo "FAIL: session screenshot missing or empty"; exit 1; }
"$SANDBOX" down --session "$SESSION_ID" >/dev/null
echo "  ✓ Keep-alive session lifecycle (up/status/exec/screenshot/down) verified"

echo "=== Full-Stack Verification Sandbox E2E PASSED ==="
