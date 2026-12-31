import {
  isAvatarArtStyle,
  isAvatarBuilderPresetId,
  isAvatarRowSet,
  launchAvatarBuilderThread,
  MAX_AVATAR_FRAME_SIZE,
  MIN_AVATAR_FRAME_SIZE,
  sanitizeThemePalette,
  type AvatarArtStyle,
  type AvatarBuilderPresetId,
  type AvatarBuilderRequest,
  type AvatarRowSet,
} from "./avatarBuilder.ts";
import { MAX_AVATAR_FPS, MIN_AVATAR_FPS } from "./avatarPack.ts";
import {
  normalizeAnswerMap,
  normalizeHistoricalLimit,
  parseSubjectIdToKey,
} from "./companion.ts";
import {
  resolveAndValidateWorkspaceDirectory,
  resolveXdgPaths,
} from "./paths.ts";
import {
  resolveProviderAdminTarget,
  supportsSetupMode,
} from "./providerIdentity.ts";
import {
  APPROVAL_DECISIONS,
  COMPANION_RUNTIME_MODES,
  START_THREAD_MODES,
  isApprovalDecision,
  isCompanionRuntimeMode,
  isScratchCleanupPolicy,
  isStartThreadMode,
  type ApprovalDecision,
  type Companion,
  type CompanionCommand,
  type CompanionProviderSetupMode,
  type CompanionRuntimeMode,
  type ForkThreadInput,
  type GetThreadDetailInput,
  type HandoffThreadInput,
  type MutateProviderInstanceInput,
  type PromptDeliveryMode,
  type ProviderInstanceEnvironmentEntry,
  type ProviderTarget,
  type ScratchCleanupPolicy,
  type StartThreadInput,
  type StartThreadMode,
  type SubjectKey,
  type SubjectSnoozeMode,
} from "./types.ts";

// ---------------------------------------------------------------------------
// Shared field decoders & validators
// ---------------------------------------------------------------------------

export function readTrimmedString(value: unknown): string {
  return value == null ? "" : String(value).trim();
}

export function parseApprovalDecision(value: unknown): ApprovalDecision | undefined {
  const decision = value === undefined || value === null || value === "" ? "accept" : String(value);
  return isApprovalDecision(decision) ? decision : undefined;
}

export function resolveStartWorkspaceCwd(
  mode: StartThreadMode | undefined,
  rawCwd: string,
): { ok: true; cwd?: string } | { ok: false; error: string } {
  if (mode === "blank") {
    return { ok: true };
  }
  const candidate = rawCwd || (mode === "same-as-last" ? "" : process.cwd());
  if (!candidate) {
    return { ok: true };
  }
  const dirCheck = resolveAndValidateWorkspaceDirectory(candidate);
  if (!dirCheck.ok) {
    return dirCheck;
  }
  return { ok: true, cwd: dirCheck.path };
}

function parseSubjectKey(
  req: { subjectId?: unknown },
  missingError: "missing_subject_id" | "invalid_subject_id" = "missing_subject_id",
): SubjectKey {
  const subjectId = typeof req.subjectId === "string" ? req.subjectId.trim() : "";
  if (!subjectId) {
    throw new Error(missingError);
  }
  const key = parseSubjectIdToKey(subjectId);
  if (!key) {
    throw new Error("invalid_subject_id");
  }
  return key;
}

function optionalEnum<T extends string>(
  raw: unknown,
  guard: (value: string) => value is T,
  errorCode: string,
): T | undefined {
  if (raw === undefined || raw === null || raw === "") {
    return undefined;
  }
  const value = readTrimmedString(raw);
  if (!guard(value)) {
    throw new Error(errorCode);
  }
  return value;
}

function optionalIntInRange(
  raw: unknown,
  min: number,
  max: number,
  errorCode: string,
): number | undefined {
  if (raw === undefined || raw === null || raw === "") {
    return undefined;
  }
  const num = Number(raw);
  if (!Number.isInteger(num) || num < min || num > max) {
    throw new Error(errorCode);
  }
  return num;
}

function optionalFiniteInRange(
  raw: unknown,
  min: number,
  max: number,
  errorCode: string,
): number | undefined {
  if (raw === undefined || raw === null || raw === "") {
    return undefined;
  }
  const num = Number(raw);
  if (!Number.isFinite(num) || num < min || num > max) {
    throw new Error(errorCode);
  }
  return num;
}

function optionalBoolean(raw: unknown, errorCode: string): boolean | undefined {
  if (raw === undefined || raw === null) {
    return undefined;
  }
  if (typeof raw !== "boolean") {
    throw new Error(errorCode);
  }
  return raw;
}

function decodeProviderTargetInput(req: Record<string, unknown>): {
  readonly providerId?: string;
  readonly instanceId?: string;
} {
  return {
    ...(req.providerId ? { providerId: String(req.providerId) } : {}),
    ...(req.instanceId ? { instanceId: String(req.instanceId) } : {}),
  };
}

function resolveTargetForCompanion(
  companion: Companion,
  target: { readonly providerId?: string; readonly instanceId?: string },
): ProviderTarget {
  return resolveProviderAdminTarget(
    target,
    companion.getSnapshot().engine.providers ?? [],
  );
}

// ---------------------------------------------------------------------------
// Wire request decoders
// ---------------------------------------------------------------------------

export function decodeSubjectKeyRequest(req: Record<string, unknown>): {
  readonly subjectKey: SubjectKey;
} {
  return { subjectKey: parseSubjectKey(req, "missing_subject_id") };
}

function decodeRequiredSubjectKeyRequest(req: Record<string, unknown>): {
  readonly subjectKey: SubjectKey;
} {
  return { subjectKey: parseSubjectKey(req, "invalid_subject_id") };
}

export const decodeOpenDiffRequest = decodeSubjectKeyRequest;

function decodeStartRequest(req: Record<string, unknown>): Omit<StartThreadInput, "environmentId"> {
  const mode = optionalEnum(req.mode, isStartThreadMode, "invalid_start_mode");
  const cwdCheck = resolveStartWorkspaceCwd(mode, readTrimmedString(req.cwd));
  if (!cwdCheck.ok) {
    throw new Error(cwdCheck.error);
  }
  const resolvedCwd = cwdCheck.cwd;
  const workspaceId = readTrimmedString(req.workspaceId);
  const providerId = readTrimmedString(req.providerId);
  if (req.providerInstanceId !== undefined && req.providerInstanceId !== null) {
    if (readTrimmedString(req.providerInstanceId).length === 0) {
      throw new Error("invalid_provider_instance_id");
    }
  }
  const providerInstanceId = readTrimmedString(req.providerInstanceId);
  const runtimeMode = optionalEnum(
    req.runtimeMode,
    isCompanionRuntimeMode,
    "invalid_runtime_mode",
  );
  return {
    ...(mode !== undefined ? { mode } : {}),
    ...(resolvedCwd !== undefined ? { cwd: resolvedCwd } : {}),
    ...(workspaceId && mode !== "blank" ? { workspaceId } : {}),
    prompt: String(req.prompt || ""),
    ...(req.title ? { title: String(req.title) } : {}),
    ...(providerId ? { providerId } : {}),
    ...(providerInstanceId ? { providerInstanceId } : {}),
    ...(runtimeMode ? { runtimeMode } : {}),
    ...(req.model !== undefined ? { model: readTrimmedString(req.model) } : {}),
    ...(req.thinking !== undefined ? { thinking: readTrimmedString(req.thinking) } : {}),
  };
}

function decodePromptRequest(req: Record<string, unknown>): {
  readonly subjectKey: SubjectKey;
  readonly text: string;
  readonly deliveryMode?: PromptDeliveryMode;
} {
  const subjectKey = parseSubjectKey(req);
  const rawMode = req.deliveryMode;
  if (
    rawMode !== undefined &&
    rawMode !== null &&
    rawMode !== "" &&
    rawMode !== "queue" &&
    rawMode !== "steer"
  ) {
    throw new Error("invalid_delivery_mode");
  }
  const deliveryMode =
    rawMode === "queue" ? "queue" : rawMode === "steer" ? "steer" : undefined;
  return {
    subjectKey,
    text: String(req.text || req.message || ""),
    ...(deliveryMode ? { deliveryMode } : {}),
  };
}

