import * as FS from "node:fs/promises";
import * as OS from "node:os";
import * as Path from "node:path";
import { fileURLToPath } from "node:url";
import type {
  OrchestrationV2ThreadLaunchInput,
  OrchestrationV2ThreadLaunchResult,
} from "@t3tools/contracts/orchestrationV2";
import type { ServerConfig, ServerConfigStreamEvent } from "@t3tools/contracts/server";
import { expect, it, vi } from "vite-plus/test";
import { startCompanionRuntime } from "../src/index.ts";

const REPO_ROOT = Path.resolve(Path.dirname(fileURLToPath(import.meta.url)), "../..");
const FAKE_CODEX_BIN = Path.join(REPO_ROOT, "scripts/sandbox/fake-codex");

// Keep the engine and transport real. Control the two responses that are
// otherwise dependent on a transient lookup failure or stream timing.
let missingFolder = false;
let delayedRoot: Promise<void> | undefined;
const messages: string[] = [];
vi.mock("effect/rpc/RpcClient", async (importOriginal) => {
  const original = await importOriginal<typeof import("effect/rpc/RpcClient")>();
  const Effect = await import("effect/Effect");
  const Stream = await import("effect/Stream");
  return {
    ...original,
    make: (...args: Parameters<typeof original.make>) => Effect.map(original.make(...args), (client) =>
      new Proxy(client, {
        get(target, key, receiver) {
          const method = Reflect.get(target, key, receiver);
          if (key === "server.getConfig" && delayedRoot) {
            return (input: unknown) => Effect.map(method(input), ({ scratchWorkspaceRoot: _pending, ...config }: ServerConfig) => config);
          }
          if (key === "subscribeServerConfig" && delayedRoot) {
            const gate = delayedRoot;
            return (input: unknown) => Stream.mapEffect(method(input), (event: ServerConfigStreamEvent) =>
              Effect.promise(async () => { await gate; return event; }));
          }
          if (key === "orchestration.launchThread") {
            return (input: OrchestrationV2ThreadLaunchInput) => {
              if (input.initialMessage) messages.push(input.initialMessage.text);
              return Effect.map(method(input), (result: OrchestrationV2ThreadLaunchResult) =>
                missingFolder ? {
                  ...result, projection: {
                    ...result.projection, thread: { ...result.projection.thread, worktreePath: null },
                  },
                } : result);
            };
          }
          if (key === "orchestration.dispatchCommand") {
            return (input: { type: string; text: string }) => {
              if (input.type === "message.dispatch") messages.push(input.text);
              return method(input);
            };
          }
          return method;
        },
      })),
  };
});

it("rejects root aliases and incomplete allocation, then refreshes idle threads on late root discovery", async () => {
  const homeDir = await FS.mkdtemp(Path.join(OS.tmpdir(), "scratch-launch-"));
  await FS.mkdir(Path.join(homeDir, ".config/tomigarchy"), { recursive: true });
  await FS.writeFile(
    Path.join(homeDir, ".config/tomigarchy/settings.json"),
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
  const boot = () => startCompanionRuntime({ engine: { homeDir, cwd: homeDir } });
  const gate = Promise.withResolvers<void>();
  let runtime = await boot();
  try {
    const companion = runtime.companion;
    await vi.waitFor(
      () =>
        expect(
          companion
            .getSnapshot()
            .engine.providers?.some((p) => p.instanceId === "codex" && p.status === "ready"),
        ).toBe(true),
      { timeout: 10000 },
    );
    const root = companion.getScratchWorkspaceDir();
    const started = await companion.dispatch({ type: "start", mode: "blank", prompt: "first" });
    if (started.type !== "started") throw new Error("Expected a Scratch thread");
    const thread = () => runtime.companion.getSnapshot().subjects.find(
      (s) => s.key.nativeId === started.subjectKey.nativeId,
    );
    await vi.waitFor(() => expect(thread()?.workspaceDir).toBeTruthy(), { timeout: 10000 });
    const folder = thread()!.workspaceDir!;
    const defaults = companion.getLastLaunchConfig();
    const alias = Path.join(homeDir, "alias");
    await FS.symlink(root, alias);
    for (const cwd of [root, alias]) {
      for (const prompt of ["", "unsafe"]) {
        await expect(companion.dispatch({ type: "start", cwd, prompt })).rejects.toThrow(/Blank/);
      }
    }
    expect(defaults?.thinking).not.toBe("high");
    missingFolder = true;
    await expect(companion.dispatch({
      type: "start", mode: "blank", prompt: "must not run", thinking: "high",
    })).rejects.toThrow(/folder is unavailable/);
    expect(messages).toEqual(["first"]);
    expect(companion.getLastLaunchConfig()).toEqual(defaults);
    await vi.waitFor(() => expect(companion.getSnapshot().subjects).toHaveLength(1));
    await runtime.dispose();

    const target = Path.join(homeDir, "linked-root");
    await FS.rename(root, target);
    await FS.symlink(target, root);
    delayedRoot = gate.promise;
    runtime = await boot();
    const subjectKey = started.subjectKey;
    expect(runtime.companion.getScratchWorkspaceDir()).toBe("");
    await expect(runtime.companion.getWorkspaceDir({ subjectKey })).rejects.toThrow(/Waiting/);
    await expect(runtime.companion.dispatch({
      type: "prompt", subjectKey, text: "too early",
    })).rejects.toThrow(/Waiting/);
    gate.resolve();
    await vi.waitFor(() => expect(thread()).toMatchObject({
      workspaceLabel: "No project", isScratch: true, workspaceDir: folder,
    }), { timeout: 5000 });
    expect((await runtime.companion.getWorkspaceDir({ subjectKey })).workspaceDir).toBe(await FS.realpath(folder));
    expect(runtime.companion.getNewThreadContext().scratchWorkspaceDir).toBe(root);
    expect(runtime.companion.getScratchWorkspaceDir()).toBe(root);

    await FS.rename(folder, folder + "-saved");
    await FS.symlink(root, folder);
    await expect(runtime.companion.getWorkspaceDir({ subjectKey })).rejects.toThrow(/unavailable/);
    await expect(runtime.companion.dispatch({
      type: "prompt", subjectKey, text: "unsafe follow-up",
    })).rejects.toThrow(/unavailable/);
    expect(messages).toEqual(["first"]);
  } finally {
    gate.resolve();
    await runtime.dispose();
    await FS.rm(homeDir, { recursive: true, force: true });
  }
}, 30000);
