export type WatchedSubjectKind = "agent-thread" | "application";

export interface SubjectKey {
  readonly environmentId: string;
  readonly kind: WatchedSubjectKind;
  readonly providerId: string;
  readonly providerInstanceId: string;
  readonly nativeId: string;
}

export type SubjectCoverage = "managed" | "observed" | "historical";
export type SubjectFreshness = "current" | "stale" | "unknown";
export type SubjectExecution = "running" | "idle" | "unknown";
export type TurnResult = "completed" | "failed" | "interrupted";
export type AttentionKind = "approval" | "answer";
export type SubjectCapability = "focus" | "acknowledge" | "prompt" | "approve" | "start" | "resume";

export interface AttentionRequest {
  readonly requestId: string;
  readonly kind: AttentionKind;
  readonly turnId?: string;
  readonly live: boolean;
  readonly summary?: string;
}

export interface UnreadOutcome {
  readonly turnId: string;
  readonly result: TurnResult;
  readonly unread: boolean;
}

export interface WatchedSubject {
  readonly schemaVersion: 1;
  readonly id: string;
  readonly key: SubjectKey;
  readonly parent?: SubjectKey;
  readonly kind: WatchedSubjectKind;
  readonly coverage: SubjectCoverage;
  readonly freshness: SubjectFreshness;
  readonly execution: SubjectExecution;
  readonly currentTurnId?: string;
  readonly attention: ReadonlyArray<AttentionRequest>;
  readonly unreadOutcome?: UnreadOutcome;
  readonly capabilities: ReadonlyArray<SubjectCapability>;
  readonly title: string;
  readonly workspaceLabel?: string;
  readonly focusTargetId?: string;
  readonly observedAt?: string;
}

export type CompanionPriorityState = "attention" | "failed" | "unread_outcome" | "running" | "idle";

export interface CompanionAggregateStatus {
  readonly priority: CompanionPriorityState;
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

export interface CompanionEngineStatus {
  readonly mode: CompanionEngineMode;
  readonly connected: boolean;
  readonly endpoint?: string;
  readonly environmentId?: string;
  readonly diagnostic?: string;
}

export interface CompanionSnapshot {
  readonly schemaVersion: 1;
  readonly revision: number;
  readonly generatedAt: string;
  readonly engine: CompanionEngineStatus;
  readonly aggregate: CompanionAggregateStatus;
  readonly subjects: ReadonlyArray<WatchedSubject>;
}

export interface SourceSubjectObservation {
  readonly key: SubjectKey;
  readonly parent?: SubjectKey;
  readonly coverage: SubjectCoverage;
  readonly freshness: SubjectFreshness;
  readonly execution: SubjectExecution;
  readonly currentTurnId?: string;
  readonly attention: ReadonlyArray<AttentionRequest>;
  readonly turnOutcome?: {
    readonly turnId: string;
    readonly result: TurnResult;
  };
  readonly capabilities: ReadonlyArray<Exclude<SubjectCapability, "acknowledge">>;
  readonly title: string;
  readonly workspaceLabel?: string;
  readonly focusTargetId?: string;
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

export type ApprovalDecision = "accept" | "acceptForSession" | "decline" | "cancel";

export type CompanionCommand =
  | {
      readonly type: "acknowledge";
      readonly subjectKey: SubjectKey;
    }
  | {
      readonly type: "focus";
      readonly subjectKey: SubjectKey;
    }
  | {
      readonly type: "prompt";
      readonly subjectKey: SubjectKey;
      readonly text: string;
    }
  | {
      readonly type: "approve";
      readonly subjectKey: SubjectKey;
      readonly turnId: string;
      readonly requestId: string;
      readonly decision: ApprovalDecision;
      readonly answers?: Readonly<Record<string, string | ReadonlyArray<string>>>;
    }
  | {
      readonly type: "start";
      readonly environmentId?: string;
      readonly providerId: string;
      readonly providerInstanceId?: string;
      readonly cwd: string;
      readonly prompt: string;
      readonly title?: string;
    }
  | {
      readonly type: "resume";
      readonly subjectKey: SubjectKey;
      readonly prompt?: string;
    };

export type CompanionCommandResult =
  | { readonly type: "acknowledged"; readonly subjectId: string }
  | { readonly type: "focused"; readonly subjectId: string }
  | { readonly type: "prompted"; readonly subjectId: string }
  | { readonly type: "approved"; readonly subjectId: string; readonly requestId: string }
  | { readonly type: "started"; readonly subjectKey: SubjectKey }
  | { readonly type: "resumed"; readonly subjectId: string };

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

export interface SubjectSourceCommandHandlers {
  readonly focus?: (subjectKey: SubjectKey, focusTargetId: string | undefined) => Promise<void>;
  readonly prompt?: (subjectKey: SubjectKey, text: string) => Promise<void>;
  readonly approve?: (input: {
    readonly subjectKey: SubjectKey;
    readonly turnId: string;
    readonly requestId: string;
    readonly decision: ApprovalDecision;
    readonly answers?: Readonly<Record<string, string | ReadonlyArray<string>>>;
  }) => Promise<void>;
  readonly start?: (input: {
    readonly environmentId?: string;
    readonly providerId: string;
    readonly providerInstanceId?: string;
    readonly cwd: string;
    readonly prompt: string;
    readonly title?: string;
  }) => Promise<SubjectKey>;
  readonly resume?: (input: {
    readonly subjectKey: SubjectKey;
    readonly prompt?: string;
  }) => Promise<void>;
}

export interface CompanionLogEntry {
  readonly level: "info" | "warn" | "error";
  readonly message: string;
  readonly fields?: Readonly<Record<string, string | number | boolean>>;
}

export interface CompanionOptions {
  /** Private atomic checkpoint; omitted for an in-memory companion. */
  readonly stateFile?: string;
  /** Atomic public presentation snapshot written for Quickshell/tray. */
  readonly snapshotFile?: string;
  readonly now?: () => Date;
  readonly engineMode?: CompanionEngineMode;
  readonly onLog?: (entry: CompanionLogEntry) => void;
}

export interface Companion {
  getSnapshot(): CompanionSnapshot;
  subscribe(listener: (snapshot: CompanionSnapshot) => void): () => void;
  registerSourceHandlers(sourceId: string, handlers: SubjectSourceCommandHandlers): () => void;
  setEngineStatus(status: Partial<CompanionEngineStatus>): void;
  ingestSourceSnapshot(input: SourceSnapshotInput): void;
  ingestSourceEvent(input: SourceEventInput): void;
  markSourceDisconnected(
    sourceId: string,
    options?: { readonly diagnostic?: string; readonly retainLocalFocus?: boolean },
  ): void;
  dispatch(command: CompanionCommand): Promise<CompanionCommandResult>;
  dispose(): Promise<void>;
}
