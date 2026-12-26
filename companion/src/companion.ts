import { execFile } from "node:child_process";
import * as FS from "node:fs";
import * as Path from "node:path";
import { randomUUID } from "node:crypto";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";

const execFileAsync = promisify(execFile);

import {
  launchDesktopArtifact,
  launchExternalDiffCommand,
  normalizeWorkspaceRelativePath,
  readDiffCommandFromUserConfig,
  readTerminalCommandFromUserConfig,
  relativePathWithinRoot,
  sanitizeThreadArtifacts,
} from "./launchers.ts";
import {
  isValidDirectory,
  resolveDefaultScratchWorkspaceDir,
  resolveHomeDir,
  resolveXdgBaseDir,
} from "./paths.ts";
import { inferProviderId, isProviderEnabled } from "./providerIdentity.ts";
import {
  redactSecrets,
  sanitizeDisplayLabel,
  sanitizeEndpointUrl,
  sanitizeLogFields,
  sanitizeOptionalLabel,
} from "./privacy.ts";
import {
  DEFAULT_SCRATCH_CLEANUP_SETTINGS,
  isDefaultScratchCleanupSettings,
  normalizeScratchCleanupSettings,
} from "./scratchCleanup.ts";
import {
  CompanionCommandError,
  isCompanionRuntimeMode,
  isScratchCleanupPolicy,
  isScratchFolderState,
  type AttentionKind,
  type AttentionRequest,
  type Companion,
  type CompanionAggregateStatus,
  type CompanionCommand,
  type CompanionCommandResult,
  type CompanionEngineStatus,
  type CompanionOptions,
  type CompanionPriorityState,
  type CompanionReminderNotification,
  type CompanionSettings,
  type CompanionSnapshot,
  type EngineStatusUpdateOptions,
  type GetThreadDetailInput,
  type GetThreadHistoryInput,
  type GetWorkspaceDirInput,
  type GetWorkspaceDirResult,
  type HistoricalThreadSummary,
  type HistoricalThreadsResult,
  type HistoryEntryKind,
  type LastLaunchConfig,
  type NewThreadContext,
  type OpenArtifactInput,
  type OpenArtifactResult,
  type OpenDiffInput,
  type OpenDiffResult,
  type ProviderTarget,
  type SearchHistoricalThreadsInput,
  type SnoozeDraftResult,
  type SourceEventInput,
  type SourceSnapshotInput,
  type SourceSubjectObservation,
  type SubjectActivityHint,
  type SubjectCapability,
  type SubjectCommand,
  type SubjectCoverage,
  type SubjectExecution,
  type SubjectFreshness,
  type SubjectKey,
  type SubjectSnoozeCancelReason,
  type SubjectSnoozeMode,
  type SubjectSnoozeStatus,
  type SubjectSnoozeSummary,
  type SubjectSourceCommandHandlers,
  type ThreadHistoryEntry,
  type ThreadHistoryPage,
  type ThreadInspectionDetail,
  type UnreadOutcome,
  type ThreadWorkspace,
  type WatchedSubject,
  type PromptDeliveryMode,
} from "./types.ts";

export { resolveDefaultScratchWorkspaceDir, resolveHomeDir, resolveXdgBaseDir };

export function normalizeHistoricalLimit(raw: unknown): number | undefined {
  if (raw === undefined || raw === null || raw === "") return undefined;
  const parsed = Number(raw);
  if (!Number.isFinite(parsed) || parsed <= 0) {
    throw new Error("invalid_limit");
  }
  return Math.min(Math.floor(parsed), 100);
}

export function formatSubjectKey(key: SubjectKey): string {
  const parts = [key.environmentId, key.kind, key.providerId, key.providerInstanceId, key.nativeId];
  return parts.map((part) => encodeURIComponent(part)).join(":");
}

export function normalizeAnswerMap(
  text?: string,
  questionId?: string,
  answers?: Readonly<Record<string, unknown>>,
): Readonly<Record<string, unknown>> {
  const safeText = text ?? "";
  if (answers && Object.keys(answers).length > 0) {
    const keys = Object.keys(answers);
    if (questionId && !(questionId in answers) && safeText) {
      if (keys.length === 1 && keys[0] === "answer") {
        return { [questionId]: safeText };
      }
      return { ...answers, [questionId]: safeText };
    }
    return answers;
  }
  const key = questionId || "answer";
  return { [key]: safeText };
}

export function parseSubjectIdToKey(subjectId: string): SubjectKey | undefined {
  const parts = subjectId.split(":").map((p) => decodeURIComponent(p));
  if (parts.length !== 5) return undefined;
  const [environmentId, kind, providerId, providerInstanceId, nativeId] = parts;
  if (!environmentId || !kind || !providerId || !providerInstanceId || !nativeId) return undefined;
  if (kind !== "agent-thread" && kind !== "application") return undefined;
  return {
    environmentId,
    kind,
    providerId,
    providerInstanceId,
    nativeId,
  };
}

interface StoredSubjectRecord {
  sourceId: string;
  subject: WatchedSubject;
  completedTurnIds: Set<string>;
}

interface SourceTrackingState {
  epoch: number;
  lastSequence: number;
  seenEventIds: Set<string>;
  disconnected: boolean;
}

const ENGINE_LIVE_CAPABILITIES: ReadonlySet<SubjectCapability> = new Set([
  "prompt",
  "stop",
  "approve",
  "answer",
  "start",
  "resume",
  "settle",
  "unsettle",
]);

function normalizeCapabilities(input: {
  readonly coverage: SubjectCoverage;
  readonly baseCapabilities: ReadonlyArray<SubjectCapability>;
  readonly unreadOutcome: UnreadOutcome | undefined;
  readonly attention: ReadonlyArray<AttentionRequest>;
  readonly disconnected: boolean;
  readonly execution?: SubjectExecution | undefined;
  readonly settled?: boolean | undefined;
}): ReadonlyArray<SubjectCapability> {
  const { coverage, baseCapabilities, unreadOutcome, attention, disconnected, execution, settled } = input;
  if (coverage === "observed") {
    return unreadOutcome?.unread === true ? ["acknowledge"] : [];
  }
  const set = new Set<SubjectCapability>();
  for (const cap of baseCapabilities) {
    if (
      coverage === "historical" &&
      (cap === "prompt" ||
        cap === "stop" ||
        cap === "approve" ||
        cap === "answer" ||
        cap === "start" ||
        cap === "settle" ||
        cap === "unsettle")
    ) {
      continue;
    }
    if (disconnected && ENGINE_LIVE_CAPABILITIES.has(cap)) {
      continue;
    }
    set.add(cap);
  }
  if (set.has("approve") && !attention.some((item) => item.live && item.kind === "approval")) {
    set.delete("approve");
  }
  if (set.has("answer") && !attention.some((item) => item.live && item.kind === "answer")) {
    set.delete("answer");
  }
  if (coverage === "managed" && execution === "running" && !disconnected) {
    set.add("stop");
  } else {
    set.delete("stop");
  }
  if (coverage === "managed" && !disconnected) {
    if (execution === "running") {
      set.delete("settle");
      set.delete("unsettle");
    } else if (settled === true) {
      set.delete("settle");
      set.add("unsettle");
    } else {
      set.delete("unsettle");
      set.add("settle");
    }
  } else {
    set.delete("settle");
    set.delete("unsettle");
  }
  if (unreadOutcome?.unread === true) {
    set.add("acknowledge");
  } else {
    set.delete("acknowledge");
  }
  return Array.from(set);
}

function normalizeSubjectCapabilities(
  subject: WatchedSubject,
  overrides: {
    readonly unreadOutcome?: UnreadOutcome | undefined;
    readonly attention?: ReadonlyArray<AttentionRequest>;
    readonly disconnected?: boolean;
  } = {},
): ReadonlyArray<SubjectCapability> {
  return normalizeCapabilities({
    coverage: subject.coverage,
    baseCapabilities: subject.capabilities,
    unreadOutcome: "unreadOutcome" in overrides ? overrides.unreadOutcome : subject.unreadOutcome,
    attention: overrides.attention ?? subject.attention,
    disconnected: overrides.disconnected ?? subject.freshness === "stale",
    execution: subject.execution,
    settled: subject.settled,
  });
}

const ACTIVITY_HINT_PRIORITY: Readonly<Record<SubjectActivityHint, number>> = {
  pondering: 1,
  searching: 2,
  typing: 3,
};

function normalizeActivityHint(raw: unknown): SubjectActivityHint | undefined {
  if (raw === "typing" || raw === "searching" || raw === "pondering") {
    return raw;
  }
  return undefined;
}

function reduceAggregateStatus(
  subjects: ReadonlyArray<WatchedSubject>,
  engine: CompanionEngineStatus,
): CompanionAggregateStatus {
  const disabledIds = new Set(
    engine.providers?.filter(p => !isProviderEnabled(p)).map(p => p.instanceId),
  );
  let attention = 0;
  let failed = 0;
  let unreadOutcome = 0;
  let running = 0;
  let idle = 0;
  let stale = 0;
  let unknown = 0;
  let activityHint: SubjectActivityHint | undefined;

  let activeTotal = 0;
  for (const subject of subjects) {
    if (subject.settled === true) {
      continue;
    }
    activeTotal += 1;
    // Keep session activity and history intact while muting account alerts.
    const alertsEnabled = !disabledIds.has(subject.key.providerInstanceId);
    if (alertsEnabled && subject.attention.some((item) => item.live)) {
      attention += 1;
    }
    if (alertsEnabled && subject.unreadOutcome?.unread === true) {
      unreadOutcome += 1;
      if (subject.unreadOutcome.result === "failed") {
        failed += 1;
      }
    }
    if (subject.execution === "running") {
      running += 1;
      const hint = normalizeActivityHint(subject.activityHint);
      if (
        hint !== undefined &&
        (activityHint === undefined || ACTIVITY_HINT_PRIORITY[hint] > ACTIVITY_HINT_PRIORITY[activityHint])
      ) {
        activityHint = hint;
      }
    } else if (subject.execution === "idle") {
      idle += 1;
    }
    if (subject.freshness === "stale") {
      stale += 1;
    } else if (subject.freshness === "unknown") {
      unknown += 1;
    }
  }

  let priority: CompanionPriorityState = "idle";
  if (attention > 0) {
    priority = "attention";
  } else if (failed > 0) {
    priority = "failed";
  } else if (unreadOutcome > 0) {
    priority = "unread_outcome";
  } else if (running > 0) {
    priority = "running";
  }

  const hasStaleSubjects = stale > 0 || !engine.connected;
  const hasUnknownSubjects = unknown > 0;
  const freshness: SubjectFreshness = hasStaleSubjects
    ? "stale"
    : hasUnknownSubjects
      ? "unknown"
      : "current";

  return {
    priority,
    ...(activityHint !== undefined ? { activityHint } : {}),
    freshness,
    hasStaleSubjects,
    hasUnknownSubjects,
    counts: {
      total: activeTotal,
      attention,
      failed,
      unreadOutcome,
      running,
      idle,
      stale,
      unknown,
    },
  };
}

function findAndValidateAttentionRequest(
  subject: WatchedSubject,
  requestId: string,
  turnId: string,
  expectedKind: AttentionKind,
): AttentionRequest {
  const matchingRequest = subject.attention.find((req) => req.requestId === requestId);
  if (!matchingRequest || !matchingRequest.live) {
    throw new CompanionCommandError(
      "expired_attention_handle",
      `Attention request ${requestId} is no longer live.`,
    );
  }
  if (!matchingRequest.turnId || matchingRequest.turnId !== turnId) {
    throw new CompanionCommandError(
      "turn_mismatch",
      `Turn mismatch for request ${requestId}: expected ${matchingRequest.turnId ?? "<none>"}, received ${turnId}.`,
    );
  }
  if (matchingRequest.kind !== expectedKind) {
    throw new CompanionCommandError(
      "capability_unavailable",
      `Attention request ${requestId} has kind '${matchingRequest.kind}', expected '${expectedKind}'.`,
    );
  }
  return matchingRequest;
}

function sanitizeAttentionRequest(
  item: AttentionRequest,
  isCurrent: boolean,
): AttentionRequest {
  const requestId = item.requestId || item.id || "req-unknown";
  const summary = sanitizeOptionalLabel(item.summary);
  const operation = sanitizeOptionalLabel(item.operation);
  const resource = sanitizeOptionalLabel(item.resource);
  const scope = sanitizeOptionalLabel(item.scope);
  const prompt = sanitizeOptionalLabel(item.prompt);
  const choices = item.choices?.map((c) => ({
    id: c.id,
    label: sanitizeDisplayLabel(c.label, c.id),
    ...(c.style !== undefined ? { style: c.style } : {}),
    ...(c.action !== undefined ? { action: c.action } : {}),
    ...(c.targetProviderId !== undefined ? { targetProviderId: c.targetProviderId } : {}),
    ...(c.targetInstanceId !== undefined ? { targetInstanceId: c.targetInstanceId } : {}),
  }));
  const questionId = item.questionId;
  const questionHeader = sanitizeOptionalLabel(item.questionHeader);
  const rateLimitResetAt =
    typeof item.rateLimitResetAt === "string" && item.rateLimitResetAt.trim().length > 0
      ? item.rateLimitResetAt.trim()
      : undefined;
  return {
    ...(item.id !== undefined ? { id: item.id } : {}),
    requestId,
    kind: item.kind,
    ...(item.turnId !== undefined ? { turnId: item.turnId } : {}),
    live: isCurrent ? Boolean(item.live) : false,
    ...(summary !== undefined ? { summary } : {}),
    ...(operation !== undefined ? { operation } : {}),
    ...(resource !== undefined ? { resource } : {}),
    ...(scope !== undefined ? { scope } : {}),
    ...(prompt !== undefined ? { prompt } : {}),
    ...(choices !== undefined ? { choices } : {}),
    ...(questionId !== undefined ? { questionId } : {}),
    ...(questionHeader !== undefined ? { questionHeader } : {}),
    ...(rateLimitResetAt !== undefined ? { rateLimitResetAt } : {}),
  };
}

