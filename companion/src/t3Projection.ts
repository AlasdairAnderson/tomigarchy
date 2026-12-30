import * as NodePath from "node:path";

import type { OrchestrationProjectShell } from "@t3tools/contracts/orchestrationProject";
import {
  isListedThreadLineage,
  type OrchestrationV2ThreadShell,
} from "@t3tools/contracts/orchestrationV2";
import * as DateTime from "effect/DateTime";

import { sanitizeInspectionDetail } from "./companion.ts";
import { normalizeWorkspaceRelativePath, sanitizeThreadArtifacts } from "./launchers.ts";
import { inferProviderId } from "./providerIdentity.ts";
import { redactSecrets, sanitizeDisplayLabel } from "./privacy.ts";
import {
  type AttentionChoice,
  type AttentionRequest,
  type InspectionDetailKind,
  isApprovalDecision,
  type ScratchFolderState,
  type SourceSubjectObservation,
  type SubjectActivityHint,
  type SubjectCapability,
  type SubjectCoverage,
  type SubjectExecution,
  type SubjectFreshness,
  type SubjectKey,
  type ThreadArtifact,
  type ThreadDetailTarget,
  type ThreadHistoryEntry,
  type ThreadInspectionDetail,
} from "./types.ts";

const PONDERING_STATUSES = new Set(["preparing", "queued", "starting", "waiting", "thinking", "pondering"]);
const TYPING_STATUSES = new Set(["running", "streaming", "generating", "typing"]);

function classifyActivityStatus(rawStatus: unknown): SubjectActivityHint | undefined {
  if (typeof rawStatus !== "string") return undefined;
  const normalized = rawStatus.trim().toLowerCase();
  if (!normalized) return undefined;
  if (
    normalized.includes("search") ||
    normalized.includes("tool") ||
    normalized === "command_execution" ||
    normalized === "file_read" ||
    normalized === "browsing"
  ) {
    return "searching";
  }
  if (PONDERING_STATUSES.has(normalized)) {
    return "pondering";
  }
  if (TYPING_STATUSES.has(normalized)) {
    return "typing";
  }
  return undefined;
}

export function deriveThreadActivityHint(
  thread: Pick<OrchestrationV2ThreadShell, "status" | "activityRunStatus" | "activeRunId">,
  isRunning: boolean,
): SubjectActivityHint | undefined {
  if (!isRunning) return undefined;
  const statusHint = classifyActivityStatus(thread.status);
  const activityHint = classifyActivityStatus(thread.activityRunStatus);
  if (activityHint === "searching" || statusHint === "searching") {
    return "searching";
  }
  if (activityHint !== undefined) {
    return activityHint;
  }
  if (statusHint !== undefined) {
    return statusHint;
  }
  return "pondering";
}

export const PERMISSION_REQUEST_KINDS: ReadonlySet<string> = new Set([
  "permission",
  "approval",
  "command",
  "file-change",
  "file-read",
  "mcp-elicitation",
]);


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

export function findLastItem<T>(items: ReadonlyArray<T>, predicate: (item: T) => boolean): T | undefined {
  for (let i = items.length - 1; i >= 0; i -= 1) {
    const item = items[i]!;
    if (predicate(item)) return item;
  }
  return undefined;
}