function decodeApproveRequest(req: Record<string, unknown>): {
  readonly subjectKey: SubjectKey;
  readonly turnId: string;
  readonly requestId: string;
  readonly decision: ApprovalDecision;
} {
  const subjectKey = parseSubjectKey(req);
  const decision = parseApprovalDecision(req.decision);
  if (!decision) {
    throw new Error("invalid_decision");
  }
  return {
    subjectKey,
    turnId: String(req.turnId || ""),
    requestId: String(req.requestId || ""),
    decision,
  };
}

export function decodeAnswerRequest(req: Record<string, unknown>): {
  subjectKey: SubjectKey;
  turnId: string;
  requestId: string;
  text: string;
  questionId?: string;
  answers?: Record<string, unknown>;
} {
  const subjectKey = parseSubjectKey(req);
  const text = String(req.answer ?? req.text ?? "");
  const questionId = req.questionId ? String(req.questionId) : undefined;
  const answers = normalizeAnswerMap(
    text,
    questionId,
    req.answers as Record<string, unknown> | undefined,
  );
  return {
    subjectKey,
    turnId: String(req.turnId || ""),
    requestId: String(req.requestId || ""),
    text,
    ...(questionId !== undefined ? { questionId } : {}),
    answers: answers as Record<string, unknown>,
  };
}

function decodeResumeRequest(req: Record<string, unknown>): {
  readonly subjectKey: SubjectKey;
  readonly prompt?: string;
} {
  const subjectKey = parseSubjectKey(req);
  return {
    subjectKey,
    ...(req.prompt ? { prompt: String(req.prompt) } : {}),
  };
}

function decodeForkRequest(req: Record<string, unknown>): ForkThreadInput {
  const subjectKey = parseSubjectKey(req);
  const providerId = readTrimmedString(req.providerId);
  const providerInstanceId = readTrimmedString(req.providerInstanceId ?? req.instanceId);
  const title = readTrimmedString(req.title);
  return {
    subjectKey,
    ...(providerId ? { providerId } : {}),
    ...(providerInstanceId ? { providerInstanceId } : {}),
    ...(title ? { title } : {}),
  };
}

function decodeHandoffRequest(req: Record<string, unknown>): HandoffThreadInput {
  const subjectKey = parseSubjectKey(req);
  const prompt = typeof req.prompt === "string" ? req.prompt.trim() : "";
  if (!prompt) {
    throw new Error("missing_handoff_prompt");
  }
  const providerInstanceId = readTrimmedString(req.providerInstanceId ?? req.instanceId);
  if (!providerInstanceId) {
    throw new Error("missing_handoff_instance_id");
  }
  const providerId = readTrimmedString(req.providerId);
  const model = readTrimmedString(req.model);
  const thinking = readTrimmedString(req.thinking);
  return {
    subjectKey,
    prompt,
    providerInstanceId,
    ...(providerId ? { providerId } : {}),
    ...(model ? { model } : {}),
    ...(thinking ? { thinking } : {}),
  };
}

function decodePromoteRequest(req: Record<string, unknown>): {
  readonly subjectKey: SubjectKey;
  readonly name?: string;
  readonly destinationDir?: string;
} {
  const subjectKey = parseSubjectKey(req);
  const name = typeof req.name === "string" ? req.name.trim() : "";
  const destinationDir =
    typeof req.destinationDir === "string"
      ? req.destinationDir
      : typeof req.destination === "string"
        ? req.destination
        : "";
  return {
    subjectKey,
    ...(name.length > 0 ? { name } : {}),
    ...(destinationDir.length > 0 ? { destinationDir } : {}),
  };
}

function decodeDismissRemediationRequest(req: Record<string, unknown>): {
  readonly subjectKey: SubjectKey;
  readonly requestId?: string;
} {
  const subjectKey = parseSubjectKey(req);
  const requestId = readTrimmedString(req.requestId);
  return {
    subjectKey,
    ...(requestId ? { requestId } : {}),
  };
}

function decodeSnoozeRequest(req: Record<string, unknown>): {
  readonly subjectKey: SubjectKey;
  readonly mode: SubjectSnoozeMode;
  readonly draft?: string;
} {
  const subjectKey = parseSubjectKey(req);
  const rawMode = readTrimmedString(req.mode || "remind");
  if (rawMode !== "remind" && rawMode !== "auto_send") {
    throw new Error("invalid_snooze_mode");
  }
  const hasDraft = req.draft !== undefined && req.draft !== null;
  if (hasDraft && typeof req.draft !== "string") {
    throw new Error("invalid_snooze_draft");
  }
  return {
    subjectKey,
    mode: rawMode,
    ...(hasDraft ? { draft: req.draft as string } : {}),
  };
}

function decodeUpdateSnoozeDraftRequest(req: Record<string, unknown>): {
  readonly subjectKey: SubjectKey;
  readonly draft: string;
} {
  const subjectKey = parseSubjectKey(req);
  if (typeof req.draft !== "string") {
    throw new Error("invalid_snooze_draft");
  }
  return {
    subjectKey,
    draft: req.draft,
  };
}

function decodeMarkSnoozeDeliveredRequest(req: Record<string, unknown>): {
  readonly subjectKey: SubjectKey;
  readonly snoozeId?: string;
} {
  const subjectKey = parseSubjectKey(req);
  const snoozeId = readTrimmedString(req.snoozeId);
  return {
    subjectKey,
    ...(snoozeId ? { snoozeId } : {}),
  };
}

function decodeAvatarGenerateRequest(req: Record<string, unknown>): AvatarBuilderRequest {
  const prompt = readTrimmedString(req.prompt);
  if (!prompt) {
    throw new Error("missing_avatar_prompt");
  }
  const displayName = readTrimmedString(req.displayName ?? req.name);
  const preset: AvatarBuilderPresetId | undefined = optionalEnum(
    req.preset,
    isAvatarBuilderPresetId,
    "invalid_avatar_preset",
  );
  const artStyle: AvatarArtStyle | undefined = optionalEnum(
    req.artStyle,
    isAvatarArtStyle,
    "invalid_avatar_art_style",
  );
  const rowSet: AvatarRowSet | undefined = optionalEnum(
    req.rowSet,
    isAvatarRowSet,
    "invalid_avatar_row_set",
  );
  const frameWidth = optionalIntInRange(
    req.frameWidth,
    MIN_AVATAR_FRAME_SIZE,
    MAX_AVATAR_FRAME_SIZE,
    "invalid_avatar_frame_width",
  );
  const frameHeight = optionalIntInRange(
    req.frameHeight,
    MIN_AVATAR_FRAME_SIZE,
    MAX_AVATAR_FRAME_SIZE,
    "invalid_avatar_frame_height",
  );
  const fps = optionalFiniteInRange(req.fps, MIN_AVATAR_FPS, MAX_AVATAR_FPS, "invalid_avatar_fps");
  const smooth = optionalBoolean(req.smooth, "invalid_avatar_smooth");
  const seedFromOmarchyTheme = req.seedFromOmarchyTheme === true;
  const themePalette = sanitizeThemePalette(req.themePalette);
  const providerId = readTrimmedString(req.providerId);
  const providerInstanceId = readTrimmedString(req.providerInstanceId ?? req.instanceId);
  const model = readTrimmedString(req.model);
  const runtimeMode = optionalEnum(
    req.runtimeMode,
    isCompanionRuntimeMode,
    "invalid_runtime_mode",
  );

  return {
    prompt,
    ...(displayName ? { displayName } : {}),
    ...(preset !== undefined ? { preset } : {}),
    ...(artStyle !== undefined ? { artStyle } : {}),
    ...(rowSet !== undefined ? { rowSet } : {}),
    ...(frameWidth !== undefined ? { frameWidth } : {}),
    ...(frameHeight !== undefined ? { frameHeight } : {}),
    ...(fps !== undefined ? { fps } : {}),
    ...(smooth !== undefined ? { smooth } : {}),
    seedFromOmarchyTheme,
    ...(themePalette ? { themePalette } : {}),
    ...(providerId ? { providerId } : {}),
    ...(providerInstanceId ? { providerInstanceId } : {}),
    ...(model ? { model } : {}),
    ...(runtimeMode ? { runtimeMode } : {}),
  };
}

