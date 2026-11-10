import { execFile } from "node:child_process";
import { hostname } from "node:os";
import { promisify } from "node:util";
import type { Companion, SourceSubjectObservation, SubjectKey } from "./types.ts";

const exec = promisify(execFile);
type RunCommand = (file: string, args: string[]) => Promise<string>;
const runCommand: RunCommand = async (file, args) =>
  (await exec(file, args, { timeout: 3000, maxBuffer: 1024 * 1024 })).stdout;

export type WindowAddress = string & { readonly __brand: "WindowAddress" };
export type TmuxPane = string & { readonly __brand: "TmuxPane" };

export interface TerminalFocusTarget {
  readonly windowAddress: WindowAddress;
  readonly tmuxPane?: TmuxPane;
}

function parseFocusTarget(
  windowAddress: unknown,
  tmuxPane: unknown,
): TerminalFocusTarget | undefined {
  if (windowAddress === undefined) {
    if (tmuxPane !== undefined) throw new Error("Window address required for tmux focus");
    return undefined;
  }
  if (typeof windowAddress !== "string" || !/^0x[0-9a-f]{1,32}$/i.test(windowAddress)) {
    throw new Error("Invalid terminal window address");
  }
  if (tmuxPane !== undefined && (typeof tmuxPane !== "string" || !/^%\d{1,10}$/.test(tmuxPane))) {
    throw new Error("Invalid tmux pane");
  }
  return {
    windowAddress: windowAddress.toLowerCase() as WindowAddress,
    ...(tmuxPane !== undefined ? { tmuxPane: tmuxPane as TmuxPane } : {}),
  };
}

/** Resolves a terminal target at click time; never accepts shell commands. */
export async function focusTerminal(
  target: TerminalFocusTarget,
  run: RunCommand = runCommand,
): Promise<void> {
  const clients: unknown = JSON.parse(await run("hyprctl", ["clients", "-j"]));
  if (
    !Array.isArray(clients) ||
    !clients.some(
      (client) =>
        typeof client.address === "string" &&
        client.address.toLowerCase() === target.windowAddress,
    )
  ) {
    throw new Error("Terminal window no longer exists");
  }
  if (target.tmuxPane !== undefined) {
    await run("tmux", ["select-window", "-t", target.tmuxPane]);
    await run("tmux", ["select-pane", "-t", target.tmuxPane]);
  }
  // Lua dispatcher syntax on the supported Omarchy desktop. The only
  // interpolated value has passed the bounded hexadecimal validation above.
  await run("hyprctl", [
    "dispatch",
    `hl.dsp.focus({ window = "address:${target.windowAddress}" })`,
  ]);
  // A dispatcher may accept a selector whose window vanished after preflight.
  // Never turn that no-op (or a concurrent focus change) into a success claim.
  const active: unknown = JSON.parse(await run("hyprctl", ["activewindow", "-j"]));
  if (
    !active ||
    typeof active !== "object" ||
    !("address" in active) ||
    typeof active.address !== "string" ||
    active.address.toLowerCase() !== target.windowAddress
  ) {
    throw new Error("Terminal window did not become active");
  }
}

function validateIdentifier(value: unknown): string {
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
      target?: TerminalFocusTarget;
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
      const sessionId = validateIdentifier(input.sessionId);
      if (input.event === "exit") {
        sessions.delete(sessionId);
        publish();
        return;
      }
      if (input.event !== undefined && input.event !== "status")
        throw new Error("Invalid terminal event");
      if (!sessions.has(sessionId) && sessions.size >= 1024)
        throw new Error("Too many terminal sessions");
      const providerId = validateIdentifier(input.providerId);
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
      const existing = sessions.get(sessionId);
      if (existing && existing.observation.key.providerId !== providerId)
        throw new Error("Session provider cannot change");
      const target =
        input.windowAddress !== undefined || input.tmuxPane !== undefined
          ? parseFocusTarget(input.windowAddress, input.tmuxPane)
          : existing?.target;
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
