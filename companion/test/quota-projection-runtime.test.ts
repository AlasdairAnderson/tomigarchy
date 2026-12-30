import * as NodeFS from "node:fs/promises";
import * as NodeOS from "node:os";
import * as NodePath from "node:path";

import { ProviderDriverKind, ProviderInstanceId } from "@t3tools/contracts/providerInstance";
import type { ServerConfig, ServerConfigStreamEvent, ServerProvider } from "@t3tools/contracts/server";
import { expect, it, vi } from "vite-plus/test";

import { startCompanionRuntime } from "../src/index.ts";
import type { CompanionSnapshot } from "../src/types.ts";

// Keep the real engine, transport and runtime. Substitute provider quota data in
// RPC responses/events so transitions do not require a live, exhausted account.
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
            return (input: unknown) => Stream.map(method(input), (event: ServerConfigStreamEvent) => {
              if (event.type === "snapshot") return {
                ...event, config: { ...event.config, providers: quotaProviders(event.config) },
              };
              if (event.type === "providerStatuses") return {
                ...event, payload: { providers: quotaProviders(event.payload) },
              };
              return event;
            });
          }
          if (key !== "server.getConfig") return method;
          return (input: unknown) => Effect.map(method(input), (config: ServerConfig) => ({
            ...config, providers: quotaProviders(config),
          }));
        },
      })),
  };
});

let currentPercent = 100;
let currentReset = "2100-01-01T00:00:00.000Z";
const futureReset = "2100-01-01T00:00:00.000Z";
const pastReset = "2000-01-01T00:00:00.000Z";

function quotaProviders(config: Pick<ServerConfig, "providers">): ServerProvider[] {
  const template = config.providers[0];
  if (!template) throw new Error("Expected the fixture engine to expose its disabled Codex profile");
  return [
    { id: "limited", percent: currentPercent, reset: currentReset, auth: "authenticated" as const },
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

it("publishes quota stream transitions and clears elapsed windows without another engine event", async () => {
  const homeDir = await NodeFS.mkdtemp(NodePath.join(NodeOS.tmpdir(), "tomigarchy-quota-"));
  await NodeFS.mkdir(NodePath.join(homeDir, ".config/tomigarchy"), { recursive: true });
  await NodeFS.writeFile(NodePath.join(homeDir, ".config/tomigarchy/settings.json"), JSON.stringify({
    providerInstances: { codex: { driver: "codex", enabled: false, config: { binaryPath: "/bin/false" } } },
  }));
  const runtime = await startCompanionRuntime({ engine: { homeDir, cwd: homeDir } });
  try {
    const waitFor = (ready: (value: CompanionSnapshot) => boolean) => new Promise<CompanionSnapshot>((resolve, reject) => {
      const timeout = setTimeout(() => { unsubscribe(); reject(new Error("Quota projection timed out")); }, 10_000);
      const unsubscribe = runtime.companion.subscribe((value) => {
        if (ready(value)) { clearTimeout(timeout); unsubscribe(); resolve(value); }
      });
      const current = runtime.companion.getSnapshot();
      if (ready(current)) { clearTimeout(timeout); unsubscribe(); resolve(current); }
    });
    const snapshot = await waitFor((value) => value.engine.providers?.some(p => p.instanceId === "limited") === true);
    expect(snapshot.engine.providers).toEqual(expect.arrayContaining([
      expect.objectContaining({ instanceId: "codex", enabled: false, status: "disabled" }),
      expect.objectContaining({ instanceId: "limited", status: "rate_limited", rateLimitResetAt: futureReset }),
      expect.objectContaining({ instanceId: "available", status: "ready" }),
      expect.objectContaining({ instanceId: "expired", status: "ready" }),
      expect.objectContaining({ instanceId: "unknown-reset", status: "rate_limited" }),
      expect.objectContaining({ instanceId: "signed-out", status: "unauthenticated" }),
    ]));
    for (const id of ["available", "expired", "unknown-reset", "signed-out"]) {
      expect(snapshot.engine.providers?.find((provider) => provider.instanceId === id)).not.toHaveProperty("rateLimitResetAt");
    }
    const provider = (value: CompanionSnapshot) => value.engine.providers?.find((item) => item.instanceId === "limited");
    const emitRealSettingsUpdate = async (label: string) => {
      await NodeFS.writeFile(NodePath.join(homeDir, ".config/tomigarchy/settings.json"), JSON.stringify({
        providerInstances: { codex: { driver: "codex", displayName: label, enabled: false, config: { binaryPath: "/bin/false" } } },
      }));
    };
    currentPercent = 25;
    await emitRealSettingsUpdate("Quota recovered");
    const recovered = await waitFor((value) => provider(value)?.status === "ready");
    expect(provider(recovered)).not.toHaveProperty("rateLimitResetAt");

    currentPercent = 100;
    currentReset = new Date(Date.now() + 5_000).toISOString();
    await emitRealSettingsUpdate("Quota exhausted again");
    const exhausted = await waitFor((value) => provider(value)?.status === "rate_limited"
      && provider(value)?.rateLimitResetAt === currentReset);
    expect(provider(exhausted)?.rateLimitResetAt).toBe(currentReset);
    // No further settings update: the runtime must clear the expired cached window itself.
    const expired = await waitFor((value) => provider(value)?.status === "ready");
    expect(provider(expired)).not.toHaveProperty("rateLimitResetAt");

  } finally {
    await runtime.dispose();
    await NodeFS.rm(homeDir, { recursive: true, force: true });
  }
}, 30_000);