function decodeMutateProviderInstanceRequest(
  req: Record<string, unknown>,
): MutateProviderInstanceInput {
  const operation = readTrimmedString(req.operation);
  if (operation !== "create" && operation !== "upsert" && operation !== "remove") {
    throw new Error("invalid_mutation_operation");
  }
  const instanceId = readTrimmedString(req.instanceId);
  if (!instanceId) {
    throw new Error("missing_instance_id");
  }
  if (operation === "remove") {
    return { operation: "remove", instanceId };
  }

  const providerId = readTrimmedString(req.providerId);
  if (!providerId) {
    throw new Error("missing_provider_id");
  }

  const displayName = readTrimmedString(req.displayName);
  const accentColor = readTrimmedString(req.accentColor);
  const binaryPath = readTrimmedString(req.binaryPath);
  const homePath = readTrimmedString(req.homePath);
  const shadowHomePath = readTrimmedString(req.shadowHomePath);
  const launchArgs = readTrimmedString(req.launchArgs);

  let setupMode: CompanionProviderSetupMode | undefined;
  if (req.setupMode !== undefined && req.setupMode !== null && req.setupMode !== "") {
    if (req.setupMode !== "existing" && req.setupMode !== "managed") {
      throw new Error("invalid_setup_mode");
    }
    setupMode = req.setupMode;
  }

  const enabled = optionalBoolean(req.enabled, "invalid_enabled_flag");

  let environment: ProviderInstanceEnvironmentEntry[] | undefined;
  if (req.environment !== undefined && req.environment !== null) {
    if (!Array.isArray(req.environment)) {
      throw new Error("invalid_environment");
    }
    environment = req.environment.map((entry) => {
      if (!entry || typeof entry !== "object") {
        throw new Error("invalid_environment_entry");
      }
      const record = entry as Record<string, unknown>;
      const name = readTrimmedString(record.name);
      if (!name || typeof record.value !== "string") {
        throw new Error("invalid_environment_entry");
      }
      if (record.sensitive !== undefined && typeof record.sensitive !== "boolean") {
        throw new Error("invalid_environment_entry");
      }
      return {
        name,
        value: record.value,
        sensitive: record.sensitive ?? true,
      };
    });
  }

  let config: Readonly<Record<string, unknown>> | undefined;
  if (req.config !== undefined && req.config !== null) {
    if (typeof req.config !== "object" || Array.isArray(req.config)) {
      throw new Error("invalid_provider_config");
    }
    config = req.config as Readonly<Record<string, unknown>>;
  }

  return {
    operation,
    providerId,
    instanceId,
    ...(displayName ? { displayName } : {}),
    ...(accentColor ? { accentColor } : {}),
    ...(enabled !== undefined ? { enabled } : {}),
    ...(setupMode !== undefined ? { setupMode } : {}),
    ...(binaryPath ? { binaryPath } : {}),
    ...(homePath ? { homePath } : {}),
    ...(shadowHomePath ? { shadowHomePath } : {}),
    ...(launchArgs ? { launchArgs } : {}),
    ...(environment !== undefined ? { environment } : {}),
    ...(config !== undefined ? { config } : {}),
  };
}

function decodeSetDefaultProviderInstanceRequest(req: Record<string, unknown>): {
  readonly providerInstanceId: string | null;
} {
  if (req.providerInstanceId === null || req.clear === true) {
    return { providerInstanceId: null };
  }
  if (typeof req.providerInstanceId !== "string") {
    throw new Error("invalid_provider_instance_id");
  }
  const trimmed = req.providerInstanceId.trim();
  if (!trimmed) {
    throw new Error("invalid_provider_instance_id");
  }
  return { providerInstanceId: trimmed };
}

function decodeSetScratchCleanupRequest(req: Record<string, unknown>): {
  readonly retention?: ScratchCleanupPolicy;
  readonly deleteNonEmpty?: boolean;
} {
  let retention: ScratchCleanupPolicy | undefined;
  if (req.retention !== undefined) {
    const raw =
      typeof req.retention === "string" && /^\d+$/u.test(req.retention.trim())
        ? Number(req.retention.trim())
        : req.retention;
    if (!isScratchCleanupPolicy(raw)) {
      throw new Error("invalid_scratch_cleanup_retention");
    }
    retention = raw;
  }

  let deleteNonEmpty: boolean | undefined;
  if (req.deleteNonEmpty !== undefined) {
    if (typeof req.deleteNonEmpty !== "boolean") {
      throw new Error("invalid_scratch_cleanup_delete_non_empty");
    }
    deleteNonEmpty = req.deleteNonEmpty;
  }

  if (retention === undefined && deleteNonEmpty === undefined) {
    throw new Error("missing_scratch_cleanup_fields");
  }

  return {
    ...(retention !== undefined ? { retention } : {}),
    ...(deleteNonEmpty !== undefined ? { deleteNonEmpty } : {}),
  };
}

function decodeGetHistoryRequest(req: Record<string, unknown>): {
  readonly subjectKey: SubjectKey;
  readonly cursor?: string;
} {
  const subjectKey = parseSubjectKey(req);
  const rawCursor = typeof req.cursor === "string" ? req.cursor.trim() : "";
  return {
    subjectKey,
    ...(rawCursor.length > 0 ? { cursor: rawCursor } : {}),
  };
}

function decodeSearchHistoricalRequest(req: Record<string, unknown>): {
  readonly query?: string;
  readonly limit?: number;
} {
  const query = typeof req.query === "string" ? req.query.trim() : "";
  const limit = normalizeHistoricalLimit(req.limit);
  return {
    ...(query.length > 0 ? { query } : {}),
    ...(limit !== undefined ? { limit } : {}),
  };
}

function decodeGetDetailRequest(req: Record<string, unknown>): GetThreadDetailInput {
  const subjectKey = parseSubjectKey(req);
  const itemId = typeof req.itemId === "string" ? req.itemId.trim() : "";
  const requestId = typeof req.requestId === "string" ? req.requestId.trim() : "";
  const turnId = typeof req.turnId === "string" ? req.turnId.trim() : "";
  return {
    subjectKey,
    ...(itemId.length > 0 ? { itemId } : {}),
    ...(requestId.length > 0 ? { requestId } : {}),
    ...(turnId.length > 0 ? { turnId } : {}),
  };
}

function decodeOpenArtifactRequest(req: Record<string, unknown>): {
  readonly subjectKey: SubjectKey;
  readonly path: string;
} {
  const subjectKey = parseSubjectKey(req);
  const artifactPath = typeof req.path === "string" ? req.path.trim() : "";
  if (!artifactPath) {
    throw new Error("missing_artifact_path");
  }
  return { subjectKey, path: artifactPath };
}

function decodeEmptyRequest(): Record<string, never> {
  return {};
}

// ---------------------------------------------------------------------------
// Daemon command registry
// ---------------------------------------------------------------------------

export interface DaemonCommandSpec<TInput = unknown> {
  readonly kind: "dispatch" | "query" | "action";
  readonly decode: (req: Record<string, unknown>) => TInput;
  readonly execute: (
    companion: Companion,
    input: TInput,
    rawReq: Record<string, unknown>,
  ) => Promise<Record<string, unknown>> | Record<string, unknown>;
}

async function wrapResult(
  action: () => Promise<unknown> | unknown,
): Promise<Record<string, unknown>> {
  const result = await action();
  return { ok: true, result };
}

function dispatchSpec<TInput>(
  decode: (req: Record<string, unknown>) => TInput,
  toCommand: (input: TInput, companion: Companion) => CompanionCommand,
): DaemonCommandSpec<TInput> {
  return {
    kind: "dispatch",
    decode,
    execute: (companion, input) => wrapResult(() => companion.dispatch(toCommand(input, companion))),
  };
}

