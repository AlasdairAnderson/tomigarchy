import * as NodeChildProcess from "node:child_process";
import * as NodeCrypto from "node:crypto";
import * as FS from "node:fs";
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
  DEFAULT_MODEL,
  ExecutionEnvironmentDescriptor,
  isListedThreadLineage,
  MessageId,
  ORCHESTRATION_PROTOCOL_HEADER,
  ORCHESTRATION_PROTOCOL_VERSION,
  type ServerConfig as EngineServerConfig,
  type OrchestrationProjectShell,
  type OrchestrationV2ShellStreamItem,
  type OrchestrationV2ThreadShell,
  ProjectId,
  ProviderInstanceId,
  RuntimeRequestId,
  ThreadId,
  WsRpcGroup,
} from "@t3tools/contracts";
import type { WsRpcProtocolClient } from "@t3tools/client-runtime/rpc";
import * as HostProcess from "@t3tools/shared/HostProcess";
import * as NetService from "@t3tools/shared/Net";
import { exhaustedUsageWindow } from "@t3tools/shared/usageLimits";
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
import { createCompanion, normalizeAnswerMap } from "./companion.ts";
import { sanitizeDisplayLabel } from "./privacy.ts";
import {
  type AttentionRequest,
  type Companion,
  CompanionCommandError,
  type CompanionOptions,
  type CompanionProviderStatus,
  type SourceSubjectObservation,
  type SubjectCapability,
  type SubjectCoverage,
  type SubjectExecution,
  type SubjectFreshness,
  type SubjectKey,
} from "./types.ts";

export const T3_ENGINE_SOURCE_ID = "t3-engine";

const LIVE_RUN_STATUSES = new Set(["preparing", "queued", "starting", "running", "waiting"]);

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

export function resolveWorkspacePath(
  inputPath: string,
  homeDir: string = NodeOS.homedir(),
): string {
  const trimmed = inputPath.trim();
  let expanded = trimmed;
  if (trimmed === "~") {
    expanded = homeDir;
  } else if (trimmed.startsWith("~/") || trimmed.startsWith("~\\")) {
    expanded = NodePath.join(homeDir, trimmed.slice(2));
  }
  return NodePath.resolve(expanded);
}

export const PERMISSION_REQUEST_KINDS: ReadonlySet<string> = new Set([
  "permission",
  "approval",
  "command",
  "file-change",
  "file-read",
  "mcp-elicitation",
]);

export function isValidDirectory(path: string): boolean {
  try {
    return FS.statSync(path).isDirectory();
  } catch {
    return false;
  }
}

export function resolveAndValidateWorkspaceDirectory(
  workspacePath: string,
): { ok: true; path: string } | { ok: false; error: string } {
  const resolved = resolveWorkspacePath(workspacePath);
  if (!isValidDirectory(resolved)) {
    return {
      ok: false,
      error: `Workspace directory does not exist or is not a directory: ${resolved}`,
    };
  }
  return { ok: true, path: resolved };
}

export function validateWorkspaceDirectory(
  inputPath: string,
  homeDir: string = NodeOS.homedir(),
): string {
  const resolved = resolveWorkspacePath(inputPath, homeDir);
  let stat: FS.Stats;
  try {
    stat = FS.statSync(resolved);
  } catch {
    throw new Error(`Workspace directory does not exist: ${resolved}`);
  }
  if (!stat.isDirectory()) {
    throw new Error(`Workspace path is not a directory: ${resolved}`);
  }
  return resolved;
}

function spawnDetachedFallback(command: string, args: string[]): void {
  try {
    const child = NodeChildProcess.spawn(command, args, {
      detached: true,
      stdio: "ignore",
    });
    child.on("error", () => {});
    child.unref();
  } catch {
    /* ignore */
  }
}
export function launchDesktopBrowser(url: string): void {
  if (process.env.NODE_ENV === "test" || process.env.TOMIGARCHY_NO_BROWSER === "1") {
    return;
  }
  try {
    const child = NodeChildProcess.spawn("omarchy", ["launch", "browser", url], {
      detached: true,
      stdio: "ignore",
    });
    child.on("error", () => {
      spawnDetachedFallback("xdg-open", [url]);
    });
    child.unref();
  } catch {
    spawnDetachedFallback("xdg-open", [url]);
  }
}