function defaultHistorySummary(kind: HistoryEntryKind): string {
  switch (kind) {
    case "user_message":
      return "User message";
    case "assistant_message":
      return "Assistant reply";
    case "tool_activity":
      return "Tool activity";
    case "attention_request":
      return "Attention required";
    case "system_notice":
      return "System notice";
  }
}

function sanitizeHistoryEntry(
  entry: ThreadHistoryEntry,
  isCurrent: boolean,
): ThreadHistoryEntry {
  const summary = sanitizeDisplayLabel(entry.summary, defaultHistorySummary(entry.kind));
  const markdown = entry.markdown !== undefined ? redactSecrets(entry.markdown) : undefined;
  const attention =
    entry.attention !== undefined
      ? sanitizeAttentionRequest(entry.attention, isCurrent)
      : undefined;
  const artifacts = sanitizeThreadArtifacts(entry.artifacts);
  return {
    id: entry.id,
    kind: entry.kind,
    ...(entry.turnId !== undefined ? { turnId: entry.turnId } : {}),
    ...(entry.createdAt !== undefined ? { createdAt: entry.createdAt } : {}),
    ...(entry.status !== undefined ? { status: entry.status } : {}),
    ...(entry.toolType !== undefined ? { toolType: entry.toolType } : {}),
    summary,
    ...(markdown !== undefined ? { markdown } : {}),
    ...(attention !== undefined ? { attention } : {}),
    ...(entry.hasDetail === true ? { hasDetail: true } : {}),
    ...(artifacts.length > 0 ? { artifacts } : {}),
  };
}

export function sanitizeInspectionDetail(
  detail: ThreadInspectionDetail,
  subjectId: string,
  summaryFallback = "Details",
  workspaceDir?: string,
): ThreadInspectionDetail {
  const summary = sanitizeDisplayLabel(detail.summary, summaryFallback);
  const prompt = detail.prompt !== undefined ? redactSecrets(detail.prompt) : undefined;
  const command = detail.command !== undefined ? redactSecrets(detail.command) : undefined;
  const output = detail.output !== undefined ? redactSecrets(detail.output) : undefined;
  const diff = detail.diff !== undefined ? redactSecrets(detail.diff) : undefined;
  const artifacts = sanitizeThreadArtifacts(detail.artifacts, workspaceDir);
  return {
    subjectId,
    kind: detail.kind,
    ...(detail.itemId !== undefined ? { itemId: detail.itemId } : {}),
    ...(detail.requestId !== undefined ? { requestId: detail.requestId } : {}),
    ...(detail.turnId !== undefined ? { turnId: detail.turnId } : {}),
    summary,
    ...(prompt !== undefined ? { prompt } : {}),
    ...(command !== undefined ? { command } : {}),
    ...(output !== undefined ? { output } : {}),
    ...(diff !== undefined ? { diff } : {}),
    artifacts,
  };
}

function savedWorkspacePath(settingsFile: string | undefined, id: string): string {
  if (settingsFile) {
    try {
      const file = Path.join(Path.dirname(settingsFile), "workspaces.json");
      const entries: unknown = JSON.parse(FS.readFileSync(file, "utf8"));
      const valid = Array.isArray(entries) && entries.every(
        entry => entry !== null && typeof entry === "object" && !Array.isArray(entry),
      );
      const path = valid && entries.find(entry => entry.id === id)?.path;
      if (typeof path === "string" && path === path.trim() && Path.isAbsolute(path) && isValidDirectory(path)) {
        return path;
      }
    } catch {
      // A missing or unreadable registry must never redirect to the old directory.
    }
  }
  throw new CompanionCommandError("capability_unavailable", "Workspace unavailable. Check Settings.");
}

const WORKSPACES_SCRIPT_PATH = Path.resolve(
  Path.dirname(fileURLToPath(import.meta.url)),
  "../../plugin/workspaces.py",
);

async function runWorkspaceRegistryCommand(
  settingsFile: string,
  action: "list" | "add",
  payload: Record<string, unknown>,
): Promise<void> {
  const configDir = Path.dirname(settingsFile);
  let stdout: string;
  try {
    const res = await execFileAsync(
      "python3",
      [WORKSPACES_SCRIPT_PATH, action, JSON.stringify(payload)],
      {
        encoding: "utf8",
        env: { ...process.env, TOMIGARCHY_WORKSPACES_DIR: configDir },
      },
    );
    stdout = res.stdout;
  } catch (err) {
    throw new CompanionCommandError(
      "capability_unavailable",
      `Could not update Tomigarchy workspace registry: ${err instanceof Error ? err.message : String(err)}`,
    );
  }
  let parsed: { readonly error?: unknown } | undefined;
  try {
    parsed = JSON.parse(stdout) as { readonly error?: unknown };
  } catch {
    throw new CompanionCommandError(
      "capability_unavailable",
      "Could not update Tomigarchy workspace registry: invalid registry response.",
    );
  }
  if (parsed?.error) {
    throw new CompanionCommandError(
      "capability_unavailable",
      `Could not update Tomigarchy workspace registry: ${String(parsed.error)}`,
    );
  }
}

async function preflightWorkspaceRegistry(settingsFile: string | undefined): Promise<void> {
  if (!settingsFile) return;
  await runWorkspaceRegistryCommand(settingsFile, "list", {});
}

async function registerPromotedWorkspace(
  settingsFile: string | undefined,
  workspaceDir: string,
  name: string,
): Promise<void> {
  if (!settingsFile) return;
  await runWorkspaceRegistryCommand(settingsFile, "add", {
    path: Path.resolve(workspaceDir),
    name: name.trim(),
  });
}

function sanitizeOptionalIdentifier(value: unknown): string | undefined {
  return typeof value === "string" && value.trim() ? redactSecrets(value.trim()) : undefined;
}

function sanitizeThreadWorkspace(source: ThreadWorkspace): ThreadWorkspace {
  const workspaceLabel = sanitizeOptionalLabel(source.workspaceLabel);
  const scratchFolderState = isScratchFolderState(source.scratchFolderState)
    ? source.scratchFolderState
    : undefined;
  return {
    ...(source.isScratch !== undefined ? { isScratch: source.isScratch } : {}),
    ...(source.workspaceDir ? { workspaceDir: redactSecrets(source.workspaceDir) } : {}),
    ...(workspaceLabel ? { workspaceLabel } : {}),
    ...(scratchFolderState !== undefined ? { scratchFolderState } : {}),
  };
}

