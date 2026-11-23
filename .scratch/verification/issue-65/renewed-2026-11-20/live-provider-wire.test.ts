import * as FS from "node:fs/promises";
import * as OS from "node:os";
import * as Path from "node:path";
import * as Effect from "effect/Effect";
import * as Fiber from "effect/Fiber";
import * as Stream from "effect/Stream";
import type { WsRpcProtocolClient } from "@t3tools/client-runtime/rpc";
import { expect, it, vi } from "vite-plus/test";
import { startCompanionRuntime } from "../src/index.ts";

// Observe the real RPC client without changing any requests, responses or streams.
let observedClient: WsRpcProtocolClient;
vi.mock("effect/rpc/RpcClient", async (importOriginal) => {
  const original = await importOriginal<typeof import("effect/rpc/RpcClient")>();
  const Effect = await import("effect/Effect");
  return { ...original, make: (...args: Parameters<typeof original.make>) =>
    Effect.tap(original.make(...args), (client) => Effect.sync(() => {
      observedClient = client as WsRpcProtocolClient;
    })) };
});

async function until(predicate: () => boolean) {
  const deadline = Date.now() + 10_000;
  while (!predicate()) {
    if (Date.now() > deadline) throw new Error("Timed out waiting for real engine event");
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
}

it("acceptance probe: real engine status updates reach the companion", async () => {
  const homeDir = await FS.mkdtemp(Path.join(OS.tmpdir(), "tg-wire-"));
  const settingsPath = Path.join(homeDir, ".config/tomigarchy/settings.json");
  const settings = (label: string) => ({ providerInstances: {
    codex: { driver: "codex", displayName: label, enabled: false, config: { binaryPath: "/bin/false" } },
  } });
  await FS.mkdir(Path.dirname(settingsPath), { recursive: true });
  await FS.writeFile(settingsPath, JSON.stringify(settings("Before update")));
  const runtime = await startCompanionRuntime({ engine: { homeDir, cwd: homeDir } });
  let engineLabel = "";
  const observer = Effect.runFork(observedClient["subscribeServerConfig"]({}).pipe(
    Stream.runForEach((event) => Effect.sync(() => {
      const providers = event.type === "snapshot" ? event.config.providers
        : event.type === "providerStatuses" ? event.payload.providers : [];
      const provider = providers.find((item) => item.instanceId === "codex");
      if (provider?.displayName) engineLabel = provider.displayName;
    })),
  ));
  const companionLabel = () => runtime.companion.getSnapshot().engine.providers?.find((item) => item.instanceId === "codex")?.label;
  try {
    await until(() => engineLabel === "Before update" && companionLabel() === "Before update");
    await FS.writeFile(settingsPath, JSON.stringify(settings("After update")));
    await until(() => engineLabel === "After update");
    await new Promise((resolve) => setTimeout(resolve, 1_000));
    console.log("REAL_ENGINE_STATUS_PROBE " + JSON.stringify({ engineLabel, companionLabel: companionLabel() }));
    expect(companionLabel()).toBe("After update");
  } finally {
    await Effect.runPromise(Fiber.interrupt(observer));
    await runtime.dispose();
    await FS.rm(homeDir, { recursive: true, force: true });
  }
}, 30_000);
