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
mkdir -p "$TEST_DIR/bin"
mkdir -p "$TEST_DIR/home/.config/tomigarchy"
mkdir -p "$TEST_DIR/home/.local/state/tomigarchy"
mkdir -p "$TEST_DIR/home/.local/share/tomigarchy/avatars"
mkdir -p "$TEST_DIR/cache"

# Mock tomigarchy CLI so Quickshell Process history queries and actions run end-to-end
cat > "$TEST_DIR/bin/tomigarchy" <<MOCK_CLI
#!/bin/bash
set -euo pipefail
LOG_FILE="$TEST_DIR/cli_calls.log"
printf '%s\n' "\$*" >> "\$LOG_FILE"
if [[ "\${1:-}" == "companion" ]]; then
  shift
fi
SUBCMD="\${1:-}"
shift || true
if [[ "\$SUBCMD" == "history" ]]; then
  SUBJECT_ID="\${1:-}"
  shift || true
  CURSOR=""
  for arg in "\$@"; do
    case "\$arg" in
      --cursor=*) CURSOR="\${arg#--cursor=}" ;;
    esac
  done
  # Publish a completion revision while the first running-chat reply is in flight.
  if [[ "\$SUBJECT_ID" == *:thread-running ]]; then
    if [[ ! -f "$TEST_DIR/race-started" ]]; then
      touch "$TEST_DIR/race-started"
      node -e 'const fs = require("node:fs"); const p = process.argv[1]; const s = JSON.parse(fs.readFileSync(p)); s.revision += 1; fs.writeFileSync(p, JSON.stringify(s));' "$TEST_DIR/home/.local/state/tomigarchy/snapshot.json"
      sleep 0.4
      printf '{"ok":true,"history":{"entries":[{"id":"race-reply","kind":"assistant_message","markdown":"Reply before completion","summary":"Reply before completion"}],"nextCursor":null,"hasMore":false}}\n'
    else
      printf '{"ok":true,"history":{"entries":[{"id":"race-reply","kind":"assistant_message","markdown":"Final reply after completion","summary":"Final reply after completion"}],"nextCursor":null,"hasMore":false}}\n'
    fi
    exit 0
  fi
  if [[ "\$CURSOR" == "page-older-1" ]]; then
    cat <<JSON
{"ok":true,"history":{"subjectId":"\$SUBJECT_ID","entries":[{"id":"h-old-1","kind":"user_message","markdown":"Older prompt message","summary":"Older prompt message"},{"id":"h-old-2","kind":"tool_activity","toolType":"file_change","status":"completed","summary":"Updated src/helper.ts (+4/-1)","hasDetail":true,"artifacts":[{"path":"src/helper.ts","operation":"update"}]}],"nextCursor":null,"hasMore":false}}
JSON
  else
    cat <<JSON
{"ok":true,"history":{"subjectId":"\$SUBJECT_ID","entries":[{"id":"h-new-1","kind":"user_message","markdown":"Please check tests","summary":"Please check tests"},{"id":"h-new-2","kind":"tool_activity","toolType":"command","status":"completed","summary":"npm test passed in 1.2s","hasDetail":true},{"id":"h-new-3","kind":"attention_request","summary":"Run test suite?","hasDetail":true,"attention":{"kind":"approval","requestId":"req-1","turnId":"turn-1","operation":"execute_command","resource":"npm test","prompt":"Run test suite?","live":true,"choices":[{"id":"accept","label":"Accept","style":"accent"},{"id":"decline","label":"Decline","style":"urgent"}]}},{"id":"h-new-4","kind":"assistant_message","markdown":"**Ready!** Waiting on your approval.","summary":"Ready! Waiting on your approval."}],"nextCursor":"page-older-1","hasMore":true}}
JSON
  fi
  exit 0