export function createCompanion(options: CompanionOptions = {}): Companion {
  const now = options.now ?? (() => new Date());
  const records = new Map<string, StoredSubjectRecord>();
  const sources = new Map<string, SourceTrackingState>();
  const handlersBySource = new Map<string, SubjectSourceCommandHandlers>();
  const listeners = new Set<(snapshot: CompanionSnapshot) => void>();
  const disposers: Array<() => Promise<void>> = [];
  const dismissedRateLimitWindows = new Map<
    string,
    { readonly instanceId: string; readonly resetAt: string }
  >();

  interface StoredSnoozeRecord {
    readonly id: string;
    readonly subjectId: string;
    readonly subjectKey: SubjectKey;
    readonly mode: SubjectSnoozeMode;
    readonly status: SubjectSnoozeStatus;
    readonly providerInstanceId: string;
    readonly rateLimitResetAt?: string;
    readonly anchorTurnId?: string;
    readonly draft: string;
    readonly createdAt: string;
    readonly updatedAt: string;
    readonly notifiedAt?: string;
    readonly sentAt?: string;
    readonly uncertainAt?: string;
    readonly cancelledAt?: string;
    readonly cancelReason?: SubjectSnoozeCancelReason;
    readonly failureReason?: string;
    readonly reminderDelivered?: boolean;
  }

  const snoozes = new Map<string, StoredSnoozeRecord>();
  const confirmedReadyInstances = new Set<string>();
  let snoozeRecheckTimer: ReturnType<typeof setTimeout> | undefined;
  let snoozeRecheckScheduledForMs: number | undefined;

  const toSubjectSnoozeSummary = (record: StoredSnoozeRecord): SubjectSnoozeSummary => ({
    id: record.id,
    mode: record.mode,
    status: record.status,
    providerInstanceId: record.providerInstanceId,
    ...(record.rateLimitResetAt !== undefined ? { rateLimitResetAt: record.rateLimitResetAt } : {}),
    createdAt: record.createdAt,
    updatedAt: record.updatedAt,
    ...(record.notifiedAt !== undefined ? { notifiedAt: record.notifiedAt } : {}),
    ...(record.sentAt !== undefined ? { sentAt: record.sentAt } : {}),
    ...(record.uncertainAt !== undefined ? { uncertainAt: record.uncertainAt } : {}),
    ...(record.cancelledAt !== undefined ? { cancelledAt: record.cancelledAt } : {}),
    ...(record.cancelReason !== undefined ? { cancelReason: record.cancelReason } : {}),
    ...(record.failureReason !== undefined ? { failureReason: record.failureReason } : {}),
    ...(record.reminderDelivered === true ? { reminderDelivered: true } : {}),
    hasDraft: record.draft.length > 0,
  });

  const normalizeStoredSnoozeRecord = (raw: unknown): StoredSnoozeRecord | undefined => {
    if (!raw || typeof raw !== "object" || Array.isArray(raw)) return undefined;
    const candidate = raw as Record<string, unknown>;
    const id = typeof candidate.id === "string" ? candidate.id.trim() : "";
    const mode =
      candidate.mode === "remind" || candidate.mode === "auto_send" ? candidate.mode : undefined;
    const rawStatus =
      candidate.status === "active" ||
      candidate.status === "notified" ||
      candidate.status === "sending" ||
      candidate.status === "sent" ||
      candidate.status === "uncertain" ||
      candidate.status === "cancelled"
        ? candidate.status
        : undefined;
    const providerInstanceId =
      typeof candidate.providerInstanceId === "string" ? candidate.providerInstanceId.trim() : "";
    const rawKey = candidate.subjectKey as Partial<SubjectKey> | undefined;
    if (
      !id ||
      !mode ||
      !rawStatus ||
      !providerInstanceId ||
      !rawKey ||
      typeof rawKey.environmentId !== "string" ||
      typeof rawKey.kind !== "string" ||
      typeof rawKey.providerId !== "string" ||
      typeof rawKey.providerInstanceId !== "string" ||
      typeof rawKey.nativeId !== "string"
    ) {
      return undefined;
    }
    const subjectKey: SubjectKey = {
      environmentId: rawKey.environmentId,
      kind: rawKey.kind === "application" ? "application" : "agent-thread",
      providerId: rawKey.providerId,
      providerInstanceId: rawKey.providerInstanceId,
      nativeId: rawKey.nativeId,
    };
    const subjectId = formatSubjectKey(subjectKey);
    const readOptionalTrimmedString = (value: unknown): string | undefined =>
      typeof value === "string" && value.trim().length > 0 ? value.trim() : undefined;

    const createdAt = readOptionalTrimmedString(candidate.createdAt) ?? now().toISOString();
    const updatedAt = readOptionalTrimmedString(candidate.updatedAt) ?? createdAt;
    const rateLimitResetAt = readOptionalTrimmedString(candidate.rateLimitResetAt);
    const anchorTurnId = readOptionalTrimmedString(candidate.anchorTurnId);
    const notifiedAt = readOptionalTrimmedString(candidate.notifiedAt);
    const sentAt = readOptionalTrimmedString(candidate.sentAt);
    const rawUncertainAt = readOptionalTrimmedString(candidate.uncertainAt);
    const cancelledAt = readOptionalTrimmedString(candidate.cancelledAt);
    const cancelReason =
      candidate.cancelReason === "user" ||
      candidate.cancelReason === "provider_disabled" ||
      candidate.cancelReason === "thread_changed"
        ? candidate.cancelReason
        : undefined;
    const rawFailureReasonValue = readOptionalTrimmedString(candidate.failureReason);
    const rawFailureReason =
      rawFailureReasonValue !== undefined
        ? sanitizeOptionalLabel(rawFailureReasonValue)
        : undefined;
    const reminderDelivered = candidate.reminderDelivered === true ? true : undefined;
    const draft = typeof candidate.draft === "string" ? candidate.draft : "";

    // Never replay an in-flight auto-send after a daemon crash or restart.
    const status: SubjectSnoozeStatus = rawStatus === "sending" ? "uncertain" : rawStatus;
    const uncertainAt =
      status === "uncertain" ? (rawUncertainAt ?? now().toISOString()) : rawUncertainAt;
    const failureReason =
      rawStatus === "sending"
        ? (rawFailureReason ?? "Delivery could not be confirmed after restart; not retried.")
        : rawFailureReason;

    return {
      id,
      subjectId,
      subjectKey,
      mode,
      status,
      providerInstanceId,
      ...(status === "active" && rateLimitResetAt !== undefined ? { rateLimitResetAt } : {}),
      ...(anchorTurnId !== undefined ? { anchorTurnId } : {}),
      draft,
      createdAt,
      updatedAt: rawStatus === "sending" ? now().toISOString() : updatedAt,
      ...(notifiedAt !== undefined ? { notifiedAt } : {}),
      ...(sentAt !== undefined ? { sentAt } : {}),
      ...(uncertainAt !== undefined ? { uncertainAt } : {}),
      ...(cancelledAt !== undefined ? { cancelledAt } : {}),
      ...(cancelReason !== undefined ? { cancelReason } : {}),
      ...(failureReason !== undefined ? { failureReason } : {}),
      ...(reminderDelivered !== undefined ? { reminderDelivered } : {}),
    };
  };

  const triggerProviderRechecks = (instanceIds: ReadonlySet<string>) => {
    if (instanceIds.size === 0) return;
    for (const handlers of handlersBySource.values()) {
      if (!handlers.recheckProvider) continue;
      for (const instanceId of instanceIds) {
        try {
          void Promise.resolve(handlers.recheckProvider(instanceId)).catch(() => {});
        } catch {
          // Best-effort recheck
        }
      }
    }
  };

  const scheduleSnoozeRechecks = () => {
    if (snoozeRecheckTimer) {
      clearTimeout(snoozeRecheckTimer);
      snoozeRecheckTimer = undefined;
      snoozeRecheckScheduledForMs = undefined;
    }
    const nowMs = now().getTime();
    let earliestFutureMs: number | undefined;
    for (const record of snoozes.values()) {
      if (record.status !== "active" || !record.rateLimitResetAt) continue;
      const resetMs = Date.parse(record.rateLimitResetAt);
      if (!Number.isFinite(resetMs)) continue;
      if (resetMs > nowMs && (earliestFutureMs === undefined || resetMs < earliestFutureMs)) {
        earliestFutureMs = resetMs;
      }
    }
    if (earliestFutureMs === undefined) return;
    const delay = Math.max(1, Math.min(earliestFutureMs - nowMs, 2_147_483_647));
    snoozeRecheckScheduledForMs = earliestFutureMs;
    snoozeRecheckTimer = setTimeout(() => {
      snoozeRecheckTimer = undefined;
      const firedTargetMs = snoozeRecheckScheduledForMs ?? now().getTime();
      snoozeRecheckScheduledForMs = undefined;
      const dueInstances = new Set<string>();
      for (const record of snoozes.values()) {
        if (record.status !== "active" || !record.rateLimitResetAt) continue;
        const resetMs = Date.parse(record.rateLimitResetAt);
        if (Number.isFinite(resetMs) && resetMs <= Math.max(now().getTime(), firedTargetMs)) {
          dueInstances.add(record.providerInstanceId);
        }
      }
      triggerProviderRechecks(dueInstances);
      scheduleSnoozeRechecks();
    }, delay);
    snoozeRecheckTimer.unref();
  };

  const recheckActiveSnoozes = () => {
    if (!engineStatus.connected) return;
    const activeInstances = new Set<string>();
    for (const record of snoozes.values()) {
      if (record.status === "active") {
        activeInstances.add(record.providerInstanceId);
      }
    }
    triggerProviderRechecks(activeInstances);
    scheduleSnoozeRechecks();
  };

  const deactivateSnoozeIfActive = (
    subjectId: string,
    cancelReason: SubjectSnoozeCancelReason = "user",
  ): StoredSnoozeRecord | undefined => {
    const activeSnooze = snoozes.get(subjectId);
    if (!activeSnooze || activeSnooze.status !== "active") return undefined;
    const nowIso = now().toISOString();
    const { rateLimitResetAt: _oldReset, ...rest } = activeSnooze;
    const cancelled: StoredSnoozeRecord = {
      ...rest,
      status: "cancelled",
      cancelledAt: nowIso,
      cancelReason,
      updatedAt: nowIso,
    };
    snoozes.set(subjectId, cancelled);
    scheduleSnoozeRechecks();
    return cancelled;
  };

  const deactivateSnoozeIfObservationChanged = (
    subjectId: string,
    obs: SourceSubjectObservation,
  ): void => {
    const activeSnooze = snoozes.get(subjectId);
    if (!activeSnooze || activeSnooze.status !== "active") return;
    const baseChanged =
      obs.settled === true ||
      obs.key.providerInstanceId !== activeSnooze.providerInstanceId ||
      (activeSnooze.mode === "auto_send" && obs.coverage !== "managed");
    if (baseChanged) {
      deactivateSnoozeIfActive(subjectId, "thread_changed");
      return;
    }
    if (activeSnooze.mode === "auto_send") {
      const obsTurnId = obs.currentTurnId ?? obs.turnOutcome?.turnId;
      const turnChanged =
        activeSnooze.anchorTurnId !== undefined
          ? obsTurnId !== undefined && obsTurnId !== activeSnooze.anchorTurnId
          : obsTurnId !== undefined || obs.execution === "running";
      if (turnChanged) {
        deactivateSnoozeIfActive(subjectId, "thread_changed");
      }
    }
  };

  const tryDispatchAutoSendForSubject = (subjectId: string): boolean => {
    if (!engineStatus.connected) return false;
    const record = snoozes.get(subjectId);
    if (
      !record ||
      record.mode !== "auto_send" ||
      record.status !== "active" ||
      record.draft.trim().length === 0
    ) {
      return false;
    }
    if (!confirmedReadyInstances.has(record.providerInstanceId)) return false;
    const provider = (engineStatus.providers ?? []).find(
      (p) => p.instanceId === record.providerInstanceId,
    );
    if (!provider || !isProviderEnabled(provider) || provider.status !== "ready") {
      return false;
    }
    const subjectRecord = records.get(subjectId);
    if (!subjectRecord) return false;
    const subject = subjectRecord.subject;
    if (
      subject.coverage !== "managed" ||
      subject.freshness !== "current" ||
      subject.settled === true ||
      subject.key.providerInstanceId !== record.providerInstanceId ||
      !subject.capabilities.includes("prompt")
    ) {
      return false;
    }
    const promptHandler = handlersBySource.get(subjectRecord.sourceId)?.prompt;
    if (!promptHandler) return false;

    const nowIso = now().toISOString();
    const { rateLimitResetAt: _oldReset, ...rest } = record;
    const sendingRecord: StoredSnoozeRecord = {
      ...rest,
      status: "sending",
      updatedAt: nowIso,
    };
    snoozes.set(subjectId, sendingRecord);
    scheduleSnoozeRechecks();
    publish();

    emitLog("info", "Auto-sending queued snooze draft", {
      subjectId,
      snoozeId: record.id,
      providerInstanceId: record.providerInstanceId,
    });

    void Promise.resolve()
      .then(() => promptHandler(record.subjectKey, record.draft))
      .then(
        () => {
          const current = snoozes.get(subjectId);
          if (!current || current.id !== record.id || current.status !== "sending") return;
          const finishedIso = now().toISOString();
          snoozes.set(subjectId, {
            ...current,
            status: "sent",
            draft: "",
            sentAt: finishedIso,
            updatedAt: finishedIso,
          });
          publish();
          emitLog("info", "Auto-send delivered queued draft", {
            subjectId,
            snoozeId: record.id,
            providerInstanceId: record.providerInstanceId,
          });
        },
        () => {
          const current = snoozes.get(subjectId);
          if (!current || current.id !== record.id || current.status !== "sending") return;
          const failedIso = now().toISOString();
          snoozes.set(subjectId, {
            ...current,
            status: "uncertain",
            uncertainAt: failedIso,
            failureReason: "Delivery could not be confirmed; not retried.",
            updatedAt: failedIso,
          });
          publish();
          emitLog("warn", "Auto-send delivery outcome uncertain; not retrying", {
            subjectId,
            snoozeId: record.id,
            providerInstanceId: record.providerInstanceId,
          });
        },
      );
    return true;
  };

  const tryDispatchReadyAutoSends = () => {
    if (!engineStatus.connected || snoozes.size === 0) return;
    for (const subjectId of Array.from(snoozes.keys())) {
      tryDispatchAutoSendForSubject(subjectId);
    }
  };

  let engineStatus: CompanionEngineStatus = {
    mode: options.engineMode ?? "custom",
    connected: true,
  };
  let companionSettings: CompanionSettings = {};
  let hadZeroEnabledProviders = false;
  let lastLaunchConfig: LastLaunchConfig | undefined;
  let revision = 0;

  const scratchWorkspaceDir = options.scratchWorkspaceDir?.trim()
    ? Path.resolve(options.scratchWorkspaceDir.trim())
    : resolveDefaultScratchWorkspaceDir();

  const getScratchWorkspaceDir = () =>
    handlersBySource.get("t3-engine")?.getScratchWorkspaceDir?.() ?? scratchWorkspaceDir;

  const normalizeLastLaunchConfig = (raw: unknown): LastLaunchConfig | undefined => {
    if (!raw || typeof raw !== "object" || Array.isArray(raw)) return undefined;
    const candidate = raw as Record<string, unknown>;
    const cwd = typeof candidate.cwd === "string" ? redactSecrets(candidate.cwd.trim()) : "";
    const providerId = typeof candidate.providerId === "string" ? candidate.providerId.trim() : "";
    if (!providerId) return undefined;
    const projectTitle = sanitizeOptionalLabel(
      typeof candidate.projectTitle === "string" ? candidate.projectTitle : undefined,
    );
    // Identifiers are sent back to the engine. Display truncation changes their meaning.
    const providerInstanceId = sanitizeOptionalIdentifier(candidate.providerInstanceId);
    const workspaceId = sanitizeOptionalIdentifier(candidate.workspaceId);
    const model = sanitizeOptionalIdentifier(candidate.model);
    const thinking = sanitizeOptionalIdentifier(candidate.thinking);
    const runtimeMode =
      typeof candidate.runtimeMode === "string" && isCompanionRuntimeMode(candidate.runtimeMode)
        ? candidate.runtimeMode
        : undefined;
    const updatedAt =
      typeof candidate.updatedAt === "string" && candidate.updatedAt.trim().length > 0
        ? candidate.updatedAt.trim()
        : now().toISOString();
    return {
      ...(cwd ? { cwd } : {}),
      ...(cwd && workspaceId ? { workspaceId } : {}),
      ...(thinking ? { thinking } : {}),
      ...(projectTitle !== undefined ? { projectTitle } : {}),
      providerId,
      ...(providerInstanceId !== undefined ? { providerInstanceId } : {}),
      ...(model !== undefined ? { model } : {}),
      ...(runtimeMode !== undefined ? { runtimeMode } : {}),
      updatedAt,
    };
  };

  const normalizeCompanionSettings = (raw: unknown): CompanionSettings => {
    if (!raw || typeof raw !== "object") return {};
    const record = raw as { defaultProviderInstanceId?: unknown; scratchCleanup?: unknown };
    const trimmed =
      typeof record.defaultProviderInstanceId === "string"
        ? record.defaultProviderInstanceId.trim()
        : "";
    const normalizedCleanup =
      record.scratchCleanup !== undefined
        ? normalizeScratchCleanupSettings(record.scratchCleanup)
        : undefined;
    const scratchCleanup =
      normalizedCleanup && !isDefaultScratchCleanupSettings(normalizedCleanup)
        ? normalizedCleanup
        : undefined;
    return {
      ...(trimmed.length > 0 ? { defaultProviderInstanceId: trimmed } : {}),
      ...(scratchCleanup !== undefined ? { scratchCleanup } : {}),
    };
  };

  const emitLog = (
    level: "info" | "warn" | "error",
    message: string,
    fields?: Readonly<Record<string, unknown>>,
  ) => {
    if (!options.onLog) return;
    const sanitizedMessage = sanitizeDisplayLabel(message, "companion event");
    const sanitizedFields = sanitizeLogFields(fields);
    options.onLog({
      level,
      message: sanitizedMessage,
      ...(sanitizedFields ? { fields: sanitizedFields } : {}),
    });
  };

  const providerDisplayLabel = (provider: {
    readonly instanceId: string;
    readonly label?: string;
    readonly accountLabel?: string;
  }): string => provider.label || provider.accountLabel || provider.instanceId;

  const resolveRateLimitRemediation = (
    subject: WatchedSubject,
  ):
    | {
        readonly request: AttentionRequest;
        readonly window: { readonly instanceId: string; readonly resetAt: string };
      }
    | undefined => {
    if (!engineStatus.connected) return undefined;
    if (subject.coverage !== "managed" || subject.freshness !== "current") return undefined;
    const isActiveOrRateLimitFailed =
      subject.execution === "running" ||
      (subject.unreadOutcome?.unread === true && subject.unreadOutcome.result === "failed");
    if (!isActiveOrRateLimitFailed) return undefined;

    const providers = engineStatus.providers ?? [];
    const boundProvider = providers.find((p) => p.instanceId === subject.key.providerInstanceId);
    if (!boundProvider || boundProvider.status !== "rate_limited") return undefined;

    const activeSnooze = snoozes.get(subject.id);
    if (
      activeSnooze &&
      (activeSnooze.status === "active" || activeSnooze.status === "sending") &&
      activeSnooze.providerInstanceId === boundProvider.instanceId
    ) {
      return undefined;
    }

    const window = {
      instanceId: boundProvider.instanceId,
      resetAt: boundProvider.rateLimitResetAt ?? "active",
    } as const;
    const dismissed = dismissedRateLimitWindows.get(subject.id);
    if (
      dismissed &&
      dismissed.instanceId === window.instanceId &&
      dismissed.resetAt === window.resetAt
    ) {
      return undefined;
    }

    const alternateProviders = providers
      .filter((p) => p.instanceId !== boundProvider.instanceId && p.status === "ready")
      .sort((a, b) => {
        const aSameDriver = a.providerId === boundProvider.providerId ? 0 : 1;
        const bSameDriver = b.providerId === boundProvider.providerId ? 0 : 1;
        if (aSameDriver !== bSameDriver) return aSameDriver - bSameDriver;
        return providerDisplayLabel(a).localeCompare(providerDisplayLabel(b));
      });

    const choices: Array<{
      readonly id: string;
      readonly label: string;
      readonly style: "accent" | "neutral";
      readonly action: "fork" | "wait";
      readonly targetProviderId?: string;
      readonly targetInstanceId?: string;
    }> = alternateProviders.map((alt) => {
      const altLabel = sanitizeDisplayLabel(providerDisplayLabel(alt), alt.instanceId);
      return {
        id: `fork:${alt.instanceId}`,
        label: sanitizeDisplayLabel(`Fork to ${altLabel}`, `Fork to ${alt.instanceId}`),
        style: "accent",
        action: "fork",
        targetProviderId: alt.providerId,
        targetInstanceId: alt.instanceId,
      };
    });
    choices.push({
      id: "wait",
      label: "Wait for reset",
      style: "neutral",
      action: "wait",
    });

    const resource = sanitizeDisplayLabel(
      providerDisplayLabel(boundProvider),
      boundProvider.instanceId,
    );
    const resetClause = boundProvider.rateLimitResetAt
      ? ` (resets at ${boundProvider.rateLimitResetAt})`
      : "";
    const promptText =
      alternateProviders.length > 0
        ? `Provider ${resource} is rate-limited${resetClause}. Wait for reset or fork this chat to an alternate account profile.`
        : `Provider ${resource} is rate-limited${resetClause}. Wait for reset or configure another account profile in Settings to fork.`;
    const requestId = `rate-limit:${boundProvider.instanceId}`;
    const turnId = subject.currentTurnId ?? subject.unreadOutcome?.turnId;

    return {
      window,
      request: sanitizeAttentionRequest(
        {
          id: requestId,
          requestId,
          kind: "remediation",
          ...(turnId !== undefined ? { turnId } : {}),
          live: true,
          summary: `Rate limit reached on ${resource}`,
          operation: "rate_limit",
          resource,
          scope: "provider",
          prompt: promptText,
          choices,
          ...(boundProvider.rateLimitResetAt !== undefined
            ? { rateLimitResetAt: boundProvider.rateLimitResetAt }
            : {}),
        },
        true,
      ),
    };
  };

  const buildSnapshot = (nextRevision: number): CompanionSnapshot => {
    const subjects = Array.from(records.values(), (entry) => {
      const snoozeRecord = snoozes.get(entry.subject.id);
      const subjectWithSnooze = snoozeRecord
        ? { ...entry.subject, snooze: toSubjectSnoozeSummary(snoozeRecord) }
        : entry.subject;
      const remediation = resolveRateLimitRemediation(subjectWithSnooze);
      if (!remediation) return subjectWithSnooze;
      if (subjectWithSnooze.attention.some((item) => item.requestId === remediation.request.requestId)) {
        return subjectWithSnooze;
      }
      return {
        ...subjectWithSnooze,
        attention: [...subjectWithSnooze.attention, remediation.request],
      };
    });
    const hasSettings =
      companionSettings.defaultProviderInstanceId !== undefined ||
      companionSettings.scratchCleanup !== undefined;
    return {
      schemaVersion: 1,
      revision: nextRevision,
      generatedAt: now().toISOString(),
      engine: engineStatus,
      aggregate: reduceAggregateStatus(subjects, engineStatus),
      subjects,
      ...(hasSettings ? { settings: companionSettings } : {}),
    };
  };

  let currentSnapshot = buildSnapshot(0);

  const atomicWriteJsonFile = (filePath: string, data: unknown, errorMsg: string) => {
    const temporaryFile = `${filePath}.${randomUUID()}.tmp`;
    try {
      FS.mkdirSync(Path.dirname(filePath), { recursive: true, mode: 0o700 });
      FS.writeFileSync(
        temporaryFile,
        JSON.stringify(data, null, 2),
        { mode: 0o600, flag: "wx" },
      );
      FS.renameSync(temporaryFile, filePath);
    } catch {
      emitLog("error", errorMsg);
    } finally {
      try {
        FS.unlinkSync(temporaryFile);
      } catch {
        /* Already renamed or not created. */
      }
    }
  };

  const persistSettings = () => {
    if (!options.settingsFile) return;
    let existing: Record<string, unknown> = {};
    try {
      const parsed = JSON.parse(FS.readFileSync(options.settingsFile, "utf8"));
      if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
        existing = parsed as Record<string, unknown>;
      }
    } catch {
      /* Missing or unreadable settings file; start fresh. */
    }
    const nextPayload: Record<string, unknown> = {
      ...existing,
      schemaVersion: 1,
    };
    if (companionSettings.defaultProviderInstanceId !== undefined) {
      nextPayload.defaultProviderInstanceId = companionSettings.defaultProviderInstanceId;
    } else {
      delete nextPayload.defaultProviderInstanceId;
    }
    if (companionSettings.scratchCleanup !== undefined) {
      nextPayload.scratchCleanup = companionSettings.scratchCleanup;
    } else {
      delete nextPayload.scratchCleanup;
    }
    if (lastLaunchConfig !== undefined) {
      nextPayload.lastLaunch = lastLaunchConfig;
    } else {
      delete nextPayload.lastLaunch;
    }
    atomicWriteJsonFile(
      options.settingsFile,
      nextPayload,
      "Could not persist companion settings",
    );
  };

  const persist = () => {
    if (!options.stateFile) return;
    atomicWriteJsonFile(
      options.stateFile,
      {
        schemaVersion: 1,
        revision,
        settings: companionSettings,
        ...(lastLaunchConfig !== undefined ? { lastLaunch: lastLaunchConfig } : {}),
        records: Array.from(records.values(), (record) => ({
          ...record,
          completedTurnIds: Array.from(record.completedTurnIds),
        })),
        snoozes: Array.from(snoozes.values()),
        sources: Array.from(sources, ([sourceId, source]) => ({
          sourceId,
          epoch: source.epoch,
          lastSequence: source.lastSequence,
        })),
      },
      "Could not persist companion checkpoint",
    );
  };

  const persistSnapshot = () => {
    if (!options.snapshotFile) return;
    atomicWriteJsonFile(
      options.snapshotFile,
      currentSnapshot,
      "Could not persist companion presentation snapshot",
    );
  };

  const publish = () => {
    revision += 1;
    currentSnapshot = buildSnapshot(revision);
    persist();
    persistSnapshot();
    for (const listener of listeners) {
      listener(currentSnapshot);
    }
  };

  const projectSubject = (
    sourceId: string,
    obs: SourceSubjectObservation,
    existing: StoredSubjectRecord | undefined,
  ): StoredSubjectRecord => {
    const id = formatSubjectKey(obs.key);
    const completedTurnIds = existing ? new Set(existing.completedTurnIds) : new Set<string>();

    const isHistoricalOnly = obs.coverage === "historical";
    const freshness: SubjectFreshness = isHistoricalOnly ? "unknown" : obs.freshness;
    let execution = isHistoricalOnly ? "unknown" : obs.execution;
    let currentTurnId = isHistoricalOnly ? undefined : obs.currentTurnId;
    let activityHint: SubjectActivityHint | undefined =
      isHistoricalOnly || execution !== "running" ? undefined : normalizeActivityHint(obs.activityHint);

    // Guard against delayed old-turn outcome clobbering an active newer turn
    if (
      existing?.subject.execution === "running" &&
      existing.subject.currentTurnId !== undefined &&
      obs.execution !== "running" &&
      obs.turnOutcome !== undefined &&
      obs.turnOutcome.turnId !== existing.subject.currentTurnId
    ) {
      execution = existing.subject.execution;
      currentTurnId = existing.subject.currentTurnId;
      activityHint = existing.subject.activityHint;
    }

    let unreadOutcome = existing?.subject.unreadOutcome;
    if (obs.turnOutcome !== undefined) {
      const outcomeTurnId = obs.turnOutcome.turnId;
      if (!completedTurnIds.has(outcomeTurnId)) {
        completedTurnIds.add(outcomeTurnId);
        unreadOutcome = {
          turnId: outcomeTurnId,
          result: obs.turnOutcome.result,
          unread: true,
        };
      }
    }

    const sanitizedAttention: ReadonlyArray<AttentionRequest> = obs.attention.map((item) =>
      sanitizeAttentionRequest(item, freshness === "current"),
    );

    const isSettled = obs.coverage === "managed" && obs.settled === true;
    const settledAt = isSettled ? obs.settledAt : undefined;

    const capabilities = normalizeCapabilities({
      coverage: obs.coverage,
      baseCapabilities: obs.capabilities,
      unreadOutcome,
      attention: sanitizedAttention,
      disconnected: freshness === "stale",
      execution,
      settled: isSettled,
    });

    const model = sanitizeOptionalIdentifier(obs.model);
    const subject: WatchedSubject = {
      schemaVersion: 1,
      id,
      key: obs.key,
      ...(obs.parent !== undefined ? { parent: obs.parent } : {}),
      kind: obs.key.kind,
      coverage: obs.coverage,
      freshness,
      execution,
      ...(isSettled ? { settled: true } : {}),
      ...(settledAt !== undefined ? { settledAt } : {}),
      ...(execution === "running" && activityHint !== undefined ? { activityHint } : {}),
      ...(currentTurnId !== undefined ? { currentTurnId } : {}),
      attention: sanitizedAttention,
      ...(unreadOutcome !== undefined ? { unreadOutcome } : {}),
      capabilities,
      title: sanitizeDisplayLabel(obs.title, "Untitled"),
      ...(model !== undefined ? { model } : {}),
      ...sanitizeThreadWorkspace(obs),
      ...(obs.observedAt !== undefined ? { observedAt: obs.observedAt } : {}),
    };

    return {
      sourceId,
      subject,
      completedTurnIds,
    };
  };

  const markSourceSubjectsStale = (sourceId: string) => {
    let changed = false;
    for (const [id, record] of records.entries()) {
      if (record.sourceId !== sourceId) continue;
      const prev = record.subject;
      const nextAttention = prev.attention.map((item) =>
        item.live ? { ...item, live: false } : item,
      );
      const nextFreshness: SubjectFreshness = prev.coverage === "historical" ? "unknown" : "stale";
      const nextCapabilities = normalizeSubjectCapabilities(prev, {
        attention: nextAttention,
        disconnected: true,
      });
      records.set(id, {
        ...record,
        subject: {
          ...prev,
          freshness: nextFreshness,
          attention: nextAttention,
          capabilities: nextCapabilities,
        },
      });
      changed = true;
    }
    return changed;
  };

  const resolveAttentionRequest = (subjectId: string, requestId: string) => {
    const latestRecord = records.get(subjectId);
    if (latestRecord) {
      const updatedAttention = latestRecord.subject.attention.map((req) =>
        req.requestId === requestId ? { ...req, live: false } : req,
      );
      const updatedCapabilities = normalizeSubjectCapabilities(latestRecord.subject, {
        attention: updatedAttention,
      });
      records.set(subjectId, {
        ...latestRecord,
        subject: {
          ...latestRecord.subject,
          attention: updatedAttention,
          capabilities: updatedCapabilities,
        },
      });
      publish();
    }
  };

  if (options.stateFile && FS.existsSync(options.stateFile)) {
    try {
      const saved = JSON.parse(FS.readFileSync(options.stateFile, "utf8")) as {
        schemaVersion: number;
        revision: number;
        settings?: unknown;
        lastLaunch?: unknown;
        records: Array<
          Omit<StoredSubjectRecord, "completedTurnIds"> & { completedTurnIds: string[] }
        >;
        snoozes?: unknown[];
        sources: Array<{ sourceId: string; epoch: number; lastSequence: number }>;
      };
      if (saved.schemaVersion !== 1 || !Number.isSafeInteger(saved.revision)) {
        throw new Error("Invalid companion checkpoint");
      }
      for (const record of saved.records) {
        records.set(formatSubjectKey(record.subject.key), {
          ...record,
          completedTurnIds: new Set(record.completedTurnIds),
        });
      }
      if (Array.isArray(saved.snoozes)) {
        for (const rawSnooze of saved.snoozes) {
          const restoredSnooze = normalizeStoredSnoozeRecord(rawSnooze);
          if (restoredSnooze) {
            snoozes.set(restoredSnooze.subjectId, restoredSnooze);
          }
        }
      }
      for (const source of saved.sources) {
        sources.set(source.sourceId, {
          epoch: source.epoch,
          lastSequence: source.lastSequence,
          disconnected: true,
          seenEventIds: new Set(),
        });
        markSourceSubjectsStale(source.sourceId);
      }
      if (saved.settings !== undefined) {
        companionSettings = normalizeCompanionSettings(saved.settings);
      }
      if (saved.lastLaunch !== undefined) {
        lastLaunchConfig = normalizeLastLaunchConfig(saved.lastLaunch);
      }
      revision = saved.revision;
      engineStatus = { ...engineStatus, connected: false };
      currentSnapshot = buildSnapshot(revision);
    } catch {
      records.clear();
      sources.clear();
      emitLog("warn", "Could not restore companion checkpoint");
    }
  }

  if (options.settingsFile && FS.existsSync(options.settingsFile)) {
    try {
      const savedSettings = JSON.parse(FS.readFileSync(options.settingsFile, "utf8")) as {
        schemaVersion?: unknown;
        lastLaunch?: unknown;
      };
      if (savedSettings.schemaVersion !== undefined && savedSettings.schemaVersion !== 1) {
        throw new Error("Invalid companion settings");
      }
      companionSettings = normalizeCompanionSettings(savedSettings);
      if (savedSettings.lastLaunch !== undefined) {
        lastLaunchConfig = normalizeLastLaunchConfig(savedSettings.lastLaunch);
      }
      currentSnapshot = buildSnapshot(revision);
    } catch {
      emitLog("warn", "Could not restore companion settings");
    }
  }

  const requireConnectedSubject = (
    subjectKey: SubjectKey,
    actionLabel: string,
  ): { readonly subjectId: string; readonly record: StoredSubjectRecord } => {
    const subjectId = formatSubjectKey(subjectKey);
    const record = records.get(subjectId);
    if (!record) {
      throw new CompanionCommandError(
        "subject_not_found",
        `Watched subject not found: ${subjectId}`,
      );
    }
    if (record.sourceId === "t3-engine" && !engineStatus.connected) {
      throw new CompanionCommandError(
        "engine_unavailable",
        `Cannot ${actionLabel} while the engine is disconnected.`,
      );
    }
    return { subjectId, record };
  };

  const resolveVerifiedWorkspaceDir = async (
    subjectKey: SubjectKey,
    actionLabel: string,
  ): Promise<{ readonly subjectId: string; readonly realWorkspaceDir: string }> => {
    const { subjectId, record } = requireConnectedSubject(subjectKey, actionLabel);
    const handlers = handlersBySource.get(record.sourceId);
    if (!handlers?.resolveWorkspaceDir) {
      throw new CompanionCommandError(
        "capability_unavailable",
        `Source adapter '${record.sourceId}' does not expose a workspace directory.`,
      );
    }
    const workspaceDir = await handlers.resolveWorkspaceDir(subjectKey);
    if (!workspaceDir) {
      throw new CompanionCommandError(
        "capability_unavailable",
        `Workspace directory is unavailable for subject ${subjectId}.`,
      );
    }
    let realWorkspaceDir: string;
    try {
      realWorkspaceDir = FS.realpathSync(workspaceDir);
      if (!FS.statSync(realWorkspaceDir).isDirectory()) {
        throw new Error("not_directory");
      }
    } catch {
      throw new CompanionCommandError(
        "capability_unavailable",
        `Workspace directory does not exist for subject ${subjectId}.`,
      );
    }
    return { subjectId, realWorkspaceDir };
  };

  persistSnapshot();

  const searchHistoricalThreadsImpl = (
    input: SearchHistoricalThreadsInput = {},
  ): HistoricalThreadsResult => {
    const query = typeof input.query === "string" ? input.query.trim() : "";
    const loweredQuery = query.toLowerCase();
    let limit = 20;
    try {
      limit = normalizeHistoricalLimit(input.limit) ?? 20;
    } catch {
      limit = 20;
    }

    const candidates: Array<{ summary: HistoricalThreadSummary; sortTime: number }> = [];
    for (const record of records.values()) {
      const subject = record.subject;
      if (subject.coverage !== "historical" && subject.settled !== true) continue;
      if (loweredQuery.length > 0) {
        const titleMatch = subject.title.toLowerCase().includes(loweredQuery);
        const workspaceMatch = (subject.workspaceLabel ?? "").toLowerCase().includes(loweredQuery);
        if (!titleMatch && !workspaceMatch) continue;
      }
      const sortTimestamp = subject.settledAt ?? subject.observedAt;
      const parsedTime = sortTimestamp ? Date.parse(sortTimestamp) : NaN;
      const sortTime = Number.isFinite(parsedTime) ? parsedTime : 0;
      const summary: HistoricalThreadSummary = {
        id: subject.id,
        key: subject.key,
        title: sanitizeDisplayLabel(subject.title, "Untitled"),
        ...sanitizeThreadWorkspace(subject),
        providerId: subject.key.providerId,
        providerInstanceId: subject.key.providerInstanceId,
        ...(subject.model !== undefined ? { model: subject.model } : {}),
        ...(subject.observedAt !== undefined ? { observedAt: subject.observedAt } : {}),
        canResume:
          subject.capabilities.includes("resume") || subject.capabilities.includes("unsettle"),
      };
      candidates.push({ summary, sortTime });
    }

    candidates.sort((a, b) => {
      if (b.sortTime !== a.sortTime) return b.sortTime - a.sortTime;
      const titleCmp = a.summary.title.localeCompare(b.summary.title);
      if (titleCmp !== 0) return titleCmp;
      return a.summary.id.localeCompare(b.summary.id);
    });

    return {
      threads: candidates.slice(0, limit).map((c) => c.summary),
      total: candidates.length,
      query,
    };
  };

  return {
    getSnapshot() {
      return currentSnapshot;
    },

    getSettings() {
      return companionSettings;
    },

    getLastLaunchConfig() {
      return lastLaunchConfig;
    },

    getScratchWorkspaceDir,

    getSnoozeDraft(subjectKey: SubjectKey): SnoozeDraftResult | undefined {
      const subjectId = formatSubjectKey(subjectKey);
      const record = snoozes.get(subjectId);
      if (!record) return undefined;
      return {
        subjectId,
        draft: record.draft,
        snooze: toSubjectSnoozeSummary(record),
      };
    },

    searchHistoricalThreads(input) {
      return searchHistoricalThreadsImpl(input);
    },

    getNewThreadContext(input): NewThreadContext {
      const historical = searchHistoricalThreadsImpl(input);
      const sanitizedLastLaunch = lastLaunchConfig
        ? normalizeLastLaunchConfig(lastLaunchConfig)
        : undefined;
      return {
        ...(sanitizedLastLaunch !== undefined
          ? { lastLaunch: sanitizedLastLaunch }
          : {}),
        ...(companionSettings.defaultProviderInstanceId !== undefined
          ? { defaultProviderInstanceId: companionSettings.defaultProviderInstanceId }
          : {}),
        scratchWorkspaceDir: redactSecrets(getScratchWorkspaceDir()),
        historicalThreads: historical.threads,
      };
    },

    subscribe(listener) {
      listeners.add(listener);
      return () => {
        listeners.delete(listener);
      };
    },

    registerSourceHandlers(sourceId, handlers) {
      handlersBySource.set(sourceId, handlers);
      if (handlers.recheckProvider && engineStatus.connected) {
        recheckActiveSnoozes();
      }
      if (handlers.prompt && engineStatus.connected) {
        tryDispatchReadyAutoSends();
      }
      return () => {
        if (handlersBySource.get(sourceId) === handlers) {
          handlersBySource.delete(sourceId);
        }
      };
    },

    setEngineStatus(status, statusOptions?: EngineStatusUpdateOptions) {
      const wasConnected = engineStatus.connected;
      const providerStatusSource = statusOptions?.providerStatusSource ?? "confirmed";
      const diagnostic =
        status.diagnostic !== undefined
          ? sanitizeOptionalLabel(status.diagnostic)
          : engineStatus.diagnostic;
      const endpoint =
        status.endpoint !== undefined
          ? sanitizeEndpointUrl(status.endpoint)
          : engineStatus.endpoint;
      engineStatus = {
        mode: status.mode ?? engineStatus.mode,
        connected: status.connected ?? engineStatus.connected,
        ...(endpoint !== undefined ? { endpoint } : {}),
        ...(status.environmentId !== undefined
          ? { environmentId: status.environmentId }
          : engineStatus.environmentId !== undefined
            ? { environmentId: engineStatus.environmentId }
            : {}),
        ...(diagnostic !== undefined ? { diagnostic } : {}),
        ...(status.providers !== undefined
          ? {
              providers: status.providers.map((p) => {
                const enabled = isProviderEnabled(p);
                const identity = { instanceId: p.instanceId ?? p.providerId, enabled };
                if (enabled) return { ...p, ...identity };
                const { message, rateLimitResetAt, ...quiet } = p;
                return { ...quiet, ...identity, status: "disabled" as const };
              }),
            }
          : engineStatus.providers !== undefined
            ? { providers: engineStatus.providers }
            : {}),
      };
      if (status.providers !== undefined && engineStatus.providers !== undefined) {
        const providers = engineStatus.providers;
        if (providers.length > 0) {
          const enabled = providers.filter(isProviderEnabled);
          const currentDefault = companionSettings.defaultProviderInstanceId;
          const currentProvider = currentDefault
            ? providers.find((p) => p.instanceId === currentDefault)
            : undefined;

          if (currentDefault && currentProvider && isProviderEnabled(currentProvider)) {
            hadZeroEnabledProviders = false;
          } else if (enabled.length === 0) {
            hadZeroEnabledProviders = true;
            if (currentDefault !== undefined) {
              companionSettings = normalizeCompanionSettings({
                ...companionSettings,
                defaultProviderInstanceId: undefined,
              });
              persistSettings();
            }
          } else {
            const shouldReplaceDisabled =
              currentDefault !== undefined &&
              currentProvider !== undefined &&
              !isProviderEnabled(currentProvider);
            const shouldRecoverFromZero =
              currentDefault === undefined && hadZeroEnabledProviders;
            hadZeroEnabledProviders = false;
            if (shouldReplaceDisabled || shouldRecoverFromZero) {
              const replacement = enabled.find((p) => p.status === "ready") ?? enabled[0];
              if (replacement && replacement.instanceId !== currentDefault) {
                companionSettings = normalizeCompanionSettings({
                  ...companionSettings,
                  defaultProviderInstanceId: replacement.instanceId,
                });
                persistSettings();
              }
            }
          }
        }
      }
      if (status.providers !== undefined && dismissedRateLimitWindows.size > 0) {
        const activeRateLimitedInstances = new Set(
          (engineStatus.providers ?? [])
            .filter((p) => p.status === "rate_limited")
            .map((p) => p.instanceId),
        );
        for (const [subjectId, dismissed] of dismissedRateLimitWindows.entries()) {
          if (!activeRateLimitedInstances.has(dismissed.instanceId)) {
            dismissedRateLimitWindows.delete(subjectId);
          }
        }
      }

      if (!engineStatus.connected) {
        confirmedReadyInstances.clear();
      } else if (status.providers !== undefined && engineStatus.providers) {
        if (providerStatusSource === "confirmed") {
          confirmedReadyInstances.clear();
          for (const provider of engineStatus.providers) {
            if (isProviderEnabled(provider) && provider.status === "ready") {
              confirmedReadyInstances.add(provider.instanceId);
            }
          }
        } else {
          for (const provider of engineStatus.providers) {
            if (!isProviderEnabled(provider) || provider.status !== "ready") {
              confirmedReadyInstances.delete(provider.instanceId);
            }
          }
        }
      }

      const pendingNotifications: CompanionReminderNotification[] = [];
      if (
        providerStatusSource === "confirmed" &&
        status.providers !== undefined &&
        engineStatus.connected &&
        engineStatus.providers &&
        snoozes.size > 0
      ) {
        const nowIso = now().toISOString();
        for (const [subjectId, record] of snoozes.entries()) {
          if (record.status !== "active") continue;
          const provider = engineStatus.providers.find(
            (p) => p.instanceId === record.providerInstanceId,
          );
          if (!provider) continue;
          if (!isProviderEnabled(provider) || provider.status === "disabled") {
            deactivateSnoozeIfActive(subjectId, "provider_disabled");
            continue;
          }
          if (provider.status === "rate_limited") {
            if (provider.rateLimitResetAt !== record.rateLimitResetAt) {
              const { rateLimitResetAt: _oldReset, ...rest } = record;
              snoozes.set(subjectId, {
                ...rest,
                ...(provider.rateLimitResetAt !== undefined
                  ? { rateLimitResetAt: provider.rateLimitResetAt }
                  : {}),
                updatedAt: nowIso,
              });
            }
            continue;
          }
          if (isProviderEnabled(provider) && provider.status === "ready") {
            if (record.mode === "remind") {
              const { rateLimitResetAt: _oldReset, ...rest } = record;
              snoozes.set(subjectId, {
                ...rest,
                status: "notified",
                notifiedAt: nowIso,
                updatedAt: nowIso,
              });
              const subjectRecord = records.get(subjectId);
              pendingNotifications.push({
                id: record.id,
                kind: "snooze_recovered",
                subjectId,
                subjectKey: record.subjectKey,
                providerInstanceId: record.providerInstanceId,
                providerLabel: sanitizeDisplayLabel(
                  providerDisplayLabel(provider),
                  record.providerInstanceId,
                ),
                title: sanitizeDisplayLabel(
                  subjectRecord?.subject.title ?? "Session",
                  "Session",
                ),
                notifiedAt: nowIso,
              });
            }
          }
        }
      }

      scheduleSnoozeRechecks();
      publish();
      tryDispatchReadyAutoSends();

      for (const notification of pendingNotifications) {
        emitLog("info", "Snooze recovery reminder triggered", {
          subjectId: notification.subjectId,
          snoozeId: notification.id,
          providerInstanceId: notification.providerInstanceId,
        });
        options.onNotification?.(notification);
      }

      if (!wasConnected && engineStatus.connected) {
        recheckActiveSnoozes();
      }
    },

    ingestSourceSnapshot(input: SourceSnapshotInput) {
      const existingSource = sources.get(input.sourceId);
      if (
        existingSource &&
        (input.epoch < existingSource.epoch ||
          (input.epoch === existingSource.epoch && input.sequence < existingSource.lastSequence))
      ) {
        emitLog("warn", "Rejected obsolete source snapshot epoch", {
          sourceId: input.sourceId,
          epoch: input.epoch,
          currentEpoch: existingSource.epoch,
        });
        return;
      }

      sources.set(input.sourceId, {
        epoch: input.epoch,
        lastSequence: input.sequence,
        seenEventIds: new Set(),
        disconnected: false,
      });

      const incomingIds = new Set<string>();
      for (const obs of input.subjects) {
        const id = formatSubjectKey(obs.key);
        incomingIds.add(id);
        const existing = records.get(id);
        records.set(id, projectSubject(input.sourceId, obs, existing));
        deactivateSnoozeIfObservationChanged(id, obs);
      }

      for (const [id, record] of records.entries()) {
        if (record.sourceId === input.sourceId && !incomingIds.has(id)) {
          records.delete(id);
          deactivateSnoozeIfActive(id, "thread_changed");
        }
      }

      publish();
      tryDispatchReadyAutoSends();
    },

    ingestSourceEvent(input: SourceEventInput) {
      const sourceState = sources.get(input.sourceId);
      if (!sourceState) {
        sources.set(input.sourceId, {
          epoch: input.epoch,
          lastSequence: 0,
          seenEventIds: new Set(),
          disconnected: false,
        });
      }
      const activeSource = sources.get(input.sourceId)!;
      if (input.epoch < activeSource.epoch) {
        emitLog("warn", "Rejected obsolete source event epoch", {
          sourceId: input.sourceId,
          epoch: input.epoch,
          currentEpoch: activeSource.epoch,
        });
        return;
      }
      if (input.epoch > activeSource.epoch) {
        // Epoch jumped without a snapshot -> mark source stale until reconciled by snapshot
        activeSource.disconnected = true;
        activeSource.epoch = input.epoch;
        activeSource.lastSequence = input.sequence;
        activeSource.seenEventIds.clear();
        markSourceSubjectsStale(input.sourceId);
        publish();
        return;
      }
      if (activeSource.disconnected) return;
      if (activeSource.seenEventIds.has(input.eventId)) {
        return;
      }
      if (activeSource.lastSequence > 0 && input.sequence > activeSource.lastSequence + 1) {
        emitLog("warn", "Detected sequence gap in source stream; marking stale", {
          sourceId: input.sourceId,
          expectedSequence: activeSource.lastSequence + 1,
          receivedSequence: input.sequence,
        });
        activeSource.disconnected = true;
        activeSource.lastSequence = input.sequence;
        activeSource.seenEventIds.add(input.eventId);
        markSourceSubjectsStale(input.sourceId);
        publish();
        return;
      }
      if (input.sequence <= activeSource.lastSequence && activeSource.lastSequence > 0) {
        // Out-of-order older sequence ignored
        activeSource.seenEventIds.add(input.eventId);
        return;
      }

      activeSource.lastSequence = input.sequence;
      activeSource.seenEventIds.add(input.eventId);

      if (input.kind === "subject.remove") {
        const id = formatSubjectKey(input.subjectKey);
        const removed = records.delete(id);
        const deactivated = deactivateSnoozeIfActive(id, "thread_changed") !== undefined;
        if (removed || deactivated) {
          publish();
        }
        return;
      }

      const id = formatSubjectKey(input.subject.key);
      const existing = records.get(id);
      records.set(id, projectSubject(input.sourceId, input.subject, existing));
      deactivateSnoozeIfObservationChanged(id, input.subject);
      publish();
      tryDispatchReadyAutoSends();
    },

    markSourceDisconnected(sourceId, disconnectOptions) {
      const sourceState = sources.get(sourceId);
      if (sourceState) {
        sourceState.disconnected = true;
      }
      const changed = markSourceSubjectsStale(sourceId);
      if (sourceId === "t3-engine") {
        confirmedReadyInstances.clear();
        const diagnostic = sanitizeOptionalLabel(disconnectOptions?.diagnostic);
        engineStatus = {
          ...engineStatus,
          connected: false,
          ...(diagnostic !== undefined ? { diagnostic } : {}),
        };
        publish();
        return;
      }
      if (changed) {
        publish();
      }
    },

    async dispatch(command: CompanionCommand): Promise<CompanionCommandResult> {
      const requireEngineHandler = <K extends keyof SubjectSourceCommandHandlers>(
        method: K,
        disconnectedMessage: string,
        unsupportedMessage: string,
      ): NonNullable<SubjectSourceCommandHandlers[K]> => {
        if (!engineStatus.connected) {
          throw new CompanionCommandError("engine_unavailable", disconnectedMessage);
        }
        const handlers = handlersBySource.get("t3-engine");
        const handler = handlers?.[method];
        if (!handler) {
          throw new CompanionCommandError("capability_unavailable", unsupportedMessage);
        }
        return handler as NonNullable<SubjectSourceCommandHandlers[K]>;
      };

      const rejectDisabledInstance = (instanceId: string) => {
        if (engineStatus.providers?.some((p) => p.instanceId === instanceId && !isProviderEnabled(p))) {
          throw new CompanionCommandError("capability_unavailable", "Choose an enabled provider.");
        }
      };

      if (command.type === "setDefaultProviderInstance") {
        const rawId = command.providerInstanceId;
        if (typeof rawId === "string" && rawId.length > 0 && rawId.trim().length === 0) {
          throw new CompanionCommandError(
            "identity_mismatch",
            "Preferred default providerInstanceId cannot be whitespace.",
          );
        }
        const trimmed = typeof rawId === "string" ? rawId.trim() : "";
        if (trimmed) {
          rejectDisabledInstance(trimmed);
        }
        companionSettings = normalizeCompanionSettings({
          ...companionSettings,
          defaultProviderInstanceId: trimmed || undefined,
        });
        persistSettings();
        publish();
        return {
          type: "default_provider_instance_updated",
          ...(trimmed ? { providerInstanceId: trimmed } : {}),
        };
      }

      if (command.type === "setScratchCleanup") {
        if (command.retention !== undefined && !isScratchCleanupPolicy(command.retention)) {
          throw new CompanionCommandError(
            "identity_mismatch",
            "Scratch cleanup retention must be never, 7, 30, 60, or 90 days.",
          );
        }
        if (command.deleteNonEmpty !== undefined && typeof command.deleteNonEmpty !== "boolean") {
          throw new CompanionCommandError(
            "identity_mismatch",
            "deleteNonEmpty must be a boolean.",
          );
        }
        const currentCleanup =
          companionSettings.scratchCleanup ?? { ...DEFAULT_SCRATCH_CLEANUP_SETTINGS };
        const nextCleanup = normalizeScratchCleanupSettings({
          retention: command.retention ?? currentCleanup.retention,
          deleteNonEmpty: command.deleteNonEmpty ?? currentCleanup.deleteNonEmpty,
        });
        companionSettings = normalizeCompanionSettings({
          ...companionSettings,
          scratchCleanup: nextCleanup,
        });
        persistSettings();
        publish();
        if (nextCleanup.retention !== "never") {
          const cleanupHandler = handlersBySource.get("t3-engine")?.runScratchCleanup;
          if (cleanupHandler) {
            void cleanupHandler(nextCleanup).catch(() => {
              emitLog("warn", "Background Scratch cleanup sweep failed after policy update");
            });
          }
        }
        return {
          type: "scratch_cleanup_updated",
          scratchCleanup: nextCleanup,
        };
      }

      if (command.type === "runScratchCleanup") {
        const cleanupHandler = requireEngineHandler(
          "runScratchCleanup",
          "Cannot run Scratch cleanup while the engine is disconnected.",
          "No connected engine handler supports Scratch cleanup.",
        );
        const activePolicy =
          companionSettings.scratchCleanup ?? { ...DEFAULT_SCRATCH_CLEANUP_SETTINGS };
        const summary = await cleanupHandler(activePolicy);
        return {
          type: "scratch_cleanup_completed",
          summary,
        };
      }

      const selectPreferredOrHealthyInstance = (
        candidates: ReadonlyArray<{ readonly instanceId: string; readonly providerId: string; readonly status: string }>,
        defaultId: string | undefined,
      ) => {
        const defaultEntry = defaultId
          ? candidates.find((p) => p.instanceId === defaultId)
          : undefined;
        if (defaultEntry && defaultEntry.status === "ready") {
          return defaultEntry;
        }
        return candidates.find((p) => p.status === "ready");
      };

      const resolveStartTarget = (
        startCmd: Extract<SubjectCommand, { readonly type: "start" }>,
      ): { readonly providerId: string; readonly providerInstanceId?: string } => {
        const allProviders = engineStatus.providers ?? [];
        const providers = allProviders.filter(isProviderEnabled);
        const requestedProviderId =
          typeof startCmd.providerId === "string" ? startCmd.providerId.trim() : "";
        const requestedInstanceId =
          typeof startCmd.providerInstanceId === "string"
            ? startCmd.providerInstanceId.trim()
            : "";

        if (startCmd.providerInstanceId !== undefined && requestedInstanceId.length === 0) {
          throw new CompanionCommandError(
            "identity_mismatch",
            "providerInstanceId cannot be empty.",
          );
        }

        if (requestedInstanceId) {
          rejectDisabledInstance(requestedInstanceId);
        } else if ((allProviders.length > 0 && providers.length === 0) ||
            (requestedProviderId &&
              allProviders.some((p) => p.providerId === requestedProviderId) &&
              !providers.some((p) => p.providerId === requestedProviderId))) {
          throw new CompanionCommandError("capability_unavailable", "Choose an enabled provider.");
        }

        if (requestedInstanceId) {
          const matched = providers.find((p) => p.instanceId === requestedInstanceId);
          if (requestedProviderId && matched && matched.providerId !== requestedProviderId) {
            throw new CompanionCommandError(
              "identity_mismatch",
              `Provider instance "${requestedInstanceId}" belongs to "${matched.providerId}", not "${requestedProviderId}".`,
            );
          }
          return {
            providerId:
              requestedProviderId ||
              matched?.providerId ||
              inferProviderId(requestedInstanceId),
            providerInstanceId: requestedInstanceId,
          };
        }

        const defaultId = companionSettings.defaultProviderInstanceId;

        if (requestedProviderId) {
          const matchingProviders = providers.filter((p) => p.providerId === requestedProviderId);
          const selected = selectPreferredOrHealthyInstance(matchingProviders, defaultId);
          if (selected) {
            return { providerId: requestedProviderId, providerInstanceId: selected.instanceId };
          }
          if (matchingProviders.length > 0) {
            throw new CompanionCommandError(
              "capability_unavailable",
              "No ready provider account available. Open Settings to finish setup.",
            );
          }
          return { providerId: requestedProviderId };
        }

        const selected = selectPreferredOrHealthyInstance(providers, defaultId);
        if (selected) {
          return {
            providerId: selected.providerId,
            providerInstanceId: selected.instanceId,
          };
        }

        if (defaultId && providers.length === 0) {
          return {
            providerId: inferProviderId(defaultId),
            providerInstanceId: defaultId,
          };
        }

        if (providers.length > 0) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "No ready provider account available. Open Settings to finish setup.",
          );
        }

        return {
          providerId: "codex",
        };
      };

      if (command.type === "start") {
        const handler = requireEngineHandler(
          "start",
          "Cannot start a managed thread while the engine is disconnected.",
          "No connected engine handler supports starting threads.",
        );
        const startMode = command.mode ?? "custom";
        const lastLaunch = lastLaunchConfig;

        const explicitCwd = command.cwd?.trim();
        const workspaceId = command.workspaceId ||
          (startMode === "same-as-last" && !explicitCwd ? lastLaunch?.workspaceId : undefined);
        // The folder can change between the drawer check and daemon dispatch.
        let effectiveCwd = startMode !== "blank" && workspaceId
          ? savedWorkspacePath(options.settingsFile, workspaceId)
          : undefined;
        let effectiveProviderId = command.providerId;
        let effectiveProviderInstanceId = command.providerInstanceId;
        let effectiveModel = command.model?.trim() || undefined;
        let effectiveRuntimeMode = command.runtimeMode;

        if (startMode === "blank" && !command.prompt.trim()) {
          throw new CompanionCommandError("capability_unavailable", "Blank thread requires prompt text.");
        }
        if (startMode !== "custom") {
          if (startMode === "same-as-last") {
            effectiveCwd ??= explicitCwd || lastLaunch?.cwd;
            if (!effectiveCwd) {
              throw new CompanionCommandError(
                "capability_unavailable",
                "No previous thread launch configuration exists; specify a workspace directory or use blank mode.",
              );
            }
          }

          const explicitProvider =
            typeof command.providerId === "string" && command.providerId.trim().length > 0;
          const explicitInstance =
            typeof command.providerInstanceId === "string" &&
            command.providerInstanceId.trim().length > 0;

          const skipDisabledLastInstance =
            startMode === "blank" &&
            Boolean(
              lastLaunch?.providerInstanceId &&
                engineStatus.providers?.some(
                  (p) => p.instanceId === lastLaunch.providerInstanceId && !isProviderEnabled(p),
                ),
            );
          if (!explicitProvider && !explicitInstance && lastLaunch && !skipDisabledLastInstance) {
            effectiveProviderId = lastLaunch.providerId;
            if (lastLaunch.providerInstanceId !== undefined) {
              effectiveProviderInstanceId = lastLaunch.providerInstanceId;
            }
          }

          if (startMode === "same-as-last" && effectiveRuntimeMode === undefined && lastLaunch?.runtimeMode) {
            effectiveRuntimeMode = lastLaunch.runtimeMode;
          }
        } else {
          effectiveCwd ??= explicitCwd;
          if (!effectiveCwd) {
            throw new CompanionCommandError(
              "capability_unavailable",
              "Workspace directory (cwd) is required to start a custom thread.",
            );
          }
        }

        const resolvedTarget = resolveStartTarget({
          ...command,
          ...(effectiveProviderId !== undefined ? { providerId: effectiveProviderId } : {}),
          ...(effectiveProviderInstanceId !== undefined
            ? { providerInstanceId: effectiveProviderInstanceId }
            : {}),
        });

        const sameProviderAsLast =
          startMode !== "custom" &&
          lastLaunch !== undefined &&
          resolvedTarget.providerId === lastLaunch.providerId &&
          (lastLaunch.providerInstanceId === undefined ||
            (resolvedTarget.providerInstanceId ?? resolvedTarget.providerId) === lastLaunch.providerInstanceId);

        if (command.model === undefined && sameProviderAsLast && lastLaunch?.model) {
          effectiveModel = lastLaunch.model;
        }

        const {
          providerInstanceId: _omittedInstanceId,
          cwd: _omittedCwd,
          workspaceId: _omittedWorkspaceId,
          model: _omittedModel,
          runtimeMode: _omittedRuntimeMode,
          mode: _omittedMode,
          ...baseStartCommand
        } = command;
        const resolvedCommand = {
          ...baseStartCommand,
          ...(command.mode !== undefined ? { mode: command.mode } : {}),
          ...(effectiveCwd ? { cwd: effectiveCwd } : {}),
          ...(command.thinking === undefined && sameProviderAsLast && effectiveModel === lastLaunch?.model && lastLaunch?.thinking
            ? { thinking: lastLaunch.thinking } : {}),
          providerId: resolvedTarget.providerId,
          ...(resolvedTarget.providerInstanceId !== undefined
            ? { providerInstanceId: resolvedTarget.providerInstanceId }
            : {}),
          ...(effectiveModel !== undefined ? { model: effectiveModel } : {}),
          ...(effectiveRuntimeMode !== undefined ? { runtimeMode: effectiveRuntimeMode } : {}),
        };
        emitLog("info", "Starting managed thread", {
          mode: startMode,
          providerId: resolvedCommand.providerId,
          ...(resolvedCommand.providerInstanceId !== undefined
            ? { providerInstanceId: resolvedCommand.providerInstanceId }
            : {}),
          cwd: resolvedCommand.cwd,
          prompt: resolvedCommand.prompt,
        });
        const startResult = await handler(resolvedCommand);
        const subjectKey = "subjectKey" in startResult ? startResult.subjectKey : startResult;
        const returnedModel = "subjectKey" in startResult ? startResult.model : undefined;
        const returnedProjectTitle =
          "subjectKey" in startResult ? startResult.projectTitle : undefined;

        // Scratch changes the selection, but never becomes the next real workspace.
        const cwd = effectiveCwd ?? lastLaunchConfig?.cwd;
        const workspaceRuntimeMode = effectiveCwd ? effectiveRuntimeMode : lastLaunchConfig?.runtimeMode;
        lastLaunchConfig = normalizeLastLaunchConfig({
          cwd,
          workspaceId: effectiveCwd ? workspaceId : lastLaunchConfig?.workspaceId,
          projectTitle: effectiveCwd
            ? returnedProjectTitle ?? (Path.basename(effectiveCwd) || "workspace")
            : lastLaunchConfig?.projectTitle,
          providerId: subjectKey.providerId || resolvedTarget.providerId,
          providerInstanceId: subjectKey.providerInstanceId,
          model: returnedModel ?? effectiveModel,
          thinking: resolvedCommand.thinking,
          runtimeMode: workspaceRuntimeMode,
          updatedAt: now().toISOString(),
        });
        persistSettings();
        persist();

        return { type: "started", subjectKey };
      }

      const toProviderTarget = (
        target: ProviderTarget,
        fallbackInstanceId?: string,
      ): ProviderTarget => {
        const instanceId = target.instanceId ?? fallbackInstanceId;
        return {
          providerId: target.providerId,
          ...(instanceId ? { instanceId } : {}),
        };
      };

      if (command.type === "configureProvider") {
        const handler = requireEngineHandler(
          "configureProvider",
          "Cannot configure provider while the engine is disconnected.",
          "No connected engine handler supports configuring providers.",
        );
        const result = await handler(command);
        return {
          type: "provider_configured",
          ...toProviderTarget(command, result.instanceId),
          setupMode: result.setupMode,
        };
      }

      if (command.type === "mutateProviderInstance") {
        const handler = requireEngineHandler(
          "mutateProviderInstance",
          "Cannot mutate provider instance while the engine is disconnected.",
          "No connected engine handler supports mutating provider instances.",
        );
        const trimmedInstanceId = command.instanceId.trim();
        if (!trimmedInstanceId) {
          throw new CompanionCommandError(
            "identity_mismatch",
            "Provider instanceId cannot be empty.",
          );
        }
        if (command.operation !== "remove") {
          if (!command.providerId.trim()) {
            throw new CompanionCommandError(
              "identity_mismatch",
              "Provider driver (providerId) cannot be empty.",
            );
          }
          if (command.environment) {
            for (const entry of command.environment) {
              if (!entry || typeof entry.name !== "string" || !entry.name.trim()) {
                throw new CompanionCommandError(
                  "identity_mismatch",
                  "Provider instance environment variable name cannot be empty.",
                );
              }
            }
          }
        }
        emitLog("info", "Mutating provider instance", {
          operation: command.operation,
          instanceId: trimmedInstanceId,
          ...(command.operation !== "remove" ? { providerId: command.providerId.trim() } : {}),
        });
        const { type: _commandType, ...mutationInput } = command;
        const result = await handler(mutationInput);
        if (
          result.operation === "remove" &&
          companionSettings.defaultProviderInstanceId === result.instanceId
        ) {
          companionSettings = normalizeCompanionSettings({
            ...companionSettings,
            defaultProviderInstanceId: undefined,
          });
          persistSettings();
          publish();
        }
        return {
          type: "provider_instance_mutated",
          operation: result.operation,
          ...(result.providerId ? { providerId: result.providerId } : {}),
          instanceId: result.instanceId,
        };
      }

      if (command.type === "authStart") {
        const handler = requireEngineHandler(
          "authStart",
          "Cannot start authentication while the engine is disconnected.",
          "No connected engine handler supports provider authentication.",
        );
        const result = await handler(command);
        return {
          type: "auth_started",
          ...toProviderTarget(command, result.instanceId),
          ...(result.authUrl !== undefined ? { authUrl: result.authUrl } : {}),
        };
      }

      if (command.type === "authCancel") {
        const handler = requireEngineHandler(
          "authCancel",
          "Cannot cancel authentication while the engine is disconnected.",
          "No connected engine handler supports cancelling provider authentication.",
        );
        await handler(command);
        return {
          type: "auth_cancelled",
          ...toProviderTarget(command),
        };
      }

      if (command.type === "authLogout") {
        const handler = requireEngineHandler(
          "authLogout",
          "Cannot logout provider while the engine is disconnected.",
          "No connected engine handler supports provider logout.",
        );
        await handler(command);
        return {
          type: "auth_logged_out",
          ...toProviderTarget(command),
        };
      }

      const subjectId = formatSubjectKey(command.subjectKey);
      const record = records.get(subjectId);
      if (!record) {
        throw new CompanionCommandError(
          "subject_not_found",
          `Watched subject not found: ${subjectId}`,
        );
      }

      const { subject, sourceId } = record;

      if (command.type === "acknowledge") {
        if (!subject.capabilities.includes("acknowledge") || !subject.unreadOutcome?.unread) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "Subject has no unread outcome to acknowledge.",
          );
        }
        const nextUnreadOutcome: UnreadOutcome = {
          ...subject.unreadOutcome,
          unread: false,
        };
        const nextCapabilities = normalizeSubjectCapabilities(subject, {
          unreadOutcome: nextUnreadOutcome,
        });
        records.set(subjectId, {
          ...record,
          subject: {
            ...subject,
            unreadOutcome: nextUnreadOutcome,
            capabilities: nextCapabilities,
          },
        });
        publish();
        return { type: "acknowledged", subjectId };
      }

      if (command.type === "approve") {
        if (subject.coverage === "observed") {
          throw new CompanionCommandError(
            "ownership_rejected",
            "Cannot approve requests on an externally observed subject without lifecycle ownership.",
          );
        }
        findAndValidateAttentionRequest(
          subject,
          command.requestId,
          command.turnId,
          "approval",
        );
        if (!subject.capabilities.includes("approve")) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "Subject cannot accept approval responses in its current state.",
          );
        }
        const handlers = handlersBySource.get(sourceId);
        if (!handlers?.approve) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "Source adapter does not support approval responses.",
          );
        }
        emitLog("info", "Routing approval decision", {
          subjectId,
          requestId: command.requestId,
          turnId: command.turnId,
          decision: command.decision,
        });
        await handlers.approve(command);
        resolveAttentionRequest(subjectId, command.requestId);
        return { type: "approved", subjectId, requestId: command.requestId };
      }

      if (command.type === "answer") {
        if (subject.coverage === "observed") {
          throw new CompanionCommandError(
            "ownership_rejected",
            "Cannot answer questions on an externally observed subject without lifecycle ownership.",
          );
        }
        const matchingRequest = findAndValidateAttentionRequest(
          subject,
          command.requestId,
          command.turnId,
          "answer",
        );
        if (!subject.capabilities.includes("answer")) {
          throw new CompanionCommandError(
            "capability_unavailable",
            `Subject ${subjectId} does not support answering questions in its current state.`,
          );
        }
        const handlers = handlersBySource.get(sourceId);
        if (!handlers?.answer) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "Source adapter does not support answering questions.",
          );
        }
        emitLog("info", "Routing question answer", {
          subjectId,
          requestId: command.requestId,
          turnId: command.turnId,
        });

        const effectiveQuestionId =
          command.questionId ?? matchingRequest.questionId;
        const normalizedAnswers = normalizeAnswerMap(
          command.text,
          effectiveQuestionId,
          command.answers,
        );

        await handlers.answer({
          ...command,
          answers: normalizedAnswers,
        });

        resolveAttentionRequest(subjectId, command.requestId);
        return {
          type: "answered",
          subjectId,
          requestId: command.requestId,
          turnId: command.turnId,
          answers: normalizedAnswers,
        };
      }

      const requireManagedHandler = <K extends "prompt" | "stop" | "resume" | "settle" | "unsettle">(
        capability: K,
        messages: { observed: string; missingCap: string; missingHandler: string },
      ) => {
        if (subject.coverage === "observed") {
          throw new CompanionCommandError("ownership_rejected", messages.observed);
        }
        if (!subject.capabilities.includes(capability)) {
          throw new CompanionCommandError("capability_unavailable", messages.missingCap);
        }
        const handler = handlersBySource.get(sourceId)?.[capability];
        if (!handler) {
          throw new CompanionCommandError("capability_unavailable", messages.missingHandler);
        }
        return handler;
      };

      if (command.type === "prompt") {
        const promptHandler = requireManagedHandler("prompt", {
          observed: "Cannot send prompts to an externally observed subject without lifecycle ownership.",
          missingCap: "Subject does not currently accept prompts.",
          missingHandler: "Source adapter does not support prompts.",
        });
        emitLog("info", "Routing prompt to subject", {
          subjectId,
          ...(command.deliveryMode ? { deliveryMode: command.deliveryMode } : {}),
        });
        const activeBeforePrompt = snoozes.get(subjectId);
        let cancelledAutoSendByPrompt = false;
        if (
          activeBeforePrompt &&
          activeBeforePrompt.status === "active" &&
          activeBeforePrompt.mode === "auto_send"
        ) {
          deactivateSnoozeIfActive(subjectId, "thread_changed");
          cancelledAutoSendByPrompt = true;
          publish();
        }
        const promptOptions = command.deliveryMode !== undefined
          ? { deliveryMode: command.deliveryMode }
          : undefined;
        const promptResult = await promptHandler(command.subjectKey, command.text, promptOptions);
        const existingSnooze = snoozes.get(subjectId);
        if (
          !cancelledAutoSendByPrompt &&
          existingSnooze &&
          existingSnooze.status !== "active" &&
          existingSnooze.draft.length > 0
        ) {
          snoozes.set(subjectId, {
            ...existingSnooze,
            draft: "",
            updatedAt: now().toISOString(),
          });
          publish();
        }
        return {
          type: "prompted",
          subjectId,
          ...(promptResult?.recreatedScratchFolder ? { recreatedScratchFolder: true } : {}),
        };
      }

      if (command.type === "stop") {
        const stopHandler = requireManagedHandler("stop", {
          observed: "Cannot stop an externally observed subject without lifecycle ownership.",
          missingCap: "Subject does not currently support stop.",
          missingHandler: "Source adapter does not support stopping threads.",
        });
        emitLog("info", "Routing stop to subject", {
          subjectId,
        });
        await stopHandler(command.subjectKey);
        return { type: "stopped", subjectId };
      }

      if (command.type === "settle") {
        const settleHandler = requireManagedHandler("settle", {
          observed: "Cannot archive an externally observed subject without lifecycle ownership.",
          missingCap: "Subject cannot currently be archived.",
          missingHandler: "Source adapter does not support archiving threads.",
        });
        emitLog("info", "Routing settle to subject", {
          subjectId,
        });
        await settleHandler(command.subjectKey);
        return { type: "settled", subjectId };
      }

      if (command.type === "unsettle") {
        const unsettleHandler = requireManagedHandler("unsettle", {
          observed: "Cannot restore an externally observed subject without lifecycle ownership.",
          missingCap: "Subject cannot currently be restored.",
          missingHandler: "Source adapter does not support restoring threads.",
        });
        emitLog("info", "Routing unsettle to subject", {
          subjectId,
        });
        const unsettleResult = await unsettleHandler(command.subjectKey);
        return {
          type: "unsettled",
          subjectId,
          ...(unsettleResult?.recreatedScratchFolder ? { recreatedScratchFolder: true } : {}),
        };
      }

      if (command.type === "resume") {
        const resumeHandler = requireManagedHandler("resume", {
          observed: "Cannot resume an externally observed subject without lifecycle ownership.",
          missingCap: "Subject does not currently support resume.",
          missingHandler: "Source adapter does not support resuming threads.",
        });
        emitLog("info", "Routing resume to subject", {
          subjectId,
          prompt: command.prompt,
        });
        const resumeResult = await resumeHandler(command);
        return {
          type: "resumed",
          subjectId,
          ...(resumeResult?.recreatedScratchFolder ? { recreatedScratchFolder: true } : {}),
        };
      }

      const assertCopyableSubject = (verb: string, objectLabel: string) => {
        if (!engineStatus.connected) {
          throw new CompanionCommandError(
            "engine_unavailable",
            `Cannot ${verb} ${objectLabel} while the Tomigarchy engine is disconnected.`,
          );
        }
        if (subject.freshness === "stale") {
          throw new CompanionCommandError(
            "capability_unavailable",
            `Cannot ${verb} a stale subject until fresh state is restored.`,
          );
        }
        if (subject.coverage === "observed") {
          throw new CompanionCommandError(
            "ownership_rejected",
            `Cannot ${verb} an externally observed subject without lifecycle ownership.`,
          );
        }
      };

      if (command.type === "fork") {
        assertCopyableSubject("fork", "thread");
        const targetId = command.providerInstanceId?.trim() || command.providerId?.trim() || subject.key.providerInstanceId;
        rejectDisabledInstance(targetId);
        const forkHandler = handlersBySource.get(sourceId)?.fork;
        if (!forkHandler) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "Source adapter does not support forking threads.",
          );
        }
        emitLog("info", "Routing fork to subject", {
          subjectId,
          ...(command.providerInstanceId ? { providerInstanceId: command.providerInstanceId } : {}),
        });
        const { type: _forkType, ...forkInput } = command;
        const forkedKey = await forkHandler(forkInput);
        const forkedSubjectId = formatSubjectKey(forkedKey);
        return { type: "forked", subjectId: forkedSubjectId, subjectKey: forkedKey };
      }

      if (command.type === "handoff") {
        assertCopyableSubject("continue", "session");
        const trimmedPrompt = command.prompt.trim();
        if (!trimmedPrompt) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "Cannot hand off an empty message.",
          );
        }
        const targetId = command.providerInstanceId.trim();
        if (!targetId) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "A ready destination account is required for handoff.",
          );
        }
        const reportedProviders = engineStatus.providers ?? [];
        const targetProvider = reportedProviders.find((p) => p.instanceId === targetId);
        if (!targetProvider) {
          throw new CompanionCommandError(
            "capability_unavailable",
            `Selected handoff account "${targetId}" is not available.`,
          );
        }
        const targetLabel = sanitizeDisplayLabel(providerDisplayLabel(targetProvider), targetId);
        if (!isProviderEnabled(targetProvider)) {
          throw new CompanionCommandError(
            "capability_unavailable",
            `Selected handoff account "${targetLabel}" is disabled.`,
          );
        }
        if (targetProvider.status !== "ready") {
          const statusReason =
            targetProvider.status === "rate_limited"
              ? "at its usage limit"
              : targetProvider.status === "unauthenticated"
                ? "signed out"
                : targetProvider.status === "unconfigured"
                  ? "not configured"
                  : "unavailable";
          throw new CompanionCommandError(
            "capability_unavailable",
            `Selected handoff account "${targetLabel}" is ${statusReason}.`,
          );
        }
        if (command.providerId && command.providerId.trim() !== "" && targetProvider.providerId !== command.providerId.trim()) {
          throw new CompanionCommandError(
            "identity_mismatch",
            `Selected handoff account "${targetLabel}" uses provider "${targetProvider.providerId}", not "${command.providerId.trim()}".`,
          );
        }

        const handoffHandler = handlersBySource.get(sourceId)?.handoff;
        if (!handoffHandler) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "Source adapter does not support handoff continuation.",
          );
        }
        emitLog("info", "Routing handoff continuation to subject", {
          subjectId,
          providerInstanceId: targetId,
          ...(command.model ? { model: command.model } : {}),
          ...(command.thinking ? { thinking: command.thinking } : {}),
        });
        const { type: _handoffType, ...handoffInput } = command;
        const forkedKey = await handoffHandler({
          ...handoffInput,
          prompt: trimmedPrompt,
          providerInstanceId: targetId,
        });
        const forkedSubjectId = formatSubjectKey(forkedKey);
        return {
          type: "handed_off",
          subjectId: forkedSubjectId,
          subjectKey: forkedKey,
          sourceSubjectId: subjectId,
        };
      }

      if (command.type === "promote") {
        if (!engineStatus.connected) {
          throw new CompanionCommandError(
            "engine_unavailable",
            "Cannot turn a Scratch session into a project while the Tomigarchy engine is disconnected.",
          );
        }
        if (subject.freshness === "stale") {
          throw new CompanionCommandError(
            "capability_unavailable",
            "Cannot promote a stale session until fresh state is restored.",
          );
        }
        if (subject.coverage !== "managed") {
          throw new CompanionCommandError(
            "ownership_rejected",
            "Only managed Scratch sessions can be turned into a project.",
          );
        }
        if (subject.isScratch !== true) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "Only Scratch sessions can be turned into a project.",
          );
        }
        const promoteHandler = handlersBySource.get(sourceId)?.promote;
        if (!promoteHandler) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "Source adapter does not support turning Scratch sessions into projects.",
          );
        }
        emitLog("info", "Routing promote to subject", {
          subjectId,
          ...(command.destinationDir ? { moved: true } : { moved: false }),
        });
        const { type: _promoteType, ...promoteInput } = command;
        await preflightWorkspaceRegistry(options.settingsFile);
        const promoted = await promoteHandler(promoteInput);
        await registerPromotedWorkspace(options.settingsFile, promoted.workspaceDir, promoted.name);
        return {
          type: "promoted",
          subjectId,
          ...promoted,
        };
      }

      if (command.type === "dismissRemediation") {
        const remediation = resolveRateLimitRemediation(subject);
        if (
          !remediation ||
          (command.requestId !== undefined &&
            command.requestId.trim() !== "" &&
            remediation.request.requestId !== command.requestId.trim())
        ) {
          throw new CompanionCommandError(
            "expired_attention_handle",
            `No active remediation card matches subject ${subjectId}.`,
          );
        }
        dismissedRateLimitWindows.set(subjectId, remediation.window);
        emitLog("info", "Dismissed rate-limit remediation card", {
          subjectId,
          requestId: remediation.request.requestId,
        });
        publish();
        return {
          type: "remediation_dismissed",
          subjectId,
          requestId: remediation.request.requestId,
        };
      }

      if (command.type === "snooze") {
        if (command.mode !== "remind" && command.mode !== "auto_send") {
          throw new CompanionCommandError(
            "capability_unavailable",
            `Unsupported snooze mode: ${String(command.mode)}.`,
          );
        }
        if (record.sourceId === "t3-engine" && !engineStatus.connected) {
          throw new CompanionCommandError(
            "engine_unavailable",
            "Cannot snooze while the engine is disconnected.",
          );
        }
        const boundProvider = (engineStatus.providers ?? []).find(
          (p) => p.instanceId === subject.key.providerInstanceId,
        );
        if (!boundProvider || !isProviderEnabled(boundProvider)) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "Cannot snooze a disabled provider account.",
          );
        }
        if (boundProvider.status !== "rate_limited") {
          throw new CompanionCommandError(
            "capability_unavailable",
            "Snooze is only available while the account is rate-limited.",
          );
        }
        const previous = snoozes.get(subjectId);
        const draft = command.draft !== undefined ? command.draft : (previous?.draft ?? "");
        if (command.mode === "auto_send") {
          if (subject.coverage !== "managed" || subject.settled === true) {
            throw new CompanionCommandError(
              "capability_unavailable",
              "Auto-send is only available on an active managed session.",
            );
          }
          if (draft.trim().length === 0) {
            throw new CompanionCommandError(
              "capability_unavailable",
              "Write a message before choosing Auto-send.",
            );
          }
        }
        const nowIso = now().toISOString();
        const anchorTurnId =
          command.mode === "auto_send"
            ? (subject.currentTurnId ?? subject.unreadOutcome?.turnId)
            : undefined;
        const nextRecord: StoredSnoozeRecord = {
          id: randomUUID(),
          subjectId,
          subjectKey: subject.key,
          mode: command.mode,
          status: "active",
          providerInstanceId: boundProvider.instanceId,
          ...(boundProvider.rateLimitResetAt !== undefined
            ? { rateLimitResetAt: boundProvider.rateLimitResetAt }
            : {}),
          ...(anchorTurnId !== undefined ? { anchorTurnId } : {}),
          draft,
          createdAt: nowIso,
          updatedAt: nowIso,
        };
        snoozes.set(subjectId, nextRecord);
        emitLog("info", "Snoozed usage limit for subject", {
          subjectId,
          snoozeId: nextRecord.id,
          mode: nextRecord.mode,
          providerInstanceId: nextRecord.providerInstanceId,
        });
        scheduleSnoozeRechecks();
        publish();
        return {
          type: "snoozed",
          subjectId,
          snooze: toSubjectSnoozeSummary(nextRecord),
        };
      }

      if (command.type === "updateSnoozeDraft") {
        const existing = snoozes.get(subjectId);
        if (!existing || existing.status !== "active") {
          throw new CompanionCommandError(
            "capability_unavailable",
            `No active snooze matches subject ${subjectId}.`,
          );
        }
        if (existing.mode === "auto_send") {
          throw new CompanionCommandError(
            "capability_unavailable",
            "Cancel Auto-send before editing the queued draft.",
          );
        }
        const updated: StoredSnoozeRecord = {
          ...existing,
          draft: command.draft,
          updatedAt: now().toISOString(),
        };
        snoozes.set(subjectId, updated);
        publish();
        return {
          type: "snooze_draft_updated",
          subjectId,
          snooze: toSubjectSnoozeSummary(updated),
        };
      }

      if (command.type === "cancelSnooze") {
        const cancelled = deactivateSnoozeIfActive(subjectId, "user");
        if (!cancelled) {
          throw new CompanionCommandError(
            "capability_unavailable",
            `No active snooze matches subject ${subjectId}.`,
          );
        }
        emitLog("info", "Cancelled snooze for subject", {
          subjectId,
          snoozeId: cancelled.id,
          providerInstanceId: cancelled.providerInstanceId,
        });
        publish();
        return {
          type: "snooze_cancelled",
          subjectId,
          snooze: toSubjectSnoozeSummary(cancelled),
        };
      }

      if (command.type === "markSnoozeDelivered") {
        const existing = snoozes.get(subjectId);
        if (!existing || existing.status !== "notified") {
          throw new CompanionCommandError(
            "capability_unavailable",
            `No notified snooze matches subject ${subjectId}.`,
          );
        }
        if (
          command.snoozeId !== undefined &&
          command.snoozeId.trim() !== "" &&
          existing.id !== command.snoozeId.trim()
        ) {
          throw new CompanionCommandError(
            "expired_attention_handle",
            `Snooze identifier mismatch for subject ${subjectId}.`,
          );
        }
        if (existing.reminderDelivered === true) {
          return {
            type: "snooze_delivered",
            subjectId,
            snooze: toSubjectSnoozeSummary(existing),
          };
        }
        const delivered: StoredSnoozeRecord = {
          ...existing,
          reminderDelivered: true,
          updatedAt: now().toISOString(),
        };
        snoozes.set(subjectId, delivered);
        publish();
        return {
          type: "snooze_delivered",
          subjectId,
          snooze: toSubjectSnoozeSummary(delivered),
        };
      }

      const exhaustive: never = command;
      throw new Error(`Unhandled command: ${JSON.stringify(exhaustive)}`);
    },

    async getHistory(input: GetThreadHistoryInput): Promise<ThreadHistoryPage> {
      const { subjectId, record } = requireConnectedSubject(
        input.subjectKey,
        "fetch conversation history",
      );
      const handlers = handlersBySource.get(record.sourceId);
      if (!handlers?.getHistory) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Source adapter '${record.sourceId}' does not support conversation history.`,
        );
      }
      const rawPage = await handlers.getHistory(input);
      const isCurrent = record.subject.freshness === "current";
      return {
        subjectId,
        entries: rawPage.entries.map((entry) => sanitizeHistoryEntry(entry, isCurrent)),
        nextCursor: rawPage.nextCursor ?? null,
        hasMore: Boolean(rawPage.hasMore),
      };
    },

    async getDetail(input: GetThreadDetailInput): Promise<ThreadInspectionDetail> {
      const { subjectId, record } = requireConnectedSubject(
        input.subjectKey,
        "fetch inspection details",
      );
      const handlers = handlersBySource.get(record.sourceId);
      if (!handlers?.getDetail) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Source adapter '${record.sourceId}' does not support detail inspection.`,
        );
      }
      const rawDetail = await handlers.getDetail(input);
      return sanitizeInspectionDetail(rawDetail, subjectId);
    },

    async openArtifact(input: OpenArtifactInput): Promise<OpenArtifactResult> {
      const normalizedRelPath = normalizeWorkspaceRelativePath(input.path);
      if (!normalizedRelPath) {
        throw new CompanionCommandError(
          "capability_unavailable",
          "Artifact path must be a safe workspace-relative path.",
        );
      }
      const { subjectId, realWorkspaceDir } = await resolveVerifiedWorkspaceDir(
        input.subjectKey,
        "open workspace artifacts",
      );

      const candidatePath = Path.resolve(realWorkspaceDir, normalizedRelPath);
      let realTargetPath: string;
      try {
        realTargetPath = FS.realpathSync(candidatePath);
      } catch {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Workspace artifact does not exist: ${normalizedRelPath}`,
        );
      }
      if (!relativePathWithinRoot(realWorkspaceDir, realTargetPath)) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Artifact path escapes the thread workspace: ${normalizedRelPath}`,
        );
      }

      const openLauncher = options.launchers?.openArtifact ?? launchDesktopArtifact;
      await openLauncher(realTargetPath, realWorkspaceDir);
      emitLog("info", "Opened workspace artifact", {
        subjectId,
        path: normalizedRelPath,
      });
      return {
        subjectId,
        path: normalizedRelPath,
        resolvedPath: realTargetPath,
      };
    },

    async openDiff(input: OpenDiffInput): Promise<OpenDiffResult> {
      const { subjectId, realWorkspaceDir } = await resolveVerifiedWorkspaceDir(
        input.subjectKey,
        "open external diff",
      );
      const diffCommand = readDiffCommandFromUserConfig(options.settingsFile);
      if (!diffCommand) {
        throw new CompanionCommandError(
          "capability_unavailable",
          "No external diff command is configured.",
        );
      }

      if (options.launchers?.openDiff) {
        await options.launchers.openDiff(diffCommand, realWorkspaceDir);
      } else {
        const terminalCommand = readTerminalCommandFromUserConfig(options.settingsFile);
        await launchExternalDiffCommand(diffCommand, realWorkspaceDir, {
          ...(terminalCommand !== undefined ? { terminalCommand } : {}),
        });
      }
      emitLog("info", "Launched external diff command", {
        subjectId,
      });
      return {
        subjectId,
        workspaceDir: realWorkspaceDir,
      };
    },

    async getWorkspaceDir(input: GetWorkspaceDirInput): Promise<GetWorkspaceDirResult> {
      const { subjectId, realWorkspaceDir } = await resolveVerifiedWorkspaceDir(
        input.subjectKey,
        "resolve workspace directory",
      );
      return {
        subjectId,
        workspaceDir: realWorkspaceDir,
      };
    },

    async dispose() {
      if (snoozeRecheckTimer) {
        clearTimeout(snoozeRecheckTimer);
        snoozeRecheckTimer = undefined;
        snoozeRecheckScheduledForMs = undefined;
      }
      listeners.clear();
      handlersBySource.clear();
      while (disposers.length > 0) {
        const disposeFn = disposers.pop()!;
        await disposeFn();
      }
    },
  };
}