function inferProviderId(providerInstanceId?: string): string {
  if (!providerInstanceId) return "codex";
  const separatorIdx = providerInstanceId.indexOf(":");
  const base = separatorIdx >= 0 ? providerInstanceId.slice(0, separatorIdx) : providerInstanceId;
  return base.trim() || "codex";
}

export function mapThreadShellToObservation(input: {
  readonly environmentId: string;
  readonly thread: OrchestrationV2ThreadShell;
  readonly projectsById: ReadonlyMap<string, OrchestrationProjectShell>;
  readonly threadsById?: ReadonlyMap<string, OrchestrationV2ThreadShell>;
  readonly questionsByRequestId?: ReadonlyMap<string, ReadonlyArray<any>>;
}): SourceSubjectObservation | null {
  const { environmentId, thread, projectsById, threadsById, questionsByRequestId } = input;
  if (thread.deletedAt !== null || thread.archivedAt !== null) {
    return null;
  }
  if (thread.lineage?.sideChat === true) {
    return null;
  }

  const providerId = inferProviderId(thread.providerInstanceId);
  const key: SubjectKey = {
    environmentId,
    kind: "agent-thread",
    providerId,
    providerInstanceId: thread.providerInstanceId,
    nativeId: thread.id,
  };

  let parent: SubjectKey | undefined;
  if (thread.lineage?.parentThreadId != null) {
    const parentThread = threadsById?.get(thread.lineage.parentThreadId);
    const parentInstanceId = parentThread?.providerInstanceId ?? thread.providerInstanceId;
    parent = {
      environmentId,
      kind: "agent-thread",
      providerId: inferProviderId(parentInstanceId),
      providerInstanceId: parentInstanceId,
      nativeId: thread.lineage.parentThreadId,
    };
  }

  const isHistoricalImport =
    thread.historyOrigin === "v1_import" &&
    thread.activeRunId === null &&
    (thread.activityRunStatus ?? null) === null;

  const coverage: SubjectCoverage = isHistoricalImport ? "historical" : "managed";
  const freshness: SubjectFreshness = isHistoricalImport ? "unknown" : "current";

  const isRunning =
    !isHistoricalImport &&
    (LIVE_RUN_STATUSES.has(thread.status) ||
      (thread.activityRunStatus ?? null) !== null ||
      thread.activeRunId !== null);

  const execution: SubjectExecution = isHistoricalImport
    ? "unknown"
    : isRunning
      ? "running"
      : "idle";

  const currentTurnId = isRunning
    ? (thread.activeRunId ?? thread.latestRunId ?? undefined)
    : undefined;

  const attention: AttentionRequest[] = [];
  if (thread.pendingRuntimeRequest !== null) {
    const isUserInput = thread.pendingRuntimeRequest.kind === "user_input";
    const isApproval = PERMISSION_REQUEST_KINDS.has(thread.pendingRuntimeRequest.kind);
    const reqKind = isUserInput ? "answer" : isApproval ? "approval" : undefined;
    if (reqKind !== undefined) {
      const boundTurnId =
      (thread.pendingRuntimeRequest as any)?.turnId ??
      thread.activeRunId ??
      thread.latestRunId ??
      undefined;

    const pendingSummary = thread.pendingRuntimeRequest as any;
    const questionsList =
      pendingSummary.questions ??
      questionsByRequestId?.get(thread.pendingRuntimeRequest.id);
    const firstQuestion = questionsList && questionsList.length > 0 ? questionsList[0] : undefined;

    let choices: Array<{ readonly id: string; readonly label: string }> | undefined;
    let summary: string;
    let prompt: string;
    let questionId: string | undefined;
    let questionHeader: string | undefined;

    if (isUserInput) {
      if (firstQuestion) {
        summary = firstQuestion.header || "Question awaiting response";
        prompt = firstQuestion.question || firstQuestion.header || `Question awaiting response on ${thread.title}`;
        questionId = firstQuestion.id;
        questionHeader = firstQuestion.header;
        if (firstQuestion.options && firstQuestion.options.length > 0) {
          choices = firstQuestion.options.map((opt: any) => ({
            id: opt.value ?? opt.label,
            label: opt.label,
          }));
        }
      } else {
        summary = "Question awaiting response";
        prompt = `Question awaiting response on ${thread.title}`;
      }
    } else {
      summary = `Approval required (${thread.pendingRuntimeRequest.kind})`;
      prompt = `Approve ${thread.pendingRuntimeRequest.kind} operation for ${thread.title}?`;
      choices = [
        { id: "accept", label: "Approve" },
        { id: "acceptForSession", label: "Approve for Session" },
        { id: "decline", label: "Deny" },
      ];
    }

    attention.push({
      id: thread.pendingRuntimeRequest.id,
      requestId: thread.pendingRuntimeRequest.id,
      kind: reqKind,
      ...(boundTurnId !== undefined ? { turnId: boundTurnId } : {}),
      live: !isHistoricalImport,
      summary,
      operation: thread.pendingRuntimeRequest.kind,
      resource: thread.title,
      scope: isUserInput ? "turn" : "permission",
      prompt,
      ...(choices !== undefined ? { choices } : {}),
      ...(questionId !== undefined ? { questionId } : {}),
      ...(questionHeader !== undefined ? { questionHeader } : {}),
    });
    }
  }

  let turnOutcome: SourceSubjectObservation["turnOutcome"];
  if (
    thread.latestRunId !== null &&
    (thread.status === "completed" || thread.status === "failed" || thread.status === "interrupted")
  ) {
    const visitedMs =
      thread.lastVisitedAt != null ? DateTime.toEpochMillis(thread.lastVisitedAt) : null;
    const completedMs =
      thread.latestRunCompletedAt != null
        ? DateTime.toEpochMillis(thread.latestRunCompletedAt)
        : DateTime.toEpochMillis(thread.updatedAt);
    if (visitedMs === null || completedMs > visitedMs) {
      turnOutcome = {
        turnId: thread.latestRunId,
        result: thread.status,
      };
    }
  }

  const capabilities: Array<Exclude<SubjectCapability, "acknowledge">> = [];
  if (coverage === "managed") {
    capabilities.push("prompt");
    if (attention.some((item) => item.live && item.kind === "approval")) {
      capabilities.push("approve");
    }
    if (attention.some((item) => item.live && item.kind === "answer")) {
      capabilities.push("answer");
    }
  } else if (coverage === "historical") {
    capabilities.push("resume");
  }

  const project = projectsById.get(thread.projectId);
  const workspaceLabel = project?.title;

  return {
    key,
    ...(parent !== undefined ? { parent } : {}),
    coverage,
    freshness,
    execution,
    ...(currentTurnId !== undefined ? { currentTurnId } : {}),
    attention,
    ...(turnOutcome !== undefined ? { turnOutcome } : {}),
    capabilities,
    title: thread.title,
    ...(workspaceLabel !== undefined ? { workspaceLabel } : {}),
    observedAt: DateTime.isDateTime(thread.updatedAt)
      ? DateTime.formatIso(thread.updatedAt)
      : new Date(thread.updatedAt as any).toISOString(),
  };
}

