import * as NodeFS from "node:fs/promises";
import * as NodeOS from "node:os";
import * as NodePath from "node:path";
import { fileURLToPath } from "node:url";

import * as NodeCrypto from "@effect/platform-node/NodeCrypto";
import * as NodeServices from "@effect/platform-node/NodeServices";
import * as HostProcess from "@t3tools/shared/HostProcess";
import * as NetService from "@t3tools/shared/Net";
import {
  AuthAccessTokenType,
  AuthEnvironmentBootstrapTokenType,
  AuthTokenExchangeGrantType,
  CommandId,
  ProjectId,
  ProviderInstanceId,
  ThreadId,
} from "@t3tools/contracts";
import * as ConfigProvider from "effect/ConfigProvider";
import * as Effect from "effect/Effect";
import * as Fiber from "effect/Fiber";
import * as Layer from "effect/Layer";
import * as Option from "effect/Option";
import { afterEach, describe, expect, it } from "vite-plus/test";

import { resolveServerConfig } from "../../vendor/t3code/apps/server/src/cli/config.ts";
import * as ServerConfig from "../../vendor/t3code/apps/server/src/config.ts";
import { runServer } from "../../vendor/t3code/apps/server/src/server.ts";
import {
  startCompanionRuntime,
  type CompanionRuntime,
  type CompanionSnapshot,
} from "../src/index.ts";

const tempDirs: string[] = [];
const activeDisposers: Array<() => Promise<void>> = [];
const REPO_ROOT = NodePath.resolve(NodePath.dirname(fileURLToPath(import.meta.url)), "../..");
const FAKE_CODEX_BIN = NodePath.join(REPO_ROOT, "scripts/sandbox/fake-codex");

async function seedIsolatedFakeCodexSettings(settingsPath: string): Promise<void> {
  await NodeFS.mkdir(NodePath.dirname(settingsPath), { recursive: true });
  await NodeFS.writeFile(
    settingsPath,
    JSON.stringify({
      providerInstances: {
        codex: {
          driver: "codex",
          displayName: "Codex",
          enabled: true,
          config: { binaryPath: FAKE_CODEX_BIN },
        },
        claudeAgent: {
          driver: "claudeAgent",
          enabled: false,
          config: { binaryPath: "/bin/false" },
        },
      },
    }),
  );
}