function subjectDispatchSpec(
  type: "acknowledge" | "stop" | "settle" | "unsettle" | "cancelSnooze",
  missingError: "missing_subject_id" | "invalid_subject_id" = "invalid_subject_id",
): DaemonCommandSpec<{ readonly subjectKey: SubjectKey }> {
  return dispatchSpec(
    missingError === "invalid_subject_id"
      ? decodeRequiredSubjectKeyRequest
      : decodeSubjectKeyRequest,
    ({ subjectKey }) => ({ type, subjectKey }),
  );
}

function providerAuthSpec(
  type: "authStart" | "authCancel" | "authLogout",
): DaemonCommandSpec<{ readonly providerId?: string; readonly instanceId?: string }> {
  return dispatchSpec(decodeProviderTargetInput, (target, companion) => ({
    type,
    ...resolveTargetForCompanion(companion, target),
  }));
}

function actionSpec<TInput>(
  decode: (req: Record<string, unknown>) => TInput,
  run: (companion: Companion, input: TInput) => Promise<unknown> | unknown,
): DaemonCommandSpec<TInput> {
  return {
    kind: "action",
    decode,
    execute: (companion, input) => wrapResult(() => run(companion, input)),
  };
}

function querySpec<TInput>(
  decode: (req: Record<string, unknown>) => TInput,
  execute: (
    companion: Companion,
    input: TInput,
    rawReq: Record<string, unknown>,
  ) => Promise<Record<string, unknown>> | Record<string, unknown>,
): DaemonCommandSpec<TInput> {
  return { kind: "query", decode, execute };
}

export const DAEMON_COMMANDS = {
  // Subject dispatch commands
  acknowledge: subjectDispatchSpec("acknowledge", "invalid_subject_id"),
  start: dispatchSpec(decodeStartRequest, (input) => ({ type: "start", ...input })),
  prompt: dispatchSpec(decodePromptRequest, (input) => ({ type: "prompt", ...input })),
  stop: subjectDispatchSpec("stop", "invalid_subject_id"),
  settle: subjectDispatchSpec("settle", "invalid_subject_id"),
  unsettle: subjectDispatchSpec("unsettle", "invalid_subject_id"),
  approve: dispatchSpec(decodeApproveRequest, (input) => ({ type: "approve", ...input })),
  answer: dispatchSpec(decodeAnswerRequest, (input) => ({ type: "answer", ...input })),
  resume: dispatchSpec(decodeResumeRequest, (input) => ({ type: "resume", ...input })),
  fork: dispatchSpec(decodeForkRequest, (input) => ({ type: "fork", ...input })),
  handoff: dispatchSpec(decodeHandoffRequest, (input) => ({ type: "handoff", ...input })),
  promote: dispatchSpec(decodePromoteRequest, (input) => ({ type: "promote", ...input })),
  dismissRemediation: dispatchSpec(decodeDismissRemediationRequest, (input) => ({
    type: "dismissRemediation",
    ...input,
  })),
  snooze: dispatchSpec(decodeSnoozeRequest, (input) => ({ type: "snooze", ...input })),
  updateSnoozeDraft: dispatchSpec(decodeUpdateSnoozeDraftRequest, (input) => ({
    type: "updateSnoozeDraft",
    ...input,
  })),
  cancelSnooze: subjectDispatchSpec("cancelSnooze", "missing_subject_id"),
  markSnoozeDelivered: dispatchSpec(decodeMarkSnoozeDeliveredRequest, (input) => ({
    type: "markSnoozeDelivered",
    ...input,
  })),

  // Provider admin dispatch commands
  configureProvider: dispatchSpec(
    (req) => ({
      target: decodeProviderTargetInput(req),
      setupMode: (req.setupMode === "managed" ? "managed" : "existing") as CompanionProviderSetupMode,
      ...(req.binaryPath ? { binaryPath: String(req.binaryPath) } : {}),
      ...(req.homePath ? { homePath: String(req.homePath) } : {}),
      ...(req.shadowHomePath ? { shadowHomePath: String(req.shadowHomePath) } : {}),
      ...(req.launchArgs ? { launchArgs: String(req.launchArgs) } : {}),
    }),
    ({ target, ...rest }, companion) => ({
      type: "configureProvider",
      ...resolveTargetForCompanion(companion, target),
      ...rest,
    }),
  ),
  mutateProviderInstance: dispatchSpec(decodeMutateProviderInstanceRequest, (input) => ({
    type: "mutateProviderInstance",
    ...input,
  })),
  authStart: providerAuthSpec("authStart"),
  authRespond: dispatchSpec(
    (req) => {
      const target = decodeProviderTargetInput(req);
      const flowId = typeof req.flowId === "string" && req.flowId.trim() ? req.flowId.trim() : undefined;
      const interactionId =
        typeof req.interactionId === "string" && req.interactionId.trim()
          ? req.interactionId.trim()
          : undefined;
      const values: Record<string, string> = {};
      if (req.values && typeof req.values === "object" && !Array.isArray(req.values)) {
        for (const [k, v] of Object.entries(req.values as Record<string, unknown>)) {
          const key = k.trim();
          if (!key || typeof v !== "string") continue;
          const val = v.trim();
          if (val) values[key] = val;
        }
      } else if (typeof req.code === "string" && req.code.trim()) {
        values.code = req.code.trim();
      }
      if (Object.keys(values).length === 0) {
        throw new Error("invalid_auth_response");
      }
      return {
        target,
        ...(flowId ? { flowId } : {}),
        ...(interactionId ? { interactionId } : {}),
        values,
      };
    },
    ({ target, ...rest }, companion) => ({
      type: "authRespond",
      ...resolveTargetForCompanion(companion, target),
      ...rest,
    }),
  ),
  authCancel: providerAuthSpec("authCancel"),
  authLogout: providerAuthSpec("authLogout"),

  // Settings dispatch commands
  setDefaultProviderInstance: dispatchSpec(decodeSetDefaultProviderInstanceRequest, (input) => ({
    type: "setDefaultProviderInstance",
    providerInstanceId: input.providerInstanceId,
  })),
  setScratchCleanup: dispatchSpec(decodeSetScratchCleanupRequest, (input) => ({
    type: "setScratchCleanup",
    ...input,
  })),
  runScratchCleanup: dispatchSpec(decodeEmptyRequest, () => ({ type: "runScratchCleanup" })),

  // Action commands (non-dispatch mutations/launchers returning { ok: true, result })
  avatarGenerate: actionSpec(decodeAvatarGenerateRequest, (companion, request) => {
    const xdg = resolveXdgPaths();
    return launchAvatarBuilderThread({
      companion,
      request,
      studioDir: xdg.avatarStudioDir,
      userAvatarsDir: xdg.userAvatarsDir,
    });
  }),
  openArtifact: actionSpec(decodeOpenArtifactRequest, (companion, input) =>
    companion.openArtifact(input),
  ),
  openDiff: actionSpec(decodeOpenDiffRequest, (companion, input) => companion.openDiff(input)),

  // Query commands (custom response envelopes)
  getSnoozeDraft: querySpec(decodeSubjectKeyRequest, (companion, { subjectKey }, rawReq) => {
    const result = companion.getSnoozeDraft(subjectKey);
    return {
      ok: true,
      subjectId: result?.subjectId ?? String(rawReq.subjectId || ""),
      draft: result ? result.draft : null,
      snooze: result ? result.snooze : null,
    };
  }),
  getSettings: querySpec(decodeEmptyRequest, (companion) => ({
    ok: true,
    settings: companion.getSettings(),
  })),
  getSnapshot: querySpec(decodeEmptyRequest, (companion) => ({
    ok: true,
    snapshot: companion.getSnapshot(),
  })),
  getHistory: querySpec(decodeGetHistoryRequest, async (companion, input) => ({
    ok: true,
    history: await companion.getHistory(input),
  })),
  searchHistorical: querySpec(decodeSearchHistoricalRequest, (companion, input) => ({
    ok: true,
    historical: companion.searchHistoricalThreads(input),
  })),
  getNewThreadContext: querySpec(decodeSearchHistoricalRequest, (companion, input) => ({
    ok: true,
    context: companion.getNewThreadContext(input),
  })),
  getDetail: querySpec(decodeGetDetailRequest, async (companion, input) => ({
    ok: true,
    detail: await companion.getDetail(input),
  })),
  getWorkspace: querySpec(decodeSubjectKeyRequest, async (companion, input) => ({
    ok: true,
    ...(await companion.getWorkspaceDir(input)),
  })),
  status: querySpec(decodeEmptyRequest, (companion) => ({
    ok: true,
    engine: companion.getSnapshot().engine,
  })),
} as const satisfies Record<string, DaemonCommandSpec<any>>;

