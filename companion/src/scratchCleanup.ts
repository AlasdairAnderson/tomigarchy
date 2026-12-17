import * as FS from "node:fs/promises";
import * as Path from "node:path";

import { isScratchChild } from "./t3Projection.ts";
import {
  CompanionCommandError,
  type ScratchCleanupRunSummary,
  type ScratchCleanupSettings,
  type ScratchCleanupSkipReason,
  type ScratchCleanupSkippedItem,
  isScratchCleanupPolicy,
} from "./types.ts";

export const DEFAULT_SCRATCH_CLEANUP_SETTINGS: ScratchCleanupSettings = {
  retention: "never",
  deleteNonEmpty: false,
};

export const DEFAULT_SCRATCH_CLEANUP_INTERVAL_MS = 15 * 60 * 1000;

const MS_PER_DAY = 24 * 60 * 60 * 1000;

export function normalizeScratchCleanupSettings(raw: unknown): ScratchCleanupSettings {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    return { ...DEFAULT_SCRATCH_CLEANUP_SETTINGS };
  }
  const record = raw as { retention?: unknown; deleteNonEmpty?: unknown };
  const retention = isScratchCleanupPolicy(record.retention) ? record.retention : "never";
  const deleteNonEmpty = record.deleteNonEmpty === true;
  return { retention, deleteNonEmpty };
}

export function isDefaultScratchCleanupSettings(settings: ScratchCleanupSettings): boolean {
  return settings.retention === "never" && settings.deleteNonEmpty === false;
}

export interface ScratchCleanupThreadCandidate {
  readonly id: string;
  readonly projectId: string;
  readonly worktreePath: string | null;
  readonly settledOverride: string | null;
  readonly settledAt: string | number | Date | null | undefined;
  readonly activeRunId: string | null;
  readonly archivedAt: string | number | Date | null;
  readonly deletedAt: string | number | Date | null;
}

export interface ScratchCleanupProjectInfo {
  readonly id: string;
  readonly workspaceRoot: string;
}

export interface ScratchCleanupRemovedEvent {
  readonly threadId: string;
  readonly folder: string;
  readonly hadFiles: boolean;
  readonly cleanedAt: string;
}

export interface EvaluateScratchCleanupInput {
  readonly policy: ScratchCleanupSettings;
  readonly now: () => Date;
  readonly scratchRoot: string;
  readonly rootKnown: boolean;
  readonly getLiveThreads: () => ReadonlyArray<ScratchCleanupThreadCandidate>;
  readonly getLiveProjects: () => ReadonlyArray<ScratchCleanupProjectInfo>;
  readonly isScratchProject: (projectId: string) => boolean;
  readonly beforeRemove?: (candidate: {
    readonly threadId: string;
    readonly folder: string;
    readonly hadFiles: boolean;
  }) => Promise<void>;
  readonly onRemoved?: (event: ScratchCleanupRemovedEvent) => void;
  readonly onLog?: (
    level: "info" | "warn" | "error",
    message: string,
    fields?: Readonly<Record<string, string | number | boolean>>,
  ) => void;
}

function parseTimestampMs(value: string | number | Date | null | undefined): number | undefined {
  if (value === null || value === undefined) return undefined;
  if (typeof value === "number") {
    return Number.isFinite(value) ? value : undefined;
  }
  if (value instanceof Date) {
    const ms = value.getTime();
    return Number.isFinite(ms) ? ms : undefined;
  }
  if (typeof value === "string" && value.trim().length > 0) {
    const parsed = Date.parse(value);
    return Number.isFinite(parsed) ? parsed : undefined;
  }
  return undefined;
}

function isSameOrNestedPath(parent: string, child: string): boolean {
  const rel = Path.relative(parent, child);
  return rel === "" || (!rel.startsWith("..") && !Path.isAbsolute(rel));
}

async function resolveRealPathBestEffort(target: string): Promise<string | undefined> {
  try {
    return await FS.realpath(target);
  } catch {
    return undefined;
  }
}

