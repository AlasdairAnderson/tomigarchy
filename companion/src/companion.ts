import * as FS from "node:fs";
import * as Path from "node:path";
import { randomUUID } from "node:crypto";

import {
  sanitizeDisplayLabel,
  sanitizeEndpointUrl,
  sanitizeLogFields,
  sanitizeOptionalLabel,
} from "./privacy.ts";
import {
  CompanionCommandError,
  type AttentionRequest,
  type Companion,
  type CompanionAggregateStatus,
  type CompanionCommand,
  type CompanionCommandResult,
  type CompanionEngineStatus,
  type CompanionOptions,
  type CompanionPriorityState,
  type CompanionSnapshot,
  type SourceEventInput,
  type SourceSnapshotInput,
  type SourceSubjectObservation,
  type SubjectCapability,
  type SubjectCoverage,
  type SubjectFreshness,
  type SubjectKey,
  type SubjectSourceCommandHandlers,
  type UnreadOutcome,
  type WatchedSubject,
} from "./types.ts";

export function formatSubjectKey(key: SubjectKey): string {
  const parts = [key.environmentId, key.kind, key.providerId, key.providerInstanceId, key.nativeId];
  return parts.map((part) => encodeURIComponent(part)).join(":");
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
  "approve",
  "start",
  "resume",
]);

function normalizeCapabilities(
  coverage: SubjectCoverage,
  baseCapabilities: ReadonlyArray<SubjectCapability>,
  unreadOutcome: UnreadOutcome | undefined,
  attention: ReadonlyArray<AttentionRequest>,
  disconnected: boolean,
  retainLocalFocus: boolean,
): ReadonlyArray<SubjectCapability> {
  const set = new Set<SubjectCapability>();
  for (const cap of baseCapabilities) {
    if (coverage === "observed" && cap !== "focus") {
      continue;
    }
    if (coverage === "historical" && (cap === "prompt" || cap === "approve" || cap === "start")) {
      continue;
    }
    if (disconnected && ENGINE_LIVE_CAPABILITIES.has(cap)) {
      continue;
    }
    if (disconnected && cap === "focus" && !retainLocalFocus) {
      continue;
    }
    set.add(cap);
  }
  if (set.has("approve") && !attention.some((item) => item.live)) {
    set.delete("approve");
  }
  if (unreadOutcome?.unread === true) {
    set.add("acknowledge");
  } else {
    set.delete("acknowledge");
  }
  return Array.from(set);
}

