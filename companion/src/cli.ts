import * as FS from "node:fs";
import * as Net from "node:net";
import * as OS from "node:os";
import * as Path from "node:path";
import { fileURLToPath } from "node:url";

import { discoverAvatarPacks } from "./avatarPack.ts";
import { createCompanion, formatSubjectKey } from "./companion.ts";
import { createTerminalObserver } from "./terminalObserver.ts";
import { startCompanionRuntime } from "./t3EngineAdapter.ts";
import type {
  ApprovalDecision,
  Companion,
  CompanionCommandResult,
  CompanionSnapshot,
  SubjectKey,
} from "./types.ts";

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

export function parseSubjectIdToKey(subjectId: string): SubjectKey | undefined {
  const parts = subjectId.split(":").map((p) => decodeURIComponent(p));
  if (parts.length !== 5 || parts.some((part) => !part)) return undefined;
  const [environmentId, kind, providerId, providerInstanceId, nativeId] = parts;
  if (kind !== "agent-thread" && kind !== "application") return undefined;
  return {
    environmentId: environmentId!,
    kind,
    providerId: providerId!,
    providerInstanceId: providerInstanceId!,
    nativeId: nativeId!,
  };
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

  const observer = createTerminalObserver(companion);
  const leaseTimer = setInterval(() => observer.expire(), 1000);
  const server = createCommandServer(companion, observer);
  server.listen(paths.socketPath, () => {
    FS.chmodSync(paths.socketPath, 0o600);
    console.log(`[tomigarchy-companion] Daemon listening on ${paths.socketPath}`);
  });

  const cleanup = async () => {
    clearInterval(leaseTimer);
    observer.dispose();
    server.close();
    FS.rmSync(paths.socketPath, { force: true });
    if (runtime) await runtime.dispose();
    else await companion.dispose();
    process.exit(0);
  };
  process.on("SIGINT", cleanup);
  process.on("SIGTERM", cleanup);
}

