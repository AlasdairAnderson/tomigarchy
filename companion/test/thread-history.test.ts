import * as FS from "node:fs";
import * as NodeFS from "node:fs/promises";
import * as Net from "node:net";
import * as OS from "node:os";
import * as Path from "node:path";
import { afterEach, describe, expect, it } from "vite-plus/test";

import {
  CompanionCommandError,
  createCompanion,
  createDaemonSocketServer,
  decodeGetHistoryRequest,
  formatSubjectKey,
  mapTurnItemsToHistoryEntries,
  sendSocketCommand,
  startCompanionRuntime,
  type CompanionRuntime,
  type CompanionSnapshot,
  type SubjectKey,
  type ThreadHistoryPage,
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

describe("Thread history domain, privacy redaction, pagination, and daemon socket query", () => {
  const subjectKey: SubjectKey = {
    environmentId: "env-local",
    kind: "agent-thread",
    providerId: "codex",
    providerInstanceId: "codex-main",
    nativeId: "thread-history-1",
  };

  it("redacts secrets across multi-line markdown and single-line summaries without persisting transcripts to disk", async () => {
    const dir = await makeTempDir("tomigarchy-history-privacy-");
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
          execution: "idle",
          attention: [],
          capabilities: ["prompt"],
          title: "Refactor auth helper",
          workspaceLabel: "tomigarchy",
        },
      ],
    });

    const pages: Record<string, ThreadHistoryPage> = {
      initial: {
        subjectId: formatSubjectKey(subjectKey),
        nextCursor: "cursor-page-2",
        hasMore: true,
        entries: [
          {
            id: "msg-user-2",
            kind: "user_message",
            turnId: "turn-2",
            markdown: "Check config:\n\n```sh\nexport API_KEY=sk-proj-secretvalue123456\n```",
            summary: "Check config: password=mysecretpass",
          },
          {
            id: "tool-1",
            kind: "tool_activity",
            turnId: "turn-2",
            toolType: "command",
            status: "completed",
            summary: "Ran: curl -H 'Authorization: Bearer secret-jwt-token-abc'\nline two details",
          },
          {
            id: "msg-assistant-2",
            kind: "assistant_message",
            turnId: "turn-2",
            markdown: "## Result\n\n- Found token ghp_1234567890abcdefghij123456\n- Fixed handler",
            summary: "## Result Found token",
          },
          {
            id: "attn-1",
            kind: "attention_request",
            turnId: "turn-2",
            summary: "Approval: Bearer supersecretvalue123",
            attention: {
              requestId: "req-approve-1",
              kind: "approval",
              turnId: "turn-2",
              live: true,
              operation: "command",
              prompt: "Run curl with Authorization: Bearer supersecretvalue123?\nsecond line",
              summary: "Approval needed",
              choices: [
                { id: "accept", label: "Approve" },
                { id: "decline", label: "Deny" },
              ],
            },
          },
        ],
      },
      "cursor-page-2": {
        subjectId: formatSubjectKey(subjectKey),
        nextCursor: null,
        hasMore: false,
        entries: [
          {
            id: "msg-user-1",
            kind: "user_message",
            turnId: "turn-1",
            markdown: "Older prompt",
            summary: "Older prompt",
          },
        ],
      },
    };

    companion.registerSourceHandlers("t3-engine", {
      getHistory: async ({ cursor }) => pages[cursor ?? "initial"]!,
    });

    const page1 = await companion.getHistory({ subjectKey });
    expect(page1.subjectId).toBe(formatSubjectKey(subjectKey));
    expect(page1.hasMore).toBe(true);
    expect(page1.nextCursor).toBe("cursor-page-2");
    expect(page1.entries).toHaveLength(4);

    // Multi-line markdown is preserved while secrets are redacted
    expect(page1.entries[0]!.markdown).toContain("\n");
    expect(page1.entries[0]!.markdown).not.toContain("sk-proj-secretvalue123456");
    expect(page1.entries[0]!.markdown).toContain("[REDACTED]");
    expect(page1.entries[0]!.summary).not.toContain("mysecretpass");

    // Collapsed tool summary is forced to a single line and redacted
    expect(page1.entries[1]!.summary).not.toContain("\n");
    expect(page1.entries[1]!.summary).not.toContain("line two details");
    expect(page1.entries[1]!.summary).not.toContain("secret-jwt-token-abc");
    expect(page1.entries[1]!.summary).toContain("[REDACTED]");

    // Assistant markdown retains structure while redacting GitHub PAT
    expect(page1.entries[2]!.markdown).toContain("## Result\n\n");
    expect(page1.entries[2]!.markdown).not.toContain("ghp_1234567890abcdefghij123456");
    expect(page1.entries[2]!.markdown).toContain("[REDACTED]");

    // Attention prompt & summary are sanitized
    expect(page1.entries[3]!.summary).not.toContain("supersecretvalue123");
    expect(page1.entries[3]!.attention?.prompt).not.toContain("supersecretvalue123");
    expect(page1.entries[3]!.attention?.prompt).not.toContain("\n");

    // Older pagination returns older page cleanly
    const page2 = await companion.getHistory({ subjectKey, cursor: page1.nextCursor! });
    expect(page2.hasMore).toBe(false);
    expect(page2.nextCursor).toBeNull();
    expect(page2.entries[0]!.markdown).toBe("Older prompt");

    // Snapshot & state files on disk MUST NEVER contain conversation history
    const diskSnapshot = FS.readFileSync(snapshotFile, "utf8");
    const diskState = FS.readFileSync(stateFile, "utf8");
    for (const leakedPhrase of ["Fixed handler", "Older prompt", "Check config", "secretvalue123"]) {
      expect(diskSnapshot).not.toContain(leakedPhrase);
      expect(diskState).not.toContain(leakedPhrase);
    }
  });

  it("enforces subject lookup, engine connectivity, and source capability guards", async () => {
    const companion = createCompanion();
    activeDisposers.push(() => companion.dispose());

    await expect(companion.getHistory({ subjectKey })).rejects.toMatchObject({
      code: "subject_not_found",
    });

    companion.ingestSourceSnapshot({
      sourceId: "hyprland",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: {
            environmentId: "env-local",
            kind: "application",
            providerId: "hyprland",
            providerInstanceId: "default",
            nativeId: "win-1",
          },
          coverage: "observed",
          freshness: "current",
          execution: "running",
          attention: [],
          capabilities: [],
          title: "Observed app",
        },
      ],
    });

    await expect(
      companion.getHistory({
        subjectKey: {
          environmentId: "env-local",
          kind: "application",
          providerId: "hyprland",
          providerInstanceId: "default",
          nativeId: "win-1",
        },
      }),
    ).rejects.toMatchObject({
      code: "capability_unavailable",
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
          title: "Managed thread",
        },
      ],
    });
    companion.registerSourceHandlers("t3-engine", {
      getHistory: async () => ({
        subjectId: formatSubjectKey(subjectKey),
        entries: [],
        nextCursor: null,
        hasMore: false,
      }),
    });
    companion.setEngineStatus({ connected: false });

    await expect(companion.getHistory({ subjectKey })).rejects.toMatchObject({
      code: "engine_unavailable",
    });
  });

  it("maps T3 turn items into markdown messages, 1-line tool summaries, and inline attention records", () => {
    const now = "2026-11-17T12:00:00.000Z";
    const entries = mapTurnItemsToHistoryEntries({
      items: [
        {
          id: "item-1",
          threadId: "t-1",
          runId: "run-1",
          nodeId: null,
          providerThreadId: null,
          providerTurnId: null,
          nativeItemRef: null,
          parentItemId: null,
          ordinal: 0,
          status: "completed",
          title: null,
          startedAt: now,
          completedAt: now,
          updatedAt: now,
          type: "user_message",
          createdBy: "user",
          creationSource: "web",
          messageId: "m-1",
          inputIntent: "turn_start",
          text: "Line 1\n\nLine 2 with secret sk-ant-secretkeyvalue9999",
          attachments: [],
        },
        {
          id: "item-2",
          threadId: "t-1",
          runId: "run-1",
          nodeId: null,
          providerThreadId: null,
          providerTurnId: null,
          nativeItemRef: null,
          parentItemId: null,
          ordinal: 1,
          status: "completed",
          title: "Run tests",
          startedAt: now,
          completedAt: now,
          updatedAt: now,
          type: "command_execution",
          input: "npm test\necho done",
          exitCode: 0,
        },
        {
          id: "item-3",
          threadId: "t-1",
          runId: "run-1",
          nodeId: null,
          providerThreadId: null,
          providerTurnId: null,
          nativeItemRef: null,
          parentItemId: null,
          ordinal: 2,
          status: "completed",
          title: null,
          startedAt: now,
          completedAt: now,
          updatedAt: now,
          type: "file_change",
          fileName: "companion/src/cli.ts",
          additions: 14,
          deletions: 2,
        },
        {
          id: "item-4",
          threadId: "t-1",
          runId: "run-1",
          nodeId: null,
          providerThreadId: null,
          providerTurnId: null,
          nativeItemRef: null,
          parentItemId: null,
          ordinal: 3,
          status: "running",
          title: null,
          startedAt: now,
          completedAt: null,
          updatedAt: now,
          type: "approval_request",
          requestId: "req-cmd-1",
          requestKind: "command",
          prompt: "Approve running rm -rf build?",
        },
        {
          id: "item-5",
          threadId: "t-1",
          runId: "run-1",
          nodeId: null,
          providerThreadId: null,
          providerTurnId: null,
          nativeItemRef: null,
          parentItemId: null,
          ordinal: 4,
          status: "completed",
          title: null,
          startedAt: now,
          completedAt: now,
          updatedAt: now,
          type: "assistant_message",
          messageId: "m-2",
          text: "**Done!** Everything passed.",
          streaming: false,
        },
      ],
      runtimeRequests: [
        {
          id: "req-cmd-1",
          status: "pending",
          kind: "command",
        },
      ],
    });

    expect(entries).toHaveLength(5);
    expect(entries[0]).toMatchObject({
      id: "item-1",
      kind: "user_message",
      turnId: "run-1",
    });
    expect(entries[0]!.markdown).toContain("Line 1\n\nLine 2");
    expect(entries[0]!.markdown).not.toContain("sk-ant-secretkeyvalue9999");

    expect(entries[1]).toMatchObject({
      id: "item-2",
      kind: "tool_activity",
      toolType: "command",
      status: "completed",
    });
    expect(entries[1]!.summary).not.toContain("\n");

    expect(entries[2]).toMatchObject({
      id: "item-3",
      kind: "tool_activity",
      toolType: "file_change",
    });
    expect(entries[2]!.summary).toContain("companion/src/cli.ts");

    expect(entries[3]).toMatchObject({
      id: "item-4",
      kind: "attention_request",
      attention: {
        requestId: "req-cmd-1",
        kind: "approval",
        turnId: "run-1",
        live: true,
      },
    });

    expect(entries[4]).toMatchObject({
      id: "item-5",
      kind: "assistant_message",
      markdown: "**Done!** Everything passed.",
    });
  });

  it("serves paginated getHistory over the daemon Unix socket without touching snapshot.json", async () => {
    const dir = await makeTempDir("tomigarchy-history-socket-");
    const sockDir = await NodeFS.mkdtemp("/tmp/tg-h-");
    tempDirs.push(sockDir);
    const socketPath = Path.join(sockDir, "c.sock");
    const snapshotFile = Path.join(dir, "snapshot.json");
    const companion = createCompanion({ snapshotFile });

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
          title: "Socket test chat",
        },
      ],
    });
    companion.registerSourceHandlers("t3-engine", {
      getHistory: async ({ cursor, limit }) => ({
        subjectId: formatSubjectKey(subjectKey),
        entries: [
          {
            id: cursor ? "old-1" : "new-1",
            kind: "assistant_message",
            markdown: cursor ? "Older turn reply" : `Latest reply (limit=${limit ?? "default"})`,
            summary: cursor ? "Older turn reply" : "Latest reply",
          },
        ],
        nextCursor: cursor ? null : "page-2-cursor",
        hasMore: !cursor,
      }),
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

    const decoded = decodeGetHistoryRequest({
      subjectId: formatSubjectKey(subjectKey),
      cursor: "cur-1",
      limit: 10,
    });
    expect(decoded.cursor).toBe("cur-1");
    expect(decoded.limit).toBe(10);

    const resp1 = await sendSocketCommand(socketPath, {
      command: "getHistory",
      subjectId: formatSubjectKey(subjectKey),
      limit: 10,
    });
    expect(resp1.ok).toBe(true);
    const history1 = resp1.history as ThreadHistoryPage;
    expect(history1.hasMore).toBe(true);
    expect(history1.nextCursor).toBe("page-2-cursor");
    expect(history1.entries[0]!.markdown).toBe("Latest reply (limit=10)");

    const resp2 = await sendSocketCommand(socketPath, {
      command: "getHistory",
      subjectId: formatSubjectKey(subjectKey),
      cursor: history1.nextCursor,
    });
    expect(resp2.ok).toBe(true);
    const history2 = resp2.history as ThreadHistoryPage;
    expect(history2.hasMore).toBe(false);
    expect(history2.entries[0]!.markdown).toBe("Older turn reply");

    const badResp = await sendSocketCommand(socketPath, {
      command: "getHistory",
      subjectId: "invalid-id",
    });
    expect(badResp.ok).toBe(false);

    const diskSnapshot = FS.readFileSync(snapshotFile, "utf8");
    expect(diskSnapshot).not.toContain("Latest reply");
    expect(diskSnapshot).not.toContain("Older turn reply");
  });

  it("fetches bounded recent turns and older cursor pages from a live headless T3 engine without writing transcripts to disk", async () => {
    const root = await makeTempDir("tomigarchy-live-history-");
    const homeDir = Path.join(root, "home");
    const workspaceDir = Path.join(root, "workspace");
    const binDir = Path.join(root, "bin");
    await NodeFS.mkdir(homeDir, { recursive: true });
    await NodeFS.mkdir(workspaceDir, { recursive: true });
    await NodeFS.mkdir(binDir, { recursive: true });

    const mockCodexPath = Path.join(binDir, "codex");
    const mockCodexScript = `#!${process.execPath}
const readline = require("node:readline");
const args = process.argv.slice(2);
if (args[0] === "--version") { process.stdout.write("codex-cli 0.166.0\\n"); process.exit(0); }
if (args.includes("--help")) { process.stdout.write("Usage: codex app-server\\n"); process.exit(0); }
const write = (msg) => process.stdout.write(JSON.stringify(msg) + "\\n");
let activeThreadId = "codex-history-thread-1";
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
    const turnId = "mock-turn-" + turnCount;
    const itemId = "msg-item-" + turnCount;
    const turn = { id: turnId, items: [], itemsView: "notLoaded", status: "inProgress", error: null, startedAt: 1785898342, completedAt: null, durationMs: null };
    write({ id, result: { turn: { ...turn, startedAt: null } } });
    write({ jsonrpc: "2.0", method: "thread/status/changed", params: { threadId: activeThreadId, status: { type: "active", activeFlags: [] } } });
    write({ jsonrpc: "2.0", method: "turn/started", params: { threadId: activeThreadId, turn } });
    write({
      jsonrpc: "2.0",
      method: "item/completed",
      params: {
        threadId: activeThreadId,
        turnId,
        completedAtMs: Date.now(),
        item: {
          type: "agentMessage",
          id: itemId,
          text: "**Reply " + turnCount + "** with Bearer live-secret-token-" + turnCount
        }
      }
    });
    write({ jsonrpc: "2.0", method: "thread/status/changed", params: { threadId: activeThreadId, status: { type: "idle" } } });
    write({
      jsonrpc: "2.0",
      method: "turn/completed",
      params: { threadId: activeThreadId, turn: { ...turn, status: "completed", completedAt: 1785898343, durationMs: 500 } }
    });
    return;
  }
  if (id !== undefined) write({ id, result: {} });
});
`;
    await NodeFS.writeFile(mockCodexPath, mockCodexScript, { mode: 0o755 });

    const snapshotFile = Path.join(root, "snapshot.json");
    const runtime = await startCompanionRuntime({
      companionOptions: { snapshotFile },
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
      prompt: "Turn number 1",
      title: "Multi-turn history thread",
    });
    if (started.type !== "started") throw new Error("Expected started result");
    const key = started.subjectKey;

    // Wait for turn 1 to settle idle before dispatching turns 2..12 sequentially
    await waitForSnapshot(
      runtime,
      (s) =>
        s.subjects.some(
          (subj) =>
            subj.key.nativeId === key.nativeId &&
            subj.execution === "idle" &&
            subj.unreadOutcome?.result === "completed",
        ),
      15_000,
    );

    for (let t = 2; t <= 12; t += 1) {
      await runtime.companion.dispatch({
        type: "prompt",
        subjectKey: key,
        text: `Turn number ${t}`,
      });
      await waitForSnapshot(
        runtime,
        (s) =>
          s.subjects.some(
            (subj) =>
              subj.key.nativeId === key.nativeId &&
              subj.execution === "idle" &&
              subj.unreadOutcome?.turnId !== undefined,
          ),
        10_000,
      );
      // Small delay for projection commit
      await new Promise((r) => setTimeout(r, 40));
    }

    // Wait until bounded snapshot sees Turn number 12
    let recentPage: ThreadHistoryPage | undefined;
    for (let attempt = 0; attempt < 30; attempt += 1) {
      const candidate = await runtime.companion.getHistory({ subjectKey: key });
      if (candidate.entries.some((e) => e.markdown?.includes("Turn number 12"))) {
        recentPage = candidate;
        break;
      }
      await new Promise((r) => setTimeout(r, 100));
    }
    if (!recentPage) {
      throw new Error("Timed out waiting for Turn number 12 in bounded thread history");
    }

    expect(recentPage.hasMore).toBe(true);
    expect(recentPage.nextCursor).toBeTruthy();
    expect(recentPage.entries.some((e) => e.markdown?.includes("Turn number 12"))).toBe(true);
    // Oldest turn 1 should NOT be in the recent ~10-turn page
    expect(recentPage.entries.some((e) => e.markdown === "Turn number 1")).toBe(false);
    // Secrets from mock assistant replies must be redacted
    const serializedPage = JSON.stringify(recentPage);
    expect(serializedPage).not.toContain("live-secret-token-");
    expect(serializedPage).toContain("[REDACTED]");

    // Load older turns via cursor -> should return Turn number 1!
    const olderPage = await runtime.companion.getHistory({
      subjectKey: key,
      cursor: recentPage.nextCursor!,
    });
    expect(olderPage.entries.some((e) => e.markdown === "Turn number 1")).toBe(true);

    // Ensure on-disk snapshot.json and companion.json remain free of transcript bodies
    const snapshotOnDisk = await NodeFS.readFile(snapshotFile, "utf8");
    const stateOnDisk = await NodeFS.readFile(
      Path.join(homeDir, ".local", "state", "tomigarchy", "companion.json"),
      "utf8",
    );
    expect(snapshotOnDisk).not.toContain("Turn number 12");
    expect(stateOnDisk).not.toContain("Turn number 12");
  }, 45_000);
});