fi
if [[ "\$SUBCMD" == "detail" ]]; then
  SUBJECT_ID="\${1:-}"
  shift || true
  ITEM_ID=""
  REQUEST_ID=""
  for arg in "\$@"; do
    case "\$arg" in
      --item-id=*) ITEM_ID="\${arg#--item-id=}" ;;
      --request-id=*) REQUEST_ID="\${arg#--request-id=}" ;;
    esac
  done
  if [[ "\$REQUEST_ID" == "req-1" ]]; then
    cat <<JSON
{"ok":true,"detail":{"subjectId":"\$SUBJECT_ID","kind":"attention_request","itemId":"h-new-3","requestId":"req-1","turnId":"turn-1","summary":"Run test suite?","command":"set -e\nnpm test -- --reporter=verbose\necho '[REDACTED]'","diff":"--- a/src/helper.ts\n+++ b/src/helper.ts\n@@ -1 +1,2 @@\n+export const ok = true;","artifacts":[{"path":"src/helper.ts","operation":"update"}]}}
JSON
  elif [[ "\$ITEM_ID" == "h-old-2" ]]; then
    cat <<JSON
{"ok":true,"detail":{"subjectId":"\$SUBJECT_ID","kind":"file_change","itemId":"h-old-2","summary":"Updated src/helper.ts","diff":"--- a/src/helper.ts\n+++ b/src/helper.ts\n@@ -1 +1,2 @@\n+export const helperV2 = true;","artifacts":[{"path":"src/helper.ts","operation":"update"}]}}
JSON
  else
    printf '{"ok":false,"error":"not_found"}\n'
  fi
  exit 0
fi
if [[ "\$SUBCMD" == "open-artifact" || "\$SUBCMD" == "open-diff" ]]; then
  printf '{"ok":true}\n'
  exit 0
fi
printf '{"ok":true}\n'
MOCK_CLI
chmod +x "$TEST_DIR/bin/tomigarchy"

