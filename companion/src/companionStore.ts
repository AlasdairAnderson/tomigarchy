import { randomUUID } from "node:crypto";
import * as FS from "node:fs";
import * as Path from "node:path";

import { redactSecrets, sanitizeOptionalLabel } from "./privacy.ts";
import {
  isDefaultScratchCleanupSettings,
  normalizeScratchCleanupSettings,
} from "./scratchCleanup.ts";
import {
  isCompanionRuntimeMode,
  type CompanionSettings,
  type CompanionSnapshot,
  type LastLaunchConfig,
  type WatchedSubject,
} from "./types.ts";

export interface StoredSubjectRecord {
  readonly sourceId: string;
  readonly subject: WatchedSubject;
  readonly completedTurnIds: Set<string>;
}

export interface PersistedSourceCheckpoint {
  readonly sourceId: string;
  readonly epoch: number;
  readonly lastSequence: number;
}

export interface CompanionCheckpointData {
  readonly revision: number;
  readonly settings: CompanionSettings;
  readonly lastLaunch?: LastLaunchConfig;
  readonly records: ReadonlyArray<StoredSubjectRecord>;
  readonly snoozes: ReadonlyArray<unknown>;
  readonly sources: ReadonlyArray<PersistedSourceCheckpoint>;
}

export interface RestoredCompanionCheckpoint {
  readonly revision: number;
  readonly settings?: CompanionSettings;
  readonly lastLaunch?: LastLaunchConfig;
  readonly records: ReadonlyArray<StoredSubjectRecord>;
  readonly snoozes: ReadonlyArray<unknown>;
  readonly sources: ReadonlyArray<PersistedSourceCheckpoint>;
}

export interface RestoredCompanionSettings {
  readonly settings: CompanionSettings;
  readonly hasLastLaunch: boolean;
  readonly lastLaunch?: LastLaunchConfig;
}

export interface CompanionStoreOptions {
  readonly stateFile?: string;
  readonly snapshotFile?: string;
  readonly settingsFile?: string;
  readonly now?: () => Date;
  readonly onLog?: (
    level: "info" | "warn" | "error",
    message: string,
    fields?: Readonly<Record<string, unknown>>,
  ) => void;
}

export interface CompanionStore {
  loadCheckpoint(): RestoredCompanionCheckpoint | undefined;
  loadSettings(): RestoredCompanionSettings | undefined;
  saveCheckpoint(checkpoint: CompanionCheckpointData): void;
  saveSettings(settings: CompanionSettings, lastLaunch: LastLaunchConfig | undefined): void;
  saveSnapshot(snapshot: CompanionSnapshot): void;
}

export function sanitizeOptionalIdentifier(value: unknown): string | undefined {
  return typeof value === "string" && value.trim() ? redactSecrets(value.trim()) : undefined;
}

export function normalizeLastLaunchConfig(
  raw: unknown,
  fallbackTimestamp: string,
): LastLaunchConfig | undefined {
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
      : fallbackTimestamp;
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
}

export function normalizeCompanionSettings(raw: unknown): CompanionSettings {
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
}

export function atomicWriteJsonFile(
  filePath: string,
  data: unknown,
  onError?: () => void,
): boolean {
  const temporaryFile = `${filePath}.${randomUUID()}.tmp`;
  try {
    FS.mkdirSync(Path.dirname(filePath), { recursive: true, mode: 0o700 });
    FS.writeFileSync(temporaryFile, JSON.stringify(data, null, 2), {
      mode: 0o600,
      flag: "wx",
    });
    FS.renameSync(temporaryFile, filePath);
    return true;
  } catch {
    onError?.();
    return false;
  } finally {
    try {
      FS.unlinkSync(temporaryFile);
    } catch {
      /* Already renamed or not created. */
    }
  }
}

function isValidSubjectKey(raw: unknown): boolean {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return false;
  const key = raw as Record<string, unknown>;
  return (
    typeof key.environmentId === "string" &&
    key.environmentId.length > 0 &&
    (key.kind === "agent-thread" || key.kind === "application") &&
    typeof key.providerId === "string" &&
    key.providerId.length > 0 &&
    typeof key.providerInstanceId === "string" &&
    key.providerInstanceId.length > 0 &&
    typeof key.nativeId === "string" &&
    key.nativeId.length > 0
  );
}

