import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import * as Path from "node:path";
import { describe, expect, it } from "vite-plus/test";
import { createCompanion } from "../src/companion.ts";
import { createTerminalObserver, focusTerminal } from "../src/terminalObserver.ts";

describe("configured terminal lifecycle hooks", () => {
  it("projects observed attention alongside managed work without approval authority", async () => {
    const companion = createCompanion();
    companion.ingestSourceSnapshot({
      sourceId: "managed",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: {
            environmentId: "local",
            kind: "agent-thread",
            providerId: "codex",
            providerInstanceId: "managed",
            nativeId: "one",
          },
          coverage: "managed",
          freshness: "current",
          execution: "running",
          attention: [],
          capabilities: ["prompt"],
          title: "Managed",
        },
      ],
    });
    const observer = createTerminalObserver(companion, { environmentId: "local" });
    observer.receive({
      sessionId: "one",
      providerId: "codex",
      execution: "running",
      attention: true,
      windowAddress: "0xabc",
      title: "Terminal",
    });
    const snapshot = companion.getSnapshot();
    expect(snapshot.subjects).toHaveLength(2);
    expect(snapshot.aggregate.priority).toBe("attention");
    const observed = snapshot.subjects.find((subject) => subject.coverage === "observed")!;
    expect(observed.capabilities).toEqual(["focus"]);
    expect(observed.attention).toEqual([
      {
        requestId: "terminal-attention",
        kind: "answer",
        live: true,
        summary: "Input required in terminal",
      },
    ]);
    await expect(
      companion.dispatch({
        type: "approve",
        subjectKey: observed.key,
        turnId: "x",
        requestId: "terminal-attention",
        decision: "accept",
      }),
    ).rejects.toThrow();
    observer.dispose();
    await companion.dispose();
  });
  it("expires missing hooks honestly, reconciles renewed observations, and removes confirmed exits", async () => {
    let now = 1000;
    const companion = createCompanion();
    const observer = createTerminalObserver(companion, { now: () => now, leaseMs: 100 });
    const status = { sessionId: "one", providerId: "codex", execution: "running", attention: true };
    observer.receive(status);
    now = 1101;
    observer.expire();
    expect(companion.getSnapshot().subjects[0]).toMatchObject({
      freshness: "stale",
      execution: "running",
      capabilities: [],
    });
    expect(companion.getSnapshot().subjects[0]?.unreadOutcome).toBeUndefined();
    observer.receive({ ...status, execution: "idle", attention: false });
    expect(companion.getSnapshot().subjects[0]).toMatchObject({
      freshness: "current",
      execution: "idle",
      attention: [],
    });
    observer.receive({ sessionId: "one", event: "exit" });
    expect(companion.getSnapshot().subjects).toEqual([]);
    observer.dispose();
    await companion.dispose();
  });

  it("resolves focus through the owning window and tmux pane and refuses closed windows", async () => {
    const commands: Array<[string, string[]]> = [];
    const run = async (file: string, args: string[]) => {
      commands.push([file, args]);
      return file === "hyprctl" && args[0] === "clients" ? '[{"address":"0xabc"}]' : "";
    };
    const companion = createCompanion();
    const observer = createTerminalObserver(companion, {
      focus: (target) => focusTerminal(target, run),
    });
    observer.receive({
      sessionId: "one",
      providerId: "codex",
      execution: "running",
      attention: false,
      windowAddress: "0xabc",
      tmuxPane: "%7",
    });
    const subject = companion.getSnapshot().subjects[0]!;
    await companion.dispatch({ type: "focus", subjectKey: subject.key });
    expect(commands).toEqual([
      ["hyprctl", ["clients", "-j"]],
      ["tmux", ["select-window", "-t", "%7"]],
      ["tmux", ["select-pane", "-t", "%7"]],
      ["hyprctl", ["dispatch", "focuswindow", "address:0xabc"]],
    ]);
    await expect(focusTerminal({ windowAddress: "0xdef" }, run)).rejects.toThrow(
      "no longer exists",
    );
    expect(commands.at(-1)).toEqual(["hyprctl", ["clients", "-j"]]);
    expect(() =>
      observer.receive({
        sessionId: "one",
        providerId: "codex",
        execution: "running",
        attention: false,
        windowAddress: "0xabc; touch /tmp/unwanted",
      }),
    ).toThrow();
    observer.dispose();
    await companion.dispose();
  });

  it("keeps other retained sessions stale when one hook reconnects after daemon restart", async () => {
    const root = mkdtempSync(Path.join(tmpdir(), "tomigarchy-retained-hooks-"));
    const stateFile = Path.join(root, "state.json");
    const companion = createCompanion({ stateFile });
    const observer = createTerminalObserver(companion, { environmentId: "local" });
    for (const sessionId of ["one", "two"])
      observer.receive({
        sessionId,
        providerId: "codex",
        execution: "running",
        attention: false,
        windowAddress: "0xabc",
      });
    observer.dispose();
    await companion.dispose();
    const restored = createCompanion({ stateFile });
    const hooks = createTerminalObserver(restored, { environmentId: "local" });
    try {
      hooks.receive({ sessionId: "one", providerId: "codex", execution: "idle", attention: false });
      expect(restored.getSnapshot().subjects).toHaveLength(2);
      const other = restored
        .getSnapshot()
        .subjects.find((subject) => subject.key.nativeId === "two")!;
      expect(other).toMatchObject({ freshness: "stale", execution: "running", capabilities: [] });
      await expect(restored.dispatch({ type: "focus", subjectKey: other.key })).rejects.toThrow();
      hooks.receive({ sessionId: "two", event: "exit" });
      expect(restored.getSnapshot().subjects).toHaveLength(1);
    } finally {
      hooks.dispose();
      await restored.dispose();
      rmSync(root, { recursive: true, force: true });
    }
  });
});