# Create mock snapshot file covering active priorities + hidden idle/historical chats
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
      "total": 6,
      "attention": 1,
      "failed": 1,
      "unreadOutcome": 2,
      "running": 2,
      "idle": 4,
      "stale": 0,
      "unknown": 0
    }
  },
  "subjects": [
    {
      "schemaVersion": 1,
      "id": "env:agent-thread:codex:main:thread-idle-ack",
      "key": {
        "environmentId": "env",
        "kind": "agent-thread",
        "providerId": "codex",
        "providerInstanceId": "main",
        "nativeId": "thread-idle-ack"
      },
      "kind": "agent-thread",
      "coverage": "managed",
      "freshness": "current",
      "execution": "idle",
      "attention": [],
      "unreadOutcome": { "unread": false, "result": "completed" },
      "capabilities": ["prompt"],
      "title": "Idle Acknowledged Chat",
      "workspaceLabel": "tomigarchy"
    },
    {
      "schemaVersion": 1,
      "id": "env:agent-thread:codex:main:thread-historical",
      "key": {
        "environmentId": "env",
        "kind": "agent-thread",
        "providerId": "codex",
        "providerInstanceId": "main",
        "nativeId": "thread-historical"
      },
      "kind": "agent-thread",
      "coverage": "historical",
      "freshness": "current",
      "execution": "idle",
      "attention": [],
      "capabilities": ["resume"],
      "title": "Historical Archived Chat",
      "workspaceLabel": "tomigarchy"
    },
    {
      "schemaVersion": 1,
      "id": "env:agent-thread:codex:main:thread-running",
      "key": {
        "environmentId": "env",
        "kind": "agent-thread",
        "providerId": "codex",
        "providerInstanceId": "main",
        "nativeId": "thread-running"
      },
      "kind": "agent-thread",
      "coverage": "managed",
      "freshness": "current",
      "execution": "running",
      "currentTurnId": "turn-run-1",
      "attention": [],
      "capabilities": ["prompt", "stop"],
      "title": "Running Background Chat",
      "workspaceLabel": "tomigarchy"
    },
    {
      "schemaVersion": 1,
      "id": "env:agent-thread:codex:main:thread-unread",
      "key": {
        "environmentId": "env",
        "kind": "agent-thread",
        "providerId": "codex",
        "providerInstanceId": "main",
        "nativeId": "thread-unread"
      },
      "kind": "agent-thread",
      "coverage": "managed",
      "freshness": "current",
      "execution": "idle",
      "attention": [],
      "unreadOutcome": { "unread": true, "result": "completed", "turnId": "turn-done-1" },
      "capabilities": ["prompt", "acknowledge"],
      "title": "Unread Completed Chat",
      "workspaceLabel": "tomigarchy"
    },
    {
      "schemaVersion": 1,
      "id": "env:agent-thread:codex:main:thread-failed",
      "key": {
        "environmentId": "env",
        "kind": "agent-thread",
        "providerId": "codex",
        "providerInstanceId": "main",
        "nativeId": "thread-failed"
      },
      "kind": "agent-thread",
      "coverage": "managed",
      "freshness": "current",
      "execution": "idle",
      "attention": [],
      "unreadOutcome": { "unread": true, "result": "failed", "turnId": "turn-fail-1", "diagnostic": "Tests failed" },
      "capabilities": ["prompt", "acknowledge"],
      "title": "Failed Unread Chat",
      "workspaceLabel": "tomigarchy"
    },
    {
      "schemaVersion": 1,
      "id": "env:agent-thread:codex:main:thread-attention",
      "key": {
        "environmentId": "env",
        "kind": "agent-thread",
        "providerId": "codex",
        "providerInstanceId": "main",
        "nativeId": "thread-attention"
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
      "capabilities": ["prompt", "approve", "stop"],
      "title": "Implementing active chat history UX",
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
  PATH="$TEST_DIR/bin:$PATH" \
  TOMIGARCHY_PLUGIN_SMOKE_FIXTURE=1 \
  WAYLAND_DISPLAY="$display" QT_QPA_PLATFORM=wayland QT_QPA_PLATFORMTHEME=none \
  timeout 18 quickshell -p "$TEST_DIR" --no-color >"$TEST_DIR/log" 2>&1 || status=$?

cat "$TEST_DIR/log"

if grep -q "COMPANION PLUGIN DUAL-SURFACE SMOKE PASS" "$TEST_DIR/log"; then
  if [[ ! -f "$TEST_DIR/cli_calls.log" ]] || ! grep -q "companion history env:agent-thread:codex:main:thread-attention" "$TEST_DIR/cli_calls.log"; then
    echo "=== Missing expected history CLI invocation ==="
    cat "$TEST_DIR/cli_calls.log" 2>/dev/null || true
    exit 1
  fi
  if ! grep -q -- "--cursor=page-older-1" "$TEST_DIR/cli_calls.log"; then
    echo "=== Missing expected older-turns cursor CLI invocation ==="
    cat "$TEST_DIR/cli_calls.log"
    exit 1
  fi
  if ! grep -q "companion detail env:agent-thread:codex:main:thread-attention --item-id=h-new-3 --request-id=req-1" "$TEST_DIR/cli_calls.log"; then
    echo "=== Missing expected attention detail CLI invocation ==="
    cat "$TEST_DIR/cli_calls.log"
    exit 1
  fi
  if ! grep -q "companion detail env:agent-thread:codex:main:thread-attention --item-id=h-old-2" "$TEST_DIR/cli_calls.log"; then
    echo "=== Missing expected file-change detail CLI invocation ==="
    cat "$TEST_DIR/cli_calls.log"
    exit 1
  fi
  if ! grep -q "companion open-artifact env:agent-thread:codex:main:thread-attention src/helper.ts" "$TEST_DIR/cli_calls.log"; then
    echo "=== Missing expected open-artifact CLI invocation ==="
    cat "$TEST_DIR/cli_calls.log"
    exit 1
  fi
  if ! grep -q "companion open-diff env:agent-thread:codex:main:thread-attention" "$TEST_DIR/cli_calls.log"; then
    echo "=== Missing expected open-diff CLI invocation ==="
    cat "$TEST_DIR/cli_calls.log"
    exit 1
  fi
  if grep -qiE "Older prompt message|Unsent draft for failed chat|reporter=verbose|helperV2|export const ok" "$TEST_DIR/home/.local/state/tomigarchy/snapshot.json" || \
     ( [[ -f "$TEST_DIR/home/.config/tomigarchy/settings.json" ]] && grep -qiE "Older prompt message|Unsent draft for failed chat|Draft A keep me|reporter=verbose|helperV2|export const ok" "$TEST_DIR/home/.config/tomigarchy/settings.json" ); then
    echo "=== Privacy failure: history, drafts, or raw diffs/commands leaked to disk ==="
    exit 1
  fi
  if [[ -f "$TEST_DIR/home/.config/tomigarchy/settings.json" ]] && ! grep -q '"diffCommand"' "$TEST_DIR/home/.config/tomigarchy/settings.json"; then
    echo "=== Settings regression: diffCommand was not preserved in settings.json ==="
    cat "$TEST_DIR/home/.config/tomigarchy/settings.json"
    exit 1
  fi
  if grep -rniE "t3 code|t3code|t3\.code" "$REPO_DIR/plugin/"; then
    echo "=== Policy failure: UI plugin must contain zero links or references to T3 Code App ==="
    exit 1
  fi
  echo "=== Plugin Quickshell Smoke Test PASSED ==="
else
  echo "=== Plugin Quickshell Smoke Test FAILED ==="
  exit 1
fi
