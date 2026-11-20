import * as NodeFS from "node:fs/promises";
import * as NodeOS from "node:os";
import * as NodePath from "node:path";

import { ProviderDriverKind, ProviderInstanceId, type ServerConfig, type ServerProvider } from "@t3tools/contracts";
import { expect, it, vi } from "vite-plus/test";

import { startCompanionRuntime } from "../src/index.ts";
import type { CompanionSnapshot } from "../src/types.ts";

// Keep the real engine, transport and runtime. Substitute only the getConfig response
// at the RPC boundary so quota states do not require a live, exhausted account.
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
          if (key === "subscribeServerConfig") {
            subscriptions += 1;
            return () => Stream.concat(
              Stream.fromEffect(Effect.map(Reflect.get(target, "server.getConfig", receiver)({}), (config: ServerConfig) => { lastConfig = config; return { version: 1, type: "snapshot", config: { ...config, providers: quotaProviders(config) } }; })),
              Stream.concat(Stream.fromEffect(Effect.promise(async () => {
                await updateSignal;
                return { version: 1, type: "providerStatuses", payload: { providers: quotaProviders(lastConfig) } };
              })), Stream.never),
            );
          }
          if (key !== "server.getConfig") return method;
          return (input: unknown) => Effect.map(method(input), (config: ServerConfig) => {
            configReads += 1;
            lastConfig = config;
            return { ...config, providers: quotaProviders(config) };
          });
        },
      })),
  };
});

let currentPercent = 20;
let configReads = 0;
let subscriptions = 0;
let lastConfig: ServerConfig;
let releaseUpdate: () => void;
const updateSignal = new Promise<void>((resolve) => { releaseUpdate = resolve; });
const futureReset = "2100-01-01T00:00:00.000Z";
const pastReset = "2000-01-01T00:00:00.000Z";

function quotaProviders(config: ServerConfig): ServerProvider[] {
  const template = config.providers[0];
  if (!template) throw new Error("Expected the fixture engine to expose its disabled Codex profile");
  return [
    { id: "limited", percent: currentPercent, reset: futureReset, auth: "authenticated" as const },
    { id: "available", percent: 99, reset: futureReset, auth: "authenticated" as const },
    { id: "expired", percent: 100, reset: pastReset, auth: "authenticated" as const },
    { id: "unknown-reset", percent: 100, auth: "authenticated" as const },
    { id: "signed-out", percent: 100, reset: futureReset, auth: "unauthenticated" as const },
  ].map((entry) => ({
    ...template,
    instanceId: ProviderInstanceId.make(entry.id),
    driver: ProviderDriverKind.make("claudeAgent"),
    enabled: true,
    installed: true,
    status: "ready",
    auth: { status: entry.auth, type: "oauth" },
    usageLimits: {
      checkedAt: new Date().toISOString(),
      windows: [{
        id: "session", kind: "session", label: "Session", usedPercent: entry.percent,
        ...("reset" in entry ? { resetsAt: entry.reset } : {}),
      }],
    },
  }));
}

it("acceptance probe: publishes a new quota exhaustion after startup without an admin action", async () => {
  const homeDir = await NodeFS.mkdtemp(NodePath.join(NodeOS.tmpdir(), "tomigarchy-quota-"));
  await NodeFS.mkdir(NodePath.join(homeDir, ".config/tomigarchy"), { recursive: true });
  await NodeFS.writeFile(NodePath.join(homeDir, ".config/tomigarchy/settings.json"), JSON.stringify({
    providerInstances: { codex: { driver: "codex", enabled: false, config: { binaryPath: "/bin/false" } } },
  }));
  const runtime = await startCompanionRuntime({ engine: { homeDir, cwd: homeDir } });
  try {
    const snapshot = await new Promise<CompanionSnapshot>((resolve, reject) => {
      const timeout = setTimeout(() => { unsubscribe(); reject(new Error("Quota projection timed out")); }, 10_000);
      const ready = (value: CompanionSnapshot) => value.engine.providers?.length === 5;
      const unsubscribe = runtime.companion.subscribe((value) => {
        if (ready(value)) { clearTimeout(timeout); unsubscribe(); resolve(value); }
      });
      const current = runtime.companion.getSnapshot();
      if (ready(current)) { clearTimeout(timeout); unsubscribe(); resolve(current); }
    });
    const before = snapshot.engine.providers?.find((provider) => provider.instanceId === "limited");
    expect(before?.status).toBe("ready");
    currentPercent = 100;
    releaseUpdate!();
    // The contract fixture offers a server providerStatuses update; no admin action or shell restart.
    await new Promise((resolve) => setTimeout(resolve, 5_000));
    const after = runtime.companion.getSnapshot().engine.providers?.find((provider) => provider.instanceId === "limited");
    console.log("LIVE_QUOTA_PROBE " + JSON.stringify({ before, after, configReads, subscriptions }));
    expect(after?.status).toBe("rate_limited");

  } finally {
    await runtime.dispose();
    await NodeFS.rm(homeDir, { recursive: true, force: true });
  }
}, 30_000);