function normalizeProviderAuthMethod(
  rawType: unknown,
  providerId: string,
  setupMode: "existing" | "managed",
): NonNullable<CompanionProviderStatus["authMethod"]> {
  const normalized = typeof rawType === "string" ? rawType.trim().toLowerCase() : "";
  if (normalized === "api_key" || normalized === "apikey") return "api_key";
  if (normalized === "oauth") return "oauth";
  if (normalized === "chatgpt") return "chatgpt";
  if (normalized === "cli") return "cli";
  if (setupMode === "managed") {
    return providerId === "codex" ? "chatgpt" : "oauth";
  }
  return "cli";
}

// Instance IDs are opaque; resolve their driver from engine records, never from a prefix.
export function resolveProviderAdminTarget(
  input: { readonly providerId?: string; readonly instanceId?: string },
  providers: ReadonlyArray<Pick<CompanionProviderStatus, "instanceId" | "providerId">>,
): { providerId: string; instanceId?: string } {
  const existing = input.instanceId
    ? providers.find((provider) => provider.instanceId === input.instanceId)
    : undefined;
  if (existing && input.providerId && input.providerId !== existing.providerId) {
    throw new CompanionCommandError(
      "identity_mismatch",
      `Provider ${input.providerId} does not match instance ${input.instanceId}.`,
    );
  }
  const providerId = input.providerId || existing?.providerId;
  if (input.instanceId && !providerId) {
    throw new CompanionCommandError(
      "identity_mismatch",
      `Unknown provider instance ${input.instanceId}; specify providerId explicitly.`,
    );
  }
  return {
    providerId: providerId || "codex",
    ...(input.instanceId ? { instanceId: input.instanceId } : {}),
  };
}

