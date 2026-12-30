import * as NodeFS from "node:fs/promises";
import * as NodeHttp from "node:http";
import * as NodeOS from "node:os";
import * as NodePath from "node:path";

import * as NodeCrypto from "@effect/platform-node/NodeCrypto";
import * as NodeServices from "@effect/platform-node/NodeServices";
import * as HostProcess from "@t3tools/shared/HostProcess";
import * as NetService from "@t3tools/shared/Net";
import { providerAuthReturnUrl } from "@t3tools/shared/providerAuthReturnUrl";
import { buildPairingAppLink } from "@t3tools/shared/remote";
import { ProviderInstanceId } from "@t3tools/contracts/providerInstance";
import * as ConfigProvider from "effect/ConfigProvider";
import * as Effect from "effect/Effect";
import * as Layer from "effect/Layer";
import * as Option from "effect/Option";
import * as Stream from "effect/Stream";
import * as NodeHttpClient from "@effect/platform-node/NodeHttpClient";
import { afterEach, describe, expect, it } from "vite-plus/test";

import { resolveServerConfig } from "../../vendor/t3code/apps/server/src/cli/config.ts";
import * as ServerConfig from "../../vendor/t3code/apps/server/src/config.ts";
import * as ServerSecretStore from "../../vendor/t3code/apps/server/src/auth/ServerSecretStore.ts";
import * as ServerEnvironment from "../../vendor/t3code/apps/server/src/environment/ServerEnvironment.ts";
import { codexAuthCallbackPage } from "../../vendor/t3code/apps/server/src/provider/CodexAuthCallbackPage.ts";
import { makeCodexChatGptAuth } from "../../vendor/t3code/apps/server/src/provider/CodexChatGptAuth.ts";
import {
  buildCodexInitializeParams,
  codexAppServerEnvironment,
} from "../../vendor/t3code/apps/server/src/provider/CodexProvider.ts";

const tempDirs: string[] = [];