export function createCompanionStore(options: CompanionStoreOptions = {}): CompanionStore {
  const now = options.now ?? (() => new Date());
  const log = options.onLog ?? (() => {});

  return {
    loadCheckpoint(): RestoredCompanionCheckpoint | undefined {
      if (!options.stateFile || !FS.existsSync(options.stateFile)) return undefined;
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
          sources: Array<PersistedSourceCheckpoint>;
        };
        if (
          saved.schemaVersion !== 1 ||
          !Number.isSafeInteger(saved.revision) ||
          !Array.isArray(saved.records) ||
          !Array.isArray(saved.sources)
        ) {
          throw new Error("Invalid companion checkpoint");
        }
        const restoredRecords: StoredSubjectRecord[] = saved.records.map((record) => {
          if (
            !record ||
            typeof record !== "object" ||
            typeof record.sourceId !== "string" ||
            !record.subject ||
            typeof record.subject !== "object" ||
            !isValidSubjectKey(record.subject.key) ||
            !Array.isArray(record.completedTurnIds)
          ) {
            throw new Error("Invalid companion checkpoint record");
          }
          return {
            ...record,
            completedTurnIds: new Set(record.completedTurnIds),
          };
        });
        const restoredSources: PersistedSourceCheckpoint[] = saved.sources.map((source) => {
          if (
            !source ||
            typeof source !== "object" ||
            typeof source.sourceId !== "string" ||
            !Number.isSafeInteger(source.epoch) ||
            !Number.isSafeInteger(source.lastSequence)
          ) {
            throw new Error("Invalid companion checkpoint source");
          }
          return {
            sourceId: source.sourceId,
            epoch: source.epoch,
            lastSequence: source.lastSequence,
          };
        });
        const restoredSettings =
          saved.settings !== undefined ? normalizeCompanionSettings(saved.settings) : undefined;
        const restoredLastLaunch =
          saved.lastLaunch !== undefined
            ? normalizeLastLaunchConfig(saved.lastLaunch, now().toISOString())
            : undefined;
        return {
          revision: saved.revision,
          ...(restoredSettings !== undefined ? { settings: restoredSettings } : {}),
          ...(restoredLastLaunch !== undefined ? { lastLaunch: restoredLastLaunch } : {}),
          records: restoredRecords,
          snoozes: Array.isArray(saved.snoozes) ? saved.snoozes : [],
          sources: restoredSources,
        };
      } catch {
        log("warn", "Could not restore companion checkpoint");
        return undefined;
      }
    },

    loadSettings(): RestoredCompanionSettings | undefined {
      if (!options.settingsFile || !FS.existsSync(options.settingsFile)) return undefined;
      try {
        const savedSettings = JSON.parse(FS.readFileSync(options.settingsFile, "utf8")) as {
          schemaVersion?: unknown;
          lastLaunch?: unknown;
        };
        if (savedSettings.schemaVersion !== undefined && savedSettings.schemaVersion !== 1) {
          throw new Error("Invalid companion settings");
        }
        const hasLastLaunch = savedSettings.lastLaunch !== undefined;
        const lastLaunch = hasLastLaunch
          ? normalizeLastLaunchConfig(savedSettings.lastLaunch, now().toISOString())
          : undefined;
        return {
          settings: normalizeCompanionSettings(savedSettings),
          hasLastLaunch,
          ...(lastLaunch !== undefined ? { lastLaunch } : {}),
        };
      } catch {
        log("warn", "Could not restore companion settings");
        return undefined;
      }
    },

    saveCheckpoint(checkpoint: CompanionCheckpointData): void {
      if (!options.stateFile) return;
      atomicWriteJsonFile(
        options.stateFile,
        {
          schemaVersion: 1,
          revision: checkpoint.revision,
          settings: checkpoint.settings,
          ...(checkpoint.lastLaunch !== undefined ? { lastLaunch: checkpoint.lastLaunch } : {}),
          records: checkpoint.records.map((record) => ({
            ...record,
            completedTurnIds: Array.from(record.completedTurnIds),
          })),
          snoozes: checkpoint.snoozes,
          sources: checkpoint.sources,
        },
        () => log("error", "Could not persist companion checkpoint"),
      );
    },

    saveSettings(settings: CompanionSettings, lastLaunch: LastLaunchConfig | undefined): void {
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
      if (settings.defaultProviderInstanceId !== undefined) {
        nextPayload.defaultProviderInstanceId = settings.defaultProviderInstanceId;
      } else {
        delete nextPayload.defaultProviderInstanceId;
      }
      if (settings.scratchCleanup !== undefined) {
        nextPayload.scratchCleanup = settings.scratchCleanup;
      } else {
        delete nextPayload.scratchCleanup;
      }
      if (lastLaunch !== undefined) {
        nextPayload.lastLaunch = lastLaunch;
      } else {
        delete nextPayload.lastLaunch;
      }
      atomicWriteJsonFile(
        options.settingsFile,
        nextPayload,
        () => log("error", "Could not persist companion settings"),
      );
    },

    saveSnapshot(snapshot: CompanionSnapshot): void {
      if (!options.snapshotFile) return;
      atomicWriteJsonFile(
        options.snapshotFile,
        snapshot,
        () => log("error", "Could not persist companion presentation snapshot"),
      );
    },
  };
}
