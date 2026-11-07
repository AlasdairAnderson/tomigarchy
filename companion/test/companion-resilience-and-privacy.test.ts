import * as FS from "node:fs";
import * as OS from "node:os";
import * as Path from "node:path";
import { describe, expect, it } from "vite-plus/test";

import {
  CompanionCommandError,
  createCompanion,
  formatSubjectKey,
  type CompanionLogEntry,
  type SubjectKey,
} from "../src/index.ts";

describe("Companion resilience, command safety, ordering guards, and privacy", () => {
  const managedKey: SubjectKey = {
    environmentId: "env-alpha",
    kind: "agent-thread",
    providerId: "codex",
    providerInstanceId: "codex-main",
    nativeId: "thread-42",
  };

  const observedAppKey: SubjectKey = {
    environmentId: "env-alpha",
    kind: "application",
    providerId: "hyprland",
    providerInstanceId: "default",
    nativeId: "ghostty-window-9",
  };

  it("restores retained subjects as stale and preserves acknowledgement across broker restarts", async () => {
    const directory = FS.mkdtempSync(Path.join(OS.tmpdir(), "tomigarchy-checkpoint-"));
    const stateFile = Path.join(directory, "companion.json");
    try {
      const original = createCompanion({ stateFile });
      const observation = {
        key: managedKey,
        coverage: "managed" as const,
        freshness: "current" as const,
        execution: "idle" as const,
        attention: [
          { requestId: "old-request", kind: "approval" as const, turnId: "done", live: true },
        ],
        capabilities: ["prompt" as const, "approve" as const],
        title: "Retained subject",
        turnOutcome: { turnId: "done", result: "completed" as const },
      };
      original.ingestSourceSnapshot({
        sourceId: "t3-engine",
        epoch: 1,
        sequence: 1,
        subjects: [observation],
      });
      await original.dispatch({ type: "acknowledge", subjectKey: managedKey });
      await original.dispose();
      const restored = createCompanion({ stateFile });
      expect(restored.getSnapshot().subjects[0]?.freshness).toBe("stale");
      expect(restored.getSnapshot().subjects[0]?.capabilities).not.toContain("prompt");
      expect(restored.getSnapshot().subjects[0]?.attention[0]?.live).toBe(false);
      expect(restored.getSnapshot().subjects[0]?.unreadOutcome?.unread).toBe(false);
      expect(FS.statSync(stateFile).mode & 0o777).toBe(0o600);
      restored.ingestSourceSnapshot({
        sourceId: "t3-engine",
        epoch: 2,
        sequence: 1,
        subjects: [observation],
      });
      expect(restored.getSnapshot().subjects[0]?.freshness).toBe("current");
      expect(restored.getSnapshot().subjects[0]?.unreadOutcome?.unread).toBe(false);
      await restored.dispose();
    } finally {
      FS.rmSync(directory, { recursive: true, force: true });
    }
  });

  it("acknowledging an unread outcome clears unreadOutcome.unread without resolving live attention requests", async () => {
    const companion = createCompanion();

    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: managedKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-2",
          attention: [
            {
              requestId: "req-turn-2",
              kind: "approval",
              turnId: "turn-2",
              live: true,
              summary: "Allow command execution",
            },
          ],
          turnOutcome: {
            turnId: "turn-1",
            result: "completed",
          },
          capabilities: ["prompt", "approve"],
          title: "Deploy check",
        },
      ],
    });

    const result = await companion.dispatch({
      type: "acknowledge",
      subjectKey: managedKey,
    });
    expect(result).toEqual({
      type: "acknowledged",
      subjectId: formatSubjectKey(managedKey),
    });

    const subject = companion.getSnapshot().subjects[0]!;
    expect(subject.unreadOutcome).toEqual({
      turnId: "turn-1",
      result: "completed",
      unread: false,
    });
    expect(subject.capabilities).not.toContain("acknowledge");
    expect(subject.attention).toEqual([
      {
        requestId: "req-turn-2",
        kind: "approval",
        turnId: "turn-2",
        live: true,
        summary: "Allow command execution",
      },
    ]);
    expect(subject.capabilities).toContain("approve");
    expect(companion.getSnapshot().aggregate.priority).toBe("attention");
  });

  it("enforces approval turn/request/live binding, prevents duplicate approval submission, and rejects ownership violations", async () => {
    const companion = createCompanion();
    const routedApprovals: string[] = [];

    companion.registerSourceHandlers("t3-engine", {
      approve: async ({ requestId, turnId, decision }) => {
        routedApprovals.push(`${turnId}:${requestId}:${decision}`);
      },
      prompt: async () => {},
    });
    companion.registerSourceHandlers("desktop-observer", {
      focus: async () => {},
      prompt: async () => {},
    });

    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: managedKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-7",
          attention: [
            {
              requestId: "req-live-7",
              kind: "approval",
              turnId: "turn-7",
              live: true,
              summary: "Run database migration",
            },
          ],
          capabilities: ["prompt", "approve"],
          title: "Migration thread",
        },
      ],
    });

    companion.ingestSourceSnapshot({
      sourceId: "desktop-observer",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: observedAppKey,
          coverage: "observed",
          freshness: "current",
          execution: "running",
          attention: [],
          // Even if an observer mistakenly reports prompt/approve, observed coverage cannot take over control
          capabilities: ["focus", "prompt", "approve"],
          title: "External terminal",
          focusTargetId: "0xabc123",
        },
      ],
    });

    const observed = companion
      .getSnapshot()
      .subjects.find((s) => s.id === formatSubjectKey(observedAppKey))!;
    expect(observed.capabilities).toEqual(["focus"]);

    await expect(
      companion.dispatch({
        type: "prompt",
        subjectKey: observedAppKey,
        text: "attempt takeover",
      }),
    ).rejects.toMatchObject({
      name: "CompanionCommandError",
      code: "ownership_rejected",
    });

    // Wrong turnId must be rejected with turn_mismatch
    await expect(
      companion.dispatch({
        type: "approve",
        subjectKey: managedKey,
        turnId: "turn-6",
        requestId: "req-live-7",
        decision: "accept",
      }),
    ).rejects.toMatchObject({
      name: "CompanionCommandError",
      code: "turn_mismatch",
    });

    // Different providerInstanceId or environmentId in key must not match managedKey
    await expect(
      companion.dispatch({
        type: "approve",
        subjectKey: { ...managedKey, providerInstanceId: "codex-other-account" },
        turnId: "turn-7",
        requestId: "req-live-7",
        decision: "accept",
      }),
    ).rejects.toMatchObject({
      name: "CompanionCommandError",
      code: "subject_not_found",
    });

    // Exact match succeeds once
    const approved = await companion.dispatch({
      type: "approve",
      subjectKey: managedKey,
      turnId: "turn-7",
      requestId: "req-live-7",
      decision: "accept",
    });
    expect(approved).toEqual({
      type: "approved",
      subjectId: formatSubjectKey(managedKey),
      requestId: "req-live-7",
    });
    expect(routedApprovals).toEqual(["turn-7:req-live-7:accept"]);

    // Second immediate approval of the same requestId is rejected as expired_attention_handle
    await expect(
      companion.dispatch({
        type: "approve",
        subjectKey: managedKey,
        turnId: "turn-7",
        requestId: "req-live-7",
        decision: "accept",
      }),
    ).rejects.toMatchObject({
      name: "CompanionCommandError",
      code: "expired_attention_handle",
    });
    expect(routedApprovals).toHaveLength(1);
  });

  it("marks retained subjects stale on engine disconnect, invalidates live handles, and recovers cleanly on new epoch snapshot", async () => {
    const companion = createCompanion({ engineMode: "managed-headless" });
    let focusedTarget: string | undefined;

    companion.registerSourceHandlers("t3-engine", {
      approve: async () => {},
      prompt: async () => {},
      focus: async (_key, targetId) => {
        focusedTarget = targetId;
      },
    });

    const localObservedThread: SubjectKey = {
      environmentId: "env-alpha",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex-cli",
      nativeId: "observed-proc-99",
    };

    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: managedKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-9",
          attention: [
            {
              requestId: "req-9",
              kind: "approval",
              turnId: "turn-9",
              live: true,
              summary: "Approve git apply",
            },
          ],
          turnOutcome: {
            turnId: "turn-8",
            result: "completed",
          },
          capabilities: ["prompt", "approve", "focus"],
          title: "Managed worker",
          focusTargetId: "win-managed",
        },
        {
          key: localObservedThread,
          coverage: "observed",
          freshness: "current",
          execution: "running",
          attention: [],
          capabilities: ["focus"],
          title: "Observed terminal session",
          focusTargetId: "win-local-pty",
        },
      ],
    });

    companion.markSourceDisconnected("t3-engine", {
      diagnostic: "WebSocket closed unexpectedly",
      retainLocalFocus: true,
    });

    const staleSnap = companion.getSnapshot();
    expect(staleSnap.engine.connected).toBe(false);
    expect(staleSnap.aggregate.freshness).toBe("stale");
    expect(staleSnap.aggregate.hasStaleSubjects).toBe(true);
    // Dead approval handles must not masquerade as actionable live attention
    expect(staleSnap.aggregate.priority).not.toBe("attention");

    const staleManaged = staleSnap.subjects.find((s) => s.id === formatSubjectKey(managedKey))!;
    expect(staleManaged.freshness).toBe("stale");
    expect(staleManaged.attention[0]?.live).toBe(false);
    expect(staleManaged.capabilities).not.toContain("approve");
    expect(staleManaged.capabilities).not.toContain("prompt");
    expect(staleManaged.capabilities).toContain("acknowledge");

    await expect(
      companion.dispatch({
        type: "approve",
        subjectKey: managedKey,
        turnId: "turn-9",
        requestId: "req-9",
        decision: "accept",
      }),
    ).rejects.toBeInstanceOf(CompanionCommandError);

    // Local acknowledge still works while engine is disconnected
    await companion.dispatch({
      type: "acknowledge",
      subjectKey: managedKey,
    });
    expect(
      companion.getSnapshot().subjects.find((s) => s.id === formatSubjectKey(managedKey))!
        .unreadOutcome?.unread,
    ).toBe(false);

    // Local observed focus still works when retainLocalFocus is true
    await companion.dispatch({
      type: "focus",
      subjectKey: localObservedThread,
    });
    expect(focusedTarget).toBe("win-local-pty");

    // Engine reconnects with epoch 2 snapshot -> subjects recover to current, without re-triggering already-acknowledged turn-8
    companion.setEngineStatus({ connected: true, diagnostic: "Reconnected" });
    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 2,
      sequence: 1,
      subjects: [
        {
          key: managedKey,
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          turnOutcome: {
            turnId: "turn-8",
            result: "completed",
          },
          capabilities: ["prompt"],
          title: "Managed worker",
        },
      ],
    });

    const recoveredSnap = companion.getSnapshot();
    expect(recoveredSnap.engine.connected).toBe(true);
    expect(recoveredSnap.aggregate.freshness).toBe("current");
    expect(recoveredSnap.aggregate.hasStaleSubjects).toBe(false);
    expect(recoveredSnap.subjects).toHaveLength(1);
    expect(recoveredSnap.subjects[0]!.freshness).toBe("current");
    expect(recoveredSnap.subjects[0]!.capabilities).toContain("prompt");
    expect(recoveredSnap.subjects[0]!.unreadOutcome?.unread).toBe(false);
  });

  it("guards against duplicate events, obsolete epochs, sequence gaps, and delayed old-turn outcomes", () => {
    const companion = createCompanion();

    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 2,
      sequence: 10,
      subjects: [
        {
          key: managedKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-20",
          attention: [],
          capabilities: ["prompt"],
          title: "Active turn 20",
        },
      ],
    });

    const revAfterSnapshot = companion.getSnapshot().revision;

    // Obsolete epoch 1 snapshot and event are ignored
    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 99,
      subjects: [],
    });
    companion.ingestSourceEvent({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 100,
      eventId: "old-epoch-evt",
      kind: "subject.remove",
      subjectKey: managedKey,
    });
    expect(companion.getSnapshot().revision).toBe(revAfterSnapshot);
    expect(companion.getSnapshot().subjects).toHaveLength(1);

    // Delayed completion event from turn-19 arrives while turn-20 is running -> does not clobber running turn-20
    companion.ingestSourceEvent({
      sourceId: "t3-engine",
      epoch: 2,
      sequence: 11,
      eventId: "evt-delayed-turn-19",
      kind: "subject.upsert",
      subject: {
        key: managedKey,
        coverage: "managed",
        freshness: "current",
        execution: "idle",
        attention: [],
        turnOutcome: {
          turnId: "turn-19",
          result: "completed",
        },
        capabilities: ["prompt"],
        title: "Active turn 20",
      },
    });

    const afterDelayed = companion.getSnapshot().subjects[0]!;
    expect(afterDelayed.execution).toBe("running");
    expect(afterDelayed.currentTurnId).toBe("turn-20");

    // Duplicate eventId is ignored without bumping revision
    const revBeforeDup = companion.getSnapshot().revision;
    companion.ingestSourceEvent({
      sourceId: "t3-engine",
      epoch: 2,
      sequence: 11,
      eventId: "evt-delayed-turn-19",
      kind: "subject.upsert",
      subject: {
        key: managedKey,
        coverage: "managed",
        freshness: "current",
        execution: "idle",
        attention: [],
        capabilities: [],
        title: "Should be ignored",
      },
    });
    expect(companion.getSnapshot().revision).toBe(revBeforeDup);

    // Sequence gap (jumping from 11 to 14) marks source subjects stale until reconciled
    companion.ingestSourceEvent({
      sourceId: "t3-engine",
      epoch: 2,
      sequence: 14,
      eventId: "evt-gap-14",
      kind: "subject.upsert",
      subject: {
        key: managedKey,
        coverage: "managed",
        freshness: "current",
        execution: "idle",
        attention: [],
        capabilities: ["prompt"],
        title: "Post-gap event",
      },
    });
    expect(companion.getSnapshot().subjects[0]!.freshness).toBe("stale");

    companion.ingestSourceEvent({
      sourceId: "t3-engine",
      epoch: 2,
      sequence: 15,
      eventId: "after-gap",
      kind: "subject.upsert",
      subject: {
        key: managedKey,
        coverage: "managed",
        freshness: "current",
        execution: "idle",
        attention: [],
        capabilities: ["prompt"],
        title: "Still unreconciled",
      },
    });
    expect(companion.getSnapshot().subjects[0]!.freshness).toBe("stale");
    expect(companion.getSnapshot().subjects[0]!.capabilities).not.toContain("prompt");
    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 2,
      sequence: 15,
      subjects: [
        {
          key: managedKey,
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          capabilities: ["prompt"],
          title: "Reconciled",
        },
      ],
    });
    expect(companion.getSnapshot().subjects[0]!.freshness).toBe("current");
    expect(companion.getSnapshot().subjects[0]!.capabilities).toContain("prompt");
  });

  it("excludes OAuth tokens, API keys, URL credentials, and raw multi-line transcripts from snapshots and logs", async () => {
    const logs: CompanionLogEntry[] = [];
    const companion = createCompanion({
      onLog: (entry) => logs.push(entry),
    });

    companion.registerSourceHandlers("t3-engine", {
      prompt: async () => {},
    });

    const fakeJwt =
      "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U";
    const fakeOpenAiKey = "sk-proj-AbCdEfGhIjKlMnOpQrStUvWxYz123456";
    const fakeGithubPat = "ghp_1234567890abcdefghijklmnopqrstuvwx";
    const fakeBearer = "Bearer secret_oauth_access_token_99887766";
    const rawTranscript = [
      `Fix auth header ${fakeBearer} and ${fakeOpenAiKey}`,
      "User: Here is my full private conversation transcript line 2",
      `Assistant: Using token ${fakeJwt} and ${fakeGithubPat}`,
    ].join("\n");

    companion.setEngineStatus({
      connected: true,
      endpoint: `http://admin:topsecret@127.0.0.1:3773/ws?wsTicket=${fakeJwt}&access_token=abc123`,
      diagnostic: `Connected with ${fakeBearer} and api_key=${fakeOpenAiKey}`,
    });

    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: managedKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-sec",
          attention: [
            {
              requestId: "req-sec",
              kind: "approval",
              turnId: "turn-sec",
              live: true,
              summary: `Run curl -H "Authorization: ${fakeBearer}"\nSecond transcript line with ${fakeGithubPat}`,
            },
          ],
          capabilities: ["prompt", "approve"],
          title: rawTranscript,
          workspaceLabel: `repo-${fakeGithubPat}`,
        },
      ],
    });

    await companion.dispatch({
      type: "prompt",
      subjectKey: managedKey,
      text: `Please inspect ${fakeOpenAiKey} and ${fakeJwt} in full transcript`,
    });

    const privateReply = "The confidential customer launch is Tuesday";
    await companion.dispatch({ type: "prompt", subjectKey: managedKey, text: privateReply });

    const serializedSnapshot = JSON.stringify(companion.getSnapshot());
    const serializedLogs = JSON.stringify(logs);

    for (const forbidden of [
      privateReply,
      fakeJwt,
      fakeOpenAiKey,
      fakeGithubPat,
      "secret_oauth_access_token_99887766",
      "topsecret",
      "wsTicket=",
      "access_token=",
      "full private conversation transcript line 2",
      "Second transcript line",
    ]) {
      expect(serializedSnapshot).not.toContain(forbidden);
      expect(serializedLogs).not.toContain(forbidden);
    }

    expect(companion.getSnapshot().engine.endpoint).toBe("http://127.0.0.1:3773/ws");
  });
});
