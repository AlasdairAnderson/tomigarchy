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
  DEFAULT_MODEL_BY_PROVIDER,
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
  ProviderDriverKind,
  ProviderInstanceEnvironmentVariableName,
  ProviderInstanceId,
  type RuntimeMode,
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
import {
  createCompanion,
  formatSubjectKey,
  normalizeAnswerMap,
} from "./companion.ts";
import {
  resolveDefaultScratchWorkspaceDir,
  resolveHomeDir,
  resolveXdgBaseDir,
} from "./paths.ts";
import { inferProviderId } from "./providerIdentity.ts";
import { redactSecrets, sanitizeDisplayLabel } from "./privacy.ts";
import {
  type AttentionChoice,
  type AttentionRequest,
  type Companion,
  CompanionCommandError,
  type CompanionOptions,
  type CompanionProviderStatus,
  type CompanionProviderSetupMode,
  type CompanionProviderStatusKind,
  type CompanionAuthMethod,
  isApprovalDecision,
  type MutateProviderInstanceInput,
  type PromptDeliveryMode,
  type ProviderInstanceLaunchConfig,
  type ProviderTarget,
  type SourceSubjectObservation,
  type SubjectCapability,
  type SubjectCoverage,
  type SubjectExecution,
  type SubjectFreshness,
  type SubjectKey,
  type ThreadHistoryEntry,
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

export const SUPPORTED_START_PROVIDERS: ReadonlySet<string> = new Set(
  Object.keys(DEFAULT_MODEL_BY_PROVIDER),
);

export interface ProviderModelDescriptor {
  readonly slug: string;
  readonly isDefault?: boolean;
}

export interface PendingApprovalDetails {
  readonly prompt?: string;
  readonly reason?: string;
  readonly appName?: string;
  readonly options?: ReadonlyArray<{
    readonly decision?: string;
    readonly id?: string;
    readonly label?: string;
  }>;
}

function normalizeApprovalChoices(
  rawOptions: unknown,
  requestKind?: string,
  options?: { readonly allowSessionFallback?: boolean },
): ReadonlyArray<AttentionChoice> {
  if (Array.isArray(rawOptions) && rawOptions.length > 0) {
    const indexById = new Map<string, number>();
    const mapped: AttentionChoice[] = [];
    for (const opt of rawOptions) {
      const rawDecision = String(opt?.decision ?? opt?.id ?? "").trim();
      const isAliasedAlways = rawDecision === "acceptAlways";
      const id = isAliasedAlways ? "acceptForSession" : rawDecision;
      const label = isAliasedAlways
        ? "Approve for Chat"
        : sanitizeDisplayLabel(opt?.label ?? id, id || "Approve");
      if (!isApprovalDecision(id) || !label) continue;

      const existingIdx = indexById.get(id);
      if (existingIdx === undefined) {
        indexById.set(id, mapped.length);
        mapped.push({ id, label });
      } else if (rawDecision === "acceptForSession") {
        // Explicit session-scoped option supersedes an earlier acceptAlways alias.
        mapped[existingIdx] = { id, label };
      }
    }
    if (mapped.length > 0) {
      return mapped;
    }
  }
  if (requestKind === "mcp-elicitation" || options?.allowSessionFallback === false) {
    return [
      { id: "accept", label: "Approve" },
      { id: "decline", label: "Deny" },
    ];
  }
  return [
    { id: "accept", label: "Approve" },
    { id: "acceptForSession", label: "Approve for Chat" },
    { id: "decline", label: "Deny" },
  ];
}

function findLastItem<T>(items: ReadonlyArray<T>, predicate: (item: T) => boolean): T | undefined {
  for (let i = items.length - 1; i >= 0; i -= 1) {
    const item = items[i]!;
    if (predicate(item)) return item;
  }
  return undefined;
}

export function resolveDefaultModelForProvider(input: {
  readonly providerId: string;
  readonly instanceId?: string;
  readonly requestedModel?: string;
  readonly providerModelsByInstanceId?: ReadonlyMap<string, ReadonlyArray<ProviderModelDescriptor>>;
}): string {
  const explicit = input.requestedModel?.trim();
  if (explicit) {
    return explicit;
  }
  const instanceKey = input.instanceId ?? input.providerId;
  const reportedModels = input.providerModelsByInstanceId?.get(instanceKey);
  const reportedDefault = reportedModels?.find((m) => m.isDefault && m.slug.trim().length > 0)?.slug;
  if (reportedDefault) {
    return reportedDefault;
  }
  const driverDefault = DEFAULT_MODEL_BY_PROVIDER[input.providerId as ProviderDriverKind];
  if (driverDefault) {
    return driverDefault;
  }
  const firstReported = reportedModels?.find((m) => m.slug.trim().length > 0)?.slug;
  if (firstReported) {
    return firstReported;
  }
  return DEFAULT_MODEL;
}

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

function resolveTargetInstance(input: ProviderTarget): {
  readonly resolvedInstanceId: string;
  readonly instanceId: ProviderInstanceId;
} {
  const resolvedInstanceId = input.instanceId ?? input.providerId;
  try {
    return {
      resolvedInstanceId,
      instanceId: ProviderInstanceId.make(resolvedInstanceId),
    };
  } catch (err: any) {
    throw new CompanionCommandError(
      "identity_mismatch",
      `Invalid provider instanceId "${resolvedInstanceId}": ${err?.message || String(err)}`,
    );
  }
}

export function extractProviderAuthUrl(authState: unknown): string | undefined {
  if (!authState || typeof authState !== "object") return undefined;
  const candidate = authState as {
    authorizationUrl?: unknown;
    url?: unknown;
    interaction?: { url?: unknown } | null;
  };
  const raw =
    typeof candidate.authorizationUrl === "string" && candidate.authorizationUrl.trim() !== ""
      ? candidate.authorizationUrl
      : typeof candidate.interaction?.url === "string" && candidate.interaction.url.trim() !== ""
        ? candidate.interaction.url
        : typeof candidate.url === "string" && candidate.url.trim() !== ""
          ? candidate.url
          : undefined;
  return raw?.trim() || undefined;
}

export function mapServerProviderToCompanionStatus(
  provider: any,
  settingsInstance?: any,
): CompanionProviderStatus {
  const instanceId = String(
    provider.instanceId ?? provider.id ?? provider.driver ?? provider.providerId ?? "",
  );
  const providerId = String(provider.driver ?? provider.providerId ?? inferProviderId(instanceId));
  const setupMode: CompanionProviderSetupMode =
    settingsInstance?.config?.setupMode === "managed" || provider.setupMode === "managed"
      ? "managed"
      : "existing";

  let isRateLimited = false;
  let rateLimitResetAt: string | undefined = undefined;

  const exhausted = exhaustedUsageWindow(provider, Date.now());
  if (exhausted) {
    isRateLimited = true;
    rateLimitResetAt = exhausted.resetsAt ?? undefined;
  } else if (provider.rateLimitResetAt && Date.parse(provider.rateLimitResetAt) > Date.now()) {
    isRateLimited = true;
    rateLimitResetAt = String(provider.rateLimitResetAt);
  } else if (provider.status === "warning" && /rate.?limit|quota/i.test(provider.message ?? "")) {
    isRateLimited = true;
  }

  let status: CompanionProviderStatusKind = "ready";
  if (
    !provider.installed ||
    provider.enabled === false ||
    settingsInstance?.enabled === false ||
    provider.status === "disabled"
  ) {
    status = "unconfigured";
  } else if (provider.status === "error") {
    status = "error";
  } else if (provider.auth?.status === "unauthenticated" || provider.status === "unauthenticated") {
    status = "unauthenticated";
  } else if (isRateLimited || provider.status === "rate_limited") {
    status = "rate_limited";
  } else if (provider.status === "unconfigured") {
    status = "unconfigured";
  } else {
    status = "ready";
  }

  let authMethod: CompanionAuthMethod | undefined = undefined;
  if (provider.authMethod) {
    authMethod = provider.authMethod;
  } else {
    const authType = provider.auth?.type;
    if (authType === "chatgpt" || authType === "chatgptAuthTokens") {
      authMethod = "chatgpt";
    } else if (authType === "apiKey" || authType === "api_key") {
      authMethod = "api_key";
    } else if (authType === "oauth" || authType === "browser") {
      authMethod = "oauth";
    } else if (authType === "cli" || authType === "terminal") {
      authMethod = "cli";
    } else if (setupMode === "managed") {
      authMethod = "oauth";
    } else {
      authMethod = "cli";
    }
  }

  const accountLabel =
    provider.accountLabel ??
    provider.auth?.email ??
    provider.auth?.label ??
    provider.auth?.profileId ??
    provider.displayName ??
    (setupMode === "managed" ? "Managed" : "CLI Login");

  const label =
    provider.displayName ??
    provider.label ??
    settingsInstance?.displayName;

  return {
    instanceId,
    providerId,
    ...(label ? { label: sanitizeDisplayLabel(String(label)) } : {}),
    setupMode,
    status,
    ...(authMethod !== undefined ? { authMethod } : {}),
    ...(accountLabel !== undefined ? { accountLabel } : {}),
    ...(provider.message ? { message: String(provider.message) } : {}),
    ...(provider.auth?.subscriptionSharing !== undefined
      ? { subscriptionSharing: provider.auth.subscriptionSharing }
      : provider.subscriptionSharing !== undefined
        ? { subscriptionSharing: provider.subscriptionSharing }
        : {}),
    ...(status === "rate_limited" && rateLimitResetAt ? { rateLimitResetAt } : {}),
  };
}

export function mapThreadShellToObservation(input: {
  readonly environmentId: string;
  readonly thread: OrchestrationV2ThreadShell;
  readonly projectsById: ReadonlyMap<string, OrchestrationProjectShell>;
  readonly threadsById?: ReadonlyMap<string, OrchestrationV2ThreadShell>;
  readonly questionsByRequestId?: ReadonlyMap<string, ReadonlyArray<any>>;
  readonly approvalDetailsByRequestId?: ReadonlyMap<string, PendingApprovalDetails>;
  readonly providerIdByInstanceId?: ReadonlyMap<string, string>;
}): SourceSubjectObservation | null {
  const {
    environmentId,
    thread,
    projectsById,
    threadsById,
    questionsByRequestId,
    approvalDetailsByRequestId,
    providerIdByInstanceId,
  } = input;
  if (thread.deletedAt !== null || thread.archivedAt !== null) {
    return null;
  }
  if (thread.lineage?.sideChat === true) {
    return null;
  }

  const providerId =
    providerIdByInstanceId?.get(thread.providerInstanceId) ??
    inferProviderId(thread.providerInstanceId);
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
      providerId: providerIdByInstanceId?.get(parentInstanceId) ?? inferProviderId(parentInstanceId),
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

    let choices: ReadonlyArray<AttentionChoice> | undefined;
    let summary: string;
    let prompt: string;
    let resource: string = thread.title;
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
      const approvalDetail = approvalDetailsByRequestId?.get(thread.pendingRuntimeRequest.id);
      const detailPrompt = approvalDetail?.prompt?.trim() || pendingSummary.prompt?.trim();
      const detailReason = approvalDetail?.reason?.trim() || pendingSummary.reason?.trim();
      const detailAppName = approvalDetail?.appName?.trim() || pendingSummary.appName?.trim();
      const rawOptions = approvalDetail?.options ?? pendingSummary.options;
      if (detailAppName) {
        resource = detailAppName;
      }
      summary = detailReason
        ? `Approval required (${thread.pendingRuntimeRequest.kind}): ${detailReason}`
        : `Approval required (${thread.pendingRuntimeRequest.kind})`;
      prompt =
        detailPrompt ||
        detailReason ||
        `Approve ${thread.pendingRuntimeRequest.kind} operation for ${thread.title}?`;
      const allowSessionFallback =
        approvalDetailsByRequestId === undefined ||
        approvalDetailsByRequestId.has(thread.pendingRuntimeRequest.id);
      choices = normalizeApprovalChoices(rawOptions, thread.pendingRuntimeRequest.kind, {
        allowSessionFallback,
      });
    }

    attention.push({
      id: thread.pendingRuntimeRequest.id,
      requestId: thread.pendingRuntimeRequest.id,
      kind: reqKind,
      ...(boundTurnId !== undefined ? { turnId: boundTurnId } : {}),
      live: !isHistoricalImport,
      summary,
      operation: thread.pendingRuntimeRequest.kind,
      resource,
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
    if (isRunning) {
      capabilities.push("stop");
    }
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

function toIsoTimestamp(value: unknown): string | undefined {
  if (!value) return undefined;
  if (typeof value === "string") return value;
  if (DateTime.isDateTime(value)) return DateTime.formatIso(value);
  if (value instanceof Date) return value.toISOString();
  return undefined;
}

export function mapTurnItemsToHistoryEntries(input: {
  readonly items: ReadonlyArray<any>;
  readonly runtimeRequests?: ReadonlyArray<any> | undefined;
  readonly pendingRequestId?: string | undefined;
}): ReadonlyArray<ThreadHistoryEntry> {
  const runtimeRequestStatusById = new Map<string, string>();
  for (const req of input.runtimeRequests ?? []) {
    if (req && typeof req.id === "string" && typeof req.status === "string") {
      runtimeRequestStatusById.set(req.id, req.status);
    }
  }

  const entries: ThreadHistoryEntry[] = [];
  for (let idx = 0; idx < input.items.length; idx += 1) {
    const rawRow = input.items[idx];
    const item = rawRow && typeof rawRow === "object" && "item" in rawRow ? rawRow.item : rawRow;
    if (!item || typeof item !== "object" || typeof item.type !== "string") continue;

    const id = String(rawRow?.sourceItemId ?? item.id ?? `entry-${idx}`);
    const turnId = typeof item.runId === "string" && item.runId ? item.runId : undefined;
    const createdAt = toIsoTimestamp(item.startedAt ?? item.updatedAt);
    const status = typeof item.status === "string" ? item.status : undefined;

    const metadata = {
      id,
      ...(turnId !== undefined ? { turnId } : {}),
      ...(createdAt !== undefined ? { createdAt } : {}),
      ...(status !== undefined ? { status } : {}),
    };

    switch (item.type) {
      case "user_message": {
        const text = typeof item.text === "string" ? item.text : "";
        entries.push({
          ...metadata,
          kind: "user_message",
          summary: sanitizeDisplayLabel(text, "User prompt"),
          markdown: redactSecrets(text),
        });
        break;
      }

      case "assistant_message": {
        const text = typeof item.text === "string" ? item.text : "";
        entries.push({
          ...metadata,
          kind: "assistant_message",
          summary: sanitizeDisplayLabel(text, "Assistant reply"),
          markdown: redactSecrets(text),
        });
        break;
      }

      case "proposed_plan": {
        const markdown = typeof item.markdown === "string" ? item.markdown : "";
        entries.push({
          ...metadata,
          kind: "assistant_message",
          summary: sanitizeDisplayLabel(markdown, "Proposed plan"),
          markdown: redactSecrets(markdown),
        });
        break;
      }

      case "command_execution": {
        const command = typeof item.input === "string" ? item.input : "";
        const rawSummary = item.title
          ? `${item.title}: ${command}`
          : command || "Command execution";
        entries.push({
          ...metadata,
          kind: "tool_activity",
          toolType: "command",
          summary: sanitizeDisplayLabel(rawSummary, "Command execution"),
        });
        break;
      }

      case "file_change": {
        const fileName = typeof item.fileName === "string" ? item.fileName : "file";
        const delta =
          item.additions !== undefined || item.deletions !== undefined
            ? ` (+${item.additions ?? 0}/-${item.deletions ?? 0})`
            : "";
        entries.push({
          ...metadata,
          kind: "tool_activity",
          toolType: "file_change",
          summary: sanitizeDisplayLabel(`Edited ${fileName}${delta}`, "Edited file"),
        });
        break;
      }

      case "file_search": {
        const label = item.pattern ? `File search: ${item.pattern}` : "File search";
        entries.push({
          ...metadata,
          kind: "tool_activity",
          toolType: "file_search",
          summary: sanitizeDisplayLabel(label, "File search"),
        });
        break;
      }

      case "web_search": {
        const label =
          Array.isArray(item.patterns) && item.patterns.length > 0
            ? `Web search: ${item.patterns.join(", ")}`
            : "Web search";
        entries.push({
          ...metadata,
          kind: "tool_activity",
          toolType: "web_search",
          summary: sanitizeDisplayLabel(label, "Web search"),
        });
        break;
      }

      case "dynamic_tool": {
        const label = item.viewedImagePath
          ? `Viewed ${item.viewedImagePath}`
          : item.toolName
            ? `Tool: ${item.toolName}`
            : item.title || "Tool activity";
        entries.push({
          ...metadata,
          kind: "tool_activity",
          toolType: typeof item.toolName === "string" && item.toolName ? item.toolName : "dynamic_tool",
          summary: sanitizeDisplayLabel(label, "Tool activity"),
        });
        break;
      }

      case "subagent": {
        const label = item.title || item.prompt || "Subagent task";
        entries.push({
          ...metadata,
          kind: "tool_activity",
          toolType: "subagent",
          summary: sanitizeDisplayLabel(label, "Subagent task"),
        });
        break;
      }

      case "todo_list": {
        const stepCount = Array.isArray(item.steps) ? item.steps.length : 0;
        const label = item.explanation || `Updated tasks (${stepCount})`;
        entries.push({
          ...metadata,
          kind: "tool_activity",
          toolType: "todo_list",
          summary: sanitizeDisplayLabel(label, "Updated tasks"),
        });
        break;
      }

      case "approval_request":
      case "user_input_request": {
        const requestId = String(item.requestId ?? item.id ?? "req-unknown");
        const reqStatus = runtimeRequestStatusById.get(requestId);
        const alreadyAnswered = item.type === "user_input_request" && item.questionAnswer != null;
        const live = alreadyAnswered
          ? false
          : reqStatus !== undefined
            ? reqStatus === "pending"
            : input.pendingRequestId !== undefined
              ? input.pendingRequestId === requestId
              : status === "running" || status === "pending";

        if (item.type === "approval_request") {
          const operation = typeof item.requestKind === "string" ? item.requestKind : "permission";
          const promptText =
            typeof item.prompt === "string" && item.prompt.trim().length > 0
              ? item.prompt
              : typeof item.reason === "string" && item.reason.trim().length > 0
                ? item.reason
                : `Approve ${operation} request?`;
          const summary = sanitizeDisplayLabel(`Approval (${operation}): ${promptText}`, "Approval required");
          const choices = normalizeApprovalChoices(item.options, operation);
          entries.push({
            ...metadata,
            kind: "attention_request",
            status: live ? "pending" : status ?? "resolved",
            summary,
            attention: {
              id: requestId,
              requestId,
              kind: "approval",
              ...(turnId !== undefined ? { turnId } : {}),
              live,
              summary,
              operation,
              prompt: sanitizeDisplayLabel(promptText, summary),
              choices,
            },
          });
        } else {
          const firstQuestion =
            Array.isArray(item.questions) && item.questions.length > 0
              ? item.questions[0]
              : undefined;
          const promptText =
            firstQuestion?.question || firstQuestion?.header || "Question awaiting response";
          const summary = sanitizeDisplayLabel(
            firstQuestion?.header ? `Question (${firstQuestion.header})` : promptText,
            "Question",
          );
          const choices =
            Array.isArray(firstQuestion?.options) && firstQuestion.options.length > 0
              ? firstQuestion.options.map((opt: any) => ({
                  id: String(opt.value ?? opt.label),
                  label: sanitizeDisplayLabel(opt.label, String(opt.value ?? opt.label)),
                }))
              : undefined;
          entries.push({
            ...metadata,
            kind: "attention_request",
            status: live ? "pending" : status ?? "resolved",
            summary,
            attention: {
              id: requestId,
              requestId,
              kind: "answer",
              ...(turnId !== undefined ? { turnId } : {}),
              live,
              summary,
              operation: "user_input",
              prompt: sanitizeDisplayLabel(promptText, summary),
              ...(choices !== undefined ? { choices } : {}),
              ...(firstQuestion?.id !== undefined ? { questionId: String(firstQuestion.id) } : {}),
              ...(firstQuestion?.header !== undefined
                ? { questionHeader: sanitizeDisplayLabel(firstQuestion.header, "Question") }
                : {}),
            },
          });
        }
        break;
      }

      case "error": {
        const msg = item.failure?.message || item.title || "Provider error";
        entries.push({
          ...metadata,
          kind: "system_notice",
          status: status ?? "failed",
          summary: sanitizeDisplayLabel(msg, "Provider error"),
        });
        break;
      }

      case "system_notice":
      case "run_interrupt_request":
      case "run_interrupt_result":
      case "notification": {
        const msg = item.message || item.title || item.body || "System notice";
        entries.push({
          ...metadata,
          kind: "system_notice",
          summary: sanitizeDisplayLabel(msg, "System notice"),
        });
        break;
      }

      case "compaction": {
        const msg = item.summary || "Conversation history compacted";
        entries.push({
          ...metadata,
          kind: "system_notice",
          summary: sanitizeDisplayLabel(msg, "Conversation history compacted"),
        });
        break;
      }

      default:
        break;
    }
  }

  return entries;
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
  if (!config) return [];
  const instances = config.settings.providerInstances;
  const reported = config.providers;
  if (reported.length > 0) {
    return reported.map((provider) => mapServerProviderToCompanionStatus(provider, instances[provider.instanceId]));
  }
  return Object.entries(instances).map(([instanceId, instance]) => mapServerProviderToCompanionStatus({
    instanceId, driver: instance.driver, displayName: instance.displayName,
    installed: true, enabled: instance.enabled !== false,
    status: instance.enabled === false ? "unconfigured" : "ready",
  }, instance));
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
  let scratchWorkspaceDir: string;
  let settingsFile: string | undefined;

  if (engineCfg.mode === "external-local") {
    origin = normalizeHttpOrigin(engineCfg.endpoint);
    const originHash = NodeCrypto.createHash("sha256").update(origin).digest("hex").slice(0, 16);
    scratchWorkspaceDir = resolveDefaultScratchWorkspaceDir();
    const stateDir = NodePath.dirname(scratchWorkspaceDir);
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
    scratchWorkspaceDir = resolveDefaultScratchWorkspaceDir({ stateDir: serverConfig.stateDir });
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

  const projectsById = new Map<string, OrchestrationProjectShell>();
  const projectIdByWorkspaceRoot = new Map<string, ProjectId>();
  const threadsById = new Map<string, OrchestrationV2ThreadShell>();
  const questionsByRequestId = new Map<string, ReadonlyArray<any>>();
  const approvalDetailsByRequestId = new Map<string, PendingApprovalDetails>();
  const inFlightRequestDetails = new Set<string>();
  const authFlowIdsByInstance = new Map<string, string>();
  const providerIdByInstanceId = new Map<string, string>();
  const knownEngineDrivers = new Set<string>(SUPPORTED_START_PROVIDERS);
  const providerModelsByInstanceId = new Map<string, ReadonlyArray<ProviderModelDescriptor>>();
  let epoch = Date.now();
  let lastEngineSequence = 0;
  let adapterSequence = 0;

  const clearCachedRequestDetails = (requestId: string | undefined) => {
    if (!requestId) return;
    questionsByRequestId.delete(requestId);
    approvalDetailsByRequestId.delete(requestId);
  };

  const mapThread = (thread: OrchestrationV2ThreadShell): SourceSubjectObservation | null =>
    mapThreadShellToObservation({
      environmentId,
      thread,
      projectsById,
      threadsById,
      questionsByRequestId,
      approvalDetailsByRequestId,
      providerIdByInstanceId,
    });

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
    if (inFlightRequestDetails.has(requestId)) return;

    inFlightRequestDetails.add(requestId);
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

      if (updated) {
        adapterSequence += 1;
        const mapped = mapThread(thread);
        if (mapped) {
          companion.ingestSourceEvent({
            sourceId: T3_ENGINE_SOURCE_ID,
            epoch,
            sequence: adapterSequence,
            eventId: `request-details-${requestId}-${Date.now()}`,
            kind: "subject.upsert",
            subject: mapped,
          });
        }
      }
    } catch {
      /* non-fatal fallback */
    } finally {
      inFlightRequestDetails.delete(requestId);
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
    const currentProviders = companion.getSnapshot().engine.providers;
    if (!currentProviders || JSON.stringify(providers) !== JSON.stringify(currentProviders)) {
      companion.setEngineStatus({ providers });
    }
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
    providerIdByInstanceId.clear();
    providerModelsByInstanceId.clear();
    for (const [id, instance] of Object.entries(config.settings.providerInstances)) {
      providerIdByInstanceId.set(id, instance.driver);
      knownEngineDrivers.add(instance.driver);
    }
    for (const provider of config.providers) {
      const instanceKey = String(provider.instanceId);
      providerIdByInstanceId.set(instanceKey, provider.driver);
      knownEngineDrivers.add(provider.driver);
      const rawModels = (
        provider as { readonly models?: ReadonlyArray<{ readonly slug?: unknown; readonly isDefault?: unknown }> }
      ).models;
      if (Array.isArray(rawModels)) {
        const models: ProviderModelDescriptor[] = [];
        for (const m of rawModels) {
          if (typeof m?.slug === "string" && m.slug.trim().length > 0) {
            models.push({
              slug: m.slug.trim(),
              ...(m.isDefault === true ? { isDefault: true } : {}),
            });
          }
        }
        if (models.length > 0) {
          providerModelsByInstanceId.set(instanceKey, models);
        }
      }
    }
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

  await refreshProviderStatus();

  const handleStreamItem = (item: OrchestrationV2ShellStreamItem) => {
    if (item.kind === "synchronized") {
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
      Effect.runSync(Deferred.succeed(firstSnapshotReady, undefined));
      return;
    }

    if (item.sequence > lastEngineSequence) {
      lastEngineSequence = item.sequence;
    }

    if (item.kind === "project.updated" || item.kind === "project.removed") {
      if (item.kind === "project.updated") {
        projectsById.set(item.project.id, item.project);
        projectIdByWorkspaceRoot.set(NodePath.resolve(item.project.workspaceRoot), item.project.id);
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
          providerId: providerIdByInstanceId.get(instanceId) ?? inferProviderId(instanceId),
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

      const previousRequestId = threadsById.get(item.thread.id)?.pendingRuntimeRequest?.id;
      const nextRequestId = item.thread.pendingRuntimeRequest?.id;
      if (previousRequestId && previousRequestId !== nextRequestId) {
        clearCachedRequestDetails(previousRequestId);
      }

      threadsById.set(item.thread.id, item.thread);
      if (item.thread.pendingRuntimeRequest !== null) {
        resolvePendingRuntimeRequestDetails(
          item.thread.id,
          item.thread.pendingRuntimeRequest.id,
          item.thread.pendingRuntimeRequest.kind,
        );
      }
      const mapped = mapThread(item.thread);
      if (!mapped) return;

      adapterSequence += 1;
      companion.ingestSourceEvent({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch,
        sequence: adapterSequence,
        eventId: `engine-seq-${item.sequence}-${adapterSequence}`,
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

  const ensureProjectForCwd = async (
    cwd: string,
    projectOptions?: { readonly title?: string },
  ): Promise<{ readonly projectId: ProjectId; readonly title: string }> => {
    const dirCheck = resolveAndValidateWorkspaceDirectory(cwd);
    if (!dirCheck.ok) {
      throw new CompanionCommandError("capability_unavailable", dirCheck.error);
    }
    const normalizedCwd = dirCheck.path;
    for (const existing of projectsById.values()) {
      if (NodePath.resolve(existing.workspaceRoot) === normalizedCwd) {
        projectIdByWorkspaceRoot.set(normalizedCwd, existing.id);
        return { projectId: existing.id, title: existing.title };
      }
    }
    const defaultTitle = sanitizeDisplayLabel(
      projectOptions?.title ?? (NodePath.basename(normalizedCwd) || "workspace"),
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

  const buildProviderConfigObject = (
    input: ProviderInstanceLaunchConfig & { readonly config?: Readonly<Record<string, unknown>> },
  ): Record<string, unknown> => ({
    ...(input.config ?? {}),
    ...(input.setupMode !== undefined ? { setupMode: input.setupMode } : {}),
    ...(input.binaryPath ? { binaryPath: input.binaryPath } : {}),
    ...(input.homePath ? { homePath: input.homePath } : {}),
    ...(input.shadowHomePath ? { shadowHomePath: input.shadowHomePath } : {}),
    ...(input.launchArgs ? { launchArgs: input.launchArgs } : {}),
  });

  const applyProviderInstanceMutation = async (
    input: MutateProviderInstanceInput,
  ): Promise<{
    readonly operation: "create" | "upsert" | "remove";
    readonly providerId?: string;
    readonly instanceId: string;
  }> => {
    const trimmedInstanceId = input.instanceId.trim();
    let instanceId: ProviderInstanceId;
    try {
      instanceId = ProviderInstanceId.make(trimmedInstanceId);
    } catch (err: any) {
      throw new CompanionCommandError(
        "identity_mismatch",
        `Invalid provider instanceId "${trimmedInstanceId}": ${err?.message || String(err)}`,
      );
    }

    if (input.operation === "remove") {
      try {
        await Effect.runPromise(
          rpcClient["server.updateSettings"]({
            patch: {},
            providerInstanceMutation: {
              operation: "remove",
              instanceId,
            },
          }),
        );
        providerIdByInstanceId.delete(trimmedInstanceId);
        authFlowIdsByInstance.delete(trimmedInstanceId);
        try {
          await Effect.runPromise(
            rpcClient["server.refreshProviders"]({
              reloadSecrets: true,
            }),
          );
        } catch {
          /* Refresh error is non-fatal */
        }
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to remove provider instance ${trimmedInstanceId}: ${redactSecrets(err?.message || String(err))}`,
        );
      }
      await refreshProviderStatus();
      return {
        operation: "remove",
        instanceId: trimmedInstanceId,
      };
    }

    const trimmedProviderId = input.providerId.trim();
    let driver: ProviderDriverKind;
    try {
      driver = ProviderDriverKind.make(trimmedProviderId);
    } catch (err: any) {
      throw new CompanionCommandError(
        "identity_mismatch",
        `Invalid provider driver "${trimmedProviderId}": ${err?.message || String(err)}`,
      );
    }

    const environmentEntries = input.environment?.map((entry) => {
      const trimmedName = entry.name.trim();
      try {
        return {
          name: ProviderInstanceEnvironmentVariableName.make(trimmedName),
          value: entry.value,
          sensitive: entry.sensitive ?? true,
        };
      } catch (err: any) {
        throw new CompanionCommandError(
          "identity_mismatch",
          `Invalid environment variable name "${trimmedName}": ${err?.message || String(err)}`,
        );
      }
    });

    const mergedConfig = buildProviderConfigObject(input);
    const trimmedDisplayName = input.displayName?.trim();
    const trimmedAccentColor = input.accentColor?.trim();
    try {
      // Native upsert replaces the whole envelope. Read current settings at mutation time
      // and echo redacted secret markers/references so the engine retains their values.
      const current = input.operation === "upsert"
        ? (await Effect.runPromise(rpcClient["server.getConfig"]({}))).settings.providerInstances[instanceId]
        : undefined;
      const currentConfig = current?.config;
      const config = Object.keys(mergedConfig).length > 0
        ? {
            ...(currentConfig && typeof currentConfig === "object" && !Array.isArray(currentConfig)
              ? currentConfig
              : {}),
            ...mergedConfig,
          }
        : currentConfig;
      await Effect.runPromise(
        rpcClient["server.updateSettings"]({
          patch: {},
          providerInstanceMutation: {
            operation: input.operation,
            instanceId,
            instance: {
              ...current,
              driver,
              ...(trimmedDisplayName ? { displayName: trimmedDisplayName } : {}),
              ...(trimmedAccentColor ? { accentColor: trimmedAccentColor } : {}),
              ...(input.enabled !== undefined ? { enabled: input.enabled } : {}),
              ...(environmentEntries !== undefined ? { environment: environmentEntries } : {}),
              ...(config !== undefined ? { config } : {}),
            },
          },
        }),
      );
      providerIdByInstanceId.set(trimmedInstanceId, driver);
      try {
        await Effect.runPromise(
          rpcClient["server.refreshProviders"]({
            instanceId,
            fresh: true,
            reloadSecrets: true,
          }),
        );
      } catch {
        /* Refresh error is non-fatal */
      }
    } catch (err: any) {
      throw new CompanionCommandError(
        "capability_unavailable",
        `Failed to ${input.operation} provider instance ${trimmedInstanceId}: ${redactSecrets(err?.message || String(err))}`,
      );
    }
    await refreshProviderStatus();
    return {
      operation: input.operation,
      providerId: driver,
      instanceId: trimmedInstanceId,
    };
  };

  const unregisterHandlers = companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
    start: async (input) => {
      const { resolvedInstanceId, instanceId } = resolveTargetInstance({
        providerId: input.providerId,
        ...(input.providerInstanceId !== undefined ? { instanceId: input.providerInstanceId } : {}),
      });
      const registeredDriver = providerIdByInstanceId.get(resolvedInstanceId);
      if (
        registeredDriver !== undefined &&
        knownEngineDrivers.has(input.providerId) &&
        input.providerId !== registeredDriver
      ) {
        throw new CompanionCommandError(
          "identity_mismatch",
          `Provider instance "${resolvedInstanceId}" uses driver "${registeredDriver}", not "${input.providerId}".`,
        );
      }
      const effectiveProviderId =
        registeredDriver && !knownEngineDrivers.has(input.providerId)
          ? registeredDriver
          : input.providerId;
      if (!knownEngineDrivers.has(effectiveProviderId)) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Unsupported provider "${effectiveProviderId}" for starting threads.`,
        );
      }
      const isBlankMode = input.mode === "blank";
      const { projectId, title: projectTitle } = await ensureProjectForCwd(
        input.cwd,
        isBlankMode ? { title: "Scratch" } : undefined,
      );
      const threadId = ThreadId.make(NodeCrypto.randomUUID());
      const fallbackTitle = isBlankMode ? "Blank chat" : "New chat";
      const explicitTitle =
        typeof input.title === "string" && input.title.trim().length > 0 ? input.title : undefined;
      const rawTitle =
        explicitTitle ?? (isBlankMode && input.prompt.trim().length > 0 ? input.prompt : undefined);
      const title = sanitizeDisplayLabel(rawTitle, fallbackTitle);
      const model = resolveDefaultModelForProvider({
        providerId: effectiveProviderId,
        instanceId: resolvedInstanceId,
        ...(input.model !== undefined ? { requestedModel: input.model } : {}),
        providerModelsByInstanceId,
      });
      const runtimeMode: RuntimeMode =
        input.runtimeMode ??
        (effectiveProviderId === "claudeAgent" ? "approval-required" : "full-access");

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
              model,
            },
            runtimeMode,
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
              model,
            },
            runtimeMode,
            interactionMode: "default",
            branch: null,
            worktreePath: null,
          }),
        );
      }

      providerIdByInstanceId.set(resolvedInstanceId, effectiveProviderId);

      return {
        subjectKey: {
          environmentId,
          kind: "agent-thread",
          providerId: effectiveProviderId,
          providerInstanceId: resolvedInstanceId,
          nativeId: threadId,
        },
        model,
        projectTitle,
      };
    },

    prompt: async (subjectKey, text, options) => {
      const thread = requireManagedThread(subjectKey);
      const dispatchMode =
        thread.activeRunId != null
          ? options?.deliveryMode === "queue"
            ? ({ type: "queue_after_active" } as const)
            : ({ type: "steer_active", targetRunId: thread.activeRunId } as const)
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
      return { setupMode: input.setupMode, instanceId: String(instanceId) };
    },

    mutateProviderInstance: applyProviderInstanceMutation,

    authStart: async (input) => {
      const { resolvedInstanceId, instanceId } = resolveTargetInstance(input);
      try {
        const authState: any = await Effect.runPromise(
          rpcClient["provider.auth.start"]({ instanceId }),
        );
        let authUrl: string | undefined;
        if (authState && typeof authState === "object") {
          const flowId =
            typeof authState.flowId === "string"
              ? authState.flowId
              : typeof authState.operationId === "string"
                ? authState.operationId
                : undefined;
          if (flowId) {
            authFlowIdsByInstance.set(resolvedInstanceId, flowId);
          }
          authUrl = extractProviderAuthUrl(authState);
          if (authUrl) {
            launchDesktopBrowser(authUrl);
          }
        }
        await refreshProviderStatus();
        return { ...(authUrl !== undefined ? { authUrl } : {}), instanceId: resolvedInstanceId };
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to start provider auth: ${err?.message || String(err)}`,
        );
      }
    },

    authCancel: async (input) => {
      const { resolvedInstanceId, instanceId } = resolveTargetInstance(input);
      try {
        const flowId = authFlowIdsByInstance.get(resolvedInstanceId);
        if (flowId) {
          await Effect.runPromise(
            rpcClient["provider.auth.cancel"]({
              instanceId,
              flowId: flowId as any,
            }),
          );
          authFlowIdsByInstance.delete(resolvedInstanceId);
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
      const { resolvedInstanceId, instanceId } = resolveTargetInstance(input);
      try {
        await Effect.runPromise(
          rpcClient["provider.auth.logout"]({ instanceId }),
        );
        authFlowIdsByInstance.delete(resolvedInstanceId);
        await refreshProviderStatus();
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to logout provider: ${err?.message || String(err)}`,
        );
      }
    },

    getHistory: async (input) => {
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
      });
      return {
        subjectId,
        entries,
        nextCursor: payload.historyCursor ?? null,
        hasMore: Boolean(payload.hasMoreHistory),
      };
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
