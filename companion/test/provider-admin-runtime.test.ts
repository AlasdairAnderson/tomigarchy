import { spawn } from "node:child_process";
import { once } from "node:events";
import * as NodeFS from "node:fs/promises";
import * as NodeOS from "node:os";
import * as NodePath from "node:path";
import { fileURLToPath } from "node:url";

import { expect, it } from "vite-plus/test";

import { sendSocketCommand } from "../src/index.ts";
import type { CompanionSnapshot } from "../src/types.ts";

const repoDir = fileURLToPath(new URL("../../", import.meta.url));

async function eventually<T>(read: () => Promise<T>, ready: (value: T) => boolean): Promise<T> {
  const deadline = Date.now() + 20_000;
  while (Date.now() < deadline) {
    try {
      const value = await read();
      if (ready(value)) return value;
    } catch {
      // The daemon may still be binding its socket or projecting engine startup.
    }
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
  throw new Error("Timed out waiting for daemon provider state");
}

it("preserves account profiles and resolves instance administration through the daemon socket", async () => {
  const root = await NodeFS.mkdtemp(NodePath.join(NodeOS.tmpdir(), "tomigarchy-provider-admin-"));
  const homeDir = NodePath.join(root, "home");
  const configHome = NodePath.join(homeDir, ".config");
  const runtimeDir = NodePath.join(root, "runtime");
  const settingsPath = NodePath.join(configHome, "tomigarchy", "settings.json");
  const socketPath = NodePath.join(runtimeDir, "tomigarchy", "companion.sock");
  await NodeFS.mkdir(NodePath.dirname(settingsPath), { recursive: true });
  await NodeFS.mkdir(runtimeDir, { mode: 0o700 });

  // Inert binaries and disabled profiles prevent any live account or LLM operation.
  const originalProfile = {
    driver: "codex",
    displayName: "Work Profile",
    accentColor: "blue",
    enabled: false,
    environment: [
      { name: "PROFILE_MARKER", value: "work-isolation", sensitive: false },
      { name: "ANTHROPIC_API_KEY", value: "", sensitive: true,
        secret: { provider: "test-vault", reference: "work/api-key" } },
    ],
    config: {
      setupMode: "existing",
      binaryPath: "/bin/false",
      homePath: NodePath.join(homeDir, "work-account"),
      shadowHomePath: NodePath.join(homeDir, "work-shadow"),
      launchArgs: "--fixture-only",
    },
  };
  const personalProfile = {
    driver: "claudeAgent", displayName: "Personal Profile", enabled: false,
    config: { setupMode: "existing", binaryPath: "/bin/false" },
  };
  await NodeFS.writeFile(settingsPath, JSON.stringify({
    providerInstances: {
      codex: { driver: "codex", enabled: false, config: { binaryPath: "/bin/false" } },
      "opaque-work-profile": originalProfile,
      "personal-profile": personalProfile,
    },
  }), { mode: 0o600 });

  const daemon = spawn(process.execPath, [NodePath.join(repoDir, "bin/tomigarchy"), "companion", "serve"], {
    cwd: root,
    env: {
      ...process.env,
      HOME: homeDir,
      XDG_CONFIG_HOME: configHome,
      XDG_DATA_HOME: NodePath.join(homeDir, ".local/share"),
      XDG_STATE_HOME: NodePath.join(homeDir, ".local/state"),
      XDG_CACHE_HOME: NodePath.join(homeDir, ".cache"),
      XDG_RUNTIME_DIR: runtimeDir,
    },
    stdio: ["ignore", "pipe", "pipe"],
  });
  let daemonLog = "";
  daemon.stdout.on("data", (data) => { daemonLog += String(data); });
  daemon.stderr.on("data", (data) => { daemonLog += String(data); });
  const snapshot = async (): Promise<CompanionSnapshot> => {
    const response = await sendSocketCommand(socketPath, { command: "getSnapshot" });
    expect(response.ok).toBe(true);
    return response.snapshot as CompanionSnapshot;
  };
  const readProfiles = async () => JSON.parse(await NodeFS.readFile(settingsPath, "utf8")).providerInstances;

  try {
    const initial = await eventually(snapshot, (value) => value.engine.connected
      && (value.engine.providers ?? []).some((provider) => provider.instanceId === "opaque-work-profile"));
    expect(initial.engine.providers).toEqual(expect.arrayContaining([
      expect.objectContaining({ instanceId: "codex", providerId: "codex" }),
      expect.objectContaining({ instanceId: "opaque-work-profile", providerId: "codex", enabled: false, status: "disabled",
        label: "Work Profile", setupMode: "existing" }),
      expect.objectContaining({ instanceId: "personal-profile", providerId: "claudeAgent",
        label: "Personal Profile", setupMode: "existing" }),
    ]));

    // No providerId: the daemon must resolve this opaque ID from its engine projection.
    const changed = await sendSocketCommand(socketPath, {
      command: "configureProvider", instanceId: "opaque-work-profile", setupMode: "managed",
    });
    expect(changed).toMatchObject({ ok: true });
    const profiles = await readProfiles();
    expect(profiles["opaque-work-profile"]).toEqual({
      ...originalProfile, config: { ...originalProfile.config, setupMode: "managed" },
    });
    expect(profiles["personal-profile"]).toEqual(personalProfile);
    const projected = await eventually(snapshot, (value) => (value.engine.providers ?? [])
      .some((provider) => provider.instanceId === "opaque-work-profile" && provider.setupMode === "managed"));
    expect(projected.engine.providers).toEqual(expect.arrayContaining([
      expect.objectContaining({ instanceId: "opaque-work-profile", providerId: "codex", enabled: false, status: "disabled",
        label: "Work Profile", setupMode: "managed" }),
    ]));
    expect(JSON.stringify(projected)).not.toContain("work/api-key");
    expect(JSON.stringify(projected)).not.toContain("work-isolation");

    // An external engine update must arrive without any companion admin request.
    const externalSettings = JSON.parse(await NodeFS.readFile(settingsPath, "utf8"));
    externalSettings.providerInstances["opaque-work-profile"].displayName = "Updated Work Profile";
    externalSettings.providerInstances["opaque-work-profile"].config.setupMode = "existing";
    await NodeFS.writeFile(settingsPath, JSON.stringify(externalSettings));
    const streamed = await eventually(snapshot, (value) => (value.engine.providers ?? []).some(
      (provider) => provider.instanceId === "opaque-work-profile"
        && provider.label === "Updated Work Profile" && provider.setupMode === "existing",
    ));
    expect(streamed.engine.providers).toEqual(expect.arrayContaining([
      expect.objectContaining({ instanceId: "opaque-work-profile", label: "Updated Work Profile", setupMode: "existing" }),
    ]));

    const beforeRejected = await NodeFS.readFile(settingsPath, "utf8");
    for (const target of [
      { instanceId: "unknown-profile" },
      { instanceId: "opaque-work-profile", providerId: "claudeAgent" },
      { instanceId: "personal-profile" },
    ]) {
      const rejected = await sendSocketCommand(socketPath, {
        command: "configureProvider", ...target, setupMode: "existing",
      });
      expect(rejected.ok).toBe(false);
    }
    expect(await NodeFS.readFile(settingsPath, "utf8")).toBe(beforeRejected);

    const created = await sendSocketCommand(socketPath, {
      command: "configureProvider", instanceId: "new-profile", providerId: "claudeAgent",
      setupMode: "existing", binaryPath: "/bin/false",
    });
    expect(created.ok).toBe(false);
    expect((await readProfiles())["new-profile"]).toBeUndefined();
    const legacy = await sendSocketCommand(socketPath, { command: "configureProvider", setupMode: "existing" });
    expect(legacy.ok).toBe(true);
    expect((await readProfiles()).codex.driver).toBe("codex");
  } catch (error) {
    throw new Error(`Provider runtime regression failed; daemon output:\n${daemonLog}`, { cause: error });
  } finally {
    if (daemon.exitCode === null && daemon.signalCode === null) {
      const exited = once(daemon, "exit");
      const terminate = setTimeout(() => daemon.kill("SIGKILL"), 5_000);
      terminate.unref();
      daemon.kill("SIGTERM");
      await exited;
      clearTimeout(terminate);
    }
    await NodeFS.rm(root, { recursive: true, force: true });
  }
}, 60_000);
