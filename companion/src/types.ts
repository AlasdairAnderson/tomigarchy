export type WatchedSubjectKind = "agent-thread" | "application";

export interface SubjectKey {
  readonly environmentId: string;
  readonly kind: WatchedSubjectKind;
  readonly providerId: string;
  readonly providerInstanceId: string;
  readonly nativeId: string;
}

export function formatSubjectKey(key: SubjectKey): string {
  const parts = [key.environmentId, key.kind, key.providerId, key.providerInstanceId, key.nativeId];
  return parts.map((part) => encodeURIComponent(part)).join(":");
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

export type SubjectCoverage = "managed" | "observed" | "historical";
export type SubjectFreshness = "current" | "stale" | "unknown";
export type SubjectExecution = "running" | "idle" | "unknown";
export type SubjectActivityHint = "typing" | "searching" | "pondering";
export type TurnResult = "completed" | "failed" | "interrupted";
export type AttentionKind = "approval" | "answer" | "remediation";
export type SubjectCapability =
  | "acknowledge"
  | "prompt"
  | "stop"
  | "approve"
  | "answer"
  | "start"
  | "resume"
  | "settle"
  | "unsettle";

export type PromptDeliveryMode = "steer" | "queue";

export interface AttentionChoice {
  readonly id: string;
  readonly label: string;
  readonly style?: "accent" | "urgent" | "neutral";
  readonly action?: "wait" | "fork";
  readonly targetProviderId?: string;
  readonly targetInstanceId?: string;
}

export interface AttentionRequest {
  readonly id?: string;
  readonly requestId: string;
  readonly kind: AttentionKind;
  readonly turnId?: string;
  readonly live: boolean;
  readonly summary?: string;
  readonly operation?: string;
  readonly resource?: string;
  readonly scope?: string;
  readonly prompt?: string;
  readonly choices?: ReadonlyArray<AttentionChoice>;
  readonly questionId?: string;
  readonly questionHeader?: string;
  readonly rateLimitResetAt?: string;
}

export interface UnreadOutcome {
  readonly turnId: string;
  readonly result: TurnResult;
  readonly unread: boolean;
}

export const SCRATCH_FOLDER_STATES = ["cleaned", "recreated"] as const;
export type ScratchFolderState = (typeof SCRATCH_FOLDER_STATES)[number];

export function isScratchFolderState(value: unknown): value is ScratchFolderState {
  return (
    typeof value === "string" &&
    (SCRATCH_FOLDER_STATES as ReadonlyArray<string>).includes(value)
  );
}

export interface ThreadWorkspace {
  readonly workspaceLabel?: string;
  readonly isScratch?: boolean;
  readonly workspaceDir?: string;
  readonly scratchFolderState?: ScratchFolderState;
}

export type SubjectSnoozeMode = "remind" | "auto_send";
export type SubjectSnoozeStatus =
  | "active"
  | "notified"
  | "sending"
  | "sent"
  | "uncertain"
  | "cancelled";
export type SubjectSnoozeCancelReason =
  | "user"
  | "provider_disabled"
  | "thread_changed";
export type ProviderStatusSource = "confirmed" | "clock";

export interface SubjectSnoozeSummary {
  readonly id: string;
  readonly mode: SubjectSnoozeMode;
  readonly status: SubjectSnoozeStatus;
  readonly providerInstanceId: string;
  readonly rateLimitResetAt?: string;
  readonly createdAt: string;
  readonly updatedAt: string;
  readonly notifiedAt?: string;
  readonly sentAt?: string;
  readonly uncertainAt?: string;
  readonly cancelledAt?: string;
  readonly cancelReason?: SubjectSnoozeCancelReason;
  readonly failureReason?: string;
  readonly reminderDelivered?: boolean;
  readonly hasDraft: boolean;
}

export interface CompanionReminderNotification {
  readonly id: string;
  readonly kind: "snooze_recovered";
  readonly subjectId: string;
  readonly subjectKey: SubjectKey;
  readonly providerInstanceId: string;
  readonly providerLabel: string;
  readonly title: string;
  readonly notifiedAt: string;
}

export interface SnoozeDraftResult {
  readonly subjectId: string;
  readonly draft: string;
  readonly snooze: SubjectSnoozeSummary;
}

export interface WatchedSubject extends ThreadWorkspace {
  readonly schemaVersion: 1;
  readonly id: string;
  readonly key: SubjectKey;
  readonly parent?: SubjectKey;
  readonly kind: WatchedSubjectKind;
  readonly coverage: SubjectCoverage;
  readonly freshness: SubjectFreshness;
  readonly execution: SubjectExecution;
  readonly settled?: boolean;
  readonly settledAt?: string;
  readonly activityHint?: SubjectActivityHint;
  readonly currentTurnId?: string;
  readonly attention: ReadonlyArray<AttentionRequest>;
  readonly unreadOutcome?: UnreadOutcome;
  readonly snooze?: SubjectSnoozeSummary;
  readonly capabilities: ReadonlyArray<SubjectCapability>;
  readonly title: string;
  readonly model?: string;
  readonly observedAt?: string;
}

export type CompanionPriorityState = "attention" | "failed" | "unread_outcome" | "running" | "idle";

export interface CompanionAggregateStatus {
  readonly priority: CompanionPriorityState;
  readonly activityHint?: SubjectActivityHint;
  readonly freshness: SubjectFreshness;
  readonly hasStaleSubjects: boolean;
  readonly hasUnknownSubjects: boolean;
  readonly counts: {
    readonly total: number;
    readonly attention: number;
    readonly failed: number;
    readonly unreadOutcome: number;
    readonly running: number;
    readonly idle: number;
    readonly stale: number;
    readonly unknown: number;
  };
}

export type CompanionEngineMode = "managed-headless" | "external-local" | "custom";

export type CompanionProviderSetupMode = "existing" | "managed";
export type CompanionProviderStatusKind =
  | "ready"
  | "disabled"
  | "unconfigured"
  | "unauthenticated"
  | "rate_limited"
  | "error";
export type CompanionAuthMethod = "cli" | "oauth" | "api_key" | "chatgpt";

export interface CompanionProviderThinkingLevel {
  readonly id: string;
  readonly label: string;
  readonly isDefault?: boolean;
}

export interface CompanionProviderModelStatus {
  readonly slug: string;
  readonly name?: string;
  readonly shortName?: string;
  readonly isDefault?: boolean;
  readonly thinkingLevels?: ReadonlyArray<CompanionProviderThinkingLevel>;
  readonly defaultThinking?: string;
}

export interface CompanionProviderAuthField {
  readonly name: string;
  readonly label: string;
  readonly secret?: boolean;
}

export interface CompanionProviderAuthInteraction {
  readonly type: "credentials";
  readonly flowId: string;
  readonly interactionId: string;
  readonly authorizationUrl?: string;
  readonly fields: ReadonlyArray<CompanionProviderAuthField>;
}

export interface CompanionProviderStatus {
  readonly instanceId: string;
  readonly providerId: string;
  readonly label?: string;
  readonly setupMode: CompanionProviderSetupMode;
  readonly enabled?: boolean;
  readonly supportsSetupMode?: boolean;
  readonly status: CompanionProviderStatusKind;
  readonly installed?: boolean;
  readonly authMethod?: CompanionAuthMethod;
  readonly accountLabel?: string;
  readonly message?: string;
  readonly authInteraction?: CompanionProviderAuthInteraction;
  readonly rateLimitResetAt?: string;
  readonly defaultModel?: string;
  readonly models?: ReadonlyArray<CompanionProviderModelStatus>;
  readonly subscriptionSharing?: boolean;
}

export interface CompanionEngineStatus {
  readonly mode: CompanionEngineMode;
  readonly connected: boolean;
  readonly endpoint?: string;
  readonly environmentId?: string;
  readonly diagnostic?: string;
  readonly providers?: ReadonlyArray<CompanionProviderStatus>;
}

export interface LaunchSelection {
  readonly providerInstanceId?: string;
  readonly model?: string;
  readonly thinking?: string;
}

export interface LastLaunchConfig extends LaunchSelection {
  readonly workspaceId?: string;
  readonly cwd?: string;
  readonly projectTitle?: string;
  readonly providerId: string;
  readonly runtimeMode?: CompanionRuntimeMode;
  readonly updatedAt: string;
}

export type DiffCommandSpec = string | ReadonlyArray<string>;

export const SCRATCH_CLEANUP_RETENTION_DAYS = [7, 30, 60, 90] as const;
export type ScratchCleanupRetentionDays = (typeof SCRATCH_CLEANUP_RETENTION_DAYS)[number];
export type ScratchCleanupPolicy = "never" | ScratchCleanupRetentionDays;

export function isScratchCleanupPolicy(value: unknown): value is ScratchCleanupPolicy {
  return (
    value === "never" ||
    (typeof value === "number" &&
      (SCRATCH_CLEANUP_RETENTION_DAYS as ReadonlyArray<number>).includes(value))
  );
}

export interface ScratchCleanupSettings {
  readonly retention: ScratchCleanupPolicy;
  readonly deleteNonEmpty: boolean;
}

export type ScratchCleanupSkipReason =
  | "thread_not_found"
  | "deleted_or_engine_archived"
  | "not_scratch_project"
  | "not_archived"
  | "active_run"
  | "missing_settled_at"
  | "within_retention"
  | "not_managed_scratch_child"
  | "already_missing"
  | "symlink"
  | "not_directory"
  | "linked_or_outside_root"
  | "shared_folder"
  | "promoted_or_project_folder"
  | "non_empty";

export interface ScratchCleanupSkippedItem {
  readonly threadId: string;
  readonly reason: ScratchCleanupSkipReason;
}

export interface ScratchCleanupFailedItem {
  readonly threadId: string;
  readonly error: string;
}

export interface ScratchCleanupRunSummary {
  readonly checked: number;
  readonly removed: ReadonlyArray<string>;
  readonly skipped: ReadonlyArray<ScratchCleanupSkippedItem>;
  readonly failed: ReadonlyArray<ScratchCleanupFailedItem>;
}

export interface CompanionSettings {
  readonly defaultProviderInstanceId?: string;
  readonly scratchCleanup?: ScratchCleanupSettings;
}

export interface CompanionSnapshot {
  readonly schemaVersion: 1;
  readonly revision: number;
  readonly generatedAt: string;
  readonly engine: CompanionEngineStatus;
  readonly aggregate: CompanionAggregateStatus;
  readonly subjects: ReadonlyArray<WatchedSubject>;
  readonly settings?: CompanionSettings;
}

export interface SourceSubjectObservation extends ThreadWorkspace {
  readonly key: SubjectKey;
  readonly parent?: SubjectKey;
  readonly coverage: SubjectCoverage;
  readonly freshness: SubjectFreshness;
  readonly execution: SubjectExecution;
  readonly settled?: boolean;
  readonly settledAt?: string;
  readonly activityHint?: SubjectActivityHint;
  readonly currentTurnId?: string;
  readonly attention: ReadonlyArray<AttentionRequest>;
  readonly turnOutcome?: {
    readonly turnId: string;
    readonly result: TurnResult;
  };
  readonly capabilities: ReadonlyArray<Exclude<SubjectCapability, "acknowledge">>;
  readonly title: string;
  readonly model?: string;
  readonly observedAt?: string;
}

export interface SourceSnapshotInput {
  readonly sourceId: string;
  readonly epoch: number;
  readonly sequence: number;
  readonly subjects: ReadonlyArray<SourceSubjectObservation>;
}

export type SourceEventInput =
  | {
      readonly sourceId: string;
      readonly epoch: number;
      readonly sequence: number;
      readonly eventId: string;
      readonly kind: "subject.upsert";
      readonly subject: SourceSubjectObservation;
    }
  | {
      readonly sourceId: string;
      readonly epoch: number;
      readonly sequence: number;
      readonly eventId: string;
      readonly kind: "subject.remove";
      readonly subjectKey: SubjectKey;
    };

export const APPROVAL_DECISIONS = [
  "accept",
  "acceptForSession",
  "decline",
  "cancel",
] as const;
export type ApprovalDecision = (typeof APPROVAL_DECISIONS)[number];

export function isApprovalDecision(value: string): value is ApprovalDecision {
  return (APPROVAL_DECISIONS as ReadonlyArray<string>).includes(value);
}

export const COMPANION_RUNTIME_MODES = [
  "approval-required",
  "auto-accept-edits",
  "auto",
  "full-access",
] as const;
export type CompanionRuntimeMode = (typeof COMPANION_RUNTIME_MODES)[number];

export function isCompanionRuntimeMode(value: string): value is CompanionRuntimeMode {
  return (COMPANION_RUNTIME_MODES as ReadonlyArray<string>).includes(value);
}

export const START_THREAD_MODES = ["same-as-last", "blank", "custom"] as const;
export type StartThreadMode = (typeof START_THREAD_MODES)[number];

export function isStartThreadMode(value: string): value is StartThreadMode {
  return (START_THREAD_MODES as ReadonlyArray<string>).includes(value);
}

export interface StartThreadInput extends LaunchSelection {
  readonly workspaceId?: string;
  readonly environmentId?: string;
  readonly mode?: StartThreadMode;
  readonly providerId?: string;
  readonly cwd?: string;
  readonly prompt: string;
  readonly title?: string;
  readonly runtimeMode?: CompanionRuntimeMode;
}

export interface ForkThreadInput {
  readonly subjectKey: SubjectKey;
  readonly providerId?: string;
  readonly providerInstanceId?: string;
  readonly title?: string;
}

export interface HandoffThreadInput {
  readonly subjectKey: SubjectKey;
  readonly prompt: string;
  readonly providerInstanceId: string;
  readonly providerId?: string;
  readonly model?: string;
  readonly thinking?: string;
}

export interface PromoteScratchInput {
  readonly subjectKey: SubjectKey;
  readonly name?: string;
  readonly destinationDir?: string;
}

export interface PromoteScratchResult {
  readonly projectId: string;
  readonly workspaceDir: string;
  readonly name: string;
  readonly moved: boolean;
}

export type SubjectCommand =
  | {
      readonly type: "acknowledge";
      readonly subjectKey: SubjectKey;
    }
  | {
      readonly type: "prompt";
      readonly subjectKey: SubjectKey;
      readonly text: string;
      readonly deliveryMode?: PromptDeliveryMode;
    }
  | {
      readonly type: "stop";
      readonly subjectKey: SubjectKey;
    }
  | {
      readonly type: "settle";
      readonly subjectKey: SubjectKey;
    }
  | {
      readonly type: "unsettle";
      readonly subjectKey: SubjectKey;
    }
  | {
      readonly type: "approve";
      readonly subjectKey: SubjectKey;
      readonly turnId: string;
      readonly requestId: string;
      readonly decision: ApprovalDecision;
    }
  | {
      readonly type: "answer";
      readonly subjectKey: SubjectKey;
      readonly turnId: string;
      readonly requestId: string;
      readonly text?: string;
      readonly questionId?: string;
      readonly answers?: Readonly<Record<string, unknown>>;
    }
  | (StartThreadInput & {
      readonly type: "start";
    })
  | {
      readonly type: "resume";
      readonly subjectKey: SubjectKey;
      readonly prompt?: string;
    }
  | (ForkThreadInput & {
      readonly type: "fork";
    })
  | (HandoffThreadInput & {
      readonly type: "handoff";
    })
  | (PromoteScratchInput & {
      readonly type: "promote";
    })
  | {
      readonly type: "dismissRemediation";
      readonly subjectKey: SubjectKey;
      readonly requestId?: string;
    }
  | {
      readonly type: "snooze";
      readonly subjectKey: SubjectKey;
      readonly mode: SubjectSnoozeMode;
      readonly draft?: string;
    }
  | {
      readonly type: "updateSnoozeDraft";
      readonly subjectKey: SubjectKey;
      readonly draft: string;
    }
  | {
      readonly type: "cancelSnooze";
      readonly subjectKey: SubjectKey;
    }
  | {
      readonly type: "markSnoozeDelivered";
      readonly subjectKey: SubjectKey;
      readonly snoozeId?: string;
    };

export interface ProviderTarget {
  readonly providerId: string;
  readonly instanceId?: string;
}

export type ProviderInstanceMutationOperation = "create" | "upsert" | "remove";

export interface ProviderInstanceEnvironmentEntry {
  readonly name: string;
  readonly value: string;
  readonly sensitive?: boolean;
}

export interface ProviderInstanceLaunchConfig {
  readonly setupMode?: CompanionProviderSetupMode;
  readonly binaryPath?: string;
  readonly homePath?: string;
  readonly shadowHomePath?: string;
  readonly launchArgs?: string;
}

export type MutateProviderInstanceInput =
  | (ProviderInstanceLaunchConfig & {
      readonly operation: "create" | "upsert";
      readonly providerId: string;
      readonly instanceId: string;
      readonly displayName?: string;
      readonly accentColor?: string;
      readonly enabled?: boolean;
      readonly environment?: ReadonlyArray<ProviderInstanceEnvironmentEntry>;
      readonly config?: Readonly<Record<string, unknown>>;
    })
  | {
      readonly operation: "remove";
      readonly instanceId: string;
    };

export type ProviderAdminCommand =
  | (ProviderTarget &
      ProviderInstanceLaunchConfig & {
        readonly type: "configureProvider";
        readonly setupMode: CompanionProviderSetupMode;
      })
  | (MutateProviderInstanceInput & {
      readonly type: "mutateProviderInstance";
    })
  | (ProviderTarget & {
      readonly type: "authStart";
    })
  | (ProviderTarget & {
      readonly type: "authRespond";
      readonly flowId?: string;
      readonly interactionId?: string;
      readonly values: Readonly<Record<string, string>>;
    })
  | (ProviderTarget & {
      readonly type: "authCancel";
    })
  | (ProviderTarget & {
      readonly type: "authLogout";
    });

export type CompanionSettingsCommand =
  | {
      readonly type: "setDefaultProviderInstance";
      readonly providerInstanceId: string | null;
    }
  | {
      readonly type: "setScratchCleanup";
      readonly retention?: ScratchCleanupPolicy;
      readonly deleteNonEmpty?: boolean;
    }
  | {
      readonly type: "runScratchCleanup";
    };

export type CompanionCommand = SubjectCommand | ProviderAdminCommand | CompanionSettingsCommand;

export type CompanionCommandResult =
  | { readonly type: "acknowledged"; readonly subjectId: string }
  | { readonly type: "prompted"; readonly subjectId: string; readonly recreatedScratchFolder?: boolean }
  | { readonly type: "stopped"; readonly subjectId: string }
  | { readonly type: "approved"; readonly subjectId: string; readonly requestId: string }
  | {
      readonly type: "answered";
      readonly subjectId: string;
      readonly requestId: string;
      readonly turnId: string;
      readonly answers: Readonly<Record<string, unknown>>;
    }
  | { readonly type: "started"; readonly subjectKey: SubjectKey }
  | { readonly type: "resumed"; readonly subjectId: string; readonly recreatedScratchFolder?: boolean }
  | { readonly type: "settled"; readonly subjectId: string }
  | { readonly type: "unsettled"; readonly subjectId: string; readonly recreatedScratchFolder?: boolean }
  | { readonly type: "forked"; readonly subjectId: string; readonly subjectKey: SubjectKey }
  | {
      readonly type: "handed_off";
      readonly subjectId: string;
      readonly subjectKey: SubjectKey;
      readonly sourceSubjectId: string;
    }
  | ({ readonly type: "promoted"; readonly subjectId: string } & PromoteScratchResult)
  | { readonly type: "remediation_dismissed"; readonly subjectId: string; readonly requestId: string }
  | { readonly type: "snoozed"; readonly subjectId: string; readonly snooze: SubjectSnoozeSummary }
  | {
      readonly type: "snooze_draft_updated";
      readonly subjectId: string;
      readonly snooze: SubjectSnoozeSummary;
    }
  | {
      readonly type: "snooze_cancelled";
      readonly subjectId: string;
      readonly snooze: SubjectSnoozeSummary;
    }
  | {
      readonly type: "snooze_delivered";
      readonly subjectId: string;
      readonly snooze: SubjectSnoozeSummary;
    }
  | (ProviderTarget & {
      readonly type: "provider_configured";
      readonly setupMode: CompanionProviderSetupMode;
    })
  | {
      readonly type: "provider_instance_mutated";
      readonly operation: ProviderInstanceMutationOperation;
      readonly providerId?: string;
      readonly instanceId: string;
    }
  | (ProviderTarget & {
      readonly type: "auth_started";
      readonly authUrl?: string;
    })
  | (ProviderTarget & {
      readonly type: "auth_responded";
    })
  | (ProviderTarget & {
      readonly type: "auth_cancelled";
    })
  | (ProviderTarget & {
      readonly type: "auth_logged_out";
    })
  | {
      readonly type: "default_provider_instance_updated";
      readonly providerInstanceId?: string;
    }
  | {
      readonly type: "scratch_cleanup_updated";
      readonly scratchCleanup: ScratchCleanupSettings;
    }
  | {
      readonly type: "scratch_cleanup_completed";
      readonly summary: ScratchCleanupRunSummary;
    };

export type CompanionCommandErrorCode =
  | "subject_not_found"
  | "capability_unavailable"
  | "expired_attention_handle"
  | "turn_mismatch"
  | "identity_mismatch"
  | "ownership_rejected"
  | "engine_unavailable";

export class CompanionCommandError extends Error {
  readonly code: CompanionCommandErrorCode;

  constructor(code: CompanionCommandErrorCode, message: string) {
    super(message);
    this.name = "CompanionCommandError";
    this.code = code;
  }
}

export interface ProviderAdminCommandHandlers {
  readonly configureProvider?: (
    input: ProviderTarget & {
      readonly setupMode: CompanionProviderSetupMode;
      readonly binaryPath?: string;
      readonly homePath?: string;
      readonly shadowHomePath?: string;
      readonly launchArgs?: string;
    },
  ) => Promise<{ setupMode: CompanionProviderSetupMode; instanceId?: string }>;
  readonly mutateProviderInstance?: (
    input: MutateProviderInstanceInput,
  ) => Promise<{
    readonly operation: ProviderInstanceMutationOperation;
    readonly providerId?: string;
    readonly instanceId: string;
  }>;
  readonly authStart?: (
    input: ProviderTarget,
  ) => Promise<{ authUrl?: string; instanceId?: string }>;
  readonly authRespond?: (
    input: ProviderTarget & {
      readonly flowId?: string;
      readonly interactionId?: string;
      readonly values: Readonly<Record<string, string>>;
    },
  ) => Promise<{ instanceId?: string }>;
  readonly authCancel?: (input: ProviderTarget) => Promise<void>;
  readonly authLogout?: (input: ProviderTarget) => Promise<void>;
}

export type HistoryEntryKind =
  | "user_message"
  | "assistant_message"
  | "tool_activity"
  | "attention_request"
  | "system_notice";

export interface ThreadArtifact {
  readonly path: string;
  readonly operation?: string;
  readonly additions?: number;
  readonly deletions?: number;
}

export type InspectionDetailKind =
  | "attention_request"
  | "command_execution"
  | "file_change"
  | "turn_change"
  | "artifact";

export interface ThreadInspectionDetail {
  readonly subjectId: string;
  readonly kind: InspectionDetailKind;
  readonly itemId?: string;
  readonly requestId?: string;
  readonly turnId?: string;
  readonly summary: string;
  readonly prompt?: string;
  readonly command?: string;
  readonly output?: string;
  readonly diff?: string;
  readonly artifacts: ReadonlyArray<ThreadArtifact>;
}

export interface ThreadDetailTarget {
  readonly itemId?: string;
  readonly requestId?: string;
  readonly turnId?: string;
}

export interface GetThreadDetailInput extends ThreadDetailTarget {
  readonly subjectKey: SubjectKey;
}

export interface OpenArtifactInput {
  readonly subjectKey: SubjectKey;
  readonly path: string;
}

export interface OpenArtifactResult {
  readonly subjectId: string;
  readonly path: string;
  readonly resolvedPath: string;
}

export interface OpenDiffInput {
  readonly subjectKey: SubjectKey;
}

export interface OpenDiffResult {
  readonly subjectId: string;
  readonly workspaceDir: string;
}

export interface GetWorkspaceDirInput {
  readonly subjectKey: SubjectKey;
}

export interface GetWorkspaceDirResult {
  readonly subjectId: string;
  readonly workspaceDir: string;
}

export interface ThreadHistoryEntry {
  readonly id: string;
  readonly kind: HistoryEntryKind;
  readonly turnId?: string;
  readonly createdAt?: string;
  readonly status?: string;
  readonly toolType?: string;
  readonly summary: string;
  readonly markdown?: string;
  readonly attention?: AttentionRequest;
  readonly hasDetail?: boolean;
  readonly artifacts?: ReadonlyArray<ThreadArtifact>;
}

export interface ThreadHistoryPage {
  readonly subjectId: string;
  readonly entries: ReadonlyArray<ThreadHistoryEntry>;
  readonly nextCursor: string | null;
  readonly hasMore: boolean;
}

export interface GetThreadHistoryInput {
  readonly subjectKey: SubjectKey;
  readonly cursor?: string;
}

export interface HistoricalThreadSummary extends ThreadWorkspace {
  readonly id: string;
  readonly key: SubjectKey;
  readonly title: string;
  readonly providerId: string;
  readonly providerInstanceId: string;
  readonly model?: string;
  readonly observedAt?: string;
  readonly canResume: boolean;
}

export interface SearchHistoricalThreadsInput {
  readonly query?: string;
  readonly limit?: number;
}

export interface HistoricalThreadsResult {
  readonly threads: ReadonlyArray<HistoricalThreadSummary>;
  readonly total: number;
  readonly query: string;
}

export interface NewThreadContext {
  readonly lastLaunch?: LastLaunchConfig;
  readonly defaultProviderInstanceId?: string;
  readonly scratchWorkspaceDir: string;
  readonly historicalThreads: ReadonlyArray<HistoricalThreadSummary>;
}

export interface StartThreadHandlerResult {
  readonly subjectKey: SubjectKey;
  readonly model?: string;
  readonly projectTitle?: string;
}

export interface SubjectSourceCommandHandlers extends ProviderAdminCommandHandlers {
  readonly getScratchWorkspaceDir?: () => string;
  readonly prompt?: (
    subjectKey: SubjectKey,
    text: string,
    options?: { readonly deliveryMode?: PromptDeliveryMode | undefined },
  ) => Promise<void | { readonly recreatedScratchFolder?: boolean }>;
  readonly stop?: (subjectKey: SubjectKey) => Promise<void>;
  readonly settle?: (subjectKey: SubjectKey) => Promise<void>;
  readonly unsettle?: (
    subjectKey: SubjectKey,
  ) => Promise<void | { readonly recreatedScratchFolder?: boolean }>;
  readonly approve?: (input: {
    readonly subjectKey: SubjectKey;
    readonly turnId: string;
    readonly requestId: string;
    readonly decision: ApprovalDecision;
  }) => Promise<void>;
  readonly answer?: (input: {
    readonly subjectKey: SubjectKey;
    readonly turnId: string;
    readonly requestId: string;
    readonly text?: string;
    readonly questionId?: string;
    readonly answers?: Readonly<Record<string, unknown>>;
  }) => Promise<void>;
  readonly start?: (
    input: StartThreadInput & { readonly providerId: string },
  ) => Promise<SubjectKey | StartThreadHandlerResult>;
  readonly resume?: (input: {
    readonly subjectKey: SubjectKey;
    readonly prompt?: string;
  }) => Promise<void | { readonly recreatedScratchFolder?: boolean }>;
  readonly fork?: (input: ForkThreadInput) => Promise<SubjectKey>;
  readonly handoff?: (input: HandoffThreadInput) => Promise<SubjectKey>;
  readonly promote?: (input: PromoteScratchInput) => Promise<PromoteScratchResult>;
  readonly runScratchCleanup?: (
    policy: ScratchCleanupSettings,
  ) => Promise<ScratchCleanupRunSummary>;
  readonly getHistory?: (input: GetThreadHistoryInput) => Promise<ThreadHistoryPage>;
  readonly getDetail?: (input: GetThreadDetailInput) => Promise<ThreadInspectionDetail>;
  readonly resolveWorkspaceDir?: (subjectKey: SubjectKey) => Promise<string | undefined>;
  readonly recheckProvider?: (instanceId: string) => Promise<void> | void;
}

export interface CompanionLogEntry {
  readonly level: "info" | "warn" | "error";
  readonly message: string;
  readonly fields?: Readonly<Record<string, string | number | boolean>>;
}

export interface CompanionLaunchers {
  readonly openArtifact?: (filePath: string, workspaceDir: string) => Promise<void> | void;
  readonly openDiff?: (command: DiffCommandSpec, workspaceDir: string) => Promise<void> | void;
}

export interface CompanionOptions {
  /** Private atomic checkpoint; omitted for an in-memory companion. */
  readonly stateFile?: string;
  /** Atomic public presentation snapshot written for Quickshell/tray. */
  readonly snapshotFile?: string;
  /** Persistent Tomigarchy user/companion settings (~/.config/tomigarchy/companion-settings.json). */
  readonly settingsFile?: string;
  /** Dedicated Tomigarchy-managed scratch workspace directory for Blank chats. */
  readonly scratchWorkspaceDir?: string;
  /** Injectable desktop launchers for external artifact and diff commands. */
  readonly launchers?: CompanionLaunchers;
  readonly now?: () => Date;
  readonly engineMode?: CompanionEngineMode;
  readonly onLog?: (entry: CompanionLogEntry) => void;
  readonly onNotification?: (notification: CompanionReminderNotification) => void;
}

export interface EngineStatusUpdateOptions {
  readonly providerStatusSource?: ProviderStatusSource;
}

export interface Companion {
  getSnapshot(): CompanionSnapshot;
  getSettings(): CompanionSettings;
  getLastLaunchConfig(): LastLaunchConfig | undefined;
  getScratchWorkspaceDir(): string;
  getSnoozeDraft(subjectKey: SubjectKey): SnoozeDraftResult | undefined;
  searchHistoricalThreads(input?: SearchHistoricalThreadsInput): HistoricalThreadsResult;
  getNewThreadContext(input?: SearchHistoricalThreadsInput): NewThreadContext;
  subscribe(listener: (snapshot: CompanionSnapshot) => void): () => void;
  registerSourceHandlers(sourceId: string, handlers: SubjectSourceCommandHandlers): () => void;
  setEngineStatus(
    status: Partial<CompanionEngineStatus>,
    options?: EngineStatusUpdateOptions,
  ): void;
  ingestSourceSnapshot(input: SourceSnapshotInput): void;
  ingestSourceEvent(input: SourceEventInput): void;
  markSourceDisconnected(
    sourceId: string,
    options?: { readonly diagnostic?: string },
  ): void;
  dispatch(command: CompanionCommand): Promise<CompanionCommandResult>;
  getHistory(input: GetThreadHistoryInput): Promise<ThreadHistoryPage>;
  getDetail(input: GetThreadDetailInput): Promise<ThreadInspectionDetail>;
  openArtifact(input: OpenArtifactInput): Promise<OpenArtifactResult>;
  openDiff(input: OpenDiffInput): Promise<OpenDiffResult>;
  getWorkspaceDir(input: GetWorkspaceDirInput): Promise<GetWorkspaceDirResult>;
  dispose(): Promise<void>;
}