export type DaemonCommandName = keyof typeof DAEMON_COMMANDS;

export const DAEMON_COMMAND_NAMES = Object.keys(
  DAEMON_COMMANDS,
) as ReadonlyArray<DaemonCommandName>;

// Compile-time guard: every CompanionCommand["type"] must be registered in DAEMON_COMMANDS.
type MissingCompanionCommands = Exclude<CompanionCommand["type"], DaemonCommandName>;
const _assertAllCompanionCommandsRegistered: MissingCompanionCommands extends never ? true : never =
  true;
void _assertAllCompanionCommandsRegistered;

export function getDaemonCommandSpec(
  name: string,
): DaemonCommandSpec<any> | undefined {
  return Object.hasOwn(DAEMON_COMMANDS, name)
    ? DAEMON_COMMANDS[name as DaemonCommandName]
    : undefined;
}

export async function executeDaemonCommand(
  companion: Companion,
  req: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  try {
    const command = typeof req.command === "string" ? req.command : "";
    const spec = getDaemonCommandSpec(command);
    if (!spec) {
      return { ok: false, error: "unknown_command" };
    }
    const decoded = spec.decode(req);
    return await spec.execute(companion, decoded, req);
  } catch (err: any) {
    return { ok: false, error: err?.message || String(err) };
  }
}

// ---------------------------------------------------------------------------
// CLI command parsers & registry
// ---------------------------------------------------------------------------

export type ParsedCliCommand =
  | { readonly ok: true; readonly payload: Record<string, unknown> }
  | { readonly ok: false; readonly usage: string };

export type ParsedAuthCliCommand = ParsedCliCommand;
export type ParsedProviderCliCommand = ParsedCliCommand;

function validateCliSubjectId(
  arg: string | undefined,
  usage: string,
): { readonly ok: true; readonly subjectId: string } | { readonly ok: false; readonly usage: string } {
  if (!arg) {
    return { ok: false, usage };
  }
  if (!parseSubjectIdToKey(arg)) {
    return { ok: false, usage: `Invalid subject ID format: "${arg}".\n${usage}` };
  }
  return { ok: true, subjectId: arg };
}

function readFlagValue(arg: string, prefixes: ReadonlyArray<string>): string | undefined {
  for (const prefix of prefixes) {
    if (arg.startsWith(prefix)) {
      return arg.slice(prefix.length);
    }
  }
  return undefined;
}

const PROVIDER_CLI_USAGE =
  "Usage: tomigarchy [companion] provider <list|status|create|upsert|remove|default> ...";

export function parseScratchCleanupCliArgs(
  subcommand: string,
  restArgs: ReadonlyArray<string>,
): ParsedCliCommand {
  const usage =
    "Usage: tomigarchy [companion] scratch-cleanup <get|set|run> [--retention=never|7|30|60|90] [--delete-non-empty=true|false]";
  if (!subcommand || subcommand === "get" || subcommand === "status") {
    return { ok: true, payload: { command: "getSettings" } };
  }
  if (subcommand === "run") {
    if (restArgs.length > 0) {
      return { ok: false, usage: "Usage: tomigarchy [companion] scratch-cleanup run" };
    }
    return { ok: true, payload: { command: "runScratchCleanup" } };
  }
  if (subcommand === "set") {
    let retention: ScratchCleanupPolicy | undefined;
    let deleteNonEmpty: boolean | undefined;
    for (const arg of restArgs) {
      const rawRetention = readFlagValue(arg, ["--retention="]);
      if (rawRetention !== undefined) {
        const val = rawRetention.trim().toLowerCase();
        const candidate: unknown = /^\d+$/u.test(val) ? Number(val) : val;
        if (!isScratchCleanupPolicy(candidate)) {
          return { ok: false, usage };
        }
        retention = candidate;
        continue;
      }
      const rawDeleteNonEmpty = readFlagValue(arg, ["--delete-non-empty="]);
      if (rawDeleteNonEmpty !== undefined) {
        const val = rawDeleteNonEmpty.trim().toLowerCase();
        if (val === "true" || val === "1" || val === "on") {
          deleteNonEmpty = true;
        } else if (val === "false" || val === "0" || val === "off") {
          deleteNonEmpty = false;
        } else {
          return { ok: false, usage };
        }
        continue;
      }
      return { ok: false, usage };
    }
    if (retention === undefined && deleteNonEmpty === undefined) {
      return { ok: false, usage };
    }
    return {
      ok: true,
      payload: {
        command: "setScratchCleanup",
        ...(retention !== undefined ? { retention } : {}),
        ...(deleteNonEmpty !== undefined ? { deleteNonEmpty } : {}),
      },
    };
  }
  return { ok: false, usage };
}

export function parseProviderCliArgs(
  subcommand: string,
  restArgs: ReadonlyArray<string>,
): ParsedProviderCliCommand {
  if (subcommand === "list" || subcommand === "status") {
    return { ok: true, payload: { command: "status" } };
  }

  if (subcommand === "default") {
    if (restArgs.length === 0) {
      return { ok: true, payload: { command: "getSettings" } };
    }
    if (restArgs.includes("--clear")) {
      return {
        ok: true,
        payload: { command: "setDefaultProviderInstance", providerInstanceId: null },
      };
    }
    const positional = restArgs
      .filter((a) => !a.startsWith("-"))
      .map((a) => a.trim())
      .filter(Boolean);
    if (positional.length !== 1) {
      return {
        ok: false,
        usage: "Usage: tomigarchy [companion] provider default [<instanceId>|--clear]",
      };
    }
    return {
      ok: true,
      payload: {
        command: "setDefaultProviderInstance",
        providerInstanceId: positional[0]!,
      },
    };
  }

  if (subcommand === "remove") {
    const positional: string[] = [];
    for (const arg of restArgs) {
      if (arg.startsWith("-")) {
        return {
          ok: false,
          usage: "Usage: tomigarchy [companion] provider remove <instanceId>",
        };
      }
      if (arg.trim()) {
        positional.push(arg.trim());
      }
    }
    if (positional.length !== 1) {
      return {
        ok: false,
        usage: "Usage: tomigarchy [companion] provider remove <instanceId>",
      };
    }
    return {
      ok: true,
      payload: {
        command: "mutateProviderInstance",
        operation: "remove",
        instanceId: positional[0]!,
      },
    };
  }

  if (subcommand === "create" || subcommand === "upsert") {
    let providerId = "";
    let displayName: string | undefined;
    let accentColor: string | undefined;
    let setupMode: CompanionProviderSetupMode | undefined;
    let binaryPath: string | undefined;
    let homePath: string | undefined;
    let shadowHomePath: string | undefined;
    let launchArgs: string | undefined;
    let enabled: boolean | undefined;
    const environment: ProviderInstanceEnvironmentEntry[] = [];
    const positional: string[] = [];

    for (const arg of restArgs) {
      if (arg.startsWith("--provider=")) {
        providerId = arg.slice("--provider=".length).trim();
      } else if (arg.startsWith("--label=")) {
        const val = arg.slice("--label=".length).trim();
        if (val) displayName = val;
      } else if (arg.startsWith("--accent=")) {
        const val = arg.slice("--accent=".length).trim();
        if (val) accentColor = val;
      } else if (arg.startsWith("--setup=")) {
        const val = arg.slice("--setup=".length).trim();
        if (val !== "existing" && val !== "managed") {
          return { ok: false, usage: PROVIDER_CLI_USAGE };
        }
        setupMode = val;
      } else if (arg.startsWith("--binary=")) {
        const val = arg.slice("--binary=".length).trim();
        if (val) binaryPath = val;
      } else if (arg.startsWith("--home=")) {
        const val = arg.slice("--home=".length).trim();
        if (val) homePath = val;
      } else if (arg.startsWith("--shadow-home=")) {
        const val = arg.slice("--shadow-home=".length).trim();
        if (val) shadowHomePath = val;
      } else if (arg.startsWith("--launch-args=")) {
        const val = arg.slice("--launch-args=".length).trim();
        if (val) launchArgs = val;
      } else if (arg === "--disabled") {
        enabled = false;
      } else if (arg === "--enabled") {
        enabled = true;
      } else if (arg.startsWith("--env=")) {
        const rawEnv = arg.slice("--env=".length);
        const eqIdx = rawEnv.indexOf("=");
        if (eqIdx === -1) {
          return { ok: false, usage: PROVIDER_CLI_USAGE };
        }
        const envName = rawEnv.slice(0, eqIdx).trim();
        const envValue = rawEnv.slice(eqIdx + 1);
        if (!envName) {
          return { ok: false, usage: PROVIDER_CLI_USAGE };
        }
        environment.push({ name: envName, value: envValue, sensitive: true });
      } else if (arg.startsWith("-")) {
        return { ok: false, usage: PROVIDER_CLI_USAGE };
      } else if (arg.trim()) {
        positional.push(arg.trim());
      }
    }

    if (positional.length !== 1 || !providerId || (setupMode && !supportsSetupMode(providerId))) {
      return {
        ok: false,
        usage: `Usage: tomigarchy [companion] provider ${subcommand} <instanceId> --provider=DRIVER [--label=NAME] [--env=NAME=VALUE] [--binary=PATH] [--home=PATH]`,
      };
    }

    return {
      ok: true,
      payload: {
        command: "mutateProviderInstance",
        operation: subcommand,
        instanceId: positional[0]!,
        providerId,
        ...(displayName ? { displayName } : {}),
        ...(accentColor ? { accentColor } : {}),
        ...(enabled !== undefined ? { enabled } : {}),
        ...(setupMode ? { setupMode } : {}),
        ...(binaryPath ? { binaryPath } : {}),
        ...(homePath ? { homePath } : {}),
        ...(shadowHomePath ? { shadowHomePath } : {}),
        ...(launchArgs ? { launchArgs } : {}),
        ...(environment.length > 0 ? { environment } : {}),
      },
    };
  }

  return { ok: false, usage: PROVIDER_CLI_USAGE };
}

