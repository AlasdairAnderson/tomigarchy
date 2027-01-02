#!/bin/bash
set -euo pipefail

REPO_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
if [[ "${TOMIGARCHY_SANDBOX:-0}" != "1" ]]; then
  exec "$REPO_DIR/scripts/sandbox/tomigarchy-sandbox.sh" run -- "$0" "$@"
fi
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

echo "=== 1c. Verifying QML direct store/notifications/avatars/shell contracts ==="
node - <<'CONTRACT_CHECK'
const fs = require('node:fs');
const path = require('node:path');

const pluginDir = path.join(process.cwd(), 'plugin');
const storeSrc = fs.readFileSync(path.join(pluginDir, 'CompanionClientStore.qml'), 'utf8');
const notifSrc = fs.readFileSync(path.join(pluginDir, 'CompanionNotificationRouter.qml'), 'utf8');
const avatarSrc = fs.readFileSync(path.join(pluginDir, 'CompanionAvatarRegistry.qml'), 'utf8');
const widgetSrc = fs.readFileSync(path.join(pluginDir, 'CompanionWidget.qml'), 'utf8');

const collectMembers = (src, topLevelOnly = false) => {
  const indent = topLevelOnly ? '  ' : '\\s*';
  const names = new Set();
  for (const m of src.matchAll(new RegExp(`^${indent}(?:function|signal)\\s+([A-Za-z_][A-Za-z0-9_]*)\\s*\\(`, 'gm'))) {
    names.add(m[1]);
  }
  for (const m of src.matchAll(new RegExp(`^${indent}(?:readonly\\s+)?property\\s+var\\s+([A-Za-z_][A-Za-z0-9_]*)\\b`, 'gm'))) {
    names.add(m[1]);
  }
  return names;
};

const storeMembers = collectMembers(storeSrc);
const notifMembers = collectMembers(notifSrc);
const avatarMembers = collectMembers(avatarSrc);
const shellMembers = collectMembers(widgetSrc, true);
// Panel base methods exposed by Quickshell Panel (inherited by CompanionWidget)
for (const inherited of ['open', 'close', 'toggle']) shellMembers.add(inherited);

const errors = [];

