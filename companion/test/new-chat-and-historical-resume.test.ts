import * as FS from "node:fs";
import * as NodeFS from "node:fs/promises";
import * as Net from "node:net";
import * as OS from "node:os";
import * as Path from "node:path";
import { afterEach, describe, expect, it } from "vite-plus/test";

import {
  createCompanion,
  createDaemonSocketServer,
  formatSubjectKey,
  handleDaemonRequest,
  resolveDefaultScratchWorkspaceDir,
  sendSocketCommand,
  startCompanionRuntime,
  type CompanionRuntime,
  type CompanionSnapshot,
  type HistoricalThreadsResult,
  type NewThreadContext,
  type SubjectKey,
  type SubjectSourceCommandHandlers,
} from "../src/index.ts";

type StartHandler = NonNullable<SubjectSourceCommandHandlers["start"]>;
type StartCall = Parameters<StartHandler>[0];

function recordStarts(calls: StartCall[]): StartHandler {
  return async (input) => {
    calls.push(input);
    return {
      subjectKey: {
        environmentId: "env-local",
        kind: "agent-thread",
        providerId: input.providerId,
        providerInstanceId: input.providerInstanceId ?? input.providerId,
        nativeId: `thread-${calls.length}`,
      },
      model:
        input.model ?? (input.providerId === "claudeAgent" ? "claude-opus-5-5" : "gpt-5.3-codex"),
      ...(input.cwd ? { projectTitle: Path.basename(input.cwd) } : {}),
    };
  };
}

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
  timeoutMs = 15_000,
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

