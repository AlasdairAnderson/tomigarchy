import * as FS from "node:fs";
import * as Net from "node:net";
import * as Path from "node:path";
import { fileURLToPath } from "node:url";

import {
  isAvatarArtStyle,
  isAvatarBuilderPresetId,
  isAvatarRowSet,
  launchAvatarBuilderThread,
  MAX_AVATAR_FRAME_SIZE,
  MIN_AVATAR_FRAME_SIZE,
  parseAvatarGenerateCliArgs,
  sanitizeThemePalette,
  type AvatarArtStyle,
  type AvatarBuilderPresetId,
  type AvatarBuilderRequest,
  type AvatarRowSet,
} from "./avatarBuilder.ts";
import { deleteUserAvatarPack, discoverAvatarPacks, MAX_AVATAR_FPS, MIN_AVATAR_FPS } from "./avatarPack.ts";
import {
  createCompanion,
  formatSubjectKey,
  normalizeAnswerMap,
  normalizeHistoricalLimit,
  parseSubjectIdToKey,
} from "./companion.ts";
import {
  isValidDirectory,
  resolveAndValidateWorkspaceDirectory,
  resolveDefaultScratchWorkspaceDir,
  resolveHomeDir,
  resolveWorkspacePath,
  resolveXdgBaseDir,
  validateWorkspaceDirectory,
} from "./paths.ts";
import { startCompanionRuntime } from "./t3EngineAdapter.ts";
import { resolveProviderAdminTarget } from "./t3ProviderAdmin.ts";
import {
  APPROVAL_DECISIONS,
  COMPANION_RUNTIME_MODES,
  START_THREAD_MODES,
  type ForkThreadInput,
  isApprovalDecision,
  isCompanionRuntimeMode,
  isStartThreadMode,
  type ApprovalDecision,
  type CompanionCommandResult,
  type CompanionProviderSetupMode,
  type CompanionRuntimeMode,
  type CompanionSnapshot,
  type GetThreadDetailInput,
  type MutateProviderInstanceInput,
  type PromptDeliveryMode,
  type ProviderInstanceEnvironmentEntry,
  type ProviderTarget,
  type StartThreadMode,
  type SubjectKey,
} from "./types.ts";

export { isValidDirectory, parseSubjectIdToKey, resolveAndValidateWorkspaceDirectory };

export function parseApprovalDecision(value: unknown): ApprovalDecision | undefined {
  const decision = value === undefined || value === null || value === "" ? "accept" : String(value);
  return isApprovalDecision(decision) ? decision : undefined;
}

export function resolveXdgPaths(): {
  configDir: string;
  dataDir: string;
  stateDir: string;
  runtimeDir: string;
  snapshotPath: string;
  statePath: string;
  scratchWorkspaceDir: string;
  companionSettingsPath: string;
  socketPath: string;
  userAvatarsDir: string;
  avatarStudioDir: string;
  bundledAvatarsDir: string;
} {
  const home = resolveHomeDir();
  const configHome = resolveXdgBaseDir(process.env.XDG_CONFIG_HOME, Path.join(home, ".config"));
  const dataHome = resolveXdgBaseDir(process.env.XDG_DATA_HOME, Path.join(home, ".local", "share"));
  const stateHome = resolveXdgBaseDir(process.env.XDG_STATE_HOME, Path.join(home, ".local", "state"));
  const runtimeHome = resolveXdgBaseDir(process.env.XDG_RUNTIME_DIR, stateHome);

  const configDir = Path.join(configHome, "tomigarchy");
  const dataDir = Path.join(dataHome, "tomigarchy");
  const stateDir = Path.join(stateHome, "tomigarchy");
  const runtimeDir = Path.join(runtimeHome, "tomigarchy");

  const snapshotPath = Path.join(stateDir, "snapshot.json");
  const statePath = Path.join(stateDir, "companion.json");
  const scratchWorkspaceDir = resolveDefaultScratchWorkspaceDir({ stateDir });
  // Kept separate from T3 Engine's schema-enforced settings.json
  const companionSettingsPath = Path.join(configDir, "companion-settings.json");
  const socketPath = Path.join(runtimeDir, "companion.sock");
  const userAvatarsDir = Path.join(dataDir, "avatars");
  const avatarStudioDir = Path.join(dataDir, "avatar-studio");

  // Locate bundled avatars relative to this file or repository root
  const currentDir = Path.dirname(fileURLToPath(import.meta.url));
  let bundledAvatarsDir = Path.resolve(currentDir, "../../avatars");
  if (!FS.existsSync(bundledAvatarsDir)) {
    bundledAvatarsDir = Path.resolve(currentDir, "../avatars");
  }

  return {
    configDir,
    dataDir,
    stateDir,
    runtimeDir,
    snapshotPath,
    statePath,
    scratchWorkspaceDir,
    companionSettingsPath,
    socketPath,
    userAvatarsDir,
    avatarStudioDir,
    bundledAvatarsDir,
  };
}

