#!/usr/bin/env bash
set -euo pipefail

REPO_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)
EVIDENCE_DIR="$REPO_DIR/.scratch/verification/issue-60"
mkdir -p "$EVIDENCE_DIR"

OMARCHY_PATH=${OMARCHY_PATH:-/usr/share/omarchy}
HOST_WAYLAND="${WAYLAND_DISPLAY:-wayland-1}"
[[ $HOST_WAYLAND == /* ]] || HOST_WAYLAND="${XDG_RUNTIME_DIR:-/run/user/$UID}/$HOST_WAYLAND"

SANDBOX=$(mktemp -d /tmp/tg-verify60-XXXXXX)
DAEMON_PID=""

cleanup() {
  if [[ -n "$DAEMON_PID" ]]; then
    kill -TERM "$DAEMON_PID" 2>/dev/null || true
    wait "$DAEMON_PID" 2>/dev/null || true
  fi
  rm -rf -- "$SANDBOX"
}
trap cleanup EXIT

export HOME="$SANDBOX/home"
export XDG_CONFIG_HOME="$SANDBOX/home/.config"
export XDG_DATA_HOME="$SANDBOX/home/.local/share"
export XDG_STATE_HOME="$SANDBOX/home/.local/state"
export XDG_RUNTIME_DIR="$SANDBOX/runtime"
export XDG_CACHE_HOME="$SANDBOX/cache"
WORKSPACE="$SANDBOX/workspace"
SPY_BIN="$SANDBOX/bin"
SPY_LOG="$SANDBOX/spy.log"

mkdir -m 700 -p "$XDG_RUNTIME_DIR" "$XDG_CONFIG_HOME/tomigarchy" "$XDG_STATE_HOME/tomigarchy" "$XDG_DATA_HOME/tomigarchy" "$XDG_CACHE_HOME" "$HOME/.codex" "$WORKSPACE/src" "$SPY_BIN"

# 1. Real git workspace
printf 'export const v = 1;\n' > "$WORKSPACE/src/feature.ts"
ln -s /etc/hostname "$WORKSPACE/src/escape-link.ts"
git -C "$WORKSPACE" init -q
git -C "$WORKSPACE" config user.email "verify@tomigarchy.local"
git -C "$WORKSPACE" config user.name "Tomigarchy Verify"
git -C "$WORKSPACE" add src/feature.ts
git -C "$WORKSPACE" commit -q -m "initial commit"
REAL_WORKSPACE=$(realpath "$WORKSPACE")
REAL_FEATURE=$(realpath "$WORKSPACE/src/feature.ts")

# 2. Spy xdg-open and spy diff launcher in PATH (real tomigarchy binary is used directly!)
cat > "$SPY_BIN/xdg-open" <<EOF
#!/usr/bin/env bash
printf 'XDG_OPEN|cwd=%s|arg1=%s\n' "\$(pwd -P)" "\${1:-}" >> "$SPY_LOG"
EOF
chmod +x "$SPY_BIN/xdg-open"

cat > "$SPY_BIN/my-diff-tool" <<EOF
#!/usr/bin/env bash
printf 'DIFF_CMD|cwd=%s|args=%s\n' "\$(pwd -P)" "\$*" >> "$SPY_LOG"
EOF
chmod +x "$SPY_BIN/my-diff-tool"

# 3. Mock Codex app-server CLI (2 turns: Turn 1 completed + checkpointed; Turn 2 active + uncheckpointed approval)
cat > "$SPY_BIN/codex" <<EOF
#!$(command -v node)
const fs = require("node:fs");
const readline = require("node:readline");
const args = process.argv.slice(2);
if (args[0] === "--version") { process.stdout.write("codex-cli 0.166.0\n"); process.exit(0); }
if (args.includes("--help")) { process.stdout.write("Usage: codex app-server\n"); process.exit(0); }
const write = (msg) => process.stdout.write(JSON.stringify(msg) + "\n");
const activeThreadId = "codex-verify-60-thread";
let turnCount = 0;
const rl = readline.createInterface({ input: process.stdin });
rl.on("line", (line) => {
  let msg;
  try { msg = JSON.parse(line); } catch { return; }
  const { id, method, params } = msg;
  if (method === "initialize") {
    write({ id, result: { userAgent: "tomigarchy-verify/0.166.0", codexHome: "/tmp", platformFamily: "unix", platformOs: "linux" } });
    return;
  }
  if (method === "account/read") { write({ id, result: { account: { type: "apiKey" }, requiresOpenaiAuth: false } }); return; }
  if (method === "skills/list" || method === "model/list") { write({ id, result: { data: [] } }); return; }
  if (method === "thread/start") {
    const cwd = (params && params.cwd) || "/tmp";
    write({
      id,
      result: {
        thread: {
          id: activeThreadId, extra: null, sessionId: activeThreadId, forkedFromId: null, parentThreadId: null,
          preview: "", projectId: null, ephemeral: false, historyMode: "legacy", modelProvider: "openai",
          createdAt: 1785898342, updatedAt: 1785898342, recencyAt: 1785898342, status: { type: "idle" },
          path: "/tmp/mock-rollout.jsonl", cwd, cliVersion: "0.166.0", source: "vscode", canAcceptDirectInput: true,
          threadSource: null, agentNickname: null, agentRole: null, gitInfo: null, name: null, turns: []
        },
        model: "gpt-5.3-codex", modelProvider: "openai", serviceTier: "default", cwd, runtimeWorkspaceRoots: [cwd],
        instructionSources: [], approvalPolicy: "on-request", approvalsReviewer: "auto_review",
        sandbox: { type: "workspaceWrite", writableRoots: [], networkAccess: false, excludeTmpdirEnvVar: false, excludeSlashTmp: false },
        activePermissionProfile: null, reasoningEffort: "high", multiAgentMode: "explicitRequestOnly"
      }
    });
    return;
  }
  if (method === "turn/start") {
    turnCount += 1;
    const turnId = "verify-turn-" + turnCount;
    const turn = { id: turnId, items: [], itemsView: "notLoaded", status: "inProgress", error: null, startedAt: 1785898342, completedAt: null, durationMs: null };
    write({ id, result: { turn: { ...turn, startedAt: null } } });
    write({ jsonrpc: "2.0", method: "thread/status/changed", params: { threadId: activeThreadId, status: { type: "active", activeFlags: [] } } });
    write({ jsonrpc: "2.0", method: "turn/started", params: { threadId: activeThreadId, turn } });

    if (turnCount === 1) {
      fs.writeFileSync("$REAL_FEATURE", "export const v = 2;\n", "utf8");
      write({
        jsonrpc: "2.0",
        method: "item/completed",
        params: {
          threadId: activeThreadId,
          turnId,
          completedAtMs: Date.now(),
          item: {
            type: "fileChange",
            id: "fc-verify-1",
            status: "completed",
            changes: [
              {
                path: "$REAL_FEATURE",
                kind: { type: "update" },
                diff: "--- a/src/feature.ts\n+++ b/src/feature.ts\n@@ -1 +1,2 @@\n-export const v = 1;\n+export const v = 2;\n+// token=sk-proj-verifysecret999111222"
              },
              {
                path: "/etc/shadow",
                kind: { type: "update" },
                diff: ""
              }
            ]
          }
        }
      });
      write({
        jsonrpc: "2.0",
        method: "item/completed",
        params: {
          threadId: activeThreadId,
          turnId,
          completedAtMs: Date.now(),
          item: { type: "agentMessage", id: "msg-verify-1", text: "Updated feature file to v2." }
        }
      });
      write({ jsonrpc: "2.0", method: "turn/completed", params: { threadId: activeThreadId, turn: { ...turn, status: "completed", completedAt: 1785898343, durationMs: 100 } } });
      write({ jsonrpc: "2.0", method: "thread/status/changed", params: { threadId: activeThreadId, status: { type: "idle" } } });
      return;
    }

    write({
      jsonrpc: "2.0",
      method: "item/completed",
      params: {
        threadId: activeThreadId,
        turnId,
        completedAtMs: Date.now(),
        item: {
          type: "fileChange",
          id: "fc-verify-2",
          status: "completed",
          changes: [
            {
              path: "$REAL_WORKSPACE/src/pending.ts",
              kind: { type: "update" },
              diff: ""
            }
          ]
        }
      }
    });
    write({
      jsonrpc: "2.0",
      id: "srv-verify-req-1",
      method: "item/commandExecution/requestApproval",
      params: {
        threadId: activeThreadId,
        turnId,
        itemId: "cmd-verify-1",
        approvalId: "appr-verify-1",
        startedAtMs: Date.now(),
        command: "set -e\necho 'Deploying verification build'\ncurl -H 'Authorization: Bearer verify-secret-token-888' https://api.local"
      }
    });
    return;
  }
  if (id !== undefined) write({ id, result: {} });
});
EOF
chmod +x "$SPY_BIN/codex"

# Put spy bin + real bin/tomigarchy in PATH (so Quickshell invokes the REAL tomigarchy CLI!)
export PATH="$SPY_BIN:$REPO_DIR/bin:$PATH"

echo "=== 1. Starting real Tomigarchy Daemon + Headless T3 Engine ==="
"$REPO_DIR/bin/tomigarchy" companion serve > "$SANDBOX/daemon.log" 2>&1 &
DAEMON_PID=$!

for i in {1..60}; do
  if [[ -S "$XDG_RUNTIME_DIR/tomigarchy/companion.sock" && -f "$XDG_STATE_HOME/tomigarchy/snapshot.json" ]]; then
    break
  fi
  sleep 0.25
done
[[ -S "$XDG_RUNTIME_DIR/tomigarchy/companion.sock" ]] || { echo "FAIL: socket not created"; cat "$SANDBOX/daemon.log"; exit 1; }
echo "  ✓ Daemon ready, socket perm=$(stat -c '%a' "$XDG_RUNTIME_DIR/tomigarchy/companion.sock")"

echo "=== 2. Running real 2-turn conversation against headless T3 engine ==="
START_OUT=$("$REPO_DIR/bin/tomigarchy" companion start --provider=codex --workspace="$WORKSPACE" --title="Verify Issue 60 Chat" "Update feature to v2")
SUBJECT_ID=$(node -e '
  const o = JSON.parse(process.argv[1]);
  const k = o.result?.subjectKey;
  if (k) {
    console.log([k.environmentId, k.kind, k.providerId, k.providerInstanceId || k.providerId, k.nativeId].join(":"));
  } else {
    console.log(o.result?.subjectId || o.subjectId || "");
  }
' "$START_OUT")
[[ -n "$SUBJECT_ID" ]] || { echo "FAIL: start did not return subjectId: $START_OUT"; exit 1; }
echo "  ✓ Started live chat: $SUBJECT_ID"

# Wait for Turn 1 completion (idle + unreadOutcome)
for i in {1..60}; do
  SNAP=$("$REPO_DIR/bin/tomigarchy" companion snapshot)
  if node -e 'const s = JSON.parse(process.argv[1]); const sub = (s.subjects||[]).find(x => x.id === process.argv[2]); process.exit(sub && sub.execution === "idle" && sub.unreadOutcome ? 0 : 1);' "$SNAP" "$SUBJECT_ID"; then
    break
  fi
  sleep 0.25
done

# Start Turn 2 (active uncheckpointed turn with approval)
"$REPO_DIR/bin/tomigarchy" companion prompt "$SUBJECT_ID" "Deploy verification build" >/dev/null
REQ_ID=""
for i in {1..60}; do
  SNAP=$("$REPO_DIR/bin/tomigarchy" companion snapshot)
  REQ_ID=$(node -e 'const s = JSON.parse(process.argv[1]); const sub = (s.subjects||[]).find(x => x.id === process.argv[2]); const a = (sub?.attention||[]).find(x => x.live && x.kind === "approval"); console.log(a ? a.requestId : "");' "$SNAP" "$SUBJECT_ID")
  if [[ -n "$REQ_ID" ]]; then
    break
  fi
  sleep 0.25
done
[[ -n "$REQ_ID" ]] || { echo "FAIL: Turn 2 approval did not surface in snapshot"; exit 1; }
echo "  ✓ Turn 2 live approval surfaced: requestId=$REQ_ID"

echo "=== 3. Verifying CLI/socket detail inspection, turn isolation, redaction, and launcher guards ==="
HIST_OUT=$("$REPO_DIR/bin/tomigarchy" companion history "$SUBJECT_ID")
PARSED_HIST=$(node -e '
  const h = JSON.parse(process.argv[1]).history;
  const fc1 = (h?.entries || []).find(e => e.toolType === "file_change" && (e.artifacts||[]).some(a => a.path === "src/feature.ts"));
  const fc2 = (h?.entries || []).find(e => e.toolType === "file_change" && (e.artifacts||[]).some(a => a.path === "src/pending.ts"));
  if (!fc1 || !fc2) {
    console.error("Missing file_change entries in history:", JSON.stringify(h, null, 2));
    process.exit(1);
  }
  if ((fc1.artifacts||[]).some(a => a.path.includes("shadow"))) {
    console.error("Out-of-workspace /etc/shadow leaked into artifacts");
    process.exit(2);
  }
  console.log([fc1.id, fc1.turnId || "", fc2.id, fc2.turnId || ""].join(" "));
' "$HIST_OUT")
read -r FC1_ID FC1_TURN FC2_ID FC2_TURN <<< "$PARSED_HIST"
echo "  ✓ History mapped Turn 1 ($FC1_ID / $FC1_TURN) and Turn 2 ($FC2_ID / $FC2_TURN); /etc/shadow excluded"

APPR_DETAIL=$("$REPO_DIR/bin/tomigarchy" companion detail "$SUBJECT_ID" --request-id="$REQ_ID")
node -e '
  const d = JSON.parse(process.argv[1]).detail;
  if (!d || d.kind !== "attention_request") throw new Error("expected attention_request");
  if (!d.command || !d.command.includes("Deploying verification build") || !d.command.includes("\n")) throw new Error("missing full multi-line command");
  if (d.command.includes("verify-secret-token-888")) throw new Error("secret leaked in command");
  if (!d.command.includes("[REDACTED]")) throw new Error("missing [REDACTED] in command");
  if (d.diff !== undefined) throw new Error("uncheckpointed approval should not leak Turn 1 diff");
' "$APPR_DETAIL"
echo "  ✓ CLI detail(requestId): full multi-line command returned, secret redacted, no stale diff"

FC1_DETAIL=$("$REPO_DIR/bin/tomigarchy" companion detail "$SUBJECT_ID" --item-id="$FC1_ID")
node -e '
  const d = JSON.parse(process.argv[1]).detail;
  if (!d || d.kind !== "file_change") throw new Error("expected file_change");
  if (!d.diff || !d.diff.includes("+export const v = 2;")) throw new Error("missing diff");
  if (d.diff.includes("sk-proj-verifysecret999111222")) throw new Error("secret leaked in diff");
  if (!d.diff.includes("[REDACTED]")) throw new Error("missing [REDACTED] in diff");
' "$FC1_DETAIL"
echo "  ✓ CLI detail(itemId Turn 1): full diff returned, secret redacted"

FC2_DETAIL=$("$REPO_DIR/bin/tomigarchy" companion detail "$SUBJECT_ID" --item-id="$FC2_ID" --turn-id="$FC2_TURN")
TURN2_DETAIL=$("$REPO_DIR/bin/tomigarchy" companion detail "$SUBJECT_ID" --turn-id="$FC2_TURN")
TURN1_DETAIL=$("$REPO_DIR/bin/tomigarchy" companion detail "$SUBJECT_ID" --turn-id="$FC1_TURN")
node -e '
  const fc2 = JSON.parse(process.argv[1]).detail;
  const t2 = JSON.parse(process.argv[2]).detail;
  const t1 = JSON.parse(process.argv[3]).detail;
  if (fc2.diff !== undefined) throw new Error("Turn 2 item leaked checkpoint diff");
  if ((t2.diff || "").includes("export const v = 2;")) throw new Error("Turn 2 summary leaked Turn 1 checkpoint diff");
  if (!(t1.diff || "").includes("export const v = 2;")) throw new Error("Turn 1 summary missing checkpoint diff");
' "$FC2_DETAIL" "$TURN2_DETAIL" "$TURN1_DETAIL"
echo "  ✓ Turn checkpoint isolation verified over real CLI/socket (Turn 1 has diff, active Turn 2 does not)"

# Security checks: traversal & symlink escape blocked; unconfigured open-diff rejected
TRAV_OUT=$("$REPO_DIR/bin/tomigarchy" companion open-artifact "$SUBJECT_ID" "../outside.txt")
SYMLINK_OUT=$("$REPO_DIR/bin/tomigarchy" companion open-artifact "$SUBJECT_ID" "src/escape-link.ts")
UNCFG_DIFF_OUT=$("$REPO_DIR/bin/tomigarchy" companion open-diff "$SUBJECT_ID")
node -e '
  const trav = JSON.parse(process.argv[1]);
  const sym = JSON.parse(process.argv[2]);
  const diff = JSON.parse(process.argv[3]);
  if (trav.ok !== false || !String(trav.error).includes("safe workspace-relative")) throw new Error("traversal not rejected: " + JSON.stringify(trav));
  if (sym.ok !== false || !String(sym.error).includes("escapes")) throw new Error("symlink escape not rejected: " + JSON.stringify(sym));
  if (diff.ok !== false || !String(diff.error).includes("No external diff command")) throw new Error("unconfigured open-diff not rejected: " + JSON.stringify(diff));
' "$TRAV_OUT" "$SYMLINK_OUT" "$UNCFG_DIFF_OUT"
echo "  ✓ Traversal, symlink escape, and unconfigured open-diff rejected cleanly with ok=false"

echo "=== 4. Running LIVE Quickshell UI connected directly to the real daemon ==="
"$REPO_DIR/install-omarchy-plugin.sh" --install >/dev/null 2>&1
QS_DIR="$SANDBOX/qs-verify"
mkdir -p "$QS_DIR"
ln -s "$OMARCHY_PATH/shell/Commons" "$QS_DIR/Commons" 2>/dev/null || true
ln -s "$OMARCHY_PATH/shell/Ui" "$QS_DIR/Ui" 2>/dev/null || true
cp -r "$REPO_DIR/plugin"/* "$QS_DIR/"

cat > "$QS_DIR/shell.qml" <<'QML'
import Quickshell
import Quickshell.Io
import QtQuick

ShellRoot {
  id: harness
  property bool passed: true
  property int phase: 0
  property int retries: 0
  property var widget: null
  property var tray: null
  property string subjectId: Quickshell.env("VERIFY_SUBJECT_ID") || ""

  function collectTextNodes(item, out) {
    if (!item) return;
    if (item.visible === false) return;
    if (typeof item.text === "string" && item.text.length > 0) out.push(item.text);
    var kids = item.children;
    if (kids) {
      for (var i = 0; i < kids.length; i++) collectTextNodes(kids[i], out);
    }
  }

  // Walks the live visible QML scene tree and invokes every MouseArea attached to a button containing `label`
  function clickAllButtonsWithText(item, label) {
    if (!item || item.visible === false) return 0;
    var clicks = 0;
    var kids = item.children;
    if (kids) {
      var hasMatchingText = false;
      var mouseArea = null;
      for (var i = 0; i < kids.length; i++) {
        var child = kids[i];
        if (child.visible === false) continue;
        if (typeof child.text === "string" && child.text.indexOf(label) !== -1) {
          hasMatchingText = true;
        }
        if (typeof child.clicked === "function" && typeof child.cursorShape !== "undefined") {
          mouseArea = child;
        }
      }
      if (hasMatchingText && mouseArea) {
        mouseArea.clicked(null);
        clicks += 1;
      }
      for (var j = 0; j < kids.length; j++) {
        clicks += clickAllButtonsWithText(kids[j], label);
      }
    }
    return clicks;
  }

  function assertNoForbiddenVocab(joined, stage) {
    var lower = joined.toLowerCase();
    var forbidden = ["t3 code", "t3code", "t3.code", "companion", "pet", "thread", "session"];
    for (var i = 0; i < forbidden.length; i++) {
      if (lower.indexOf(forbidden[i]) !== -1) {
        console.error("VERIFY FAIL [" + stage + "]: forbidden UI term '" + forbidden[i] + "' in rendered UI");
        harness.passed = false;
      }
    }
  }

  PanelWindow {
    id: win
    visible: true
    implicitWidth: 460
    implicitHeight: 620
    Item {
      id: trayHost
      anchors.fill: parent
    }
  }

  Component.onCompleted: {
    var wComp = Qt.createComponent("CompanionWidget.qml");
    var tComp = Qt.createComponent("CompanionTrayContent.qml");
    if (wComp.status !== Component.Ready || tComp.status !== Component.Ready) {
      console.error("VERIFY FAIL: QML components failed to load");
      Qt.quit();
      return;
    }
    harness.widget = wComp.createObject(harness, { isDetached: false });
    harness.tray = tComp.createObject(trayHost, { controller: harness.widget, width: 420, height: 580 });
    harness.phase = 1;
    timer.interval = 120;
    timer.start();
  }

  Timer {
    id: timer
    repeat: false
    onTriggered: {
      var w = harness.widget;
      if (harness.phase === 1) {
        var found = (w.activeChats || []).some(function(s) { return s.id === harness.subjectId; });
        if (!found && harness.retries++ < 50) { timer.interval = 100; timer.restart(); return; }
        if (!found) { console.error("VERIFY FAIL: live chat not loaded from real snapshot.json"); harness.passed = false; Qt.quit(); return; }
        w.openChat(harness.subjectId);
        harness.phase = 2;
        harness.retries = 0;
        timer.interval = 120;
        timer.restart();
        return;
      }

      if (harness.phase === 2) {
        var hist = w.historyBySubjectId ? w.historyBySubjectId[harness.subjectId] : null;
        if ((!hist || !hist.entries || hist.entries.length < 3) && harness.retries++ < 50) {
          timer.interval = 120; timer.restart(); return;
        }
        var texts = [];
        harness.collectTextNodes(harness.tray, texts);
        var joined = texts.join("\n");
        if (w.hasDiffCommand !== false || joined.indexOf("Open diff") !== -1) {
          console.error("VERIFY FAIL: Open diff visible while unconfigured");
          harness.passed = false;
        }
        if (joined.indexOf("Deploying verification build") !== -1 || joined.indexOf("+export const v = 2;") !== -1) {
          console.error("VERIFY FAIL: full command/diff shown before clicking Inspect");
          harness.passed = false;
        }
        if (joined.indexOf("src/feature.ts") === -1) {
          console.error("VERIFY FAIL: artifact chip src/feature.ts missing in compact chat view");
          harness.passed = false;
        }
        harness.assertNoForbiddenVocab(joined, "compact");

        // Click the real rendered ArtifactChip ("↗ src/feature.ts") and real rendered "Inspect" buttons in the live UI
        var artifactClicks = harness.clickAllButtonsWithText(harness.tray, "↗ src/feature.ts");
        var inspectClicks = harness.clickAllButtonsWithText(harness.tray, "Inspect");
        console.log("LIVE UI clicks: artifact=" + artifactClicks + " inspect=" + inspectClicks);
        if (artifactClicks < 1) {
          console.error("DEBUG compact texts: " + JSON.stringify(texts));
        }
        if (artifactClicks < 1 || inspectClicks < 2) {
          console.error("VERIFY FAIL: expected clickable artifact chip and >=2 Inspect buttons, got artifact=" + artifactClicks + " inspect=" + inspectClicks);
          harness.passed = false;
        }
        harness.phase = 3;
        harness.retries = 0;
        timer.interval = 150;
        timer.restart();
        return;
      }

      if (harness.phase === 3) {
        var texts2 = [];
        harness.collectTextNodes(harness.tray, texts2);
        var joined2 = texts2.join("\n");
        var hasCmd = joined2.indexOf("Deploying verification build") !== -1;
        var hasDiff = joined2.indexOf("+export const v = 2;") !== -1;
        if ((!hasCmd || !hasDiff) && harness.retries++ < 50) {
          timer.interval = 120; timer.restart(); return;
        }
        if (!hasCmd || !hasDiff) {
          console.error("VERIFY FAIL: expanded QML UI missing full command or diff: " + joined2);
          harness.passed = false;
        }
        if (joined2.indexOf("verify-secret-token-888") !== -1 || joined2.indexOf("sk-proj-verifysecret999111222") !== -1) {
          console.error("VERIFY FAIL: unredacted secret appeared in QML UI");
          harness.passed = false;
        }
        if (joined2.indexOf("[REDACTED]") === -1) {
          console.error("VERIFY FAIL: [REDACTED] marker missing in expanded QML UI");
          harness.passed = false;
        }
        console.log("DEBUG phase3 expanded hasFilesChip=" + (joined2.indexOf("↗ src/feature.ts") !== -1) + " hasFILESHeading=" + (joined2.indexOf("FILES") !== -1));
        harness.assertNoForbiddenVocab(joined2, "expanded");

        // Atomically configure diffCommand in ~/.config/tomigarchy/settings.json
        var p = Qt.createQmlObject('import Quickshell.Io; Process {}', harness);
        var pErr = Qt.createQmlObject('import Quickshell.Io; StdioCollector { waitForEnd: true }', p);
        p.stderr = pErr;
        p.command = [
          "node", "-e",
          "const fs=require('fs'); const p=process.argv[1]; fs.writeFileSync(p+'.tmp', JSON.stringify({avatarPack:'starter-sentinel', diffCommand:'my-diff-tool --workspace'}, null, 2)+'\\n'); fs.renameSync(p+'.tmp', p);",
          w.settingsPath
        ];
        p.onExited.connect(function(code) {
          console.log("DEBUG phase3 write code=" + code + " path=" + w.settingsPath + " err=" + pErr.text);
          p.destroy();
          if (code !== 0) { console.error("VERIFY FAIL: failed writing settings.json"); harness.passed = false; }
          w.openChat(harness.subjectId);
          harness.phase = 4;
          harness.retries = 0;
          timer.interval = 120;
          timer.restart();
        });
        p.running = true;
        return;
      }

      if (harness.phase === 4) {
        if (!w.hasDiffCommand && harness.retries++ < 40) { timer.interval = 100; timer.restart(); return; }
        console.log("DEBUG phase4 hasDiff=" + w.hasDiffCommand + " userSettings=" + JSON.stringify(w.userSettings));
        var texts3 = [];
        harness.collectTextNodes(harness.tray, texts3);
        var joined3 = texts3.join("\n");
        if (!w.hasDiffCommand || joined3.indexOf("Open diff") === -1) {
          console.error("VERIFY FAIL: Open diff did not appear after configuring diffCommand");
          harness.passed = false;
        }
        // Click the real rendered "Open diff" button in the live UI + trigger performSaveSettings
        var diffClicks = harness.clickAllButtonsWithText(harness.tray, "Open diff");
        console.log("LIVE UI clicks: openDiff=" + diffClicks);
        if (diffClicks < 1) {
          console.error("VERIFY FAIL: expected clickable Open diff button, got " + diffClicks);
          harness.passed = false;
        }
        w.performSaveSettings();
        harness.phase = 45;
        harness.retries = 0;
        timer.interval = 250;
        timer.restart();
        return;
      }

      if (harness.phase === 45) {
        // Wait for the spawned `tomigarchy companion open-diff` CLI (~3s startup) to invoke `my-diff-tool` before clearing diffCommand
        var chk = Qt.createQmlObject('import Quickshell.Io; Process {}', harness);
        chk.command = ["grep", "-q", "DIFF_CMD|", Quickshell.env("VERIFY_SPY_LOG")];
        chk.onExited.connect(function(code) {
          chk.destroy();
          if (code === 0) {
            harness.phase = 5;
            harness.retries = 0;
            timer.interval = 100;
            timer.restart();
          } else if (harness.retries++ < 40) {
            timer.interval = 250;
            timer.restart();
          } else {
            console.error("VERIFY FAIL: timed out waiting for DIFF_CMD in spy log");
            harness.passed = false;
            harness.phase = 5;
            timer.interval = 100;
            timer.restart();
          }
        });
        chk.running = true;
        return;
      }

      if (harness.phase === 5) {
        if (!w.hasDiffCommand) {
          console.error("VERIFY FAIL: diffCommand lost after performSaveSettings");
          harness.passed = false;
        }
        // Verify diffCommand survived performSaveSettings, then atomically remove it from settings.json
        var p2 = Qt.createQmlObject('import Quickshell.Io; Process {}', harness);
        var p2Err = Qt.createQmlObject('import Quickshell.Io; StdioCollector { waitForEnd: true }', p2);
        p2.stderr = p2Err;
        p2.command = [
          "node", "-e",
          "const fs=require('fs'); const p=process.argv[1]; const raw=fs.readFileSync(p,'utf8'); console.error('SETTINGS_ON_DISK=' + raw.trim()); const cur=JSON.parse(raw); if (!cur.diffCommand) process.exit(2); delete cur.diffCommand; fs.writeFileSync(p+'.tmp', JSON.stringify(cur, null, 2)+'\\n'); fs.renameSync(p+'.tmp', p);",
          w.settingsPath
        ];
        p2.onExited.connect(function(code) {
          console.log("DEBUG phase5 clear code=" + code + " err=" + p2Err.text);
          p2.destroy();
          if (code !== 0) {
            console.error("VERIFY FAIL: performSaveSettings dropped diffCommand from settings.json");
            harness.passed = false;
          }
          w.openChat(harness.subjectId);
          harness.phase = 6;
          harness.retries = 0;
          timer.interval = 120;
          timer.restart();
        });
        p2.running = true;
        return;
      }

      if (harness.phase === 6) {
        if (w.hasDiffCommand && harness.retries++ < 40) { timer.interval = 100; timer.restart(); return; }
        var texts4 = [];
        harness.collectTextNodes(harness.tray, texts4);
        var joined4 = texts4.join("\n");
        if (w.hasDiffCommand || joined4.indexOf("Open diff") !== -1) {
          console.error("VERIFY FAIL: Open diff stayed visible after removing diffCommand");
          harness.passed = false;
        }
        console.log(harness.passed ? "LIVE_UI_VERIFY_PASS" : "LIVE_UI_VERIFY_FAIL");
        Qt.quit();
      }
    }
  }
}
QML

env HOME="$HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" XDG_STATE_HOME="$XDG_STATE_HOME" \
  XDG_DATA_HOME="$XDG_DATA_HOME" XDG_CACHE_HOME="$XDG_CACHE_HOME" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" \
  VERIFY_SUBJECT_ID="$SUBJECT_ID" VERIFY_SPY_LOG="$SPY_LOG" \
  PATH="$PATH" WAYLAND_DISPLAY="$HOST_WAYLAND" QT_QPA_PLATFORM=wayland QT_QPA_PLATFORMTHEME=none \
  timeout 35 quickshell -p "$QS_DIR" --no-color > "$SANDBOX/qs.log" 2>&1 || true

grep -E "VERIFY FAIL|LIVE_UI_VERIFY" "$SANDBOX/qs.log" || true
grep -q "LIVE_UI_VERIFY_PASS" "$SANDBOX/qs.log" || { echo "FAIL: Quickshell live UI verification failed"; cat "$SANDBOX/qs.log"; exit 1; }
echo "  ✓ Live Quickshell UI passed (compact default -> Inspect expanded w/ redaction -> openArtifact -> dynamic Open diff show/launch/preserve/hide -> zero T3 Code App / forbidden vocab)"

echo "=== 5. Verifying real launcher invocations & zero disk/temp leaks ==="
sleep 0.3
cat "$SPY_LOG"
grep -Fxq "XDG_OPEN|cwd=$REAL_WORKSPACE|arg1=$REAL_FEATURE" "$SPY_LOG" || { echo "FAIL: xdg-open did not open real workspace file in workspace cwd"; exit 1; }
grep -Fxq "DIFF_CMD|cwd=$REAL_WORKSPACE|args=--workspace" "$SPY_LOG" || {
  echo "FAIL: diffCommand did not run in workspace cwd"
  echo "--- qs.log ---"; cat "$SANDBOX/qs.log"
  echo "--- daemon.log ---"; tail -n 60 "$SANDBOX/daemon.log"
  exit 1
}
echo "  ✓ Real xdg-open and real diffCommand launched directly in $REAL_WORKSPACE"

# On-disk privacy check across snapshot.json, companion.json, companion-settings.json, settings.json
for f in "$XDG_STATE_HOME/tomigarchy/snapshot.json" "$XDG_STATE_HOME/tomigarchy/companion.json" "$XDG_CONFIG_HOME/tomigarchy/companion-settings.json" "$XDG_CONFIG_HOME/tomigarchy/settings.json"; do
  if [[ -f "$f" ]]; then
    for forbidden in "Deploying verification build" "+export const v = 2;" "verify-secret-token-888" "sk-proj-verifysecret999111222" "+++ b/src/feature.ts"; do
      if grep -Fq "$forbidden" "$f"; then
        echo "FAIL: sensitive/raw detail leaked to on-disk file $f"
        exit 1
      fi
    done
  fi
done
# Verify workspace contains only original files (no copied/temp files)
WS_FILES=$(cd "$WORKSPACE" && find src -maxdepth 2 -type f -o -type l | sort | tr '\n' ',')
[[ "$WS_FILES" == "src/escape-link.ts,src/feature.ts," ]] || { echo "FAIL: unexpected files in workspace: $WS_FILES"; exit 1; }
echo "  ✓ Zero raw diffs, multi-line commands, secrets, or temp files written to disk or workspace"

# Static check across plugin/ for any T3 Code App link/reference
if grep -rniE "t3 code|t3code|t3\.code" "$REPO_DIR/plugin/"; then
  echo "FAIL: T3 Code App reference found in plugin/"
  exit 1
fi
echo "  ✓ Zero T3 Code App references anywhere in plugin/"

echo "=== 6. Stopping daemon and verifying clean socket removal ==="
kill -TERM "$DAEMON_PID"
wait "$DAEMON_PID" 2>/dev/null || true
DAEMON_PID=""
[[ ! -e "$XDG_RUNTIME_DIR/tomigarchy/companion.sock" ]] || { echo "FAIL: companion.sock left behind"; exit 1; }
echo "  ✓ Daemon exited cleanly and unlinked companion.sock"
echo "=== LIVE END-TO-END ACCEPTANCE VERIFICATION PASSED ==="