async function overlapsFolder(
  targetPath: string,
  folder: string,
  realFolder: string,
): Promise<boolean> {
  const resolved = Path.resolve(targetPath);
  if (
    isSameOrNestedPath(resolved, folder) ||
    isSameOrNestedPath(folder, resolved) ||
    isSameOrNestedPath(resolved, realFolder) ||
    isSameOrNestedPath(realFolder, resolved)
  ) {
    return true;
  }
  const real = await resolveRealPathBestEffort(resolved);
  return Boolean(
    real && (isSameOrNestedPath(real, realFolder) || isSameOrNestedPath(realFolder, real)),
  );
}

type CandidateValidation =
  | {
      readonly eligible: true;
      readonly folder: string;
      readonly realFolder: string;
      readonly hadFiles: boolean;
    }
  | {
      readonly eligible: false;
      readonly reason: ScratchCleanupSkipReason;
    };

export async function evaluateAndCleanScratchFolders(
  input: EvaluateScratchCleanupInput,
): Promise<ScratchCleanupRunSummary> {
  if (input.policy.retention === "never" || !input.rootKnown || !input.scratchRoot.trim()) {
    return { checked: 0, removed: [], skipped: [], failed: [] };
  }

  let realScratchRoot: string;
  try {
    realScratchRoot = await FS.realpath(input.scratchRoot);
    const rootStat = await FS.stat(realScratchRoot);
    if (!rootStat.isDirectory()) {
      return { checked: 0, removed: [], skipped: [], failed: [] };
    }
  } catch {
    return { checked: 0, removed: [], skipped: [], failed: [] };
  }

  const cutoffMs = input.policy.retention * MS_PER_DAY;
  const initialThreads = input.getLiveThreads();
  const removed: string[] = [];
  const skipped: ScratchCleanupSkippedItem[] = [];
  const failed: Array<{ readonly threadId: string; readonly error: string }> = [];

  const validateCandidate = async (threadId: string): Promise<CandidateValidation> => {
    const liveThreads = input.getLiveThreads();
    const liveProjects = input.getLiveProjects();
    const thread = liveThreads.find((t) => t.id === threadId);
    if (!thread) {
      return { eligible: false, reason: "thread_not_found" };
    }
    if (thread.deletedAt !== null || thread.archivedAt !== null) {
      return { eligible: false, reason: "deleted_or_engine_archived" };
    }
    if (!input.isScratchProject(thread.projectId)) {
      return { eligible: false, reason: "not_scratch_project" };
    }
    if (thread.settledOverride !== "settled") {
      return { eligible: false, reason: "not_archived" };
    }
    if (thread.activeRunId !== null) {
      return { eligible: false, reason: "active_run" };
    }
    const settledAtMs = parseTimestampMs(thread.settledAt);
    if (settledAtMs === undefined) {
      return { eligible: false, reason: "missing_settled_at" };
    }
    const elapsedMs = input.now().getTime() - settledAtMs;
    if (elapsedMs < cutoffMs) {
      return { eligible: false, reason: "within_retention" };
    }
    if (!isScratchChild(input.scratchRoot, thread.worktreePath)) {
      return { eligible: false, reason: "not_managed_scratch_child" };
    }

    const folder = Path.resolve(thread.worktreePath);
    let stat;
    try {
      stat = await FS.lstat(folder);
    } catch (error) {
      if ((error as NodeJS.ErrnoException)?.code === "ENOENT") {
        return { eligible: false, reason: "already_missing" };
      }
      throw error;
    }
    if (stat.isSymbolicLink()) {
      return { eligible: false, reason: "symlink" };
    }
    if (!stat.isDirectory()) {
      return { eligible: false, reason: "not_directory" };
    }

    const realFolder = await FS.realpath(folder);
    const expectedRealFolder = Path.join(realScratchRoot, Path.basename(folder));
    if (realFolder !== expectedRealFolder || Path.dirname(realFolder) !== realScratchRoot) {
      return { eligible: false, reason: "linked_or_outside_root" };
    }

    for (const other of liveThreads) {
      if (other.id === thread.id || other.deletedAt !== null || other.archivedAt !== null) {
        continue;
      }
      if (!other.worktreePath) continue;
      if (await overlapsFolder(other.worktreePath, folder, realFolder)) {
        return { eligible: false, reason: "shared_folder" };
      }
    }

    for (const project of liveProjects) {
      if (input.isScratchProject(project.id)) continue;
      if (await overlapsFolder(project.workspaceRoot, folder, realFolder)) {
        return { eligible: false, reason: "promoted_or_project_folder" };
      }
    }

    const entries = await FS.readdir(folder);
    const hadFiles = entries.length > 0;
    if (hadFiles && !input.policy.deleteNonEmpty) {
      return { eligible: false, reason: "non_empty" };
    }

    return {
      eligible: true,
      folder,
      realFolder,
      hadFiles,
    };
  };

  for (const candidate of initialThreads) {
    const threadId = candidate.id;
    try {
      const firstCheck = await validateCandidate(threadId);
      if (!firstCheck.eligible) {
        skipped.push({ threadId, reason: firstCheck.reason });
        continue;
      }

      if (input.beforeRemove) {
        await input.beforeRemove({
          threadId,
          folder: firstCheck.folder,
          hadFiles: firstCheck.hadFiles,
        });
      }

      const recheck = await validateCandidate(threadId);
      if (!recheck.eligible) {
        skipped.push({ threadId, reason: recheck.reason });
        continue;
      }

      if (!input.policy.deleteNonEmpty) {
        await FS.rmdir(recheck.folder);
      } else {
        const finalStat = await FS.lstat(recheck.folder);
        if (finalStat.isSymbolicLink() || !finalStat.isDirectory()) {
          skipped.push({ threadId, reason: "symlink" });
          continue;
        }
        await FS.rm(recheck.folder, { recursive: true, force: false });
      }

      removed.push(threadId);
      input.onRemoved?.({
        threadId,
        folder: recheck.folder,
        hadFiles: recheck.hadFiles,
        cleanedAt: input.now().toISOString(),
      });
    } catch (error) {
      const code = (error as NodeJS.ErrnoException)?.code;
      if (!input.policy.deleteNonEmpty && (code === "ENOTEMPTY" || code === "EEXIST")) {
        skipped.push({ threadId, reason: "non_empty" });
        continue;
      }
      const message = error instanceof Error ? error.message : String(error);
      failed.push({ threadId, error: message });
      input.onLog?.("warn", "Failed to clean up archived Scratch folder", {
        threadId,
        code: code ?? "unknown",
      });
    }
  }

  return {
    checked: initialThreads.length,
    removed,
    skipped,
    failed,
  };
}