// 1. Every store.<method>() call in CompanionClientStore.qml must resolve to a declared function or signal.
for (const m of storeSrc.matchAll(/\bstore\.([A-Za-z_][A-Za-z0-9_]*)\s*\(/g)) {
  const name = m[1];
  if (!storeMembers.has(name)) {
    errors.push(`CompanionClientStore.qml calls undeclared store.${name}()`);
  }
}

// 2. Every store.dispatchAction({ ... }) call must only pass known option keys.
const allowedDispatchKeys = new Set([
  'subjectId', 'actionKey', 'tag', 'args', 'label', 'confirmedLabel', 'meta',
  'timeoutMs', 'timeoutError', 'fallbackError', 'inlineErrorScope',
  'holdUntilSnapshot', 'reloadSnapshot', 'successToast', 'suppressSuccessToast',
  'suppressErrorToast', 'toastSurface', 'onDone'
]);
const dispatchRe = /store\.dispatchAction\s*\(\s*\{/g;
let match;
while ((match = dispatchRe.exec(storeSrc)) !== null) {
  let i = match.index + match[0].length;
  let depth = 1;
  let block = '';
  while (i < storeSrc.length && depth > 0) {
    const ch = storeSrc[i];
    if (ch === '{') depth += 1;
    else if (ch === '}') depth -= 1;
    if (depth > 0) block += ch;
    i += 1;
  }
  // Check top-level keys (depth === 0 inside the object literal)
  let innerDepth = 0;
  for (const line of block.split(/\r?\n/)) {
    const trimmed = line.replace(/\/\/.*$/, '').trim();
    if (innerDepth === 0) {
      const keyMatch = trimmed.match(/^([A-Za-z_][A-Za-z0-9_]*)\s*:/);
      if (keyMatch && !allowedDispatchKeys.has(keyMatch[1])) {
        errors.push(`CompanionClientStore.qml passes unknown dispatchAction option "${keyMatch[1]}"`);
      }
    }
    for (const ch of trimmed) {
      if (ch === '{' || ch === '[' || ch === '(') innerDepth += 1;
      else if (ch === '}' || ch === ']' || ch === ')') innerDepth = Math.max(0, innerDepth - 1);
    }
  }
}

// 3. Every direct store/notifications/avatars/shell method call in plugin/*.qml must resolve on its owning module.
const ownerChecks = [
  { prop: 'store', members: storeMembers, ownerFile: 'CompanionClientStore.qml' },
  { prop: 'effectiveStore', members: storeMembers, ownerFile: 'CompanionClientStore.qml' },
  { prop: 'notifications', members: notifMembers, ownerFile: 'CompanionNotificationRouter.qml' },
  { prop: 'avatars', members: avatarMembers, ownerFile: 'CompanionAvatarRegistry.qml' },
  { prop: 'shell', members: shellMembers, ownerFile: 'CompanionWidget.qml' },
];
const qmlFiles = fs.readdirSync(pluginDir).filter((f) => f.endsWith('.qml') && f !== 'CompanionWidget.qml' && f !== 'CompanionClientStore.qml');
for (const file of qmlFiles) {
  const src = fs.readFileSync(path.join(pluginDir, file), 'utf8');
  for (const { prop, members, ownerFile } of ownerChecks) {
    const re = new RegExp(`\\b${prop}\\.([A-Za-z_][A-Za-z0-9_]*)\\s*\\(`, 'g');
    for (const m of src.matchAll(re)) {
      const name = m[1];
      if (!members.has(name)) {
        errors.push(`${file} calls ${prop}.${name}(), which is not declared on ${ownerFile}`);
      }
    }
  }
}

// 4. Reject stray controller. references in non-comment code across plugin/*.qml.
const allPluginQmlFiles = fs.readdirSync(pluginDir).filter((f) => f.endsWith('.qml'));
for (const file of allPluginQmlFiles) {
  const lines = fs.readFileSync(path.join(pluginDir, file), 'utf8').split(/\r?\n/);
  lines.forEach((line, idx) => {
    const code = line.replace(/\/\/.*$/, '');
    if (/\bcontroller\./.test(code)) {
      errors.push(`${file}:${idx + 1} contains stray controller. reference: ${line.trim()}`);
    }
  });
}

if (errors.length > 0) {
  console.error("QML contract check failed:\n- " + [...new Set(errors)].join("\n- "));
  process.exit(1);
}
console.log(`QML direct store/notifications/avatars/shell contracts verified (${storeMembers.size} store, ${notifMembers.size} notif, ${avatarMembers.size} avatar, ${shellMembers.size} shell members).`);
CONTRACT_CHECK

echo "=== 1d. Verifying QVariantList-safe list handling (no raw Array.isArray outside ListHelpers.js) ==="
node - <<'QVARIANTLIST_CHECK'
const fs = require('node:fs');
const path = require('node:path');

const pluginDir = path.join(process.cwd(), 'plugin');
const allowedFile = 'ListHelpers.js';

function collectPluginSourceFiles(dir, relPrefix = '') {
  const results = [];
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const rel = relPrefix ? path.posix.join(relPrefix, entry.name) : entry.name;
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      results.push(...collectPluginSourceFiles(full, rel));
    } else if (entry.isFile() && (entry.name.endsWith('.qml') || entry.name.endsWith('.js'))) {
      results.push({ rel, full });
    }
  }
  return results;
}

function stripCommentsPreservingLines(src) {
  let out = '';
  let i = 0;
  let inSingle = false;
  let inDouble = false;
  let inTemplate = false;
  while (i < src.length) {
    const ch = src[i];
    const next = src[i + 1];
    if (inSingle) {
      out += ch;
      if (ch === '\\' && i + 1 < src.length) { out += next; i += 2; continue; }
      if (ch === "'") inSingle = false;
      i += 1;
      continue;
    }
    if (inDouble) {
      out += ch;
      if (ch === '\\' && i + 1 < src.length) { out += next; i += 2; continue; }
      if (ch === '"') inDouble = false;
      i += 1;
      continue;
    }
    if (inTemplate) {
      out += ch;
      if (ch === '\\' && i + 1 < src.length) { out += next; i += 2; continue; }
      if (ch === '`') inTemplate = false;
      i += 1;
      continue;
    }
    if (ch === '/' && next === '/') {
      while (i < src.length && src[i] !== '\n') i += 1;
      continue;
    }
    if (ch === '/' && next === '*') {
      i += 2;
      while (i < src.length && !(src[i] === '*' && src[i + 1] === '/')) {
        if (src[i] === '\n') out += '\n';
        i += 1;
      }
      i += 2;
      continue;
    }
    if (ch === "'") inSingle = true;
    else if (ch === '"') inDouble = true;
    else if (ch === '`') inTemplate = true;
    out += ch;
    i += 1;
  }
  return out;
}

const files = collectPluginSourceFiles(pluginDir);
const violations = [];
for (const { rel, full } of files) {
  if (rel === allowedFile) continue;
  const raw = fs.readFileSync(full, 'utf8');
  const rawLines = raw.split(/\r?\n/);
  const strippedLines = stripCommentsPreservingLines(raw).split(/\r?\n/);
  strippedLines.forEach((line, idx) => {
    if (/\bArray\.isArray\s*\(/.test(line)) {
      violations.push(`plugin/${rel}:${idx + 1}: ${rawLines[idx].trim()}`);
    }
  });
}

if (violations.length > 0) {
  console.error(
    `Raw Array.isArray() calls found outside plugin/${allowedFile} (use ListHelpers.isList / ListHelpers.toList instead):\n` +
    violations.join('\n')
  );
  process.exit(1);
}
console.log(`QVariantList-safe list handling verified across ${files.length} plugin QML/JS files (0 raw Array.isArray calls outside plugin/${allowedFile}).`);
QVARIANTLIST_CHECK

echo "=== 2. Testing Quickshell dual-surface compilation, instantiation, and transitions ==="
TEST_DIR=$(mktemp -d)
trap 'rm -rf -- "$TEST_DIR"' EXIT
mkdir "$TEST_DIR/launcher"
node "$REPO_DIR/tests/developer_tool_launchers.mjs" "$TEST_DIR/launcher"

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
if [[ "\$SUBCMD" == "start" ]]; then
  for arg in "\$@"; do
    if [[ "\$arg" == "--workspace=/nonexistent/bad-ws" || "\$arg" == "--prompt=Preserve prompt on error" ]]; then
      printf '{"ok":false,"error":"Workspace directory does not exist for thread launch"}\n'
      exit 0
    fi
  done
  printf '{"ok":true,"result":{"type":"started"}}\n'
  exit 0
fi
if [[ "\$SUBCMD" == "resume" ]]; then
  RESUME_TARGET="\${1:-}"
  if [[ "\$RESUME_TARGET" == *:hist-fail ]]; then
    printf '{"ok":false,"error":"Engine unavailable for resume"}\n'
    exit 0
  fi
  printf '{"ok":true,"result":{"type":"resumed","subjectId":"%s"}}\n' "\$RESUME_TARGET"
  exit 0
fi
if [[ "\$SUBCMD" == "new-thread-context" || "\$SUBCMD" == "historical" ]]; then
  QUERY=""
  for arg in "\$@"; do
    case "\$arg" in
      --query=*) QUERY="\${arg#--query=}" ;;
    esac
  done
  node - "\$SUBCMD" "\$QUERY" <<'HIST_JSON'
const subcmd = process.argv[2];
const query = (process.argv[3] || "").trim().toLowerCase();
const allHistorical = [
  {
    id: "env:agent-thread:claudeAgent:claude:work:hist-billing",
    key: { environmentId: "env", kind: "agent-thread", providerId: "claudeAgent", providerInstanceId: "claude:work", nativeId: "hist-billing" },
    title: "Stripe billing webhook fix",
    workspaceLabel: "payments-api",
    providerId: "claudeAgent",
    providerInstanceId: "claude:work",
    observedAt: "2026-11-21T08:00:00.000Z",
    canResume: true
  },
  {
    id: "env:agent-thread:codex:main:hist-fail",
    key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "main", nativeId: "hist-fail" },
    title: "Broken resume target",
    workspaceLabel: "payments-api",
    providerId: "codex",
    providerInstanceId: "main",
    observedAt: "2026-11-21T07:00:00.000Z",
    canResume: true
  },
  {
    id: "env:agent-thread:codex:main:hist-offline",
    key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "main", nativeId: "hist-offline" },
    title: "Offline billing archive",
    workspaceLabel: "payments-api",
    providerId: "codex",
    providerInstanceId: "main",
    observedAt: "2026-11-21T06:00:00.000Z",
    canResume: false
  },
  {
    id: "env:agent-thread:codex:main:thread-historical",
    key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "main", nativeId: "thread-historical" },
    title: "Historical Archived Chat",
    workspaceLabel: "tomigarchy",
    providerId: "codex",
    providerInstanceId: "main",
    observedAt: "2026-11-20T12:00:00.000Z",
    canResume: true
  }
];
const filtered = query
  ? allHistorical.filter((t) => t.title.toLowerCase().includes(query) || (t.workspaceLabel || "").toLowerCase().includes(query))
  : allHistorical;