export function parseSocketSubjectKey(req: { [k: string]: unknown }): SubjectKey | null {
  const subjectId = String(req.subjectId || "");
  return parseSubjectIdToKey(subjectId) ?? null;
}

export function requireCliSubjectId(arg: string | undefined, usage: string): string {
  if (!arg) {
    console.error(usage);
    process.exit(1);
  }
  if (!parseSubjectIdToKey(arg)) {
    console.error(`Invalid subject ID format: "${arg}".\n${usage}`);
    process.exit(1);
  }
  return arg;
}

export function parseSubjectKeyFromRequest(req: { subjectId?: unknown }): SubjectKey {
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

function resolveStartWorkspaceCwd(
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

export function decodeStartRequest(req: Record<string, unknown>): {
  mode?: StartThreadMode;
  cwd?: string;
  prompt: string;
  title?: string;
  providerId?: string;
  providerInstanceId?: string;
  runtimeMode?: CompanionRuntimeMode;
  model?: string;
} {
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
  const model = readTrimmedString(req.model);
  return {
    ...(mode !== undefined ? { mode } : {}),
    ...(resolvedCwd !== undefined ? { cwd: resolvedCwd } : {}),
    prompt: String(req.prompt || ""),
    ...(req.title ? { title: String(req.title) } : {}),
    ...(providerId ? { providerId } : {}),
    ...(providerInstanceId ? { providerInstanceId } : {}),
    ...(runtimeMode ? { runtimeMode } : {}),
    ...(model ? { model } : {}),
  };
}

export function decodePromptRequest(req: Record<string, unknown>): {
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

export function decodeApproveRequest(req: Record<string, unknown>): {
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

export function decodeResumeRequest(req: Record<string, unknown>): {
  subjectKey: SubjectKey;
  prompt?: string;
} {
  const subjectKey = parseSubjectKeyFromRequest(req);
  return {
    subjectKey,
    ...(req.prompt ? { prompt: String(req.prompt) } : {}),
  };
}

export function decodeGetHistoryRequest(req: Record<string, unknown>): {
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

export function decodeSearchHistoricalRequest(req: Record<string, unknown>): {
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

export function decodeGetDetailRequest(req: Record<string, unknown>): GetThreadDetailInput {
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

export function decodeOpenArtifactRequest(req: Record<string, unknown>): {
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

export function decodeSubjectKeyRequest(req: Record<string, unknown>): {
  subjectKey: SubjectKey;
} {
  const subjectKey = parseSubjectKeyFromRequest(req);
  return { subjectKey };
}

export const decodeOpenDiffRequest = decodeSubjectKeyRequest;

export function decodeForkRequest(req: Record<string, unknown>): ForkThreadInput {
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

export function decodeDismissRemediationRequest(req: Record<string, unknown>): {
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

export function decodeAvatarGenerateRequest(req: Record<string, unknown>): AvatarBuilderRequest {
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

export function decodeMutateProviderInstanceRequest(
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

export function decodeSetDefaultProviderInstanceRequest(req: Record<string, unknown>): {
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

export function decodeProviderTarget(req: Record<string, unknown>): ProviderTarget {
  const rawProviderId = readTrimmedString(req.providerId);
  const rawInstanceId = readTrimmedString(req.instanceId);
  return {
    providerId: rawProviderId || "codex",
    ...(rawInstanceId ? { instanceId: rawInstanceId } : {}),
  };
}

export type ParsedAuthCliCommand =
  | { ok: true; payload: Record<string, unknown> }
  | { ok: false; usage: string };

export type ParsedProviderCliCommand = ParsedAuthCliCommand;

const PROVIDER_CLI_USAGE =
  "Usage: tomigarchy [companion] provider <list|status|create|upsert|remove|default> ...";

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
    const positional = restArgs.filter((a) => !a.startsWith("-")).map((a) => a.trim()).filter(Boolean);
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

    if (positional.length !== 1 || !providerId) {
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

const AUTH_SOCKET_COMMANDS: Record<string, "authStart" | "authCancel" | "authLogout"> = {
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
  const positionalArgs: string[] = [];

  for (const arg of restArgs) {
    if (arg.startsWith("--provider=") || arg.startsWith("--provider-id=")) {
      const value = arg.slice(arg.indexOf("=") + 1).trim();
      if (value) providerId = value;
    } else if (arg.startsWith("--instance=") || arg.startsWith("--instance-id=")) {
      const value = arg.slice(arg.indexOf("=") + 1).trim();
      if (value) instanceId = value;
    } else if (arg) {
      positionalArgs.push(arg);
    }
  }

  const target = {
    ...(providerId ? { providerId } : {}),
    ...(instanceId ? { instanceId } : {}),
  };

  if (subcommand === "setup") {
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

  const socketCommand = AUTH_SOCKET_COMMANDS[subcommand];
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
    usage: "Usage: tomigarchy [companion] auth <status|setup|login|cancel|logout> [--provider=ID] [--instance=ID]",
  };
}

export async function executeSocketCommand(
  socketPath: string,
  payload: Record<string, unknown>,
): Promise<void> {
  try {
    const resp = await sendSocketCommand(socketPath, payload);
    console.log(JSON.stringify(resp, null, 2));
  } catch (e: any) {
    console.error(`Error communicating with companion daemon: ${e.message}`);
    process.exit(1);
  }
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

export function createDaemonSocketServer(companion: ReturnType<typeof createCompanion>): Net.Server {
  return Net.createServer((socket) => {
    let buf = "";
    socket.on("data", async (chunk) => {
      buf += chunk.toString("utf8");
      const newlineIndex = buf.indexOf("\n");
      if (newlineIndex === -1) return;
      const line = buf.slice(0, newlineIndex).trim();
      buf = buf.slice(newlineIndex + 1);

      try {
        const req = JSON.parse(line) as { command: string; [k: string]: unknown };
        const requireSocketSubject = (): SubjectKey | null => {
          const key = parseSocketSubjectKey(req);
          if (!key) {
            socket.write(JSON.stringify({ ok: false, error: "invalid_subject_id" }) + "\n");
            return null;
          }
          return key;
        };

        const handleDispatch = async (action: () => Promise<unknown> | unknown) => {
          try {
            const result = await action();
            socket.write(JSON.stringify({ ok: true, result }) + "\n");
          } catch (e: any) {
            socket.write(JSON.stringify({ ok: false, error: e?.message ?? String(e) }) + "\n");
          }
        };

        if (req.command === "acknowledge") {
          const key = requireSocketSubject();
          if (!key) return;
          await handleDispatch(() => companion.dispatch({ type: "acknowledge", subjectKey: key }));
        } else if (req.command === "start") {
          await handleDispatch(() => {
            const decoded = decodeStartRequest(req);
            return companion.dispatch({
              type: "start",
              ...(decoded.mode !== undefined ? { mode: decoded.mode } : {}),
              ...(decoded.providerId !== undefined ? { providerId: decoded.providerId } : {}),
              ...(decoded.providerInstanceId !== undefined
                ? { providerInstanceId: decoded.providerInstanceId }
                : {}),
              ...(decoded.cwd !== undefined ? { cwd: decoded.cwd } : {}),
              prompt: decoded.prompt,
              ...(decoded.title !== undefined ? { title: decoded.title } : {}),
              ...(decoded.runtimeMode !== undefined ? { runtimeMode: decoded.runtimeMode } : {}),
              ...(decoded.model !== undefined ? { model: decoded.model } : {}),
            });
          });
        } else if (req.command === "prompt") {
          await handleDispatch(() => {
            const decoded = decodePromptRequest(req);
            return companion.dispatch({
              type: "prompt",
              subjectKey: decoded.subjectKey,
              text: decoded.text,
              ...(decoded.deliveryMode ? { deliveryMode: decoded.deliveryMode } : {}),
            });
          });
        } else if (req.command === "stop") {
          const key = requireSocketSubject();
          if (!key) return;
          await handleDispatch(() =>
            companion.dispatch({
              type: "stop",
              subjectKey: key,
            }),
          );
        } else if (req.command === "approve") {
          await handleDispatch(() => {
            const decoded = decodeApproveRequest(req);
            return companion.dispatch({
              type: "approve",
              subjectKey: decoded.subjectKey,
              turnId: decoded.turnId,
              requestId: decoded.requestId,
              decision: decoded.decision,
            });
          });
        } else if (req.command === "answer") {
          await handleDispatch(() => {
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
          });
        } else if (req.command === "resume") {
          await handleDispatch(() => {
            const decoded = decodeResumeRequest(req);
            return companion.dispatch({
              type: "resume",
              subjectKey: decoded.subjectKey,
              ...(decoded.prompt !== undefined ? { prompt: decoded.prompt } : {}),
            });
          });
        } else if (req.command === "fork") {
          await handleDispatch(() => {
            const decoded = decodeForkRequest(req);
            return companion.dispatch({
              type: "fork",
              ...decoded,
            });
          });
        } else if (req.command === "dismissRemediation") {
          await handleDispatch(() => {
            const decoded = decodeDismissRemediationRequest(req);
            return companion.dispatch({
              type: "dismissRemediation",
              ...decoded,
            });
          });
        } else if (req.command === "avatarGenerate") {
          await handleDispatch(() => {
            const decoded = decodeAvatarGenerateRequest(req);
            const xdg = resolveXdgPaths();
            return launchAvatarBuilderThread({
              companion,
              request: decoded,
              studioDir: xdg.avatarStudioDir,
              userAvatarsDir: xdg.userAvatarsDir,
            });
          });
        } else if (req.command === "configureProvider") {
          await handleDispatch(() => companion.dispatch({
            type: "configureProvider",
            ...resolveProviderAdminTarget({
              ...(req.providerId ? { providerId: String(req.providerId) } : {}),
              ...(req.instanceId ? { instanceId: String(req.instanceId) } : {}),
            }, companion.getSnapshot().engine.providers ?? []),
            setupMode: req.setupMode === "managed" ? "managed" : "existing",
            ...(req.binaryPath ? { binaryPath: String(req.binaryPath) } : {}),
            ...(req.homePath ? { homePath: String(req.homePath) } : {}),
            ...(req.shadowHomePath ? { shadowHomePath: String(req.shadowHomePath) } : {}),
            ...(req.launchArgs ? { launchArgs: String(req.launchArgs) } : {}),
          }));
        } else if (req.command === "mutateProviderInstance") {
          await handleDispatch(() => {
            const decoded = decodeMutateProviderInstanceRequest(req);
            return companion.dispatch({
              type: "mutateProviderInstance",
              ...decoded,
            });
          });
        } else if (req.command === "setDefaultProviderInstance") {
          await handleDispatch(() => {
            const decoded = decodeSetDefaultProviderInstanceRequest(req);
            return companion.dispatch({
              type: "setDefaultProviderInstance",
              providerInstanceId: decoded.providerInstanceId,
            });
          });
        } else if (
          req.command === "authStart" ||
          req.command === "authCancel" ||
          req.command === "authLogout"
        ) {
          const target = resolveProviderAdminTarget({
              ...(req.providerId ? { providerId: String(req.providerId) } : {}),
              ...(req.instanceId ? { instanceId: String(req.instanceId) } : {}),
            }, companion.getSnapshot().engine.providers ?? []);
          const commandType = req.command;
          await handleDispatch(() =>
            companion.dispatch(
              commandType === "authStart"
                ? { type: "authStart", ...target }
                : commandType === "authCancel"
                  ? { type: "authCancel", ...target }
                  : { type: "authLogout", ...target },
            ),
          );
        } else if (req.command === "getSettings") {
          socket.write(JSON.stringify({ ok: true, settings: companion.getSettings() }) + "\n");
        } else if (req.command === "getSnapshot") {
          socket.write(JSON.stringify({ ok: true, snapshot: companion.getSnapshot() }) + "\n");
        } else if (req.command === "getHistory") {
          const decoded = decodeGetHistoryRequest(req);
          const history = await companion.getHistory(decoded);
          socket.write(JSON.stringify({ ok: true, history }) + "\n");
        } else if (req.command === "searchHistorical") {
          const decoded = decodeSearchHistoricalRequest(req);
          const historical = companion.searchHistoricalThreads(decoded);
          socket.write(JSON.stringify({ ok: true, historical }) + "\n");
        } else if (req.command === "getNewThreadContext") {
          const decoded = decodeSearchHistoricalRequest(req);
          const context = companion.getNewThreadContext(decoded);
          socket.write(JSON.stringify({ ok: true, context }) + "\n");
        } else if (req.command === "getDetail") {
          const decoded = decodeGetDetailRequest(req);
          const detail = await companion.getDetail(decoded);
          socket.write(JSON.stringify({ ok: true, detail }) + "\n");
        } else if (req.command === "openArtifact") {
          await handleDispatch(() => {
            const decoded = decodeOpenArtifactRequest(req);
            return companion.openArtifact(decoded);
          });
        } else if (req.command === "openDiff") {
          await handleDispatch(() => {
            const decoded = decodeOpenDiffRequest(req);
            return companion.openDiff(decoded);
          });
        } else if (req.command === "getWorkspace") {
          const decoded = decodeSubjectKeyRequest(req);
          const result = await companion.getWorkspaceDir(decoded);
          socket.write(JSON.stringify({ ok: true, ...result }) + "\n");
        } else if (req.command === "status") {
          socket.write(JSON.stringify({ ok: true, engine: companion.getSnapshot().engine }) + "\n");
        } else {
          socket.write(JSON.stringify({ ok: false, error: "unknown_command" }) + "\n");
        }
      } catch (err: any) {
        socket.write(JSON.stringify({ ok: false, error: err?.message || String(err) }) + "\n");
      }
    });
  });
}

export async function runDaemon(): Promise<void> {
  const paths = resolveXdgPaths();
  FS.mkdirSync(paths.configDir, { recursive: true, mode: 0o700 });
  FS.mkdirSync(paths.stateDir, { recursive: true, mode: 0o700 });
  FS.mkdirSync(paths.runtimeDir, { recursive: true, mode: 0o700 });

  let runtime: any;
  let companion: any;
  try {
    runtime = await startCompanionRuntime({
      companionOptions: {
        stateFile: paths.statePath,
        snapshotFile: paths.snapshotPath,
        settingsFile: paths.companionSettingsPath,
        scratchWorkspaceDir: paths.scratchWorkspaceDir,
      },
    });
    companion = runtime.companion;
  } catch (err: any) {
    console.warn(`[tomigarchy-companion] Managed engine startup deferred (${err?.message}); running standalone aggregator.`);
    companion = createCompanion({
      stateFile: paths.statePath,
      snapshotFile: paths.snapshotPath,
      settingsFile: paths.companionSettingsPath,
      scratchWorkspaceDir: paths.scratchWorkspaceDir,
    });
  }

  // Clean up existing dead socket
  try {
    if (FS.existsSync(paths.socketPath)) {
      FS.unlinkSync(paths.socketPath);
    }
  } catch {
    /* ignore */
  }

  const server = createDaemonSocketServer(companion);

  server.listen(paths.socketPath, () => {
    try {
      FS.chmodSync(paths.socketPath, 0o600);
    } catch {
      /* ignore */
    }
    console.log(`[tomigarchy-companion] Daemon listening on ${paths.socketPath}`);
    console.log(`[tomigarchy-companion] Presentation snapshot: ${paths.snapshotPath}`);
  });

  const cleanup = async () => {
    console.log("[tomigarchy-companion] Shutting down...");
    server.close();
    try {
      if (FS.existsSync(paths.socketPath)) {
        FS.unlinkSync(paths.socketPath);
      }
    } catch {
      /* ignore */
    }
    if (runtime) {
      await runtime.dispose();
    } else {
      await companion.dispose();
    }
    process.exit(0);
  };

  process.on("SIGINT", cleanup);
  process.on("SIGTERM", cleanup);
}

export async function runCli(args: string[]): Promise<void> {
  if (args[0] === "companion") {
    return runCli(args.slice(1));
  }

  const command = args[0] || "help";
  const paths = resolveXdgPaths();

  switch (command) {
    case "daemon":
    case "serve": {
      await runDaemon();
      break;
    }

    case "acknowledge": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy [companion] acknowledge <subjectId>",
      );
      await executeSocketCommand(paths.socketPath, {
        command: "acknowledge",
        subjectId,
      });
      break;
    }

    case "start": {
      let workspace: string | undefined;
      let mode: StartThreadMode | undefined;
      let prompt = "";
      let title: string | undefined;
      let providerId: string | undefined;
      let providerInstanceId: string | undefined;
      let runtimeMode: CompanionRuntimeMode | undefined;
      let model: string | undefined;

      for (let i = 1; i < args.length; i++) {
        const arg = args[i];
        if (!arg) continue;
        if (arg === "--blank") {
          mode = "blank";
        } else if (arg === "--same-as-last") {
          mode = "same-as-last";
        } else if (arg.startsWith("--mode=")) {
          const val = arg.slice("--mode=".length).trim();
          if (!isStartThreadMode(val)) {
            console.error(
              `Invalid start mode "${val}". Expected one of: ${START_THREAD_MODES.join(", ")}`,
            );
            process.exit(1);
          }
          mode = val;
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
            console.error(
              `Invalid runtime mode "${val}". Expected one of: ${COMPANION_RUNTIME_MODES.join(", ")}`,
            );
            process.exit(1);
          }
          runtimeMode = val;
        } else if (arg.startsWith("--model=")) {
          const val = arg.slice("--model=".length).trim();
          if (val) model = val;
        } else if (!prompt) {
          prompt = arg;
        }
      }

      const cwdCheck = resolveStartWorkspaceCwd(mode, workspace ?? "");
      if (!cwdCheck.ok) {
        console.error(cwdCheck.error);
        process.exit(1);
      }
      const resolvedCwd = cwdCheck.cwd;

      await executeSocketCommand(paths.socketPath, {
        command: "start",
        ...(mode !== undefined ? { mode } : {}),
        ...(resolvedCwd !== undefined ? { cwd: resolvedCwd } : {}),
        prompt,
        ...(title !== undefined ? { title } : {}),
        ...(providerId ? { providerId } : {}),
        ...(providerInstanceId ? { providerInstanceId } : {}),
        ...(runtimeMode ? { runtimeMode } : {}),
        ...(model ? { model } : {}),
      });
      break;
    }

    case "prompt": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy [companion] prompt <subjectId> <message> [--steer|--queue]",
      );
      let deliveryMode: PromptDeliveryMode | undefined;
      const messageTokens: string[] = [];
      for (let i = 2; i < args.length; i++) {
        const arg = args[i];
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
        console.error("Usage: tomigarchy [companion] prompt <subjectId> <message> [--steer|--queue]");
        process.exit(1);
      }
      await executeSocketCommand(paths.socketPath, {
        command: "prompt",
        subjectId,
        text: message,
        ...(deliveryMode ? { deliveryMode } : {}),
      });
      break;
    }

    case "stop": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy [companion] stop <subjectId>",
      );
      await executeSocketCommand(paths.socketPath, {
        command: "stop",
        subjectId,
      });
      break;
    }

    case "approve": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy [companion] approve <subjectId> <requestId> <turnId> [decision]",
      );
      const requestId = args[2];
      const turnId = args[3];
      const decision = parseApprovalDecision(args[4]);
      if (!requestId || !turnId) {
        console.error("Usage: tomigarchy [companion] approve <subjectId> <requestId> <turnId> [decision]");
        process.exit(1);
      }
      if (!decision) {
        console.error(
          `Invalid decision "${args[4]}". Expected one of: ${APPROVAL_DECISIONS.join(", ")}`,
        );
        process.exit(1);
      }
      await executeSocketCommand(paths.socketPath, {
        command: "approve",
        subjectId,
        requestId,
        turnId,
        decision,
      });
      break;
    }

    case "answer": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy [companion] answer <subjectId> <requestId> <turnId> <answer> [--question-id=<id>]",
      );
      const requestId = args[2];
      const turnId = args[3];
      let questionId: string | undefined;
      const answerTokens: string[] = [];
      for (let i = 4; i < args.length; i++) {
        const arg = args[i];
        if (!arg) continue;
        if (arg.startsWith("--question-id=")) {
          questionId = arg.slice("--question-id=".length);
        } else {
          answerTokens.push(arg);
        }
      }
      const answer = answerTokens.join(" ");
      if (!requestId || !turnId || !answer) {
        console.error(
          "Usage: tomigarchy [companion] answer <subjectId> <requestId> <turnId> <answer> [--question-id=<id>]",
        );
        process.exit(1);
      }
      await executeSocketCommand(paths.socketPath, {
        command: "answer",
        subjectId,
        requestId,
        turnId,
        answer,
        ...(questionId !== undefined ? { questionId } : {}),
        answers: normalizeAnswerMap(answer, questionId),
      });
      break;
    }

    case "resume": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy [companion] resume <subjectId> [message]",
      );
      const message = args.slice(2).join(" ") || undefined;
      await executeSocketCommand(paths.socketPath, {
        command: "resume",
        subjectId,
        prompt: message,
      });
      break;
    }

    case "provider": {
      const parsed = parseProviderCliArgs(args[1] || "list", args.slice(2));
      if (!parsed.ok) {
        console.error(parsed.usage);
        process.exit(1);
      }
      await executeSocketCommand(paths.socketPath, parsed.payload);
      break;
    }

    case "history": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy [companion] history <subjectId> [--cursor=CURSOR]",
      );
      let cursor: string | undefined;
      for (let i = 2; i < args.length; i++) {
        const arg = args[i];
        if (!arg) continue;
        if (arg.startsWith("--cursor=")) {
          const val = arg.slice("--cursor=".length).trim();
          if (val) cursor = val;
        }
      }
      await executeSocketCommand(paths.socketPath, {
        command: "getHistory",
        subjectId,
        ...(cursor !== undefined ? { cursor } : {}),
      });
      break;
    }

    case "historical":
    case "new-thread-context": {
      let query = "";
      let limit: number | undefined;
      const positional: string[] = [];
      for (let i = 1; i < args.length; i++) {
        const arg = args[i];
        if (!arg) continue;
        if (arg.startsWith("--query=")) {
          query = arg.slice("--query=".length).trim();
        } else if (arg.startsWith("--limit=")) {
          const rawLimit = arg.slice("--limit=".length).trim();
          try {
            limit = normalizeHistoricalLimit(rawLimit);
          } catch {
            console.error(`Invalid limit "${rawLimit}". Expected a positive number.`);
            process.exit(1);
          }
        } else if (!arg.startsWith("-")) {
          positional.push(arg);
        }
      }
      if (!query && positional.length > 0) {
        query = positional.join(" ").trim();
      }
      await executeSocketCommand(paths.socketPath, {
        command: command === "new-thread-context" ? "getNewThreadContext" : "searchHistorical",
        ...(query ? { query } : {}),
        ...(limit !== undefined ? { limit } : {}),
      });
      break;
    }

    case "detail": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy [companion] detail <subjectId> [--item-id=ID] [--request-id=ID] [--turn-id=ID]",
      );
      let itemId: string | undefined;
      let requestId: string | undefined;
      let turnId: string | undefined;
      for (let i = 2; i < args.length; i++) {
        const arg = args[i];
        if (!arg) continue;
        if (arg.startsWith("--item-id=")) {
          const val = arg.slice("--item-id=".length).trim();
          if (val) itemId = val;
        } else if (arg.startsWith("--request-id=")) {
          const val = arg.slice("--request-id=".length).trim();
          if (val) requestId = val;
        } else if (arg.startsWith("--turn-id=")) {
          const val = arg.slice("--turn-id=".length).trim();
          if (val) turnId = val;
        }
      }
      await executeSocketCommand(paths.socketPath, {
        command: "getDetail",
        subjectId,
        ...(itemId !== undefined ? { itemId } : {}),
        ...(requestId !== undefined ? { requestId } : {}),
        ...(turnId !== undefined ? { turnId } : {}),
      });
      break;
    }

    case "open-artifact": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy [companion] open-artifact <subjectId> <relativePath>",
      );
      const artifactPath = args.slice(2).join(" ").trim();
      if (!artifactPath) {
        console.error("Usage: tomigarchy [companion] open-artifact <subjectId> <relativePath>");
        process.exit(1);
      }
      await executeSocketCommand(paths.socketPath, {
        command: "openArtifact",
        subjectId,
        path: artifactPath,
      });
      break;
    }

    case "open-diff": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy [companion] open-diff <subjectId>",
      );
      await executeSocketCommand(paths.socketPath, {
        command: "openDiff",
        subjectId,
      });
      break;
    }

    case "workspace": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy [companion] workspace <subjectId>",
      );
      await executeSocketCommand(paths.socketPath, {
        command: "getWorkspace",
        subjectId,
      });
      break;
    }

    case "fork": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy [companion] fork <subjectId> [--instance=ID] [--provider=ID] [--title=TEXT]",
      );
      let instanceId: string | undefined;
      let providerId: string | undefined;
      let title: string | undefined;
      for (let i = 2; i < args.length; i++) {
        const arg = args[i];
        if (!arg) continue;
        if (arg.startsWith("--instance=") || arg.startsWith("--instance-id=")) {
          const val = arg.slice(arg.indexOf("=") + 1).trim();
          if (val) instanceId = val;
        } else if (arg.startsWith("--provider=") || arg.startsWith("--provider-id=")) {
          const val = arg.slice(arg.indexOf("=") + 1).trim();
          if (val) providerId = val;
        } else if (arg.startsWith("--title=")) {
          const val = arg.slice("--title=".length).trim();
          if (val) title = val;
        }
      }
      await executeSocketCommand(paths.socketPath, {
        command: "fork",
        subjectId,
        ...(instanceId !== undefined ? { instanceId } : {}),
        ...(providerId !== undefined ? { providerId } : {}),
        ...(title !== undefined ? { title } : {}),
      });
      break;
    }

    case "dismiss-remediation": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy [companion] dismiss-remediation <subjectId> [--request-id=ID]",
      );
      let requestId: string | undefined;
      for (let i = 2; i < args.length; i++) {
        const arg = args[i];
        if (!arg) continue;
        if (arg.startsWith("--request-id=")) {
          const val = arg.slice("--request-id=".length).trim();
          if (val) requestId = val;
        }
      }
      await executeSocketCommand(paths.socketPath, {
        command: "dismissRemediation",
        subjectId,
        ...(requestId !== undefined ? { requestId } : {}),
      });
      break;
    }

    case "auth": {
      const parsed = parseAuthCliArgs(args[1] || "status", args.slice(2));
      if (!parsed.ok) {
        console.error(parsed.usage);
        process.exit(1);
      }
      await executeSocketCommand(paths.socketPath, parsed.payload);
      break;
    }

    case "snapshot": {
      if (!FS.existsSync(paths.snapshotPath)) {
        console.error(`Snapshot file not found at ${paths.snapshotPath}`);
        process.exit(1);
      }
      const raw = FS.readFileSync(paths.snapshotPath, "utf8");
      console.log(raw);
      break;
    }

    case "avatars": {
      if (args[1] === "generate") {
        const parsed = parseAvatarGenerateCliArgs(args.slice(2));
        if (!parsed.ok) {
          console.error(parsed.error);
          process.exit(1);
        }
        await executeSocketCommand(paths.socketPath, parsed.payload);
        break;
      }
      if (args[1] === "delete") {
        const packId = args[2];
        if (!packId) {
          console.error("Usage: tomigarchy companion avatars delete <pack-id>");
          process.exit(1);
        }
        const res = deleteUserAvatarPack(packId, paths.userAvatarsDir, paths.bundledAvatarsDir);
        console.log(JSON.stringify(res, null, 2));
        if (!res.deleted) {
          process.exit(1);
        }
        break;
      }
      const packs = discoverAvatarPacks(paths.userAvatarsDir, paths.bundledAvatarsDir);
      console.log(JSON.stringify(packs, null, 2));
      break;
    }

    case "help":
    default: {
      console.log(`Tomigarchy CLI

Commands:
  serve, daemon                           Run the Tomigarchy daemon in the foreground
  acknowledge <subjectId>                 Acknowledge an unread outcome for a watched chat
  start [--same-as-last|--blank|--workspace=DIR] [--prompt=TEXT] [--provider=ID] [--instance=ID] [--runtime-mode=MODE] [--model=MODEL] Start a new managed chat
  prompt <subjectId> <message>            Send a prompt, steer, or queued follow-up to a managed chat
  stop <subjectId>                        Stop an active run on a running chat
  approve <subjectId> <reqId> <turnId>    Submit an approval decision (accept|acceptForSession|decline|cancel)
  answer <subjectId> <reqId> <turnId> <answer> [--question-id=ID] Answer a user question
  resume <subjectId> [message]            Resume an imported historical chat
  fork <subjectId> [--instance=ID] [--provider=ID] [--title=TEXT] Fork a chat to another account
  workspace <subjectId>                   Resolve the verified workspace directory for a chat
  historical [--query=TEXT] [--limit=N]   Search recent historical chats by title or workspace
  new-thread-context [--query=TEXT]       Fetch last launch config, scratch workspace, and recent historical chats
  provider list                           Show configured provider instances and status
  provider create|upsert <id> --provider=DRIVER [--label=NAME] [--env=K=V] Create or update a provider instance
  provider remove <id>                    Remove a provider instance
  provider default [<id>|--clear]         Get, set, or clear preferred default provider instance
  history <subjectId> [--cursor=C]        Query bounded thread conversation history
  detail <subjectId> [--item-id=ID] [--request-id=ID] [--turn-id=ID] Fetch full redacted inspection detail in memory
  open-artifact <subjectId> <relPath>     Open a real workspace artifact via the desktop default opener
  open-diff <subjectId>                   Launch the configured external diff command in the thread workspace
  auth status                             Show provider and authentication status
  auth setup <cli|chatgpt|--managed|--existing> [--provider=ID] [--instance=ID] Configure provider auth mode
  auth login [--provider=ID] [--instance=ID]  Start provider OAuth sign-in flow
  auth cancel [--provider=ID] [--instance=ID] Cancel an in-progress provider auth flow
  auth logout [--provider=ID] [--instance=ID] Log out a provider instance
  snapshot                                Print the current public presentation snapshot
  avatars                                 List available bundled and user avatar packs
  avatars generate --prompt=TEXT [opts]   Provision Avatar Studio and start a Tomigarchy Builder chat
  avatars delete <pack-id>                Delete a custom user avatar pack
`);
      break;
    }
  }
}