describe("Issue #61: New thread launch modes (Same as last vs Blank scratch workspace) and Historical Thread resume", () => {
  it("tracks last-used project/provider/model across restarts, supports inline overrides, and never leaks lastLaunch into snapshot.json", async () => {
    const dir = await makeTempDir("tomigarchy-new-chat-");
    const projectA = Path.join(dir, "project-alpha");
    const projectB = Path.join(dir, "project-beta");
    await NodeFS.mkdir(projectA, { recursive: true });
    await NodeFS.mkdir(projectB, { recursive: true });

    const stateFile = Path.join(dir, "state", "companion.json");
    const snapshotFile = Path.join(dir, "state", "snapshot.json");
    const settingsFile = Path.join(dir, "config", "companion-settings.json");

    const startedCalls: StartCall[] = [];
    const companion = createCompanion({ stateFile, snapshotFile, settingsFile });
    activeDisposers.push(() => companion.dispose());

    companion.setEngineStatus({
      connected: true,
      providers: [
        { instanceId: "codex:default", providerId: "codex", setupMode: "existing", status: "ready" },
        { instanceId: "claude:work", providerId: "claudeAgent", setupMode: "managed", status: "ready" },
      ],
    });
    companion.registerSourceHandlers("t3-engine", {
      start: recordStarts(startedCalls),
    });

    // 1. Initial Same-as-last without any prior launch or cwd fails cleanly
    await expect(
      companion.dispatch({
        type: "start",
        mode: "same-as-last",
        prompt: "Hello",
      }),
    ).rejects.toMatchObject({ code: "capability_unavailable" });

    // 2. First explicit start records lastLaunch (project, provider, instance, model)
    await companion.dispatch({
      type: "start",
      cwd: projectA,
      providerInstanceId: "claude:work",
      model: "claude-sonnet-5-5",
      prompt: "Audit routes",
    });

    expect(companion.getLastLaunchConfig()).toMatchObject({
      cwd: projectA,
      projectTitle: "project-alpha",
      providerId: "claudeAgent",
      providerInstanceId: "claude:work",
      model: "claude-sonnet-5-5",
    });

    const providers = companion.getSnapshot().engine.providers!;
    companion.setEngineStatus({
      providers: providers.map(p => p.instanceId === "claude:work" ? { ...p, enabled: false } : p),
    });
    await expect(companion.dispatch({
      type: "start", mode: "same-as-last", prompt: "Do not send",
    })).rejects.toMatchObject({ code: "capability_unavailable" });
    expect(startedCalls).toHaveLength(1);
    companion.setEngineStatus({ providers });

    // snapshot.json must NOT contain raw lastLaunch cwd
    const diskSnapshot = FS.readFileSync(snapshotFile, "utf8");
    expect(diskSnapshot).not.toContain(projectA);

    // 3. Same-as-last reuses prior project, provider, instance, and model without needing them
    await companion.dispatch({
      type: "start",
      mode: "same-as-last",
      prompt: "Follow up on audit",
    });
    expect(startedCalls[1]).toMatchObject({
      mode: "same-as-last",
      cwd: projectA,
      providerId: "claudeAgent",
      providerInstanceId: "claude:work",
      model: "claude-sonnet-5-5",
      prompt: "Follow up on audit",
    });

    // 4. Inline override of providerInstanceId clears mismatched model & engine resolves new provider default
    await companion.dispatch({
      type: "start",
      mode: "same-as-last",
      cwd: projectB,
      providerInstanceId: "codex:default",
      prompt: "Switch to codex in beta",
    });
    expect(startedCalls[2]).toMatchObject({
      mode: "same-as-last",
      cwd: projectB,
      providerId: "codex",
      providerInstanceId: "codex:default",
    });
    expect(startedCalls[2]!.model).toBeUndefined();
    expect(companion.getLastLaunchConfig()).toMatchObject({
      cwd: projectB,
      projectTitle: "project-beta",
      providerId: "codex",
      providerInstanceId: "codex:default",
      model: "gpt-5.3-codex",
    });

    // 5. Cross-provider switch when prior launch had no providerInstanceId must NOT carry over wrong model
    const singleProviderCompanion = createCompanion({
      stateFile: Path.join(dir, "state-cross", "companion.json"),
    });
    activeDisposers.push(() => singleProviderCompanion.dispose());
    const crossCalls: StartCall[] = [];
    singleProviderCompanion.setEngineStatus({
      connected: true,
      providers: [
        { instanceId: "claude:work", providerId: "claudeAgent", setupMode: "managed", status: "ready" },
      ],
    });
    singleProviderCompanion.registerSourceHandlers("t3-engine", {
      start: recordStarts(crossCalls),
    });
    // First start on codex (no codex provider in providers list -> providerInstanceId omitted)
    await singleProviderCompanion.dispatch({
      type: "start",
      cwd: projectA,
      providerId: "codex",
      model: "gpt-5.3-codex",
      prompt: "Codex run",
    });
    expect(crossCalls[0]?.providerInstanceId).toBeUndefined();
    expect(singleProviderCompanion.getLastLaunchConfig()?.providerInstanceId).toBe("codex");
    singleProviderCompanion.setEngineStatus({
      connected: true,
      providers: [
        { instanceId: "codex:other", providerId: "codex", setupMode: "managed", status: "ready" },
        { instanceId: "codex", providerId: "codex", setupMode: "existing", status: "ready" },
        { instanceId: "claude:work", providerId: "claudeAgent", setupMode: "managed", status: "ready" },
      ],
    });
    await singleProviderCompanion.dispatch({ type: "start", mode: "blank", prompt: "Repeat" });
    expect(crossCalls[1]).toMatchObject({ providerInstanceId: "codex", model: "gpt-5.3-codex" });
    // Same-as-last overriding providerInstanceId to claude:work must clear mismatched codex model & record claude default
    await singleProviderCompanion.dispatch({
      type: "start",
      mode: "same-as-last",
      providerInstanceId: "claude:work",
      prompt: "Claude run",
    });
    expect(crossCalls[2]).toMatchObject({
      providerId: "claudeAgent",
      providerInstanceId: "claude:work",
    });
    expect(crossCalls[2]!.model).toBeUndefined();
    expect(singleProviderCompanion.getLastLaunchConfig()).toMatchObject({
      providerId: "claudeAgent",
      providerInstanceId: "claude:work",
      model: "claude-opus-5-5",
    });

    // 6. Secret-bearing model text is redacted in lastLaunch and getNewThreadContext
    const registry = Path.join(Path.dirname(settingsFile), "workspaces.json");
    await NodeFS.writeFile(registry, JSON.stringify([{ id: "saved-beta", path: projectB }]));
    await companion.dispatch({
      type: "start",
      cwd: projectB,
      workspaceId: "saved-beta",
      providerInstanceId: "codex:default",
      model: "custom-model Bearer super-secret-model-token-123",
      prompt: "Secret model check",
    });
    expect(companion.getLastLaunchConfig()?.model).not.toContain("super-secret-model-token-123");
    expect(companion.getLastLaunchConfig()?.model).toContain("[REDACTED]");
    expect(companion.getNewThreadContext().lastLaunch?.model).not.toContain(
      "super-secret-model-token-123",
    );

    // Model identifiers must survive display limits, repeat launches and reload.
    const longModel = "local/" + "a".repeat(128) + "/model";
    await companion.dispatch({
      type: "start",
      mode: "blank",
      providerInstanceId: "codex:default",
      model: longModel,
      prompt: "Clean model",
    });

    await companion.dispatch({ type: "start", mode: "blank", prompt: "Repeat" });
    expect(startedCalls.at(-1)!.model).toBe(longModel);

    // 7. Persists across restart via settingsFile even when defaultProviderInstanceId is cleared
    await companion.dispatch({
      type: "setDefaultProviderInstance",
      providerInstanceId: "claude:work",
    });
    await companion.dispatch({
      type: "setDefaultProviderInstance",
      providerInstanceId: null,
    });
    await companion.dispose();

    const restored = createCompanion({ stateFile, snapshotFile, settingsFile });
    activeDisposers.push(() => restored.dispose());
    expect(restored.getLastLaunchConfig()).toMatchObject({
      cwd: projectB,
      workspaceId: "saved-beta",
      projectTitle: "project-beta",
      providerId: "codex",
      providerInstanceId: "codex:default",
      model: longModel,
    });

    restored.setEngineStatus({ connected: true, providers });
    restored.registerSourceHandlers("t3-engine", { start: recordStarts(startedCalls) });
    await NodeFS.writeFile(registry, JSON.stringify([{ id: "saved-beta", path: projectA }]));
    await restored.dispatch({ type: "start", mode: "same-as-last", prompt: "After move" });
    expect(startedCalls.at(-1)?.cwd).toBe(projectA);
    await restored.dispatch({
      type: "start", mode: "same-as-last", cwd: projectB, workspaceId: "saved-beta", prompt: "Stale path",
    });
    expect(startedCalls.at(-1)?.cwd).toBe(projectA);
    await NodeFS.writeFile(registry, JSON.stringify([null, { id: "saved-beta", path: projectA }]));
    await expect(restored.dispatch({ type: "start", mode: "same-as-last", prompt: "Malformed" }))
      .rejects.toMatchObject({ code: "capability_unavailable" });
    await NodeFS.writeFile(registry, "[]");
    await expect(restored.dispatch({ type: "start", mode: "same-as-last", prompt: "Removed" }))
      .rejects.toMatchObject({ code: "capability_unavailable" });
  });

  it("leaves legacy folders untouched and remembers Scratch choices independently of workspace", async () => {
    const dir = await makeTempDir("tomigarchy-blank-scratch-");
    const realProject = Path.join(dir, "my-repo");
    await NodeFS.mkdir(realProject, { recursive: true });
    const stateFile = Path.join(dir, "state", "tomigarchy", "companion.json");
    const scratchDir = Path.join(dir, "state", "tomigarchy", "scratch");

    const startedCalls: StartCall[] = [];
    const companion = createCompanion({
      stateFile,
      scratchWorkspaceDir: scratchDir,
    });
    activeDisposers.push(() => companion.dispose());

    companion.setEngineStatus({
      connected: true,
      providers: [
        { instanceId: "codex:default", providerId: "codex", setupMode: "existing", status: "ready" },
        { instanceId: "claude:work", providerId: "claudeAgent", setupMode: "managed", status: "ready" },
      ],
    });
    await companion.dispatch({
      type: "setDefaultProviderInstance",
      providerInstanceId: "codex:default",
    });
    companion.registerSourceHandlers("t3-engine", {
      start: recordStarts(startedCalls),
    });

    // Establish lastLaunch on claude:work + realProject
    await companion.dispatch({
      type: "start",
      cwd: realProject,
      providerInstanceId: "claude:work",
      model: "claude-opus-5-5",
      runtimeMode: "full-access",
      prompt: "Real work",
    });

    expect(FS.existsSync(scratchDir)).toBe(false);

    await companion.dispatch({
      type: "start", mode: "blank", providerInstanceId: "codex:default",
      model: "gpt-5.3-codex", thinking: "high", prompt: "Quick scratch question",
    });
    expect(FS.existsSync(scratchDir)).toBe(false);
    expect(startedCalls[1]!.cwd).toBeUndefined();
    expect(startedCalls[1]!.runtimeMode).toBeUndefined();
    expect(startedCalls[1]).toMatchObject({
      mode: "blank", providerId: "codex", providerInstanceId: "codex:default",
      model: "gpt-5.3-codex", thinking: "high",
    });
    const defaults = companion.getLastLaunchConfig();
    expect(defaults).toMatchObject({
      cwd: realProject, providerInstanceId: "codex:default", model: "gpt-5.3-codex", thinking: "high",
    });

    // Blank chat with empty/whitespace prompt is rejected cleanly
    await expect(
      companion.dispatch({
        type: "start",
        mode: "blank",
        prompt: "   ",
      }),
    ).rejects.toMatchObject({ code: "capability_unavailable" });

    expect(companion.getLastLaunchConfig()).toEqual(defaults);

    // Empty or relative XDG_DATA_HOME must fall back to HOME/.local/share (never process.cwd())
    const prevXdgData = process.env.XDG_DATA_HOME;
    try {
      process.env.XDG_DATA_HOME = "";
      const emptyEnvScratch = resolveDefaultScratchWorkspaceDir();
      expect(emptyEnvScratch).toBe(Path.join(OS.homedir(), ".local", "share", "tomigarchy", "scratch"));
      expect(emptyEnvScratch.startsWith(Path.resolve(process.cwd()) + Path.sep)).toBe(false);

      process.env.XDG_DATA_HOME = "relative/state";
      const relEnvScratch = resolveDefaultScratchWorkspaceDir();
      expect(relEnvScratch).toBe(Path.join(OS.homedir(), ".local", "share", "tomigarchy", "scratch"));
    } finally {
      if (prevXdgData === undefined) {
        delete process.env.XDG_DATA_HOME;
      } else {
        process.env.XDG_DATA_HOME = prevXdgData;
      }
    }
  });

  it("serves getNewThreadContext, searchHistorical, blank/same-as-last start, and resume over the daemon Unix socket", async () => {
    const dir = await makeTempDir("tomigarchy-hist-sock-");
    const sockDir = await NodeFS.mkdtemp("/tmp/tg-nc-");
    tempDirs.push(sockDir);
    const socketPath = Path.join(sockDir, "c.sock");
    const snapshotFile = Path.join(dir, "snapshot.json");
    const scratchDir = Path.join(dir, "scratch");
    const projectDir = Path.join(dir, "workspace-repo");
    await NodeFS.mkdir(projectDir, { recursive: true });

    const companion = createCompanion({ snapshotFile, scratchWorkspaceDir: scratchDir });
    const startedInputs: StartCall[] = [];
    const resumedCalls: Array<any> = [];

    companion.setEngineStatus({
      connected: true,
      providers: [
        { instanceId: "codex:main", providerId: "codex", setupMode: "existing", status: "ready" },
      ],
    });
    companion.registerSourceHandlers("t3-engine", {
      start: recordStarts(startedInputs),
      resume: async (input) => {
        resumedCalls.push(input);
      },
    });

    const histKey1: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "claudeAgent",
      providerInstanceId: "claude:work",
      nativeId: "hist-billing",
    };
    const histKey2: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex:main",
      nativeId: "hist-infra",
    };
    const activeKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex:main",
      nativeId: "active-1",
    };

    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: histKey1,
          coverage: "historical",
          freshness: "unknown",
          execution: "unknown",
          attention: [],
          capabilities: ["resume"],
          title: "Fix Stripe billing webhook Bearer secret-token-999",
          workspaceLabel: "payments-api",
          observedAt: "2026-11-20T12:00:00.000Z",
        },
        {
          key: histKey2,
          coverage: "historical",
          freshness: "unknown",
          execution: "unknown",
          attention: [],
          capabilities: ["resume"],
          title: "Upgrade NixOS flake inputs",
          workspaceLabel: "infra-ops",
          observedAt: "2026-11-21T08:00:00.000Z",
        },
        {
          key: activeKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          attention: [],
          capabilities: ["prompt", "stop"],
          title: "Active billing work",
          workspaceLabel: "payments-api",
          observedAt: "2026-11-21T10:00:00.000Z",
        },
      ],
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

    // Seed lastLaunch via socket start
    const start1 = await sendSocketCommand(socketPath, {
      command: "start",
      cwd: projectDir,
      prompt: "Seed launch",
      model: "gpt-5.3-codex",
    });
    expect(start1.ok).toBe(true);

    // Query getNewThreadContext over socket
    const ctxResp = await sendSocketCommand(socketPath, {
      command: "getNewThreadContext",
    });
    expect(ctxResp.ok).toBe(true);
    const context = ctxResp.context as NewThreadContext;
    expect(context.lastLaunch?.cwd).toBe(projectDir);
    expect(context.lastLaunch?.projectTitle).toBe("workspace-repo");
    expect(context.lastLaunch?.model).toBe("gpt-5.3-codex");
    expect(context.scratchWorkspaceDir).toBe(scratchDir);
    // Ordered newest-first and contains ONLY historical threads (not active-1)
    expect(context.historicalThreads.map((t) => t.key.nativeId)).toEqual([
      "hist-infra",
      "hist-billing",
    ]);
    // Secret in historical title must be redacted
    expect(context.historicalThreads[1]!.title).not.toContain("secret-token-999");
    expect(context.historicalThreads[1]!.title).toContain("[REDACTED]");

    // Search historical threads by workspaceLabel
    const searchByWs = await sendSocketCommand(socketPath, {
      command: "searchHistorical",
      query: "payments",
    });
    expect(searchByWs.ok).toBe(true);
    const wsHist = searchByWs.historical as HistoricalThreadsResult;
    expect(wsHist.total).toBe(1);
    expect(wsHist.threads[0]!.key.nativeId).toBe("hist-billing");

    // Search historical threads by title
    const searchByTitle = await sendSocketCommand(socketPath, {
      command: "searchHistorical",
      query: "nixos",
    });
    expect(searchByTitle.ok).toBe(true);
    const titleHist = searchByTitle.historical as HistoricalThreadsResult;
    expect(titleHist.total).toBe(1);
    expect(titleHist.threads[0]!.key.nativeId).toBe("hist-infra");

    // Start Blank over socket without cwd
    const blankResp = await sendSocketCommand(socketPath, {
      command: "start",
      mode: "blank",
      thinking: "high",
      prompt: "Scratch task",
    });
    expect(blankResp.ok).toBe(true);
    expect(startedInputs[1]).toMatchObject({ mode: "blank", thinking: "high", prompt: "Scratch task" });

    // Start Same-as-last over socket without cwd
    const sameResp = await sendSocketCommand(socketPath, {
      command: "start",
      mode: "same-as-last",
      prompt: "Continue repo work",
    });
    expect(sameResp.ok).toBe(true);
    expect(startedInputs[2]).toMatchObject({
      mode: "same-as-last",
      cwd: projectDir,
      model: "gpt-5.3-codex",
      prompt: "Continue repo work",
    });

    // Resume selected historical thread over socket
    const resumeResp = await sendSocketCommand(socketPath, {
      command: "resume",
      subjectId: formatSubjectKey(histKey1),
      prompt: "Resume Stripe fix",
    });
    expect(resumeResp.ok).toBe(true);
    expect(resumedCalls).toHaveLength(1);
    expect(resumedCalls[0]).toMatchObject({
      subjectKey: histKey1,
      prompt: "Resume Stripe fix",
    });

    // On-disk snapshot.json must NEVER leak raw launch paths, scratch paths, or unredacted secrets
    const diskSnapshot = FS.readFileSync(snapshotFile, "utf8");
    expect(diskSnapshot).not.toContain(projectDir);
    expect(diskSnapshot).not.toContain(scratchDir);
    expect(diskSnapshot).not.toContain("secret-token-999");

    // Validation guards through the daemon protocol seam
    expect(
      await handleDaemonRequest(companion, { command: "start", mode: "invalid-mode", prompt: "hi" }),
    ).toEqual({ ok: false, error: "invalid_start_mode" });
    expect(
      await handleDaemonRequest(companion, { command: "searchHistorical", limit: -5 }),
    ).toEqual({ ok: false, error: "invalid_limit" });
    expect(
      (await handleDaemonRequest(companion, { command: "start", mode: "blank", prompt: "hi" })).ok,
    ).toBe(true);
    expect(
      (await handleDaemonRequest(companion, { command: "start", mode: "same-as-last", prompt: "hi" })).ok,
    ).toBe(true);
  });

  it("provisions and reuses the Scratch project and Same-as-last config against a live headless T3 engine", async () => {
    const root = await makeTempDir("tomigarchy-live-newchat-");
    const homeDir = Path.join(root, "home");
    const projectDir = Path.join(root, "alpha-repo");
    const binDir = Path.join(root, "bin");
    await NodeFS.mkdir(homeDir, { recursive: true });
    await NodeFS.mkdir(projectDir, { recursive: true });
    await NodeFS.mkdir(binDir, { recursive: true });

    const observedCwds: string[] = [];
    const cwdLogFile = Path.join(root, "codex-cwds.log");

    const mockCodexPath = Path.join(binDir, "codex");
    const mockCodexScript = `#!${process.execPath}
const fs = require("node:fs");
const readline = require("node:readline");
const args = process.argv.slice(2);
if (args[0] === "--version") { process.stdout.write("codex-cli 0.166.0\\n"); process.exit(0); }
if (args.includes("--help")) { process.stdout.write("Usage: codex app-server\\n"); process.exit(0); }
const write = (msg) => process.stdout.write(JSON.stringify(msg) + "\\n");
let threadCounter = 0;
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
  if (method === "model/list") {
    const data = ["gpt-5.3-codex", "gpt-5.4"].map((model) => ({
      id: model, model, displayName: model, description: model, hidden: false,
      isDefault: model === "gpt-5.4", defaultReasoningEffort: "medium",
      supportedReasoningEfforts: ["low", "medium", "high"].map(reasoningEffort => ({
        reasoningEffort, description: reasoningEffort,
      })),
    }));
    write({ id, result: { data } });
    return;
  }
  if (method === "skills/list") { write({ id, result: { data: [] } }); return; }
  if (method === "thread/start" || method === "thread/resume") {
    threadCounter += 1;
    const tid = params.threadId || "mock-codex-thread-" + threadCounter;
    const cwd = (params && params.cwd) || "/tmp";
    fs.appendFileSync(${JSON.stringify(cwdLogFile)}, cwd + "\\n");
    write({
      id,
      result: {
        thread: {
          id: tid, extra: null, sessionId: tid, forkedFromId: null, parentThreadId: null,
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
    fs.appendFileSync(${JSON.stringify(cwdLogFile)} + ".turns", JSON.stringify([params.cwd, params.model, params.effort]) + "\\n");
    const tid = params && params.threadId ? params.threadId : "mock-codex-thread-1";
    const turnId = "turn-" + Date.now() + "-" + Math.random().toString(16).slice(2, 6);
    const turn = { id: turnId, items: [], itemsView: "notLoaded", status: "inProgress", error: null, startedAt: 1785898342, completedAt: null, durationMs: null };
    write({ id, result: { turn: { ...turn, startedAt: null } } });
    write({ jsonrpc: "2.0", method: "thread/status/changed", params: { threadId: tid, status: { type: "active", activeFlags: [] } } });
    write({ jsonrpc: "2.0", method: "turn/started", params: { threadId: tid, turn } });
    write({ jsonrpc: "2.0", method: "thread/status/changed", params: { threadId: tid, status: { type: "idle" } } });
    write({ jsonrpc: "2.0", method: "turn/completed", params: { threadId: tid, turn: { ...turn, status: "completed", completedAt: 1785898343, durationMs: 200 } } });
    return;
  }
  if (id !== undefined) write({ id, result: {} });
});
`;
    await NodeFS.writeFile(mockCodexPath, mockCodexScript, { mode: 0o755 });

    const snapshotFile = Path.join(root, "snapshot.json");
    const boot = () => startCompanionRuntime({
      companionOptions: { snapshotFile },
      engine: {
        mode: "managed-headless",
        homeDir,
        cwd: projectDir,
        env: { PATH: `${binDir}:${process.env.PATH ?? ""}` },
      },
    });
    let runtime = await boot();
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

    // 1. Start a chat in alpha-repo -> establishes lastLaunch
    const first = await runtime.companion.dispatch({
      type: "start",
      providerId: "codex",
      cwd: projectDir,
      prompt: "Inspect alpha-repo",
      title: "Alpha repo chat",
    });
    if (first.type !== "started") throw new Error("Expected started result");
    await waitForSnapshot(runtime, (s) =>
      s.subjects.some((subj) => subj.key.nativeId === first.subjectKey.nativeId && subj.execution === "idle"),
    );

    const lastAfterFirst = runtime.companion.getLastLaunchConfig();
    expect(lastAfterFirst?.cwd).toBe(projectDir);
    expect(lastAfterFirst?.providerId).toBe("codex");
    expect(lastAfterFirst?.model).toBeTruthy();

    // The engine owns the data root and each thread folder.
    const expectedScratchDir = runtime.companion.getScratchWorkspaceDir();
    expect(expectedScratchDir).toBe(Path.join(homeDir, ".local", "share", "tomigarchy", "scratch"));
    expect(expectedScratchDir).not.toBe(homeDir);
    expect(expectedScratchDir).not.toBe(projectDir);

    const blank1 = await runtime.companion.dispatch({
      type: "start",
      mode: "blank",
      providerInstanceId: first.subjectKey.providerInstanceId,
      model: "gpt-5.3-codex",
      thinking: "low",
      prompt: "Quick scratch note 1",
    });
    if (blank1.type !== "started") throw new Error("Expected started result for blank1");
    await waitForSnapshot(runtime, (s) =>
      s.subjects.some(
        (subj) =>
          subj.key.nativeId === blank1.subjectKey.nativeId &&
          subj.isScratch === true &&
          subj.execution === "idle",
      ),
    );
    expect(FS.existsSync(expectedScratchDir)).toBe(true);

    // 3. Start a second Blank chat with whitespace-only title & secret in prompt -> reuses Scratch and redacts derived title
    const workHome = Path.join(homeDir, "work-codex");
    await NodeFS.mkdir(workHome);
    await runtime.companion.dispatch({
      type: "mutateProviderInstance", operation: "create", providerId: "codex",
      instanceId: "codex-work", setupMode: "existing", binaryPath: mockCodexPath, homePath: workHome,
    });
    const blank2 = await runtime.companion.dispatch({
      type: "start",
      mode: "blank",
      title: "   ",
      providerInstanceId: "codex-work",
      model: "gpt-5.4",
      thinking: "high",
      prompt: "Quick scratch note Bearer blank-secret-token-42",
    });
    if (blank2.type !== "started") throw new Error("Expected started result for blank2");
    const snapAfterBlank2 = await waitForSnapshot(runtime, (s) =>
      s.subjects.some(
        (subj) =>
          subj.key.nativeId === blank2.subjectKey.nativeId &&
          subj.isScratch === true &&
          subj.execution === "idle",
      ),
    );
    const blank2Subject = snapAfterBlank2.subjects.find(
      (subj) => subj.key.nativeId === blank2.subjectKey.nativeId,
    );
    expect(blank2Subject?.key.providerInstanceId).toBe("codex-work");
    expect(blank2Subject?.title).not.toContain("blank-secret-token-42");
    expect(blank2Subject?.title).toContain("[REDACTED]");

    const saved = runtime.companion.getLastLaunchConfig();
    expect(saved).toMatchObject({
      cwd: projectDir, providerInstanceId: "codex-work",
      model: "gpt-5.4", thinking: "high",
    });
    await expect(runtime.companion.dispatch({
      type: "start", mode: "blank", providerId: "claudeAgent",
      providerInstanceId: first.subjectKey.providerInstanceId, prompt: "wrong account",
    })).rejects.toThrow();
    expect(runtime.companion.getLastLaunchConfig()).toEqual(saved);

    // 4. Start Same-as-last -> targets alpha-repo (NOT scratch!)
    const sameAsLast = await runtime.companion.dispatch({
      type: "start",
      mode: "same-as-last",
      prompt: "Second alpha-repo task",
    });
    if (sameAsLast.type !== "started") throw new Error("Expected started result for sameAsLast");
    await waitForSnapshot(runtime, (s) =>
      s.subjects.some(
        (subj) =>
          subj.key.nativeId === sameAsLast.subjectKey.nativeId &&
          subj.workspaceLabel === "alpha-repo" &&
          subj.execution === "idle",
      ),
    );

    const loggedCwds = (await NodeFS.readFile(cwdLogFile, "utf8")).trim().split("\n");
    observedCwds.push(...loggedCwds);
    const folder = async (subjectKey: typeof blank1.subjectKey) =>
      (await runtime.companion.getWorkspaceDir({ subjectKey })).workspaceDir;
    const firstDir = await folder(blank1.subjectKey);
    const secondDir = await folder(blank2.subjectKey);
    expect(Path.dirname(firstDir)).toBe(expectedScratchDir);
    expect(Path.dirname(secondDir)).toBe(expectedScratchDir);
    expect(firstDir).not.toBe(secondDir);
    expect(blank2Subject?.workspaceDir).toBe(secondDir);
    await NodeFS.writeFile(Path.join(firstDir, "marker"), "private");
    expect(FS.existsSync(Path.join(secondDir, "marker"))).toBe(false);
    expect(observedCwds).toEqual([projectDir, firstDir, secondDir, projectDir]);
    const readTurns = () => FS.readFileSync(cwdLogFile + ".turns", "utf8")
      .trim().split("\n").map((line) => JSON.parse(line));
    const turns = readTurns();
    expect(turns.slice(1)).toEqual([
      [firstDir, "gpt-5.3-codex", "low"],
      [secondDir, "gpt-5.4", "high"],
      [projectDir, "gpt-5.4", "high"],
    ]);
    const defaults = runtime.companion.getLastLaunchConfig();
    await runtime.dispose();
    runtime = await boot();
    await waitForSnapshot(runtime, (s) => s.engine.connected &&
      s.subjects.some((subj) => subj.key.nativeId === blank1.subjectKey.nativeId && subj.isScratch));
    expect(runtime.companion.getLastLaunchConfig()).toEqual(defaults);
    expect(await folder(blank1.subjectKey)).toBe(firstDir);
    expect(await folder(blank2.subjectKey)).toBe(secondDir);
    await runtime.companion.dispatch({
      type: "prompt", subjectKey: blank1.subjectKey, text: "Read marker",
    });
    await waitForSnapshot(runtime, (s) => s.subjects.some((subj) =>
      subj.key.nativeId === blank1.subjectKey.nativeId && subj.execution === "idle" &&
      readTurns().length === 5));
    expect(readTurns().at(-1)[0]).toBe(firstDir);
    expect(await NodeFS.readFile(Path.join(firstDir, "marker"), "utf8")).toBe("private");

    // Force the engine's ensureScratch call to fail with a non-directory root.
    await NodeFS.rename(expectedScratchDir, expectedScratchDir + ".saved");
    await NodeFS.writeFile(expectedScratchDir, "unavailable");
    await expect(runtime.companion.dispatch({
      type: "start", mode: "blank", model: "another-model", prompt: "Cannot allocate",
    })).rejects.toThrow();
    expect(runtime.companion.getLastLaunchConfig()).toEqual(defaults);
    await expect(folder(blank1.subjectKey)).rejects.toThrow();
    expect(readTurns()).toHaveLength(5);
  }, 45_000);

  it("clears inherited lastLaunch model and thinking when blank launch explicitly passes empty strings while preserving CLI defaults when omitted", async () => {
    const dir = await makeTempDir("tomigarchy-reset-model-");
    const projectA = Path.join(dir, "project-alpha");
    await NodeFS.mkdir(projectA, { recursive: true });

    const stateFile = Path.join(dir, "state", "companion.json");
    const snapshotFile = Path.join(dir, "state", "snapshot.json");
    const settingsFile = Path.join(dir, "config", "companion-settings.json");

    const startedCalls: StartCall[] = [];
    const companion = createCompanion({ stateFile, snapshotFile, settingsFile });
    activeDisposers.push(() => companion.dispose());

    companion.setEngineStatus({
      connected: true,
      providers: [
        { instanceId: "codex:default", providerId: "codex", setupMode: "existing", status: "ready" },
      ],
    });
    companion.registerSourceHandlers("t3-engine", {
      start: recordStarts(startedCalls),
    });

    // 1. Real project launch sets lastLaunch model & thinking
    await companion.dispatch({
      type: "start",
      mode: "custom",
      cwd: projectA,
      providerInstanceId: "codex:default",
      model: "gpt-5.4",
      thinking: "high",
      prompt: "First run",
    });
    expect(companion.getLastLaunchConfig()).toMatchObject({
      cwd: projectA,
      model: "gpt-5.4",
      thinking: "high",
    });

    // 2. CLI-compatible blank launch omitting model/thinking inherits lastLaunch model & thinking
    await companion.dispatch({
      type: "start",
      mode: "blank",
      prompt: "CLI blank run",
    });
    expect(startedCalls[1]?.model).toBe("gpt-5.4");
    expect(startedCalls[1]?.thinking).toBe("high");

    // 3. UI Reset blank launch passing explicit empty model & thinking uses provider defaults without re-injecting lastLaunch
    await companion.dispatch({
      type: "start",
      mode: "blank",
      providerInstanceId: "codex:default",
      model: "",
      thinking: "",
      prompt: "Reset blank run",
    });
    expect(startedCalls[2]?.model).toBeUndefined();
    expect(startedCalls[2]?.thinking).toBe("");
    // Saved real workspace cwd is preserved even after Reset Scratch launch
    expect(companion.getLastLaunchConfig()?.cwd).toBe(projectA);
  });
});
