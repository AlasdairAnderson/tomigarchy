import { execFile } from "node:child_process";
import { hostname } from "node:os";
import { promisify } from "node:util";
import type { Companion, SourceSubjectObservation, SubjectKey } from "./types.ts";

const exec = promisify(execFile);
type RunCommand = (file: string, args: string[]) => Promise<string>;
const runCommand: RunCommand = async (file, args) =>
  (await exec(file, args, { timeout: 3000, maxBuffer: 1024 * 1024 })).stdout;

/** Resolves a terminal target at click time; never accepts shell commands. */
export async function focusTerminal(
  target: { windowAddress: string; tmuxPane?: string },
  run: RunCommand = runCommand,
): Promise<void> {
  if (
    !/^0x[0-9a-f]+$/i.test(target.windowAddress) ||
    (target.tmuxPane !== undefined && !/^%\d+$/.test(target.tmuxPane))
  ) {
    throw new Error("Invalid terminal focus target");
  }
  const clients: unknown = JSON.parse(await run("hyprctl", ["clients", "-j"]));
  if (
    !Array.isArray(clients) ||
    !clients.some((client) => client.address === target.windowAddress)
  ) {
    throw new Error("Terminal window no longer exists");
  }
  if (target.tmuxPane !== undefined) {
    await run("tmux", ["select-window", "-t", target.tmuxPane]);
    await run("tmux", ["select-pane", "-t", target.tmuxPane]);
  }
  await run("hyprctl", ["dispatch", "focuswindow", `address:${target.windowAddress}`]);
}

function identifier(value: unknown): string {
  if (typeof value !== "string" || !/^[a-zA-Z0-9_.-]{1,128}$/.test(value)) {
    throw new Error("Invalid terminal session identifier");
  }
  return value;
}

/** Configured hooks supply complete status observations, not transcripts or approval callbacks. */
export function createTerminalObserver(
  companion: Companion,
  options: {
    environmentId?: string;
    now?: () => number;
    leaseMs?: number;
    focus?: typeof focusTerminal;
  } = {},
) {
  const now = options.now ?? Date.now;
  const leaseMs = options.leaseMs ?? 30_000;
  const environmentId = options.environmentId ?? hostname();
  const sessions = new Map<
    string,
    {
      observation: SourceSubjectObservation;
      expiresAt: number;
      target?: { windowAddress: string; tmuxPane?: string };
    }
  >();
  const sourceId = "terminal-hooks";
  const epoch = now();
  let sequence = 0;
  const publish = () =>
    companion.ingestSourceSnapshot({
      sourceId,
      epoch,
      sequence: ++sequence,
      subjects: Array.from(sessions.values(), (session) => session.observation),
    });
  // Retained hook subjects are stale after restart; a new hook cannot reconcile other sessions.
  for (const subject of companion.getSnapshot().subjects) {
    if (
      subject.coverage === "observed" &&
      subject.key.providerInstanceId === "external-hooks" &&
      subject.key.environmentId === environmentId
    ) {
      sessions.set(subject.key.nativeId, {
        observation: {
          key: subject.key,
          coverage: "observed",
          freshness: "stale",
          execution: subject.execution,
          attention: subject.attention,
          capabilities: [],
          title: subject.title,
          ...(subject.workspaceLabel ? { workspaceLabel: subject.workspaceLabel } : {}),
        },
        expiresAt: 0,
      });
    }
  }
  const unregister = companion.registerSourceHandlers(sourceId, {
    focus: async (key: SubjectKey) => {
      const session = sessions.get(key.nativeId);
      if (!session?.target || session.observation.key.providerId !== key.providerId) {
        throw new Error("Terminal focus unavailable");
      }
      await (options.focus ?? focusTerminal)(session.target);
    },
  });

  return {
    receive(payload: unknown) {
      if (!payload || typeof payload !== "object") throw new Error("Invalid terminal observation");
      const input = payload as Record<string, unknown>;
      const sessionId = identifier(input.sessionId);
      if (input.event === "exit") {
        sessions.delete(sessionId);
        publish();
        return;
      }
      if (input.event !== undefined && input.event !== "status")
        throw new Error("Invalid terminal event");
      if (!sessions.has(sessionId) && sessions.size >= 1024)
        throw new Error("Too many terminal sessions");
      const providerId = identifier(input.providerId);
      if (
        input.execution !== "running" &&
        input.execution !== "idle" &&
        input.execution !== "unknown"
      ) {
        throw new Error("Invalid terminal execution");
      }
      if (typeof input.attention !== "boolean") throw new Error("Invalid terminal attention");
      for (const field of ["title", "workspaceLabel"] as const) {
        if (
          input[field] !== undefined &&
          (typeof input[field] !== "string" || input[field].length > 256)
        ) {
          throw new Error("Invalid terminal display label");
        }
      }
      let target: { windowAddress: string; tmuxPane?: string } | undefined;
      if (input.windowAddress !== undefined) {
        if (
          typeof input.windowAddress !== "string" ||
          !/^0x[0-9a-f]{1,32}$/i.test(input.windowAddress)
        ) {
          throw new Error("Invalid terminal window address");
        }
        target = { windowAddress: input.windowAddress };
        if (input.tmuxPane !== undefined) {
          if (typeof input.tmuxPane !== "string" || !/^%\d{1,10}$/.test(input.tmuxPane))
            throw new Error("Invalid tmux pane");
          target.tmuxPane = input.tmuxPane;
        }
      } else if (input.tmuxPane !== undefined)
        throw new Error("Window address required for tmux focus");
      const observation: SourceSubjectObservation = {
        key: {
          environmentId,
          kind: "agent-thread",
          providerId,
          providerInstanceId: "external-hooks",
          nativeId: sessionId,
        },
        coverage: "observed",
        freshness: "current",
        execution: input.execution,
        attention: input.attention
          ? [
              {
                requestId: "terminal-attention",
                kind: "answer",
                live: true,
                summary: "Input required in terminal",
              },
            ]
          : [],
        capabilities: target ? ["focus"] : [],
        title: typeof input.title === "string" ? input.title : "Terminal session",
        ...(typeof input.workspaceLabel === "string"
          ? { workspaceLabel: input.workspaceLabel }
          : {}),
        observedAt: new Date(now()).toISOString(),
      };
      const existing = sessions.get(sessionId);
      if (existing && existing.observation.key.providerId !== providerId)
        throw new Error("Session provider cannot change");
      sessions.set(sessionId, {
        observation,
        expiresAt: now() + leaseMs,
        ...(target ? { target } : {}),
      });
      publish();
    },
    expire() {
      let changed = false;
      for (const session of sessions.values()) {
        if (session.expiresAt <= now() && session.observation.freshness === "current") {
          session.observation = { ...session.observation, freshness: "stale" };
          changed = true;
        }
      }
      if (changed) publish();
    },
    dispose() {
      companion.markSourceDisconnected(sourceId);
      unregister();
    },
  };
}