async function makeTempDir(prefix: string): Promise<string> {
  const dir = await NodeFS.mkdtemp(NodePath.join(NodeOS.tmpdir(), prefix));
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

async function waitForFileJson<T>(filePath: string, timeoutMs = 10_000): Promise<T> {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    try {
      const raw = await NodeFS.readFile(filePath, "utf8");
      return JSON.parse(raw) as T;
    } catch {
      await new Promise((r) => setTimeout(r, 40));
    }
  }
  throw new Error(`Timed out waiting for runtime state file: ${filePath}`);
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

describe("Live headless T3 engine and external-local companion integration", () => {
  it("boots the managed headless Tomigarchy engine in isolated XDG directories, projects live threads without transcripts, and disposes cleanly", async () => {
    const root = await makeTempDir("tomigarchy-managed-engine-");
    const homeDir = NodePath.join(root, "home");
    const workspaceDir = NodePath.join(root, "workspace");
    await NodeFS.mkdir(homeDir, { recursive: true });
    await NodeFS.mkdir(workspaceDir, { recursive: true });
    await seedIsolatedFakeCodexSettings(NodePath.join(homeDir, ".config", "tomigarchy", "settings.json"));

    const runtime = await startCompanionRuntime({
      engine: {
        mode: "managed-headless",
        homeDir,
        cwd: workspaceDir,
      },
    });
    activeDisposers.push(() => runtime.dispose());

    await expect(
      runtime.companion.dispatch({
        type: "start",
        providerId: "unsupported-provider",
        cwd: workspaceDir,
        prompt: "",
      }),
    ).rejects.toMatchObject({ code: "capability_unavailable" });

    const connectedSnap = await waitForSnapshot(
      runtime,
      (s) =>
        s.engine.connected &&
        Boolean(s.engine.environmentId) &&
        Array.isArray(s.engine.providers) &&
        s.engine.providers.some((p) => p.instanceId === "codex" && p.status === "ready"),
    );
    expect(connectedSnap.engine.mode).toBe("managed-headless");
    expect(connectedSnap.engine.environmentId).toBe(runtime.environmentId);
    expect(connectedSnap.engine.providers?.some((p) => Boolean(p.instanceId) && Boolean(p.providerId))).toBe(
      true,
    );

    // Exercise generalized ProviderAdminCommand routing against the real headless engine
    await expect(runtime.companion.dispatch({
      type: "configureProvider",
      providerId: "claudeAgent",
      instanceId: "claude-work",
      setupMode: "existing",
    })).rejects.toMatchObject({ code: "capability_unavailable" });
    await runtime.companion.dispatch({
      type: "mutateProviderInstance",
      operation: "create",
      providerId: "claudeAgent",
      instanceId: "claude-work",
    });

    const configuredSnap = await waitForSnapshot(runtime, (s) =>
      Boolean(
        s.engine.providers?.some(
          (p) => p.instanceId === "claude-work" && p.providerId === "claudeAgent",
        ),
      ),
    );
    const claudeWork = configuredSnap.engine.providers!.find((p) => p.instanceId === "claude-work")!;
    expect(claudeWork.providerId).toBe("claudeAgent");
    expect(claudeWork.setupMode).toBe("existing");

    const cancelClaude = await runtime.companion.dispatch({
      type: "authCancel",
      providerId: "claudeAgent",
      instanceId: "claude-work",
    });
    expect(cancelClaude).toEqual({
      type: "auth_cancelled",
      providerId: "claudeAgent",
      instanceId: "claude-work",
    });

    // Verify isolated Tomigarchy XDG state was created and ~/.t3 was untouched
    await expect(
      NodeFS.access(NodePath.join(homeDir, ".local", "state", "tomigarchy", "statev2.sqlite")),
    ).resolves.toBeUndefined();
    await expect(NodeFS.access(NodePath.join(homeDir, ".t3"))).rejects.toThrow();

    // Start a managed thread via companion.dispatch({ type: "start", ... }) with deferStart so no external LLM call is needed
    const startResult = await runtime.companion.dispatch({
      type: "start",
      providerId: "codex",
      cwd: workspaceDir,
      prompt: "",
      title:
        "Live headless companion thread\nHidden second transcript line sk-proj-1234567890abcdefghij",
    });
    expect(startResult.type).toBe("started");
    if (startResult.type !== "started") {
      throw new Error("Expected started result");
    }

    const withThreadSnap = await waitForSnapshot(runtime, (s) =>
      s.subjects.some((subj) => subj.key.nativeId === startResult.subjectKey.nativeId),
    );
    const projected = withThreadSnap.subjects.find(
      (subj) => subj.key.nativeId === startResult.subjectKey.nativeId,
    )!;
    expect(projected.kind).toBe("agent-thread");
    expect(projected.coverage).toBe("managed");
    expect(projected.freshness).toBe("current");
    expect(projected.execution).toBe("idle");
    expect(projected.capabilities).toContain("prompt");
    expect(projected.capabilities).not.toContain("stop");
    expect(projected.title).toContain("Live headless companion thread");
    expect(JSON.stringify(withThreadSnap)).not.toContain("Hidden second transcript line");
    expect(JSON.stringify(withThreadSnap)).not.toContain("sk-proj-1234567890abcdefghij");

    // Stopping an idle thread must be rejected because stop is only available when running
    await expect(
      runtime.companion.dispatch({
        type: "stop",
        subjectKey: projected.key,
      }),
    ).rejects.toMatchObject({ code: "capability_unavailable" });

    // Reply to the live managed thread through the real engine dispatch path in steer and queue modes
    const promptResult = await runtime.companion.dispatch({
      type: "prompt",
      subjectKey: projected.key,
      text: "Please inspect the workspace",
      deliveryMode: "steer",
    });
    expect(promptResult.type).toBe("prompted");

    const promptQueueResult = await runtime.companion.dispatch({
      type: "prompt",
      subjectKey: projected.key,
      text: "Queue next inspection",
      deliveryMode: "queue",
    });
    expect(promptQueueResult.type).toBe("prompted");

    // Approving a request the engine never issued is rejected cleanly, not forwarded
    await expect(
      runtime.companion.dispatch({
        type: "approve",
        subjectKey: projected.key,
        turnId: "turn-never-issued",
        requestId: "req-never-issued",
        decision: "accept",
      }),
    ).rejects.toMatchObject({ code: "expired_attention_handle" });

    // Answering a request the engine never issued is rejected cleanly, not forwarded
    await expect(
      runtime.companion.dispatch({
        type: "answer",
        subjectKey: projected.key,
        turnId: "turn-never-issued",
        requestId: "req-never-issued",
        text: "5432",
      }),
    ).rejects.toMatchObject({ code: "expired_attention_handle" });
  }, 25_000);

  it("connects to an explicitly configured external-local T3 server without reading ~/.t3 and marks retained subjects stale on disconnect", async () => {
    const root = await makeTempDir("tomigarchy-external-engine-");
    const externalServerHome = NodePath.join(root, "external-server-home");
    const companionHome = NodePath.join(root, "companion-home");
    const workspaceDir = NodePath.join(root, "workspace");
    await NodeFS.mkdir(externalServerHome, { recursive: true });
    await NodeFS.mkdir(companionHome, { recursive: true });
    await NodeFS.mkdir(workspaceDir, { recursive: true });

    const externalEnv = { HOME: externalServerHome };
    const basePlatformLayer = Layer.mergeAll(
      NodeServices.layer,
      NodeCrypto.layer,
      NetService.layer,
      Layer.succeed(HostProcess.Platform, "linux"),
      Layer.succeed(HostProcess.HomeDirectory, externalServerHome),
      Layer.succeed(HostProcess.Environment, externalEnv),
      ConfigProvider.layer(ConfigProvider.fromEnv({ env: externalEnv })),
    );

    const externalBootstrapToken = "external-local-bootstrap-token-test-1234";
    const resolvedExternalConfig = await Effect.runPromise(
      resolveServerConfig(
        {
          mode: Option.some("desktop"),
          port: Option.some(0),
          host: Option.some("127.0.0.1"),
          baseDir: Option.some(NodePath.join(externalServerHome, "server-data")),
          cwd: Option.some(workspaceDir),
          devUrl: Option.none(),
          noBrowser: Option.some(true),
          bootstrapFd: Option.none(),
          autoBootstrapProjectFromCwd: Option.some(false),
          logWebSocketEvents: Option.some(false),
          tailscaleServeEnabled: Option.some(false),
          tailscaleServePort: Option.none(),
          lan: Option.some(false),
        },
        Option.none(),
        { startupPresentation: "browser" },
      ).pipe(Effect.provide(basePlatformLayer)),
    );
    const serverConfig: ServerConfig.ServerConfig["Service"] = {
      ...resolvedExternalConfig,
      desktopBootstrapToken: externalBootstrapToken,
    };
    await seedIsolatedFakeCodexSettings(serverConfig.settingsPath);

    const serverFiber = Effect.runFork(
      runServer.pipe(
        Effect.provideService(ServerConfig.ServerConfig, serverConfig),
        Effect.provide(basePlatformLayer),
      ),
    );
    let serverStopped = false;
    activeDisposers.push(async () => {
      if (!serverStopped) {
        serverStopped = true;
        await Effect.runPromise(Fiber.interrupt(serverFiber));
      }
    });

    const runtimeState = await waitForFileJson<{ origin: string; port: number }>(
      serverConfig.serverRuntimeStatePath,
    );

    // Exchange bootstrap credential for a standard bearer token over HTTP (as an external user/config would provide)
    const tokenResp = await fetch(`${runtimeState.origin}/oauth/token`, {
      method: "POST",
      headers: { "content-type": "application/x-www-form-urlencoded", connection: "close" },
      body: new URLSearchParams({
        grant_type: AuthTokenExchangeGrantType,
        subject_token: externalBootstrapToken,
        subject_token_type: AuthEnvironmentBootstrapTokenType,
        requested_token_type: AuthAccessTokenType,
        client_label: "External T3 Test Token",
      }),
    });
    expect(tokenResp.ok).toBe(true);
    const tokenJson = (await tokenResp.json()) as { access_token: string };

    const runtime = await startCompanionRuntime({
      companionOptions: { stateFile: NodePath.join(companionHome, "companion.json") },
      engine: {
        mode: "external-local",
        endpoint: runtimeState.origin,
        bearerToken: tokenJson.access_token,
      },
    });
    activeDisposers.push(() => runtime.dispose());

    await waitForSnapshot(
      runtime,
      (s) =>
        s.engine.mode === "external-local" &&
        s.engine.connected &&
        Boolean(s.engine.providers?.some((p) => p.instanceId === "codex" && p.status === "ready")),
    );

    // Seed a project and thread via companion start command against the external server
    const started = await runtime.companion.dispatch({
      type: "start",
      providerId: "codex",
      cwd: workspaceDir,
      prompt: "",
      title: "External local thread",
    });
    if (started.type !== "started") {
      throw new Error("Expected started result");
    }

    const liveSnap = await waitForSnapshot(
      runtime,
      (s) =>
        s.engine.mode === "external-local" &&
        s.engine.connected &&
        s.subjects.some(
          (subj) =>
            subj.key.nativeId === started.subjectKey.nativeId && subj.freshness === "current",
        ),
    );
    expect(liveSnap.subjects).toHaveLength(1);
    expect(JSON.stringify(liveSnap)).not.toContain(tokenJson.access_token);

    // Stop external server -> companion survives without crashing and marks retained subject stale!
    serverStopped = true;
    await Effect.runPromise(Fiber.interrupt(serverFiber));

    const staleSnap = await waitForSnapshot(
      runtime,
      (s) =>
        !s.engine.connected &&
        s.subjects.some(
          (subj) => subj.key.nativeId === started.subjectKey.nativeId && subj.freshness === "stale",
        ),
    );
    expect(staleSnap.aggregate.freshness).toBe("stale");
    expect(staleSnap.aggregate.hasStaleSubjects).toBe(true);
    expect(staleSnap.subjects[0]!.capabilities).not.toContain("prompt");
    expect(staleSnap.subjects[0]!.capabilities).not.toContain("approve");

    // Verify ProjectId / ThreadId / CommandId / ProviderInstanceId imports stay exercised cleanly
    expect(typeof ProjectId.make("proj-check")).toBe("string");
    expect(typeof ThreadId.make("thread-check")).toBe("string");
    expect(typeof CommandId.make("cmd-check")).toBe("string");
    expect(typeof ProviderInstanceId.make("codex")).toBe("string");
  }, 45_000);

  it("handles mid-turn steer, queue, and stop -> interrupted outcome against the live headless T3 engine", async () => {
    const root = await makeTempDir("tomigarchy-running-turn-");
    const homeDir = NodePath.join(root, "home");
    const workspaceDir = NodePath.join(root, "workspace");
    const binDir = NodePath.join(root, "bin");
    const logPath = NodePath.join(root, "mock-codex-rpc.ndjson");
    await NodeFS.mkdir(homeDir, { recursive: true });
    await NodeFS.mkdir(workspaceDir, { recursive: true });
    await NodeFS.mkdir(binDir, { recursive: true });

    const mockCodexPath = NodePath.join(binDir, "codex");
    const mockCodexScript = `#!${process.execPath}
const fs = require("node:fs");
const readline = require("node:readline");

const args = process.argv.slice(2);
if (args[0] === "--version") {
  process.stdout.write("codex-cli 0.166.0\\n");
  process.exit(0);
}
if (args.includes("--help")) {
  process.stdout.write("Usage: codex app-server\\n");
  process.exit(0);
}

const logPath = process.env.T3_MOCK_CODEX_LOG;
const record = (entry) => {
  if (logPath) fs.appendFileSync(logPath, JSON.stringify(entry) + "\\n");
};
const write = (msg) => process.stdout.write(JSON.stringify(msg) + "\\n");

let activeThreadId = "codex-mock-thread-1";
let activeTurn = null;
let turnCount = 0;

const rl = readline.createInterface({ input: process.stdin });
rl.on("close", () => process.exit(0));
rl.on("line", (line) => {
  let msg;
  try { msg = JSON.parse(line); } catch { return; }
  const { id, method, params } = msg;
  if (method) record({ method, params });

  if (method === "initialize") {
    write({ id, result: { userAgent: "tomigarchy-mock/0.166.0", codexHome: "/tmp", platformFamily: "unix", platformOs: "linux" } });
    return;
  }
  if (method === "account/read") {
    write({ id, result: { account: { type: "apiKey" }, requiresOpenaiAuth: false } });
    return;
  }
  if (method === "skills/list" || method === "model/list") {
    write({ id, result: { data: [] } });
    return;
  }
  if (method === "thread/start") {
    const cwd = (params && params.cwd) || process.env.T3_MOCK_CODEX_CWD || "/tmp";
    write({
      id,
      result: {
        thread: {
          id: activeThreadId,
          extra: null,
          sessionId: activeThreadId,
          forkedFromId: null,
          parentThreadId: null,
          preview: "",
          projectId: null,
          ephemeral: false,
          historyMode: "legacy",
          modelProvider: "openai",
          createdAt: 1785898342,
          updatedAt: 1785898342,
          recencyAt: 1785898342,
          status: { type: "idle" },
          path: "/tmp/mock-rollout.jsonl",
          cwd,
          cliVersion: "0.166.0",
          source: "vscode",
          canAcceptDirectInput: true,
          threadSource: null,
          agentNickname: null,
          agentRole: null,
          gitInfo: null,
          name: null,
          turns: [],
        },
        model: "gpt-5.3-codex",
        modelProvider: "openai",
        serviceTier: "default",
        cwd,
        runtimeWorkspaceRoots: [cwd],
        instructionSources: [],
        approvalPolicy: "on-request",
        approvalsReviewer: "auto_review",
        sandbox: { type: "workspaceWrite", writableRoots: [], networkAccess: false, excludeTmpdirEnvVar: false, excludeSlashTmp: false },
        activePermissionProfile: null,
        reasoningEffort: "high",
        multiAgentMode: "explicitRequestOnly",
      },
    });
    return;
  }
  if (method === "turn/start") {
    turnCount += 1;
    const turnId = "mock-turn-" + turnCount;
    activeTurn = { id: turnId, items: [], itemsView: "notLoaded", status: "inProgress", error: null, startedAt: 1785898342, completedAt: null, durationMs: null };
    write({ id, result: { turn: { ...activeTurn, startedAt: null } } });
    write({ jsonrpc: "2.0", method: "thread/status/changed", params: { threadId: activeThreadId, status: { type: "active", activeFlags: [] } } });
    write({ jsonrpc: "2.0", method: "turn/started", params: { threadId: activeThreadId, turn: activeTurn } });
    return;
  }
  if (method === "turn/steer") {
    write({ id, result: { turnId: params?.expectedTurnId || activeTurn?.id || "mock-turn-1" } });
    return;
  }
  if (method === "turn/interrupt") {
    const turn = activeTurn ?? { id: params?.turnId || "mock-turn-1", items: [], itemsView: "notLoaded", status: "interrupted", error: null, startedAt: 1785898342, completedAt: 1785898350, durationMs: 8000 };
    activeTurn = null;
    write({ id, result: {} });
    write({ jsonrpc: "2.0", method: "thread/status/changed", params: { threadId: activeThreadId, status: { type: "idle" } } });
    write({
      jsonrpc: "2.0",
      method: "turn/completed",
      params: {
        threadId: activeThreadId,
        turn: { ...turn, status: "interrupted", completedAt: 1785898350, durationMs: 8000 },
      },
    });
    return;
  }
  if (id !== undefined) {
    write({ id, result: {} });
  }
});
`;
    await NodeFS.writeFile(mockCodexPath, mockCodexScript, { mode: 0o755 });

    const runtime = await startCompanionRuntime({
      engine: {
        mode: "managed-headless",
        homeDir,
        cwd: workspaceDir,
        env: {
          PATH: `${binDir}:${process.env.PATH ?? ""}`,
          T3_MOCK_CODEX_LOG: logPath,
          T3_MOCK_CODEX_CWD: workspaceDir,
        },
      },
    });
    activeDisposers.push(() => runtime.dispose());

    await waitForSnapshot(runtime, (s) => s.engine.connected && Boolean(s.engine.environmentId));

    const codexHomeDir = NodePath.join(homeDir, ".codex");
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
      prompt: "Long running turn for steer and stop",
      title: "Running mock Codex turn",
    });
    expect(started.type).toBe("started");
    if (started.type !== "started") throw new Error("Expected started result");

    const runningSnap = await waitForSnapshot(
      runtime,
      (s) =>
        s.subjects.some(
          (subj) =>
            subj.key.nativeId === started.subjectKey.nativeId &&
            subj.execution === "running" &&
            subj.capabilities.includes("stop"),
        ),
      15_000,
    );
    const runningSubject = runningSnap.subjects.find(
      (subj) => subj.key.nativeId === started.subjectKey.nativeId,
    )!;
    expect(runningSubject.capabilities).toContain("prompt");
    expect(runningSubject.capabilities).toContain("stop");

    const readRpcMethods = async (): Promise<Array<{ method: string; params?: any }>> => {
      try {
        const raw = await NodeFS.readFile(logPath, "utf8");
        return raw
          .trim()
          .split("\n")
          .filter(Boolean)
          .map((line) => JSON.parse(line));
      } catch {
        return [];
      }
    };

    const waitForRpcMethod = async (method: string, timeoutMs = 10_000) => {
      const rpcDeadline = Date.now() + timeoutMs;
      while (Date.now() < rpcDeadline) {
        const rpcs = await readRpcMethods();
        if (rpcs.some((r) => r.method === method)) {
          return;
        }
        await new Promise((r) => setTimeout(r, 30));
      }
      throw new Error(`Timed out waiting for mock Codex RPC method: ${method}`);
    };

    // Wait for Codex app-server to start the turn and for T3 engine to promote the run to 'running'
    await waitForRpcMethod("turn/start");

    // 1. Mid-turn steer calls turn/steer on the live active turn without starting a new turn
    let steerResult: Awaited<ReturnType<typeof runtime.companion.dispatch>> | undefined;
    const steerDeadline = Date.now() + 5_000;
    while (true) {
      try {
        steerResult = await runtime.companion.dispatch({
          type: "prompt",
          subjectKey: runningSubject.key,
          text: "Focus on error handling first",
          deliveryMode: "steer",
        });
        break;
      } catch (err: any) {
        if (
          Date.now() < steerDeadline &&
          typeof err?.message === "string" &&
          err.message.includes("cannot be steered")
        ) {
          await new Promise((r) => setTimeout(r, 50));
          continue;
        }
        throw err;
      }
    }
    expect(steerResult.type).toBe("prompted");

    await waitForRpcMethod("turn/steer");

    // 2. Mid-turn queue holds follow-up while turn stays active (no second turn/steer or turn/start yet)
    const queueResult = await runtime.companion.dispatch({
      type: "prompt",
      subjectKey: runningSubject.key,
      text: "Then summarize findings",
      deliveryMode: "queue",
    });
    expect(queueResult.type).toBe("prompted");
    await new Promise((r) => setTimeout(r, 150));

    const rpcsBeforeStop = await readRpcMethods();
    expect(rpcsBeforeStop.filter((r) => r.method === "turn/start")).toHaveLength(1);
    expect(rpcsBeforeStop.filter((r) => r.method === "turn/steer")).toHaveLength(1);

    // 3. Stop interrupts the running turn cleanly and emits unread interrupted outcome
    const stopResult = await runtime.companion.dispatch({
      type: "stop",
      subjectKey: runningSubject.key,
    });
    expect(stopResult.type).toBe("stopped");

    const interruptedSnap = await waitForSnapshot(
      runtime,
      (s) =>
        s.subjects.some(
          (subj) =>
            subj.key.nativeId === started.subjectKey.nativeId &&
            subj.execution === "idle" &&
            !subj.capabilities.includes("stop") &&
            subj.unreadOutcome?.result === "interrupted",
        ),
      15_000,
    );
    const interruptedSubject = interruptedSnap.subjects.find(
      (subj) => subj.key.nativeId === started.subjectKey.nativeId,
    )!;
    expect(interruptedSubject.unreadOutcome).toMatchObject({
      result: "interrupted",
      unread: true,
    });
    expect(interruptedSubject.capabilities).not.toContain("stop");

    const rpcsAfterStop = await readRpcMethods();
    expect(rpcsAfterStop.some((r) => r.method === "turn/interrupt")).toBe(true);
  }, 30_000);

  it("mutates multiple provider instances on the live engine, persists default instance across restarts, resolves explicit vs default starts, and never leaks env secrets", async () => {
    const root = await makeTempDir("tomigarchy-multi-account-live-");
    const homeDir = NodePath.join(root, "home");
    const workspaceDir = NodePath.join(root, "workspace");
    const customBinDir = NodePath.join(root, "custom-bin");
    const emptyPathDir = NodePath.join(root, "empty-path");
    const codexWorkHome = NodePath.join(homeDir, ".codex-work");
    const codexPersonalHome = NodePath.join(homeDir, ".codex-personal");
    const snapshotFile = NodePath.join(homeDir, "snapshot.json");
    const stateFile = NodePath.join(homeDir, "companion.json");
    const settingsFile = NodePath.join(homeDir, "companion-settings.json");

    await Promise.all([
      NodeFS.mkdir(homeDir, { recursive: true }),
      NodeFS.mkdir(workspaceDir, { recursive: true }),
      NodeFS.mkdir(customBinDir, { recursive: true }),
      NodeFS.mkdir(emptyPathDir, { recursive: true }),
      NodeFS.mkdir(codexWorkHome, { recursive: true }),
      NodeFS.mkdir(codexPersonalHome, { recursive: true }),
    ]);

    const probeLog = NodePath.join(root, "provider-probes.jsonl");
    const mockCodexPath = NodePath.join(customBinDir, "codex");
    const mockCodexScript = `#!${process.execPath}
const readline = require("node:readline");
require("node:fs").appendFileSync(${JSON.stringify(probeLog)}, JSON.stringify({
  home: process.env.CODEX_HOME,
  hasWorkCredential: process.env.WORK_ACCOUNT_TOKEN === "sk-ant-live-secret-987654321",
}) + "\\n");
const args = process.argv.slice(2);
if (args[0] === "--version") {
  process.stdout.write("codex-cli 0.166.0\\n");
  process.exit(0);
}
if (args.includes("--help")) {
  process.stdout.write("Usage: codex app-server\\n");
  process.exit(0);
}
const rl = readline.createInterface({ input: process.stdin });
rl.on("close", () => process.exit(0));
rl.on("line", (line) => {
  let msg;
  try { msg = JSON.parse(line); } catch { return; }
  const { id, method, params } = msg;
  if (method === "initialize") {
    process.stdout.write(JSON.stringify({ id, result: { userAgent: "tomigarchy-mock/0.166.0", codexHome: "/tmp", platformFamily: "unix", platformOs: "linux" } }) + "\\n");
  } else if (method === "account/read") {
    process.stdout.write(JSON.stringify({ id, result: { account: { type: "apiKey" }, requiresOpenaiAuth: false } }) + "\\n");
  } else if (method === "skills/list") {
    process.stdout.write(JSON.stringify({ id, result: { data: [] } }) + "\\n");
  } else if (method === "model/list") {
    process.stdout.write(JSON.stringify({ id, result: { data: [{ id: "gpt-5.3-codex", model: "gpt-5.3-codex", displayName: "GPT-5.3 Codex", description: "Mock", hidden: false, isDefault: true, defaultReasoningEffort: "medium", supportedReasoningEfforts: [{ reasoningEffort: "medium", description: "Medium" }] }] } }) + "\\n");
  } else if (method === "config/read") {
    process.stdout.write(JSON.stringify({ id, result: { config: {}, origins: {}, layers: null } }) + "\\n");
  } else if (method === "thread/start") {
    const cwd = (params && params.cwd) || "/tmp";
    process.stdout.write(JSON.stringify({
      id,
      result: {
        thread: {
          id: "mock-thread-multi",
          extra: null,
          sessionId: "mock-thread-multi",
          forkedFromId: null,
          parentThreadId: null,
          preview: "",
          projectId: null,
          ephemeral: false,
          historyMode: "legacy",
          modelProvider: "openai",
          createdAt: 1785898342,
          updatedAt: 1785898342,
          recencyAt: 1785898342,
          status: { type: "idle" },
          path: "/tmp/mock-rollout.jsonl",
          cwd,
          cliVersion: "0.166.0",
          source: "vscode",
          canAcceptDirectInput: true,
          threadSource: null,
          agentNickname: null,
          agentRole: null,
          gitInfo: null,
          name: null,
          turns: [],
        },
        model: "gpt-5.3-codex",
        modelProvider: "openai",
        serviceTier: "default",
        cwd,
        runtimeWorkspaceRoots: [cwd],
        instructionSources: [],
        approvalPolicy: "on-request",
        approvalsReviewer: "auto_review",
        sandbox: { type: "workspaceWrite", writableRoots: [], networkAccess: false, excludeTmpdirEnvVar: false, excludeSlashTmp: false },
        activePermissionProfile: null,
        reasoningEffort: "high",
        multiAgentMode: "explicitRequestOnly",
      },
    }) + "\\n");
  } else if (id !== undefined) {
    process.stdout.write(JSON.stringify({ id, result: {} }) + "\\n");
  }
});
`;
    await NodeFS.writeFile(mockCodexPath, mockCodexScript, { mode: 0o755 });

    const logs: string[] = [];
    const secretApiKey = "sk-ant-live-secret-987654321";
    const engineSettingsPath = NodePath.join(root, "engine", "config", "settings.json");
    await NodeFS.mkdir(NodePath.dirname(engineSettingsPath), { recursive: true });
    await NodeFS.writeFile(
      engineSettingsPath,
      JSON.stringify({
        providerInstances: {
          codex: {
            driver: "codex",
            displayName: "Codex",
            enabled: true,
            config: { binaryPath: "/bin/false" },
          },
          claudeAgent: {
            driver: "claudeAgent",
            enabled: false,
            config: { binaryPath: "/bin/false" },
          },
        },
      }),
    );

    const bootRuntime = async () => {
      const rt = await startCompanionRuntime({
        companionOptions: {
          snapshotFile,
          stateFile,
          settingsFile,
          onLog: (entry) => logs.push(JSON.stringify(entry)),
        },
        engine: {
          mode: "managed-headless",
          homeDir,
          baseDir: NodePath.join(root, "engine"),
          cwd: workspaceDir,
          env: {
            PATH: emptyPathDir,
          },
        },
      });
      activeDisposers.push(() => rt.dispose());
      await waitForSnapshot(rt, (s) => s.engine.connected && Boolean(s.engine.environmentId));
      return rt;
    };

    const runtime1 = await bootRuntime();

    // 1. Create two Codex instances + one Claude instance with sensitive ANTHROPIC_API_KEY
    const createWorkResp = await runtime1.companion.dispatch({
      type: "mutateProviderInstance",
      operation: "create",
      providerId: "codex",
      instanceId: "codex-work",
      displayName: "Codex Work Initial",
      accentColor: "#123456",
      environment: [{ name: "WORK_ACCOUNT_TOKEN", value: secretApiKey, sensitive: true }],
      setupMode: "existing",
      binaryPath: mockCodexPath,
      homePath: codexWorkHome,
    });
    expect(createWorkResp).toEqual({
      type: "provider_instance_mutated",
      operation: "create",
      providerId: "codex",
      instanceId: "codex-work",
    });

    const readWorkProfile = async () =>
      JSON.parse(await NodeFS.readFile(engineSettingsPath, "utf8")).providerInstances["codex-work"];
    const originalWorkProfile = await readWorkProfile();

    // Duplicate create is rejected
    await expect(
      runtime1.companion.dispatch({
        type: "mutateProviderInstance",
        operation: "create",
        providerId: "codex",
        instanceId: "codex-work",
        displayName: "Duplicate Work",
      }),
    ).rejects.toThrow();

    await NodeFS.writeFile(probeLog, "");
    // Metadata-only updates retain engine-owned credentials and launch settings.
    await runtime1.companion.dispatch({
      type: "mutateProviderInstance",
      operation: "upsert",
      providerId: "codex",
      instanceId: "codex-work",
      displayName: "Codex Work",
    });

    expect(await readWorkProfile()).toEqual({ ...originalWorkProfile, displayName: "Codex Work" });

    await runtime1.companion.dispatch({
      type: "configureProvider",
      providerId: "codex",
      instanceId: "codex-work",
      setupMode: "existing",
    });
    expect(await readWorkProfile()).toEqual({ ...originalWorkProfile, displayName: "Codex Work" });
    const probes = (await NodeFS.readFile(probeLog, "utf8")).trim().split("\n").map((line) => JSON.parse(line));
    expect(probes).toContainEqual({ home: codexWorkHome, hasWorkCredential: true });

    await runtime1.companion.dispatch({
      type: "mutateProviderInstance",
      operation: "create",
      providerId: "codex",
      instanceId: "codex-personal",
      displayName: "Codex Personal",
      setupMode: "existing",
      binaryPath: mockCodexPath,
      homePath: codexPersonalHome,
    });

    await runtime1.companion.dispatch({
      type: "mutateProviderInstance",
      operation: "create",
      providerId: "claudeAgent",
      instanceId: "claude-work",
      displayName: "Claude Work",
      binaryPath: "/bin/false",
      environment: [
        { name: "ANTHROPIC_API_KEY", value: secretApiKey, sensitive: true },
      ],
    });

    const multiSnap = await waitForSnapshot(
      runtime1,
      (s) =>
        Boolean(s.engine.providers?.some((p) => p.instanceId === "codex-work" && p.status === "ready")) &&
        Boolean(s.engine.providers?.some((p) => p.instanceId === "codex-personal" && p.status === "ready")) &&
        Boolean(s.engine.providers?.some((p) => p.instanceId === "claude-work")),
      15_000,
    );

    const workProvider = multiSnap.engine.providers!.find((p) => p.instanceId === "codex-work");
    const personalProvider = multiSnap.engine.providers!.find((p) => p.instanceId === "codex-personal");
    const claudeProvider = multiSnap.engine.providers!.find((p) => p.instanceId === "claude-work");
    expect(workProvider).toMatchObject({
      instanceId: "codex-work",
      providerId: "codex",
      label: "Codex Work",
      status: "ready",
    });
    expect(personalProvider).toMatchObject({
      instanceId: "codex-personal",
      providerId: "codex",
      label: "Codex Personal",
      status: "ready",
    });
    expect(claudeProvider).toMatchObject({
      instanceId: "claude-work",
      providerId: "claudeAgent",
      label: "Claude Work",
    });

    // Verify no plaintext secret leaked in companion files, T3 settings.json, snapshot, or logs
    const t3SettingsRaw = await NodeFS.readFile(engineSettingsPath, "utf8");
    expect(t3SettingsRaw).not.toContain(secretApiKey);
    expect(await NodeFS.readFile(snapshotFile, "utf8")).not.toContain(secretApiKey);
    expect(logs.join("\n")).not.toContain(secretApiKey);

    // 2. Persist defaultProviderInstanceId and verify survival across companion restart
    await runtime1.companion.dispatch({
      type: "setDefaultProviderInstance",
      providerInstanceId: "codex-work",
    });
    expect(runtime1.companion.getSettings()).toEqual({ defaultProviderInstanceId: "codex-work" });
    await runtime1.dispose();

    const runtime2 = await bootRuntime();
    expect(runtime2.companion.getSettings()).toEqual({ defaultProviderInstanceId: "codex-work" });
    const rebootSnap = await waitForSnapshot(
      runtime2,
      (s) =>
        s.settings?.defaultProviderInstanceId === "codex-work" &&
        Boolean(s.engine.providers?.some((p) => p.instanceId === "codex-work" && p.status === "ready")) &&
        Boolean(s.engine.providers?.some((p) => p.instanceId === "codex-personal" && p.status === "ready")),
      15_000,
    );
    expect(rebootSnap.settings?.defaultProviderInstanceId).toBe("codex-work");

    // 3. Start omitting providerInstanceId resolves to persisted default (codex-work)
    const defaultStart = await runtime2.companion.dispatch({
      type: "start",
      cwd: workspaceDir,
      prompt: "",
      title: "Default Work Thread",
    });
    expect(defaultStart.type).toBe("started");
    if (defaultStart.type !== "started") throw new Error("Expected started result");
    expect(defaultStart.subjectKey.providerId).toBe("codex");
    expect(defaultStart.subjectKey.providerInstanceId).toBe("codex-work");

    await waitForSnapshot(runtime2, (s) =>
      s.subjects.some(
        (subj) =>
          subj.key.nativeId === defaultStart.subjectKey.nativeId &&
          subj.key.providerId === "codex" &&
          subj.key.providerInstanceId === "codex-work",
      ),
    );

    // 4. Start with explicit providerInstanceId overrides the default
    const explicitStart = await runtime2.companion.dispatch({
      type: "start",
      providerId: "codex",
      providerInstanceId: "codex-personal",
      cwd: workspaceDir,
      prompt: "",
      title: "Explicit Personal Thread",
    });
    expect(explicitStart.type).toBe("started");
    if (explicitStart.type !== "started") throw new Error("Expected started result");
    expect(explicitStart.subjectKey.providerId).toBe("codex");
    expect(explicitStart.subjectKey.providerInstanceId).toBe("codex-personal");

    // The sandbox can make built-in Codex ready. Leave Personal as the only healthy fallback.
    await runtime2.companion.dispatch({
      type: "mutateProviderInstance",
      operation: "upsert",
      providerId: "codex",
      instanceId: "codex",
      enabled: false,
    });
    await waitForSnapshot(
      runtime2,
      (s) => Boolean(s.engine.providers?.some((p) => p.instanceId === "codex" && p.status === "disabled")),
      10_000,
    );

    // 5. Removing default instance clears preferred default and falls back to first healthy instance (codex-personal)
    await runtime2.companion.dispatch({
      type: "mutateProviderInstance",
      operation: "remove",
      instanceId: "codex-work",
    });
    expect(runtime2.companion.getSettings().defaultProviderInstanceId).toBeUndefined();

    await waitForSnapshot(
      runtime2,
      (s) => !s.engine.providers?.some((p) => p.instanceId === "codex-work"),
      10_000,
    );

    const fallbackStart = await runtime2.companion.dispatch({
      type: "start",
      cwd: workspaceDir,
      prompt: "",
      title: "Fallback Healthy Thread",
    });
    expect(fallbackStart.type).toBe("started");
    if (fallbackStart.type !== "started") throw new Error("Expected started result");
    expect(fallbackStart.subjectKey.providerId).toBe("codex");
    expect(fallbackStart.subjectKey.providerInstanceId).toBe("codex-personal");

    // 6. Upserting a disabled instance without `enabled` preserves its disabled state
    await runtime2.companion.dispatch({
      type: "mutateProviderInstance",
      operation: "create",
      providerId: "codex",
      instanceId: "codex-disabled",
      displayName: "Codex Disabled",
      enabled: false,
      setupMode: "existing",
      binaryPath: mockCodexPath,
      homePath: codexPersonalHome,
    });
    await waitForSnapshot(
      runtime2,
      (s) =>
        Boolean(
          s.engine.providers?.some(
            (p) =>
              p.instanceId === "codex-disabled" &&
              p.label === "Codex Disabled" &&
              p.status === "disabled",
          ),
        ),
      10_000,
    );

    await runtime2.companion.dispatch({
      type: "mutateProviderInstance",
      operation: "upsert",
      providerId: "codex",
      instanceId: "codex-disabled",
      displayName: "Codex Disabled Renamed",
    });
    const disabledAfterUpsert = await waitForSnapshot(
      runtime2,
      (s) =>
        Boolean(
          s.engine.providers?.some(
            (p) => p.instanceId === "codex-disabled" && p.label === "Codex Disabled Renamed",
          ),
        ),
      10_000,
    );
    const disabledProvider = disabledAfterUpsert.engine.providers!.find(
      (p) => p.instanceId === "codex-disabled",
    );
    expect(disabledProvider?.status).toBe("disabled");
  }, 45_000);

  it("orchestrates full Claude Code thread lifecycle via live headless T3 engine: CLI/SDK probe, instance binding, acceptForSession & decline tool approvals, AskUserQuestion answering, and turn completion", async () => {
    const root = await makeTempDir("tomigarchy-claude-lifecycle-");
    const homeDir = NodePath.join(root, "home");
    const workspaceDir = NodePath.join(root, "workspace");
    const binDir = NodePath.join(root, "bin");
    const claudeWorkHome = NodePath.join(homeDir, ".claude-work");
    const eventLogPath = NodePath.join(root, "mock-claude-events.ndjson");
    const snapshotFile = NodePath.join(homeDir, "snapshot.json");
    const secretApiKey = "sk-ant-claude-work-secret-777777";

    await Promise.all([
      NodeFS.mkdir(homeDir, { recursive: true }),
      NodeFS.mkdir(workspaceDir, { recursive: true }),
      NodeFS.mkdir(binDir, { recursive: true }),
      NodeFS.mkdir(claudeWorkHome, { recursive: true }),
    ]);

    const mockClaudePath = NodePath.join(binDir, "claude");
    const mockClaudeScript = `#!${process.execPath}
const fs = require("node:fs");
const readline = require("node:readline");

const args = process.argv.slice(2);
const logPath = process.env.T3_MOCK_CLAUDE_LOG;
const record = (entry) => {
  if (logPath) fs.appendFileSync(logPath, JSON.stringify(entry) + "\\n");
};
const write = (msg) => process.stdout.write(JSON.stringify(msg) + "\\n");

if (args.includes("--version")) {
  record({ kind: "version", configDir: process.env.CLAUDE_CONFIG_DIR ?? null, hasApiKey: Boolean(process.env.ANTHROPIC_API_KEY) });
  process.stdout.write("2.1.305 (Claude Code)\\n");
  process.exit(0);
}

const argValue = (flag) => {
  const idx = args.indexOf(flag);
  return idx !== -1 && idx + 1 < args.length ? args[idx + 1] : null;
};

const sessionId = argValue("--session-id") || argValue("--resume") || "claude-mock-session-1";
const model = argValue("--model") || "claude-opus-5-5";
const permissionMode = argValue("--permission-mode") || "default";

record({
  kind: "spawn",
  args,
  model,
  permissionMode,
  configDir: process.env.CLAUDE_CONFIG_DIR ?? null,
  hasWorkApiKey: process.env.ANTHROPIC_API_KEY === ${JSON.stringify(secretApiKey)},
});

const rl = readline.createInterface({ input: process.stdin });
let stage = "idle";

rl.on("line", (line) => {
  if (!line.trim()) return;
  let msg;
  try {
    msg = JSON.parse(line);
  } catch {
    return;
  }

  if (msg.type === "control_request") {
    const req = msg.request || {};
    record({ kind: "control_request", subtype: req.subtype, requestId: msg.request_id });
    if (req.subtype === "initialize") {
      const hasApiKey = Boolean(process.env.ANTHROPIC_API_KEY);
      write({
        type: "control_response",
        response: {
          subtype: "success",
          request_id: msg.request_id,
          response: {
            commands: [],
            output_style: "default",
            available_output_styles: ["default"],
            models: [
              { value: "claude-opus-5-5", displayName: "Claude Opus 5.5", description: "Default Opus" },
              { value: "claude-sonnet-5-5", displayName: "Claude Sonnet 5.5", description: "Default Sonnet" },
            ],
            account: hasApiKey
              ? {
                  tokenSource: "apiKey",
                  apiKeySource: "env",
                  apiProvider: "firstParty",
                }
              : {
                  email: "cli-user@example.com",
                  subscriptionType: "claudeMaxSubscription",
                  tokenSource: "oauth",
                  apiProvider: "firstParty",
                },
          },
        },
      });
      return;
    }
    if (req.subtype === "get_usage") {
      write({
        type: "control_response",
        response: {
          subtype: "success",
          request_id: msg.request_id,
          response: { rate_limits_available: false },
        },
      });
      return;
    }
    if (req.subtype === "mcp_set_servers") {
      write({
        type: "control_response",
        response: {
          subtype: "success",
          request_id: msg.request_id,
          response: { added: [], removed: [], errors: {} },
        },
      });
      return;
    }
    write({
      type: "control_response",
      response: {
        subtype: "success",
        request_id: msg.request_id,
        response: {},
      },
    });
    return;
  }

  if (msg.type === "user" && stage === "idle") {
    stage = "awaiting_bash";
    record({ kind: "user_message", sessionId });
    write({
      type: "system",
      subtype: "init",
      session_id: sessionId,
      model,
      tools: ["Bash", "Edit", "AskUserQuestion"],
      permissionMode,
      cwd: process.cwd(),
      uuid: "uuid-init-1",
    });
    write({
      type: "assistant",
      session_id: sessionId,
      parent_tool_use_id: null,
      uuid: "uuid-asst-bash",
      message: {
        id: "msg-bash-1",
        type: "message",
        role: "assistant",
        model,
        content: [
          {
            type: "tool_use",
            id: "toolu_bash_1",
            name: "Bash",
            input: { command: "pnpm test" },
          },
        ],
      },
    });
    write({
      type: "control_request",
      request_id: "ctrl_bash_1",
      request: {
        subtype: "can_use_tool",
        tool_name: "Bash",
        tool_use_id: "toolu_bash_1",
        input: { command: "pnpm test" },
        decision_reason: "Run project unit tests",
        permission_suggestions: [
          {
            type: "addRules",
            rules: [{ toolName: "Bash", ruleContent: "pnpm test" }],
            behavior: "allow",
            destination: "session",
          },
        ],
      },
    });
    return;
  }

  if (msg.type === "control_response") {
    const resp = msg.response || {};
    record({
      kind: "control_response_received",
      requestId: resp.request_id,
      subtype: resp.subtype,
      payload: resp.response,
    });

    if (resp.request_id === "ctrl_bash_1" && stage === "awaiting_bash") {
      stage = "awaiting_edit";
      write({
        type: "assistant",
        session_id: sessionId,
        parent_tool_use_id: null,
        uuid: "uuid-asst-edit",
        message: {
          id: "msg-edit-1",
          type: "message",
          role: "assistant",
          model,
          content: [
            {
              type: "tool_use",
              id: "toolu_edit_1",
              name: "Edit",
              input: { file_path: "src/app.ts", old_string: "foo", new_string: "bar" },
            },
          ],
        },
      });
      write({
        type: "control_request",
        request_id: "ctrl_edit_1",
        request: {
          subtype: "can_use_tool",
          tool_name: "Edit",
          tool_use_id: "toolu_edit_1",
          input: { file_path: "src/app.ts", old_string: "foo", new_string: "bar" },
          decision_reason: "Update src/app.ts",
        },
      });
      return;
    }

    if (resp.request_id === "ctrl_edit_1" && stage === "awaiting_edit") {
      stage = "awaiting_question";
      const questions = [
        {
          question: "Which test runner should I use?",
          header: "Test Runner",
          options: [
            { label: "Vitest", description: "Fast Vite-native runner" },
            { label: "Node Test", description: "Built-in node:test" },
          ],
          multiSelect: false,
        },
      ];
      write({
        type: "assistant",
        session_id: sessionId,
        parent_tool_use_id: null,
        uuid: "uuid-asst-ask",
        message: {
          id: "msg-ask-1",
          type: "message",
          role: "assistant",
          model,
          content: [
            {
              type: "tool_use",
              id: "toolu_ask_1",
              name: "AskUserQuestion",
              input: { questions },
            },
          ],
        },
      });
      write({
        type: "control_request",
        request_id: "ctrl_ask_1",
        request: {
          subtype: "can_use_tool",
          tool_name: "AskUserQuestion",
          tool_use_id: "toolu_ask_1",
          input: { questions },
        },
      });
      return;
    }

    if (resp.request_id === "ctrl_ask_1" && stage === "awaiting_question") {
      stage = "completed";
      write({
        type: "assistant",
        session_id: sessionId,
        parent_tool_use_id: null,
        uuid: "uuid-asst-done",
        message: {
          id: "msg-done-1",
          type: "message",
          role: "assistant",
          model,
          content: [{ type: "text", text: "Completed Claude turn after approvals and answer." }],
        },
      });
      write({
        type: "result",
        subtype: "success",
        is_error: false,
        duration_ms: 150,
        duration_api_ms: 100,
        num_turns: 1,
        result: "Completed Claude turn after approvals and answer.",
        session_id: sessionId,
        total_cost_usd: 0,
        usage: { input_tokens: 10, output_tokens: 20 },
        uuid: "uuid-result-1",
      });
    }
  }
});
`;
    await NodeFS.writeFile(mockClaudePath, mockClaudeScript, { mode: 0o755 });

    const originalPath = process.env.PATH;
    const originalMockClaudeLog = process.env.T3_MOCK_CLAUDE_LOG;
    process.env.PATH = `${binDir}:${originalPath ?? ""}`;
    process.env.T3_MOCK_CLAUDE_LOG = eventLogPath;
    activeDisposers.push(async () => {
      if (originalPath === undefined) delete process.env.PATH;
      else process.env.PATH = originalPath;
      if (originalMockClaudeLog === undefined) delete process.env.T3_MOCK_CLAUDE_LOG;
      else process.env.T3_MOCK_CLAUDE_LOG = originalMockClaudeLog;
    });

    const logs: string[] = [];
    const runtime = await startCompanionRuntime({
      companionOptions: {
        snapshotFile,
        onLog: (entry) => logs.push(JSON.stringify(entry)),
      },
      engine: {
        mode: "managed-headless",
        homeDir,
        cwd: workspaceDir,
        env: {
          PATH: `${binDir}:${originalPath ?? ""}`,
          T3_MOCK_CLAUDE_LOG: eventLogPath,
        },
      },
    });
    activeDisposers.push(() => runtime.dispose());

    // 1. Upstream driver probe discovers system `claude` CLI on PATH via SDK capabilities probe
    const systemClaudeSnap = await waitForSnapshot(
      runtime,
      (s) =>
        s.engine.connected &&
        Boolean(
          s.engine.providers?.some(
            (p) => p.instanceId === "claudeAgent" && p.providerId === "claudeAgent" && p.status === "ready",
          ),
        ),
      20_000,
    );
    const defaultClaudeProvider = systemClaudeSnap.engine.providers!.find(
      (p) => p.instanceId === "claudeAgent",
    )!;
    expect(defaultClaudeProvider.status).toBe("ready");
    expect(defaultClaudeProvider.accountLabel).toBe("cli-user@example.com");

    // 2. Create a discrete multi-account Claude profile with isolated homePath + ANTHROPIC_API_KEY
    await runtime.companion.dispatch({
      type: "mutateProviderInstance",
      operation: "create",
      providerId: "claudeAgent",
      instanceId: "claude-work",
      displayName: "Claude Work",
      binaryPath: mockClaudePath,
      homePath: claudeWorkHome,
      environment: [{ name: "ANTHROPIC_API_KEY", value: secretApiKey, sensitive: true }],
    });

    const withWorkProviderSnap = await waitForSnapshot(
      runtime,
      (s) =>
        Boolean(
          s.engine.providers?.some(
            (p) => p.instanceId === "claude-work" && p.providerId === "claudeAgent" && p.status === "ready",
          ),
        ),
      20_000,
    );
    const claudeWorkProvider = withWorkProviderSnap.engine.providers!.find(
      (p) => p.instanceId === "claude-work",
    )!;
    expect(claudeWorkProvider).toMatchObject({
      instanceId: "claude-work",
      providerId: "claudeAgent",
      label: "Claude Work",
      status: "ready",
      authMethod: "api_key",
    });

    // 3. Direct start with providerId: "claudeAgent" (idle empty thread) succeeds and binds cleanly
    const defaultStarted = await runtime.companion.dispatch({
      type: "start",
      providerId: "claudeAgent",
      cwd: workspaceDir,
      prompt: "",
      title: "Default Claude Idle Thread",
    });
    expect(defaultStarted.type).toBe("started");
    if (defaultStarted.type !== "started") throw new Error("Expected started result");
    expect(defaultStarted.subjectKey.providerId).toBe("claudeAgent");

    await waitForSnapshot(
      runtime,
      (s) =>
        s.subjects.some(
          (subj) =>
            subj.key.nativeId === defaultStarted.subjectKey.nativeId &&
            subj.key.providerId === "claudeAgent" &&
            subj.execution === "idle",
        ),
      10_000,
    );

    // 4. Start running Claude Code thread bound to claude-work profile
    const workStarted = await runtime.companion.dispatch({
      type: "start",
      providerInstanceId: "claude-work",
      cwd: workspaceDir,
      prompt: "Run tests, edit app, and confirm runner",
      title: "Claude Work Lifecycle",
    });
    expect(workStarted.type).toBe("started");
    if (workStarted.type !== "started") throw new Error("Expected started result");
    expect(workStarted.subjectKey).toMatchObject({
      providerId: "claudeAgent",
      providerInstanceId: "claude-work",
    });
    const workThreadId = workStarted.subjectKey.nativeId;

    // 5. Wait for enriched Bash tool approval with acceptForSession support
    const bashApprovalSnap = await waitForSnapshot(
      runtime,
      (s) => {
        const subj = s.subjects.find((item) => item.key.nativeId === workThreadId);
        const req = subj?.attention.find((a) => a.live && a.kind === "approval");
        return Boolean(
          subj &&
            subj.execution === "running" &&
            subj.capabilities.includes("approve") &&
            subj.capabilities.includes("stop") &&
            req &&
            req.operation === "command" &&
            req.prompt === "pnpm test",
        );
      },
      20_000,
    );
    expect(bashApprovalSnap.aggregate.priority).toBe("attention");
    const bashSubject = bashApprovalSnap.subjects.find((item) => item.key.nativeId === workThreadId)!;
    const bashReq = bashSubject.attention.find((a) => a.live && a.kind === "approval")!;
    expect(bashReq.choices?.map((c) => c.id)).toEqual(["accept", "acceptForSession", "decline"]);
    expect(bashReq.summary).toContain("Run project unit tests");
    expect(bashReq.turnId).toBeTruthy();

    // Approve Bash for session (acceptForSession)
    const approveSessionResp = await runtime.companion.dispatch({
      type: "approve",
      subjectKey: bashSubject.key,
      turnId: bashReq.turnId!,
      requestId: bashReq.requestId,
      decision: "acceptForSession",
    });
    expect(approveSessionResp).toMatchObject({
      type: "approved",
      requestId: bashReq.requestId,
    });

    // 6. Wait for Edit (file-change) tool approval and decline it
    const editApprovalSnap = await waitForSnapshot(
      runtime,
      (s) => {
        const subj = s.subjects.find((item) => item.key.nativeId === workThreadId);
        const req = subj?.attention.find(
          (a) => a.live && a.kind === "approval" && a.requestId !== bashReq.requestId,
        );
        return Boolean(subj && req && req.operation === "file-change");
      },
      20_000,
    );
    const editSubject = editApprovalSnap.subjects.find((item) => item.key.nativeId === workThreadId)!;
    const editReq = editSubject.attention.find(
      (a) => a.live && a.kind === "approval" && a.requestId !== bashReq.requestId,
    )!;
    expect(editReq.turnId).toBeTruthy();

    const declineResp = await runtime.companion.dispatch({
      type: "approve",
      subjectKey: editSubject.key,
      turnId: editReq.turnId!,
      requestId: editReq.requestId,
      decision: "decline",
    });
    expect(declineResp).toMatchObject({
      type: "approved",
      requestId: editReq.requestId,
    });

    // 7. Wait for enriched AskUserQuestion -> answer card and submit decoupled answer command
    const questionText = "Which test runner should I use?";
    const questionSnap = await waitForSnapshot(
      runtime,
      (s) => {
        const subj = s.subjects.find((item) => item.key.nativeId === workThreadId);
        const req = subj?.attention.find((a) => a.live && a.kind === "answer");
        return Boolean(
          subj &&
            subj.capabilities.includes("answer") &&
            req &&
            req.questionId === questionText &&
            req.choices &&
            req.choices.length === 2,
        );
      },
      20_000,
    );
    const questionSubject = questionSnap.subjects.find((item) => item.key.nativeId === workThreadId)!;
    const questionReq = questionSubject.attention.find((a) => a.live && a.kind === "answer")!;
    expect(questionReq.questionHeader).toBe("Test Runner");
    expect(questionReq.prompt).toBe(questionText);
    expect(questionReq.choices).toEqual([
      { id: "Vitest", label: "Vitest" },
      { id: "Node Test", label: "Node Test" },
    ]);

    const answerResp = await runtime.companion.dispatch({
      type: "answer",
      subjectKey: questionSubject.key,
      turnId: questionReq.turnId!,
      requestId: questionReq.requestId,
      text: "Vitest",
    });
    expect(answerResp).toMatchObject({
      type: "answered",
      requestId: questionReq.requestId,
      answers: { [questionText]: "Vitest" },
    });

    // 8. Wait for turn completion (idle + unread completed turnOutcome)
    const completedSnap = await waitForSnapshot(
      runtime,
      (s) => {
        const subj = s.subjects.find((item) => item.key.nativeId === workThreadId);
        return Boolean(
          subj &&
            subj.execution === "idle" &&
            !subj.capabilities.includes("stop") &&
            !subj.capabilities.includes("approve") &&
            !subj.capabilities.includes("answer") &&
            subj.unreadOutcome?.result === "completed" &&
            subj.unreadOutcome?.unread === true,
        );
      },
      20_000,
    );
    expect(completedSnap.aggregate.priority).toBe("unread_outcome");
    const completedSubject = completedSnap.subjects.find((item) => item.key.nativeId === workThreadId)!;
    expect(completedSubject.capabilities).toContain("prompt");
    expect(completedSubject.capabilities).toContain("acknowledge");

    // Acknowledge clears unread outcome back to idle
    await runtime.companion.dispatch({
      type: "acknowledge",
      subjectKey: completedSubject.key,
    });
    const acknowledgedSnap = await waitForSnapshot(
      runtime,
      (s) =>
        s.aggregate.priority === "idle" &&
        s.subjects.find((item) => item.key.nativeId === workThreadId)?.unreadOutcome?.unread === false,
      10_000,
    );
    expect(acknowledgedSnap.aggregate.priority).toBe("idle");

    // 9. Verify the real Claude CLI/SDK wire protocol frames recorded by mock claude
    const rawEvents = (await NodeFS.readFile(eventLogPath, "utf8"))
      .trim()
      .split("\n")
      .filter(Boolean)
      .map((line) => JSON.parse(line));

    const workSpawn = rawEvents.find(
      (ev) => ev.kind === "spawn" && ev.configDir === claudeWorkHome && ev.hasWorkApiKey === true,
    );
    expect(workSpawn).toBeDefined();
    expect(workSpawn.permissionMode).toBe("default");
    expect(String(workSpawn.model)).toContain("claude");

    const bashControlResp = rawEvents.find(
      (ev) => ev.kind === "control_response_received" && ev.requestId === "ctrl_bash_1",
    );
    expect(bashControlResp?.payload).toMatchObject({
      behavior: "allow",
      decisionClassification: "user_permanent",
      toolUseID: "toolu_bash_1",
    });
    expect(bashControlResp?.payload?.updatedPermissions).toEqual(
      expect.arrayContaining([
        expect.objectContaining({
          destination: "session",
        }),
      ]),
    );

    const editControlResp = rawEvents.find(
      (ev) => ev.kind === "control_response_received" && ev.requestId === "ctrl_edit_1",
    );
    expect(editControlResp?.payload).toMatchObject({
      behavior: "deny",
      decisionClassification: "user_reject",
      toolUseID: "toolu_edit_1",
    });

    const askControlResp = rawEvents.find(
      (ev) => ev.kind === "control_response_received" && ev.requestId === "ctrl_ask_1",
    );
    expect(askControlResp?.payload).toMatchObject({
      behavior: "allow",
      toolUseID: "toolu_ask_1",
      updatedInput: {
        answers: {
          [questionText]: "Vitest",
        },
      },
    });

    // Strict secret hygiene: ANTHROPIC_API_KEY must never appear in snapshot or logs
    expect(await NodeFS.readFile(snapshotFile, "utf8")).not.toContain(secretApiKey);
    expect(logs.join("\n")).not.toContain(secretApiKey);
  }, 60_000);
});
