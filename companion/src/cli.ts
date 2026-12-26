import * as FS from "node:fs";
import * as Path from "node:path";

import { supportsSetupMode } from "./providerIdentity.ts";
import { parseAvatarGenerateCliArgs } from "./avatarBuilder.ts";
import { deleteUserAvatarPack, discoverAvatarPacks } from "./avatarPack.ts";
import { detectDeveloperTools } from "./developerTools.ts";
import {
  createCompanion,
  formatSubjectKey,
  normalizeAnswerMap,
  normalizeHistoricalLimit,
  parseSubjectIdToKey,
} from "./companion.ts";
import {
  createDaemonSocketServer,
  parseApprovalDecision,
  resolveStartWorkspaceCwd,
  sendSocketCommand,
} from "./daemonProtocol.ts";
import {
  isValidDirectory,
  resolveAndValidateWorkspaceDirectory,
  resolveWorkspacePath,
  resolveXdgPaths,
  validateWorkspaceDirectory,
} from "./paths.ts";
import {
  APPROVAL_DECISIONS,
  COMPANION_RUNTIME_MODES,
  START_THREAD_MODES,
  isCompanionRuntimeMode,
  isScratchCleanupPolicy,
  isStartThreadMode,
  type CompanionCommandResult,
  type CompanionProviderSetupMode,
  type CompanionRuntimeMode,
  type PromptDeliveryMode,
  type ProviderInstanceEnvironmentEntry,
  type ScratchCleanupPolicy,
  type StartThreadMode,
} from "./types.ts";

export { isValidDirectory, parseSubjectIdToKey, resolveAndValidateWorkspaceDirectory };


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

export type ParsedCliCommand =
  | { ok: true; payload: Record<string, unknown> }
  | { ok: false; usage: string };

export type ParsedAuthCliCommand = ParsedCliCommand;
export type ParsedProviderCliCommand = ParsedCliCommand;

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
      if (arg.startsWith("--retention=")) {
        const val = arg.slice("--retention=".length).trim().toLowerCase();
        const candidate: unknown = /^\d+$/u.test(val) ? Number(val) : val;
        if (!isScratchCleanupPolicy(candidate)) {
          return { ok: false, usage };
        }
        retention = candidate;
      } else if (arg.startsWith("--delete-non-empty=")) {
        const val = arg.slice("--delete-non-empty=".length).trim().toLowerCase();
        if (val === "true" || val === "1" || val === "on") {
          deleteNonEmpty = true;
        } else if (val === "false" || val === "0" || val === "off") {
          deleteNonEmpty = false;
        } else {
          return { ok: false, usage };
        }
      } else {
        return { ok: false, usage };
      }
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