const AUTH_SOCKET_COMMANDS: Readonly<Record<string, "authStart" | "authCancel" | "authLogout">> = {
  login: "authStart",
  cancel: "authCancel",
  logout: "authLogout",
};

export function parseAuthCliArgs(
  subcommand: string,
  restArgs: ReadonlyArray<string>,
): ParsedAuthCliCommand {
  if (subcommand === "status") {
    return { ok: true, payload: { command: "status" } };
  }

  let providerId: string | undefined;
  let instanceId: string | undefined;
  let flowId: string | undefined;
  let interactionId: string | undefined;
  let fieldName: string | undefined;
  let valueFlag: string | undefined;
  const positionalArgs: string[] = [];

  for (const arg of restArgs) {
    const rawProvider = readFlagValue(arg, ["--provider=", "--provider-id="]);
    if (rawProvider !== undefined) {
      const value = rawProvider.trim();
      if (value) providerId = value;
      continue;
    }
    const rawInstance = readFlagValue(arg, ["--instance=", "--instance-id="]);
    if (rawInstance !== undefined) {
      const value = rawInstance.trim();
      if (value) instanceId = value;
      continue;
    }
    const rawFlow = readFlagValue(arg, ["--flow-id="]);
    if (rawFlow !== undefined) {
      const value = rawFlow.trim();
      if (value) flowId = value;
      continue;
    }
    const rawInteraction = readFlagValue(arg, ["--interaction-id="]);
    if (rawInteraction !== undefined) {
      const value = rawInteraction.trim();
      if (value) interactionId = value;
      continue;
    }
    const rawField = readFlagValue(arg, ["--field="]);
    if (rawField !== undefined) {
      const value = rawField.trim();
      if (value) fieldName = value;
      continue;
    }
    const rawValue = readFlagValue(arg, ["--value=", "--code="]);
    if (rawValue !== undefined) {
      valueFlag = rawValue.trim();
      continue;
    }
    if (arg) {
      positionalArgs.push(arg);
    }
  }

  const target = {
    ...(providerId ? { providerId } : {}),
    ...(instanceId ? { instanceId } : {}),
  };

  if (subcommand === "respond") {
    const resolvedValue = (valueFlag ?? positionalArgs[0] ?? "").trim();
    if (!resolvedValue) {
      return {
        ok: false,
        usage:
          "Usage: tomigarchy [companion] auth respond [--provider=ID] [--instance=ID] [--field=NAME] --value=<VALUE>",
      };
    }
    const resolvedField = fieldName || "code";
    return {
      ok: true,
      payload: {
        command: "authRespond",
        ...target,
        ...(flowId ? { flowId } : {}),
        ...(interactionId ? { interactionId } : {}),
        values: { [resolvedField]: resolvedValue },
      },
    };
  }

  if (subcommand === "setup") {
    if (providerId && !supportsSetupMode(providerId)) {
      return { ok: false, usage: "Only Codex supports setup mode." };
    }
    const setupArg = (positionalArgs[0] ?? "").toLowerCase();
    const setupMode: CompanionProviderSetupMode =
      setupArg === "chatgpt" || setupArg === "managed" || setupArg === "--managed"
        ? "managed"
        : "existing";
    return {
      ok: true,
      payload: {
        command: "configureProvider",
        ...target,
        setupMode,
      },
    };
  }

  const socketCommand = Object.hasOwn(AUTH_SOCKET_COMMANDS, subcommand)
    ? AUTH_SOCKET_COMMANDS[subcommand]
    : undefined;
  if (socketCommand) {
    return {
      ok: true,
      payload: {
        command: socketCommand,
        ...target,
      },
    };
  }

  return {
    ok: false,
    usage:
      "Usage: tomigarchy [companion] auth <status|setup|login|respond|cancel|logout> [--provider=ID] [--instance=ID]",
  };
}

type CliSocketCommandParser = (args: ReadonlyArray<string>) => ParsedCliCommand;

function subjectOnlyCliParser(
  cliName: string,
  socketCommand: DaemonCommandName,
): CliSocketCommandParser {
  const usage = `Usage: tomigarchy [companion] ${cliName} <subjectId>`;
  return (args) => {
    const check = validateCliSubjectId(args[0], usage);
    if (!check.ok) return check;
    return { ok: true, payload: { command: socketCommand, subjectId: check.subjectId } };
  };
}

function historicalQueryCliParser(
  socketCommand: "searchHistorical" | "getNewThreadContext",
): CliSocketCommandParser {
  return (args) => {
    let query = "";
    let limit: number | undefined;
    const positional: string[] = [];
    for (const arg of args) {
      if (!arg) continue;
      const rawQuery = readFlagValue(arg, ["--query="]);
      if (rawQuery !== undefined) {
        query = rawQuery.trim();
        continue;
      }
      const rawLimit = readFlagValue(arg, ["--limit="]);
      if (rawLimit !== undefined) {
        const trimmed = rawLimit.trim();
        try {
          limit = normalizeHistoricalLimit(trimmed);
        } catch {
          return {
            ok: false,
            usage: `Invalid limit "${trimmed}". Expected a positive number.`,
          };
        }
        continue;
      }
      if (!arg.startsWith("-")) {
        positional.push(arg);
      }
    }
    if (!query && positional.length > 0) {
      query = positional.join(" ").trim();
    }
    return {
      ok: true,
      payload: {
        command: socketCommand,
        ...(query ? { query } : {}),
        ...(limit !== undefined ? { limit } : {}),
      },
    };
  };
}

