import { execFile } from "node:child_process";
import { mkdtemp, mkdir, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import * as Path from "node:path";
import { promisify } from "node:util";
import { describe, expect, it } from "vite-plus/test";
import { createCompanion } from "../src/companion.ts";
import { createCommandServer, sendSocketCommand } from "../src/cli.ts";
import { createTerminalObserver } from "../src/terminalObserver.ts";

const exec = promisify(execFile);

describe("terminal hooks over the daemon socket and CLI", () => {
  it("registers, focuses, and removes an external session through installed CLI commands", async () => {
    const root = await mkdtemp(Path.join(tmpdir(), "tomigarchy-hooks-"));
    const runtime = Path.join(root, "tomigarchy");
    await mkdir(runtime, { mode: 0o700 });
    const companion = createCompanion();
    let focused = "";
    const observer = createTerminalObserver(companion, {
      focus: async (target) => {
        focused = target.windowAddress;
      },
    });
    const server = createCommandServer(companion, observer);
    const socketPath = Path.join(runtime, "companion.sock");
    await new Promise<void>((resolve) => server.listen(socketPath, resolve));
    const cli = (...args: string[]) =>
      exec(
        process.execPath,
        [Path.resolve(import.meta.dirname, "../../bin/tomigarchy-companion"), ...args],
        {
          env: { ...process.env, XDG_RUNTIME_DIR: root },
        },
      );
    try {
      const response = await cli(
        "observe",
        JSON.stringify({
          sessionId: "cli",
          providerId: "codex",
          execution: "running",
          attention: true,
          windowAddress: "0xabc",
        }),
      );
      expect(JSON.parse(response.stdout)).toEqual({ ok: true });
      const snapshot = await sendSocketCommand(socketPath, { command: "getSnapshot" });
      expect(snapshot).toMatchObject({
        ok: true,
        snapshot: {
          aggregate: { priority: "attention" },
          subjects: [{ coverage: "observed", capabilities: ["focus"] }],
        },
      });
      const subject = companion.getSnapshot().subjects[0]!;
      expect(JSON.parse((await cli("focus", subject.id)).stdout)).toMatchObject({
        ok: true,
        result: { type: "focused" },
      });
      expect(focused).toBe("0xabc");
      expect(
        await sendSocketCommand(socketPath, {
          command: "observe",
          observation: { sessionId: "cli", execution: "invented" },
        }),
      ).toMatchObject({ ok: false });
      await cli("observe", JSON.stringify({ sessionId: "cli", event: "exit" }));
      expect(companion.getSnapshot().subjects).toEqual([]);
    } finally {
      observer.dispose();
      await new Promise<void>((resolve) => server.close(() => resolve()));
      await companion.dispose();
      await rm(root, { recursive: true, force: true });
    }
  });
});
