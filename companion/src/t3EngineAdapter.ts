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
  CommandId,
  ExecutionEnvironmentDescriptor,
  isListedThreadLineage,
  MessageId,
  ORCHESTRATION_PROTOCOL_HEADER,
  ORCHESTRATION_PROTOCOL_VERSION,
  type OrchestrationProjectShell,
  type OrchestrationV2Command,
  type OrchestrationV2ShellStreamItem,
  type OrchestrationV2ThreadShell,
  ProjectId,
  type ProviderInstanceId,
  type RuntimeMode,
  RuntimeRequestId,
  ThreadId,
  TurnItemId,
  WsRpcGroup,
} from "@t3tools/contracts";
import type { WsRpcProtocolClient } from "@t3tools/client-runtime/rpc";
import * as HostProcess from "@t3tools/shared/HostProcess";
import * as NetService from "@t3tools/shared/Net";
import * as ConfigProvider from "effect/ConfigProvider";
import * as DateTime from "effect/DateTime";
import * as Deferred from "effect/Deferred";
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
import { runServer } from "../../vendor/t3code/apps/server/src/server.ts";
import {
  createCompanion,
  formatSubjectKey,
  normalizeAnswerMap,
} from "./companion.ts";
import {
  resolveAndValidateWorkspaceDirectory,
  resolveXdgPaths,
  resolveHomeDir,
  resolveXdgBaseDir,
} from "./paths.ts";
import { inferProviderId } from "./providerIdentity.ts";
import { redactSecrets, sanitizeDisplayLabel } from "./privacy.ts";
import {
  DEFAULT_SCRATCH_CLEANUP_INTERVAL_MS,
  DEFAULT_SCRATCH_CLEANUP_SETTINGS,
  evaluateAndCleanScratchFolders,
  recreateCleanedScratchFolder,
} from "./scratchCleanup.ts";
import {
  PERMISSION_REQUEST_KINDS,
  type PendingApprovalDetails,
  extractThreadInspectionDetail,
  findLastItem,
  isScratchChild,
  mapThreadShellToObservation,
  mapTurnItemsToHistoryEntries,
  resolveCheckpointDiffQuery,
  resolveThreadWorkspaceDir,
  unwrapTurnItem,
} from "./t3Projection.ts";
import { createT3ProviderAdmin } from "./t3ProviderAdmin.ts";
import {
  type Companion,
  CompanionCommandError,
  type CompanionOptions,
  type PromptDeliveryMode,
  type ScratchCleanupRunSummary,
  type ScratchCleanupSettings,
  type ScratchFolderState,
  type SourceSubjectObservation,
  type SubjectKey,
} from "./types.ts";

export const T3_ENGINE_SOURCE_ID = "t3-engine";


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

export interface StartCompanionRuntimeOptions {
  readonly companion?: Companion;
  readonly companionOptions?: Omit<CompanionOptions, "engineMode">;
  readonly engine?: T3EngineConnectionConfig;
  readonly scratchCleanupIntervalMs?: number;
  readonly scratchCleanupNow?: () => Date;
}

export interface CompanionRuntime {
  readonly companion: Companion;
  readonly engineEndpoint: string;
  readonly environmentId: string;
  dispose(): Promise<void>;
}

function normalizeHttpOrigin(endpoint: string): string {
  const parsed = new URL(endpoint);
  if (parsed.protocol === "ws:") parsed.protocol = "http:";
  if (parsed.protocol === "wss:") parsed.protocol = "https:";
  parsed.pathname = "";
  parsed.search = "";
  parsed.hash = "";
  return parsed.toString().replace(/\/$/u, "");
}