export function mapThreadShellToObservation(input: {
  readonly isScratch?: boolean;
  readonly scratchFolderState?: ScratchFolderState;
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
    (classifyActivityStatus(thread.status) !== undefined ||
      (thread.activityRunStatus ?? null) !== null ||
      thread.activeRunId !== null);

  const execution: SubjectExecution = isHistoricalImport
    ? "unknown"
    : isRunning
      ? "running"
      : "idle";

  const activityHint = deriveThreadActivityHint(thread, isRunning);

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

  const isSettled = thread.settledOverride === "settled";
  const settledAt = isSettled ? toIsoTimestamp(thread.settledAt) : undefined;

  const capabilities: Array<Exclude<SubjectCapability, "acknowledge">> = [];
  if (coverage === "managed") {
    capabilities.push("prompt");
    if (isRunning) {
      capabilities.push("stop");
    } else if (isSettled) {
      capabilities.push("unsettle");
    } else {
      capabilities.push("settle");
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
  const workspaceLabel = input.isScratch ? "No project" : project?.title;
  const workspaceDir = resolveThreadWorkspaceDir(thread, projectsById, Boolean(input.isScratch));
  const rawModel = (thread as { readonly modelSelection?: { readonly model?: unknown } }).modelSelection?.model;
  const model = typeof rawModel === "string" && rawModel.trim().length > 0 ? rawModel.trim() : undefined;

  return {
    key,
    ...(parent !== undefined ? { parent } : {}),
    coverage,
    freshness,
    execution,
    ...(isSettled ? { settled: true } : {}),
    ...(settledAt !== undefined ? { settledAt } : {}),
    ...(activityHint !== undefined ? { activityHint } : {}),
    ...(currentTurnId !== undefined ? { currentTurnId } : {}),
    attention,
    ...(turnOutcome !== undefined ? { turnOutcome } : {}),
    capabilities,
    title: thread.title,
    ...(model !== undefined ? { model } : {}),
    ...(input.isScratch !== undefined ? { isScratch: input.isScratch } : {}),
    ...(input.scratchFolderState !== undefined
      ? { scratchFolderState: input.scratchFolderState }
      : {}),
    ...(workspaceDir ? { workspaceDir } : {}),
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

export function isScratchChild(root: string | undefined, folder: string | null): folder is string {
  return Boolean(root && folder && NodePath.isAbsolute(folder) &&
    NodePath.dirname(NodePath.resolve(folder)) === NodePath.resolve(root));
}

export function resolveThreadWorkspaceDir(
  thread: OrchestrationV2ThreadShell,
  projectsById: ReadonlyMap<string, OrchestrationProjectShell>,
  isScratch = false,
): string | undefined {
  const root = projectsById.get(thread.projectId)?.workspaceRoot;
  if (isScratch && !isScratchChild(root, thread.worktreePath)) {
    return undefined;
  }
  const candidate = thread.worktreePath ?? root;
  if (typeof candidate !== "string" || candidate.trim().length === 0) {
    return undefined;
  }
  return NodePath.resolve(candidate);
}

interface ExtractedItemPayload {
  readonly detailKind: InspectionDetailKind;
  readonly summaryRaw: string;
  readonly command?: string;
  readonly output?: string;
  readonly diff?: string;
  readonly artifacts: ReadonlyArray<ThreadArtifact>;
}

interface TurnItemExtractor {
  readonly extractArtifacts: (item: any, workspaceDir?: string) => ReadonlyArray<ThreadArtifact>;
  readonly extractPayload: (
    item: any,
    workspaceDir: string | undefined,
    artifacts: ReadonlyArray<ThreadArtifact>,
  ) => ExtractedItemPayload;
}

const TURN_ITEM_EXTRACTORS: Readonly<Record<string, TurnItemExtractor>> = {
  command_execution: {
    extractArtifacts: () => [],
    extractPayload: (item, _workspaceDir, artifacts) => {
      const command =
        typeof item.input === "string" && item.input.trim().length > 0 ? item.input : undefined;
      const output =
        typeof item.output === "string" && item.output.trim().length > 0 ? item.output : undefined;
      return {
        detailKind: "command_execution",
        summaryRaw: item.title || command || "Command execution",
        ...(command !== undefined ? { command } : {}),
        ...(output !== undefined ? { output } : {}),
        artifacts,
      };
    },
  },
  file_change: {
    extractArtifacts: (item, workspaceDir) => {
      const rawArtifacts: ThreadArtifact[] = [];
      if (Array.isArray(item.changes) && item.changes.length > 0) {
        for (const change of item.changes) {
          if (change && typeof change.path === "string") {
            rawArtifacts.push({
              path: change.path,
              ...(typeof change.operation === "string" ? { operation: change.operation } : {}),
            });
          }
        }
      }
      if (typeof item.fileName === "string") {
        rawArtifacts.push({
          path: item.fileName,
          ...(typeof item.additions === "number" ? { additions: item.additions } : {}),
          ...(typeof item.deletions === "number" ? { deletions: item.deletions } : {}),
        });
      }
      return sanitizeThreadArtifacts(rawArtifacts, workspaceDir);
    },
    extractPayload: (item, workspaceDir, artifacts) => {
      const diff = extractFileChangeDiff(item, workspaceDir);
      return {
        detailKind: "file_change",
        summaryRaw: `Edited ${artifacts[0]?.path ?? (typeof item.fileName === "string" ? item.fileName : "file")}`,
        ...(diff !== undefined ? { diff } : {}),
        artifacts,
      };
    },
  },
  checkpoint: {
    extractArtifacts: (item, workspaceDir) => {
      const rawArtifacts: ThreadArtifact[] = [];
      if (Array.isArray(item.files)) {
        for (const file of item.files) {
          if (file && typeof file.path === "string") {
            rawArtifacts.push({
              path: file.path,
              ...(typeof file.kind === "string" ? { operation: file.kind } : {}),
              ...(typeof file.additions === "number" ? { additions: file.additions } : {}),
              ...(typeof file.deletions === "number" ? { deletions: file.deletions } : {}),
            });
          }
        }
      }
      return sanitizeThreadArtifacts(rawArtifacts, workspaceDir);
    },
    extractPayload: (_item, _workspaceDir, artifacts) => ({
      detailKind: "turn_change",
      summaryRaw:
        artifacts.length > 0
          ? `Changed ${artifacts.length} file${artifacts.length === 1 ? "" : "s"}`
          : "Turn changes",
      artifacts,
    }),
  },
  dynamic_tool: {
    extractArtifacts: (item, workspaceDir) => {
      const rawArtifacts: ThreadArtifact[] =
        typeof item.viewedImagePath === "string"
          ? [{ path: item.viewedImagePath, operation: "view" }]
          : [];
      return sanitizeThreadArtifacts(rawArtifacts, workspaceDir);
    },
    extractPayload: (item, _workspaceDir, artifacts) => {
      const command = stringifyToolValue(item.input);
      const output = stringifyToolValue(item.output);
      return {
        detailKind: "artifact",
        summaryRaw: item.toolName || item.title || "Tool activity",
        ...(command !== undefined ? { command } : {}),
        ...(output !== undefined ? { output } : {}),
        artifacts,
      };
    },
  },
};

const INSPECTABLE_TOOL_ITEM_TYPES: ReadonlySet<string> = new Set(
  Object.keys(TURN_ITEM_EXTRACTORS),
);

function extractArtifactsFromTurnItem(
  item: any,
  workspaceDir?: string,
): ReadonlyArray<ThreadArtifact> {
  if (!item || typeof item !== "object" || typeof item.type !== "string") {
    return [];
  }
  const extractor = TURN_ITEM_EXTRACTORS[item.type];
  return extractor ? extractor.extractArtifacts(item, workspaceDir) : [];
}

function extractItemPayload(item: any, workspaceDir?: string): ExtractedItemPayload {
  if (!item || typeof item !== "object" || typeof item.type !== "string") {
    return { detailKind: "artifact", summaryRaw: "Tool activity", artifacts: [] };
  }
  const extractor = TURN_ITEM_EXTRACTORS[item.type];
  if (!extractor) {
    return { detailKind: "artifact", summaryRaw: "Tool activity", artifacts: [] };
  }
  const artifacts = extractor.extractArtifacts(item, workspaceDir);
  return extractor.extractPayload(item, workspaceDir, artifacts);
}

export function unwrapTurnItem(rawRow: any): any {
  return rawRow && typeof rawRow === "object" && "item" in rawRow ? rawRow.item : rawRow;
}

interface UnwrappedTurnItem {
  readonly id: string;
  readonly item: any;
}

function unwrapTurnItems(items: ReadonlyArray<any>): ReadonlyArray<UnwrappedTurnItem> {
  return items
    .map((rawRow, idx) => {
      const item = unwrapTurnItem(rawRow);
      if (!item || typeof item !== "object" || typeof item.type !== "string") return null;
      const id = String(rawRow?.sourceItemId ?? item.id ?? `entry-${idx}`);
      return { id, item };
    })
    .filter((entry): entry is UnwrappedTurnItem => entry !== null);
}

function findTurnItemById(
  unwrapped: ReadonlyArray<UnwrappedTurnItem>,
  itemId: string,
): UnwrappedTurnItem | undefined {
  return unwrapped.find(({ id, item }) => id === itemId || item.id === itemId);
}

function findAttentionTurnItemByRequestId(
  unwrapped: ReadonlyArray<UnwrappedTurnItem>,
  requestId: string,
): UnwrappedTurnItem | undefined {
  return unwrapped.find(
    ({ id, item }) =>
      (item.type === "approval_request" || item.type === "user_input_request") &&
      (item.requestId === requestId || item.id === requestId || id === requestId),
  );
}

type CheckpointDiffQuery =
  | { readonly kind: "turn"; readonly fromTurnCount: number; readonly toTurnCount: number }
  | { readonly kind: "full"; readonly toTurnCount: number }
  | null;

/**
 * Determines which checkpoint diff RPC (if any) matches the requested inspection target.
 * Never falls back to an earlier turn's checkpoint when a specific turnId has no checkpoint yet.
 */
export function resolveCheckpointDiffQuery(
  input: ThreadDetailTarget & {
    readonly checkpoints: ReadonlyArray<any>;
    readonly items: ReadonlyArray<any>;
  },
): CheckpointDiffQuery {
  if (!Array.isArray(input.checkpoints) || input.checkpoints.length === 0) {
    return null;
  }

  const checkpointTurnQuery = (cp: any): CheckpointDiffQuery => {
    const ordinal = cp?.appRunOrdinal;
    if (typeof ordinal !== "number" || !Number.isInteger(ordinal) || ordinal < 1) {
      return null;
    }
    return {
      kind: "turn",
      fromTurnCount: Math.max(0, ordinal - 1),
      toTurnCount: ordinal,
    };
  };

  const queryByRunId = (runId: unknown): CheckpointDiffQuery => {
    if (typeof runId !== "string" || runId.length === 0) return null;
    const matchedCp = input.checkpoints.find((c) => c?.runId === runId);
    return matchedCp ? checkpointTurnQuery(matchedCp) : null;
  };

  const unwrapped = unwrapTurnItems(input.items);

  if (input.itemId) {
    const inner = findTurnItemById(unwrapped, input.itemId)?.item;
    if (inner?.type === "checkpoint") {
      const matchedCp = input.checkpoints.find(
        (c) =>
          (inner.checkpointId && c?.id === inner.checkpointId) ||
          (inner.runId && c?.runId === inner.runId),
      );
      return matchedCp ? checkpointTurnQuery(matchedCp) : null;
    }
    // For a specific non-checkpoint item (e.g. file_change/command/approval), only match its exact runId if present
    return queryByRunId(inner?.runId ?? input.turnId);
  }

  if (input.turnId) {
    return queryByRunId(input.turnId);
  }

  if (input.requestId) {
    const inner = findAttentionTurnItemByRequestId(unwrapped, input.requestId)?.item;
    return queryByRunId(inner?.runId);
  }

  const latestCp = input.checkpoints[input.checkpoints.length - 1];
  const latestOrdinal = latestCp?.appRunOrdinal;
  if (typeof latestOrdinal !== "number" || !Number.isInteger(latestOrdinal) || latestOrdinal < 1) {
    return null;
  }
  return { kind: "full", toTurnCount: latestOrdinal };
}

function formatOldNewDiff(
  fileName: string,
  oldStr: unknown,
  newStr: unknown,
): string | undefined {
  const hasOld = typeof oldStr === "string" && oldStr.length > 0;
  const hasNew = typeof newStr === "string" && newStr.length > 0;
  if (!hasOld && !hasNew) return undefined;
  const lines: string[] = [`--- a/${fileName}`, `+++ b/${fileName}`];
  if (hasOld) {
    for (const line of (oldStr as string).split(/\r?\n/u)) {
      lines.push(`-${line}`);
    }
  }
  if (hasNew) {
    for (const line of (newStr as string).split(/\r?\n/u)) {
      lines.push(`+${line}`);
    }
  }
  return lines.join("\n");
}

function extractFileChangeDiff(item: any, workspaceDir?: string): string | undefined {
  if (!item || item.type !== "file_change") return undefined;
  if (typeof item.diffStr === "string" && item.diffStr.trim().length > 0) {
    return item.diffStr;
  }
  const displayPath =
    normalizeWorkspaceRelativePath(item.fileName, workspaceDir) ??
    (typeof item.fileName === "string" ? NodePath.basename(item.fileName) : "file");
  return formatOldNewDiff(displayPath, item.oldStr, item.newStr);
}

function stringifyToolValue(value: unknown): string | undefined {
  if (value === undefined || value === null) return undefined;
  if (typeof value === "string") {
    return value.trim().length > 0 ? value : undefined;
  }
  try {
    const serialized = JSON.stringify(value, null, 2);
    return serialized && serialized !== "{}" && serialized !== "[]" ? serialized : undefined;
  } catch {
    return undefined;
  }
}

export function extractThreadInspectionDetail(
  input: ThreadDetailTarget & {
    readonly subjectId: string;
    readonly items: ReadonlyArray<any>;
    readonly workspaceDir?: string | undefined;
    readonly fallbackDiff?: string | undefined;
  },
): ThreadInspectionDetail | null {
  const unwrapped = unwrapTurnItems(input.items);

  const finalizeDetail = (draft: {
    readonly kind: InspectionDetailKind;
    readonly itemId?: string | undefined;
    readonly requestId?: string | undefined;
    readonly turnId?: string | undefined;
    readonly summaryRaw: string;
    readonly summaryFallback: string;
    readonly prompt?: string | undefined;
    readonly command?: string | undefined;
    readonly output?: string | undefined;
    readonly diff?: string | undefined;
    readonly artifacts: ReadonlyArray<ThreadArtifact>;
  }): ThreadInspectionDetail =>
    sanitizeInspectionDetail(
      {
        subjectId: input.subjectId,
        kind: draft.kind,
        ...(draft.itemId ? { itemId: draft.itemId } : {}),
        ...(draft.requestId ? { requestId: draft.requestId } : {}),
        ...(draft.turnId ? { turnId: draft.turnId } : {}),
        summary: draft.summaryRaw,
        ...(draft.prompt ? { prompt: draft.prompt } : {}),
        ...(draft.command ? { command: draft.command } : {}),
        ...(draft.output ? { output: draft.output } : {}),
        ...(draft.diff ? { diff: draft.diff } : {}),
        artifacts: draft.artifacts,
      },
      input.subjectId,
      draft.summaryFallback,
      input.workspaceDir,
    );

  const buildAttentionDetail = (target: { id: string; item: any }): ThreadInspectionDetail => {
    const item = target.item;
    const reqId = String(item.requestId ?? item.id ?? input.requestId ?? "");
    const turnId = typeof item.runId === "string" && item.runId ? item.runId : input.turnId;

    if (item.type === "user_input_request") {
      const questions: any[] = Array.isArray(item.questions) ? item.questions : [];
      const promptBlocks = questions.map((q, qIdx) => {
        const header = q?.header ? `${q.header}: ` : "";
        const questionText = q?.question || q?.header || `Question ${qIdx + 1}`;
        const opts =
          Array.isArray(q?.options) && q.options.length > 0
            ? "\nOptions: " + q.options.map((o: any) => o?.label ?? o?.value ?? "").filter(Boolean).join(", ")
            : "";
        return `${header}${questionText}${opts}`;
      });
      const fullPrompt = promptBlocks.join("\n\n") || "Question awaiting response";
      return finalizeDetail({
        kind: "attention_request",
        itemId: target.id,
        requestId: reqId || undefined,
        turnId,
        summaryRaw: questions[0]?.header || fullPrompt,
        summaryFallback: "Question",
        prompt: fullPrompt,
        artifacts: [],
      });
    }

    const operation = typeof item.requestKind === "string" ? item.requestKind : "permission";
    const nativeId = item.nativeItemRef?.nativeId;
    const linked = unwrapped.filter(({ id, item: candidate }) => {
      if (id === target.id || !INSPECTABLE_TOOL_ITEM_TYPES.has(candidate.type)) {
        return false;
      }
      if (nativeId && candidate.nativeItemRef?.nativeId === nativeId) return true;
      if (candidate.parentItemId && candidate.parentItemId === item.id) return true;
      if (item.parentItemId && item.parentItemId === candidate.id) return true;
      return false;
    });

    const linkedCommands: string[] = [];
    const linkedOutputs: string[] = [];
    const linkedDiffs: string[] = [];
    const rawArtifacts: ThreadArtifact[] = [];

    for (const { item: sib } of linked) {
      const payload = extractItemPayload(sib, input.workspaceDir);
      if (payload.command) linkedCommands.push(payload.command);
      if (payload.output) linkedOutputs.push(payload.output);
      if (payload.diff) linkedDiffs.push(payload.diff);
      rawArtifacts.push(...payload.artifacts);
    }

    const rawPromptParts: string[] = [];
    if (typeof item.reason === "string" && item.reason.trim().length > 0) {
      rawPromptParts.push(item.reason);
    }
    if (
      typeof item.prompt === "string" &&
      item.prompt.trim().length > 0 &&
      item.prompt !== item.reason
    ) {
      rawPromptParts.push(item.prompt);
    }
    const fullPrompt = rawPromptParts.join("\n\n") || undefined;

    // When Codex sends item/commandExecution/requestApproval without a separate
    // command_execution item yet, prompt carries the full command string.
    if (
      linkedCommands.length === 0 &&
      operation === "command" &&
      typeof item.prompt === "string" &&
      item.prompt.trim().length > 0
    ) {
      linkedCommands.push(item.prompt);
    }

    const command = linkedCommands.length > 0 ? linkedCommands.join("\n\n") : undefined;
    const output = linkedOutputs.length > 0 ? linkedOutputs.join("\n\n") : undefined;
    const diff =
      linkedDiffs.length > 0
        ? linkedDiffs.join("\n\n")
        : operation === "file-change" && input.fallbackDiff
          ? input.fallbackDiff
          : undefined;
    const artifacts = sanitizeThreadArtifacts(rawArtifacts, input.workspaceDir);
    const summaryRaw = fullPrompt
      ? `Approval (${operation}): ${fullPrompt}`
      : command
        ? `Approval (${operation}): ${command}`
        : `Approval (${operation})`;

    return finalizeDetail({
      kind: "attention_request",
      itemId: target.id,
      requestId: reqId || undefined,
      turnId,
      summaryRaw,
      summaryFallback: "Approval required",
      prompt: fullPrompt,
      command,
      output,
      diff,
      artifacts,
    });
  };

  if (input.requestId) {
    const match = findAttentionTurnItemByRequestId(unwrapped, input.requestId);
    if (!match) return null;
    return buildAttentionDetail(match);
  }

  if (input.itemId) {
    const match = findTurnItemById(unwrapped, input.itemId);
    if (!match) return null;
    const { id, item } = match;
    const turnId = typeof item.runId === "string" && item.runId ? item.runId : input.turnId;

    if (item.type === "approval_request" || item.type === "user_input_request") {
      return buildAttentionDetail(match);
    }
    if (!INSPECTABLE_TOOL_ITEM_TYPES.has(item.type)) {
      return null;
    }

    const payload = extractItemPayload(item, input.workspaceDir);
    const diffText =
      payload.diff ??
      (item.type === "file_change" || item.type === "checkpoint" ? input.fallbackDiff : undefined);

    return finalizeDetail({
      kind: payload.detailKind,
      itemId: id,
      turnId,
      summaryRaw: payload.summaryRaw,
      summaryFallback: "Details",
      command: payload.command,
      output: payload.output,
      diff: diffText,
      artifacts: payload.artifacts,
    });
  }

  // Turn-wide or thread-wide change inspection
  const scoped = input.turnId
    ? unwrapped.filter(({ item }) => item.runId === input.turnId)
    : unwrapped;
  const diffs: string[] = [];
  const commands: string[] = [];
  const rawArtifacts: ThreadArtifact[] = [];

  for (const { item } of scoped) {
    if (!INSPECTABLE_TOOL_ITEM_TYPES.has(item.type)) continue;
    const payload = extractItemPayload(item, input.workspaceDir);
    if (payload.diff) diffs.push(payload.diff);
    if (item.type === "command_execution" && payload.command) commands.push(payload.command);
    rawArtifacts.push(...payload.artifacts);
  }

  const artifacts = sanitizeThreadArtifacts(rawArtifacts, input.workspaceDir);
  const combinedDiff = diffs.length > 0 ? diffs.join("\n\n") : input.fallbackDiff;
  if (!combinedDiff && artifacts.length === 0 && commands.length === 0) {
    return null;
  }

  const kind: InspectionDetailKind = combinedDiff || artifacts.length > 0 ? "turn_change" : "command_execution";
  return finalizeDetail({
    kind,
    turnId: input.turnId,
    summaryRaw:
      artifacts.length > 0
        ? `Changed ${artifacts.length} file${artifacts.length === 1 ? "" : "s"}`
        : combinedDiff
          ? "Turn diff"
          : "Turn commands",
    summaryFallback: "Turn changes",
    diff: combinedDiff,
    command: commands.length > 0 ? commands.join("\n\n") : undefined,
    artifacts,
  });
}

export function mapTurnItemsToHistoryEntries(input: {
  readonly items: ReadonlyArray<any>;
  readonly runtimeRequests?: ReadonlyArray<any> | undefined;
  readonly pendingRequestId?: string | undefined;
  readonly workspaceDir?: string | undefined;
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
    const item = unwrapTurnItem(rawRow);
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
          hasDetail: true,
        });
        break;
      }

      case "file_change": {
        const artifacts = extractArtifactsFromTurnItem(item, input.workspaceDir);
        const fileName =
          artifacts[0]?.path ??
          (typeof item.fileName === "string" ? item.fileName : "file");
        const delta =
          item.additions !== undefined || item.deletions !== undefined
            ? ` (+${item.additions ?? 0}/-${item.deletions ?? 0})`
            : "";
        entries.push({
          ...metadata,
          kind: "tool_activity",
          toolType: "file_change",
          summary: sanitizeDisplayLabel(`Edited ${fileName}${delta}`, "Edited file"),
          hasDetail: true,
          ...(artifacts.length > 0 ? { artifacts } : {}),
        });
        break;
      }

      case "checkpoint": {
        const artifacts = extractArtifactsFromTurnItem(item, input.workspaceDir);
        const count = item.filesTotal?.count ?? artifacts.length;
        if (count > 0) {
          const adds = item.filesTotal?.additions;
          const dels = item.filesTotal?.deletions;
          const delta =
            adds !== undefined || dels !== undefined ? ` (+${adds ?? 0}/-${dels ?? 0})` : "";
          const label =
            artifacts.length === 1
              ? `Changed ${artifacts[0]!.path}${delta}`
              : `Changed ${count} files${delta}`;
          entries.push({
            ...metadata,
            kind: "tool_activity",
            toolType: "file_change",
            summary: sanitizeDisplayLabel(label, "Changed files"),
            hasDetail: true,
            ...(artifacts.length > 0 ? { artifacts } : {}),
          });
        }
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
        const artifacts = extractArtifactsFromTurnItem(item, input.workspaceDir);
        const label = artifacts[0]?.path
          ? `Viewed ${artifacts[0].path}`
          : item.viewedImagePath
            ? `Viewed ${item.viewedImagePath}`
            : item.toolName
              ? `Tool: ${item.toolName}`
              : item.title || "Tool activity";
        const hasDetail =
          artifacts.length > 0 || item.input !== undefined || item.output !== undefined;
        entries.push({
          ...metadata,
          kind: "tool_activity",
          toolType: typeof item.toolName === "string" && item.toolName ? item.toolName : "dynamic_tool",
          summary: sanitizeDisplayLabel(label, "Tool activity"),
          ...(hasDetail ? { hasDetail: true } : {}),
          ...(artifacts.length > 0 ? { artifacts } : {}),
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
            hasDetail: true,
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
            hasDetail: true,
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