if (subcmd === "new-thread-context") {
  console.log(JSON.stringify({
    ok: true,
    context: {
      lastLaunch: {
        cwd: process.env.TEST_WORKSPACE_DIR || "/tmp/projects/tomigarchy",
        projectTitle: "tomigarchy",
        providerId: "claudeAgent",
        providerInstanceId: "claude:work",
        model: "claude-opus-5-5",
        updatedAt: "2026-11-21T09:00:00.000Z"
      },
      defaultProviderInstanceId: "codex:main",
      scratchWorkspaceDir: "/tmp/tomigarchy-scratch",
      historicalThreads: filtered
    }
  }));
} else {
  console.log(JSON.stringify({
    ok: true,
    historical: {
      threads: filtered,
      total: filtered.length,
      query
    }
  }));
}
HIST_JSON
  exit 0
fi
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
if [[ "\$SUBCMD" == "workspace" ]]; then
  printf '{"ok":true,"subjectId":"%s","workspaceDir":"/tmp/mock-workspace"}\n' "\${1:-}"
  exit 0
fi
if [[ "\$SUBCMD" == "fork" ]]; then
  printf '{"ok":true,"result":{"type":"forked","subjectId":"env:agent-thread:claudeAgent:claude:work:forked-1"}}\n'
  exit 0
