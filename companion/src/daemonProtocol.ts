import * as Net from "node:net";

import {
  decodeAnswerRequest,
  decodeOpenDiffRequest,
  executeDaemonCommand,
  parseApprovalDecision,
  resolveStartWorkspaceCwd,
} from "./commandRegistry.ts";
import type { Companion } from "./types.ts";

export {
  decodeAnswerRequest,
  decodeOpenDiffRequest,
  parseApprovalDecision,
  resolveStartWorkspaceCwd,
};

export async function handleDaemonRequest(
  companion: Companion,
  req: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  return executeDaemonCommand(companion, req);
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