function scratchFolderUnavailableError(): CompanionCommandError {
  return new CompanionCommandError(
    "capability_unavailable",
    "Scratch session folder is unavailable.",
  );
}

export async function recreateCleanedScratchFolder(input: {
  readonly scratchRoot: string;
  readonly folder: string | null;
}): Promise<{ readonly recreated: boolean }> {
  if (!isScratchChild(input.scratchRoot, input.folder)) {
    throw scratchFolderUnavailableError();
  }
  const folder = Path.resolve(input.folder);
  try {
    const stat = await FS.lstat(folder);
    if (stat.isSymbolicLink() || !stat.isDirectory()) {
      throw scratchFolderUnavailableError();
    }
    return { recreated: false };
  } catch (error) {
    if (error instanceof CompanionCommandError) {
      throw error;
    }
    if ((error as NodeJS.ErrnoException)?.code !== "ENOENT") {
      throw scratchFolderUnavailableError();
    }
  }

  await FS.mkdir(input.scratchRoot, { recursive: true, mode: 0o700 });
  const realRoot = await FS.realpath(input.scratchRoot);
  const rootStat = await FS.stat(realRoot);
  if (!rootStat.isDirectory()) {
    throw scratchFolderUnavailableError();
  }
  try {
    await FS.mkdir(folder, { recursive: false, mode: 0o700 });
    return { recreated: true };
  } catch (error) {
    if ((error as NodeJS.ErrnoException)?.code === "EEXIST") {
      const stat = await FS.lstat(folder).catch(() => undefined);
      if (stat && !stat.isSymbolicLink() && stat.isDirectory()) {
        return { recreated: false };
      }
    }
    throw scratchFolderUnavailableError();
  }
}
