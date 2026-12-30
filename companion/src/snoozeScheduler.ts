import { randomUUID } from "node:crypto";

import { sanitizeDisplayLabel, sanitizeOptionalLabel } from "./privacy.ts";
import { isProviderEnabled, providerDisplayLabel } from "./providerIdentity.ts";
import {
  CompanionCommandError,
  formatSubjectKey,
  type CompanionProviderStatus,
  type CompanionReminderNotification,
  type ProviderStatusSource,
  type SnoozeDraftResult,
  type SourceSubjectObservation,
  type SubjectKey,
  type SubjectSnoozeCancelReason,
  type SubjectSnoozeMode,
  type SubjectSnoozeStatus,
  type SubjectSnoozeSummary,
  type SubjectSourceCommandHandlers,
  type WatchedSubject,
} from "./types.ts";

export interface StoredSnoozeRecord {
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

export interface SnoozeSchedulerOptions {
  readonly now?: () => Date;
  readonly onRecheckProviders?: (instanceIds: ReadonlySet<string>) => void;
  readonly onMutated?: () => void;
  readonly onLog?: (
    level: "info" | "warn" | "error",
    message: string,
    fields?: Readonly<Record<string, unknown>>,
  ) => void;
}

export interface AutoSendDispatchContext {
  readonly engineConnected: boolean;
  readonly providers: ReadonlyArray<CompanionProviderStatus>;
  readonly getSubjectDispatchTarget: (subjectId: string) =>
    | {
        readonly subject: WatchedSubject;
        readonly promptHandler: NonNullable<SubjectSourceCommandHandlers["prompt"]>;
      }
    | undefined;
}

export interface SnoozeCommandInput {
  readonly subjectId: string;
  readonly subject: WatchedSubject;
  readonly sourceId: string;
  readonly engineConnected: boolean;
  readonly providers: ReadonlyArray<CompanionProviderStatus>;
  readonly mode: SubjectSnoozeMode;
  readonly draft?: string;
}

export interface EngineStatusSnoozeUpdate {
  readonly connected: boolean;
  readonly providers?: ReadonlyArray<CompanionProviderStatus>;
  readonly providerStatusSource: ProviderStatusSource;
  readonly getSubjectTitle: (subjectId: string) => string | undefined;
}

export interface SnoozeScheduler {
  restore(rawSnoozes: ReadonlyArray<unknown>): void;
  serialize(): ReadonlyArray<StoredSnoozeRecord>;
  getSummary(subjectId: string): SubjectSnoozeSummary | undefined;
  getDraft(subjectKey: SubjectKey): SnoozeDraftResult | undefined;
  hasBlockingSnooze(subjectId: string, providerInstanceId: string): boolean;
  scheduleRechecks(): void;
  recheckActive(engineConnected: boolean): void;
  onDisconnected(): void;
  onEngineStatusUpdated(
    input: EngineStatusSnoozeUpdate,
  ): ReadonlyArray<CompanionReminderNotification>;
  onSubjectObservation(subjectId: string, obs: SourceSubjectObservation): void;
  onSubjectRemoved(subjectId: string): boolean;
  onBeforePrompt(subjectId: string): boolean;
  onAfterPrompt(subjectId: string, cancelledAutoSendByPrompt: boolean): boolean;
  tryDispatchReadyAutoSends(context: AutoSendDispatchContext): void;
  snooze(input: SnoozeCommandInput): SubjectSnoozeSummary;
  updateDraft(subjectId: string, draft: string): SubjectSnoozeSummary;
  cancel(subjectId: string): SubjectSnoozeSummary;
  markDelivered(
    subjectId: string,
    snoozeId?: string,
  ): { readonly summary: SubjectSnoozeSummary; readonly changed: boolean };
  dispose(): void;
}

export function toSubjectSnoozeSummary(record: StoredSnoozeRecord): SubjectSnoozeSummary {
  return {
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
  };
}

export function normalizeStoredSnoozeRecord(
  raw: unknown,
  now: () => Date,
): StoredSnoozeRecord | undefined {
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
    rawFailureReasonValue !== undefined ? sanitizeOptionalLabel(rawFailureReasonValue) : undefined;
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
}

export function createSnoozeScheduler(options: SnoozeSchedulerOptions = {}): SnoozeScheduler {
  const now = options.now ?? (() => new Date());
  const onRecheckProviders = options.onRecheckProviders ?? (() => {});
  const onMutated = options.onMutated ?? (() => {});
  const emitLog = options.onLog ?? (() => {});

  const snoozes = new Map<string, StoredSnoozeRecord>();
  const confirmedReadyInstances = new Set<string>();
  let snoozeRecheckTimer: ReturnType<typeof setTimeout> | undefined;
  let snoozeRecheckScheduledForMs: number | undefined;
  let disposed = false;

  const clearRecheckTimer = () => {
    if (snoozeRecheckTimer) {
      clearTimeout(snoozeRecheckTimer);
      snoozeRecheckTimer = undefined;
      snoozeRecheckScheduledForMs = undefined;
    }
  };

  const scheduleRechecks = () => {
    clearRecheckTimer();
    if (disposed) return;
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
      if (dueInstances.size > 0) {
        onRecheckProviders(dueInstances);
      }
      scheduleRechecks();
    }, delay);
    snoozeRecheckTimer.unref();
  };

  const deactivateIfActive = (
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
    scheduleRechecks();
    return cancelled;
  };

  const tryDispatchAutoSendForSubject = (
    subjectId: string,
    context: AutoSendDispatchContext,
  ): boolean => {
    if (disposed || !context.engineConnected) return false;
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
    const provider = context.providers.find(
      (p) => p.instanceId === record.providerInstanceId,
    );
    if (!provider || !isProviderEnabled(provider) || provider.status !== "ready") {
      return false;
    }
    const target = context.getSubjectDispatchTarget(subjectId);
    if (!target) return false;
    const { subject, promptHandler } = target;
    if (
      subject.coverage !== "managed" ||
      subject.freshness !== "current" ||
      subject.settled === true ||
      subject.key.providerInstanceId !== record.providerInstanceId ||
      !subject.capabilities.includes("prompt")
    ) {
      return false;
    }

    const nowIso = now().toISOString();
    const { rateLimitResetAt: _oldReset, ...rest } = record;
    const sendingRecord: StoredSnoozeRecord = {
      ...rest,
      status: "sending",
      updatedAt: nowIso,
    };
    snoozes.set(subjectId, sendingRecord);
    scheduleRechecks();
    onMutated();

    emitLog("info", "Auto-sending queued snooze draft", {
      subjectId,
      snoozeId: record.id,
      providerInstanceId: record.providerInstanceId,
    });

    void Promise.resolve()
      .then(() => promptHandler(record.subjectKey, record.draft))
      .then(
        () => {
          if (disposed) return;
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
          onMutated();
          emitLog("info", "Auto-send delivered queued draft", {
            subjectId,
            snoozeId: record.id,
            providerInstanceId: record.providerInstanceId,
          });
        },
        () => {
          if (disposed) return;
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
          onMutated();
          emitLog("warn", "Auto-send delivery outcome uncertain; not retrying", {
            subjectId,
            snoozeId: record.id,
            providerInstanceId: record.providerInstanceId,
          });
        },
      );
    return true;
  };

  return {
    restore(rawSnoozes: ReadonlyArray<unknown>): void {
      snoozes.clear();
      confirmedReadyInstances.clear();
      clearRecheckTimer();
      for (const rawSnooze of rawSnoozes) {
        const restored = normalizeStoredSnoozeRecord(rawSnooze, now);
        if (restored) {
          snoozes.set(restored.subjectId, restored);
        }
      }
    },

    serialize(): ReadonlyArray<StoredSnoozeRecord> {
      return Array.from(snoozes.values());
    },

    getSummary(subjectId: string): SubjectSnoozeSummary | undefined {
      const record = snoozes.get(subjectId);
      return record ? toSubjectSnoozeSummary(record) : undefined;
    },

    getDraft(subjectKey: SubjectKey): SnoozeDraftResult | undefined {
      const subjectId = formatSubjectKey(subjectKey);
      const record = snoozes.get(subjectId);
      if (!record) return undefined;
      return {
        subjectId,
        draft: record.draft,
        snooze: toSubjectSnoozeSummary(record),
      };
    },

    hasBlockingSnooze(subjectId: string, providerInstanceId: string): boolean {
      const activeSnooze = snoozes.get(subjectId);
      return Boolean(
        activeSnooze &&
          (activeSnooze.status === "active" || activeSnooze.status === "sending") &&
          activeSnooze.providerInstanceId === providerInstanceId,
      );
    },

    scheduleRechecks,

    recheckActive(engineConnected: boolean): void {
      if (!engineConnected) return;
      const activeInstances = new Set<string>();
      for (const record of snoozes.values()) {
        if (record.status === "active") {
          activeInstances.add(record.providerInstanceId);
        }
      }
      if (activeInstances.size > 0) {
        onRecheckProviders(activeInstances);
      }
      scheduleRechecks();
    },

    onDisconnected(): void {
      confirmedReadyInstances.clear();
    },

    onEngineStatusUpdated(
      input: EngineStatusSnoozeUpdate,
    ): ReadonlyArray<CompanionReminderNotification> {
      if (!input.connected) {
        confirmedReadyInstances.clear();
      } else if (input.providers !== undefined) {
        if (input.providerStatusSource === "confirmed") {
          confirmedReadyInstances.clear();
          for (const provider of input.providers) {
            if (isProviderEnabled(provider) && provider.status === "ready") {
              confirmedReadyInstances.add(provider.instanceId);
            }
          }
        } else {
          for (const provider of input.providers) {
            if (!isProviderEnabled(provider) || provider.status !== "ready") {
              confirmedReadyInstances.delete(provider.instanceId);
            }
          }
        }
      }

      const pendingNotifications: CompanionReminderNotification[] = [];
      if (
        input.providerStatusSource === "confirmed" &&
        input.connected &&
        input.providers !== undefined &&
        snoozes.size > 0
      ) {
        const nowIso = now().toISOString();
        for (const [subjectId, record] of snoozes.entries()) {
          if (record.status !== "active") continue;
          const provider = input.providers.find(
            (p) => p.instanceId === record.providerInstanceId,
          );
          if (!provider) continue;
          if (!isProviderEnabled(provider) || provider.status === "disabled") {
            deactivateIfActive(subjectId, "provider_disabled");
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
                  input.getSubjectTitle(subjectId) ?? "Session",
                  "Session",
                ),
                notifiedAt: nowIso,
              });
            }
          }
        }
      }

      scheduleRechecks();
      return pendingNotifications;
    },

    onSubjectObservation(subjectId: string, obs: SourceSubjectObservation): void {
      const activeSnooze = snoozes.get(subjectId);
      if (!activeSnooze || activeSnooze.status !== "active") return;
      const baseChanged =
        obs.settled === true ||
        obs.key.providerInstanceId !== activeSnooze.providerInstanceId ||
        (activeSnooze.mode === "auto_send" && obs.coverage !== "managed");
      if (baseChanged) {
        deactivateIfActive(subjectId, "thread_changed");
        return;
      }
      if (activeSnooze.mode === "auto_send") {
        const obsTurnId = obs.currentTurnId ?? obs.turnOutcome?.turnId;
        const turnChanged =
          activeSnooze.anchorTurnId !== undefined
            ? obsTurnId !== undefined && obsTurnId !== activeSnooze.anchorTurnId
            : obsTurnId !== undefined || obs.execution === "running";
        if (turnChanged) {
          deactivateIfActive(subjectId, "thread_changed");
        }
      }
    },

    onSubjectRemoved(subjectId: string): boolean {
      return deactivateIfActive(subjectId, "thread_changed") !== undefined;
    },

    onBeforePrompt(subjectId: string): boolean {
      const activeBeforePrompt = snoozes.get(subjectId);
      if (
        activeBeforePrompt &&
        activeBeforePrompt.status === "active" &&
        activeBeforePrompt.mode === "auto_send"
      ) {
        deactivateIfActive(subjectId, "thread_changed");
        return true;
      }
      return false;
    },

    onAfterPrompt(subjectId: string, cancelledAutoSendByPrompt: boolean): boolean {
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
        return true;
      }
      return false;
    },

    tryDispatchReadyAutoSends(context: AutoSendDispatchContext): void {
      if (!context.engineConnected || snoozes.size === 0) return;
      for (const subjectId of Array.from(snoozes.keys())) {
        tryDispatchAutoSendForSubject(subjectId, context);
      }
    },

    snooze(input: SnoozeCommandInput): SubjectSnoozeSummary {
      if (input.mode !== "remind" && input.mode !== "auto_send") {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Unsupported snooze mode: ${String(input.mode)}.`,
        );
      }
      if (input.sourceId === "t3-engine" && !input.engineConnected) {
        throw new CompanionCommandError(
          "engine_unavailable",
          "Cannot snooze while the engine is disconnected.",
        );
      }
      const boundProvider = input.providers.find(
        (p) => p.instanceId === input.subject.key.providerInstanceId,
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
      const previous = snoozes.get(input.subjectId);
      const draft = input.draft !== undefined ? input.draft : (previous?.draft ?? "");
      if (input.mode === "auto_send") {
        if (input.subject.coverage !== "managed" || input.subject.settled === true) {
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
        input.mode === "auto_send"
          ? (input.subject.currentTurnId ?? input.subject.unreadOutcome?.turnId)
          : undefined;
      const nextRecord: StoredSnoozeRecord = {
        id: randomUUID(),
        subjectId: input.subjectId,
        subjectKey: input.subject.key,
        mode: input.mode,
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
      snoozes.set(input.subjectId, nextRecord);
      emitLog("info", "Snoozed usage limit for subject", {
        subjectId: input.subjectId,
        snoozeId: nextRecord.id,
        mode: nextRecord.mode,
        providerInstanceId: nextRecord.providerInstanceId,
      });
      scheduleRechecks();
      return toSubjectSnoozeSummary(nextRecord);
    },

    updateDraft(subjectId: string, draft: string): SubjectSnoozeSummary {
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
        draft,
        updatedAt: now().toISOString(),
      };
      snoozes.set(subjectId, updated);
      return toSubjectSnoozeSummary(updated);
    },

    cancel(subjectId: string): SubjectSnoozeSummary {
      const cancelled = deactivateIfActive(subjectId, "user");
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
      return toSubjectSnoozeSummary(cancelled);
    },

    markDelivered(
      subjectId: string,
      snoozeId?: string,
    ): { readonly summary: SubjectSnoozeSummary; readonly changed: boolean } {
      const existing = snoozes.get(subjectId);
      if (!existing || existing.status !== "notified") {
        throw new CompanionCommandError(
          "capability_unavailable",
          `No notified snooze matches subject ${subjectId}.`,
        );
      }
      if (
        snoozeId !== undefined &&
        snoozeId.trim() !== "" &&
        existing.id !== snoozeId.trim()
      ) {
        throw new CompanionCommandError(
          "expired_attention_handle",
          `Snooze identifier mismatch for subject ${subjectId}.`,
        );
      }
      if (existing.reminderDelivered === true) {
        return {
          summary: toSubjectSnoozeSummary(existing),
          changed: false,
        };
      }
      const delivered: StoredSnoozeRecord = {
        ...existing,
        reminderDelivered: true,
        updatedAt: now().toISOString(),
      };
      snoozes.set(subjectId, delivered);
      return {
        summary: toSubjectSnoozeSummary(delivered),
        changed: true,
      };
    },

    dispose(): void {
      disposed = true;
      clearRecheckTimer();
    },
  };
}