fi
if [[ "\$SUBCMD" == "avatars" && ( "\${1:-}" == "" || "\${1:-}" == "delete" ) ]]; then
  exec node "$REPO_DIR/bin/tomigarchy" companion avatars "\$@"
fi
if [[ "\$SUBCMD" == "avatars" && "\${1:-}" == "generate" ]]; then
  printf '{"ok":true,"result":{"type":"started","subjectId":"env:agent-thread:codex:main:avatar-builder-1","packId":"cyber-fox","preset":"custom"}}\n'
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
    "connected": true,
    "providers": [
      {
        "instanceId": "codex:main",
        "providerId": "codex",
        "label": "Codex",
        "setupMode": "existing",
        "enabled": true,
        "status": "ready",
        "installed": true,
        "defaultModel": "gpt-5.4",
        "models": [
          {
            "slug": "gpt-5.4",
            "name": "GPT-5.4",
            "shortName": "GPT-5.4",
            "isDefault": true,
            "defaultThinking": "medium",
            "thinkingLevels": [
              { "id": "low", "label": "Low" },
              { "id": "medium", "label": "Medium", "isDefault": true },
              { "id": "high", "label": "High" }
            ]
          }
        ]
      },
      {
        "instanceId": "claude:work",
        "providerId": "claudeAgent",
        "label": "Claude (Work)",
        "setupMode": "existing",
        "enabled": true,
        "status": "ready",
        "installed": true,
        "defaultModel": "claude-opus-5-5",
        "models": [
          {
            "slug": "claude-opus-5-5",
            "name": "Claude Opus 5.5",
            "shortName": "Opus 5.5",
            "isDefault": true,
            "defaultThinking": "medium",
            "thinkingLevels": [
              { "id": "low", "label": "Low" },
              { "id": "medium", "label": "Medium", "isDefault": true },
              { "id": "high", "label": "High" }
            ]
          }
        ]
      }
    ]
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