export async function runDaemon(): Promise<void> {
  const paths = resolveXdgPaths();
  FS.mkdirSync(paths.configDir, { recursive: true, mode: 0o700 });
  FS.mkdirSync(paths.stateDir, { recursive: true, mode: 0o700 });
  FS.mkdirSync(paths.runtimeDir, { recursive: true, mode: 0o700 });

  let runtime: any;
  let companion: any;
  try {
    const { startCompanionRuntime } = await import("./t3EngineAdapter.ts");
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
      let workspaceId: string | undefined;
      let mode: StartThreadMode | undefined;
      let prompt = "";
      let title: string | undefined;
      let providerId: string | undefined;
      let providerInstanceId: string | undefined;
      let runtimeMode: CompanionRuntimeMode | undefined;
      let model: string | undefined;
      let thinking: string | undefined;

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
            console.error(
              `Invalid runtime mode "${val}". Expected one of: ${COMPANION_RUNTIME_MODES.join(", ")}`,
            );
            process.exit(1);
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
        console.error(cwdCheck.error);
        process.exit(1);
      }
      const resolvedCwd = cwdCheck.cwd;

      await executeSocketCommand(paths.socketPath, {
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

    case "settle": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy [companion] settle <subjectId>",
      );
      await executeSocketCommand(paths.socketPath, {
        command: "settle",
        subjectId,
      });
      break;
    }

    case "unsettle": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy [companion] unsettle <subjectId>",
      );
      await executeSocketCommand(paths.socketPath, {
        command: "unsettle",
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

    case "handoff": {
      const handoffUsage =
        "Usage: tomigarchy [companion] handoff <subjectId> <prompt> --instance=ID [--provider=ID] [--model=SLUG] [--thinking=LEVEL]";
      const subjectId = requireCliSubjectId(args[1], handoffUsage);
      let instanceId: string | undefined;
      let providerId: string | undefined;
      let model: string | undefined;
      let thinking: string | undefined;
      const promptParts: string[] = [];
      for (let i = 2; i < args.length; i++) {
        const arg = args[i];
        if (!arg) continue;
        if (arg.startsWith("--instance=") || arg.startsWith("--instance-id=")) {
          const val = arg.slice(arg.indexOf("=") + 1).trim();
          if (val) instanceId = val;
        } else if (arg.startsWith("--provider=") || arg.startsWith("--provider-id=")) {
          const val = arg.slice(arg.indexOf("=") + 1).trim();
          if (val) providerId = val;
        } else if (arg.startsWith("--model=")) {
          const val = arg.slice("--model=".length).trim();
          if (val) model = val;
        } else if (arg.startsWith("--thinking=")) {
          const val = arg.slice("--thinking=".length).trim();
          if (val) thinking = val;
        } else {
          promptParts.push(arg);
        }
      }
      const prompt = promptParts.join(" ").trim();
      if (!prompt || !instanceId) {
        console.error(handoffUsage);
        process.exit(1);
      }
      await executeSocketCommand(paths.socketPath, {
        command: "handoff",
        subjectId,
        prompt,
        instanceId,
        ...(providerId !== undefined ? { providerId } : {}),
        ...(model !== undefined ? { model } : {}),
        ...(thinking !== undefined ? { thinking } : {}),
      });
      break;
    }

    case "promote": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy [companion] promote <subjectId> [--name=TEXT] [--destination=DIR]",
      );
      let name: string | undefined;
      let destinationDir: string | undefined;
      for (let i = 2; i < args.length; i++) {
        const arg = args[i];
        if (!arg) continue;
        if (arg.startsWith("--name=")) {
          const val = arg.slice("--name=".length).trim();
          if (val) name = val;
        } else if (arg.startsWith("--destination=") || arg.startsWith("--destination-dir=")) {
          const val = arg.slice(arg.indexOf("=") + 1);
          if (val) destinationDir = val;
        }
      }
      await executeSocketCommand(paths.socketPath, {
        command: "promote",
        subjectId,
        ...(name !== undefined ? { name } : {}),
        ...(destinationDir !== undefined ? { destinationDir } : {}),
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

    case "snooze": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy [companion] snooze <subjectId> [--mode=remind|auto_send] [--draft=TEXT]",
      );
      let mode = "remind";
      let draft: string | undefined;
      for (let i = 2; i < args.length; i++) {
        const arg = args[i];
        if (!arg) continue;
        if (arg.startsWith("--mode=")) {
          mode = arg.slice("--mode=".length).trim() || "remind";
        } else if (arg.startsWith("--draft=")) {
          draft = arg.slice("--draft=".length);
        }
      }
      await executeSocketCommand(paths.socketPath, {
        command: "snooze",
        subjectId,
        mode,
        ...(draft !== undefined ? { draft } : {}),
      });
      break;
    }

    case "snooze-draft": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy [companion] snooze-draft <subjectId> [--text=TEXT]",
      );
      let text: string | undefined;
      for (let i = 2; i < args.length; i++) {
        const arg = args[i];
        if (!arg) continue;
        if (arg.startsWith("--text=")) {
          text = arg.slice("--text=".length);
        }
      }
      if (text !== undefined) {
        await executeSocketCommand(paths.socketPath, {
          command: "updateSnoozeDraft",
          subjectId,
          draft: text,
        });
      } else {
        await executeSocketCommand(paths.socketPath, {
          command: "getSnoozeDraft",
          subjectId,
        });
      }
      break;
    }

    case "cancel-snooze": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy [companion] cancel-snooze <subjectId>",
      );
      await executeSocketCommand(paths.socketPath, {
        command: "cancelSnooze",
        subjectId,
      });
      break;
    }

    case "snooze-delivered": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy [companion] snooze-delivered <subjectId> [--id=ID]",
      );
      let snoozeId: string | undefined;
      for (let i = 2; i < args.length; i++) {
        const arg = args[i];
        if (!arg) continue;
        if (arg.startsWith("--id=")) {
          const val = arg.slice("--id=".length).trim();
          if (val) snoozeId = val;
        }
      }
      await executeSocketCommand(paths.socketPath, {
        command: "markSnoozeDelivered",
        subjectId,
        ...(snoozeId !== undefined ? { snoozeId } : {}),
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

    case "detect-tools": {
      const detected = detectDeveloperTools();
      console.log(JSON.stringify(detected, null, 2));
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

    case "scratch-cleanup": {
      const subcommand = args[1] ?? "get";
      const parsed = parseScratchCleanupCliArgs(subcommand, args.slice(2));
      if (!parsed.ok) {
        console.error(parsed.usage);
        process.exit(1);
      }
      await executeSocketCommand(paths.socketPath, parsed.payload);
      break;
    }

    case "help":
    default: {
      console.log(`Tomigarchy CLI

Commands:
  serve, daemon                           Run the Tomigarchy daemon in the foreground
  acknowledge <subjectId>                 Acknowledge an unread outcome for a watched chat
  start [--same-as-last|--blank|--workspace=DIR] [--prompt=TEXT] [--provider=ID] [--instance=ID] [--runtime-mode=MODE] [--model=MODEL] [--thinking=LEVEL] Start a new managed session
  prompt <subjectId> <message>            Send a prompt, steer, or queued follow-up to a managed chat
  stop <subjectId>                        Stop an active run on a running chat
  approve <subjectId> <reqId> <turnId>    Submit an approval decision (accept|acceptForSession|decline|cancel)
  answer <subjectId> <reqId> <turnId> <answer> [--question-id=ID] Answer a user question
  resume <subjectId> [message]            Resume an imported historical chat
  fork <subjectId> [--instance=ID] [--provider=ID] [--title=TEXT] Fork a chat to another account
  handoff <subjectId> <prompt> --instance=ID [--provider=ID] [--model=SLUG] [--thinking=LEVEL] Continue an unavailable session on a ready account
  promote <subjectId> [--name=TEXT] [--destination=DIR] Turn a Scratch session into a project
  scratch-cleanup <get|set|run> [--retention=never|7|30|60|90] [--delete-non-empty=true|false] Configure or run archived Scratch folder cleanup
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
  detect-tools                            Detect installed local developer tools and system defaults
  auth status                             Show provider and authentication status
  auth setup <cli|chatgpt|--managed|--existing> [--provider=codex] [--instance=ID] Configure Codex auth mode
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
