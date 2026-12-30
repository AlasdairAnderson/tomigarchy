import * as NodeCrypto from "node:crypto";
import * as NodeFS from "node:fs/promises";
import * as NodeOS from "node:os";
import * as NodePath from "node:path";

import * as EffectNodeCrypto from "@effect/platform-node/NodeCrypto";
import * as NodeServices from "@effect/platform-node/NodeServices";
import {
  AuthAccessTokenType,
  AuthEnvironmentBootstrapTokenType,
  AuthTokenExchangeGrantType,
} from "@t3tools/contracts/auth";
import {
  ExecutionEnvironmentDescriptor,
  ORCHESTRATION_PROTOCOL_HEADER,
  ORCHESTRATION_PROTOCOL_VERSION,
} from "@t3tools/contracts/environment";
import { WsRpcGroup } from "@t3tools/contracts/rpc";
import type { WsRpcProtocolClient } from "@t3tools/client-runtime/rpc";
import * as HostProcess from "@t3tools/shared/HostProcess";
import * as NetService from "@t3tools/shared/Net";
import * as ConfigProvider from "effect/ConfigProvider";
import * as Effect from "effect/Effect";
import * as Exit from "effect/Exit";
import * as Fiber from "effect/Fiber";
import * as Layer from "effect/Layer";
import * as Option from "effect/Option";
import * as RpcClient from "effect/rpc/RpcClient";
import * as RpcSerialization from "effect/rpc/RpcSerialization";
import * as Schema from "effect/Schema";
import * as Scope from "effect/Scope";
import * as Socket from "effect/socket/Socket";
import * as Stream from "effect/Stream";

import { resolveServerConfig } from "../../vendor/t3code/apps/server/src/cli/config.ts";
import * as ServerConfig from "../../vendor/t3code/apps/server/src/config.ts";
import { runServer } from "../../vendor/t3code/apps/server/src/serverStartup.ts";
import {
  resolveHomeDir,
  resolveXdgBaseDir,
  resolveXdgPaths,
} from "./paths.ts";
import { CompanionCommandError } from "./types.ts";

export interface ManagedHeadlessEngineConfig {
  readonly mode?: "managed-headless";
  readonly cwd?: string;
  readonly homeDir?: string;
  readonly baseDir?: string;
  readonly host?: string;
  readonly port?: number;
  readonly env?: Readonly<Record<string, string | undefined>>;
}

export interface ExternalLocalEngineConfig {
  readonly mode: "external-local";
  readonly endpoint: string;
  readonly bearerToken?: string;
  readonly bootstrapToken?: string;
}

export type T3EngineConnectionConfig = ManagedHeadlessEngineConfig | ExternalLocalEngineConfig;

export interface BootstrappedEngineEndpoint {
  readonly mode: "managed-headless" | "external-local";
  readonly origin: string;
  readonly bearerToken: string;
  readonly stateFile: string;
  readonly scratchWorkspaceDir: string;
  readonly settingsFile: string | undefined;
  stopManagedServer(): Promise<void>;
}

export interface ConnectedEngineRpc {
  readonly environmentId: string;
  readonly rpcClient: WsRpcProtocolClient;
  close(): Promise<void>;
}

export function normalizeHttpOrigin(endpoint: string): string {
  const parsed = new URL(endpoint);
  if (parsed.protocol === "ws:") parsed.protocol = "http:";
  if (parsed.protocol === "wss:") parsed.protocol = "https:";
  parsed.pathname = "";
  parsed.search = "";
  parsed.hash = "";
  return parsed.toString().replace(/\/$/u, "");
}

export function toWsOrigin(httpOrigin: string): string {
  const parsed = new URL(httpOrigin);
  parsed.protocol = parsed.protocol === "https:" ? "wss:" : "ws:";
  parsed.pathname = "";
  parsed.search = "";
  parsed.hash = "";
  return parsed.toString().replace(/\/$/u, "");
}

async function waitForRuntimeOrigin(
  runtimeStatePath: string,
  timeoutMs = 15_000,
): Promise<{ readonly origin: string; readonly port: number }> {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    try {
      const content = await NodeFS.readFile(runtimeStatePath, "utf8");
      const parsed = JSON.parse(content) as { origin?: unknown; port?: unknown };
      if (typeof parsed.origin === "string" && typeof parsed.port === "number") {
        return { origin: parsed.origin, port: parsed.port };
      }
    } catch {
      // Wait until the server publishes serverRuntimeStatePath
    }
    await new Promise((resolve) => setTimeout(resolve, 35));
  }
  throw new Error("Timed out waiting for headless Tomigarchy engine to publish runtime state.");
}

