import * as Net from "node:net";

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
import { resolveProviderAdminTarget } from "./providerIdentity.ts";
import {
  type ApprovalDecision,
  type Companion,
  type CompanionProviderSetupMode,
  type CompanionRuntimeMode,
  type ForkThreadInput,
  type HandoffThreadInput,
  type GetThreadDetailInput,
  type GetThreadHistoryInput,
  isApprovalDecision,
  isCompanionRuntimeMode,
  isScratchCleanupPolicy,
  isStartThreadMode,
  type MutateProviderInstanceInput,
  type PromptDeliveryMode,
  type ProviderInstanceEnvironmentEntry,
  type ScratchCleanupPolicy,
  type StartThreadInput,
  type StartThreadMode,
  type SubjectKey,
  type SubjectSnoozeMode,
} from "./types.ts";

export function parseApprovalDecision(value: unknown): ApprovalDecision | undefined {
  const decision = value === undefined || value === null || value === "" ? "accept" : String(value);
  return isApprovalDecision(decision) ? decision : undefined;
}

function parseSubjectKeyFromRequest(req: { subjectId?: unknown }): SubjectKey {
  const subjectId = typeof req.subjectId === "string" ? req.subjectId.trim() : "";
  if (!subjectId) {
    throw new Error("missing_subject_id");
  }
  const key = parseSubjectIdToKey(subjectId);
  if (!key) {
    throw new Error("invalid_subject_id");
  }
  return key;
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

function decodeStartRequest(req: Record<string, unknown>): Omit<StartThreadInput, "environmentId"> {
  let mode: StartThreadMode | undefined;
  if (req.mode !== undefined && req.mode !== null && req.mode !== "") {
    const rawMode = readTrimmedString(req.mode);
    if (!isStartThreadMode(rawMode)) {
      throw new Error("invalid_start_mode");
    }
    mode = rawMode;
  }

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
  let runtimeMode: CompanionRuntimeMode | undefined;
  if (req.runtimeMode !== undefined && req.runtimeMode !== null && req.runtimeMode !== "") {
    const rawRuntimeMode = readTrimmedString(req.runtimeMode);
    if (!isCompanionRuntimeMode(rawRuntimeMode)) {
      throw new Error("invalid_runtime_mode");
    }
    runtimeMode = rawRuntimeMode;
  }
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
  subjectKey: SubjectKey;
  text: string;
  deliveryMode?: PromptDeliveryMode;
} {
  const subjectKey = parseSubjectKeyFromRequest(req);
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
  subjectKey: SubjectKey;
  turnId: string;
  requestId: string;
  decision: ApprovalDecision;
} {
  const subjectKey = parseSubjectKeyFromRequest(req);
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
  const subjectKey = parseSubjectKeyFromRequest(req);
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
  subjectKey: SubjectKey;
  prompt?: string;
} {
  const subjectKey = parseSubjectKeyFromRequest(req);
  return {
    subjectKey,
    ...(req.prompt ? { prompt: String(req.prompt) } : {}),
  };
}

function decodePromoteRequest(req: Record<string, unknown>): {
  subjectKey: SubjectKey;
  name?: string;
  destinationDir?: string;
} {
  const subjectKey = parseSubjectKeyFromRequest(req);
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

function decodeGetHistoryRequest(req: Record<string, unknown>): {
  subjectKey: SubjectKey;
  cursor?: string;
} {
  const subjectKey = parseSubjectKeyFromRequest(req);
  const rawCursor = typeof req.cursor === "string" ? req.cursor.trim() : "";
  return {
    subjectKey,
    ...(rawCursor.length > 0 ? { cursor: rawCursor } : {}),
  };
}

function decodeSearchHistoricalRequest(req: Record<string, unknown>): {
  query?: string;
  limit?: number;
} {
  const query = typeof req.query === "string" ? req.query.trim() : "";
  const limit = normalizeHistoricalLimit(req.limit);
  return {
    ...(query.length > 0 ? { query } : {}),
    ...(limit !== undefined ? { limit } : {}),
  };
}

function decodeGetDetailRequest(req: Record<string, unknown>): GetThreadDetailInput {
  const subjectKey = parseSubjectKeyFromRequest(req);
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
  subjectKey: SubjectKey;
  path: string;
} {
  const subjectKey = parseSubjectKeyFromRequest(req);
  const artifactPath = typeof req.path === "string" ? req.path.trim() : "";
  if (!artifactPath) {
    throw new Error("missing_artifact_path");
  }
  return {
    subjectKey,
    path: artifactPath,
  };
}

function decodeSubjectKeyRequest(req: Record<string, unknown>): {
  subjectKey: SubjectKey;
} {
  const subjectKey = parseSubjectKeyFromRequest(req);
  return { subjectKey };
}

export const decodeOpenDiffRequest = decodeSubjectKeyRequest;

function decodeForkRequest(req: Record<string, unknown>): ForkThreadInput {
  const subjectKey = parseSubjectKeyFromRequest(req);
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
  const subjectKey = parseSubjectKeyFromRequest(req);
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

function decodeDismissRemediationRequest(req: Record<string, unknown>): {
  readonly subjectKey: SubjectKey;
  readonly requestId?: string;
} {
  const subjectKey = parseSubjectKeyFromRequest(req);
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
  const subjectKey = parseSubjectKeyFromRequest(req);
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
  const subjectKey = parseSubjectKeyFromRequest(req);
  if (typeof req.draft !== "string") {
    throw new Error("invalid_snooze_draft");
  }
  return {
    subjectKey,
    draft: req.draft,
  };
}

function decodeAvatarGenerateRequest(req: Record<string, unknown>): AvatarBuilderRequest {
  const prompt = readTrimmedString(req.prompt);
  if (!prompt) {
    throw new Error("missing_avatar_prompt");
  }
  const displayName = readTrimmedString(req.displayName ?? req.name);

  let preset: AvatarBuilderPresetId | undefined;
  if (req.preset !== undefined && req.preset !== null && req.preset !== "") {
    const rawPreset = readTrimmedString(req.preset);
    if (!isAvatarBuilderPresetId(rawPreset)) {
      throw new Error("invalid_avatar_preset");
    }
    preset = rawPreset;
  }

  let artStyle: AvatarArtStyle | undefined;
  if (req.artStyle !== undefined && req.artStyle !== null && req.artStyle !== "") {
    const rawStyle = readTrimmedString(req.artStyle);
    if (!isAvatarArtStyle(rawStyle)) {
      throw new Error("invalid_avatar_art_style");
    }
    artStyle = rawStyle;
  }

  let rowSet: AvatarRowSet | undefined;
  if (req.rowSet !== undefined && req.rowSet !== null && req.rowSet !== "") {
    const rawRowSet = readTrimmedString(req.rowSet);
    if (!isAvatarRowSet(rawRowSet)) {
      throw new Error("invalid_avatar_row_set");
    }
    rowSet = rawRowSet;
  }

  let frameWidth: number | undefined;
  if (req.frameWidth !== undefined && req.frameWidth !== null && req.frameWidth !== "") {
    const num = Number(req.frameWidth);
    if (!Number.isInteger(num) || num < MIN_AVATAR_FRAME_SIZE || num > MAX_AVATAR_FRAME_SIZE) {
      throw new Error("invalid_avatar_frame_width");
    }
    frameWidth = num;
  }

  let frameHeight: number | undefined;
  if (req.frameHeight !== undefined && req.frameHeight !== null && req.frameHeight !== "") {
    const num = Number(req.frameHeight);
    if (!Number.isInteger(num) || num < MIN_AVATAR_FRAME_SIZE || num > MAX_AVATAR_FRAME_SIZE) {
      throw new Error("invalid_avatar_frame_height");
    }
    frameHeight = num;
  }

  let fps: number | undefined;
  if (req.fps !== undefined && req.fps !== null && req.fps !== "") {
    const num = Number(req.fps);
    if (!Number.isFinite(num) || num < MIN_AVATAR_FPS || num > MAX_AVATAR_FPS) {
      throw new Error("invalid_avatar_fps");
    }
    fps = num;
  }

  let smooth: boolean | undefined;
  if (req.smooth !== undefined && req.smooth !== null) {
    if (typeof req.smooth !== "boolean") {
      throw new Error("invalid_avatar_smooth");
    }
    smooth = req.smooth;
  }

  const seedFromOmarchyTheme = req.seedFromOmarchyTheme === true;
  const themePalette = sanitizeThemePalette(req.themePalette);
  const providerId = readTrimmedString(req.providerId);
  const providerInstanceId = readTrimmedString(req.providerInstanceId ?? req.instanceId);
  const model = readTrimmedString(req.model);

  let runtimeMode: CompanionRuntimeMode | undefined;
  if (req.runtimeMode !== undefined && req.runtimeMode !== null && req.runtimeMode !== "") {
    const rawRuntimeMode = readTrimmedString(req.runtimeMode);
    if (!isCompanionRuntimeMode(rawRuntimeMode)) {
      throw new Error("invalid_runtime_mode");
    }
    runtimeMode = rawRuntimeMode;
  }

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
function readTrimmedString(value: unknown): string {
  return value == null ? "" : String(value).trim();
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
    return {
      operation: "remove",
      instanceId,
    };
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

  let enabled: boolean | undefined;
  if (req.enabled !== undefined && req.enabled !== null) {
    if (typeof req.enabled !== "boolean") {
      throw new Error("invalid_enabled_flag");
    }
    enabled = req.enabled;
  }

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
  providerInstanceId: string | null;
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

type DaemonCommandHandler = (
  companion: Companion,
  req: Record<string, unknown>,
) => Promise<Record<string, unknown>> | Record<string, unknown>;

async function wrapDispatch(
  action: () => Promise<unknown> | unknown,
): Promise<Record<string, unknown>> {
  const result = await action();
  return { ok: true, result };
}

function requireSubjectKey(req: Record<string, unknown>): SubjectKey {
  const subjectId = String(req.subjectId || "");
  const key = parseSubjectIdToKey(subjectId);
  if (!key) {
    throw new Error("invalid_subject_id");
  }
  return key;
}

const DAEMON_COMMAND_HANDLERS: Readonly<Record<string, DaemonCommandHandler>> = {
  acknowledge: (companion, req) => {
    const key = requireSubjectKey(req);
    return wrapDispatch(() => companion.dispatch({ type: "acknowledge", subjectKey: key }));
  },
  start: (companion, req) =>
    wrapDispatch(() => {
      return companion.dispatch({ type: "start", ...decodeStartRequest(req) });
    }),
  prompt: (companion, req) =>
    wrapDispatch(() => {
      const decoded = decodePromptRequest(req);
      return companion.dispatch({
        type: "prompt",
        subjectKey: decoded.subjectKey,
        text: decoded.text,
        ...(decoded.deliveryMode ? { deliveryMode: decoded.deliveryMode } : {}),
      });
    }),
  stop: (companion, req) => {
    const key = requireSubjectKey(req);
    return wrapDispatch(() => companion.dispatch({ type: "stop", subjectKey: key }));
  },
  settle: (companion, req) => {
    const key = requireSubjectKey(req);
    return wrapDispatch(() => companion.dispatch({ type: "settle", subjectKey: key }));
  },
  unsettle: (companion, req) => {
    const key = requireSubjectKey(req);
    return wrapDispatch(() => companion.dispatch({ type: "unsettle", subjectKey: key }));
  },
  approve: (companion, req) =>
    wrapDispatch(() => {
      const decoded = decodeApproveRequest(req);
      return companion.dispatch({
        type: "approve",
        subjectKey: decoded.subjectKey,
        turnId: decoded.turnId,
        requestId: decoded.requestId,
        decision: decoded.decision,
      });
    }),
  answer: (companion, req) =>
    wrapDispatch(() => {
      const decoded = decodeAnswerRequest(req);
      return companion.dispatch({
        type: "answer",
        subjectKey: decoded.subjectKey,
        turnId: decoded.turnId,
        requestId: decoded.requestId,
        text: decoded.text,
        ...(decoded.questionId !== undefined ? { questionId: decoded.questionId } : {}),
        ...(decoded.answers !== undefined ? { answers: decoded.answers } : {}),
      });
    }),
  resume: (companion, req) =>
    wrapDispatch(() => {
      const decoded = decodeResumeRequest(req);
      return companion.dispatch({
        type: "resume",
        subjectKey: decoded.subjectKey,
        ...(decoded.prompt !== undefined ? { prompt: decoded.prompt } : {}),
      });
    }),
  fork: (companion, req) =>
    wrapDispatch(() => {
      const decoded = decodeForkRequest(req);
      return companion.dispatch({ type: "fork", ...decoded });
    }),
  handoff: (companion, req) =>
    wrapDispatch(() => {
      const decoded = decodeHandoffRequest(req);
      return companion.dispatch({ type: "handoff", ...decoded });
    }),
  promote: (companion, req) =>
    wrapDispatch(() => {
      const decoded = decodePromoteRequest(req);
      return companion.dispatch({ type: "promote", ...decoded });
    }),
  dismissRemediation: (companion, req) =>
    wrapDispatch(() => {
      const decoded = decodeDismissRemediationRequest(req);
      return companion.dispatch({ type: "dismissRemediation", ...decoded });
    }),
  snooze: (companion, req) =>
    wrapDispatch(() => {
      const decoded = decodeSnoozeRequest(req);
      return companion.dispatch({ type: "snooze", ...decoded });
    }),
  updateSnoozeDraft: (companion, req) =>
    wrapDispatch(() => {
      const decoded = decodeUpdateSnoozeDraftRequest(req);
      return companion.dispatch({ type: "updateSnoozeDraft", ...decoded });
    }),
  cancelSnooze: (companion, req) =>
    wrapDispatch(() => {
      const decoded = decodeSubjectKeyRequest(req);
      return companion.dispatch({ type: "cancelSnooze", ...decoded });
    }),
  markSnoozeDelivered: (companion, req) =>
    wrapDispatch(() => {
      const subjectKey = parseSubjectKeyFromRequest(req);
      const snoozeId = readTrimmedString(req.snoozeId);
      return companion.dispatch({
        type: "markSnoozeDelivered",
        subjectKey,
        ...(snoozeId ? { snoozeId } : {}),
      });
    }),
  getSnoozeDraft: (companion, req) => {
    const decoded = decodeSubjectKeyRequest(req);
    const result = companion.getSnoozeDraft(decoded.subjectKey);
    return {
      ok: true,
      subjectId: result?.subjectId ?? String(req.subjectId || ""),
      draft: result ? result.draft : null,
      snooze: result ? result.snooze : null,
    };
  },
  avatarGenerate: (companion, req) =>
    wrapDispatch(() => {
      const decoded = decodeAvatarGenerateRequest(req);
      const xdg = resolveXdgPaths();
      return launchAvatarBuilderThread({
        companion,
        request: decoded,
        studioDir: xdg.avatarStudioDir,
        userAvatarsDir: xdg.userAvatarsDir,
      });
    }),
  configureProvider: (companion, req) =>
    wrapDispatch(() =>
      companion.dispatch({
        type: "configureProvider",
        ...resolveProviderAdminTarget(
          {
            ...(req.providerId ? { providerId: String(req.providerId) } : {}),
            ...(req.instanceId ? { instanceId: String(req.instanceId) } : {}),
          },
          companion.getSnapshot().engine.providers ?? [],
        ),
        setupMode: req.setupMode === "managed" ? "managed" : "existing",
        ...(req.binaryPath ? { binaryPath: String(req.binaryPath) } : {}),
        ...(req.homePath ? { homePath: String(req.homePath) } : {}),
        ...(req.shadowHomePath ? { shadowHomePath: String(req.shadowHomePath) } : {}),
        ...(req.launchArgs ? { launchArgs: String(req.launchArgs) } : {}),
      }),
    ),
  mutateProviderInstance: (companion, req) =>
    wrapDispatch(() => {
      const decoded = decodeMutateProviderInstanceRequest(req);
      return companion.dispatch({ type: "mutateProviderInstance", ...decoded });
    }),
  setDefaultProviderInstance: (companion, req) =>
    wrapDispatch(() => {
      const decoded = decodeSetDefaultProviderInstanceRequest(req);
      return companion.dispatch({
        type: "setDefaultProviderInstance",
        providerInstanceId: decoded.providerInstanceId,
      });
    }),
  setScratchCleanup: (companion, req) =>
    wrapDispatch(() => {
      const decoded = decodeSetScratchCleanupRequest(req);
      return companion.dispatch({
        type: "setScratchCleanup",
        ...decoded,
      });
    }),
  runScratchCleanup: (companion) =>
    wrapDispatch(() => companion.dispatch({ type: "runScratchCleanup" })),
  authStart: (companion, req) =>
    wrapDispatch(() =>
      companion.dispatch({
        type: "authStart",
        ...resolveProviderAdminTarget(
          {
            ...(req.providerId ? { providerId: String(req.providerId) } : {}),
            ...(req.instanceId ? { instanceId: String(req.instanceId) } : {}),
          },
          companion.getSnapshot().engine.providers ?? [],
        ),
      }),
    ),
  authCancel: (companion, req) =>
    wrapDispatch(() =>
      companion.dispatch({
        type: "authCancel",
        ...resolveProviderAdminTarget(
          {
            ...(req.providerId ? { providerId: String(req.providerId) } : {}),
            ...(req.instanceId ? { instanceId: String(req.instanceId) } : {}),
          },
          companion.getSnapshot().engine.providers ?? [],
        ),
      }),
    ),
  authLogout: (companion, req) =>
    wrapDispatch(() =>
      companion.dispatch({
        type: "authLogout",
        ...resolveProviderAdminTarget(
          {
            ...(req.providerId ? { providerId: String(req.providerId) } : {}),
            ...(req.instanceId ? { instanceId: String(req.instanceId) } : {}),
          },
          companion.getSnapshot().engine.providers ?? [],
        ),
      }),
    ),
  getSettings: (companion) => ({ ok: true, settings: companion.getSettings() }),
  getSnapshot: (companion) => ({ ok: true, snapshot: companion.getSnapshot() }),
  getHistory: async (companion, req) => {
    const decoded = decodeGetHistoryRequest(req);
    const history = await companion.getHistory(decoded);
    return { ok: true, history };
  },
  searchHistorical: (companion, req) => {
    const decoded = decodeSearchHistoricalRequest(req);
    const historical = companion.searchHistoricalThreads(decoded);
    return { ok: true, historical };
  },
  getNewThreadContext: (companion, req) => {
    const decoded = decodeSearchHistoricalRequest(req);
    const context = companion.getNewThreadContext(decoded);
    return { ok: true, context };
  },
  getDetail: async (companion, req) => {
    const decoded = decodeGetDetailRequest(req);
    const detail = await companion.getDetail(decoded);
    return { ok: true, detail };
  },
  openArtifact: (companion, req) =>
    wrapDispatch(() => {
      const decoded = decodeOpenArtifactRequest(req);
      return companion.openArtifact(decoded);
    }),
  openDiff: (companion, req) =>
    wrapDispatch(() => {
      const decoded = decodeOpenDiffRequest(req);
      return companion.openDiff(decoded);
    }),
  getWorkspace: async (companion, req) => {
    const decoded = decodeSubjectKeyRequest(req);
    const result = await companion.getWorkspaceDir(decoded);
    return { ok: true, ...result };
  },
  status: (companion) => ({ ok: true, engine: companion.getSnapshot().engine }),
};

export async function handleDaemonRequest(
  companion: Companion,
  req: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  try {
    const command = typeof req.command === "string" ? req.command : "";
    const handler = DAEMON_COMMAND_HANDLERS[command];
    if (!handler) {
      return { ok: false, error: "unknown_command" };
    }
    return await handler(companion, req);
  } catch (err: any) {
    return { ok: false, error: err?.message || String(err) };
  }
}

export function createDaemonSocketServer(companion: Companion): Net.Server {
  return Net.createServer((socket) => {
    let buf = "";
    socket.on("data", async (chunk) => {
      buf += chunk.toString("utf8");
      const newlineIndex = buf.indexOf("\n");
      if (newlineIndex === -1) return;
      const line = buf.slice(0, newlineIndex).trim();
      buf = buf.slice(newlineIndex + 1);

      let response: Record<string, unknown>;
      try {
        const req = JSON.parse(line) as Record<string, unknown>;
        response = await handleDaemonRequest(companion, req);
      } catch (err: any) {
        response = { ok: false, error: err?.message || String(err) };
      }
      socket.write(JSON.stringify(response) + "\n");
    });
  });
}

export async function sendSocketCommand(
  socketPath: string,
  payload: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  return new Promise((resolve, reject) => {
    const client = Net.createConnection(socketPath);
    let buffer = "";

    client.on("connect", () => {
      client.write(JSON.stringify(payload) + "\n");
    });

    client.on("data", (chunk) => {
      buffer += chunk.toString("utf8");
      const newlineIndex = buffer.indexOf("\n");
      if (newlineIndex !== -1) {
        const line = buffer.slice(0, newlineIndex).trim();
        try {
          const parsed = JSON.parse(line) as Record<string, unknown>;
          client.end();
          resolve(parsed);
        } catch (e) {
          client.destroy();
          reject(e);
        }
      }
    });

    client.on("error", (err) => {
      reject(err);
    });

    client.setTimeout(8000, () => {
      client.destroy(new Error("Socket command timed out"));
    });
  });
}