export const CLI_SOCKET_COMMANDS: Readonly<Record<string, CliSocketCommandParser>> = {
  acknowledge: subjectOnlyCliParser("acknowledge", "acknowledge"),
  stop: subjectOnlyCliParser("stop", "stop"),
  settle: subjectOnlyCliParser("settle", "settle"),
  unsettle: subjectOnlyCliParser("unsettle", "unsettle"),
  "open-diff": subjectOnlyCliParser("open-diff", "openDiff"),
  workspace: subjectOnlyCliParser("workspace", "getWorkspace"),
  "cancel-snooze": subjectOnlyCliParser("cancel-snooze", "cancelSnooze"),

  start: (args) => {
    let workspace: string | undefined;
    let workspaceId: string | undefined;
    let mode: StartThreadMode | undefined;
    let prompt = "";
    let title: string | undefined;
    let providerId: string | undefined;
    let providerInstanceId: string | undefined;
    let runtimeMode: CompanionRuntimeMode | undefined;
    let model: string | undefined;
    let thinking: string | undefined;

    for (const arg of args) {
      if (!arg) continue;
      if (arg === "--blank") {
        mode = "blank";
      } else if (arg === "--same-as-last") {
        mode = "same-as-last";
      } else if (arg.startsWith("--mode=")) {
        const val = arg.slice("--mode=".length).trim();
        if (!isStartThreadMode(val)) {
          return {
            ok: false,
            usage: `Invalid start mode "${val}". Expected one of: ${START_THREAD_MODES.join(", ")}`,
          };
        }
        mode = val;
      } else if (arg.startsWith("--workspace-id=")) {
        workspaceId = arg.slice("--workspace-id=".length).trim();
      } else if (arg.startsWith("--workspace=")) {
        const val = arg.slice("--workspace=".length).trim();
        if (val) workspace = val;
      } else if (arg.startsWith("--prompt=")) {
        prompt = arg.slice("--prompt=".length);
      } else if (arg.startsWith("--title=")) {
        title = arg.slice("--title=".length);
      } else if (arg.startsWith("--provider=")) {
        const val = arg.slice("--provider=".length).trim();
        if (val) providerId = val;
      } else if (arg.startsWith("--instance=")) {
        const val = arg.slice("--instance=".length).trim();
        if (val) providerInstanceId = val;
      } else if (arg.startsWith("--runtime-mode=")) {
        const val = arg.slice("--runtime-mode=".length).trim();
        if (!isCompanionRuntimeMode(val)) {
          return {
            ok: false,
            usage: `Invalid runtime mode "${val}". Expected one of: ${COMPANION_RUNTIME_MODES.join(", ")}`,
          };
        }
        runtimeMode = val;
      } else if (arg.startsWith("--thinking=")) {
        thinking = arg.slice("--thinking=".length).trim();
      } else if (arg.startsWith("--model=")) {
        model = arg.slice("--model=".length).trim();
      } else if (!prompt) {
        prompt = arg;
      }
    }

    const cwdCheck = resolveStartWorkspaceCwd(mode, workspace ?? "");
    if (!cwdCheck.ok) {
      return { ok: false, usage: cwdCheck.error };
    }
    const resolvedCwd = cwdCheck.cwd;

    return {
      ok: true,
      payload: {
        command: "start",
        ...(mode !== undefined ? { mode } : {}),
        ...(resolvedCwd !== undefined ? { cwd: resolvedCwd } : {}),
        ...(workspaceId ? { workspaceId } : {}),
        prompt,
        ...(title !== undefined ? { title } : {}),
        ...(providerId ? { providerId } : {}),
        ...(providerInstanceId ? { providerInstanceId } : {}),
        ...(runtimeMode ? { runtimeMode } : {}),
        ...(model !== undefined ? { model } : {}),
        ...(thinking !== undefined ? { thinking } : {}),
      },
    };
  },

  prompt: (args) => {
    const usage = "Usage: tomigarchy [companion] prompt <subjectId> <message> [--steer|--queue]";
    const check = validateCliSubjectId(args[0], usage);
    if (!check.ok) return check;
    let deliveryMode: PromptDeliveryMode | undefined;
    const messageTokens: string[] = [];
    for (const arg of args.slice(1)) {
      if (!arg) continue;
      if (arg === "--queue") {
        deliveryMode = "queue";
      } else if (arg === "--steer") {
        deliveryMode = "steer";
      } else {
        messageTokens.push(arg);
      }
    }
    const message = messageTokens.join(" ");
    if (!message) {
      return { ok: false, usage };
    }
    return {
      ok: true,
      payload: {
        command: "prompt",
        subjectId: check.subjectId,
        text: message,
        ...(deliveryMode ? { deliveryMode } : {}),
      },
    };
  },

  approve: (args) => {
    const usage =
      "Usage: tomigarchy [companion] approve <subjectId> <requestId> <turnId> [decision]";
    const check = validateCliSubjectId(args[0], usage);
    if (!check.ok) return check;
    const requestId = args[1];
    const turnId = args[2];
    const decision = parseApprovalDecision(args[3]);
    if (!requestId || !turnId) {
      return { ok: false, usage };
    }
    if (!decision) {
      return {
        ok: false,
        usage: `Invalid decision "${args[3]}". Expected one of: ${APPROVAL_DECISIONS.join(", ")}`,
      };
    }
    return {
      ok: true,
      payload: {
        command: "approve",
        subjectId: check.subjectId,
        requestId,
        turnId,
        decision,
      },
    };
  },

  answer: (args) => {
    const usage =
      "Usage: tomigarchy [companion] answer <subjectId> <requestId> <turnId> <answer> [--question-id=<id>]";
    const check = validateCliSubjectId(args[0], usage);
    if (!check.ok) return check;
    const requestId = args[1];
    const turnId = args[2];
    let questionId: string | undefined;
    const answerTokens: string[] = [];
    for (const arg of args.slice(3)) {
      if (!arg) continue;
      const rawQuestionId = readFlagValue(arg, ["--question-id="]);
      if (rawQuestionId !== undefined) {
        questionId = rawQuestionId;
      } else {
        answerTokens.push(arg);
      }
    }
    const answer = answerTokens.join(" ");
    if (!requestId || !turnId || !answer) {
      return { ok: false, usage };
    }
    return {
      ok: true,
      payload: {
        command: "answer",
        subjectId: check.subjectId,
        requestId,
        turnId,
        answer,
        ...(questionId !== undefined ? { questionId } : {}),
        answers: normalizeAnswerMap(answer, questionId),
      },
    };
  },

  resume: (args) => {
    const usage = "Usage: tomigarchy [companion] resume <subjectId> [message]";
    const check = validateCliSubjectId(args[0], usage);
    if (!check.ok) return check;
    const message = args.slice(1).join(" ") || undefined;
    return {
      ok: true,
      payload: {
        command: "resume",
        subjectId: check.subjectId,
        prompt: message,
      },
    };
  },

  provider: (args) => parseProviderCliArgs(args[0] || "list", args.slice(1)),

  history: (args) => {
    const usage = "Usage: tomigarchy [companion] history <subjectId> [--cursor=CURSOR]";
    const check = validateCliSubjectId(args[0], usage);
    if (!check.ok) return check;
    let cursor: string | undefined;
    for (const arg of args.slice(1)) {
      const val = readFlagValue(arg, ["--cursor="])?.trim();
      if (val) cursor = val;
    }
    return {
      ok: true,
      payload: {
        command: "getHistory",
        subjectId: check.subjectId,
        ...(cursor !== undefined ? { cursor } : {}),
      },
    };
  },

  historical: historicalQueryCliParser("searchHistorical"),
  "new-thread-context": historicalQueryCliParser("getNewThreadContext"),

  detail: (args) => {
    const usage =
      "Usage: tomigarchy [companion] detail <subjectId> [--item-id=ID] [--request-id=ID] [--turn-id=ID]";
    const check = validateCliSubjectId(args[0], usage);
    if (!check.ok) return check;
    let itemId: string | undefined;
    let requestId: string | undefined;
    let turnId: string | undefined;
    for (const arg of args.slice(1)) {
      if (!arg) continue;
      const rawItem = readFlagValue(arg, ["--item-id="])?.trim();
      if (rawItem) itemId = rawItem;
      const rawReq = readFlagValue(arg, ["--request-id="])?.trim();
      if (rawReq) requestId = rawReq;
      const rawTurn = readFlagValue(arg, ["--turn-id="])?.trim();
      if (rawTurn) turnId = rawTurn;
    }
    return {
      ok: true,
      payload: {
        command: "getDetail",
        subjectId: check.subjectId,
        ...(itemId !== undefined ? { itemId } : {}),
        ...(requestId !== undefined ? { requestId } : {}),
        ...(turnId !== undefined ? { turnId } : {}),
      },
    };
  },

  "open-artifact": (args) => {
    const usage = "Usage: tomigarchy [companion] open-artifact <subjectId> <relativePath>";
    const check = validateCliSubjectId(args[0], usage);
    if (!check.ok) return check;
    const artifactPath = args.slice(1).join(" ").trim();
    if (!artifactPath) {
      return { ok: false, usage };
    }
    return {
      ok: true,
      payload: {
        command: "openArtifact",
        subjectId: check.subjectId,
        path: artifactPath,
      },
    };
  },

  fork: (args) => {
    const usage =
      "Usage: tomigarchy [companion] fork <subjectId> [--instance=ID] [--provider=ID] [--title=TEXT]";
    const check = validateCliSubjectId(args[0], usage);
    if (!check.ok) return check;
    let instanceId: string | undefined;
    let providerId: string | undefined;
    let title: string | undefined;
    for (const arg of args.slice(1)) {
      if (!arg) continue;
      const rawInstance = readFlagValue(arg, ["--instance=", "--instance-id="])?.trim();
      if (rawInstance) instanceId = rawInstance;
      const rawProvider = readFlagValue(arg, ["--provider=", "--provider-id="])?.trim();
      if (rawProvider) providerId = rawProvider;
      const rawTitle = readFlagValue(arg, ["--title="])?.trim();
      if (rawTitle) title = rawTitle;
    }
    return {
      ok: true,
      payload: {
        command: "fork",
        subjectId: check.subjectId,
        ...(instanceId !== undefined ? { instanceId } : {}),
        ...(providerId !== undefined ? { providerId } : {}),
        ...(title !== undefined ? { title } : {}),
      },
    };
  },

  handoff: (args) => {
    const usage =
      "Usage: tomigarchy [companion] handoff <subjectId> <prompt> --instance=ID [--provider=ID] [--model=SLUG] [--thinking=LEVEL]";
    const check = validateCliSubjectId(args[0], usage);
    if (!check.ok) return check;
    let instanceId: string | undefined;
    let providerId: string | undefined;
    let model: string | undefined;
    let thinking: string | undefined;
    const promptParts: string[] = [];
    for (const arg of args.slice(1)) {
      if (!arg) continue;
      const rawInstance = readFlagValue(arg, ["--instance=", "--instance-id="]);
      if (rawInstance !== undefined) {
        const val = rawInstance.trim();
        if (val) instanceId = val;
        continue;
      }
      const rawProvider = readFlagValue(arg, ["--provider=", "--provider-id="]);
      if (rawProvider !== undefined) {
        const val = rawProvider.trim();
        if (val) providerId = val;
        continue;
      }
      const rawModel = readFlagValue(arg, ["--model="]);
      if (rawModel !== undefined) {
        const val = rawModel.trim();
        if (val) model = val;
        continue;
      }
      const rawThinking = readFlagValue(arg, ["--thinking="]);
      if (rawThinking !== undefined) {
        const val = rawThinking.trim();
        if (val) thinking = val;
        continue;
      }
      promptParts.push(arg);
    }
    const prompt = promptParts.join(" ").trim();
    if (!prompt || !instanceId) {
      return { ok: false, usage };
    }
    return {
      ok: true,
      payload: {
        command: "handoff",
        subjectId: check.subjectId,
        prompt,
        instanceId,
        ...(providerId !== undefined ? { providerId } : {}),
        ...(model !== undefined ? { model } : {}),
        ...(thinking !== undefined ? { thinking } : {}),
      },
    };
  },

  promote: (args) => {
    const usage =
      "Usage: tomigarchy [companion] promote <subjectId> [--name=TEXT] [--destination=DIR]";
    const check = validateCliSubjectId(args[0], usage);
    if (!check.ok) return check;
    let name: string | undefined;
    let destinationDir: string | undefined;
    for (const arg of args.slice(1)) {
      if (!arg) continue;
      const rawName = readFlagValue(arg, ["--name="])?.trim();
      if (rawName) name = rawName;
      const rawDest = readFlagValue(arg, ["--destination=", "--destination-dir="]);
      if (rawDest) destinationDir = rawDest;
    }
    return {
      ok: true,
      payload: {
        command: "promote",
        subjectId: check.subjectId,
        ...(name !== undefined ? { name } : {}),
        ...(destinationDir !== undefined ? { destinationDir } : {}),
      },
    };
  },

  "dismiss-remediation": (args) => {
    const usage =
      "Usage: tomigarchy [companion] dismiss-remediation <subjectId> [--request-id=ID]";
    const check = validateCliSubjectId(args[0], usage);
    if (!check.ok) return check;
    let requestId: string | undefined;
    for (const arg of args.slice(1)) {
      const rawReq = readFlagValue(arg, ["--request-id="])?.trim();
      if (rawReq) requestId = rawReq;
    }
    return {
      ok: true,
      payload: {
        command: "dismissRemediation",
        subjectId: check.subjectId,
        ...(requestId !== undefined ? { requestId } : {}),
      },
    };
  },

  snooze: (args) => {
    const usage =
      "Usage: tomigarchy [companion] snooze <subjectId> [--mode=remind|auto_send] [--draft=TEXT]";
    const check = validateCliSubjectId(args[0], usage);
    if (!check.ok) return check;
    let mode = "remind";
    let draft: string | undefined;
    for (const arg of args.slice(1)) {
      if (!arg) continue;
      const rawMode = readFlagValue(arg, ["--mode="]);
      if (rawMode !== undefined) {
        mode = rawMode.trim() || "remind";
        continue;
      }
      const rawDraft = readFlagValue(arg, ["--draft="]);
      if (rawDraft !== undefined) {
        draft = rawDraft;
      }
    }
    return {
      ok: true,
      payload: {
        command: "snooze",
        subjectId: check.subjectId,
        mode,
        ...(draft !== undefined ? { draft } : {}),
      },
    };
  },

  "snooze-draft": (args) => {
    const usage = "Usage: tomigarchy [companion] snooze-draft <subjectId> [--text=TEXT]";
    const check = validateCliSubjectId(args[0], usage);
    if (!check.ok) return check;
    let text: string | undefined;
    for (const arg of args.slice(1)) {
      const rawText = readFlagValue(arg, ["--text="]);
      if (rawText !== undefined) {
        text = rawText;
      }
    }
    if (text !== undefined) {
      return {
        ok: true,
        payload: {
          command: "updateSnoozeDraft",
          subjectId: check.subjectId,
          draft: text,
        },
      };
    }
    return {
      ok: true,
      payload: {
        command: "getSnoozeDraft",
        subjectId: check.subjectId,
      },
    };
  },

  "snooze-delivered": (args) => {
    const usage = "Usage: tomigarchy [companion] snooze-delivered <subjectId> [--id=ID]";
    const check = validateCliSubjectId(args[0], usage);
    if (!check.ok) return check;
    let snoozeId: string | undefined;
    for (const arg of args.slice(1)) {
      const rawId = readFlagValue(arg, ["--id="])?.trim();
      if (rawId) snoozeId = rawId;
    }
    return {
      ok: true,
      payload: {
        command: "markSnoozeDelivered",
        subjectId: check.subjectId,
        ...(snoozeId !== undefined ? { snoozeId } : {}),
      },
    };
  },

  auth: (args) => parseAuthCliArgs(args[0] || "status", args.slice(1)),

  "scratch-cleanup": (args) => parseScratchCleanupCliArgs(args[0] ?? "get", args.slice(1)),
};

export function parseCliSocketCommand(
  command: string,
  restArgs: ReadonlyArray<string>,
): ParsedCliCommand | undefined {
  if (!Object.hasOwn(CLI_SOCKET_COMMANDS, command)) {
    return undefined;
  }
  return CLI_SOCKET_COMMANDS[command]!(restArgs);
}
