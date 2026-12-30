import * as FS from "node:fs/promises";
import * as Path from "node:path";

import type { ProjectId, ThreadId } from "@t3tools/contracts/baseSchemas";
import type { OrchestrationProjectShell } from "@t3tools/contracts/orchestrationProject";
import type { OrchestrationV2ThreadShell } from "@t3tools/contracts/orchestrationV2";
import * as DateTime from "effect/DateTime";

import { sanitizeDisplayLabel } from "./privacy.ts";
import { isScratchChild } from "./t3Projection.ts";
import {
  CompanionCommandError,
  type ScratchCleanupRunSummary,
  type ScratchCleanupSettings,
  type ScratchCleanupSkipReason,
  type ScratchCleanupSkippedItem,
  type ScratchFolderState,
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

export async function requireScratchFolder(root: string, folder: string | null): Promise<void> {
  if (isScratchChild(root, folder)) {
    // A link to the shared root or another thread is not a private directory.
    const entry = await FS.lstat(folder).catch(() => undefined);
    if (entry?.isDirectory()) return;
  }
  throw scratchFolderUnavailableError();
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

export async function validateAlternateDestination(input: {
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
  if (!Path.isAbsolute(trimmedDest)) {
    throw new CompanionCommandError(
      "capability_unavailable",
      "Choose an absolute destination folder path.",
    );
  }
  const resolvedDest = Path.resolve(trimmedDest);
  const realScratchRoot = await FS.realpath(input.scratchWorkspaceDir).catch(
    () => input.scratchWorkspaceDir,
  );
  if (resolvedDest === input.scratchWorkspaceDir || resolvedDest === realScratchRoot) {
    throw new CompanionCommandError(
      "capability_unavailable",
      "Destination cannot be the Scratch root folder.",
    );
  }
  const parentDir = Path.dirname(resolvedDest);
  const parentStat = await FS.stat(parentDir).catch(() => undefined);
  if (!parentStat?.isDirectory()) {
    throw new CompanionCommandError(
      "capability_unavailable",
      `Destination parent folder does not exist: ${parentDir}`,
    );
  }
  const realParent = await FS.realpath(parentDir).catch(() => parentDir);
  if (
    realParent === input.realSource ||
    realParent.startsWith(`${input.realSource}${Path.sep}`) ||
    resolvedDest.startsWith(`${input.sourceFolder}${Path.sep}`)
  ) {
    throw new CompanionCommandError(
      "capability_unavailable",
      "Destination cannot be inside the current Scratch folder.",
    );
  }
  const existingDest = await FS.lstat(resolvedDest).catch((err: NodeJS.ErrnoException) => {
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
    if (Path.resolve(root) === resolvedDest) {
      throw new CompanionCommandError(
        "capability_unavailable",
        `Destination already belongs to another project: ${resolvedDest}.`,
      );
    }
  }
  try {
    await FS.access(parentDir, FS.constants.W_OK | FS.constants.X_OK);
  } catch (err: any) {
    throw new CompanionCommandError(
      "capability_unavailable",
      `Could not move Scratch folder to destination: ${err?.message || String(err)}`,
    );
  }
  return resolvedDest;
}

export async function moveDirectorySafely(
  sourceFolder: string,
  destFolder: string,
): Promise<{ readonly usedCrossDeviceCopy: boolean }> {
  try {
    await FS.rename(sourceFolder, destFolder);
    return { usedCrossDeviceCopy: false };
  } catch (err: any) {
    if (err?.code !== "EXDEV") {
      throw new CompanionCommandError(
        "capability_unavailable",
        `Could not move Scratch folder to destination: ${err?.message || String(err)}`,
      );
    }
    try {
      await FS.cp(sourceFolder, destFolder, {
        recursive: true,
        errorOnExist: true,
        force: false,
        preserveTimestamps: true,
        verbatimSymlinks: true,
      });
      return { usedCrossDeviceCopy: true };
    } catch (copyErr: any) {
      await FS.rm(destFolder, { recursive: true, force: true }).catch(() => {});
      throw new CompanionCommandError(
        "capability_unavailable",
        `Could not copy Scratch files to destination: ${copyErr?.message || String(copyErr)}`,
      );
    }
  }
}

export async function rollbackDirectoryMove(
  sourceFolder: string,
  destFolder: string,
  usedCrossDeviceCopy: boolean,
): Promise<void> {
  if (usedCrossDeviceCopy) {
    await FS.rm(destFolder, { recursive: true, force: true }).catch(() => {});
  } else {
    await FS.rename(destFolder, sourceFolder).catch(() => {});
  }
}

export interface ScratchPromotionEnginePort {
  readonly createProjectFromThread: (threadId: ThreadId) => Promise<{ readonly projectId: ProjectId }>;
  readonly updateProject: (input: {
    readonly projectId: ProjectId;
    readonly title: string;
    readonly workspaceRoot?: string;
  }) => Promise<OrchestrationProjectShell>;
  readonly deleteProject: (projectId: ProjectId) => Promise<void>;
  readonly moveThreadWorkspace: (input: {
    readonly threadId: ThreadId;
    readonly target:
      | { readonly type: "scratch" }
      | { readonly type: "directory"; readonly path: string };
  }) => Promise<{ readonly cwd: string }>;
}

export interface PromoteScratchThreadInput {
  readonly thread: OrchestrationV2ThreadShell;
  readonly name?: string;
  readonly destinationDir?: string;
}

export interface PromoteScratchThreadResult {
  readonly projectId: ProjectId;
  readonly workspaceDir: string;
  readonly name: string;
  readonly moved: boolean;
}

export interface CreateScratchWorkspaceOptions {
  readonly mode: "managed-headless" | "external-local";
  readonly initialScratchWorkspaceDir: string;
  readonly initialRecreatedThreadIds?: ReadonlyArray<string>;
  readonly now: () => Date;
  readonly getThreadById: (threadId: string) => OrchestrationV2ThreadShell | undefined;
  readonly getLiveThreads: () => ReadonlyArray<OrchestrationV2ThreadShell>;
  readonly getProjectById: (projectId: string) => OrchestrationProjectShell | undefined;
  readonly getLiveProjects: () => ReadonlyArray<OrchestrationProjectShell>;
  readonly onThreadStateChanged: (threadId: string, fallbackThread?: OrchestrationV2ThreadShell) => void;
  readonly onPromoted: (
    updatedProject: OrchestrationProjectShell,
    affectedThreads: ReadonlyArray<OrchestrationV2ThreadShell>,
  ) => void;
  readonly onThreadRestored: (
    thread: OrchestrationV2ThreadShell,
    originalScratchProjectId: ProjectId,
    sourceFolder: string,
  ) => void;
  readonly onProjectRemoved: (projectId: ProjectId) => void;
  readonly promotionEngine: ScratchPromotionEnginePort;
  readonly onLog?: (
    level: "info" | "warn" | "error",
    message: string,
    fields?: Readonly<Record<string, string | number | boolean>>,
  ) => void;
}

export interface ScratchWorkspace {
  getScratchWorkspaceDir(): string;
  isRootKnown(): boolean;
  isScratchProject(projectId: string): boolean;
  registerScratchProject(projectId: string): void;
  requireRoot(): void;
  updateScratchRoot(root: string | undefined): void;
  getFolderState(threadId: string): ScratchFolderState | undefined;
  reconcileSnapshotThread(thread: OrchestrationV2ThreadShell): void;
  reconcileUpdatedThread(
    previousThread: OrchestrationV2ThreadShell | undefined,
    nextThread: OrchestrationV2ThreadShell,
  ): void;
  refreshSettledFolderState(thread: OrchestrationV2ThreadShell): Promise<void>;
  assertNotScratchRoot(normalizedCwd: string): Promise<void>;
  requireFolder(folder: string | null): Promise<void>;
  checkThreadFolder(thread: OrchestrationV2ThreadShell): Promise<void>;
  isManagedScratchThread(thread: OrchestrationV2ThreadShell): boolean;
  ensureFolderForResume(thread: OrchestrationV2ThreadShell): Promise<{ readonly recreated: boolean }>;
  markFolderAfterResume(thread: OrchestrationV2ThreadShell, recreated: boolean): void;
  runCleanupPass(policy: ScratchCleanupSettings): Promise<ScratchCleanupRunSummary>;
  startCleanupScheduler(input: {
    readonly intervalMs?: number;
    readonly getPolicy: () => ScratchCleanupSettings;
  }): void;
  promoteThread(input: PromoteScratchThreadInput): Promise<PromoteScratchThreadResult>;
  dispose(): void;
}

export async function createScratchWorkspace(
  options: CreateScratchWorkspaceOptions,
): Promise<ScratchWorkspace> {
  let scratchWorkspaceDir = options.initialScratchWorkspaceDir;
  // A linked data root may be registered under either the link or its target.
  // Wait for the engine to choose before allowing any workspace actions.
  const localRoot =
    options.mode === "managed-headless"
      ? await FS.realpath(scratchWorkspaceDir).catch((error: NodeJS.ErrnoException) =>
          error.code === "ENOENT" ? scratchWorkspaceDir : undefined,
        )
      : undefined;
  let rootKnown = localRoot === scratchWorkspaceDir;
  let disposed = false;

  const scratchProjects = new Set<string>();
  const scratchFolderStates = new Map<string, ScratchFolderState>();
  for (const threadId of options.initialRecreatedThreadIds ?? []) {
    scratchFolderStates.set(threadId, "recreated");
  }

  const isScratchProject = (projectId: string) =>
    scratchProjects.has(projectId) ||
    (rootKnown && options.getProjectById(projectId)?.workspaceRoot === scratchWorkspaceDir);

  const requireRoot = () => {
    if (!rootKnown) {
      throw new CompanionCommandError(
        "capability_unavailable",
        "Waiting for the engine workspace configuration.",
      );
    }
  };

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
    options.onThreadStateChanged(threadId, fallbackThread);
  };

  const refreshSettledFolderState = async (thread: OrchestrationV2ThreadShell): Promise<void> => {
    if (disposed || !rootKnown || !isScratchProject(thread.projectId)) return;
    if (thread.settledOverride !== "settled") return;
    if (!isScratchChild(scratchWorkspaceDir, thread.worktreePath)) return;
    const folder = Path.resolve(thread.worktreePath);
    const stat = await FS.lstat(folder).catch((error: NodeJS.ErrnoException) =>
      error.code === "ENOENT" ? null : undefined,
    );
    if (disposed) return;
    const current = options.getThreadById(thread.id);
    if (
      !current ||
      current.settledOverride !== "settled" ||
      !isScratchProject(current.projectId)
    ) {
      return;
    }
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

  const updateScratchRoot = (root: string | undefined) => {
    if (!root) return;
    if (rootKnown && root === scratchWorkspaceDir) return;
    rootKnown = true;
    const previous = scratchWorkspaceDir;
    scratchWorkspaceDir = root;
    // A late config snapshot can identify idle threads after the shell snapshot.
    for (const thread of options.getLiveThreads()) {
      const workspace = options.getProjectById(thread.projectId)?.workspaceRoot;
      if (workspace !== previous && workspace !== root) continue;
      options.onThreadStateChanged(thread.id, thread);
      void refreshSettledFolderState(thread);
    }
  };

  let inFlightScratchCleanup: Promise<ScratchCleanupRunSummary> | null = null;
  const runCleanupPass = async (
    policy: ScratchCleanupSettings,
  ): Promise<ScratchCleanupRunSummary> => {
    if (inFlightScratchCleanup) {
      return inFlightScratchCleanup;
    }
    const run = evaluateAndCleanScratchFolders({
      policy,
      now: options.now,
      scratchRoot: scratchWorkspaceDir,
      rootKnown,
      getLiveThreads: () =>
        options.getLiveThreads().map((t) => ({
          id: t.id,
          projectId: t.projectId,
          worktreePath: t.worktreePath,
          settledOverride: t.settledOverride,
          settledAt: DateTime.isDateTime(t.settledAt)
            ? DateTime.formatIso(t.settledAt)
            : t.settledAt,
          activeRunId: t.activeRunId,
          archivedAt: DateTime.isDateTime(t.archivedAt)
            ? DateTime.formatIso(t.archivedAt)
            : t.archivedAt,
          deletedAt: DateTime.isDateTime(t.deletedAt)
            ? DateTime.formatIso(t.deletedAt)
            : t.deletedAt,
        })),
      getLiveProjects: () =>
        options.getLiveProjects().map((p) => ({
          id: p.id,
          workspaceRoot: p.workspaceRoot,
        })),
      isScratchProject,
      onRemoved: ({ threadId }) => {
        if (disposed) return;
        setScratchFolderState(threadId, "cleaned");
      },
      ...(options.onLog ? { onLog: options.onLog } : {}),
    }).finally(() => {
      inFlightScratchCleanup = null;
    });
    inFlightScratchCleanup = run;
    return run;
  };

  let cleanupTimer: ReturnType<typeof setInterval> | undefined;

  return {
    getScratchWorkspaceDir: () => (rootKnown ? scratchWorkspaceDir : ""),
    isRootKnown: () => rootKnown,
    isScratchProject,
    registerScratchProject: (projectId) => {
      scratchProjects.add(projectId);
    },
    requireRoot,
    updateScratchRoot,
    getFolderState: (threadId) => scratchFolderStates.get(threadId),

    reconcileSnapshotThread: (thread) => {
      if (
        (!isScratchProject(thread.projectId) || thread.settledOverride === "settled") &&
        scratchFolderStates.get(thread.id) === "recreated"
      ) {
        scratchFolderStates.delete(thread.id);
      }
    },

    reconcileUpdatedThread: (previousThread, nextThread) => {
      if (!isScratchProject(nextThread.projectId)) {
        scratchFolderStates.delete(nextThread.id);
      } else if (
        previousThread?.settledOverride !== "settled" &&
        nextThread.settledOverride === "settled" &&
        scratchFolderStates.get(nextThread.id) === "recreated"
      ) {
        scratchFolderStates.delete(nextThread.id);
      }
    },

    refreshSettledFolderState,

    assertNotScratchRoot: async (normalizedCwd) => {
      const realCwd = await FS.realpath(normalizedCwd);
      const realRoot = await FS.realpath(scratchWorkspaceDir).catch(
        (error: NodeJS.ErrnoException) => {
          if (error.code === "ENOENT") return undefined;
          throw error;
        },
      );
      if (realCwd === realRoot || normalizedCwd === scratchWorkspaceDir) {
        throw new CompanionCommandError(
          "capability_unavailable",
          "Choose Blank to start a Scratch session.",
        );
      }
    },

    requireFolder: (folder) => requireScratchFolder(scratchWorkspaceDir, folder),

    checkThreadFolder: async (thread) => {
      requireRoot();
      if (isScratchProject(thread.projectId)) {
        await requireScratchFolder(scratchWorkspaceDir, thread.worktreePath);
      }
    },

    isManagedScratchThread: (thread) =>
      isScratchProject(thread.projectId) &&
      rootKnown &&
      isScratchChild(scratchWorkspaceDir, thread.worktreePath),

    ensureFolderForResume: async (thread) => {
      requireRoot();
      if (!isScratchProject(thread.projectId)) {
        return { recreated: false };
      }
      return recreateCleanedScratchFolder({
        scratchRoot: scratchWorkspaceDir,
        folder: thread.worktreePath,
      });
    },

    markFolderAfterResume: (thread, recreated) => {
      if (recreated) {
        setScratchFolderState(thread.id, "recreated", thread);
      } else if (scratchFolderStates.get(thread.id) === "cleaned") {
        setScratchFolderState(thread.id, undefined, thread);
      }
    },

    runCleanupPass,

    startCleanupScheduler: ({ intervalMs, getPolicy }) => {
      if (disposed) return;
      if (cleanupTimer !== undefined) {
        clearInterval(cleanupTimer);
        cleanupTimer = undefined;
      }
      const effectiveIntervalMs = intervalMs ?? DEFAULT_SCRATCH_CLEANUP_INTERVAL_MS;
      const triggerScheduledCleanup = () => {
        if (disposed) return;
        const policy = getPolicy();
        if (policy.retention === "never") return;
        void runCleanupPass(policy).catch(() => {});
      };
      triggerScheduledCleanup();
      if (effectiveIntervalMs > 0) {
        cleanupTimer = setInterval(triggerScheduledCleanup, effectiveIntervalMs);
        cleanupTimer.unref?.();
      }
    },

    promoteThread: async ({ thread, name, destinationDir }) => {
      requireRoot();
      if (!isScratchProject(thread.projectId)) {
        throw new CompanionCommandError(
          "capability_unavailable",
          "Only Scratch sessions can be turned into a project.",
        );
      }
      await requireScratchFolder(scratchWorkspaceDir, thread.worktreePath);
      const sourceFolder = Path.resolve(thread.worktreePath!);
      const requestedName = typeof name === "string" ? name.trim() : "";
      const projectName = sanitizeDisplayLabel(
        requestedName || thread.title || Path.basename(sourceFolder) || "project",
        Path.basename(sourceFolder) || "project",
      );

      const rawDest = typeof destinationDir === "string" ? destinationDir : "";
      const realSource = await FS.realpath(sourceFolder).catch(() => sourceFolder);
      const hasRawDest = rawDest.length > 0 && rawDest.trim().length > 0;
      const isSameFolder =
        !hasRawDest ||
        (rawDest === rawDest.trimEnd() &&
          Path.isAbsolute(rawDest.trim()) &&
          (Path.resolve(rawDest.trim()) === sourceFolder ||
            (await FS.realpath(Path.resolve(rawDest.trim())).catch(() => undefined)) ===
              realSource));

      let resolvedDest: string | undefined;
      if (!isSameFolder) {
        resolvedDest = await validateAlternateDestination({
          rawDest,
          sourceFolder,
          realSource,
          scratchWorkspaceDir,
          existingProjectRoots: options.getLiveProjects().map((p) => p.workspaceRoot),
        });
      }

      const affectedThreads: OrchestrationV2ThreadShell[] = [thread];
      for (const candidate of options.getLiveThreads()) {
        if (
          candidate.id !== thread.id &&
          candidate.deletedAt === null &&
          candidate.archivedAt === null &&
          isScratchProject(candidate.projectId) &&
          candidate.worktreePath !== null &&
          Path.resolve(candidate.worktreePath) === sourceFolder
        ) {
          affectedThreads.push(candidate);
        }
      }

      // Use the bundled engine's in-place promotion first: it atomically verifies
      // unfinished work and adopts all active & archived threads sharing this folder.
      let projectId: ProjectId;
      try {
        const promoted = await options.promotionEngine.createProjectFromThread(thread.id);
        projectId = promoted.projectId;
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          err?.message || "Could not turn Scratch session into a project.",
        );
      }

      const originalScratchProjectId = thread.projectId;

      const rollbackEnginePromotion = async () => {
        let allThreadsRestored = true;
        for (const candidate of affectedThreads) {
          try {
            const movedToScratch = await options.promotionEngine.moveThreadWorkspace({
              threadId: candidate.id,
              target: { type: "scratch" },
            });
            await options.promotionEngine.moveThreadWorkspace({
              threadId: candidate.id,
              target: { type: "directory", path: sourceFolder },
            });
            if (Path.resolve(movedToScratch.cwd) !== sourceFolder) {
              await FS.rm(movedToScratch.cwd, { recursive: true, force: true }).catch(() => {});
            }
            options.onThreadRestored(candidate, originalScratchProjectId, sourceFolder);
          } catch {
            allThreadsRestored = false;
          }
        }
        if (!allThreadsRestored) return;
        // Omit force:true so the engine refuses to cascade-delete if any adopted
        // (including archived) thread is still attached to this project.
        try {
          await options.promotionEngine.deleteProject(projectId);
          options.onProjectRemoved(projectId);
        } catch {
          // Non-empty project safely preserved rather than cascade-deleting threads.
        }
      };

      if (isSameFolder) {
        try {
          const updatedProject = await options.promotionEngine.updateProject({
            projectId,
            title: projectName,
          });
          options.onPromoted(updatedProject, affectedThreads);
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
        updatedProject = await options.promotionEngine.updateProject({
          projectId,
          title: projectName,
          workspaceRoot: targetDir,
        });
      } catch (err: any) {
        await rollbackDirectoryMove(sourceFolder, targetDir, usedCrossDeviceCopy);
        await rollbackEnginePromotion();
        throw new CompanionCommandError(
          "capability_unavailable",
          `Could not turn Scratch session into a project: ${err?.message || String(err)}`,
        );
      }

      if (usedCrossDeviceCopy) {
        await FS.rm(sourceFolder, { recursive: true, force: true }).catch(() => {});
      }

      options.onPromoted(updatedProject, affectedThreads);
      return {
        projectId,
        workspaceDir: targetDir,
        name: projectName,
        moved: true,
      };
    },

    dispose: () => {
      disposed = true;
      if (cleanupTimer !== undefined) {
        clearInterval(cleanupTimer);
        cleanupTimer = undefined;
      }
    },
  };
}
