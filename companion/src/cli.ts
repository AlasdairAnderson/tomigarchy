import * as ChildProcess from "node:child_process";
import * as FS from "node:fs";
import * as Net from "node:net";
import * as OS from "node:os";
import * as Path from "node:path";
import { fileURLToPath } from "node:url";

import { discoverAvatarPacks } from "./avatarPack.ts";
import { createCompanion, formatSubjectKey, normalizeAnswerMap, parseSubjectIdToKey } from "./companion.ts";
import {
  isValidDirectory,
  resolveAndValidateWorkspaceDirectory,
  resolveWorkspacePath,
  startCompanionRuntime,
  validateWorkspaceDirectory,
} from "./t3EngineAdapter.ts";
import type {
  ApprovalDecision,
  CompanionCommandResult,
  CompanionSnapshot,
  SubjectKey,
} from "./types.ts";

export { isValidDirectory, parseSubjectIdToKey, resolveAndValidateWorkspaceDirectory };

const APPROVAL_DECISIONS: ReadonlyArray<ApprovalDecision> = [
  "accept",
  "acceptForSession",
  "decline",
  "cancel",
];

export function parseApprovalDecision(value: unknown): ApprovalDecision | undefined {
  const decision = value === undefined || value === null || value === "" ? "accept" : String(value);
  return (APPROVAL_DECISIONS as ReadonlyArray<string>).includes(decision)
    ? (decision as ApprovalDecision)
    : undefined;
}