async function exchangeBootstrapForBearerToken(
  origin: string,
  bootstrapToken: string,
): Promise<string> {
  const response = await fetch(`${origin}/oauth/token`, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: AuthTokenExchangeGrantType,
      subject_token: bootstrapToken,
      subject_token_type: AuthEnvironmentBootstrapTokenType,
      requested_token_type: AuthAccessTokenType,
      client_label: "Tomigarchy Companion",
      client_device_type: "desktop",
      client_os: "linux",
    }),
  });
  if (!response.ok) {
    throw new CompanionCommandError(
      "engine_unavailable",
      `Engine bootstrap token exchange failed with status ${response.status}.`,
    );
  }
  const payload = (await response.json()) as { access_token?: unknown };
  if (typeof payload.access_token !== "string" || payload.access_token.length === 0) {
    throw new CompanionCommandError(
      "engine_unavailable",
      "Engine token exchange returned an invalid response.",
    );
  }
  return payload.access_token;
}

async function fetchEnvironmentId(origin: string): Promise<string> {
  const response = await fetch(`${origin}/.well-known/t3/environment`);
  if (!response.ok) {
    throw new CompanionCommandError(
      "engine_unavailable",
      `Failed to read environment descriptor (${response.status}).`,
    );
  }
  const raw = await response.json();
  const decoded = Schema.decodeUnknownSync(ExecutionEnvironmentDescriptor)(raw);
  return decoded.environmentId;
}

async function mintWebSocketTicket(origin: string, bearerToken: string): Promise<string> {
  const response = await fetch(`${origin}/api/auth/websocket-ticket`, {
    method: "POST",
    headers: {
      authorization: `Bearer ${bearerToken}`,
      [ORCHESTRATION_PROTOCOL_HEADER]: String(ORCHESTRATION_PROTOCOL_VERSION),
    },
  });
  if (!response.ok) {
    throw new CompanionCommandError(
      "engine_unavailable",
      `Failed to mint WebSocket ticket (${response.status}).`,
    );
  }
  const payload = (await response.json()) as { ticket?: unknown };
  if (typeof payload.ticket !== "string" || payload.ticket.length === 0) {
    throw new CompanionCommandError(
      "engine_unavailable",
      "WebSocket ticket response did not contain a ticket.",
    );
  }
  return payload.ticket;
}

