import { mkdtemp, mkdir, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import * as Path from "node:path";
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { expect, it } from "vite-plus/test";
import { createCompanion } from "../src/companion.ts";
import { createCommandServer, sendSocketCommand } from "../src/cli.ts";
import { createTerminalObserver, focusTerminal } from "../src/terminalObserver.ts";

const exec = promisify(execFile);

// Only native process results are controlled; commands traverse the real CLI,
// socket, aggregator, observer and adapter. Desktop compatibility is tested live.
async function fixture(run: (file: string, args: string[]) => Promise<string>) {
  const root = await mkdtemp(Path.join(tmpdir(), "tf-"));
  await mkdir(Path.join(root, "tomigarchy"));
  const companion = createCompanion();
  let now = Date.now();
  const observer = createTerminalObserver(companion, {
    now: () => now,
    focus: (target) => focusTerminal(target, run),
  });
  const server = createCommandServer(companion, observer);
  const socket = Path.join(root, "tomigarchy/companion.sock");
  await new Promise<void>((resolve) => server.listen(socket, resolve));
  const cli = async (...args: string[]) => {
    try {
      const result = await exec(
        process.execPath,
        [Path.resolve(import.meta.dirname, "../../bin/tomigarchy-companion"), ...args],
        { env: { ...process.env, XDG_RUNTIME_DIR: root } },
      );
      return { exit: 0, response: JSON.parse(result.stdout) };
    } catch (error) {
      const result = error as { code: number; stdout: string };
      return { exit: result.code, response: JSON.parse(result.stdout) };
    }
  };
  const observation = {
    sessionId: "focus",
    providerId: "codex",
    execution: "running",
    attention: true,
    windowAddress: "0xabc",
    tmuxPane: "%7",
  };
  await cli("observe", JSON.stringify(observation));
  return {
    companion,
    cli,
    observation,
    request: (payload: Record<string, unknown>) => sendSocketCommand(socket, payload),
    expire() {
      now += 31_000;
      observer.expire();
    },
    async close() {
      observer.dispose();
      await new Promise<void>((resolve) => server.close(() => resolve()));
      await companion.dispose();
      await rm(root, { recursive: true, force: true });
    },
  };
}

it("fails honestly if the window disappears after preflight, preserving observed work", async () => {
  const f = await fixture(async (file, args) => {
    if (file === "hyprctl" && args[0] === "clients") return '[{"address":"0xabc"}]';
    if (file === "hyprctl" && args[0] === "activewindow") return "{}";
    return "";
  });
  try {
    const before = f.companion.getSnapshot().subjects;
    const result = await f.cli("focus", before[0]!.id);
    expect(result).toMatchObject({ exit: 1, response: { ok: false } });
    expect(result.response.result).toBeUndefined();
    expect(f.companion.getSnapshot().subjects).toEqual(before);
  } finally {
    await f.close();
  }
});

it.each(["clients", "dispatch", "select-window", "select-pane"])(
  "returns a nonzero CLI failure for native %s errors without changing watched work",
  async (failure) => {
    let selectedPane = "%1";
    const f = await fixture(async (_file, args) => {
      if (args[0] === failure) throw new Error(`native ${failure} failed`);
      if (args[0] === "select-pane") selectedPane = "%7";
      if (args[0] === "clients") return '[{"address":"0xabc"}]';
      if (args[0] === "activewindow") return '{"address":"0xabc"}';
      return "";
    });
    try {
      const before = f.companion.getSnapshot().subjects;
      const result = await f.cli("focus", before[0]!.id);
      expect(result).toMatchObject({ exit: 1, response: { ok: false } });
      expect(result.response.error).toContain(`native ${failure} failed`);
      // Later desktop failure can leave a pane selected: still an honest failure.
      expect(selectedPane).toBe(failure === "dispatch" ? "%7" : "%1");
      expect(result.response.result).toBeUndefined();
      expect(f.companion.getSnapshot().subjects).toEqual(before);
    } finally {
      await f.close();
    }
  },
);

it("rejects a missing window before touching tmux selection", async () => {
  let selectedPane = "%1";
  const f = await fixture(async (file, args) => {
    if (file === "tmux") selectedPane = "%7";
    return args[0] === "clients" ? "[]" : "";
  });
  try {
    expect(await f.cli("focus", f.companion.getSnapshot().subjects[0]!.id)).toMatchObject({
      exit: 1,
      response: { ok: false, error: "Terminal window no longer exists" },
    });
    expect(selectedPane).toBe("%1");
  } finally {
    await f.close();
  }
});

it.each([
  { windowAddress: '0xabc" }); os.execute("touch /tmp/unsafe") --' },
  { windowAddress: "0xabc; false" },
  { windowAddress: "0x" + "a".repeat(33) },
  { windowAddress: 123 },
  { tmuxPane: "%7; false" },
  { tmuxPane: "%" + "1".repeat(11) },
  { windowAddress: undefined, tmuxPane: "%7" },
])("rejects unsafe target metadata before native execution: %j", async (target) => {
  let nativeExecutions = 0;
  const f = await fixture(async () => {
    nativeExecutions++;
    return "";
  });
  try {
    const before = f.companion.getSnapshot().subjects;
    expect(await f.cli("observe", JSON.stringify({ ...f.observation, ...target }))).toMatchObject({
      exit: 1,
      response: { ok: false },
    });
    expect(nativeExecutions).toBe(0);
    expect(f.companion.getSnapshot().subjects).toEqual(before);
  } finally {
    await f.close();
  }
});

it("focuses only the addressed stale subject and keeps observed capability limits", async () => {
  let selectedPane = "%1";
  const f = await fixture(async (file, args) => {
    if (file === "tmux" && args[0] === "select-pane") selectedPane = args[2]!;
    if (args[0] === "clients") return '[{"address":"0xabc"},{"address":"0xdef"}]';
    if (args[0] === "activewindow") return '{"address":"0xabc"}';
    return "";
  });
  try {
    await f.cli(
      "observe",
      JSON.stringify({
        ...f.observation,
        sessionId: "other",
        windowAddress: "0xdef",
        tmuxPane: "%9",
      }),
    );
    f.expire();
    const before = f.companion.getSnapshot().subjects;
    const subject = before.find((s) => s.key.nativeId === "focus")!;
    expect(subject).toMatchObject({
      freshness: "stale",
      execution: "running",
      coverage: "observed",
      capabilities: ["focus"],
    });
    expect(await f.cli("focus", subject.id)).toMatchObject({
      exit: 0,
      response: { ok: true, result: { type: "focused" } },
    });
    expect(selectedPane).toBe("%7");
    expect(
      await f.request({
        command: "approve",
        subjectId: subject.id,
        turnId: "x",
        requestId: "terminal-attention",
        decision: "accept",
      }),
    ).toMatchObject({ ok: false });
    expect(
      await f.request({ command: "prompt", subjectId: subject.id, text: "unsafe" }),
    ).toMatchObject({ ok: false });
    expect(f.companion.getSnapshot().subjects).toEqual(before);
  } finally {
    await f.close();
  }
});

it("focuses a plain terminal without invoking tmux", async () => {
  let tmuxExecutions = 0;
  const f = await fixture(async (file, args) => {
    if (file === "tmux") {
      tmuxExecutions++;
      throw new Error("tmux unavailable");
    }
    if (args[0] === "clients") return '[{"address":"0xabc"}]';
    if (args[0] === "activewindow") return '{"address":"0xabc"}';
    return "";
  });
  try {
    const { tmuxPane: _, ...plain } = f.observation;
    await f.cli("observe", JSON.stringify(plain));
    expect(await f.cli("focus", f.companion.getSnapshot().subjects[0]!.id)).toMatchObject({
      exit: 0,
      response: { ok: true, result: { type: "focused" } },
    });
    expect(tmuxExecutions).toBe(0);
  } finally {
    await f.close();
  }
});

it("normalizes uppercase hex window addresses to match canonical compositor read-back", async () => {
  let focusedWindow = "";
  const f = await fixture(async (file, args) => {
    if (file === "hyprctl" && args[0] === "dispatch") focusedWindow = args[1]!;
    // Hyprland returns canonical lowercase hex addresses
    if (args[0] === "clients") return '[{"address":"0x55d90bc23f40"}]';
    if (args[0] === "activewindow") return '{"address":"0x55d90bc23f40"}';
    return "";
  });
  try {
    // Terminal hook passes uppercase hex
    await f.cli(
      "observe",
      JSON.stringify({
        ...f.observation,
        sessionId: "upper",
        windowAddress: "0x55D90BC23F40",
      }),
    );
    const subject = f.companion.getSnapshot().subjects.find((s) => s.key.nativeId === "upper")!;
    expect(subject.capabilities).toEqual(["focus"]);
    const result = await f.cli("focus", subject.id);
    expect(result).toMatchObject({
      exit: 0,
      response: { ok: true, result: { type: "focused" } },
    });
    expect(focusedWindow).toBe('hl.dsp.focus({ window = "address:0x55d90bc23f40" })');
  } finally {
    await f.close();
  }
});

it("retains previously registered focus target across subsequent observation updates", async () => {
  let selectedPane = "";
  const f = await fixture(async (file, args) => {
    if (file === "tmux" && args[0] === "select-pane") selectedPane = args[2]!;
    if (args[0] === "clients") return '[{"address":"0xabc"}]';
    if (args[0] === "activewindow") return '{"address":"0xabc"}';
    return "";
  });
  try {
    // Initial observation with focus target
    const subjectId = f.companion.getSnapshot().subjects[0]!.id;
    expect(f.companion.getSnapshot().subjects[0]!.capabilities).toEqual(["focus"]);

    // Subsequent status update omitting windowAddress and tmuxPane
    const updateResult = await f.cli(
      "observe",
      JSON.stringify({
        sessionId: "focus",
        providerId: "codex",
        execution: "idle",
        attention: false,
      }),
    );
    expect(updateResult.exit).toBe(0);

    // Capability must be retained
    const updatedSubject = f.companion.getSnapshot().subjects.find((s) => s.id === subjectId)!;
    expect(updatedSubject.execution).toBe("idle");
    expect(updatedSubject.capabilities).toEqual(["focus"]);

    // Focus action must still succeed with the retained target
    const focusResult = await f.cli("focus", subjectId);
    expect(focusResult).toMatchObject({
      exit: 0,
      response: { ok: true, result: { type: "focused" } },
    });
    expect(selectedPane).toBe("%7");

    // Explicit update: update focus target on existing session
    const paneUpdateResult = await f.cli(
      "observe",
      JSON.stringify({
        sessionId: "focus",
        providerId: "codex",
        execution: "running",
        attention: false,
        windowAddress: "0xabc",
        tmuxPane: "%8",
      }),
    );
    expect(paneUpdateResult.exit).toBe(0);
    const updatedPaneFocus = await f.cli("focus", subjectId);
    expect(updatedPaneFocus).toMatchObject({
      exit: 0,
      response: { ok: true, result: { type: "focused" } },
    });
    expect(selectedPane).toBe("%8");
  } finally {
    await f.close();
  }
});