function mapServerProvidersToCompanionStatuses(
  config: Pick<EngineServerConfig, "providers" | "settings"> | undefined,
): ReadonlyArray<CompanionProviderStatus> {
  const providerInstances = config?.settings?.providerInstances;
  const setupModeFor = (instanceConfig: unknown): "managed" | "existing" =>
    typeof instanceConfig === "object" && instanceConfig !== null
      && "setupMode" in instanceConfig && instanceConfig.setupMode === "managed"
      ? "managed" : "existing";
  const rawProviders = config?.providers;
  if (!Array.isArray(rawProviders) || rawProviders.length === 0) {
    const codexSetupMode = setupModeFor(providerInstances?.[ProviderInstanceId.make("codex")]?.config);
    return [
      {
        instanceId: "codex",
        providerId: "codex",
        setupMode: codexSetupMode,
        status: "ready",
        authMethod: normalizeProviderAuthMethod(undefined, "codex", codexSetupMode),
        accountLabel: codexSetupMode === "managed" ? "ChatGPT" : "CLI Login",
      },
    ];
  }

  return rawProviders.map((provider) => {
    const providerId = String(provider?.driver || provider?.instanceId || "codex");
    const instanceId = String(provider?.instanceId ?? providerId);
    const instanceConfig =
      providerInstances?.[provider.instanceId]?.config
      ?? providerInstances?.[ProviderInstanceId.make(provider.driver)]?.config;
    const setupMode = setupModeFor(instanceConfig);

    const exhaustedWindow = exhaustedUsageWindow(provider, Date.now());
    let status: CompanionProviderStatus["status"] = "ready";
    if (!provider?.installed) {
      status = "unconfigured";
    } else if (provider?.auth?.status === "unauthenticated") {
      status = "unauthenticated";
    } else if (
      exhaustedWindow !== undefined ||
      (provider?.status === "warning" &&
        typeof provider?.message === "string" &&
        /rate.?limit|quota/i.test(provider.message))
    ) {
      status = "rate_limited";
    } else if (provider?.status === "error") {
      status = "error";
    }

    const defaultAccountLabel =
      setupMode === "managed" ? (providerId === "codex" ? "ChatGPT" : "OAuth") : "CLI Login";

    return {
      instanceId,
      providerId,
      ...(provider?.displayName ? { label: String(provider.displayName) } : {}),
      setupMode,
      status,
      authMethod: normalizeProviderAuthMethod(provider?.auth?.type, providerId, setupMode),
      accountLabel: provider?.auth?.email ?? provider?.auth?.label ?? defaultAccountLabel,
      ...(provider?.message ? { message: String(provider.message) } : {}),
      ...(status === "rate_limited" && exhaustedWindow?.resetsAt
        ? { rateLimitResetAt: exhaustedWindow.resetsAt }
        : {}),
      ...(provider?.auth?.subscriptionSharing !== undefined
        ? { subscriptionSharing: Boolean(provider.auth.subscriptionSharing) }
        : {}),
    };
  });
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

export async function startCompanionRuntime(
  options: StartCompanionRuntimeOptions = {},
): Promise<CompanionRuntime> {
  const engineCfg: T3EngineConnectionConfig = options.engine ?? { mode: "managed-headless" };
  const mode = engineCfg.mode ?? "managed-headless";

  let managedServerFiber: Fiber.Fiber<never, unknown> | undefined;
  let origin: string;
  let bearerToken: string;
  let stateFile: string;

  if (engineCfg.mode === "external-local") {
    origin = normalizeHttpOrigin(engineCfg.endpoint);
    stateFile = NodePath.join(
      process.env.XDG_STATE_HOME ?? NodePath.join(NodeOS.homedir(), ".local", "state"),
      "tomigarchy",
      `companion-${NodeCrypto.createHash("sha256").update(origin).digest("hex").slice(0, 16)}.json`,
    );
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

  const projectsById = new Map<string, OrchestrationProjectShell>();
  const threadsById = new Map<string, OrchestrationV2ThreadShell>();
  const questionsByRequestId = new Map<string, ReadonlyArray<any>>();
  let currentAuthFlowId: string | undefined;
  let epoch = Date.now();
  let lastEngineSequence = 0;
  let adapterSequence = 0;

  const resolveQuestionsForThread = async (threadId: string, requestId: string) => {
    try {
      const projection: any = await Effect.runPromise(
        rpcClient["orchestration.getThreadProjection"]({ threadId: ThreadId.make(threadId) }),
      );
      const items: any[] = projection?.turnItems ?? [];
      const userInputItem =
        items.findLast?.((ti: any) => ti.type === "user_input_request" && ti.requestId === requestId) ??
        items.filter((ti: any) => ti.type === "user_input_request" && ti.requestId === requestId).pop();
      if (userInputItem?.questions && userInputItem.questions.length > 0) {
        questionsByRequestId.set(requestId, userInputItem.questions);
        const thread = threadsById.get(threadId);
        if (thread && thread.pendingRuntimeRequest?.id === requestId) {
          adapterSequence += 1;
          const mapped = mapThreadShellToObservation({
            environmentId,
            thread,
            projectsById,
            threadsById,
            questionsByRequestId,
          });
          if (mapped) {
            companion.ingestSourceEvent({
              sourceId: T3_ENGINE_SOURCE_ID,
              epoch,
              sequence: adapterSequence,
              eventId: `questions-${requestId}-${Date.now()}`,
              kind: "subject.upsert",
              subject: mapped,
            });
          }
        }
      }
    } catch {
      /* non-fatal fallback */
    }
  };

  let providerConfig: Pick<EngineServerConfig, "providers" | "settings"> | undefined;
  let providerConfigVersion = 0;
  let quotaResetTimer: ReturnType<typeof setTimeout> | undefined;

  const publishProviderStatus = (): void => {
    if (quotaResetTimer) clearTimeout(quotaResetTimer);
    quotaResetTimer = undefined;
    if (disposed || !providerConfig) return;
    const providers = mapServerProvidersToCompanionStatuses(providerConfig);
    companion.setEngineStatus({ providers });
    // Re-evaluate cached windows at their reset boundary even if the engine emits no event.
    const resets = providers.flatMap((provider) => {
      const at = provider.rateLimitResetAt ? Date.parse(provider.rateLimitResetAt) : NaN;
      return Number.isFinite(at) ? [at] : [];
    });
    if (resets.length > 0) {
      const delay = Math.max(1, Math.min(Math.min(...resets) - Date.now(), 2_147_483_647));
      quotaResetTimer = setTimeout(publishProviderStatus, delay);
      quotaResetTimer.unref();
    }
  };

  const updateProviderConfig = (config: NonNullable<typeof providerConfig>): void => {
    providerConfig = config;
    providerConfigVersion += 1;
    publishProviderStatus();
  };

  const resolveProviderInstanceId = (input: { providerId?: string; instanceId?: string }) =>
    ProviderInstanceId.make(input.instanceId ?? input.providerId ?? "codex");

  const refreshProviderStatus = async (): Promise<void> => {
    const version = providerConfigVersion;
    try {
      const config = await Effect.runPromise(rpcClient["server.getConfig"]({}));
      // An in-flight admin refresh must not replace a newer stream update or revive disposal.
      if (!disposed && version === providerConfigVersion) updateProviderConfig(config);
    } catch {
      // Keep the last observed providers; the engine streams own connection state.
    }
  };

  const handleStreamItem = (item: OrchestrationV2ShellStreamItem) => {
    if (item.kind === "synchronized") {
      return;
    }

    if (item.kind === "snapshot") {
      epoch += 1;
      lastEngineSequence = item.snapshot.snapshotSequence;
      adapterSequence = 1;
      projectsById.clear();
      threadsById.clear();

      for (const proj of item.snapshot.projects) {
        projectsById.set(proj.id, proj);
      }
      for (const thread of item.snapshot.threads) {
        if (thread.deletedAt === null && thread.archivedAt === null) {
          threadsById.set(thread.id, thread);
        }
      }

      const observations: SourceSubjectObservation[] = [];
      for (const thread of threadsById.values()) {
        if (
          !isListedThreadLineage(thread.lineage) &&
          thread.lineage.relationshipToParent !== "subagent"
        ) {
          continue;
        }
        if (thread.pendingRuntimeRequest?.kind === "user_input") {
          resolveQuestionsForThread(thread.id, thread.pendingRuntimeRequest.id);
        }
        const mapped = mapThreadShellToObservation({
          environmentId,
          thread,
          projectsById,
          threadsById,
          questionsByRequestId,
        });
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
      Effect.runSync(Deferred.succeed(firstSnapshotReady, undefined));
      return;
    }

    const hasSequenceGap = lastEngineSequence > 0 && item.sequence > lastEngineSequence + 1;
    lastEngineSequence = item.sequence;

    if (item.kind === "project.updated" || item.kind === "project.removed") {
      if (item.kind === "project.updated") {
        projectsById.set(item.project.id, item.project);
      } else {
        projectsById.delete(item.projectId);
      }
      if (hasSequenceGap) {
        companion.markSourceDisconnected(T3_ENGINE_SOURCE_ID, {
          diagnostic: "Detected sequence gap on engine project stream",
        });
      }
      return;
    }

    adapterSequence += hasSequenceGap ? 2 : 1;

    const dispatchSubjectRemove = (threadId: string, instanceId: string, sequence: number) => {
      threadsById.delete(threadId);
      companion.ingestSourceEvent({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch,
        sequence: adapterSequence,
        eventId: `engine-seq-${sequence}`,
        kind: "subject.remove",
        subjectKey: {
          environmentId,
          kind: "agent-thread",
          providerId: inferProviderId(instanceId),
          providerInstanceId: instanceId,
          nativeId: threadId,
        },
      });
    };

    if (item.kind === "thread.removed") {
      const existing = threadsById.get(item.threadId);
      const instanceId = existing?.providerInstanceId ?? "codex";
      dispatchSubjectRemove(item.threadId, instanceId, item.sequence);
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

      threadsById.set(item.thread.id, item.thread);
      if (item.thread.pendingRuntimeRequest?.kind === "user_input") {
        resolveQuestionsForThread(item.thread.id, item.thread.pendingRuntimeRequest.id);
      }
      const mapped = mapThreadShellToObservation({
        environmentId,
        thread: item.thread,
        projectsById,
        threadsById,
        questionsByRequestId,
      });
      if (!mapped) return;

      companion.ingestSourceEvent({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch,
        sequence: adapterSequence,
        eventId: `engine-seq-${item.sequence}`,
        kind: "subject.upsert",
        subject: mapped,
      });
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
        if (event.type === "snapshot") {
          updateProviderConfig(event.config);
        } else if (providerConfig && event.type === "providerStatuses") {
          updateProviderConfig({ ...providerConfig, providers: event.payload.providers });
        } else if (providerConfig && event.type === "settingsUpdated") {
          updateProviderConfig({ ...providerConfig, settings: event.payload.settings });
        }
      })),
      Effect.catchCause(() => Effect.sync(() => {
        if (!disposed) companion.setEngineStatus({ diagnostic: "Provider status stream ended" });
      })),
    ),
  );

  const ensureProjectForCwd = async (cwd: string): Promise<ProjectId> => {
    const dirCheck = resolveAndValidateWorkspaceDirectory(cwd);
    if (!dirCheck.ok) {
      throw new CompanionCommandError("capability_unavailable", dirCheck.error);
    }
    const normalizedCwd = dirCheck.path;
    for (const existing of projectsById.values()) {
      if (NodePath.resolve(existing.workspaceRoot) === normalizedCwd) {
        return existing.id;
      }
    }
    const projectId = ProjectId.make(NodeCrypto.randomUUID());
    const title = sanitizeDisplayLabel(
      NodePath.basename(normalizedCwd) || "workspace",
      "workspace",
    );
    await Effect.runPromise(
      rpcClient["projects.mutate"]({
        type: "project.create",
        commandId: CommandId.make(NodeCrypto.randomUUID()),
        projectId,
        title,
        workspaceRoot: normalizedCwd,
      }),
    );
    return projectId;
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

  const unregisterHandlers = companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
    start: async (input) => {
      if (input.providerId !== "codex") {
        throw new CompanionCommandError(
          "capability_unavailable",
          "Only Codex is enabled in this Tomigarchy increment.",
        );
      }
      const projectId = await ensureProjectForCwd(input.cwd);
      const instanceId = ProviderInstanceId.make(input.providerInstanceId ?? input.providerId);
      const threadId = ThreadId.make(NodeCrypto.randomUUID());
      const title = sanitizeDisplayLabel(input.title ?? "Companion thread", "Companion thread");

      if (input.prompt.trim().length > 0) {
        await Effect.runPromise(
          rpcClient["orchestration.launchThread"]({
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            creationSource: "server",
            threadId,
            projectId,
            title,
            modelSelection: {
              instanceId,
              model: DEFAULT_MODEL,
            },
            runtimeMode: "full-access",
            interactionMode: "default",
            workspaceStrategy: { type: "root" },
            initialMessage: {
              messageId: MessageId.make(NodeCrypto.randomUUID()),
              text: input.prompt,
              attachments: [],
            },
          }),
        );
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
            modelSelection: {
              instanceId,
              model: DEFAULT_MODEL,
            },
            runtimeMode: "full-access",
            interactionMode: "default",
            branch: null,
            worktreePath: null,
          }),
        );
      }

      return {
        environmentId,
        kind: "agent-thread",
        providerId: input.providerId,
        providerInstanceId: instanceId,
        nativeId: threadId,
      };
    },

    prompt: async (subjectKey, text) => {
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
      const dispatchMode =
        thread?.activeRunId != null
          ? ({ type: "steer_active", targetRunId: thread.activeRunId } as const)
          : ({ type: "start_immediately" } as const);

      try {
        await Effect.runPromise(
          rpcClient["orchestration.dispatchCommand"]({
            type: "message.dispatch",
            createdBy: "user",
            creationSource: "server",
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            threadId: ThreadId.make(subjectKey.nativeId),
            messageId: MessageId.make(NodeCrypto.randomUUID()),
            text,
            attachments: [],
            dispatchMode,
          }),
        );
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to dispatch prompt: ${err?.message || String(err)}`,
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
      try {
        await Effect.runPromise(
          rpcClient["orchestration.dispatchCommand"]({
            type: "runtime-request.respond",
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            threadId: ThreadId.make(input.subjectKey.nativeId),
            requestId: RuntimeRequestId.make(input.requestId),
            decision: "accept",
            answers: normalizeAnswerMap(input.text, input.questionId, input.answers),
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
      if (
        input.subjectKey.providerInstanceId &&
        thread.modelSelection?.instanceId &&
        String(thread.modelSelection.instanceId) !== input.subjectKey.providerInstanceId
      ) {
        throw new CompanionCommandError(
          "identity_mismatch",
          `Thread ${input.subjectKey.nativeId} instance ${thread.modelSelection.instanceId} does not match target instance ${input.subjectKey.providerInstanceId}.`,
        );
      }
      if (thread.archivedAt !== null || thread.deletedAt !== null) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Thread ${input.subjectKey.nativeId} is archived or deleted.`,
        );
      }
      try {
        await Effect.runPromise(
          rpcClient["orchestration.dispatchCommand"]({
            type: "message.dispatch",
            createdBy: "user",
            creationSource: "server",
            commandId: CommandId.make(NodeCrypto.randomUUID()),
            threadId: ThreadId.make(input.subjectKey.nativeId),
            messageId: MessageId.make(NodeCrypto.randomUUID()),
            text: input.prompt ?? "Continue",
            attachments: [],
            dispatchMode: { type: "start_immediately" },
          }),
        );
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to resume thread: ${err?.message || String(err)}`,
        );
      }
    },

    configureProvider: async (input) => {
      const instanceId = resolveProviderInstanceId(input);
      try {
        const config = await Effect.runPromise(rpcClient["server.getConfig"]({}));
        const { providerId } = resolveProviderAdminTarget(input, [
          ...Object.entries(config.settings.providerInstances).map(([id, instance]) => ({
            instanceId: id,
            providerId: instance.driver,
          })),
          ...config.providers.map((provider) => ({
            instanceId: String(provider.instanceId),
            providerId: provider.driver,
          })),
        ]);
        const existing = config.settings.providerInstances[instanceId];
        const existingConfig = existing?.config;
        await Effect.runPromise(
          rpcClient["server.updateSettings"]({
            patch: {},
            providerInstanceMutation: {
              operation: "upsert",
              instanceId,
              instance: {
                ...(existing ?? { enabled: true }),
                driver: providerId as any,
                config: {
                  ...(typeof existingConfig === "object" && existingConfig !== null
                    && !Array.isArray(existingConfig) ? existingConfig : {}),
                  setupMode: input.setupMode,
                  ...(input.binaryPath ? { binaryPath: input.binaryPath } : {}),
                  ...(input.homePath ? { homePath: input.homePath } : {}),
                  ...(input.shadowHomePath ? { shadowHomePath: input.shadowHomePath } : {}),
                  ...(input.launchArgs ? { launchArgs: input.launchArgs } : {}),
                },
              },
            },
          }),
        );
        try {
          await Effect.runPromise(
            rpcClient["server.refreshProviders"]({
              instanceId,
              fresh: true,
            }),
          );
        } catch {
          /* Refresh error is non-fatal */
        }
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to configure provider ${input.providerId}: ${err?.message || String(err)}`,
        );
      }
      await refreshProviderStatus();
      return { setupMode: input.setupMode };
    },

    authStart: async (input) => {
      const instanceId = resolveProviderInstanceId(input);
      try {
        const authState: any = await Effect.runPromise(
          rpcClient["provider.auth.start"]({ instanceId }),
        );
        let authUrl: string | undefined;
        if (authState && typeof authState === "object") {
          if (typeof authState.flowId === "string") {
            currentAuthFlowId = authState.flowId;
          } else if (typeof authState.operationId === "string") {
            currentAuthFlowId = authState.operationId;
          }
          if (typeof authState.url === "string") {
            const resolvedUrl = authState.url;
            authUrl = resolvedUrl;
            launchDesktopBrowser(resolvedUrl);
          }
        }
        await refreshProviderStatus();
        return authUrl !== undefined ? { authUrl } : {};
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to start provider auth: ${err?.message || String(err)}`,
        );
      }
    },

    authCancel: async (input) => {
      const instanceId = resolveProviderInstanceId(input);
      try {
        if (currentAuthFlowId) {
          await Effect.runPromise(
            rpcClient["provider.auth.cancel"]({
              instanceId,
              flowId: currentAuthFlowId as any,
            }),
          );
          currentAuthFlowId = undefined;
        }
        await refreshProviderStatus();
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to cancel provider auth: ${err?.message || String(err)}`,
        );
      }
    },

    authLogout: async (input) => {
      const instanceId = resolveProviderInstanceId(input);
      try {
        await Effect.runPromise(
          rpcClient["provider.auth.logout"]({ instanceId }),
        );
        await refreshProviderStatus();
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to logout provider: ${err?.message || String(err)}`,
        );
      }
    },
  });

  try {
    await Effect.runPromise(Deferred.await(firstSnapshotReady));
  } catch (error) {
    disposed = true;
    unregisterHandlers();
    if (quotaResetTimer) clearTimeout(quotaResetTimer);
    await Effect.runPromise(Fiber.interrupt(providerStreamFiber));
    await Effect.runPromise(Fiber.interrupt(streamFiber));
    await Effect.runPromise(Scope.close(clientScope, Exit.void));
    await cleanupManagedServer();
    throw error;
  }

  return {
    companion,
    engineEndpoint: origin,
    environmentId,
    async dispose() {
      if (disposed) return;
      disposed = true;
      unregisterHandlers();
      if (quotaResetTimer) clearTimeout(quotaResetTimer);
      await Effect.runPromise(Fiber.interrupt(providerStreamFiber));
      await Effect.runPromise(Fiber.interrupt(streamFiber));
      await Effect.runPromise(Scope.close(clientScope, Exit.void));
      await cleanupManagedServer();
      await companion.dispose();
    },
  };
}