export async function bootstrapEngineEndpoint(
  engineCfg: T3EngineConnectionConfig,
  options: { readonly hasCustomCompanionPaths?: boolean } = {},
): Promise<BootstrappedEngineEndpoint> {
  const mode = engineCfg.mode ?? "managed-headless";
  let managedServerFiber: Fiber.Fiber<never, unknown> | undefined;
  let origin: string;
  let bearerToken: string;
  let stateFile: string;
  let scratchWorkspaceDir: string;
  let settingsFile: string | undefined;

  if (engineCfg.mode === "external-local") {
    origin = normalizeHttpOrigin(engineCfg.endpoint);
    const originHash = NodeCrypto.createHash("sha256").update(origin).digest("hex").slice(0, 16);
    const { stateDir, scratchWorkspaceDir: defaultRoot } = resolveXdgPaths();
    scratchWorkspaceDir = defaultRoot;
    stateFile = NodePath.join(stateDir, `companion-${originHash}.json`);
    if (!options.hasCustomCompanionPaths) {
      const configHome = resolveXdgBaseDir(
        process.env.XDG_CONFIG_HOME,
        NodePath.join(resolveHomeDir(), ".config"),
      );
      settingsFile = NodePath.join(
        configHome,
        "tomigarchy",
        `companion-settings-${originHash}.json`,
      );
    }
    if (engineCfg.bearerToken && engineCfg.bearerToken.trim().length > 0) {
      bearerToken = engineCfg.bearerToken.trim();
    } else if (engineCfg.bootstrapToken && engineCfg.bootstrapToken.trim().length > 0) {
      bearerToken = await exchangeBootstrapForBearerToken(origin, engineCfg.bootstrapToken.trim());
    } else {
      throw new CompanionCommandError(
        "engine_unavailable",
        "External local engine mode requires an explicit bearerToken or bootstrapToken; ~/.t3 secrets are never read directly.",
      );
    }
  } else {
    const homeDir = engineCfg.homeDir ?? NodeOS.homedir();
    const cwd = engineCfg.cwd ?? process.cwd();
    const mergedEnv: Record<string, string | undefined> = {
      ...process.env,
      ...(engineCfg.homeDir !== undefined
        ? {
            XDG_CONFIG_HOME: undefined,
            XDG_DATA_HOME: undefined,
            XDG_STATE_HOME: undefined,
            XDG_CACHE_HOME: undefined,
          }
        : {}),
      ...engineCfg.env,
      HOME: homeDir,
    };
    delete mergedEnv.T3CODE_HOME;
    const envVars: Record<string, string> = {};
    for (const [key, value] of Object.entries(mergedEnv)) {
      if (value !== undefined) {
        envVars[key] = value;
      }
    }

    const platformLayer = Layer.mergeAll(
      NodeServices.layer,
      EffectNodeCrypto.layer,
      NetService.layer,
      Layer.succeed(HostProcess.Platform, process.platform),
      Layer.succeed(HostProcess.HomeDirectory, homeDir),
      Layer.succeed(HostProcess.Environment, envVars),
      ConfigProvider.layer(ConfigProvider.fromEnv({ env: envVars })),
    );

    const bootstrapToken = NodeCrypto.randomBytes(24).toString("hex");
    const resolvedConfig = await Effect.runPromise(
      resolveServerConfig(
        {
          mode: Option.some("desktop"),
          port: Option.some(engineCfg.port ?? 0),
          host: Option.some(engineCfg.host ?? "127.0.0.1"),
          baseDir: engineCfg.baseDir !== undefined ? Option.some(engineCfg.baseDir) : Option.none(),
          cwd: Option.some(cwd),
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
      ).pipe(Effect.provide(platformLayer)),
    );

    const serverConfig: ServerConfig.ServerConfig["Service"] = {
      ...resolvedConfig,
      desktopBootstrapToken: bootstrapToken,
    };

    stateFile = NodePath.join(serverConfig.stateDir, "companion.json");
    scratchWorkspaceDir = NodePath.join(serverConfig.baseDir, "scratch");
    settingsFile = NodePath.join(
      NodePath.dirname(serverConfig.settingsPath),
      "companion-settings.json",
    );
    await NodeFS.rm(serverConfig.serverRuntimeStatePath, { force: true });

    managedServerFiber = Effect.runFork(
      runServer.pipe(
        Effect.provideService(ServerConfig.ServerConfig, serverConfig),
        Effect.provide(platformLayer),
      ),
    );

    try {
      const runtimeState = await waitForRuntimeOrigin(serverConfig.serverRuntimeStatePath);
      origin = runtimeState.origin;
      bearerToken = await exchangeBootstrapForBearerToken(origin, bootstrapToken);
    } catch (error) {
      await Effect.runPromise(Fiber.interrupt(managedServerFiber));
      throw error;
    }
  }

  const stopManagedServer = async () => {
    if (managedServerFiber) {
      const fiber = managedServerFiber;
      managedServerFiber = undefined;
      await Effect.runPromise(Fiber.interrupt(fiber));
    }
  };

  return {
    mode,
    origin,
    bearerToken,
    stateFile,
    scratchWorkspaceDir,
    settingsFile,
    stopManagedServer,
  };
}

export async function connectEngineRpc(input: {
  readonly origin: string;
  readonly bearerToken: string;
  readonly onDisconnect: () => void;
}): Promise<ConnectedEngineRpc> {
  const environmentId = await fetchEnvironmentId(input.origin);
  const ticket = await mintWebSocketTicket(input.origin, input.bearerToken);

  const wsUrl = `${toWsOrigin(input.origin)}/ws?orchestrationProtocol=${ORCHESTRATION_PROTOCOL_VERSION}&wsTicket=${encodeURIComponent(ticket)}`;

  const clientScope = Effect.runSync(Scope.make());
  const hooks = RpcClient.ConnectionHooks.of({
    onConnect: Effect.void,
    onDisconnect: Effect.sync(() => {
      input.onDisconnect();
    }),
  });

  const layerSocket = Socket.layerWebSocket(wsUrl).pipe(
    Layer.provide(Socket.layerWebSocketConstructorGlobal),
  );
  const layerProtocol = RpcClient.layerProtocolSocket({
    retryTransientErrors: false,
  }).pipe(
    Layer.provide(layerSocket),
    Layer.provide(RpcSerialization.layerJson),
    Layer.provide(Layer.succeed(RpcClient.ConnectionHooks, hooks)),
  );

  let rpcClient: WsRpcProtocolClient;
  try {
    rpcClient = await Effect.runPromise(
      Effect.gen(function* () {
        const protocolContext = yield* Layer.buildWithScope(layerProtocol, clientScope);
        return yield* RpcClient.make(WsRpcGroup).pipe(
          Effect.provide(protocolContext),
          Scope.provide(clientScope),
        );
      }),
    );
  } catch (error) {
    await Effect.runPromise(Scope.close(clientScope, Exit.void));
    throw error;
  }

  let closed = false;
  return {
    environmentId,
    rpcClient,
    async close() {
      if (closed) return;
      closed = true;
      await Effect.runPromise(Scope.close(clientScope, Exit.void));
    },
  };
}

export function subscribeEffectStream<A, E>(
  stream: Stream.Stream<A, E>,
  callbacks: {
    readonly onState: (state: A) => void;
    readonly onError?: (err: unknown) => void;
    readonly onComplete?: () => void;
  },
): () => void {
  let stopped = false;
  const fiber = Effect.runFork(
    stream.pipe(
      Stream.runForEach((state) =>
        Effect.sync(() => {
          if (!stopped) callbacks.onState(state);
        }),
      ),
      Effect.tap(() =>
        Effect.sync(() => {
          if (!stopped) callbacks.onComplete?.();
        }),
      ),
      Effect.catchCause((cause) =>
        Effect.sync(() => {
          if (!stopped) callbacks.onError?.(cause);
        }),
      ),
    ),
  );
  return () => {
    stopped = true;
    Effect.runFork(Fiber.interrupt(fiber));
  };
}
