import * as FS from "node:fs";
import * as Net from "node:net";
import * as NodeFS from "node:fs/promises";
import * as OS from "node:os";
import * as Path from "node:path";
import { afterEach, describe, expect, it } from "vite-plus/test";

import {
  createCompanion,
  createDaemonSocketServer,
  extractThreadInspectionDetail,
  formatSubjectKey,
  mapTurnItemsToHistoryEntries,
  resolveCheckpointDiffQuery,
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

  it("extracts linked approval commands, file diffs, and workspace-relative artifacts from T3 turn items", () => {
    const workspaceDir = "/home/user/project";
    const items = [
      {
        id: "item-cmd-1",
        type: "command_execution",
        runId: "run-1",
        nativeItemRef: { driver: "codex", nativeId: "native-cmd-1", strength: "strong" },
        input: "npm run build\ncurl -H 'Authorization: Bearer secret-abc-123' https://api.local",
        output: "Compiled 4 files",
        status: "waiting",
      },
      {
        id: "item-appr-1",
        type: "approval_request",
        runId: "run-1",
        requestId: "req-appr-1",
        requestKind: "command",
        nativeItemRef: { driver: "codex", nativeId: "native-cmd-1", strength: "strong" },
        prompt: "Approve build and curl command?",
        status: "waiting",
      },
      {
        id: "item-fc-1",
        type: "file_change",
        runId: "run-1",
        fileName: "/home/user/project/src/auth.ts",
        additions: 3,
        deletions: 1,
        diffStr: "--- a/src/auth.ts\n+++ b/src/auth.ts\n@@ -1 +1,2 @@\n+const token = 'sk-proj-secret1234567890';",
        changes: [
          { operation: "update", path: "/home/user/project/src/auth.ts" },
          { operation: "update", path: "/etc/shadow" },
        ],
        status: "completed",
      },
    ];

    const history = mapTurnItemsToHistoryEntries({
      items,
      pendingRequestId: "req-appr-1",
      workspaceDir,
    });
    expect(history).toHaveLength(3);
    expect(history[0]!.hasDetail).toBe(true);
    expect(history[1]!.hasDetail).toBe(true);
    expect(history[2]!.hasDetail).toBe(true);
    expect(history[2]!.artifacts).toEqual([{ path: "src/auth.ts", operation: "update" }]);

    const apprDetail = extractThreadInspectionDetail({
      subjectId: formatSubjectKey(subjectKey),
      items,
      workspaceDir,
      requestId: "req-appr-1",
    });
    expect(apprDetail).not.toBeNull();
    expect(apprDetail!.kind).toBe("attention_request");
    expect(apprDetail!.command).toContain("npm run build\n");
    expect(apprDetail!.command).not.toContain("secret-abc-123");
    expect(apprDetail!.command).toContain("[REDACTED]");
    expect(apprDetail!.output).toBe("Compiled 4 files");

    const fcDetail = extractThreadInspectionDetail({
      subjectId: formatSubjectKey(subjectKey),
      items,
      workspaceDir,
      itemId: "item-fc-1",
    });
    expect(fcDetail).not.toBeNull();
    expect(fcDetail!.kind).toBe("file_change");
    expect(fcDetail!.diff).toContain("+++ b/src/auth.ts");
    expect(fcDetail!.diff).not.toContain("sk-proj-secret1234567890");
    expect(fcDetail!.artifacts).toEqual([{ path: "src/auth.ts", operation: "update" }]);
  });

  it("never falls back to an earlier turn checkpoint diff when inspecting an active uncheckpointed turn", () => {
    const checkpoints = [{ id: "cp-1", runId: "turn-1", appRunOrdinal: 1 }];
    const items = [
      { id: "item-fc-old", type: "file_change", runId: "turn-1", fileName: "src/old.ts" },
      { id: "item-fc-new", type: "file_change", runId: "turn-2", fileName: "src/new.ts" },
      {
        id: "item-appr-new",
        type: "approval_request",
        runId: "turn-2",
        requestId: "req-turn-2",
        requestKind: "file-change",
      },
      { id: "item-cp-1", type: "checkpoint", runId: "turn-1", checkpointId: "cp-1", files: [] },
    ];

    // Active uncheckpointed turn-2 must NOT return turn-1's checkpoint diff
    expect(
      resolveCheckpointDiffQuery({ checkpoints, items, turnId: "turn-2" }),
    ).toBeNull();
    expect(
      resolveCheckpointDiffQuery({ checkpoints, items, itemId: "item-fc-new", turnId: "turn-2" }),
    ).toBeNull();
    expect(
      resolveCheckpointDiffQuery({ checkpoints, items, requestId: "req-turn-2" }),
    ).toBeNull();

    // Matching checkpointed turn-1 and checkpoint item DO resolve to turn-1
    expect(
      resolveCheckpointDiffQuery({ checkpoints, items, turnId: "turn-1" }),
    ).toEqual({ kind: "turn", fromTurnCount: 0, toTurnCount: 1 });
    expect(
      resolveCheckpointDiffQuery({ checkpoints, items, itemId: "item-cp-1" }),
    ).toEqual({ kind: "turn", fromTurnCount: 0, toTurnCount: 1 });

    // Thread-wide query (no target filters) resolves to full thread diff
    expect(resolveCheckpointDiffQuery({ checkpoints, items })).toEqual({
      kind: "full",
      toTurnCount: 1,
    });
  });

  it("inspects full approval commands and diffs and launches artifacts/diffs against a live headless T3 engine without writing diffs to disk", async () => {
    const root = await makeTempDir("tomigarchy-live-inspect-");
    const homeDir = Path.join(root, "home");
    const workspaceDir = Path.join(root, "workspace");
    const binDir = Path.join(root, "bin");
    const userSettingsFile = Path.join(root, "settings.json");
    const snapshotFile = Path.join(root, "snapshot.json");
    await NodeFS.mkdir(homeDir, { recursive: true });
    await NodeFS.mkdir(Path.join(workspaceDir, "src"), { recursive: true });
    await NodeFS.mkdir(binDir, { recursive: true });

    const realFilePath = Path.join(workspaceDir, "src", "feature.ts");
    await NodeFS.writeFile(realFilePath, "export const v = 2;\n", "utf8");

    const mockCodexPath = Path.join(binDir, "codex");
    const mockCodexScript = `#!${process.execPath}
const readline = require("node:readline");
const args = process.argv.slice(2);
if (args[0] === "--version") { process.stdout.write("codex-cli 0.166.0\\n"); process.exit(0); }
if (args.includes("--help")) { process.stdout.write("Usage: codex app-server\\n"); process.exit(0); }
const write = (msg) => process.stdout.write(JSON.stringify(msg) + "\\n");
let activeThreadId = "codex-inspect-thread-1";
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
    const turnId = "mock-turn-inspect-1";
    const turn = { id: turnId, items: [], itemsView: "notLoaded", status: "inProgress", error: null, startedAt: 1785898342, completedAt: null, durationMs: null };
    write({ id, result: { turn: { ...turn, startedAt: null } } });
    write({ jsonrpc: "2.0", method: "thread/status/changed", params: { threadId: activeThreadId, status: { type: "active", activeFlags: [] } } });
    write({ jsonrpc: "2.0", method: "turn/started", params: { threadId: activeThreadId, turn } });

    // Emit a completed fileChange item with multi-line diff and secret token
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
            }
          ]
        }
      }
    });

    // Request command execution approval with a multi-line secret-containing command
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
        userSettingsFile,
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

    const started = await runtime.companion.dispatch({
      type: "start",
      providerId: "codex",
      cwd: workspaceDir,
      prompt: "Update feature and deploy",
      title: "Live inspection thread",
    });
    if (started.type !== "started") throw new Error("Expected started result");
    const key = started.subjectKey;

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

    // History returns compact 1-line entries with hasDetail & workspace-relative artifacts
    const history = await runtime.companion.getHistory({ subjectKey: key });
    const fileEntry = history.entries.find(
      (e) => e.kind === "tool_activity" && e.toolType === "file_change",
    );
    expect(fileEntry).toBeDefined();
    expect(fileEntry!.hasDetail).toBe(true);
    expect(fileEntry!.artifacts).toEqual([{ path: "src/feature.ts", operation: "update" }]);

    // Expand approval request on demand -> full multi-line command with secret redacted
    const approvalDetail = await runtime.companion.getDetail({
      subjectKey: key,
      requestId: liveApproval.requestId,
    });
    expect(approvalDetail.kind).toBe("attention_request");
    expect(approvalDetail.command).toContain("echo 'Deploying feature'");
    expect(approvalDetail.command).toContain("\n");
    expect(approvalDetail.command).not.toContain("live-approval-secret-777");
    expect(approvalDetail.command).toContain("[REDACTED]");

    // Expand file change item on demand -> full multi-line diff with secret redacted
    const fileDetail = await runtime.companion.getDetail({
      subjectKey: key,
      itemId: fileEntry!.id,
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

    // External diff rejects while unconfigured, launches inside workspaceDir once configured
    await expect(runtime.companion.openDiff({ subjectKey: key })).rejects.toMatchObject({
      code: "capability_unavailable",
    });
    await NodeFS.writeFile(
      userSettingsFile,
      JSON.stringify({ diffCommand: "git difftool" }),
      "utf8",
    );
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
