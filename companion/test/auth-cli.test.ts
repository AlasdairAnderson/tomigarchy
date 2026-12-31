import { execFile } from "node:child_process";
import { once } from "node:events";
import * as NodeFS from "node:fs/promises";
import * as Net from "node:net";
import * as NodeOS from "node:os";
import * as NodePath from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";

import { expect, it } from "vite-plus/test";

const run = promisify(execFile);
const executable = fileURLToPath(new URL("../../bin/tomigarchy", import.meta.url));

it("routes auth CLI arguments to socket payloads without losing provider or instance identity", async () => {
  const root = await NodeFS.mkdtemp(NodePath.join(NodeOS.tmpdir(), "tg-cli-"));
  const socketDir = NodePath.join(root, "tomigarchy");
  await NodeFS.mkdir(socketDir, { mode: 0o700 });
  const received: unknown[] = [];
  const server = Net.createServer((socket) => {
    let buffer = "";
    socket.on("data", (chunk) => {
      buffer += chunk.toString("utf8");
      if (!buffer.includes("\n")) return;
      received.push(JSON.parse(buffer.slice(0, buffer.indexOf("\n"))));
      socket.end(JSON.stringify({ ok: true }) + "\n");
    });
  });
  server.listen(NodePath.join(socketDir, "companion.sock"));
  await once(server, "listening");
  const options = { env: { ...process.env, HOME: root, XDG_RUNTIME_DIR: root }, timeout: 15_000 };
  try {
    const cases = [
      { args: ["status"], payload: { command: "status" } },
      { args: ["setup", "managed", "--instance-id=work-profile", "--provider-id=codex"],
        payload: { command: "configureProvider", setupMode: "managed", instanceId: "work-profile", providerId: "codex" } },
      { args: ["setup", "cli"], payload: { command: "configureProvider", setupMode: "existing" } },
      { args: ["login", "--instance-id=personal-profile"], payload: { command: "authStart", instanceId: "personal-profile" } },
      { args: ["respond", "--instance-id=antigravity", "--provider-id=antigravity", "--field=code", "--value=4/0Abco6Code", "--flow-id=f-1", "--interaction-id=i-1"],
        payload: { command: "authRespond", instanceId: "antigravity", providerId: "antigravity", flowId: "f-1", interactionId: "i-1", values: { code: "4/0Abco6Code" } } },
      { args: ["logout", "--provider-id=claudeAgent", "--instance-id=work-profile"],
        payload: { command: "authLogout", providerId: "claudeAgent", instanceId: "work-profile" } },
      { args: ["login"], payload: { command: "authStart" } },
    ];
    for (const testCase of cases) {
      const result = await run(process.execPath, [executable, "companion", "auth", ...testCase.args], options);
      expect(JSON.parse(result.stdout)).toEqual({ ok: true });
      expect(received.at(-1)).toEqual(testCase.payload);
    }
    await expect(run(process.execPath, [executable, "companion", "auth", "unknown"], options))
      .rejects.toMatchObject({ code: 1 });
    await expect(run(process.execPath, [executable, "companion", "auth", "respond", "--instance-id=antigravity"], options))
      .rejects.toMatchObject({ code: 1 });
    await expect(run(process.execPath, [executable, "companion", "auth", "setup", "managed", "--provider=claudeAgent"], options))
      .rejects.toMatchObject({ code: 1 });
    expect(received).toHaveLength(cases.length);
  } finally {
    await new Promise<void>((resolve, reject) => server.close((error) => error ? reject(error) : resolve()));
    await NodeFS.rm(root, { recursive: true, force: true });
  }
}, 60_000);