function reduceAggregateStatus(
  subjects: ReadonlyArray<WatchedSubject>,
  engineConnected: boolean,
): CompanionAggregateStatus {
  let attention = 0;
  let failed = 0;
  let unreadOutcome = 0;
  let running = 0;
  let idle = 0;
  let stale = 0;
  let unknown = 0;

  for (const subject of subjects) {
    if (subject.attention.some((item) => item.live)) {
      attention += 1;
    }
    if (subject.unreadOutcome?.unread === true) {
      unreadOutcome += 1;
      if (subject.unreadOutcome.result === "failed") {
        failed += 1;
      }
    }
    if (subject.execution === "running") {
      running += 1;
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

  const hasStaleSubjects = stale > 0 || !engineConnected;
  const hasUnknownSubjects = unknown > 0;
  const freshness: SubjectFreshness = hasStaleSubjects
    ? "stale"
    : hasUnknownSubjects
      ? "unknown"
      : "current";

  return {
    priority,
    freshness,
    hasStaleSubjects,
    hasUnknownSubjects,
    counts: {
      total: subjects.length,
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

export function createCompanion(options: CompanionOptions = {}): Companion {
  const now = options.now ?? (() => new Date());
  const records = new Map<string, StoredSubjectRecord>();
  const sources = new Map<string, SourceTrackingState>();
  const handlersBySource = new Map<string, SubjectSourceCommandHandlers>();
  const listeners = new Set<(snapshot: CompanionSnapshot) => void>();
  const disposers: Array<() => Promise<void>> = [];

  let engineStatus: CompanionEngineStatus = {
    mode: options.engineMode ?? "custom",
    connected: true,
  };
  let revision = 0;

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

  const buildSnapshot = (nextRevision: number): CompanionSnapshot => {
    const subjects = Array.from(records.values(), (entry) => entry.subject);
    return {
      schemaVersion: 1,
      revision: nextRevision,
      generatedAt: now().toISOString(),
      engine: engineStatus,
      aggregate: reduceAggregateStatus(subjects, engineStatus.connected),
      subjects,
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

  const persist = () => {
    if (!options.stateFile) return;
    atomicWriteJsonFile(
      options.stateFile,
      {
        schemaVersion: 1,
        revision,
        records: Array.from(records.values(), (record) => ({
          ...record,
          completedTurnIds: Array.from(record.completedTurnIds),
        })),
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

    const sanitizedAttention: ReadonlyArray<AttentionRequest> = obs.attention.map((item) => {
      const requestId = item.requestId ?? item.id ?? "req-unknown";
      const summary = sanitizeOptionalLabel(item.summary);
      const operation = sanitizeOptionalLabel(item.operation);
      const resource = sanitizeOptionalLabel(item.resource);
      const scope = sanitizeOptionalLabel(item.scope);
      const prompt = sanitizeOptionalLabel(item.prompt);
      const choices = item.choices?.map((c) => ({
        id: c.id,
        label: sanitizeDisplayLabel(c.label, c.id),
      }));
      const questionId = item.questionId;
      const questionHeader = sanitizeOptionalLabel(item.questionHeader);
      return {
        ...(item.id !== undefined ? { id: item.id } : {}),
        requestId,
        kind: item.kind,
        ...(item.turnId !== undefined ? { turnId: item.turnId } : {}),
        live: freshness === "current" ? item.live : false,
        ...(summary !== undefined ? { summary } : {}),
        ...(operation !== undefined ? { operation } : {}),
        ...(resource !== undefined ? { resource } : {}),
        ...(scope !== undefined ? { scope } : {}),
        ...(prompt !== undefined ? { prompt } : {}),
        ...(choices !== undefined ? { choices } : {}),
        ...(questionId !== undefined ? { questionId } : {}),
        ...(questionHeader !== undefined ? { questionHeader } : {}),
      };
    });

    const capabilities = normalizeCapabilities(
      obs.coverage,
      obs.capabilities,
      unreadOutcome,
      sanitizedAttention,
      freshness === "stale",
      obs.coverage === "observed",
    );

    const workspaceLabel = sanitizeOptionalLabel(obs.workspaceLabel);

    const subject: WatchedSubject = {
      schemaVersion: 1,
      id,
      key: obs.key,
      ...(obs.parent !== undefined ? { parent: obs.parent } : {}),
      kind: obs.key.kind,
      coverage: obs.coverage,
      freshness,
      execution,
      ...(currentTurnId !== undefined ? { currentTurnId } : {}),
      attention: sanitizedAttention,
      ...(unreadOutcome !== undefined ? { unreadOutcome } : {}),
      capabilities,
      title: sanitizeDisplayLabel(obs.title, "Untitled"),
      ...(workspaceLabel !== undefined ? { workspaceLabel } : {}),
      ...(obs.focusTargetId !== undefined ? { focusTargetId: obs.focusTargetId } : {}),
      ...(obs.observedAt !== undefined ? { observedAt: obs.observedAt } : {}),
    };

    return {
      sourceId,
      subject,
      completedTurnIds,
    };
  };

  const markSourceSubjectsStale = (sourceId: string, retainLocalFocus: boolean) => {
    let changed = false;
    for (const [id, record] of records.entries()) {
      if (record.sourceId !== sourceId) continue;
      const prev = record.subject;
      const nextAttention = prev.attention.map((item) =>
        item.live ? { ...item, live: false } : item,
      );
      const nextFreshness: SubjectFreshness = prev.coverage === "historical" ? "unknown" : "stale";
      const nextCapabilities = normalizeCapabilities(
        prev.coverage,
        prev.capabilities,
        prev.unreadOutcome,
        nextAttention,
        true,
        retainLocalFocus && prev.coverage === "observed",
      );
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

  if (options.stateFile && FS.existsSync(options.stateFile)) {
    try {
      const saved = JSON.parse(FS.readFileSync(options.stateFile, "utf8")) as {
        schemaVersion: number;
        revision: number;
        records: Array<
          Omit<StoredSubjectRecord, "completedTurnIds"> & { completedTurnIds: string[] }
        >;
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
      for (const source of saved.sources) {
        sources.set(source.sourceId, {
          epoch: source.epoch,
          lastSequence: source.lastSequence,
          disconnected: true,
          seenEventIds: new Set(),
        });
        markSourceSubjectsStale(source.sourceId, false);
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

  persistSnapshot();

  return {
    getSnapshot() {
      return currentSnapshot;
    },

    subscribe(listener) {
      listeners.add(listener);
      return () => {
        listeners.delete(listener);
      };
    },

    registerSourceHandlers(sourceId, handlers) {
      handlersBySource.set(sourceId, handlers);
      return () => {
        if (handlersBySource.get(sourceId) === handlers) {
          handlersBySource.delete(sourceId);
        }
      };
    },

    setEngineStatus(status) {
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
          ? { providers: status.providers }
          : engineStatus.providers !== undefined
            ? { providers: engineStatus.providers }
            : {}),
      };
      publish();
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
      }

      for (const [id, record] of records.entries()) {
        if (record.sourceId === input.sourceId && !incomingIds.has(id)) {
          records.delete(id);
        }
      }

      publish();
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
        markSourceSubjectsStale(input.sourceId, false);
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
        markSourceSubjectsStale(input.sourceId, false);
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
        if (records.delete(id)) {
          publish();
        }
        return;
      }

      const id = formatSubjectKey(input.subject.key);
      const existing = records.get(id);
      records.set(id, projectSubject(input.sourceId, input.subject, existing));
      publish();
    },

    markSourceDisconnected(sourceId, disconnectOptions) {
      const sourceState = sources.get(sourceId);
      if (sourceState) {
        sourceState.disconnected = true;
      }
      const changed = markSourceSubjectsStale(
        sourceId,
        disconnectOptions?.retainLocalFocus === true,
      );
      if (sourceId === "t3-engine") {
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
      if (command.type === "start") {
        if (!engineStatus.connected) {
          throw new CompanionCommandError(
            "engine_unavailable",
            "Cannot start a managed thread while the engine is disconnected.",
          );
        }
        const handlers = handlersBySource.get("t3-engine");
        if (!handlers?.start) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "No connected engine handler supports starting threads.",
          );
        }
        emitLog("info", "Starting managed thread", {
          providerId: command.providerId,
          cwd: command.cwd,
          prompt: command.prompt,
        });
        const subjectKey = await handlers.start(command);
        return { type: "started", subjectKey };
      }

      if (command.type === "configureProvider") {
        if (!engineStatus.connected) {
          throw new CompanionCommandError(
            "engine_unavailable",
            "Cannot configure provider while the engine is disconnected.",
          );
        }
        const handlers = handlersBySource.get("t3-engine");
        if (!handlers?.configureProvider) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "No connected engine handler supports configuring providers.",
          );
        }
        const result = await handlers.configureProvider(command);
        return {
          type: "provider_configured",
          providerId: command.providerId,
          setupMode: result.setupMode,
        };
      }

      if (command.type === "authStart") {
        if (!engineStatus.connected) {
          throw new CompanionCommandError(
            "engine_unavailable",
            "Cannot start authentication while the engine is disconnected.",
          );
        }
        const handlers = handlersBySource.get("t3-engine");
        if (!handlers?.authStart) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "No connected engine handler supports provider authentication.",
          );
        }
        const result = await handlers.authStart(command);
        return {
          type: "auth_started",
          providerId: command.providerId,
          ...(result.authUrl !== undefined ? { authUrl: result.authUrl } : {}),
        };
      }

      if (command.type === "authCancel") {
        if (!engineStatus.connected) {
          throw new CompanionCommandError(
            "engine_unavailable",
            "Cannot cancel authentication while the engine is disconnected.",
          );
        }
        const handlers = handlersBySource.get("t3-engine");
        if (!handlers?.authCancel) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "No connected engine handler supports cancelling provider authentication.",
          );
        }
        await handlers.authCancel(command);
        return { type: "auth_cancelled", providerId: command.providerId };
      }

      if (command.type === "authLogout") {
        if (!engineStatus.connected) {
          throw new CompanionCommandError(
            "engine_unavailable",
            "Cannot logout provider while the engine is disconnected.",
          );
        }
        const handlers = handlersBySource.get("t3-engine");
        if (!handlers?.authLogout) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "No connected engine handler supports provider logout.",
          );
        }
        await handlers.authLogout(command);
        return { type: "auth_logged_out", providerId: command.providerId };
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
        const nextCapabilities = normalizeCapabilities(
          subject.coverage,
          subject.capabilities,
          nextUnreadOutcome,
          subject.attention,
          subject.freshness === "stale",
          subject.coverage === "observed",
        );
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
        const matchingRequest = subject.attention.find(
          (req) => req.requestId === command.requestId,
        );
        if (!matchingRequest || !matchingRequest.live) {
          throw new CompanionCommandError(
            "expired_attention_handle",
            `Attention request ${command.requestId} is no longer live.`,
          );
        }
        if (matchingRequest.turnId !== undefined && matchingRequest.turnId !== command.turnId) {
          throw new CompanionCommandError(
            "turn_mismatch",
            `Approval turn mismatch: expected ${matchingRequest.turnId}, received ${command.turnId}.`,
          );
        }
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
          decision: command.decision,
        });
        const normalizedAnswers: Record<string, unknown> | undefined =
          command.answers !== undefined
            ? matchingRequest.questionId &&
              "answer" in command.answers &&
              !(matchingRequest.questionId in command.answers)
              ? {
                  ...command.answers,
                  [matchingRequest.questionId]: command.answers.answer,
                }
              : command.answers
            : undefined;
        await handlers.approve({
          ...command,
          ...(normalizedAnswers !== undefined ? { answers: normalizedAnswers } : {}),
        });
        const latestRecord = records.get(subjectId);
        if (latestRecord) {
          const updatedAttention = latestRecord.subject.attention.map((req) =>
            req.requestId === command.requestId ? { ...req, live: false } : req,
          );
          const updatedCapabilities = normalizeCapabilities(
            latestRecord.subject.coverage,
            latestRecord.subject.capabilities,
            latestRecord.subject.unreadOutcome,
            updatedAttention,
            latestRecord.subject.freshness === "stale",
            latestRecord.subject.coverage === "observed",
          );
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
        return { type: "approved", subjectId, requestId: command.requestId };
      }

      if (command.type === "answer") {
        if (subject.coverage === "observed") {
          throw new CompanionCommandError(
            "ownership_rejected",
            "Cannot answer questions on an externally observed subject without lifecycle ownership.",
          );
        }
        const matchingRequest = subject.attention.find(
          (req) => req.requestId === command.requestId,
        );
        if (!matchingRequest || !matchingRequest.live) {
          throw new CompanionCommandError(
            "expired_attention_handle",
            `Attention request ${command.requestId} is no longer live.`,
          );
        }
        if (matchingRequest.turnId !== undefined && matchingRequest.turnId !== command.turnId) {
          throw new CompanionCommandError(
            "turn_mismatch",
            `Answer turn mismatch: expected ${matchingRequest.turnId}, received ${command.turnId}.`,
          );
        }
        const handlers = handlersBySource.get(sourceId);
        if (!handlers?.answer && !handlers?.approve) {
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
          command.questionId ?? matchingRequest.questionId ?? "answer";
        const normalizedAnswers: Record<string, unknown> =
          command.answers !== undefined
            ? { ...command.answers }
            : { [effectiveQuestionId]: command.text };
        if (command.text && !(effectiveQuestionId in normalizedAnswers)) {
          normalizedAnswers[effectiveQuestionId] = command.text;
        }

        if (handlers.answer) {
          await handlers.answer({
            ...command,
            answers: normalizedAnswers,
          });
        } else if (handlers.approve) {
          await handlers.approve({
            subjectKey: command.subjectKey,
            turnId: command.turnId,
            requestId: command.requestId,
            decision: "accept",
            answers: normalizedAnswers,
          });
        }

        const latestRecord = records.get(subjectId);
        if (latestRecord) {
          const updatedAttention = latestRecord.subject.attention.map((req) =>
            req.requestId === command.requestId ? { ...req, live: false } : req,
          );
          const updatedCapabilities = normalizeCapabilities(
            latestRecord.subject.coverage,
            latestRecord.subject.capabilities,
            latestRecord.subject.unreadOutcome,
            updatedAttention,
            latestRecord.subject.freshness === "stale",
            latestRecord.subject.coverage === "observed",
          );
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
        return {
          type: "answered",
          subjectId,
          requestId: command.requestId,
          turnId: command.turnId,
          answers: normalizedAnswers,
        };
      }

      if (command.type === "prompt") {
        if (subject.coverage === "observed") {
          throw new CompanionCommandError(
            "ownership_rejected",
            "Cannot send prompts to an externally observed subject without lifecycle ownership.",
          );
        }
        if (!subject.capabilities.includes("prompt")) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "Subject does not currently accept prompts.",
          );
        }
        const handlers = handlersBySource.get(sourceId);
        if (!handlers?.prompt) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "Source adapter does not support prompts.",
          );
        }
        emitLog("info", "Routing prompt to subject", {
          subjectId,
        });
        await handlers.prompt(command.subjectKey, command.text);
        return { type: "prompted", subjectId };
      }

      if (command.type === "resume") {
        if (subject.coverage === "observed") {
          throw new CompanionCommandError(
            "ownership_rejected",
            "Cannot resume an externally observed subject without lifecycle ownership.",
          );
        }
        if (!subject.capabilities.includes("resume")) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "Subject does not currently support resume.",
          );
        }
        const handlers = handlersBySource.get(sourceId);
        if (!handlers?.resume) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "Source adapter does not support resuming threads.",
          );
        }
        emitLog("info", "Routing resume to subject", {
          subjectId,
          prompt: command.prompt,
        });
        await handlers.resume(command);
        return { type: "resumed", subjectId };
      }

      if (command.type === "focus") {
        if (!subject.capabilities.includes("focus")) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "Subject does not advertise a focus capability.",
          );
        }
        const handlers = handlersBySource.get(sourceId);
        if (!handlers?.focus) {
          throw new CompanionCommandError(
            "capability_unavailable",
            "Source adapter does not support focus.",
          );
        }
        await handlers.focus(command.subjectKey, subject.focusTargetId);
        return { type: "focused", subjectId };
      }

      const exhaustive: never = command;
      throw new Error(`Unhandled command: ${JSON.stringify(exhaustive)}`);
    },

    async dispose() {
      listeners.clear();
      handlersBySource.clear();
      while (disposers.length > 0) {
        const disposeFn = disposers.pop()!;
        await disposeFn();
      }
    },
  };
}
