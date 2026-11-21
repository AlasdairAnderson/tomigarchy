import * as ChildProcess from "node:child_process";
import * as FS from "node:fs";
import * as Net from "node:net";
import * as NodeFS from "node:fs/promises";
import * as OS from "node:os";
import * as Path from "node:path";
import { afterEach, describe, expect, it } from "vite-plus/test";

import {
  createCompanion,
  createDaemonSocketServer,
  formatSubjectKey,
  sendSocketCommand,
  startCompanionRuntime,
  type CompanionRuntime,
  type CompanionSnapshot,
  type DiffCommandSpec,
  type SubjectKey,
  type ThreadInspectionDetail,
} from "../src/index.ts";

const tempDirs: string[] = [];
const activeDisposers: Array<() => Promise<void>> = [];

async function makeTempDir(prefix: string): Promise<string> {
  const dir = await NodeFS.mkdtemp(Path.join(OS.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

async function waitForSnapshot(
  runtime: CompanionRuntime,
  predicate: (snapshot: CompanionSnapshot) => boolean,
  timeoutMs = 10_000,
): Promise<CompanionSnapshot> {
  const immediate = runtime.companion.getSnapshot();
  if (predicate(immediate)) return immediate;

  return await new Promise<CompanionSnapshot>((resolve, reject) => {
    const timer = setTimeout(() => {
      unsubscribe();
      reject(
        new Error(
          `Timed out waiting for companion snapshot condition; latest=${JSON.stringify(runtime.companion.getSnapshot())}`,
        ),
      );
    }, timeoutMs);
    const unsubscribe = runtime.companion.subscribe((snapshot) => {
      if (predicate(snapshot)) {
        clearTimeout(timer);
        unsubscribe();
        resolve(snapshot);
      }
    });
  });
}

afterEach(async () => {
  while (activeDisposers.length > 0) {
    const dispose = activeDisposers.pop()!;
    await dispose();
  }
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop()!;
    await NodeFS.rm(dir, { recursive: true, force: true });
  }
});

describe("Thread inspection detail, external artifact launcher, and configurable diff launcher", () => {
  const subjectKey: SubjectKey = {
    environmentId: "env-local",
    kind: "agent-thread",
    providerId: "codex",
    providerInstanceId: "codex-main",
    nativeId: "thread-inspect-1",
  };

  it("fetches full multi-line commands, diffs, and workspace-relative artifacts on demand with secret redaction and zero disk writes", async () => {
    const dir = await makeTempDir("tomigarchy-detail-privacy-");
    const stateFile = Path.join(dir, "companion.json");
    const snapshotFile = Path.join(dir, "snapshot.json");

    const companion = createCompanion({ stateFile, snapshotFile });
    activeDisposers.push(() => companion.dispose());

    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: subjectKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-1",
          attention: [
            {
              requestId: "req-cmd-1",
              kind: "approval",
              turnId: "turn-1",
              live: true,
              operation: "command",
              summary: "Run deployment script",
              prompt: "Approve command?",
            },
          ],
          capabilities: ["prompt", "approve", "stop"],
          title: "Inspectable thread",
          workspaceLabel: "tomigarchy",
        },
      ],
    });

    const rawDetail: ThreadInspectionDetail = {
      subjectId: formatSubjectKey(subjectKey),
      kind: "attention_request",
      requestId: "req-cmd-1",
      turnId: "turn-1",
      summary: "Run curl with Authorization: Bearer super-secret-jwt-value\nsecond line",
      prompt: "Execute multi-line command?\nToken: sk-proj-secretvalue9876543210",
      command: [
        "set -euo pipefail",
        "export GITHUB_TOKEN=ghp_1234567890abcdefghij123456",
        "curl -H 'Authorization: Bearer top-secret-bearer-token' https://example.com/api",
        "echo 'line four of full unredacted-length command'",
      ].join("\n"),
      output: "password=supersecretpass\nBuild finished cleanly",
      diff: [
        "diff --git a/src/app.ts b/src/app.ts",
        "--- a/src/app.ts",
        "+++ b/src/app.ts",
        "@@ -1,2 +1,3 @@",
        "-const key = 'old';",
        "+const api_key = 'sk-ant-live-secret9999999999';",
        "+console.log('updated');",
      ].join("\n"),
      artifacts: [
        { path: "src/app.ts", operation: "update", additions: 2, deletions: 1 },
        { path: "./docs/design.md", operation: "create" },
        { path: "../outside-secret.txt", operation: "update" },
        { path: "/etc/passwd", operation: "view" },
      ],
    };

    companion.registerSourceHandlers("t3-engine", {
      getDetail: async () => rawDetail,
    });

    const detail = await companion.getDetail({
      subjectKey,
      requestId: "req-cmd-1",
    });

    expect(detail.subjectId).toBe(formatSubjectKey(subjectKey));
    expect(detail.kind).toBe("attention_request");
    // Summary stays single-line and redacted
    expect(detail.summary).not.toContain("\n");
    expect(detail.summary).not.toContain("super-secret-jwt-value");
    expect(detail.summary).toContain("[REDACTED]");

    // Full multi-line command, diff, prompt, and output preserve newlines & length while redacting secrets
    expect(detail.prompt).toContain("Execute multi-line command?\n");
    expect(detail.prompt).not.toContain("sk-proj-secretvalue9876543210");
    expect(detail.prompt).toContain("[REDACTED]");

    expect(detail.command).toContain("set -euo pipefail\n");
    expect(detail.command).toContain("line four of full unredacted-length command");
    expect(detail.command).not.toContain("ghp_1234567890abcdefghij123456");
    expect(detail.command).not.toContain("top-secret-bearer-token");

    expect(detail.output).toContain("Build finished cleanly");
    expect(detail.output).not.toContain("supersecretpass");

    expect(detail.diff).toContain("diff --git a/src/app.ts b/src/app.ts");
    expect(detail.diff).toContain("+console.log('updated');");
    expect(detail.diff).not.toContain("sk-ant-live-secret9999999999");

    // Unsafe traversal and absolute paths are stripped; relative paths normalized
    expect(detail.artifacts).toEqual([
      { path: "src/app.ts", operation: "update", additions: 2, deletions: 1 },
      { path: "docs/design.md", operation: "create" },
    ]);

    // On-disk snapshot and state files MUST NEVER contain raw diffs, commands, or outputs
    const diskSnapshot = FS.readFileSync(snapshotFile, "utf8");
    const diskState = FS.readFileSync(stateFile, "utf8");
    for (const sensitive of [
      "set -euo pipefail",
      "diff --git",
      "line four of full unredacted-length command",
      "Build finished cleanly",
      "super-secret-jwt-value",
    ]) {
      expect(diskSnapshot).not.toContain(sensitive);
      expect(diskState).not.toContain(sensitive);
    }
    // No extra files written into dir beyond companion.json and snapshot.json
    expect(FS.readdirSync(dir).sort()).toEqual(["companion.json", "snapshot.json"]);
  });

  it("opens real workspace artifacts via the desktop default opener without temp files and blocks path escape", async () => {
    const dir = await makeTempDir("tomigarchy-artifact-open-");
    const workspaceDir = Path.join(dir, "workspace");
    const outsideDir = Path.join(dir, "outside");
    await NodeFS.mkdir(Path.join(workspaceDir, "src"), { recursive: true });
    await NodeFS.mkdir(outsideDir, { recursive: true });

    const realArtifact = Path.join(workspaceDir, "src", "report.png");
    const outsideFile = Path.join(outsideDir, "secret.txt");
    await NodeFS.writeFile(realArtifact, "png-bytes");
    await NodeFS.writeFile(outsideFile, "secret");
    await NodeFS.symlink(outsideFile, Path.join(workspaceDir, "src", "escape-link.txt"));

    const opened: Array<{ filePath: string; workspaceDir: string }> = [];
    const companion = createCompanion({
      launchers: {
        openArtifact: (filePath, cwd) => {
          opened.push({ filePath, workspaceDir: cwd });
        },
      },
    });
    activeDisposers.push(() => companion.dispose());

    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: subjectKey,
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          capabilities: ["prompt"],
          title: "Artifact thread",
          workspaceLabel: "workspace",
        },
      ],
    });
    companion.registerSourceHandlers("t3-engine", {
      resolveWorkspaceDir: async () => workspaceDir,
    });

    const result = await companion.openArtifact({
      subjectKey,
      path: "src/report.png",
    });

    const expectedRealWorkspace = FS.realpathSync(workspaceDir);
    const expectedRealArtifact = FS.realpathSync(realArtifact);
    expect(result).toEqual({
      subjectId: formatSubjectKey(subjectKey),
      path: "src/report.png",
      resolvedPath: expectedRealArtifact,
    });
    expect(opened).toEqual([
      { filePath: expectedRealArtifact, workspaceDir: expectedRealWorkspace },
    ]);

    // Reject path traversal, absolute paths, symlink escapes, URLs, and missing files
    await expect(
      companion.openArtifact({ subjectKey, path: "../outside/secret.txt" }),
    ).rejects.toMatchObject({ code: "capability_unavailable" });
    await expect(
      companion.openArtifact({ subjectKey, path: outsideFile }),
    ).rejects.toMatchObject({ code: "capability_unavailable" });
    await expect(
      companion.openArtifact({ subjectKey, path: "src/escape-link.txt" }),
    ).rejects.toMatchObject({ code: "capability_unavailable" });
    await expect(
      companion.openArtifact({ subjectKey, path: "file:///etc/passwd" }),
    ).rejects.toMatchObject({ code: "capability_unavailable" });
    await expect(
      companion.openArtifact({ subjectKey, path: "src/does-not-exist.ts" }),
    ).rejects.toMatchObject({ code: "capability_unavailable" });
  });

  it("reads optional diffCommand from user config, launches directly in workspace when configured, and rejects when unconfigured", async () => {
    const dir = await makeTempDir("tomigarchy-diff-launch-");
    const workspaceDir = Path.join(dir, "workspace");
    const userSettingsFile = Path.join(dir, "settings.json");
    const companionSettingsFile = Path.join(dir, "companion-settings.json");
    const snapshotFile = Path.join(dir, "snapshot.json");
    await NodeFS.mkdir(workspaceDir, { recursive: true });

    const launchedDiffs: Array<{ command: DiffCommandSpec; workspaceDir: string }> = [];
    const companion = createCompanion({
      settingsFile: companionSettingsFile,
      userSettingsFile,
      snapshotFile,
      launchers: {
        openDiff: (command, cwd) => {
          launchedDiffs.push({ command, workspaceDir: cwd });
        },
      },
    });
    activeDisposers.push(() => companion.dispose());

    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: subjectKey,
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          capabilities: ["prompt"],
          title: "Diff thread",
          workspaceLabel: "workspace",
        },
      ],
    });
    companion.registerSourceHandlers("t3-engine", {
      resolveWorkspaceDir: async () => workspaceDir,
    });

    // Unconfigured: openDiff fails cleanly and snapshot has no diffCommand leak
    await expect(companion.openDiff({ subjectKey })).rejects.toMatchObject({
      code: "capability_unavailable",
    });

    // Configured via user settings.json (read dynamically without restart)
    await NodeFS.writeFile(
      userSettingsFile,
      JSON.stringify({ avatarPack: "starter", diffCommand: "meld ." }),
      "utf8",
    );
    const diffRes1 = await companion.openDiff({ subjectKey });
    expect(diffRes1).toEqual({
      subjectId: formatSubjectKey(subjectKey),
      workspaceDir: FS.realpathSync(workspaceDir),
    });
    expect(launchedDiffs).toEqual([
      { command: "meld .", workspaceDir: FS.realpathSync(workspaceDir) },
    ]);

    // Array diffCommand in settings.json works and never leaks to snapshot.json
    await NodeFS.writeFile(
      userSettingsFile,
      JSON.stringify({
        avatarPack: "starter",
        diffCommand: ["kitty", "-e", "lazygit", "--token=sk-proj-1234567890abcdef"],
      }),
      "utf8",
    );
    await companion.openDiff({ subjectKey });
    expect(launchedDiffs).toHaveLength(2);
    expect(launchedDiffs[1]).toEqual({
      command: ["kitty", "-e", "lazygit", "--token=sk-proj-1234567890abcdef"],
      workspaceDir: FS.realpathSync(workspaceDir),
    });
    const diskSnapshot = FS.readFileSync(snapshotFile, "utf8");
    expect(diskSnapshot).not.toContain("lazygit");
    expect(diskSnapshot).not.toContain("sk-proj-1234567890abcdef");
    expect(diskSnapshot).not.toContain("diffCommand");

    // Removing diffCommand from settings.json immediately disables openDiff
    await NodeFS.writeFile(
      userSettingsFile,
      JSON.stringify({ avatarPack: "starter" }),
      "utf8",
    );
    await expect(companion.openDiff({ subjectKey })).rejects.toMatchObject({
      code: "capability_unavailable",
    });
  });

  it("serves getDetail, openArtifact, and openDiff over the daemon Unix socket with real workspace execution", async () => {
    const dir = await makeTempDir("tomigarchy-inspect-socket-");
    const sockDir = await NodeFS.mkdtemp("/tmp/tg-insp-");
    tempDirs.push(sockDir);
    const socketPath = Path.join(sockDir, "c.sock");
    const workspaceDir = Path.join(dir, "workspace");
    const snapshotFile = Path.join(dir, "snapshot.json");
    const settingsFile = Path.join(dir, "companion-settings.json");
    const userSettingsFile = Path.join(dir, "settings.json");
    const markerDir = Path.join(dir, "markers");
    await NodeFS.mkdir(Path.join(workspaceDir, "docs"), { recursive: true });
    await NodeFS.mkdir(markerDir, { recursive: true });

    const realDoc = Path.join(workspaceDir, "docs", "notes.md");
    await NodeFS.writeFile(realDoc, "# Hello\n");

    const openerLog = Path.join(markerDir, "opener.log");
    const diffLog = Path.join(markerDir, "diff.log");
    const fakeOpener = Path.join(markerDir, "fake-opener.sh");
    await NodeFS.writeFile(
      fakeOpener,
      `#!/bin/sh\nprintf '%s|%s\\n' "$PWD" "$1" > "${openerLog}"\n`,
      { mode: 0o755 },
    );

    const prevOpener = process.env.TOMIGARCHY_ARTIFACT_OPENER;
    process.env.TOMIGARCHY_ARTIFACT_OPENER = fakeOpener;
    activeDisposers.push(async () => {
      if (prevOpener === undefined) {
        delete process.env.TOMIGARCHY_ARTIFACT_OPENER;
      } else {
        process.env.TOMIGARCHY_ARTIFACT_OPENER = prevOpener;
      }
    });

    const companion = createCompanion({
      snapshotFile,
      settingsFile,
      userSettingsFile,
    });
    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: subjectKey,
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          capabilities: ["prompt"],
          title: "Socket inspect thread",
          workspaceLabel: "workspace",
        },
      ],
    });
    companion.registerSourceHandlers("t3-engine", {
      getDetail: async ({ itemId, requestId, turnId }) => ({
        subjectId: formatSubjectKey(subjectKey),
        kind: requestId ? "attention_request" : "file_change",
        ...(itemId ? { itemId } : {}),
        ...(requestId ? { requestId } : {}),
        ...(turnId ? { turnId } : {}),
        summary: "Edited docs/notes.md",
        command: "git status\nAuthorization: Bearer socket-secret-999",
        diff: "--- a/docs/notes.md\n+++ b/docs/notes.md\n@@ -1 +1,2 @@\n # Hello\n+World",
        artifacts: [{ path: "docs/notes.md", operation: "update" }],
      }),
      resolveWorkspaceDir: async () => workspaceDir,
    });

    const server: Net.Server = createDaemonSocketServer(companion);
    await new Promise<void>((resolve, reject) => {
      server.once("error", reject);
      server.listen(socketPath, resolve);
    });
    activeDisposers.push(
      () =>
        new Promise<void>((resolve) => {
          server.close(() => resolve());
        }).then(() => companion.dispose()),
    );

    // 1. getDetail returns redacted full command, diff, and artifacts over socket
    const detailResp = await sendSocketCommand(socketPath, {
      command: "getDetail",
      subjectId: formatSubjectKey(subjectKey),
      itemId: "item-fc-1",
    });
    expect(detailResp.ok).toBe(true);
    const detail = detailResp.detail as ThreadInspectionDetail;
    expect(detail.itemId).toBe("item-fc-1");
    expect(detail.command).toContain("git status\n");
    expect(detail.command).not.toContain("socket-secret-999");
    expect(detail.diff).toContain("+World");
    expect(detail.artifacts).toEqual([{ path: "docs/notes.md", operation: "update" }]);

    // 2. openArtifact spawns the desktop opener directly against the real workspace file
    const openArtResp = await sendSocketCommand(socketPath, {
      command: "openArtifact",
      subjectId: formatSubjectKey(subjectKey),
      path: "docs/notes.md",
    });
    expect(openArtResp.ok).toBe(true);
    for (let i = 0; i < 40 && !FS.existsSync(openerLog); i += 1) {
      await new Promise((r) => setTimeout(r, 25));
    }
    expect(FS.existsSync(openerLog)).toBe(true);
    const [openerCwd, openedArg] = FS.readFileSync(openerLog, "utf8").trim().split("|");
    expect(openerCwd).toBe(FS.realpathSync(workspaceDir));
    expect(openedArg).toBe(FS.realpathSync(realDoc));

    // 3. openDiff fails cleanly when unconfigured
    const unconfDiffResp = await sendSocketCommand(socketPath, {
      command: "openDiff",
      subjectId: formatSubjectKey(subjectKey),
    });
    expect(unconfDiffResp.ok).toBe(false);

    // 4. Configure diffCommand in user settings.json -> openDiff runs inside workspaceDir
    await NodeFS.writeFile(
      userSettingsFile,
      JSON.stringify({ diffCommand: `printf '%s\\n' "$PWD" > "${diffLog}"` }),
      "utf8",
    );

    const openDiffResp = await sendSocketCommand(socketPath, {
      command: "openDiff",
      subjectId: formatSubjectKey(subjectKey),
    });
    expect(openDiffResp.ok).toBe(true);
    for (let i = 0; i < 40 && !FS.existsSync(diffLog); i += 1) {
      await new Promise((r) => setTimeout(r, 25));
    }
    expect(FS.existsSync(diffLog)).toBe(true);
    expect(FS.readFileSync(diffLog, "utf8").trim()).toBe(FS.realpathSync(workspaceDir));

    // Removing diffCommand from settings.json immediately disables openDiff
    await NodeFS.writeFile(userSettingsFile, JSON.stringify({}), "utf8");
    const removedDiffResp = await sendSocketCommand(socketPath, {
      command: "openDiff",
      subjectId: formatSubjectKey(subjectKey),
    });
    expect(removedDiffResp.ok).toBe(false);

    // Non-existent binary in diffCommand or artifact opener returns an error instead of silently succeeding
    await NodeFS.writeFile(
      userSettingsFile,
      JSON.stringify({ diffCommand: ["/nonexistent-tomigarchy-diff-binary-xyz"] }),
      "utf8",
    );
    const badDiffResp = await sendSocketCommand(socketPath, {
      command: "openDiff",
      subjectId: formatSubjectKey(subjectKey),
    });
    expect(badDiffResp.ok).toBe(false);

    process.env.TOMIGARCHY_ARTIFACT_OPENER = "/nonexistent-tomigarchy-opener-xyz";
    const badOpenerResp = await sendSocketCommand(socketPath, {
      command: "openArtifact",
      subjectId: formatSubjectKey(subjectKey),
      path: "docs/notes.md",
    });
    expect(badOpenerResp.ok).toBe(false);
    process.env.TOMIGARCHY_ARTIFACT_OPENER = fakeOpener;

    // Verify zero raw diffs or commands leaked to snapshot.json and zero temp files added to workspace
    const diskSnapshot = FS.readFileSync(snapshotFile, "utf8");
    expect(diskSnapshot).not.toContain("+World");
    expect(diskSnapshot).not.toContain("git status");
    expect(FS.readdirSync(workspaceDir)).toEqual(["docs"]);
    expect(FS.readdirSync(Path.join(workspaceDir, "docs"))).toEqual(["notes.md"]);
  });

  it("inspects full approval commands, turn checkpoints, and diffs without leaking earlier checkpoints or writing diffs to disk against a live headless T3 engine", async () => {
    const root = await makeTempDir("tomigarchy-live-inspect-");
    const homeDir = Path.join(root, "home");
    const workspaceDir = Path.join(root, "workspace");
    const binDir = Path.join(root, "bin");
    const companionSettingsFile = Path.join(
      homeDir,
      ".config",
      "tomigarchy",
      "companion-settings.json",
    );
    const snapshotFile = Path.join(root, "snapshot.json");
    await NodeFS.mkdir(homeDir, { recursive: true });
    await NodeFS.mkdir(Path.join(workspaceDir, "src"), { recursive: true });
    await NodeFS.mkdir(binDir, { recursive: true });

    const realFilePath = Path.join(workspaceDir, "src", "feature.ts");
    await NodeFS.writeFile(realFilePath, "export const v = 1;\n", "utf8");
    const gitOpts = { cwd: workspaceDir, stdio: "ignore" as const };
    ChildProcess.execFileSync("git", ["init", "-q"], gitOpts);
    ChildProcess.execFileSync("git", ["config", "user.email", "test@tomigarchy.local"], gitOpts);
    ChildProcess.execFileSync("git", ["config", "user.name", "Tomigarchy Test"], gitOpts);
    ChildProcess.execFileSync("git", ["add", "src/feature.ts"], gitOpts);
    ChildProcess.execFileSync("git", ["commit", "-q", "-m", "initial"], gitOpts);

    const mockCodexPath = Path.join(binDir, "codex");
    const mockCodexScript = `#!${process.execPath}
const fs = require("node:fs");
const readline = require("node:readline");
const args = process.argv.slice(2);
if (args[0] === "--version") { process.stdout.write("codex-cli 0.166.0\\n"); process.exit(0); }
if (args.includes("--help")) { process.stdout.write("Usage: codex app-server\\n"); process.exit(0); }
const write = (msg) => process.stdout.write(JSON.stringify(msg) + "\\n");
let activeThreadId = "codex-inspect-thread-1";
let turnCount = 0;
const rl = readline.createInterface({ input: process.stdin });
rl.on("line", (line) => {
  let msg;
  try { msg = JSON.parse(line); } catch { return; }
  const { id, method, params } = msg;
  if (method === "initialize") {
    write({ id, result: { userAgent: "tomigarchy-mock/0.166.0", codexHome: "/tmp", platformFamily: "unix", platformOs: "linux" } });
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
    const turnId = "mock-turn-inspect-" + turnCount;
    const turn = { id: turnId, items: [], itemsView: "notLoaded", status: "inProgress", error: null, startedAt: 1785898342, completedAt: null, durationMs: null };
    write({ id, result: { turn: { ...turn, startedAt: null } } });
    write({ jsonrpc: "2.0", method: "thread/status/changed", params: { threadId: activeThreadId, status: { type: "active", activeFlags: [] } } });
    write({ jsonrpc: "2.0", method: "turn/started", params: { threadId: activeThreadId, turn } });

    if (turnCount === 1) {
      // Turn 1: modify real git file, emit fileChange with secret + out-of-workspace path, then complete so T3 captures Checkpoint 1
      fs.writeFileSync(${JSON.stringify(realFilePath)}, "export const v = 2;\\n", "utf8");
      write({
        jsonrpc: "2.0",
        method: "item/completed",
        params: {
          threadId: activeThreadId,
          turnId,
          completedAtMs: Date.now(),
          item: {
            type: "fileChange",
            id: "fc-live-1",
            status: "completed",
            changes: [
              {
                path: ${JSON.stringify(realFilePath)},
                kind: { type: "update" },
                diff: "--- a/src/feature.ts\\n+++ b/src/feature.ts\\n@@ -1 +1,2 @@\\n-export const v = 1;\\n+export const v = 2;\\n+// key=sk-proj-liveinspectsecret123456"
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
          item: { type: "agentMessage", id: "msg-live-1", text: "Updated feature v2." }
        }
      });
      write({ jsonrpc: "2.0", method: "turn/completed", params: { threadId: activeThreadId, turn: { ...turn, status: "completed", completedAt: 1785898343, durationMs: 100 } } });
      write({ jsonrpc: "2.0", method: "thread/status/changed", params: { threadId: activeThreadId, status: { type: "idle" } } });
      return;
    }

    // Turn 2 (active, uncheckpointed): emit an uncheckpointed fileChange (no inline diff) + pending command approval with secret
    write({
      jsonrpc: "2.0",
      method: "item/completed",
      params: {
        threadId: activeThreadId,
        turnId,
        completedAtMs: Date.now(),
        item: {
          type: "fileChange",
          id: "fc-live-2",
          status: "completed",
          changes: [
            {
              path: ${JSON.stringify(Path.join(workspaceDir, "src", "pending.ts"))},
              kind: { type: "update" },
              diff: ""
            }
          ]
        }
      }
    });
    write({
      jsonrpc: "2.0",
      id: "srv-req-1",
      method: "item/commandExecution/requestApproval",
      params: {
        threadId: activeThreadId,
        turnId,
        itemId: "cmd-live-1",
        approvalId: "appr-live-1",
        startedAtMs: Date.now(),
        command: "set -e\\necho 'Deploying feature'\\ncurl -H 'Authorization: Bearer live-approval-secret-777' https://api.example.com"
      }
    });
    return;
  }
  if (id !== undefined) write({ id, result: {} });
});
`;
    await NodeFS.writeFile(mockCodexPath, mockCodexScript, { mode: 0o755 });

    const openedArtifacts: Array<{ filePath: string; workspaceDir: string }> = [];
    const launchedDiffs: Array<{ command: DiffCommandSpec; workspaceDir: string }> = [];

    const runtime = await startCompanionRuntime({
      companionOptions: {
        snapshotFile,
        launchers: {
          openArtifact: (filePath, cwd) => {
            openedArtifacts.push({ filePath, workspaceDir: cwd });
          },
          openDiff: (command, cwd) => {
            launchedDiffs.push({ command, workspaceDir: cwd });
          },
        },
      },
      engine: {
        mode: "managed-headless",
        homeDir,
        cwd: workspaceDir,
        env: { PATH: `${binDir}:${process.env.PATH ?? ""}` },
      },
    });
    activeDisposers.push(() => runtime.dispose());

    await waitForSnapshot(runtime, (s) => s.engine.connected && Boolean(s.engine.environmentId));
    const codexHomeDir = Path.join(homeDir, ".codex");
    await NodeFS.mkdir(codexHomeDir, { recursive: true });
    await runtime.companion.dispatch({
      type: "configureProvider",
      providerId: "codex",
      setupMode: "existing",
      binaryPath: mockCodexPath,
      homePath: codexHomeDir,
    });

    // Turn 1: runs to completion and produces a real git checkpoint
    const started = await runtime.companion.dispatch({
      type: "start",
      providerId: "codex",
      cwd: workspaceDir,
      prompt: "Update feature to v2",
      title: "Live inspection thread",
    });
    if (started.type !== "started") throw new Error("Expected started result");
    const key = started.subjectKey;

    await waitForSnapshot(
      runtime,
      (s) =>
        s.subjects.some(
          (subj) =>
            subj.key.nativeId === key.nativeId &&
            subj.execution === "idle" &&
            subj.unreadOutcome !== undefined,
        ),
      15_000,
    );

    // Turn 2: active, uncheckpointed turn that blocks on command approval
    await runtime.companion.dispatch({
      type: "prompt",
      subjectKey: key,
      text: "Deploy feature",
    });

    const attnSnapshot = await waitForSnapshot(
      runtime,
      (s) =>
        s.subjects.some(
          (subj) =>
            subj.key.nativeId === key.nativeId &&
            subj.attention.some((a) => a.live && a.kind === "approval"),
        ),
      15_000,
    );
    const liveSubject = attnSnapshot.subjects.find((subj) => subj.key.nativeId === key.nativeId)!;
    const liveApproval = liveSubject.attention.find((a) => a.live && a.kind === "approval")!;

    // History returns compact 1-line entries with hasDetail & workspace-relative artifacts (out-of-workspace /etc/shadow excluded)
    const history = await runtime.companion.getHistory({ subjectKey: key });
    const turn1FileEntry = history.entries.find(
      (e) =>
        e.kind === "tool_activity" &&
        e.toolType === "file_change" &&
        e.artifacts?.some((a) => a.path === "src/feature.ts"),
    );
    const turn2FileEntry = history.entries.find(
      (e) =>
        e.kind === "tool_activity" &&
        e.toolType === "file_change" &&
        e.artifacts?.some((a) => a.path === "src/pending.ts"),
    );
    expect(turn1FileEntry).toBeDefined();
    expect(turn1FileEntry!.hasDetail).toBe(true);
    expect(turn1FileEntry!.artifacts).toEqual([{ path: "src/feature.ts", operation: "update" }]);
    expect(turn2FileEntry).toBeDefined();

    // Expand approval request on demand -> full multi-line command with secret redacted, and NO fallback to Turn 1's checkpoint diff
    const approvalDetail = await runtime.companion.getDetail({
      subjectKey: key,
      requestId: liveApproval.requestId,
    });
    expect(approvalDetail.kind).toBe("attention_request");
    expect(approvalDetail.command).toContain("echo 'Deploying feature'");
    expect(approvalDetail.command).toContain("\n");
    expect(approvalDetail.command).not.toContain("live-approval-secret-777");
    expect(approvalDetail.command).toContain("[REDACTED]");
    expect(approvalDetail.diff).toBeUndefined();

    // Active uncheckpointed Turn 2 file-change item (no inline diff) MUST NOT fall back to Turn 1's checkpoint diff
    const turn2FileDetail = await runtime.companion.getDetail({
      subjectKey: key,
      itemId: turn2FileEntry!.id,
      ...(turn2FileEntry!.turnId ? { turnId: turn2FileEntry!.turnId } : {}),
    });
    expect(turn2FileDetail.kind).toBe("file_change");
    expect(turn2FileDetail.diff).toBeUndefined();

    // Active uncheckpointed Turn 2 summary MUST NOT include Turn 1's checkpoint diff
    expect(turn1FileEntry!.turnId).toBeTruthy();
    expect(turn2FileEntry!.turnId).toBeTruthy();
    expect(turn2FileEntry!.turnId).not.toBe(turn1FileEntry!.turnId);
    const turn2Detail = await runtime.companion.getDetail({
      subjectKey: key,
      turnId: turn2FileEntry!.turnId!,
    });
    expect(turn2Detail.diff ?? "").not.toContain("export const v = 2;");

    // Completed checkpointed Turn 1 DOES resolve its checkpoint/turn diff
    const turn1Detail = await runtime.companion.getDetail({
      subjectKey: key,
      turnId: turn1FileEntry!.turnId!,
    });
    expect(turn1Detail.diff).toContain("export const v = 2;");

    // Thread-wide inspection resolves full thread diff from checkpoints
    const fullThreadDetail = await runtime.companion.getDetail({ subjectKey: key });
    expect(fullThreadDetail.diff).toContain("export const v = 2;");

    // Expand Turn 1 file change item on demand -> full multi-line diff with secret redacted & /etc/shadow excluded
    const fileDetail = await runtime.companion.getDetail({
      subjectKey: key,
      itemId: turn1FileEntry!.id,
    });
    expect(fileDetail.kind).toBe("file_change");
    expect(fileDetail.diff).toContain("+++ b/src/feature.ts");
    expect(fileDetail.diff).toContain("+export const v = 2;");
    expect(fileDetail.diff).not.toContain("sk-proj-liveinspectsecret123456");
    expect(fileDetail.diff).toContain("[REDACTED]");
    expect(fileDetail.artifacts).toEqual([{ path: "src/feature.ts", operation: "update" }]);

    // Open artifact opens the real file inside workspaceDir
    await runtime.companion.openArtifact({ subjectKey: key, path: "src/feature.ts" });
    expect(openedArtifacts).toEqual([
      {
        filePath: FS.realpathSync(realFilePath),
        workspaceDir: FS.realpathSync(workspaceDir),
      },
    ]);

    // External diff rejects while unconfigured, launches inside workspaceDir once configured in companion-settings.json
    // (kept separate from T3 Engine's schema-enforced settings.json and preserved across setDefaultProviderInstance)
    await expect(runtime.companion.openDiff({ subjectKey: key })).rejects.toMatchObject({
      code: "capability_unavailable",
    });
    await NodeFS.mkdir(Path.dirname(companionSettingsFile), { recursive: true });
    await NodeFS.writeFile(
      companionSettingsFile,
      JSON.stringify({ diffCommand: "git difftool" }),
      "utf8",
    );
    await runtime.companion.dispatch({
      type: "setDefaultProviderInstance",
      providerInstanceId: "codex",
    });
    await runtime.companion.openDiff({ subjectKey: key });
    expect(launchedDiffs).toEqual([
      { command: "git difftool", workspaceDir: FS.realpathSync(workspaceDir) },
    ]);

    // On-disk snapshot and companion state NEVER contain raw diffs or multi-line commands
    const diskSnapshot = await NodeFS.readFile(snapshotFile, "utf8");
    const diskState = await NodeFS.readFile(
      Path.join(homeDir, ".local", "state", "tomigarchy", "companion.json"),
      "utf8",
    );
    for (const sensitive of [
      "+++ b/src/feature.ts",
      "Deploying feature",
      "live-approval-secret-777",
      "sk-proj-liveinspectsecret123456",
    ]) {
      expect(diskSnapshot).not.toContain(sensitive);
      expect(diskState).not.toContain(sensitive);
    }
  }, 45_000);
});
