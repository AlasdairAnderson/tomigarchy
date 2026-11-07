import * as FS from "node:fs";
import * as Net from "node:net";
import * as OS from "node:os";
import * as Path from "node:path";
import { fileURLToPath } from "node:url";

import { discoverAvatarPacks } from "./avatarPack.ts";
import { createCompanion, formatSubjectKey } from "./companion.ts";
import type { CompanionCommandResult, CompanionSnapshot, SubjectKey } from "./types.ts";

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
  if (parts.length !== 5) return undefined;
  const [environmentId, kind, providerId, providerInstanceId, nativeId] = parts;
  if (kind !== "agent-thread" && kind !== "application") return undefined;
  return {
    environmentId,
    kind,
    providerId,
    providerInstanceId,
    nativeId,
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

    client.setTimeout(5000, () => {
      client.destroy(new Error("Socket command timed out"));
    });
  });
}

export async function runDaemon(): Promise<void> {
  const paths = resolveXdgPaths();
  FS.mkdirSync(paths.stateDir, { recursive: true, mode: 0o700 });
  FS.mkdirSync(paths.runtimeDir, { recursive: true, mode: 0o700 });

  const companion = createCompanion({
    stateFile: paths.statePath,
    snapshotFile: paths.snapshotPath,
  });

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
        if (req.command === "acknowledge") {
          const subjectId = String(req.subjectId || "");
          const key = parseSubjectIdToKey(subjectId);
          if (!key) {
            socket.write(JSON.stringify({ ok: false, error: "invalid_subject_id" }) + "\n");
            return;
          }
          const result = await companion.dispatch({ type: "acknowledge", subjectKey: key });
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
    await companion.dispose();
    process.exit(0);
  };

  process.on("SIGINT", cleanup);
  process.on("SIGTERM", cleanup);
}

export async function runCli(args: string[]): Promise<void> {
  const command = args[0] || "help";
  const paths = resolveXdgPaths();

  switch (command) {
    case "daemon": {
      await runDaemon();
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
  daemon                  Run the companion daemon and publish snapshot
  acknowledge <subjectId> Acknowledge an unread outcome for a watched subject
  snapshot                Print the current public presentation snapshot
  avatars                 List available bundled and user avatar packs
`);
      break;
    }
  }
}