async function makeTempRoot(prefix: string): Promise<string> {
  const dir = await NodeFS.mkdtemp(NodePath.join(NodeOS.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

afterEach(async () => {
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop()!;
    await NodeFS.rm(dir, { recursive: true, force: true });
  }
});

describe("Headless engine identity and isolated XDG paths", () => {
  it("resolves Tomigarchy XDG config/data/state/cache paths with 0700 dirs and 0600 secrets without touching ~/.t3 or T3CODE_HOME", async () => {
    const root = await makeTempRoot("tomigarchy-xdg-");
    const homeDir = NodePath.join(root, "home");
    const poisonedT3Home = NodePath.join(root, "poisoned-t3code-home");
    const workspaceDir = NodePath.join(root, "workspace");
    await NodeFS.mkdir(homeDir, { recursive: true });
    await NodeFS.mkdir(workspaceDir, { recursive: true });

    const envVars = {
      HOME: homeDir,
      T3CODE_HOME: poisonedT3Home,
    };

    const program = Effect.gen(function* () {
      const config = yield* resolveServerConfig(
        {
          mode: Option.some("desktop"),
          port: Option.some(0),
          host: Option.some("127.0.0.1"),
          baseDir: Option.none(),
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
        { startupPresentation: "headless" },
      );

      const secretEffect = Effect.gen(function* () {
        const store = yield* ServerSecretStore.ServerSecretStore;
        yield* store.set("oauth-session", new TextEncoder().encode("super-secret-bytes"));
      }).pipe(
        Effect.provide(
          ServerSecretStore.layer.pipe(
            Layer.provideMerge(ServerConfig.layer(config)),
          ),
        ),
      );
      yield* secretEffect;

      return config;
    }).pipe(
      Effect.provide(
        Layer.mergeAll(
          NodeServices.layer,
          NodeCrypto.layer,
          NetService.layer,
          Layer.succeed(HostProcess.Platform, "linux"),
          Layer.succeed(HostProcess.HomeDirectory, homeDir),
          Layer.succeed(HostProcess.Environment, envVars),
          ConfigProvider.layer(ConfigProvider.fromEnv({ env: envVars })),
        ),
      ),
    );

    const config = await Effect.runPromise(program);

    const expectedConfigDir = NodePath.join(homeDir, ".config", "tomigarchy");
    const expectedDataDir = NodePath.join(homeDir, ".local", "share", "tomigarchy");
    const expectedStateDir = NodePath.join(homeDir, ".local", "state", "tomigarchy");
    const expectedCacheDir = NodePath.join(homeDir, ".cache", "tomigarchy");

    expect(NodePath.dirname(config.settingsPath)).toBe(expectedConfigDir);
    expect(NodePath.dirname(config.keybindingsConfigPath)).toBe(expectedConfigDir);
    expect(config.secretsDir).toBe(NodePath.join(expectedDataDir, "secrets"));
    expect(config.worktreesDir).toBe(NodePath.join(expectedDataDir, "worktrees"));
    expect(config.attachmentsDir).toBe(NodePath.join(expectedDataDir, "attachments"));
    expect(config.stateDir).toBe(expectedStateDir);
    expect(config.dbPath).toBe(NodePath.join(expectedStateDir, "statev2.sqlite"));
    expect(config.providerStatusCacheDir).toBe(NodePath.join(expectedCacheDir, "caches"));

    // Verify ~/.t3 and T3CODE_HOME were never created or touched
    await expect(NodeFS.access(NodePath.join(homeDir, ".t3"))).rejects.toThrow();
    await expect(NodeFS.access(poisonedT3Home)).rejects.toThrow();

    // Verify 0700 directory modes and 0600 secret file mode
    for (const dir of [
      expectedConfigDir,
      expectedDataDir,
      expectedStateDir,
      expectedCacheDir,
      config.secretsDir,
    ]) {
      const stat = await NodeFS.stat(dir);
      expect(stat.mode & 0o777).toBe(0o700);
    }

    const secretStat = await NodeFS.stat(NodePath.join(config.secretsDir, "oauth-session.bin"));
    expect(secretStat.mode & 0o777).toBe(0o600);
  });

  it("honors XDG_CONFIG_HOME, XDG_DATA_HOME, XDG_STATE_HOME, and XDG_CACHE_HOME overrides", async () => {
    const root = await makeTempRoot("tomigarchy-xdg-custom-");
    const homeDir = NodePath.join(root, "home");
    const workspaceDir = NodePath.join(root, "workspace");
    await NodeFS.mkdir(homeDir, { recursive: true });
    await NodeFS.mkdir(workspaceDir, { recursive: true });

    const envVars = {
      HOME: homeDir,
      XDG_CONFIG_HOME: NodePath.join(root, "xdg-cfg"),
      XDG_DATA_HOME: NodePath.join(root, "xdg-data"),
      XDG_STATE_HOME: NodePath.join(root, "xdg-state"),
      XDG_CACHE_HOME: NodePath.join(root, "xdg-cache"),
    };

    const config = await Effect.runPromise(
      resolveServerConfig(
        {
          mode: Option.some("desktop"),
          port: Option.some(0),
          host: Option.some("127.0.0.1"),
          baseDir: Option.none(),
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
        { startupPresentation: "headless" },
      ).pipe(
        Effect.provide(
          Layer.mergeAll(
            NodeServices.layer,
            NetService.layer,
            Layer.succeed(HostProcess.Platform, "linux"),
            Layer.succeed(HostProcess.HomeDirectory, homeDir),
            Layer.succeed(HostProcess.Environment, envVars),
            ConfigProvider.layer(ConfigProvider.fromEnv({ env: envVars })),
          ),
        ),
      ),
    );

    expect(config.settingsPath).toBe(
      NodePath.join(envVars.XDG_CONFIG_HOME, "tomigarchy", "settings.json"),
    );
    expect(config.secretsDir).toBe(
      NodePath.join(envVars.XDG_DATA_HOME, "tomigarchy", "secrets"),
    );
    expect(config.stateDir).toBe(NodePath.join(envVars.XDG_STATE_HOME, "tomigarchy"));
    expect(config.providerStatusCacheDir).toBe(
      NodePath.join(envVars.XDG_CACHE_HOME, "tomigarchy", "caches"),
    );
  });

  it("identifies as Tomigarchy across Codex app-server handshake, dynamic OAuth registration, callback pages, and telemetry", async () => {
    const initParams = buildCodexInitializeParams();
    expect(initParams.clientInfo.name).toBe("tomigarchy");
    expect(initParams.clientInfo.title).toBe("Tomigarchy");

    const spawnEnv = codexAppServerEnvironment({});
    expect(spawnEnv.CODEX_INTERNAL_ORIGINATOR_OVERRIDE).toBe("Tomigarchy");

    expect(providerAuthReturnUrl("tomigarchy://app/settings")).toBe("tomigarchy://app/settings");
    expect(providerAuthReturnUrl("t3code://app/settings")).toBeUndefined();
    expect(providerAuthReturnUrl("https://app.t3.codes/settings")).toBeUndefined();
    expect(buildPairingAppLink("http://127.0.0.1:3773/pair?token=abc")).toMatch(
      /^tomigarchy:\/\/pair\?/,
    );

    const callbackHtml = codexAuthCallbackPage(true, "tomigarchy://app/settings", "nonce-123");
    expect(callbackHtml).toContain("Tomigarchy");
    expect(callbackHtml).not.toContain("T3 Code");

    const otlp = ServerConfig.otlpResource(
      {
        mode: "desktop",
        otelEnvironment: {
          disabled: true,
          warnings: [],
          resourceAttributes: {},
          traces: { _tag: "Unset" },
          metrics: { _tag: "Unset" },
          logs: { _tag: "Unset" },
        },
      },
      "omarchy-box",
    );
    expect(otlp.serviceName).toBe("tomigarchy-engine");
    expect(otlp.attributes["service.namespace"]).toBe("tomigarchy");

    // Verify dynamic OAuth client registration uses agent_name_hint = "Tomigarchy"
    const oidcServer = NodeHttp.createServer((req, res) => {
      const addr = oidcServer.address();
      const port = typeof addr === "object" && addr ? addr.port : 0;
      const issuer = `http://127.0.0.1:${port}`;
      if (req.url === "/.well-known/openid-configuration") {
        res.writeHead(200, { "content-type": "application/json" });
        res.end(
          JSON.stringify({
            issuer,
            authorization_endpoint: `${issuer}/oauth/authorize`,
            token_endpoint: `${issuer}/oauth/token`,
            jwks_uri: `${issuer}/oauth/jwks`,
          }),
        );
        return;
      }
      res.writeHead(404).end();
    });
    await new Promise<void>((resolve) => oidcServer.listen(0, "127.0.0.1", () => resolve()));

    try {
      const addr = oidcServer.address();
      const oidcPort = typeof addr === "object" && addr ? addr.port : 0;
      const tempRoot = await makeTempRoot("tomigarchy-oauth-");
      const baseLayer = ServerConfig.layerTest(tempRoot, tempRoot).pipe(
        Layer.provideMerge(Layer.mergeAll(NodeServices.layer, NodeCrypto.layer)),
      );
      const authLayer = Layer.mergeAll(
        ServerSecretStore.layer,
        ServerEnvironment.layerIdentity,
        NodeHttpClient.layerUndici,
      ).pipe(Layer.provideMerge(baseLayer));

      const interactionUrl = await Effect.runPromise(
        Effect.scoped(
          Effect.gen(function* () {
            const auth = yield* makeCodexChatGptAuth({
              instanceId: ProviderInstanceId.make("codex"),
              discoveryUrl: `http://127.0.0.1:${oidcPort}/.well-known/openid-configuration`,
            });
            const started = yield* auth.controller.start(
              "companion-session",
              undefined,
              "chatgpt",
              undefined,
              "client",
            );
            const waitingOpt = yield* auth.controller
              .subscribe("companion-session")
              .pipe(
                Stream.filter((s) => s.phase === "waiting" && s.interaction?.type === "browser"),
                Stream.runHead,
              );
            const waiting = Option.getOrThrow(waitingOpt);
            const url = waiting.interaction?.type === "browser" ? waiting.interaction.url : "";
            if (waiting.flowId ?? started.flowId) {
              yield* auth.controller.cancel(
                "companion-session",
                (waiting.flowId ?? started.flowId)!,
              );
            }
            return url;
          }),
        ).pipe(Effect.provide(authLayer)),
      );

      const parsedUrl = new URL(interactionUrl);
      expect(parsedUrl.searchParams.get("client_id")).toBe("dynamic_agent_client");
      expect(parsedUrl.searchParams.get("agent_name_hint")).toBe("Tomigarchy");
      expect(interactionUrl).not.toContain("T3+Code");
      expect(interactionUrl).not.toContain("T3%20Code");
    } finally {
      await new Promise<void>((resolve) => oidcServer.close(() => resolve()));
    }
  });
});