export function resolveXdgPaths(): {
  configDir: string;
  dataDir: string;
  stateDir: string;
  runtimeDir: string;
  snapshotPath: string;
  statePath: string;
  socketPath: string;
  userAvatarsDir: string;
  bundledAvatarsDir: string;
} {
  const home = process.env.HOME ?? OS.homedir();
  const configHome = process.env.XDG_CONFIG_HOME ?? Path.join(home, ".config");
  const dataHome = process.env.XDG_DATA_HOME ?? Path.join(home, ".local", "share");
  const stateHome = process.env.XDG_STATE_HOME ?? Path.join(home, ".local", "state");
  const runtimeHome = process.env.XDG_RUNTIME_DIR ?? stateHome;

  const configDir = Path.join(configHome, "tomigarchy");
  const dataDir = Path.join(dataHome, "tomigarchy");
  const stateDir = Path.join(stateHome, "tomigarchy");
  const runtimeDir = Path.join(runtimeHome, "tomigarchy");

  const snapshotPath = Path.join(stateDir, "snapshot.json");
  const statePath = Path.join(stateDir, "companion.json");
  const socketPath = Path.join(runtimeDir, "companion.sock");
  const userAvatarsDir = Path.join(dataDir, "avatars");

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
    socketPath,
    userAvatarsDir,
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

async function executeCliSocketCommand(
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

export function parseSubjectCommandTarget(
  args: string[],
  usage: string,
): { subjectId: string; subjectKey: SubjectKey } {
  const subjectId = args[1]?.trim();
  if (!subjectId) {
    console.error(`Usage: ${usage}`);
    process.exit(1);
  }
  const subjectKey = parseSubjectIdToKey(subjectId);
  if (!subjectKey) {
    console.error(`Invalid subject ID: ${subjectId}`);
    process.exit(1);
  }
  return { subjectId, subjectKey };
}

export function decodeStartRequest(req: Record<string, unknown>): {
  cwd: string;
  prompt: string;
  title?: string;
} {
  const resolvedCwd = validateWorkspaceDirectory(String(req.cwd || process.cwd()));
  return {
    cwd: resolvedCwd,
    prompt: String(req.prompt || ""),
    ...(req.title ? { title: String(req.title) } : {}),
  };
}

export function decodePromptRequest(req: Record<string, unknown>): {
  subjectKey: SubjectKey;
  text: string;
} {
  const subjectKey = parseSubjectKeyFromRequest(req);
  return {
    subjectKey,
    text: String(req.text || req.message || ""),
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

export async function runDaemon(): Promise<void> {
  const paths = resolveXdgPaths();
  FS.mkdirSync(paths.stateDir, { recursive: true, mode: 0o700 });
  FS.mkdirSync(paths.runtimeDir, { recursive: true, mode: 0o700 });

  let runtime: any;
  let companion: any;
  try {
    runtime = await startCompanionRuntime({
      companionOptions: {
        stateFile: paths.statePath,
        snapshotFile: paths.snapshotPath,
      },
    });
    companion = runtime.companion;
  } catch (err: any) {
    console.warn(`[tomigarchy-companion] Managed engine startup deferred (${err?.message}); running standalone aggregator.`);
    companion = createCompanion({
      stateFile: paths.statePath,
      snapshotFile: paths.snapshotPath,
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

  const server = Net.createServer((socket) => {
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

        if (req.command === "acknowledge") {
          const key = requireSocketSubject();
          if (!key) return;
          const result = await companion.dispatch({ type: "acknowledge", subjectKey: key });
          socket.write(JSON.stringify({ ok: true, result }) + "\n");
        } else if (req.command === "start") {
          const dirCheck = resolveAndValidateWorkspaceDirectory(String(req.cwd || process.cwd()));
          if (!dirCheck.ok) {
            socket.write(JSON.stringify({ ok: false, error: dirCheck.error }) + "\n");
            return;
          }
          const result = await companion.dispatch({
            type: "start",
            providerId: "codex",
            cwd: dirCheck.path,
            prompt: String(req.prompt || ""),
            title: req.title ? String(req.title) : undefined,
          });
          socket.write(JSON.stringify({ ok: true, result }) + "\n");
        } else if (req.command === "reply" || req.command === "prompt") {
          const key = requireSocketSubject();
          if (!key) return;
          const result = await companion.dispatch({
            type: "prompt",
            subjectKey: key,
            text: String(req.text || req.message || ""),
          });
          socket.write(JSON.stringify({ ok: true, result }) + "\n");
        } else if (req.command === "approve") {
          const key = requireSocketSubject();
          if (!key) return;
          const decision = parseApprovalDecision(req.decision);
          if (!decision) {
            socket.write(JSON.stringify({ ok: false, error: "invalid_decision" }) + "\n");
            return;
          }
          const result = await companion.dispatch({
            type: "approve",
            subjectKey: key,
            turnId: String(req.turnId || ""),
            requestId: String(req.requestId || ""),
            decision,
          });
          socket.write(JSON.stringify({ ok: true, result }) + "\n");
        } else if (req.command === "answer") {
          const key = requireSocketSubject();
          if (!key) return;
          const text = String(req.answer ?? req.text ?? "");
          const questionId = req.questionId ? String(req.questionId) : undefined;
          let answers = req.answers as Record<string, unknown> | undefined;
          if (!answers && text) {
            answers = questionId ? { [questionId]: text } : { answer: text };
          }
          const result = await companion.dispatch({
            type: "answer",
            subjectKey: key,
            turnId: String(req.turnId || ""),
            requestId: String(req.requestId || ""),
            text,
            ...(questionId !== undefined ? { questionId } : {}),
            answers: answers ?? (questionId ? { [questionId]: text } : { answer: text }),
          });
          socket.write(JSON.stringify({ ok: true, result }) + "\n");
        } else if (req.command === "resume") {
          const key = requireSocketSubject();
          if (!key) return;
          const result = await companion.dispatch({
            type: "resume",
            subjectKey: key,
            prompt: req.prompt ? String(req.prompt) : undefined,
          });
          socket.write(JSON.stringify({ ok: true, result }) + "\n");
        } else if (req.command === "configureProvider") {
          const result = await companion.dispatch({
            type: "configureProvider",
            providerId: "codex",
            setupMode: req.setupMode === "managed" ? "managed" : "existing",
            binaryPath: req.binaryPath ? String(req.binaryPath) : undefined,
            homePath: req.homePath ? String(req.homePath) : undefined,
            shadowHomePath: req.shadowHomePath ? String(req.shadowHomePath) : undefined,
            launchArgs: req.launchArgs ? String(req.launchArgs) : undefined,
          });
          socket.write(JSON.stringify({ ok: true, result }) + "\n");
        } else if (req.command === "authStart") {
          const result = await companion.dispatch({
            type: "authStart",
            providerId: "codex",
            instanceId: req.instanceId ? String(req.instanceId) : undefined,
          });
          socket.write(JSON.stringify({ ok: true, result }) + "\n");
        } else if (req.command === "authCancel") {
          const result = await companion.dispatch({
            type: "authCancel",
            providerId: "codex",
            instanceId: req.instanceId ? String(req.instanceId) : undefined,
          });
          socket.write(JSON.stringify({ ok: true, result }) + "\n");
        } else if (req.command === "authLogout") {
          const result = await companion.dispatch({
            type: "authLogout",
            providerId: "codex",
            instanceId: req.instanceId ? String(req.instanceId) : undefined,
          });
          socket.write(JSON.stringify({ ok: true, result }) + "\n");
        } else if (req.command === "getSnapshot") {
          socket.write(JSON.stringify({ ok: true, snapshot: companion.getSnapshot() }) + "\n");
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

    case "service": {
      const action = args[1] || "status";
      const serviceName = "tomigarchy-companion.service";
      switch (action) {
        case "start":
        case "stop":
        case "restart":
        case "status": {
          const res = ChildProcess.spawnSync("systemctl", ["--user", action, serviceName], {
            stdio: "inherit",
          });
          if (res.status !== 0 && res.status !== null) {
            process.exit(res.status);
          }
          break;
        }
        case "enable": {
          const res = ChildProcess.spawnSync("systemctl", ["--user", "enable", "--now", serviceName], {
            stdio: "inherit",
          });
          if (res.status !== 0 && res.status !== null) {
            process.exit(res.status);
          }
          break;
        }
        case "disable": {
          const res = ChildProcess.spawnSync("systemctl", ["--user", "disable", "--now", serviceName], {
            stdio: "inherit",
          });
          if (res.status !== 0 && res.status !== null) {
            process.exit(res.status);
          }
          break;
        }
        case "logs": {
          const res = ChildProcess.spawnSync(
            "journalctl",
            ["--user", "-u", serviceName, "-n", "50", "--no-pager"],
            { stdio: "inherit" },
          );
          if (res.status !== 0 && res.status !== null) {
            process.exit(res.status);
          }
          break;
        }
        default: {
          console.error("Usage: tomigarchy service <start|stop|restart|status|enable|disable|logs>");
          process.exit(1);
        }
      }
      break;
    }

    case "plugin": {
      const currentDir = Path.dirname(fileURLToPath(import.meta.url));
      const repoDir = Path.resolve(currentDir, "../..");
      const installerScript = Path.join(repoDir, "install-omarchy-plugin.sh");
      const action = args[1] || "status";
      let installerArgs: string[] = [];
      switch (action) {
        case "install":
        case "setup":
          installerArgs = ["--install", ...args.slice(2)];
          break;
        case "uninstall":
        case "remove":
          installerArgs = ["--uninstall"];
          break;
        case "enable":
          installerArgs = ["--enable"];
          break;
        case "disable":
          installerArgs = ["--disable"];
          break;
        case "status":
          installerArgs = ["--status"];
          break;
        case "validate":
          installerArgs = ["--validate"];
          break;
        default:
          console.error("Usage: tomigarchy plugin <install|uninstall|enable|disable|status|validate>");
          process.exit(1);
      }
      const res = ChildProcess.spawnSync("bash", [installerScript, ...installerArgs], {
        stdio: "inherit",
      });
      if (res.status !== 0 && res.status !== null) {
        process.exit(res.status);
      }
      break;
    }

    case "acknowledge": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy-companion acknowledge <subjectId>",
      );
      await executeCliSocketCommand(paths.socketPath, {
        command: "acknowledge",
        subjectId,
      });
      break;
    }

    case "start": {
      let workspace = process.cwd();
      let prompt = "";
      let title: string | undefined;

      for (let i = 1; i < args.length; i++) {
        const arg = args[i];
        if (!arg) continue;
        if (arg.startsWith("--workspace=")) {
          workspace = arg.slice("--workspace=".length);
        } else if (arg.startsWith("--prompt=")) {
          prompt = arg.slice("--prompt=".length);
        } else if (arg.startsWith("--title=")) {
          title = arg.slice("--title=".length);
        } else if (!prompt) {
          prompt = arg;
        }
      }

      const dirCheck = resolveAndValidateWorkspaceDirectory(workspace);
      if (!dirCheck.ok) {
        console.error(dirCheck.error);
        process.exit(1);
      }

      await executeCliSocketCommand(paths.socketPath, {
        command: "start",
        cwd: dirCheck.path,
        prompt,
        title,
      });
      break;
    }

    case "reply":
    case "prompt": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy-companion reply <subjectId> <message>",
      );
      const message = args.slice(2).join(" ");
      if (!message) {
        console.error("Usage: tomigarchy-companion reply <subjectId> <message>");
        process.exit(1);
      }
      await executeCliSocketCommand(paths.socketPath, {
        command: "reply",
        subjectId,
        text: message,
      });
      break;
    }

    case "approve": {
      const subjectId = requireCliSubjectId(
        args[1],
        "Usage: tomigarchy-companion approve <subjectId> <requestId> <turnId> [decision]",
      );
      const requestId = args[2];
      const turnId = args[3];
      const decision = parseApprovalDecision(args[4]);
      if (!requestId || !turnId) {
        console.error("Usage: tomigarchy-companion approve <subjectId> <requestId> <turnId> [decision]");
        process.exit(1);
      }
      if (!decision) {
        console.error(
          `Invalid decision "${args[4]}". Expected one of: ${APPROVAL_DECISIONS.join(", ")}`,
        );
        process.exit(1);
      }
      await executeCliSocketCommand(paths.socketPath, {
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
        "Usage: tomigarchy-companion answer <subjectId> <requestId> <turnId> <answer> [--question-id=<id>]",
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
          "Usage: tomigarchy-companion answer <subjectId> <requestId> <turnId> <answer> [--question-id=<id>]",
        );
        process.exit(1);
      }
      await executeCliSocketCommand(paths.socketPath, {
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
        "Usage: tomigarchy-companion resume <subjectId> [message]",
      );
      const message = args.slice(2).join(" ") || undefined;
      await executeCliSocketCommand(paths.socketPath, {
        command: "resume",
        subjectId,
        prompt: message,
      });
      break;
    }

    case "auth": {
      const subcommand = args[1] || "status";
      if (subcommand === "status") {
        await executeCliSocketCommand(paths.socketPath, { command: "status" });
      } else if (subcommand === "setup") {
        const setupArg = (args[2] || "").toLowerCase();
        const mode =
          setupArg === "chatgpt" || setupArg === "managed" || setupArg === "--managed"
            ? "managed"
            : "existing";
        await executeCliSocketCommand(paths.socketPath, {
          command: "configureProvider",
          setupMode: mode,
        });
      } else if (subcommand === "login") {
        await executeCliSocketCommand(paths.socketPath, { command: "authStart" });
      } else if (subcommand === "logout") {
        await executeCliSocketCommand(paths.socketPath, { command: "authLogout" });
      } else {
        console.error("Usage: tomigarchy-companion auth <status|setup|login|logout>");
        process.exit(1);
      }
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
      const packs = discoverAvatarPacks(paths.userAvatarsDir, paths.bundledAvatarsDir);
      console.log(JSON.stringify(packs, null, 2));
      break;
    }

    case "help":
    default: {
      console.log(`Tomigarchy Companion CLI

Commands:
  companion serve                         Run the companion daemon in the foreground
  service <start|stop|restart|status|enable|disable|logs>  Manage background systemd user service
  plugin <install|uninstall|enable|disable|status|validate> Manage Omarchy plugin registration
  acknowledge <subjectId>                 Acknowledge an unread outcome for a watched subject
  start [--workspace=DIR] [--prompt=TEXT] Start a new managed Codex thread
  reply <subjectId> <message>             Send a prompt or steer to a managed thread
  approve <subjectId> <reqId> <turnId>    Submit an approval decision (accept|acceptForSession|decline|cancel)
  answer <subjectId> <reqId> <turnId> <answer> [--question-id=ID] Answer a user question
  resume <subjectId> [message]            Resume an imported historical thread
  auth status                             Show Codex provider and authentication status
  auth setup <cli|chatgpt|--managed|--existing> Configure Codex auth mode (CLI login or ChatGPT sharing)
  auth login                              Start ChatGPT OAuth sign-in flow
  auth logout                             Log out Codex provider instance
  snapshot                                Print the current public presentation snapshot
  avatars                                 List available bundled and user avatar packs
`);
      break;
    }
  }
}