ALL_FIXTURES=(dual_surface_smoke.qml dual_surface_65_smoke.qml issue_66_smoke.qml chat_urgency_shortcuts_67_smoke.qml pet_physics_73_smoke.qml speech_bubbles_62_smoke.qml choreographer_72_smoke.qml global_hotkey_63_smoke.qml avatars_gallery_68_smoke.qml avatar_builder_69_smoke.qml starter_fallback_74_smoke.qml multi_account_59_smoke.qml docked_bar_sizing_101_smoke.qml ui_interaction_feedback_104_smoke.qml settings_ux_130_smoke.qml workspace_launch_smoke.qml new_session_128_smoke.qml new_session_pickers_127_smoke.qml workspace_model_overrides_159_smoke.qml developer_tools_132_smoke.qml session_status_hover_157_smoke.qml session_filter_sort_158_smoke.qml promote_scratch_160_smoke.qml scratch_cleanup_161_smoke.qml handoff_149_smoke.qml handoff_150_smoke.qml snooze_151_smoke.qml snooze_152_smoke.qml qvariantlist_221_smoke.qml)
if [[ $# -gt 0 ]]; then
  FIXTURES=("$@")
else
  FIXTURES=("${ALL_FIXTURES[@]}")
fi

for fixture in "${FIXTURES[@]}"; do
if [[ ! -f "$REPO_DIR/tests/fixtures/$fixture" ]]; then
  echo "FAIL: Unknown smoke fixture: $fixture"
  exit 1
fi
cp "$REPO_DIR/tests/fixtures/$fixture" "$TEST_DIR/shell.qml"
rm -f "$TEST_DIR/home/.config/tomigarchy/settings.json" "$TEST_DIR/home/.config/tomigarchy/companion-settings.json" "$TEST_DIR/home/.config/tomigarchy/workspaces.json"
rm -f "$TEST_DIR/cli_calls.log" "$TEST_DIR/pw_play_calls.log"
rm -rf "$TEST_DIR/home/.local/share/tomigarchy/avatars/custom-highres-pack" "$TEST_DIR/home/.local/share/tomigarchy/avatars/cyber-fox" "$TEST_DIR/home/.local/share/tomigarchy/avatars/neon-owl"

DISABLE_AUDIO_VAL="1"
if [[ "$fixture" == avatars_gallery_68_smoke.qml ]]; then
  # Mirror install-omarchy-plugin.sh copying bundled starter into XDG_DATA_HOME/tomigarchy/avatars/starter (VF-1 regression)
  rm -rf "$TEST_DIR/home/.local/share/tomigarchy/avatars/starter"
  cp -r "$REPO_DIR/plugin/avatars/starter" "$TEST_DIR/home/.local/share/tomigarchy/avatars/starter"
  CUSTOM_PACK_DIR="$TEST_DIR/home/.local/share/tomigarchy/avatars/custom-highres-pack"
  mkdir -p "$CUSTOM_PACK_DIR"
  cp "$REPO_DIR/plugin/avatars/starter/sprites.png" "$CUSTOM_PACK_DIR/sprites.png"
  cat > "$CUSTOM_PACK_DIR/avatar.json" <<'CUSTOM_MANIFEST'
{
  "schemaVersion": 1,
  "id": "custom-highres-pack",
  "name": "High-Res Multi-Row Mascot",
  "version": "1.2.0",
  "author": "Community Artist",
  "license": "MIT",
  "description": "High-resolution illustrated mascot with extended behavioral rows",
  "spriteSheet": "sprites.png",
  "frameWidth": 32,
  "frameHeight": 32,
  "fps": 8,
  "smooth": true,
  "animations": {
    "idle": { "row": 0, "frameCount": 4, "fps": 4, "loop": true },
    "running": { "row": 1, "frameCount": 4, "fps": 8, "loop": true },
    "attention": { "row": 2, "frameCount": 4, "fps": 6, "loop": true },
    "unread_outcome": { "row": 3, "frameCount": 4, "fps": 6, "loop": true },
    "failed": { "row": 4, "frameCount": 4, "fps": 4, "loop": true },
    "completed": { "row": 5, "frameCount": 8, "rowSpan": 2, "columnsPerRow": 4, "fps": 10 },
    "dragging": { "row": 7, "frameCount": 4, "fps": 8, "loop": true },
    "dragging-left": { "row": 8, "frameCount": 4, "fps": 8, "loop": true },
    "dragging-right": { "row": 9, "frameCount": 4, "fps": 8, "loop": true },
    "waving": { "row": 10, "frameCount": 4, "fps": 8, "loop": true },
    "jumping": { "row": 11, "frameCount": 4, "fps": 12, "loop": true },
    "sleeping": { "row": 12, "frameCount": 4, "fps": 2, "loop": true }
  }
}
CUSTOM_MANIFEST
fi
if [[ "$fixture" == pet_physics_73_smoke.qml ]]; then
  # Pre-seed legacy companion-settings.json with retired keys to verify they are ignored on load and pruned on save
  mkdir -p "$TEST_DIR/home/.config/tomigarchy"
  chmod 700 "$TEST_DIR/home/.config/tomigarchy"
  cat > "$TEST_DIR/home/.config/tomigarchy/companion-settings.json" <<'LEGACY_SETTINGS'
{"petLocked":true,"petPhysicsMode":"perch","petPerchedEdge":"bottom","petStrollEnabled":true,"customUserKey":"keep-me"}
LEGACY_SETTINGS
  chmod 600 "$TEST_DIR/home/.config/tomigarchy/companion-settings.json"
fi
if [[ "$fixture" == choreographer_72_smoke.qml ]]; then
  DISABLE_AUDIO_VAL="0"
  # Create tiny valid dummy wav files and mock pw-play to verify non-blocking audio subprocess invocation
  printf 'RIFF\x24\x00\x00\x00WAVEfmt ' > "$TEST_DIR/test-cue.wav"
  printf 'RIFF\x24\x00\x00\x00WAVEfmt ' > "$TEST_DIR/test-celebrate.wav"
  cat > "$TEST_DIR/bin/pw-play" <<MOCK_PW
#!/bin/bash
printf '%s\n' "\$*" >> "$TEST_DIR/pw_play_calls.log"
exit 0
MOCK_PW
  chmod +x "$TEST_DIR/bin/pw-play"
fi

display=${WAYLAND_DISPLAY:-wayland-1}
[[ $display == /* ]] || display="${XDG_RUNTIME_DIR:-/run/user/$UID}/$display"

mkdir -p "$TEST_DIR/projects/tomigarchy"
env HOME="$TEST_DIR/home" XDG_CONFIG_HOME="$TEST_DIR/home/.config" \
  XDG_STATE_HOME="$TEST_DIR/home/.local/state" XDG_DATA_HOME="$TEST_DIR/home/.local/share" \
  XDG_CACHE_HOME="$TEST_DIR/cache" XDG_RUNTIME_DIR="$TEST_DIR/runtime" \
  TEST_WORKSPACE_DIR="$TEST_DIR/projects/tomigarchy" \
  PATH="$TEST_DIR/bin:$PATH" \
  TOMIGARCHY_PLUGIN_SMOKE_FIXTURE=1 \
  WAYLAND_DISPLAY="$display" QT_QPA_PLATFORM=wayland QT_QPA_PLATFORMTHEME=none \
  TOMIGARCHY_DISABLE_AUDIO="$DISABLE_AUDIO_VAL" \
  timeout 25 quickshell -p "$TEST_DIR" --no-color >"$TEST_DIR/log" 2>&1 || true

cat "$TEST_DIR/log"

if grep -q "COMPANION PLUGIN DUAL-SURFACE SMOKE PASS" "$TEST_DIR/log"; then
  if [[ "$fixture" == dual_surface_smoke.qml ]]; then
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
  if ! grep -q "companion new-thread-context" "$TEST_DIR/cli_calls.log"; then
    echo "=== Missing expected new-thread-context CLI invocation ==="
    cat "$TEST_DIR/cli_calls.log"
    exit 1
  fi
  if ! grep -q "companion start --workspace=$TEST_DIR/projects/tomigarchy --prompt=Continue work" "$TEST_DIR/cli_calls.log"; then
    echo "=== Missing expected workspace start CLI invocation ==="
    cat "$TEST_DIR/cli_calls.log"
    exit 1
  fi
  if ! grep -q "companion start --blank --prompt=Quick blank question --instance=claude:work --model=claude-opus-5-5 --thinking=high" "$TEST_DIR/cli_calls.log"; then
    echo "=== Missing expected Blank start CLI invocation ==="
    cat "$TEST_DIR/cli_calls.log"
    exit 1
  fi
  if grep -Eq "^companion start --blank$" "$TEST_DIR/cli_calls.log"; then
    echo "=== Blank start with empty prompt must not be dispatched ==="
    cat "$TEST_DIR/cli_calls.log"
    exit 1
  fi
  if grep -E "companion start --blank.*--workspace=" "$TEST_DIR/cli_calls.log"; then
    echo "=== Blank start must never pass --workspace= ==="
    cat "$TEST_DIR/cli_calls.log"
    exit 1
  fi
  if ! grep -Eq "^companion resume env:agent-thread:codex:main:thread-historical$" "$TEST_DIR/cli_calls.log"; then
    echo "=== Missing expected Historic session Restore CLI invocation ==="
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
  if grep -qiE "Older prompt message|Unsent draft for failed chat|reporter=verbose|helperV2|export const ok|/tmp/projects/tomigarchy|Stripe billing webhook fix" "$TEST_DIR/home/.local/state/tomigarchy/snapshot.json" || \
     ( [[ -f "$TEST_DIR/home/.config/tomigarchy/companion-settings.json" ]] && grep -qiE "Older prompt message|Unsent draft for failed chat|Draft A keep me|reporter=verbose|helperV2|export const ok|/tmp/projects/tomigarchy|Stripe billing webhook fix" "$TEST_DIR/home/.config/tomigarchy/companion-settings.json" ) || \
     ( [[ -f "$TEST_DIR/home/.config/tomigarchy/settings.json" ]] && grep -qiE "Older prompt message|Unsent draft for failed chat|Draft A keep me|reporter=verbose|helperV2|export const ok|/tmp/projects/tomigarchy|Stripe billing webhook fix" "$TEST_DIR/home/.config/tomigarchy/settings.json" ); then
    echo "=== Privacy failure: history, drafts, lastLaunch, historical search, or raw diffs/commands leaked to disk ==="
    exit 1
  fi
  if grep -rniE "t3 code|t3code|t3\.code" "$REPO_DIR/plugin/"; then
    echo "=== Policy failure: UI plugin must contain zero links or references to T3 Code App ==="
    exit 1
  fi
  fi
  echo "=== Plugin Quickshell Smoke Test PASSED ==="
else
  echo "=== Plugin Quickshell Smoke Test FAILED ==="
  exit 1
fi

assert_mode() {
  local target="$1"
  local expected="$2"
  local actual
  actual=$(stat -c "%a" "$target" 2>/dev/null || stat -f "%Lp" "$target" 2>/dev/null)
  [[ "$actual" == "$expected" ]] || { echo "FAIL: expected $target permissions $expected, got $actual"; exit 1; }
}

if [[ "$fixture" == dual_surface_65_smoke.qml ]]; then
echo "=== 3. Verifying persisted user settings and 0600 permissions ==="
SETTINGS_FILE="$TEST_DIR/home/.config/tomigarchy/companion-settings.json"
[[ -f "$SETTINGS_FILE" ]] || { echo "FAIL: companion-settings.json not created"; exit 1; }
assert_mode "$SETTINGS_FILE" "600"
node - "$SETTINGS_FILE" <<'SETTINGS_CHECK'
const fs = require('node:fs');
const conf = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
if (conf.soundEnabled !== true) throw new Error('Expected soundEnabled=true, got ' + conf.soundEnabled);
if ('petLocked' in conf) throw new Error('Expected petLocked to be removed, got ' + conf.petLocked);
if (conf.terminalCommand !== 'ghostty') throw new Error('Expected terminalCommand=ghostty, got ' + conf.terminalCommand);
if (conf.diffCommand !== 'meld') throw new Error('Expected diffCommand=meld, got ' + conf.diffCommand);
if (conf.petX !== 220 || conf.petY !== 340) throw new Error('Expected petX=220, petY=340');
console.log('Settings persisted cleanly with 0600 permissions:', JSON.stringify(conf));
SETTINGS_CHECK

fi

if [[ "$fixture" == issue_66_smoke.qml ]]; then
echo "=== 3b. Verifying Issue #66 soundEnabled & avatarPack persistence (without petLocked) and 0700/0600 permissions ==="
SETTINGS_DIR="$TEST_DIR/home/.config/tomigarchy"
SETTINGS_FILE="$SETTINGS_DIR/companion-settings.json"
[[ -f "$SETTINGS_FILE" ]] || { echo "FAIL: companion-settings.json not created in issue_66_smoke"; exit 1; }
assert_mode "$SETTINGS_DIR" "700"
assert_mode "$SETTINGS_FILE" "600"
node - "$SETTINGS_FILE" <<'ISSUE66_SETTINGS_CHECK'
const fs = require('node:fs');
const conf = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
if ('petLocked' in conf) throw new Error('Expected petLocked to be removed, got ' + conf.petLocked);
if (conf.soundEnabled !== true) throw new Error('Expected soundEnabled=true, got ' + conf.soundEnabled);
if (conf.avatarPack !== 'custom-cat') throw new Error('Expected avatarPack=custom-cat, got ' + conf.avatarPack);
console.log('Issue #66 settings persisted cleanly with 0700/0600 permissions:', JSON.stringify(conf));
ISSUE66_SETTINGS_CHECK
fi

if [[ "$fixture" == pet_physics_73_smoke.qml ]]; then
echo "=== 4. Verifying Issue #124 detached pet positioning settings persistence and 0700/0600 permissions ==="
SETTINGS_DIR="$TEST_DIR/home/.config/tomigarchy"
SETTINGS_FILE="$SETTINGS_DIR/companion-settings.json"
[[ -f "$SETTINGS_FILE" ]] || { echo "FAIL: companion-settings.json not created in pet_physics_73_smoke"; exit 1; }
assert_mode "$SETTINGS_DIR" "700"
assert_mode "$SETTINGS_FILE" "600"
node - "$SETTINGS_FILE" <<'PET_SETTINGS_CHECK'
const fs = require('node:fs');
const conf = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
if ('petPhysicsMode' in conf) throw new Error('Expected petPhysicsMode to be removed, got ' + conf.petPhysicsMode);
if ('petPerchedEdge' in conf) throw new Error('Expected petPerchedEdge to be removed, got ' + conf.petPerchedEdge);
if ('petStrollEnabled' in conf) throw new Error('Expected petStrollEnabled to be removed, got ' + conf.petStrollEnabled);
if ('petLocked' in conf) throw new Error('Expected petLocked to be pruned, got ' + conf.petLocked);
if (conf.customUserKey !== 'keep-me') throw new Error('Expected unrelated customUserKey to be preserved, got ' + conf.customUserKey);
if (conf.petX !== 260 || conf.petY !== 180) throw new Error('Expected petX=260, petY=180, got ' + conf.petX + ',' + conf.petY);
if (conf.soundsEnabled !== true) throw new Error('Expected soundsEnabled=true, got ' + conf.soundsEnabled);
if (conf.reducedMotion !== true) throw new Error('Expected reducedMotion=true, got ' + conf.reducedMotion);
console.log('Issue #124 detached pet settings persisted cleanly with 0600 permissions:', JSON.stringify(conf));
PET_SETTINGS_CHECK
fi

if [[ "$fixture" == choreographer_72_smoke.qml ]]; then
echo "=== 5. Verifying Issue #72 PipeWire audio subprocess calls & cooldown ==="
[[ -f "$TEST_DIR/pw_play_calls.log" ]] || { echo "FAIL: pw-play was not invoked when soundsEnabled=true"; exit 1; }
PW_CALL_COUNT=$(wc -l < "$TEST_DIR/pw_play_calls.log" | tr -d ' ')
if [[ "$PW_CALL_COUNT" != "2" ]]; then
  echo "FAIL: expected exactly 2 pw-play calls (cooldown should suppress the middle call and disabled should spawn 0), got $PW_CALL_COUNT"
  cat "$TEST_DIR/pw_play_calls.log"
  exit 1
fi
if ! grep -q "test-cue.wav" "$TEST_DIR/pw_play_calls.log"; then
  echo "FAIL: pw-play log missing expected test-cue.wav path"
  cat "$TEST_DIR/pw_play_calls.log"
  exit 1
fi
echo "Issue #72 PipeWire audio invocation and 5s cooldown verified ($PW_CALL_COUNT calls)."
fi

if [[ "$fixture" == avatars_gallery_68_smoke.qml ]]; then
echo "=== 6. Verifying Issue #68 custom avatar pack deletion & starter-tomigarchy fallback persistence ==="
if [[ -d "$TEST_DIR/home/.local/share/tomigarchy/avatars/custom-highres-pack" ]]; then
  echo "FAIL: custom-highres-pack directory was not deleted from XDG_DATA_HOME/tomigarchy/avatars/"
  exit 1
fi
SETTINGS_FILE="$TEST_DIR/home/.config/tomigarchy/companion-settings.json"
[[ -f "$SETTINGS_FILE" ]] || { echo "FAIL: companion-settings.json not created in avatars_gallery_68_smoke"; exit 1; }
node - "$SETTINGS_FILE" <<'AVATAR_SETTINGS_CHECK'
const fs = require('node:fs');
const conf = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
if (conf.avatarPack !== 'starter-tomigarchy') {
  throw new Error('Expected avatarPack fallback to starter-tomigarchy, got ' + conf.avatarPack);
}
console.log('Issue #68 custom pack deletion & starter-tomigarchy fallback verified:', JSON.stringify(conf));
AVATAR_SETTINGS_CHECK
fi

if [[ "$fixture" == avatar_builder_69_smoke.qml ]]; then
echo "=== 7. Verifying Issue #69 Avatar Builder CLI dispatch arguments ==="
[[ -f "$TEST_DIR/cli_calls.log" ]] || { echo "FAIL: cli_calls.log not created in avatar_builder_69_smoke"; exit 1; }
for expected in \
  "companion avatars generate" \
  "--prompt=Cyberpunk fox with glowing visor" \
  "--name=Cyber Fox" \
  "--preset=custom" \
  "--art-style=clean-vector" \
  "--frame-width=128" \
  "--frame-height=128" \
  "--fps=24" \
  "--row-set=extended-9+" \
  "--seed-theme" \
  "--theme-palette="; do
  if ! grep -Fq -- "$expected" "$TEST_DIR/cli_calls.log"; then
    echo "FAIL: avatar builder CLI log missing expected argument: $expected"
    cat "$TEST_DIR/cli_calls.log"
    exit 1
  fi
done
echo "Issue #69 Avatar Builder CLI invocation, conversation drill-down, and live hot-reload verified."
fi

if [[ "$fixture" == session_filter_sort_158_smoke.qml ]]; then
echo "=== 8. Verifying Issue #158 persisted grouping/sorting and non-persisted filters ==="
SETTINGS_FILE="$TEST_DIR/home/.config/tomigarchy/companion-settings.json"
[[ -f "$SETTINGS_FILE" ]] || { echo "FAIL: companion-settings.json not created in session_filter_sort_158_smoke"; exit 1; }
node - "$SETTINGS_FILE" <<'FILTER_SORT_SETTINGS_CHECK'
const fs = require('node:fs');
const conf = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
if (conf.sessionGroupMode !== 'workspace') {
  throw new Error('Expected sessionGroupMode=workspace, got ' + conf.sessionGroupMode);
}
if (conf.sessionSortMode !== 'title') {
  throw new Error('Expected sessionSortMode=title, got ' + conf.sessionSortMode);
}
if ('searchQuery' in conf || 'statusFilter' in conf || 'sessionFilter' in conf) {
  throw new Error('Search and status/show filters must never be persisted: ' + JSON.stringify(conf));
}
console.log('Issue #158 sessionGroupMode/sessionSortMode persistence verified:', JSON.stringify({
  sessionGroupMode: conf.sessionGroupMode,
  sessionSortMode: conf.sessionSortMode
}));
FILTER_SORT_SETTINGS_CHECK
fi
done
