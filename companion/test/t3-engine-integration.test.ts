import * as NodeFS from "node:fs/promises";
import * as NodeOS from "node:os";
import * as NodePath from "node:path";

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
        providerId: "claudeAgent",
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
        s.engine.providers.length > 0,
    );
    expect(connectedSnap.engine.mode).toBe("managed-headless");
    expect(connectedSnap.engine.environmentId).toBe(runtime.environmentId);
    expect(connectedSnap.engine.providers?.some((p) => Boolean(p.instanceId) && Boolean(p.providerId))).toBe(
      true,
    );

    // Exercise generalized ProviderAdminCommand routing against the real headless engine
    const configuredClaude = await runtime.companion.dispatch({
      type: "configureProvider",
      providerId: "claudeAgent",
      instanceId: "claude-work",
      setupMode: "existing",
    });
    expect(configuredClaude).toEqual({
      type: "provider_configured",
      providerId: "claudeAgent",
      instanceId: "claude-work",
      setupMode: "existing",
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
    expect(projected.title).toContain("Live headless companion thread");
    expect(JSON.stringify(withThreadSnap)).not.toContain("Hidden second transcript line");
    expect(JSON.stringify(withThreadSnap)).not.toContain("sk-proj-1234567890abcdefghij");

    // Reply to the live managed thread through the real engine dispatch path
    const promptResult = await runtime.companion.dispatch({
      type: "prompt",
      subjectKey: projected.key,
      text: "Please inspect the workspace",
    });
    expect(promptResult.type).toBe("prompted");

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
      headers: { "content-type": "application/x-www-form-urlencoded" },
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
  }, 25_000);
});