export function createCommandServer(
  companion: Companion,
  observer: ReturnType<typeof createTerminalObserver>,
): Net.Server {
  return Net.createServer((socket) => {
    let buf = "";
    socket.on("data", async (chunk) => {
      buf += chunk.toString("utf8");
      if (Buffer.byteLength(buf) > 65536) {
        socket.end(JSON.stringify({ ok: false, error: "request_too_large" }) + "\n");
        return;
      }
      const newlineIndex = buf.indexOf("\n");
      if (newlineIndex === -1) return;
      const line = buf.slice(0, newlineIndex).trim();
      buf = buf.slice(newlineIndex + 1);

      try {
        const req = JSON.parse(line) as { command: string; [k: string]: unknown };
        if (req.command === "observe") {
          observer.receive(req.observation);
          socket.write(JSON.stringify({ ok: true }) + "\n");
        } else if (req.command === "focus") {
          const key = parseSubjectIdToKey(String(req.subjectId || ""));
          if (!key) throw new Error("invalid_subject_id");
          const result = await companion.dispatch({ type: "focus", subjectKey: key });
          socket.write(JSON.stringify({ ok: true, result }) + "\n");
        } else if (req.command === "acknowledge") {
          const subjectId = String(req.subjectId || "");
          const key = parseSubjectIdToKey(subjectId);
          if (!key) {
            socket.write(JSON.stringify({ ok: false, error: "invalid_subject_id" }) + "\n");
            return;
          }
          const result = await companion.dispatch({ type: "acknowledge", subjectKey: key });
          socket.write(JSON.stringify({ ok: true, result }) + "\n");
        } else if (req.command === "start") {
          const result = await companion.dispatch({
            type: "start",
            providerId: "codex",
            cwd: String(req.cwd || process.cwd()),
            prompt: String(req.prompt || ""),
            ...(req.title ? { title: String(req.title) } : {}),
          });
          socket.write(JSON.stringify({ ok: true, result }) + "\n");
        } else if (req.command === "reply" || req.command === "prompt") {
          const subjectId = String(req.subjectId || "");
          const key = parseSubjectIdToKey(subjectId);
          if (!key) {
            socket.write(JSON.stringify({ ok: false, error: "invalid_subject_id" }) + "\n");
            return;
          }
          const result = await companion.dispatch({
            type: "prompt",
            subjectKey: key,
            text: String(req.text || req.message || ""),
          });
          socket.write(JSON.stringify({ ok: true, result }) + "\n");
        } else if (req.command === "approve") {
          const subjectId = String(req.subjectId || "");
          const key = parseSubjectIdToKey(subjectId);
          if (!key) {
            socket.write(JSON.stringify({ ok: false, error: "invalid_subject_id" }) + "\n");
            return;
          }
          const decision = parseApprovalDecision(req.decision);
          if (!decision) {
            socket.write(JSON.stringify({ ok: false, error: "invalid_decision" }) + "\n");
            return;
          }
          let answers = req.answers as Record<string, unknown> | undefined;
          if (!answers && req.answer !== undefined) {
            const qId = req.questionId ? String(req.questionId) : undefined;
            answers = qId ? { [qId]: String(req.answer) } : { answer: String(req.answer) };
          }
          const result = await companion.dispatch({
            type: "approve",
            subjectKey: key,
            turnId: String(req.turnId || ""),
            requestId: String(req.requestId || ""),
            decision,
            ...(answers !== undefined ? { answers } : {}),
          });
          socket.write(JSON.stringify({ ok: true, result }) + "\n");
        } else if (req.command === "resume") {
          const subjectId = String(req.subjectId || "");
          const key = parseSubjectIdToKey(subjectId);
          if (!key) {
            socket.write(JSON.stringify({ ok: false, error: "invalid_subject_id" }) + "\n");
            return;
          }
          const result = await companion.dispatch({
            type: "resume",
            subjectKey: key,
            ...(req.prompt ? { prompt: String(req.prompt) } : {}),
          });
          socket.write(JSON.stringify({ ok: true, result }) + "\n");
        } else if (req.command === "configureProvider") {
          const result = await companion.dispatch({
            type: "configureProvider",
            providerId: "codex",
            setupMode: req.setupMode === "managed" ? "managed" : "existing",
            ...(req.binaryPath ? { binaryPath: String(req.binaryPath) } : {}),
            ...(req.homePath ? { homePath: String(req.homePath) } : {}),
            ...(req.shadowHomePath ? { shadowHomePath: String(req.shadowHomePath) } : {}),
            ...(req.launchArgs ? { launchArgs: String(req.launchArgs) } : {}),
          });
          socket.write(JSON.stringify({ ok: true, result }) + "\n");
        } else if (req.command === "authStart") {
          const result = await companion.dispatch({
            type: "authStart",
            providerId: "codex",
            ...(req.instanceId ? { instanceId: String(req.instanceId) } : {}),
          });
          socket.write(JSON.stringify({ ok: true, result }) + "\n");
        } else if (req.command === "authCancel") {
          const result = await companion.dispatch({
            type: "authCancel",
            providerId: "codex",
            ...(req.instanceId ? { instanceId: String(req.instanceId) } : {}),
          });
          socket.write(JSON.stringify({ ok: true, result }) + "\n");
        } else if (req.command === "authLogout") {
          const result = await companion.dispatch({
            type: "authLogout",
            providerId: "codex",
            ...(req.instanceId ? { instanceId: String(req.instanceId) } : {}),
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

}

export async function runCli(args: string[]): Promise<void> {
  const command = args[0] || "help";
  const paths = resolveXdgPaths();

  switch (command) {
    case "daemon": {
      await runDaemon();
      break;
    }

    case "observe": {
      const raw = args[1] ?? FS.readFileSync(0, "utf8");
      if (Buffer.byteLength(raw) > 32768) throw new Error("Observation too large");
      const response = await sendSocketCommand(paths.socketPath, {
        command: "observe", observation: JSON.parse(raw),
      });
      console.log(JSON.stringify(response));
      if (!response.ok) process.exitCode = 1;
      break;
    }

    case "focus": {
      if (!args[1]) throw new Error("Usage: tomigarchy-companion focus <subjectId>");
      const response = await sendSocketCommand(paths.socketPath, { command: "focus", subjectId: args[1] });
      console.log(JSON.stringify(response));
      if (!response.ok) process.exitCode = 1;
      break;
    }

    case "acknowledge": {
      const subjectId = args[1];
      if (!subjectId) {
        console.error("Usage: tomigarchy-companion acknowledge <subjectId>");
        process.exit(1);
      }
      try {
        const resp = await sendSocketCommand(paths.socketPath, {
          command: "acknowledge",
          subjectId,
        });
        console.log(JSON.stringify(resp, null, 2));
      } catch (e: any) {
        console.error(`Error communicating with companion daemon: ${e.message}`);
        process.exit(1);
      }
      break;
    }

    case "start": {
      let workspace = process.cwd();
      let prompt = "";
      let title: string | undefined;

      for (let i = 1; i < args.length; i++) {
        if (args[i]!.startsWith("--workspace=")) {
          workspace = args[i]!.slice("--workspace=".length);
        } else if (args[i]!.startsWith("--prompt=")) {
          prompt = args[i]!.slice("--prompt=".length);
        } else if (args[i]!.startsWith("--title=")) {
          title = args[i]!.slice("--title=".length);
        } else if (!prompt) {
          prompt = args[i]!;
        }
      }

      try {
        const resp = await sendSocketCommand(paths.socketPath, {
          command: "start",
          cwd: workspace,
          prompt,
          title,
        });
        console.log(JSON.stringify(resp, null, 2));
      } catch (e: any) {
        console.error(`Error communicating with companion daemon: ${e.message}`);
        process.exit(1);
      }
      break;
    }

    case "reply":
    case "prompt": {
      const subjectId = args[1];
      const message = args.slice(2).join(" ");
      if (!subjectId || !message) {
        console.error("Usage: tomigarchy-companion reply <subjectId> <message>");
        process.exit(1);
      }
      try {
        const resp = await sendSocketCommand(paths.socketPath, {
          command: "reply",
          subjectId,
          text: message,
        });
        console.log(JSON.stringify(resp, null, 2));
      } catch (e: any) {
        console.error(`Error communicating with companion daemon: ${e.message}`);
        process.exit(1);
      }
      break;
    }

    case "approve": {
      const subjectId = args[1];
      const requestId = args[2];
      const turnId = args[3];
      const decision = parseApprovalDecision(args[4]);
      if (!subjectId || !requestId || !turnId) {
        console.error("Usage: tomigarchy-companion approve <subjectId> <requestId> <turnId> [decision]");
        process.exit(1);
      }
      if (!decision) {
        console.error(
          `Invalid decision "${args[4]}". Expected one of: ${APPROVAL_DECISIONS.join(", ")}`,
        );
        process.exit(1);
      }
      try {
        const resp = await sendSocketCommand(paths.socketPath, {
          command: "approve",
          subjectId,
          requestId,
          turnId,
          decision,
        });
        console.log(JSON.stringify(resp, null, 2));
      } catch (e: any) {
        console.error(`Error communicating with companion daemon: ${e.message}`);
        process.exit(1);
      }
      break;
    }

    case "answer": {
      const subjectId = args[1];
      const requestId = args[2];
      const turnId = args[3];
      let questionId: string | undefined;
      const answerTokens: string[] = [];
      for (let i = 4; i < args.length; i++) {
        if (args[i]!.startsWith("--question-id=")) {
          questionId = args[i]!.slice("--question-id=".length);
        } else if (args[i]!.startsWith("--question=")) {
          questionId = args[i]!.slice("--question=".length);
        } else {
          answerTokens.push(args[i]!);
        }
      }
      const answer = answerTokens.join(" ");
      if (!subjectId || !requestId || !turnId || !answer) {
        console.error("Usage: tomigarchy-companion answer <subjectId> <requestId> <turnId> <answer> [--question-id=<id>]");
        process.exit(1);
      }
      try {
        const resp = await sendSocketCommand(paths.socketPath, {
          command: "approve",
          subjectId,
          requestId,
          turnId,
          decision: "accept",
          answer,
          ...(questionId !== undefined ? { questionId } : {}),
          answers: questionId ? { [questionId]: answer } : { answer },
        });
        console.log(JSON.stringify(resp, null, 2));
      } catch (e: any) {
        console.error(`Error communicating with companion daemon: ${e.message}`);
        process.exit(1);
      }
      break;
    }

    case "resume": {
      const subjectId = args[1];
      const message = args.slice(2).join(" ") || undefined;
      if (!subjectId) {
        console.error("Usage: tomigarchy-companion resume <subjectId> [message]");
        process.exit(1);
      }
      try {
        const resp = await sendSocketCommand(paths.socketPath, {
          command: "resume",
          subjectId,
          prompt: message,
        });
        console.log(JSON.stringify(resp, null, 2));
      } catch (e: any) {
        console.error(`Error communicating with companion daemon: ${e.message}`);
        process.exit(1);
      }
      break;
    }

    case "auth": {
      const sub = args[1] || "status";
      if (sub === "status") {
        try {
          const resp = await sendSocketCommand(paths.socketPath, { command: "status" });
          console.log(JSON.stringify(resp, null, 2));
        } catch (e: any) {
          console.error(`Error communicating with companion daemon: ${e.message}`);
          process.exit(1);
        }
      } else if (sub === "setup") {
        const mode = args[2] === "chatgpt" ? "managed" : "existing";
        try {
          const resp = await sendSocketCommand(paths.socketPath, {
            command: "configureProvider",
            setupMode: mode,
          });
          console.log(JSON.stringify(resp, null, 2));
        } catch (e: any) {
          console.error(`Error communicating with companion daemon: ${e.message}`);
          process.exit(1);
        }
      } else if (sub === "login") {
        try {
          const resp = await sendSocketCommand(paths.socketPath, { command: "authStart" });
          console.log(JSON.stringify(resp, null, 2));
        } catch (e: any) {
          console.error(`Error communicating with companion daemon: ${e.message}`);
          process.exit(1);
        }
      } else if (sub === "logout") {
        try {
          const resp = await sendSocketCommand(paths.socketPath, { command: "authLogout" });
          console.log(JSON.stringify(resp, null, 2));
        } catch (e: any) {
          console.error(`Error communicating with companion daemon: ${e.message}`);
          process.exit(1);
        }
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
  observe [JSON]                          Report terminal status/exit (JSON argument or stdin)
  focus <subjectId>                       Focus an observed terminal window/pane
  daemon                                  Run the companion daemon and publish snapshot
  acknowledge <subjectId>                 Acknowledge an unread outcome for a watched subject
  start [--workspace=DIR] [--prompt=TEXT] Start a new managed Codex thread
  reply <subjectId> <message>             Send a prompt or steer to a managed thread
  approve <subjectId> <reqId> <turnId>    Submit an approval decision (accept|acceptForSession|decline|cancel)
  resume <subjectId> [message]            Resume an imported historical thread
  auth status                             Show Codex provider and authentication status
  auth setup <cli|chatgpt>                Configure Codex auth mode (CLI login or ChatGPT sharing)
  auth login                              Start ChatGPT OAuth sign-in flow
  auth logout                             Log out Codex provider instance
  snapshot                                Print the current public presentation snapshot
  avatars                                 List available bundled and user avatar packs
`);
      break;
    }
  }
}