function toWsOrigin(httpOrigin: string): string {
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

async function requireScratchFolder(root: string, folder: string | null) {
  if (isScratchChild(root, folder)) {
    // A link to the shared root or another thread is not a private directory.
    const entry = await NodeFS.lstat(folder).catch(() => undefined);
    if (entry?.isDirectory()) return;
  }
  throw new CompanionCommandError("capability_unavailable", "Scratch session folder is unavailable.");
}

async function validateAlternateDestination(input: {
  readonly rawDest: string;
  readonly sourceFolder: string;
  readonly realSource: string;
  readonly scratchWorkspaceDir: string;
  readonly existingProjectRoots: ReadonlyArray<string>;
}): Promise<string> {
  if (input.rawDest !== input.rawDest.trimEnd()) {
    throw new CompanionCommandError(
      "capability_unavailable",
      "Choose a destination path that does not end in whitespace.",
    );
  }
  const trimmedDest = input.rawDest.trim();
  if (!NodePath.isAbsolute(trimmedDest)) {
    throw new CompanionCommandError(
      "capability_unavailable",
      "Choose an absolute destination folder path.",
    );
  }
  const resolvedDest = NodePath.resolve(trimmedDest);
  const realScratchRoot = await NodeFS.realpath(input.scratchWorkspaceDir).catch(
    () => input.scratchWorkspaceDir,
  );
  if (resolvedDest === input.scratchWorkspaceDir || resolvedDest === realScratchRoot) {
    throw new CompanionCommandError(
      "capability_unavailable",
      "Destination cannot be the Scratch root folder.",
    );
  }
  const parentDir = NodePath.dirname(resolvedDest);
  const parentStat = await NodeFS.stat(parentDir).catch(() => undefined);
  if (!parentStat?.isDirectory()) {
    throw new CompanionCommandError(
      "capability_unavailable",
      `Destination parent folder does not exist: ${parentDir}`,
    );
  }
  const realParent = await NodeFS.realpath(parentDir).catch(() => parentDir);
  if (
    realParent === input.realSource ||
    realParent.startsWith(`${input.realSource}${NodePath.sep}`) ||
    resolvedDest.startsWith(`${input.sourceFolder}${NodePath.sep}`)
  ) {
    throw new CompanionCommandError(
      "capability_unavailable",
      "Destination cannot be inside the current Scratch folder.",
    );
  }
  const existingDest = await NodeFS.lstat(resolvedDest).catch((err: NodeJS.ErrnoException) => {
    if (err.code === "ENOENT") return undefined;
    throw err;
  });
  if (existingDest !== undefined) {
    throw new CompanionCommandError(
      "capability_unavailable",
      `Destination already exists: ${resolvedDest}. Choose a different name or folder.`,
    );
  }
  for (const root of input.existingProjectRoots) {
    if (NodePath.resolve(root) === resolvedDest) {
      throw new CompanionCommandError(
        "capability_unavailable",
        `Destination already belongs to another project: ${resolvedDest}.`,
      );
    }
  }
  try {
    await NodeFS.access(parentDir, NodeFS.constants.W_OK | NodeFS.constants.X_OK);
  } catch (err: any) {
    throw new CompanionCommandError(
      "capability_unavailable",
      `Could not move Scratch folder to destination: ${err?.message || String(err)}`,
    );
  }
  return resolvedDest;
}

async function moveDirectorySafely(
  sourceFolder: string,
  destFolder: string,
): Promise<{ readonly usedCrossDeviceCopy: boolean }> {
  try {
    await NodeFS.rename(sourceFolder, destFolder);
    return { usedCrossDeviceCopy: false };
  } catch (err: any) {
    if (err?.code !== "EXDEV") {
      throw new CompanionCommandError(
        "capability_unavailable",
        `Could not move Scratch folder to destination: ${err?.message || String(err)}`,
      );
    }
    try {
      await NodeFS.cp(sourceFolder, destFolder, {
        recursive: true,
        errorOnExist: true,
        force: false,
        preserveTimestamps: true,
        verbatimSymlinks: true,
      });
      return { usedCrossDeviceCopy: true };
    } catch (copyErr: any) {
      await NodeFS.rm(destFolder, { recursive: true, force: true }).catch(() => {});
      throw new CompanionCommandError(
        "capability_unavailable",
        `Could not copy Scratch files to destination: ${copyErr?.message || String(copyErr)}`,
      );
    }
  }
}

async function rollbackDirectoryMove(
  sourceFolder: string,
  destFolder: string,
  usedCrossDeviceCopy: boolean,
): Promise<void> {
  if (usedCrossDeviceCopy) {
    await NodeFS.rm(destFolder, { recursive: true, force: true }).catch(() => {});
  } else {
    await NodeFS.rename(destFolder, sourceFolder).catch(() => {});
  }
}

export async function startCompanionRuntime(
  options: StartCompanionRuntimeOptions = {},
): Promise<CompanionRuntime> {
  const engineCfg: T3EngineConnectionConfig = options.engine ?? { mode: "managed-headless" };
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
    if (!options.companionOptions?.stateFile && !options.companionOptions?.settingsFile) {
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
    settingsFile = NodePath.join(NodePath.dirname(serverConfig.settingsPath), "companion-settings.json");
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

  const companion =
    options.companion ??
    createCompanion({
      stateFile,
      scratchWorkspaceDir,
      ...(settingsFile !== undefined ? { settingsFile } : {}),
      ...options.companionOptions,
      engineMode: mode,
    });

  let disposed = false;
  const cleanupManagedServer = async () => {
    if (managedServerFiber) {
      const fiber = managedServerFiber;
      managedServerFiber = undefined;
      await Effect.runPromise(Fiber.interrupt(fiber));
    }
  };

  let environmentId: string;
  let ticket: string;
  try {
    environmentId = await fetchEnvironmentId(origin);
    ticket = await mintWebSocketTicket(origin, bearerToken);
  } catch (error) {
    await cleanupManagedServer();
    throw error;
  }

  const wsUrl = `${toWsOrigin(origin)}/ws?orchestrationProtocol=${ORCHESTRATION_PROTOCOL_VERSION}&wsTicket=${encodeURIComponent(ticket)}`;

  const clientScope = Effect.runSync(Scope.make());
  const firstSnapshotReady = Effect.runSync(Deferred.make<void, unknown>());

  const hooks = RpcClient.ConnectionHooks.of({
    onConnect: Effect.void,
    onDisconnect: Effect.sync(() => {
      if (!disposed) {
        companion.markSourceDisconnected(T3_ENGINE_SOURCE_ID, {
          diagnostic: "Engine WebSocket connection closed",
        });
      }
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
    await cleanupManagedServer();
    throw error;
  }

  // A linked data root may be registered under either the link or its target.
  // Wait for the engine to choose before allowing any workspace actions.
  const localRoot = mode === "managed-headless"
    ? await NodeFS.realpath(scratchWorkspaceDir).catch((error: NodeJS.ErrnoException) =>
        error.code === "ENOENT" ? scratchWorkspaceDir : undefined)
    : undefined;
  let rootKnown = localRoot === scratchWorkspaceDir;
  const projectsById = new Map<string, OrchestrationProjectShell>();
  const scratchProjects = new Set<string>();
  const scratchFolderStates = new Map<string, ScratchFolderState>();
  for (const persisted of companion.getSnapshot().subjects) {
    if (persisted.scratchFolderState === "recreated") {
      scratchFolderStates.set(persisted.key.nativeId, "recreated");
    }
  }
  const isScratch = (id: string) => scratchProjects.has(id) ||
    (rootKnown && projectsById.get(id)?.workspaceRoot === scratchWorkspaceDir);
  const requireRoot = () => {
    if (!rootKnown) {
      throw new CompanionCommandError("capability_unavailable", "Waiting for the engine workspace configuration.");
    }
  };
  const workspaceForThread = (thread: OrchestrationV2ThreadShell) =>
    rootKnown ? resolveThreadWorkspaceDir(thread, projectsById, isScratch(thread.projectId)) : undefined;
  const projectIdByWorkspaceRoot = new Map<string, ProjectId>();
  const threadsById = new Map<string, OrchestrationV2ThreadShell>();
  const questionsByRequestId = new Map<string, ReadonlyArray<any>>();
  const approvalDetailsByRequestId = new Map<string, PendingApprovalDetails>();
  const inFlightRequestDetails = new Map<string, Promise<void>>();
  let epoch = Date.now();
  let lastEngineSequence = 0;
  let adapterSequence = 0;

  const subscribeEffectStream = <A, E>(
    stream: Stream.Stream<A, E>,
    callbacks: {
      readonly onState: (state: A) => void;
      readonly onError?: (err: unknown) => void;
      readonly onComplete?: () => void;
    },
  ): (() => void) => {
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
  };

  const providerAdmin = createT3ProviderAdmin({
    rpc: {
      getServerConfig: async () => {
        const config = await Effect.runPromise(rpcClient["server.getConfig"]({}));
        updateScratchRoot(config.scratchWorkspaceRoot);
        return config;
      },
      updateSettings: (input) =>
        Effect.runPromise(rpcClient["server.updateSettings"](input as any)),
      refreshProviders: (input) =>
        Effect.runPromise(rpcClient["server.refreshProviders"](input)),
      authStart: (input) => Effect.runPromise(rpcClient["provider.auth.start"](input)),
      authSubscribe: (input, callbacks) =>
        subscribeEffectStream(rpcClient["provider.auth.subscribe"](input), callbacks),
      authCancel: (input) =>
        Effect.runPromise(
          rpcClient["provider.auth.cancel"]({
            instanceId: input.instanceId,
            flowId: input.flowId as any,
          }),
        ),
      authLogout: (input) => Effect.runPromise(rpcClient["provider.auth.logout"](input)),
      installStart: (input) => Effect.runPromise(rpcClient["provider.install.start"](input)),
      installSubscribe: (input, callbacks) =>
        subscribeEffectStream(rpcClient["provider.install.subscribe"](input), callbacks),
    },
    getPublishedProviders: () => companion.getSnapshot().engine.providers,
    publishProviders: (providers, statusOptions) =>
      companion.setEngineStatus({ providers }, statusOptions),
  });

  const upsertProject = (project: OrchestrationProjectShell) => {
    const previous = projectsById.get(project.id);
    if (
      previous &&
      NodePath.resolve(previous.workspaceRoot) !== NodePath.resolve(project.workspaceRoot)
    ) {
      projectIdByWorkspaceRoot.delete(NodePath.resolve(previous.workspaceRoot));
    }
    projectsById.set(project.id, project);
    projectIdByWorkspaceRoot.set(NodePath.resolve(project.workspaceRoot), project.id);
  };

  const clearCachedRequestDetails = (requestId: string | undefined) => {
    if (!requestId) return;
    questionsByRequestId.delete(requestId);
    approvalDetailsByRequestId.delete(requestId);
  };

  const mapThread = (thread: OrchestrationV2ThreadShell): SourceSubjectObservation | null => {
    const threadIsScratch = isScratch(thread.projectId);
    const scratchFolderState = threadIsScratch ? scratchFolderStates.get(thread.id) : undefined;
    return mapThreadShellToObservation({
      environmentId,
      thread,
      projectsById,
      isScratch: threadIsScratch,
      ...(scratchFolderState !== undefined ? { scratchFolderState } : {}),
      threadsById,
      questionsByRequestId,
      approvalDetailsByRequestId,
      providerIdByInstanceId: providerAdmin.providerIdByInstanceId,
    });
  };

  const publishThread = (thread: OrchestrationV2ThreadShell) => {
    const subject = mapThread(thread);
    if (!subject) return;
    adapterSequence += 1;
    companion.ingestSourceEvent({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch,
      sequence: adapterSequence,
      eventId: `engine-seq-${lastEngineSequence}-${adapterSequence}`,
      kind: "subject.upsert",
      subject,
    });
  };

  const isVisibleThread = (thread: OrchestrationV2ThreadShell) =>
    isListedThreadLineage(thread.lineage) || thread.lineage.relationshipToParent === "subagent";

  const setScratchFolderState = (
    threadId: string,
    nextState: ScratchFolderState | undefined,
    fallbackThread?: OrchestrationV2ThreadShell,
  ) => {
    const currentState = scratchFolderStates.get(threadId);
    if (currentState === nextState) return;
    if (nextState === undefined) {
      scratchFolderStates.delete(threadId);
    } else {
      scratchFolderStates.set(threadId, nextState);
    }
    const live = threadsById.get(threadId) ?? fallbackThread;
    if (live && isVisibleThread(live)) {
      publishThread(live);
    }
  };

  const refreshSettledScratchFolderState = async (thread: OrchestrationV2ThreadShell) => {
    if (disposed || !rootKnown || !isScratch(thread.projectId)) return;
    if (thread.settledOverride !== "settled") return;
    if (!isScratchChild(scratchWorkspaceDir, thread.worktreePath)) return;
    const folder = NodePath.resolve(thread.worktreePath);
    const stat = await NodeFS.lstat(folder).catch((error: NodeJS.ErrnoException) =>
      error.code === "ENOENT" ? null : undefined,
    );
    if (disposed) return;
    const current = threadsById.get(thread.id);
    if (!current || current.settledOverride !== "settled" || !isScratch(current.projectId)) return;
    if (stat === null) {
      setScratchFolderState(thread.id, "cleaned", current);
    } else if (
      stat &&
      !stat.isSymbolicLink() &&
      stat.isDirectory() &&
      scratchFolderStates.get(thread.id) === "cleaned"
    ) {
      setScratchFolderState(thread.id, undefined, current);
    }
  };

  function updateScratchRoot(root: string | undefined) {
    if (!root) return;
    if (rootKnown && root === scratchWorkspaceDir) return;
    rootKnown = true;
    const previous = scratchWorkspaceDir;
    scratchWorkspaceDir = root;
    // A late config snapshot can identify idle threads after the shell snapshot.
    for (const thread of threadsById.values()) {
      const workspace = projectsById.get(thread.projectId)?.workspaceRoot;
      if (workspace !== previous && workspace !== root) continue;
      if (isVisibleThread(thread)) publishThread(thread);
      void refreshSettledScratchFolderState(thread);
    }
  }

  const resolvePendingRuntimeRequestDetails = async (
    threadId: string,
    requestId: string,
    requestKind: string,
  ) => {
    const isUserInput = requestKind === "user_input";
    const isApproval = PERMISSION_REQUEST_KINDS.has(requestKind);
    if (!isUserInput && !isApproval) return;
    if (isUserInput && questionsByRequestId.has(requestId)) return;
    if (isApproval && approvalDetailsByRequestId.has(requestId)) return;
    const existingInFlight = inFlightRequestDetails.get(requestId);
    if (existingInFlight) {
      await existingInFlight;
      return;
    }

    const run = (async () => {
      try {
        const projection: any = await Effect.runPromise(
          rpcClient["orchestration.getThreadProjection"]({ threadId: ThreadId.make(threadId) }),
        );
        const thread = threadsById.get(threadId);
        if (disposed || !thread || thread.pendingRuntimeRequest?.id !== requestId) {
          return;
        }
        const items: any[] = projection?.turnItems ?? [];
        let updated = false;

        if (isUserInput) {
          const userInputItem = findLastItem(
            items,
            (ti: any) => ti.type === "user_input_request" && ti.requestId === requestId,
          );
          if (userInputItem?.questions && userInputItem.questions.length > 0) {
            questionsByRequestId.set(requestId, userInputItem.questions);
            updated = true;
          }
        } else if (isApproval) {
          const approvalItem = findLastItem(
            items,
            (ti: any) => ti.type === "approval_request" && ti.requestId === requestId,
          );
          if (approvalItem) {
            approvalDetailsByRequestId.set(requestId, {
              ...(typeof approvalItem.prompt === "string" ? { prompt: approvalItem.prompt } : {}),
              ...(typeof approvalItem.reason === "string" ? { reason: approvalItem.reason } : {}),
              ...(typeof approvalItem.appName === "string" ? { appName: approvalItem.appName } : {}),
              ...(Array.isArray(approvalItem.options) ? { options: approvalItem.options } : {}),
            });
            updated = true;
          }
        }

        if (updated) publishThread(thread);
      } catch {
        /* non-fatal fallback */
      } finally {
        inFlightRequestDetails.delete(requestId);
      }
    })();
    inFlightRequestDetails.set(requestId, run);
    await run;
  };

  await providerAdmin.refreshProviderStatus();

  const handleStreamItem = (item: OrchestrationV2ShellStreamItem) => {
    if (item.kind === "synchronized" || item.kind === "snapshot-required") {
      return;
    }

    if (item.kind === "snapshot") {
      // Upstream enrichment snapshots update project metadata only; their empty
      // thread list is not an authoritative replacement of the watched threads.
      if (item.resolvedRepositoryIdentityRoots !== undefined) {
        for (const project of item.snapshot.projects) {
          projectsById.set(project.id, project);
          projectIdByWorkspaceRoot.set(NodePath.resolve(project.workspaceRoot), project.id);
        }
        return;
      }
      epoch += 1;
      lastEngineSequence = item.snapshot.snapshotSequence;
      adapterSequence = 1;
      projectsById.clear();
      projectIdByWorkspaceRoot.clear();
      threadsById.clear();

      for (const proj of item.snapshot.projects) {
        projectsById.set(proj.id, proj);
        projectIdByWorkspaceRoot.set(NodePath.resolve(proj.workspaceRoot), proj.id);
      }
      for (const thread of item.snapshot.threads) {
        if (thread.deletedAt === null && thread.archivedAt === null) {
          threadsById.set(thread.id, thread);
          if (
            (!isScratch(thread.projectId) || thread.settledOverride === "settled") &&
            scratchFolderStates.get(thread.id) === "recreated"
          ) {
            scratchFolderStates.delete(thread.id);
          }
        }
      }

      const observations: SourceSubjectObservation[] = [];
      for (const thread of threadsById.values()) {
        if (!isVisibleThread(thread)) continue;
        if (thread.pendingRuntimeRequest !== null) {
          resolvePendingRuntimeRequestDetails(
            thread.id,
            thread.pendingRuntimeRequest.id,
            thread.pendingRuntimeRequest.kind,
          );
        }
        const mapped = mapThread(thread);
        if (mapped) {
          observations.push(mapped);
        }
      }

      companion.setEngineStatus({
        mode,
        connected: true,
        endpoint: origin,
        environmentId,
        diagnostic: "Connected",
      });
      companion.ingestSourceSnapshot({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch,
        sequence: adapterSequence,
        subjects: observations,
      });
      for (const thread of threadsById.values()) {
        if (isVisibleThread(thread)) {
          void refreshSettledScratchFolderState(thread);
        }
      }
      Effect.runSync(Deferred.succeed(firstSnapshotReady, undefined));
      return;
    }

    if (item.sequence > lastEngineSequence) {
      lastEngineSequence = item.sequence;
    }

    if (item.kind === "project.updated" || item.kind === "project.removed") {
      if (item.kind === "project.updated") {
        upsertProject(item.project);
        for (const thread of threadsById.values()) {
          if (thread.projectId === item.project.id && isVisibleThread(thread)) {
            publishThread(thread);
          }
        }
      } else {
        const removed = projectsById.get(item.projectId);
        if (removed) {
          projectIdByWorkspaceRoot.delete(NodePath.resolve(removed.workspaceRoot));
        }
        projectsById.delete(item.projectId);
      }
      return;
    }

    const dispatchSubjectRemove = (threadId: string, instanceId: string, sequence: number) => {
      const prev = threadsById.get(threadId);
      clearCachedRequestDetails(prev?.pendingRuntimeRequest?.id);
      threadsById.delete(threadId);
      adapterSequence += 1;
      companion.ingestSourceEvent({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch,
        sequence: adapterSequence,
        eventId: `engine-seq-${sequence}-${adapterSequence}`,
        kind: "subject.remove",
        subjectKey: {
          environmentId,
          kind: "agent-thread",
          providerId: providerAdmin.providerIdByInstanceId.get(instanceId) ?? inferProviderId(instanceId),
          providerInstanceId: instanceId,
          nativeId: threadId,
        },
      });
    };

    if (item.kind === "thread.removed") {
      const existing = threadsById.get(item.threadId);
      if (!existing) return;
      dispatchSubjectRemove(item.threadId, existing.providerInstanceId, item.sequence);
      return;
    }

    if (item.kind === "thread.updated") {
      if (
        item.location === "archive" ||
        item.thread.deletedAt !== null ||
        item.thread.archivedAt !== null
      ) {
        const existing = threadsById.get(item.thread.id);
        const instanceId = existing?.providerInstanceId ?? item.thread.providerInstanceId;
        dispatchSubjectRemove(item.thread.id, instanceId, item.sequence);
        return;
      }

      const previousThread = threadsById.get(item.thread.id);
      const previousRequestId = previousThread?.pendingRuntimeRequest?.id;
      const nextRequestId = item.thread.pendingRuntimeRequest?.id;
      if (previousRequestId && previousRequestId !== nextRequestId) {
        clearCachedRequestDetails(previousRequestId);
      }

      threadsById.set(item.thread.id, item.thread);
      if (!isScratch(item.thread.projectId)) {
        scratchFolderStates.delete(item.thread.id);
      } else if (
        previousThread?.settledOverride !== "settled" &&
        item.thread.settledOverride === "settled" &&
        scratchFolderStates.get(item.thread.id) === "recreated"
      ) {
        scratchFolderStates.delete(item.thread.id);
      }
      if (item.thread.pendingRuntimeRequest !== null) {
        resolvePendingRuntimeRequestDetails(
          item.thread.id,
          item.thread.pendingRuntimeRequest.id,
          item.thread.pendingRuntimeRequest.kind,
        );
      }
      publishThread(item.thread);
      void refreshSettledScratchFolderState(item.thread);
    }
  };

  const streamFiber = Effect.runFork(
    rpcClient["orchestration.subscribeShell"]({}).pipe(
      Stream.runForEach((item) => Effect.sync(() => handleStreamItem(item))),
      Effect.catchCause((cause) =>
        Effect.sync(() => {
          Effect.runSync(Deferred.fail(firstSnapshotReady, cause));
          if (!disposed) {
            companion.markSourceDisconnected(T3_ENGINE_SOURCE_ID, {
              diagnostic: "Engine shell subscription ended",
            });
          }
        }),
      ),
    ),
  );

  const providerStreamFiber = Effect.runFork(
    rpcClient["subscribeServerConfig"]({}).pipe(
      Stream.runForEach((event) => Effect.sync(() => {
        if (disposed) return;
        if (event.type === "snapshot" && event.config.scratchWorkspaceRoot) {
          updateScratchRoot(event.config.scratchWorkspaceRoot);
        }
        providerAdmin.applyServerConfigEvent(event as any);
      })),
      Effect.catchCause(() => Effect.sync(() => {
        if (!disposed) companion.setEngineStatus({ diagnostic: "Provider status stream ended" });
      })),
    ),
  );

  const ensureProjectForCwd = async (
    cwd: string,
  ): Promise<{ readonly projectId: ProjectId; readonly title: string }> => {
    const dirCheck = resolveAndValidateWorkspaceDirectory(cwd);
    if (!dirCheck.ok) {
      throw new CompanionCommandError("capability_unavailable", dirCheck.error);
    }
    const normalizedCwd = dirCheck.path;
    const realCwd = await NodeFS.realpath(normalizedCwd);
    const realRoot = await NodeFS.realpath(scratchWorkspaceDir).catch((error: NodeJS.ErrnoException) => {
      if (error.code === "ENOENT") return undefined;
      throw error;
    });
    if (realCwd === realRoot || normalizedCwd === scratchWorkspaceDir) {
      throw new CompanionCommandError("capability_unavailable", "Choose Blank to start a Scratch session.");
    }
    for (const existing of projectsById.values()) {
      if (NodePath.resolve(existing.workspaceRoot) === normalizedCwd) {
        projectIdByWorkspaceRoot.set(normalizedCwd, existing.id);
        return { projectId: existing.id, title: existing.title };
      }
    }
    const defaultTitle = sanitizeDisplayLabel(
      NodePath.basename(normalizedCwd) || "workspace",
      "workspace",
    );
    const cachedId = projectIdByWorkspaceRoot.get(normalizedCwd);
    if (cachedId) {
      return {
        projectId: cachedId,
        title: projectsById.get(cachedId)?.title ?? defaultTitle,
      };
    }
    const projectId = ProjectId.make(NodeCrypto.randomUUID());
    await Effect.runPromise(
      rpcClient["projects.mutate"]({
        type: "project.create",
        commandId: CommandId.make(NodeCrypto.randomUUID()),
        projectId,
        title: defaultTitle,
        workspaceRoot: normalizedCwd,
      }),
    );
    projectIdByWorkspaceRoot.set(normalizedCwd, projectId);
    return { projectId, title: defaultTitle };
  };

  const validatePendingRequestPreconditions = (
    input: { subjectKey: SubjectKey; requestId: string; turnId: string },
    action: "approve" | "answer",
  ): OrchestrationV2ThreadShell => {
    if (input.subjectKey.environmentId !== environmentId) {
      throw new CompanionCommandError(
        "identity_mismatch",
        `Target environment ${input.subjectKey.environmentId} does not match connected engine ${environmentId}.`,
      );
    }
    const thread = threadsById.get(input.subjectKey.nativeId);
    if (!thread) {
      throw new CompanionCommandError(
        "subject_not_found",
        `Thread ${input.subjectKey.nativeId} not found on connected engine.`,
      );
    }
    if (thread.providerInstanceId !== input.subjectKey.providerInstanceId) {
      throw new CompanionCommandError(
        "identity_mismatch",
        `Provider instance ${input.subjectKey.providerInstanceId} does not match thread instance ${thread.providerInstanceId}.`,
      );
    }
    if (
      !thread.pendingRuntimeRequest ||
      thread.pendingRuntimeRequest.id !== input.requestId
    ) {
      throw new CompanionCommandError(
        "expired_attention_handle",
        `Attention request ${input.requestId} is no longer pending on thread ${input.subjectKey.nativeId}.`,
      );
    }
    const kind = thread.pendingRuntimeRequest.kind;
    if (action === "approve") {
      if (!PERMISSION_REQUEST_KINDS.has(kind)) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Attention request ${input.requestId} has kind '${kind}', expected a permission approval request.`,
        );
      }
    } else if (action === "answer") {
      if (kind !== "user_input") {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Attention request ${input.requestId} has kind '${kind}', expected a user_input question request.`,
        );
      }
    }
    const boundTurnId =
      (thread.pendingRuntimeRequest as any)?.turnId ?? thread.activeRunId ?? thread.latestRunId;
    if (!boundTurnId || input.turnId !== boundTurnId) {
      const actionDisplay = action === "approve" ? "Approval" : "Answer";
      throw new CompanionCommandError(
        "turn_mismatch",
        `${actionDisplay} turn mismatch: expected ${boundTurnId ?? "active turn"}, received ${input.turnId}.`,
      );
    }
    return thread;
  };

  const requireManagedThread = (subjectKey: SubjectKey): OrchestrationV2ThreadShell => {
    if (subjectKey.environmentId !== environmentId) {
      throw new CompanionCommandError(
        "identity_mismatch",
        `Target environment ${subjectKey.environmentId} does not match connected engine ${environmentId}.`,
      );
    }
    const thread = threadsById.get(subjectKey.nativeId);
    if (!thread) {
      throw new CompanionCommandError(
        "subject_not_found",
        `Thread ${subjectKey.nativeId} not found on connected engine.`,
      );
    }
    if (thread.archivedAt !== null || thread.deletedAt !== null) {
      throw new CompanionCommandError(
        "capability_unavailable",
        `Thread ${subjectKey.nativeId} is archived or deleted.`,
      );
    }
    return thread;
  };

  const dispatchUnsettle = async (threadId: string) => {
    await Effect.runPromise(
      rpcClient["orchestration.dispatchCommand"]({
        type: "thread.unsettle",
        commandId: CommandId.make(NodeCrypto.randomUUID()),
        threadId: ThreadId.make(threadId),
        reason: "user",
      }),
    );
  };

  type DispatchMode = Extract<OrchestrationV2Command, { type: "message.dispatch" }>["dispatchMode"];
  const userMessage = (text: string) => ({
    messageId: MessageId.make(NodeCrypto.randomUUID()),
    text,
    attachments: [],
  });
  const dispatchMessage = (threadId: ThreadId, text: string, dispatchMode: DispatchMode) =>
    Effect.runPromise(rpcClient["orchestration.dispatchCommand"]({
      type: "message.dispatch",
      createdBy: "user",
      creationSource: "server",
      commandId: CommandId.make(NodeCrypto.randomUUID()),
      threadId,
      ...userMessage(text),
      dispatchMode,
    }));

  const checkThreadFolder = async (thread: OrchestrationV2ThreadShell) => {
    requireRoot();
    if (isScratch(thread.projectId)) {
      await requireScratchFolder(scratchWorkspaceDir, thread.worktreePath);
    }
  };

  const forkAndSwitchThread = async (input: {
    readonly sourceThread: OrchestrationV2ThreadShell;
    readonly title?: string;
    readonly switchSelection?: {
      readonly instanceId: ProviderInstanceId;
      readonly model: string;
      readonly options?: { id: string; value: string }[];
    };
  }): Promise<ThreadId> => {
    const targetThreadId = ThreadId.make(NodeCrypto.randomUUID());
    const forkTitle =
      typeof input.title === "string" && input.title.trim().length > 0
        ? sanitizeDisplayLabel(input.title, input.sourceThread.title)
        : undefined;
    try {
      await Effect.runPromise(
        rpcClient["orchestration.dispatchCommand"]({
          type: "thread.fork",
          createdBy: "user",
          creationSource: "server",
          commandId: CommandId.make(NodeCrypto.randomUUID()),
          sourceThreadId: input.sourceThread.id,
          targetThreadId,
          sourcePoint: { type: "latest_stable" },
          ...(forkTitle !== undefined ? { title: forkTitle } : {}),
        }),
      );
    } catch (err: any) {
      throw new CompanionCommandError(
        "capability_unavailable",
        `Failed to fork session: ${redactSecrets(err?.message || String(err))}`,
      );
    }

    if (input.switchSelection) {
      try {
        await Effect.runPromise(
          rpcClient["orchestration.dispatchCommand"]({
            type: "provider.switch",
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            threadId: targetThreadId,
            modelSelection: input.switchSelection,
          }),
        );
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to switch copied session account: ${redactSecrets(err?.message || String(err))}`,
        );
      }
    }

    return targetThreadId;
  };

  const ensureScratchFolderForResume = async (
    thread: OrchestrationV2ThreadShell,
  ): Promise<{ readonly recreated: boolean }> => {
    requireRoot();
    if (!isScratch(thread.projectId)) {
      return { recreated: false };
    }
    return recreateCleanedScratchFolder({
      scratchRoot: scratchWorkspaceDir,
      folder: thread.worktreePath,
    });
  };

  const markScratchFolderAfterResume = (
    thread: OrchestrationV2ThreadShell,
    recreated: boolean,
  ) => {
    if (recreated) {
      setScratchFolderState(thread.id, "recreated", thread);
    } else if (scratchFolderStates.get(thread.id) === "cleaned") {
      setScratchFolderState(thread.id, undefined, thread);
    }
  };

  const cleanupNow = options.scratchCleanupNow ?? options.companionOptions?.now ?? (() => new Date());
  let inFlightScratchCleanup: Promise<ScratchCleanupRunSummary> | null = null;
  const runScratchCleanupPass = async (
    policy: ScratchCleanupSettings,
  ): Promise<ScratchCleanupRunSummary> => {
    if (inFlightScratchCleanup) {
      return inFlightScratchCleanup;
    }
    const run = evaluateAndCleanScratchFolders({
      policy,
      now: cleanupNow,
      scratchRoot: scratchWorkspaceDir,
      rootKnown,
      getLiveThreads: () =>
        Array.from(threadsById.values(), (t) => ({
          id: t.id,
          projectId: t.projectId,
          worktreePath: t.worktreePath,
          settledOverride: t.settledOverride,
          settledAt: DateTime.isDateTime(t.settledAt) ? DateTime.formatIso(t.settledAt) : t.settledAt,
          activeRunId: t.activeRunId,
          archivedAt: DateTime.isDateTime(t.archivedAt) ? DateTime.formatIso(t.archivedAt) : t.archivedAt,
          deletedAt: DateTime.isDateTime(t.deletedAt) ? DateTime.formatIso(t.deletedAt) : t.deletedAt,
        })),
      getLiveProjects: () =>
        Array.from(projectsById.values(), (p) => ({
          id: p.id,
          workspaceRoot: p.workspaceRoot,
        })),
      isScratchProject: isScratch,
      onRemoved: ({ threadId }) => {
        setScratchFolderState(threadId, "cleaned");
      },
      onLog: (level, message, fields) => {
        options.companionOptions?.onLog?.({ level, message, ...(fields ? { fields } : {}) });
      },
    }).finally(() => {
      inFlightScratchCleanup = null;
    });
    inFlightScratchCleanup = run;
    return run;
  };

  const unregisterHandlers = companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
    getScratchWorkspaceDir: () => rootKnown ? scratchWorkspaceDir : "",
    recheckProvider: async (instanceId) => {
      await providerAdmin.refreshProvider(instanceId);
    },
    start: async (input) => {
      requireRoot();
      const { resolvedInstanceId, instanceId, effectiveProviderId } =
        providerAdmin.resolveValidatedProviderTarget({
          providerId: input.providerId,
          ...(input.providerInstanceId !== undefined ? { instanceId: input.providerInstanceId } : {}),
        });
      if (!providerAdmin.isKnownDriver(effectiveProviderId)) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Unsupported provider "${effectiveProviderId}" for starting threads.`,
        );
      }
      providerAdmin.assertModelAvailable(resolvedInstanceId, input.model);
      const selection = await providerAdmin.resolveLaunchModel(effectiveProviderId, resolvedInstanceId, input);
      const modelSelection = { instanceId, ...selection };
      const isBlankMode = input.mode === "blank";
      const project: { projectId: ProjectId; title?: string } = isBlankMode
        ? await Effect.runPromise(rpcClient["projects.ensureScratch"]({}))
        : await ensureProjectForCwd(input.cwd ?? "");
      const { projectId } = project;
      if (isBlankMode) scratchProjects.add(projectId);
      const threadId = ThreadId.make(NodeCrypto.randomUUID());
      const fallbackTitle = isBlankMode ? "Blank session" : "New session";
      const explicitTitle =
        typeof input.title === "string" && input.title.trim().length > 0 ? input.title : undefined;
      const rawTitle =
        explicitTitle ?? (isBlankMode && input.prompt.trim().length > 0 ? input.prompt : undefined);
      const title = sanitizeDisplayLabel(rawTitle, fallbackTitle);
      const runtimeMode: RuntimeMode = input.runtimeMode ?? "approval-required";

      if (input.prompt.trim().length > 0) {
        const launch = await Effect.runPromise(
          rpcClient["orchestration.launchThread"]({
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            creationSource: "server",
            threadId,
            projectId,
            title,
            modelSelection,
            runtimeMode,
            interactionMode: "default",
            workspaceStrategy: { type: "root" },
            // Scratch allocation can return a root-only thread. Never send a prompt until checked.
            ...(isBlankMode ? {} : { initialMessage: userMessage(input.prompt) }),
          }),
        );
        if (isBlankMode) {
          try {
            await requireScratchFolder(scratchWorkspaceDir, launch.projection.thread.worktreePath);
            await dispatchMessage(launch.threadId, input.prompt, { type: "start_immediately" });
          } catch (error) {
            await Effect.runPromise(rpcClient["orchestration.dispatchCommand"]({
              type: "thread.delete",
              commandId: CommandId.make(NodeCrypto.randomUUID()),
              threadId: launch.threadId,
              onlyIfUnused: true,
            })).catch(() => undefined);
            throw error;
          }
        }
      } else {
        await Effect.runPromise(
          rpcClient["orchestration.dispatchCommand"]({
            type: "thread.create",
            createdBy: "user",
            creationSource: "server",
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            threadId,
            projectId,
            title,
            modelSelection,
            runtimeMode,
            interactionMode: "default",
            branch: null,
            worktreePath: null,
          }),
        );
      }

      providerAdmin.registerInstanceDriver(resolvedInstanceId, effectiveProviderId);

      return {
        subjectKey: {
          environmentId,
          kind: "agent-thread",
          providerId: effectiveProviderId,
          providerInstanceId: resolvedInstanceId,
          nativeId: threadId,
        },
        model: selection.model,
        ...(project.title ? { projectTitle: project.title } : {}),
      };
    },

    prompt: async (subjectKey, text, options) => {
      const thread = requireManagedThread(subjectKey);
      let recreatedScratchFolder = false;
      if (
        isScratch(thread.projectId) &&
        (thread.settledOverride === "settled" || scratchFolderStates.get(thread.id) === "cleaned")
      ) {
        const result = await ensureScratchFolderForResume(thread);
        recreatedScratchFolder = result.recreated;
      } else {
        await checkThreadFolder(thread);
      }
      const dispatchMode =
        thread.activeRunId != null
          ? options?.deliveryMode === "queue"
            ? ({ type: "queue_after_active" } as const)
            : ({ type: "steer_active", targetRunId: thread.activeRunId } as const)
          : ({ type: "start_immediately" } as const);

      try {
        if (thread.settledOverride === "settled") {
          await dispatchUnsettle(subjectKey.nativeId);
        }
        await dispatchMessage(thread.id, text, dispatchMode);
        if (isScratch(thread.projectId)) {
          markScratchFolderAfterResume(thread, recreatedScratchFolder);
        }
        return recreatedScratchFolder ? { recreatedScratchFolder: true } : undefined;
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to dispatch prompt: ${err?.message || String(err)}`,
        );
      }
    },

    stop: async (subjectKey) => {
      requireManagedThread(subjectKey);
      try {
        await Effect.runPromise(
          rpcClient["orchestration.dispatchCommand"]({
            type: "thread.stop",
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            threadId: ThreadId.make(subjectKey.nativeId),
            stopDelegatedTasks: true,
          }),
        );
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to stop thread: ${err?.message || String(err)}`,
        );
      }
    },

    settle: async (subjectKey) => {
      requireManagedThread(subjectKey);
      try {
        await Effect.runPromise(
          rpcClient["orchestration.dispatchCommand"]({
            type: "thread.settle",
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            threadId: ThreadId.make(subjectKey.nativeId),
          }),
        );
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to archive thread: ${err?.message || String(err)}`,
        );
      }
    },

    unsettle: async (subjectKey) => {
      const thread = requireManagedThread(subjectKey);
      const managedScratch =
        isScratch(thread.projectId) &&
        rootKnown &&
        isScratchChild(scratchWorkspaceDir, thread.worktreePath);
      const folderResult = managedScratch
        ? await ensureScratchFolderForResume(thread)
        : { recreated: false };
      try {
        await dispatchUnsettle(subjectKey.nativeId);
        if (managedScratch) {
          markScratchFolderAfterResume(thread, folderResult.recreated);
        }
        return folderResult.recreated ? { recreatedScratchFolder: true } : undefined;
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to restore thread: ${err?.message || String(err)}`,
        );
      }
    },

    approve: async (input) => {
      validatePendingRequestPreconditions(input, "approve");
      try {
        await Effect.runPromise(
          rpcClient["orchestration.dispatchCommand"]({
            type: "runtime-request.respond",
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            threadId: ThreadId.make(input.subjectKey.nativeId),
            requestId: RuntimeRequestId.make(input.requestId),
            decision: input.decision,
          }),
        );
      } catch (err: any) {
        throw new CompanionCommandError(
          "expired_attention_handle",
          `Runtime request failed to resolve: ${err?.message || String(err)}`,
        );
      }
    },

    answer: async (input) => {
      validatePendingRequestPreconditions(input, "answer");
      let effectiveQuestionId = input.questionId;
      let effectiveAnswers = input.answers;
      const answerKeys = effectiveAnswers ? Object.keys(effectiveAnswers) : [];
      const isGenericFallbackAnswer =
        effectiveQuestionId === undefined &&
        (effectiveAnswers === undefined ||
          (answerKeys.length === 1 && answerKeys[0] === "answer"));
      if (isGenericFallbackAnswer) {
        if (!questionsByRequestId.has(input.requestId)) {
          await resolvePendingRuntimeRequestDetails(
            input.subjectKey.nativeId,
            input.requestId,
            "user_input",
          );
        }
        const questions = questionsByRequestId.get(input.requestId);
        const firstQuestionId = questions?.[0]?.id;
        if (
          typeof firstQuestionId === "string" &&
          firstQuestionId.trim() !== "" &&
          !questions?.some((q) => q?.id === "answer")
        ) {
          effectiveQuestionId = firstQuestionId;
          if (effectiveAnswers !== undefined) {
            effectiveAnswers = { [firstQuestionId]: effectiveAnswers["answer"] };
          }
        }
      }
      try {
        await Effect.runPromise(
          rpcClient["orchestration.dispatchCommand"]({
            type: "runtime-request.respond",
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            threadId: ThreadId.make(input.subjectKey.nativeId),
            requestId: RuntimeRequestId.make(input.requestId),
            decision: "accept",
            answers: normalizeAnswerMap(input.text, effectiveQuestionId, effectiveAnswers),
          }),
        );
      } catch (err: any) {
        throw new CompanionCommandError(
          "expired_attention_handle",
          `Runtime request failed to resolve: ${err?.message || String(err)}`,
        );
      }
    },

    resume: async (input) => {
      const thread = requireManagedThread(input.subjectKey);
      const folderResult = isScratch(thread.projectId)
        ? await ensureScratchFolderForResume(thread)
        : (await checkThreadFolder(thread), { recreated: false });
      try {
        if (thread.settledOverride === "settled") {
          await dispatchUnsettle(input.subjectKey.nativeId);
        }
        await dispatchMessage(thread.id, input.prompt ?? "Continue", { type: "start_immediately" });
        if (isScratch(thread.projectId)) {
          markScratchFolderAfterResume(thread, folderResult.recreated);
        }
        return folderResult.recreated ? { recreatedScratchFolder: true } : undefined;
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to resume thread: ${err?.message || String(err)}`,
        );
      }
    },

    runScratchCleanup: async (policy) => runScratchCleanupPass(policy),

    configureProvider: providerAdmin.configureProvider,
    mutateProviderInstance: providerAdmin.mutateProviderInstance,
    authStart: providerAdmin.authStart,
    authCancel: providerAdmin.authCancel,
    authLogout: providerAdmin.authLogout,

    promote: async (input) => {
      requireRoot();
      const thread = requireManagedThread(input.subjectKey);
      if (!isScratch(thread.projectId)) {
        throw new CompanionCommandError(
          "capability_unavailable",
          "Only Scratch sessions can be turned into a project.",
        );
      }
      await requireScratchFolder(scratchWorkspaceDir, thread.worktreePath);
      const sourceFolder = NodePath.resolve(thread.worktreePath!);
      const requestedName = typeof input.name === "string" ? input.name.trim() : "";
      const projectName = sanitizeDisplayLabel(
        requestedName || thread.title || NodePath.basename(sourceFolder) || "project",
        NodePath.basename(sourceFolder) || "project",
      );

      const rawDest = typeof input.destinationDir === "string" ? input.destinationDir : "";
      const realSource = await NodeFS.realpath(sourceFolder).catch(() => sourceFolder);
      const hasRawDest = rawDest.length > 0 && rawDest.trim().length > 0;
      const isSameFolder =
        !hasRawDest ||
        (rawDest === rawDest.trimEnd() &&
          NodePath.isAbsolute(rawDest.trim()) &&
          (NodePath.resolve(rawDest.trim()) === sourceFolder ||
            (await NodeFS.realpath(NodePath.resolve(rawDest.trim())).catch(() => undefined)) ===
              realSource));

      let resolvedDest: string | undefined;
      if (!isSameFolder) {
        resolvedDest = await validateAlternateDestination({
          rawDest,
          sourceFolder,
          realSource,
          scratchWorkspaceDir,
          existingProjectRoots: [...projectsById.values()].map((p) => p.workspaceRoot),
        });
      }

      const affectedThreads: OrchestrationV2ThreadShell[] = [thread];
      for (const candidate of threadsById.values()) {
        if (
          candidate.id !== thread.id &&
          candidate.deletedAt === null &&
          candidate.archivedAt === null &&
          isScratch(candidate.projectId) &&
          candidate.worktreePath !== null &&
          NodePath.resolve(candidate.worktreePath) === sourceFolder
        ) {
          affectedThreads.push(candidate);
        }
      }

      // Use the bundled engine's in-place promotion first: it atomically verifies
      // unfinished work and adopts all active & archived threads sharing this folder.
      let projectId: ProjectId;
      try {
        const promoted = await Effect.runPromise(
          rpcClient["projects.createFromThread"]({ threadId: thread.id }),
        );
        projectId = promoted.projectId;
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          err?.message || "Could not turn Scratch session into a project.",
        );
      }

      const originalScratchProjectId = thread.projectId;
      const publishPromoted = (updatedProject: OrchestrationProjectShell) => {
        upsertProject(updatedProject);
        for (const candidate of affectedThreads) {
          const latest = threadsById.get(candidate.id) ?? candidate;
          const updatedThread: OrchestrationV2ThreadShell = {
            ...latest,
            projectId: updatedProject.id,
            worktreePath: null,
          };
          threadsById.set(updatedThread.id, updatedThread);
          if (isVisibleThread(updatedThread)) {
            publishThread(updatedThread);
          }
        }
      };

      const rollbackEnginePromotion = async () => {
        let allThreadsRestored = true;
        for (const candidate of affectedThreads) {
          try {
            const movedToScratch = await Effect.runPromise(
              rpcClient["threads.moveWorkspace"]({
                threadId: candidate.id,
                target: { type: "scratch" },
              }),
            );
            await Effect.runPromise(
              rpcClient["threads.moveWorkspace"]({
                threadId: candidate.id,
                target: { type: "directory", path: sourceFolder },
              }),
            );
            if (NodePath.resolve(movedToScratch.cwd) !== sourceFolder) {
              await NodeFS.rm(movedToScratch.cwd, { recursive: true, force: true }).catch(() => {});
            }
            const latest = threadsById.get(candidate.id) ?? candidate;
            const restored: OrchestrationV2ThreadShell = {
              ...latest,
              projectId: originalScratchProjectId,
              worktreePath: sourceFolder,
            };
            threadsById.set(restored.id, restored);
            if (isVisibleThread(restored)) {
              publishThread(restored);
            }
          } catch {
            allThreadsRestored = false;
          }
        }
        if (!allThreadsRestored) return;
        // Omit force:true so the engine refuses to cascade-delete if any adopted
        // (including archived) thread is still attached to this project.
        try {
          await Effect.runPromise(
            rpcClient["projects.mutate"]({
              type: "project.delete",
              commandId: CommandId.make(NodeCrypto.randomUUID()),
              projectId,
            }),
          );
          const removed = projectsById.get(projectId);
          if (removed) {
            projectIdByWorkspaceRoot.delete(NodePath.resolve(removed.workspaceRoot));
          }
          projectsById.delete(projectId);
        } catch {
          // Non-empty project safely preserved rather than cascade-deleting threads.
        }
      };

      if (isSameFolder) {
        try {
          const updatedProject = await Effect.runPromise(
            rpcClient["projects.mutate"]({
              type: "project.update",
              commandId: CommandId.make(NodeCrypto.randomUUID()),
              projectId,
              title: projectName,
            }),
          );
          publishPromoted(updatedProject);
        } catch (err: any) {
          throw new CompanionCommandError(
            "capability_unavailable",
            `Project was created, but renaming it failed: ${err?.message || String(err)}`,
          );
        }
        return {
          projectId,
          workspaceDir: sourceFolder,
          name: projectName,
          moved: false,
        };
      }

      // Alternate destination: move files safely, then atomically update the project's
      // workspaceRoot & title so every adopted active & archived thread follows together.
      const targetDir = resolvedDest!;
      let usedCrossDeviceCopy = false;
      try {
        const moveOutcome = await moveDirectorySafely(sourceFolder, targetDir);
        usedCrossDeviceCopy = moveOutcome.usedCrossDeviceCopy;
      } catch (err) {
        await rollbackEnginePromotion();
        throw err;
      }

      let updatedProject: OrchestrationProjectShell;
      try {
        updatedProject = await Effect.runPromise(
          rpcClient["projects.mutate"]({
            type: "project.update",
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            projectId,
            title: projectName,
            workspaceRoot: targetDir,
          }),
        );
      } catch (err: any) {
        await rollbackDirectoryMove(sourceFolder, targetDir, usedCrossDeviceCopy);
        await rollbackEnginePromotion();
        throw new CompanionCommandError(
          "capability_unavailable",
          `Could not turn Scratch session into a project: ${err?.message || String(err)}`,
        );
      }

      if (usedCrossDeviceCopy) {
        await NodeFS.rm(sourceFolder, { recursive: true, force: true }).catch(() => {});
      }

      publishPromoted(updatedProject);
      return {
        projectId,
        workspaceDir: targetDir,
        name: projectName,
        moved: true,
      };
    },

    getHistory: async (input) => {
      const thread = requireManagedThread(input.subjectKey);
      if (thread.archivedAt !== null || thread.deletedAt !== null) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Thread ${input.subjectKey.nativeId} is archived or deleted.`,
        );
      }

      const headers = {
        authorization: `Bearer ${bearerToken}`,
        [ORCHESTRATION_PROTOCOL_HEADER]: String(ORCHESTRATION_PROTOCOL_VERSION),
      };
      const encodedThreadId = encodeURIComponent(thread.id);
      const subjectId = formatSubjectKey(input.subjectKey);

      const fetchHistoryJson = async <T>(
        endpointUrl: string,
        label: string,
        invalidCursorStatus = false,
      ): Promise<T> => {
        let response: Response;
        try {
          response = await fetch(endpointUrl, { headers });
        } catch (err: any) {
          throw new CompanionCommandError(
            "engine_unavailable",
            `Failed to query ${label}: ${err?.message || String(err)}`,
          );
        }
        if (response.status === 404) {
          throw new CompanionCommandError(
            "subject_not_found",
            `Thread ${input.subjectKey.nativeId} not found on engine.`,
          );
        }
        if (invalidCursorStatus && response.status === 400) {
          throw new CompanionCommandError(
            "capability_unavailable",
            `Invalid history cursor for thread ${input.subjectKey.nativeId}.`,
          );
        }
        if (!response.ok) {
          throw new CompanionCommandError(
            "engine_unavailable",
            `Engine ${label} returned status ${response.status}.`,
          );
        }
        return (await response.json()) as T;
      };

      const workspaceDir = workspaceForThread(thread);

      if (input.cursor) {
        const payload = await fetchHistoryJson<{
          items?: ReadonlyArray<any>;
          nextCursor?: string | null;
          hasMoreHistory?: boolean;
        }>(
          `${origin}/api/orchestration/threads/${encodedThreadId}/history?cursor=${encodeURIComponent(input.cursor)}`,
          "thread history",
          true,
        );
        const entries = mapTurnItemsToHistoryEntries({
          items: payload.items ?? [],
          runtimeRequests: [],
          pendingRequestId: thread.pendingRuntimeRequest?.id,
          workspaceDir,
        });
        return {
          subjectId,
          entries,
          nextCursor: payload.nextCursor ?? null,
          hasMore: Boolean(payload.hasMoreHistory),
        };
      }

      const payload = await fetchHistoryJson<{
        projection?: {
          visibleTurnItems?: ReadonlyArray<any>;
          turnItems?: ReadonlyArray<any>;
          runtimeRequests?: ReadonlyArray<any>;
        };
        historyCursor?: string | null;
        hasMoreHistory?: boolean;
      }>(
        `${origin}/api/orchestration/threads/${encodedThreadId}/bounded`,
        "bounded thread projection",
      );
      const rawItems = payload.projection?.visibleTurnItems ?? payload.projection?.turnItems ?? [];
      const entries = mapTurnItemsToHistoryEntries({
        items: rawItems,
        runtimeRequests: payload.projection?.runtimeRequests ?? [],
        pendingRequestId: thread.pendingRuntimeRequest?.id,
        workspaceDir,
      });
      return {
        subjectId,
        entries,
        nextCursor: payload.historyCursor ?? null,
        hasMore: Boolean(payload.hasMoreHistory),
      };
    },

    getDetail: async (input) => {
      const thread = requireManagedThread(input.subjectKey);
      const subjectId = formatSubjectKey(input.subjectKey);
      const workspaceDir = workspaceForThread(thread);
      const threadId = ThreadId.make(thread.id);

      let projection: any;
      try {
        projection = await Effect.runPromise(
          rpcClient["orchestration.getThreadProjection"]({ threadId }),
        );
      } catch (err: any) {
        throw new CompanionCommandError(
          "engine_unavailable",
          `Failed to load inspection details: ${redactSecrets(err?.message || String(err))}`,
        );
      }

      const rawItems: any[] = [
        ...(Array.isArray(projection?.visibleTurnItems) ? projection.visibleTurnItems : []),
        ...(Array.isArray(projection?.turnItems) ? projection.turnItems : []),
      ];

      // Fetch un-omitted item body when an explicit itemId is requested (e.g. older page or omitted command output)
      if (input.itemId) {
        try {
          const fetched: any = await Effect.runPromise(
            rpcClient["orchestration.getTurnItem"]({
              threadId,
              itemId: TurnItemId.make(input.itemId),
            }),
          );
          if (fetched?.item) {
            rawItems.unshift(fetched.item);
          }
        } catch {
          /* Fallback to items already present in projection */
        }
      }

      // Deduplicate by item id, preserving earliest (freshest / full getTurnItem) entry
      const seenItemIds = new Set<string>();
      const dedupedItems: any[] = [];
      for (const rawRow of rawItems) {
        const inner = unwrapTurnItem(rawRow);
        if (!inner || typeof inner !== "object") continue;
        const keyId = String(rawRow?.sourceItemId ?? inner.id ?? "");
        if (keyId && seenItemIds.has(keyId)) continue;
        if (keyId) seenItemIds.add(keyId);
        dedupedItems.push(rawRow);
      }

      let fallbackDiff: string | undefined;
      const checkpoints: any[] = Array.isArray(projection?.checkpoints) ? projection.checkpoints : [];
      const diffQuery = resolveCheckpointDiffQuery({
        checkpoints,
        items: dedupedItems,
        ...(input.itemId !== undefined ? { itemId: input.itemId } : {}),
        ...(input.requestId !== undefined ? { requestId: input.requestId } : {}),
        ...(input.turnId !== undefined ? { turnId: input.turnId } : {}),
      });
      if (diffQuery !== null) {
        try {
          const diffResult: any =
            diffQuery.kind === "turn"
              ? await Effect.runPromise(
                  rpcClient["orchestration.getTurnDiff"]({
                    threadId,
                    fromTurnCount: diffQuery.fromTurnCount,
                    toTurnCount: diffQuery.toTurnCount,
                  }),
                )
              : await Effect.runPromise(
                  rpcClient["orchestration.getFullThreadDiff"]({
                    threadId,
                    toTurnCount: diffQuery.toTurnCount,
                  }),
                );
          if (typeof diffResult?.diff === "string" && diffResult.diff.trim().length > 0) {
            fallbackDiff = diffResult.diff;
          }
        } catch {
          /* Checkpoint diff unavailable (e.g. non-git workspace); fall back to inline item diffs */
        }
      }

      const detail = extractThreadInspectionDetail({
        subjectId,
        items: dedupedItems,
        workspaceDir,
        ...(input.itemId !== undefined ? { itemId: input.itemId } : {}),
        ...(input.requestId !== undefined ? { requestId: input.requestId } : {}),
        ...(input.turnId !== undefined ? { turnId: input.turnId } : {}),
        ...(fallbackDiff !== undefined ? { fallbackDiff } : {}),
      });
      if (!detail) {
        throw new CompanionCommandError(
          "capability_unavailable",
          "Requested inspection target was not found.",
        );
      }
      return detail;
    },

    resolveWorkspaceDir: async (subjectKey) => {
      const thread = requireManagedThread(subjectKey);
      await checkThreadFolder(thread);
      return workspaceForThread(thread);
    },

    fork: async (input) => {
      const sourceThread = requireManagedThread(input.subjectKey);
      await checkThreadFolder(sourceThread);
      const requestedInstance = input.providerInstanceId?.trim() || "";
      const requestedProvider = input.providerId?.trim() || "";
      let targetProviderId = input.subjectKey.providerId;
      let targetInstanceId = input.subjectKey.providerInstanceId;
      let switchSelection:
        | { readonly instanceId: ProviderInstanceId; readonly model: string }
        | undefined;

      // Validate target provider/instance BEFORE dispatching thread.fork so invalid requests never leave orphaned threads.
      if (requestedInstance !== "" || requestedProvider !== "") {
        const resolved = providerAdmin.resolveValidatedProviderTarget({
          providerId: requestedProvider || targetProviderId,
          ...(requestedInstance !== "" ? { instanceId: requestedInstance } : {}),
          validateRequestedProvider: requestedProvider !== "",
        });
        targetProviderId = resolved.effectiveProviderId;
        targetInstanceId = resolved.resolvedInstanceId;

        if (String(sourceThread.providerInstanceId) !== String(resolved.instanceId)) {
          switchSelection = {
            instanceId: resolved.instanceId,
            model: providerAdmin.resolveModel({
              providerId: targetProviderId,
              instanceId: resolved.resolvedInstanceId,
            }),
          };
        }
      }

      const targetThreadId = await forkAndSwitchThread({
        sourceThread,
        ...(input.title !== undefined ? { title: input.title } : {}),
        ...(switchSelection !== undefined ? { switchSelection } : {}),
      });

      return {
        environmentId,
        kind: "agent-thread",
        providerId: targetProviderId,
        providerInstanceId: targetInstanceId,
        nativeId: String(targetThreadId),
      };
    },

    handoff: async (input) => {
      const sourceThread = requireManagedThread(input.subjectKey);
      await checkThreadFolder(sourceThread);
      const trimmedPrompt = input.prompt.trim();
      const requestedInstance = input.providerInstanceId.trim();
      const requestedProvider = input.providerId?.trim() || "";

      // Validate target provider, instance, and model BEFORE dispatching thread.fork so stale targets never leave orphaned threads.
      const resolved = providerAdmin.resolveValidatedProviderTarget({
        providerId: requestedProvider || input.subjectKey.providerId,
        instanceId: requestedInstance,
        validateRequestedProvider: requestedProvider !== "",
      });
      const targetProviderId = resolved.effectiveProviderId;
      const targetInstanceId = resolved.resolvedInstanceId;

      const requestedModel = input.model?.trim();
      const requestedThinking = input.thinking?.trim();
      providerAdmin.assertModelAvailable(targetInstanceId, requestedModel);

      const launchModel = await providerAdmin.resolveLaunchModel(
        targetProviderId,
        targetInstanceId,
        {
          ...(requestedModel ? { model: requestedModel } : {}),
          ...(requestedThinking ? { thinking: requestedThinking } : {}),
        },
      );
      const switchSelection = {
        instanceId: resolved.instanceId,
        ...launchModel,
      };

      // Steps 1 & 2: Fork with history, then switch the copy to the validated destination account and model
      const targetThreadId = await forkAndSwitchThread({
        sourceThread,
        switchSelection,
      });

      // Step 3: Send once to the switched copy (no retries, no silent rerouting)
      try {
        await dispatchMessage(targetThreadId, trimmedPrompt, { type: "start_immediately" });
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to send message to copied session: ${redactSecrets(err?.message || String(err))}`,
        );
      }

      return {
        environmentId,
        kind: "agent-thread",
        providerId: targetProviderId,
        providerInstanceId: targetInstanceId,
        nativeId: String(targetThreadId),
      };
    },
  });

  try {
    await Effect.runPromise(Deferred.await(firstSnapshotReady));
  } catch (error) {
    disposed = true;
    unregisterHandlers();
    providerAdmin.dispose();
    await Effect.runPromise(Fiber.interrupt(providerStreamFiber));
    await Effect.runPromise(Fiber.interrupt(streamFiber));
    await Effect.runPromise(Scope.close(clientScope, Exit.void));
    await cleanupManagedServer();
    throw error;
  }

  const cleanupIntervalMs =
    options.scratchCleanupIntervalMs ?? DEFAULT_SCRATCH_CLEANUP_INTERVAL_MS;
  let cleanupTimer: ReturnType<typeof setInterval> | undefined;
  const triggerScheduledCleanup = () => {
    if (disposed) return;
    const policy = companion.getSettings().scratchCleanup ?? DEFAULT_SCRATCH_CLEANUP_SETTINGS;
    if (policy.retention === "never") return;
    void runScratchCleanupPass(policy).catch(() => {});
  };
  triggerScheduledCleanup();
  if (cleanupIntervalMs > 0) {
    cleanupTimer = setInterval(triggerScheduledCleanup, cleanupIntervalMs);
    cleanupTimer.unref?.();
  }

  return {
    companion,
    engineEndpoint: origin,
    environmentId,
    async dispose() {
      if (disposed) return;
      disposed = true;
      if (cleanupTimer !== undefined) {
        clearInterval(cleanupTimer);
        cleanupTimer = undefined;
      }
      unregisterHandlers();
      providerAdmin.dispose();
      await Effect.runPromise(Fiber.interrupt(providerStreamFiber));
      await Effect.runPromise(Fiber.interrupt(streamFiber));
      await Effect.runPromise(Scope.close(clientScope, Exit.void));
      await cleanupManagedServer();
      await companion.dispose();
    },
  };
}
