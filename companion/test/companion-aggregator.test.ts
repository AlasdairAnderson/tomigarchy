import { describe, expect, it } from "vite-plus/test";

import {
  createCompanion,
  deriveThreadActivityHint,
  formatSubjectKey,
  mapThreadShellToObservation,
  type CompanionSnapshot,
  type SubjectKey,
} from "../src/index.ts";

describe("Companion WatchedSubject normalization and priority reduction", () => {
  it("normalizes agent-thread and application subjects with isolated keys and monotonic snapshot revisions", () => {
    const companion = createCompanion();
    const seenRevisions: number[] = [];
    const unsubscribe = companion.subscribe((snapshot: CompanionSnapshot) => {
      seenRevisions.push(snapshot.revision);
    });

    const initial = companion.getSnapshot();
    expect(initial.revision).toBe(0);
    expect(initial.aggregate.priority).toBe("idle");
    expect(initial.subjects).toHaveLength(0);

    const keyAccountA: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex-work",
      nativeId: "thread-1",
    };
    const keyAccountB: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex-personal",
      nativeId: "thread-1",
    };
    const appMonitorKey: SubjectKey = {
      environmentId: "env-local",
      kind: "application",
      providerId: "systemd-user",
      providerInstanceId: "default",
      nativeId: "build-watcher.service",
    };

    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: keyAccountA,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-1",
          attention: [],
          capabilities: ["prompt"],
          title: "Refactor companion seam",
          workspaceLabel: "tomigarchy",
        },
        {
          key: keyAccountB,
          coverage: "historical",
          freshness: "unknown",
          execution: "unknown",
          attention: [],
          capabilities: ["resume"],
          title: "Imported history session",
        },
      ],
    });

    companion.ingestSourceSnapshot({
      sourceId: "systemd-observer",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: appMonitorKey,
          coverage: "observed",
          freshness: "current",
          execution: "idle",
          attention: [],
          capabilities: [],
          title: "build-watcher.service",
        },
      ],
    });

    unsubscribe();

    const latest = companion.getSnapshot();
    expect(latest.revision).toBe(2);
    expect(seenRevisions).toEqual([1, 2]);
    expect(latest.subjects).toHaveLength(3);
    expect(formatSubjectKey(keyAccountA)).not.toBe(formatSubjectKey(keyAccountB));

    const historical = latest.subjects.find((s) => s.id === formatSubjectKey(keyAccountB))!;
    expect(historical.coverage).toBe("historical");
    expect(historical.freshness).toBe("unknown");
    expect(historical.execution).toBe("unknown");
    expect(latest.aggregate.hasUnknownSubjects).toBe(true);
    expect(latest.aggregate.priority).toBe("running");
  });

  it("tracks execution, attention, and unreadOutcome independently across turns", () => {
    const companion = createCompanion();
    const subjectKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex",
      nativeId: "thread-independent",
    };

    // Turn 1 starts running and emits an async question (running + attention coexist)
    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: subjectKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-1",
          attention: [
            {
              requestId: "req-1",
              kind: "answer",
              turnId: "turn-1",
              live: true,
              summary: "Clarify target branch",
            },
          ],
          capabilities: ["prompt", "approve"],
          title: "Feature branch setup",
        },
      ],
    });

    let snap = companion.getSnapshot();
    expect(snap.subjects[0]!.execution).toBe("running");
    expect(snap.subjects[0]!.attention).toHaveLength(1);
    expect(snap.aggregate.priority).toBe("attention");

    // Turn 1 finishes completed -> produces unreadOutcome(unread: true), attention cleared
    companion.ingestSourceEvent({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 2,
      eventId: "evt-turn-1-done",
      kind: "subject.upsert",
      subject: {
        key: subjectKey,
        coverage: "managed",
        freshness: "current",
        execution: "idle",
        attention: [],
        turnOutcome: {
          turnId: "turn-1",
          result: "completed",
        },
        capabilities: ["prompt"],
        title: "Feature branch setup",
      },
    });

    snap = companion.getSnapshot();
    expect(snap.subjects[0]!.execution).toBe("idle");
    expect(snap.subjects[0]!.unreadOutcome).toEqual({
      turnId: "turn-1",
      result: "completed",
      unread: true,
    });
    expect(snap.subjects[0]!.capabilities).toContain("acknowledge");
    expect(snap.aggregate.priority).toBe("unread_outcome");

    // Turn 2 starts while Turn 1's outcome is still unread -> both execution=running AND unreadOutcome(turn-1, unread: true) remain!
    companion.ingestSourceEvent({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 3,
      eventId: "evt-turn-2-start",
      kind: "subject.upsert",
      subject: {
        key: subjectKey,
        coverage: "managed",
        freshness: "current",
        execution: "running",
        currentTurnId: "turn-2",
        attention: [],
        capabilities: ["prompt"],
        title: "Feature branch setup",
      },
    });

    snap = companion.getSnapshot();
    expect(snap.subjects[0]!.execution).toBe("running");
    expect(snap.subjects[0]!.currentTurnId).toBe("turn-2");
    expect(snap.subjects[0]!.unreadOutcome).toEqual({
      turnId: "turn-1",
      result: "completed",
      unread: true,
    });
    // unread_outcome outranks running in aggregate priority
    expect(snap.aggregate.priority).toBe("unread_outcome");
    expect(snap.aggregate.counts.running).toBe(1);
    expect(snap.aggregate.counts.unreadOutcome).toBe(1);
  });

  it("reduces priority strictly as attention > failed > unread_outcome > running > idle across concurrent subjects", () => {
    const companion = createCompanion();
    const makeKey = (id: string): SubjectKey => ({
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex",
      nativeId: id,
    });

    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: makeKey("idle-subject"),
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          capabilities: ["prompt"],
          title: "Idle thread",
        },
        {
          key: makeKey("running-subject"),
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "t-run",
          attention: [],
          capabilities: ["prompt"],
          title: "Running thread",
        },
        {
          key: makeKey("completed-subject"),
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          turnOutcome: { turnId: "t-comp", result: "completed" },
          capabilities: ["prompt"],
          title: "Completed thread",
        },
        {
          key: makeKey("failed-subject"),
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          turnOutcome: { turnId: "t-fail", result: "failed" },
          capabilities: ["prompt"],
          title: "Failed thread",
        },
        {
          key: makeKey("attention-subject"),
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "t-attn",
          attention: [
            {
              requestId: "req-approve-rm",
              kind: "approval",
              turnId: "t-attn",
              live: true,
              summary: "Command execution approval",
            },
          ],
          capabilities: ["prompt", "approve"],
          title: "Attention thread",
        },
      ],
    });

    // 1. All present -> attention wins
    expect(companion.getSnapshot().aggregate.priority).toBe("attention");

    // 2. Resolve attention -> failed wins over unread_outcome and running
    companion.ingestSourceEvent({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 2,
      eventId: "evt-clear-attn",
      kind: "subject.upsert",
      subject: {
        key: makeKey("attention-subject"),
        coverage: "managed",
        freshness: "current",
        execution: "running",
        currentTurnId: "t-attn",
        attention: [],
        capabilities: ["prompt"],
        title: "Attention thread",
      },
    });
    expect(companion.getSnapshot().aggregate.priority).toBe("failed");

    // 3. Acknowledge failed -> unread_outcome (completed) wins over running
    companion.dispatch({
      type: "acknowledge",
      subjectKey: makeKey("failed-subject"),
    });
    expect(companion.getSnapshot().aggregate.priority).toBe("unread_outcome");

    // 4. Acknowledge completed -> running wins over idle
    companion.dispatch({
      type: "acknowledge",
      subjectKey: makeKey("completed-subject"),
    });
    expect(companion.getSnapshot().aggregate.priority).toBe("running");

    // 5. Running threads go idle without new unread outcomes (or removed) -> idle
    companion.ingestSourceEvent({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 3,
      eventId: "evt-remove-running-1",
      kind: "subject.remove",
      subjectKey: makeKey("running-subject"),
    });
    companion.ingestSourceEvent({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 4,
      eventId: "evt-remove-running-2",
      kind: "subject.remove",
      subjectKey: makeKey("attention-subject"),
    });
    expect(companion.getSnapshot().aggregate.priority).toBe("idle");
  });

  it("running threads dynamically expose stop capability while idle threads do not", () => {
    const companion = createCompanion();
    const subjectKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex",
      nativeId: "thread-lifecycle-stop",
    };

    // 1. Thread ingested as idle: capabilities has prompt, but NOT stop
    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: subjectKey,
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          capabilities: ["prompt"],
          title: "Lifecycle thread",
        },
      ],
    });

    let snap = companion.getSnapshot();
    expect(snap.subjects[0]!.capabilities).toContain("prompt");
    expect(snap.subjects[0]!.capabilities).not.toContain("stop");

    // 2. Thread transitions to running: stop capability dynamically added
    companion.ingestSourceEvent({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 2,
      eventId: "evt-run-1",
      kind: "subject.upsert",
      subject: {
        key: subjectKey,
        coverage: "managed",
        freshness: "current",
        execution: "running",
        currentTurnId: "turn-1",
        attention: [],
        capabilities: ["prompt"],
        title: "Lifecycle thread",
      },
    });

    snap = companion.getSnapshot();
    expect(snap.subjects[0]!.execution).toBe("running");
    expect(snap.subjects[0]!.capabilities).toContain("stop");
    expect(snap.subjects[0]!.capabilities).toContain("prompt");

    // 3. Thread settles back to idle: stop capability dropped
    companion.ingestSourceEvent({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 3,
      eventId: "evt-idle-1",
      kind: "subject.upsert",
      subject: {
        key: subjectKey,
        coverage: "managed",
        freshness: "current",
        execution: "idle",
        attention: [],
        capabilities: ["prompt"],
        title: "Lifecycle thread",
      },
    });

    snap = companion.getSnapshot();
    expect(snap.subjects[0]!.execution).toBe("idle");
    expect(snap.subjects[0]!.capabilities).not.toContain("stop");
  });

  it("dispatches stop command to source handler and returns stopped result", async () => {
    const companion = createCompanion();
    const subjectKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex",
      nativeId: "thread-stop-test",
    };

    let stoppedKey: SubjectKey | null = null;
    companion.registerSourceHandlers("t3-engine", {
      stop: async (key) => {
        stoppedKey = key;
      },
    });

    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: subjectKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-stop-1",
          attention: [],
          capabilities: ["prompt"],
          title: "Running thread to stop",
        },
      ],
    });

    const stopResult = await companion.dispatch({
      type: "stop",
      subjectKey,
    });

    expect(stopResult).toEqual({
      type: "stopped",
      subjectId: formatSubjectKey(subjectKey),
    });
    expect(stoppedKey).toEqual(subjectKey);
  });

  it("rejects stop command on idle thread or externally observed subject", async () => {
    const companion = createCompanion();
    const managedKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex",
      nativeId: "thread-idle-reject",
    };
    const observedKey: SubjectKey = {
      environmentId: "env-local",
      kind: "application",
      providerId: "systemd",
      providerInstanceId: "default",
      nativeId: "app.service",
    };

    companion.registerSourceHandlers("t3-engine", {
      stop: async () => {},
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
          execution: "idle",
          attention: [],
          capabilities: ["prompt"],
          title: "Idle thread",
        },
        {
          key: observedKey,
          coverage: "observed",
          freshness: "current",
          execution: "running",
          attention: [],
          capabilities: [],
          title: "Observed app",
        },
      ],
    });

    // Idle managed thread does not have stop capability
    await expect(
      companion.dispatch({
        type: "stop",
        subjectKey: managedKey,
      }),
    ).rejects.toMatchObject({
      code: "capability_unavailable",
    });

    // Observed subject rejects with ownership_rejected
    await expect(
      companion.dispatch({
        type: "stop",
        subjectKey: observedKey,
      }),
    ).rejects.toMatchObject({
      code: "ownership_rejected",
    });
  });

  it("forwards deliveryMode (steer vs queue) on prompt command to registered handler", async () => {
    const companion = createCompanion();
    const subjectKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex",
      nativeId: "thread-delivery-modes",
    };

    const promptCalls: Array<{ key: SubjectKey; text: string; options?: { deliveryMode?: string | undefined } | undefined }> = [];
    companion.registerSourceHandlers("t3-engine", {
      prompt: async (key, text, options) => {
        promptCalls.push({ key, text, options });
      },
    });

    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: subjectKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-delivery-1",
          attention: [],
          capabilities: ["prompt"],
          title: "Steering thread",
        },
      ],
    });

    // 1. Steer mode
    const steerResult = await companion.dispatch({
      type: "prompt",
      subjectKey,
      text: "Steer this active run",
      deliveryMode: "steer",
    });
    expect(steerResult.type).toBe("prompted");
    expect(promptCalls[0]).toEqual({
      key: subjectKey,
      text: "Steer this active run",
      options: { deliveryMode: "steer" },
    });

    // 2. Queue mode
    const queueResult = await companion.dispatch({
      type: "prompt",
      subjectKey,
      text: "Queue for after active run",
      deliveryMode: "queue",
    });
    expect(queueResult.type).toBe("prompted");
    expect(promptCalls[1]).toEqual({
      key: subjectKey,
      text: "Queue for after active run",
      options: { deliveryMode: "queue" },
    });

    // 3. Default (omitted) mode
    const defaultResult = await companion.dispatch({
      type: "prompt",
      subjectKey,
      text: "Default prompt",
    });
    expect(defaultResult.type).toBe("prompted");
    expect(promptCalls[2]).toEqual({
      key: subjectKey,
      text: "Default prompt",
      options: undefined,
    });
  });

  it("resolves omitted providerInstanceId to configured default, falls back to first healthy instance, and honors explicit overrides", async () => {
    const companion = createCompanion();
    const startCalls: Array<{
      environmentId?: string;
      providerId: string;
      providerInstanceId?: string;
      cwd?: string;
      prompt: string;
      title?: string;
    }> = [];

    companion.registerSourceHandlers("t3-engine", {
      start: async (input) => {
        startCalls.push(input);
        return {
          environmentId: "env-local",
          kind: "agent-thread",
          providerId: input.providerId,
          providerInstanceId: input.providerInstanceId ?? input.providerId,
          nativeId: `thread-${startCalls.length}`,
        };
      },
    });

    // 1. No providers, no default, omitted providerId -> defaults to providerId: "codex" without spurious providerInstanceId
    await companion.dispatch({
      type: "start",
      cwd: "/tmp/ws",
      prompt: "",
      title: "Bare start",
    });
    expect(startCalls.at(-1)).toEqual({
      type: "start",
      providerId: "codex",
      cwd: "/tmp/ws",
      prompt: "",
      title: "Bare start",
    });

    // 2. Populate multiple instances where first is unauthenticated and second/third are ready
    companion.setEngineStatus({
      connected: true,
      providers: [
        {
          instanceId: "codex",
          providerId: "codex",
          setupMode: "existing",
          status: "unauthenticated",
        },
        {
          instanceId: "codex-work",
          providerId: "codex",
          label: "Codex Work",
          setupMode: "existing",
          status: "ready",
        },
        {
          instanceId: "claude-work",
          providerId: "claudeAgent",
          label: "Claude Work",
          setupMode: "existing",
          status: "ready",
        },
      ],
    });

    // Unset default -> picks first healthy instance ("codex-work")
    await companion.dispatch({
      type: "start",
      cwd: "/tmp/ws",
      prompt: "Run checks",
    });
    expect(startCalls.at(-1)).toMatchObject({
      providerId: "codex",
      providerInstanceId: "codex-work",
    });

    // 3. Configure default to claude-work -> omitted providerId & providerInstanceId resolves to claude-work
    await companion.dispatch({
      type: "setDefaultProviderInstance",
      providerInstanceId: "claude-work",
    });
    const defaultStart = await companion.dispatch({
      type: "start",
      cwd: "/tmp/ws",
      prompt: "Use default",
    });
    expect(startCalls.at(-1)).toMatchObject({
      providerId: "claudeAgent",
      providerInstanceId: "claude-work",
    });
    expect(defaultStart).toMatchObject({
      type: "started",
      subjectKey: {
        providerId: "claudeAgent",
        providerInstanceId: "claude-work",
      },
    });

    // 4. Explicit providerId scopes resolution to that provider (does not cross over to claude-work default)
    await companion.dispatch({
      type: "start",
      providerId: "codex",
      cwd: "/tmp/ws",
      prompt: "Scoped to codex",
    });
    expect(startCalls.at(-1)).toMatchObject({
      providerId: "codex",
      providerInstanceId: "codex-work",
    });

    // 5. Explicit providerInstanceId overrides configured default and resolves providerId
    await companion.dispatch({
      type: "start",
      providerInstanceId: "codex-work",
      cwd: "/tmp/ws",
      prompt: "Explicit instance override",
    });
    expect(startCalls.at(-1)).toMatchObject({
      providerId: "codex",
      providerInstanceId: "codex-work",
    });

    // 6. Unhealthy default (error/unconfigured) falls back to first available healthy instance
    companion.setEngineStatus({
      connected: true,
      providers: [
        {
          instanceId: "claude-work",
          providerId: "claudeAgent",
          setupMode: "existing",
          status: "error",
        },
        {
          instanceId: "codex-personal",
          providerId: "codex",
          setupMode: "existing",
          status: "ready",
        },
      ],
    });
    await companion.dispatch({
      type: "start",
      cwd: "/tmp/ws",
      prompt: "Fallback from unhealthy default",
    });
    expect(startCalls.at(-1)).toMatchObject({
      providerId: "codex",
      providerInstanceId: "codex-personal",
    });

    // 7. Removed default (not present in providers) falls back to first available healthy instance
    await companion.dispatch({
      type: "setDefaultProviderInstance",
      providerInstanceId: "deleted-instance",
    });
    await companion.dispatch({
      type: "start",
      cwd: "/tmp/ws",
      prompt: "Fallback from removed default",
    });
    expect(startCalls.at(-1)).toMatchObject({
      providerId: "codex",
      providerInstanceId: "codex-personal",
    });

    // 8. When providers list is empty, hyphenated Claude instance IDs infer claudeAgent for both default and explicit starts
    companion.setEngineStatus({ connected: true, providers: [] });
    await companion.dispatch({
      type: "setDefaultProviderInstance",
      providerInstanceId: "claude-work",
    });
    await companion.dispatch({
      type: "start",
      cwd: "/tmp/ws",
      prompt: "Infer driver from empty providers default",
    });
    expect(startCalls.at(-1)).toMatchObject({
      providerId: "claudeAgent",
      providerInstanceId: "claude-work",
    });

    await companion.dispatch({
      type: "start",
      providerInstanceId: "claude_personal",
      cwd: "/tmp/ws",
      prompt: "Infer driver from empty providers explicit",
    });
    expect(startCalls.at(-1)).toMatchObject({
      providerId: "claudeAgent",
      providerInstanceId: "claude_personal",
    });
  });

  it("derives semantic activityHint on running threads and reduces aggregate activityHint by typing > searching > pondering", () => {
    const baseThread = {
      id: "thread-1",
      projectId: "proj-1",
      title: "Work thread",
      providerInstanceId: "codex",
      status: "running",
      activeRunId: "run-1",
      latestRunId: "run-1",
      activityRunStatus: null,
      pendingRuntimeRequest: null,
      deletedAt: null,
      archivedAt: null,
      lineage: { sideChat: false, parentThreadId: null },
      updatedAt: new Date("2026-11-23T12:00:00.000Z"),
    } as any;

    const projectsById = new Map<string, any>([
      ["proj-1", { id: "proj-1", title: "tomigarchy" }],
    ]);

    for (const ponderingStatus of ["preparing", "queued", "starting", "waiting"]) {
      const obs = mapThreadShellToObservation({
        environmentId: "env-local",
        thread: { ...baseThread, status: ponderingStatus, activityRunStatus: null },
        projectsById,
      });
      expect(obs?.execution).toBe("running");
      expect(obs?.activityHint).toBe("pondering");
    }

    for (const searchStatus of ["searching", "tool_call", "tool_execution", "command_execution"]) {
      const obs = mapThreadShellToObservation({
        environmentId: "env-local",
        thread: { ...baseThread, status: searchStatus, activityRunStatus: null, activeRunId: null },
        projectsById,
      });
      expect(obs?.execution).toBe("running");
      expect(obs?.activityHint).toBe("searching");
    }

    const typingObs = mapThreadShellToObservation({
      environmentId: "env-local",
      thread: { ...baseThread, status: "running", activityRunStatus: "running" },
      projectsById,
    });
    expect(typingObs?.execution).toBe("running");
    expect(typingObs?.activityHint).toBe("typing");

    const waitingRunObs = mapThreadShellToObservation({
      environmentId: "env-local",
      thread: { ...baseThread, status: "running", activityRunStatus: "waiting" },
      projectsById,
    });
    expect(waitingRunObs?.activityHint).toBe("pondering");

    const idleObs = mapThreadShellToObservation({
      environmentId: "env-local",
      thread: { ...baseThread, status: "idle", activeRunId: null, activityRunStatus: null },
      projectsById,
    });
    expect(idleObs?.execution).toBe("idle");
    expect(idleObs?.activityHint).toBeUndefined();

    expect(deriveThreadActivityHint({ status: "running", activityRunStatus: null, activeRunId: "r1" } as any, false)).toBeUndefined();

    const companion = createCompanion();
    const keyPonder: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex",
      nativeId: "t-ponder",
    };
    const keySearch: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex",
      nativeId: "t-search",
    };
    const keyType: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex",
      nativeId: "t-type",
    };

    // Only pondering running -> aggregate.activityHint === "pondering"
    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: keyPonder,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          activityHint: "pondering",
          currentTurnId: "turn-p",
          attention: [],
          capabilities: ["prompt", "stop"],
          title: "Pondering thread",
        },
        {
          key: keySearch,
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          // Non-running subject hint must be ignored
          activityHint: "typing",
          attention: [],
          capabilities: ["prompt"],
          title: "Idle thread",
        },
      ],
    });
    let snap = companion.getSnapshot();
    expect(snap.aggregate.priority).toBe("running");
    expect(snap.aggregate.activityHint).toBe("pondering");
    expect(snap.subjects.find((s) => s.key.nativeId === "t-search")?.activityHint).toBeUndefined();

    // Add searching running -> searching > pondering
    companion.ingestSourceEvent({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 2,
      eventId: "evt-search",
      kind: "subject.upsert",
      subject: {
        key: keySearch,
        coverage: "managed",
        freshness: "current",
        execution: "running",
        activityHint: "searching",
        currentTurnId: "turn-s",
        attention: [],
        capabilities: ["prompt", "stop"],
        title: "Searching thread",
      },
    });
    snap = companion.getSnapshot();
    expect(snap.aggregate.activityHint).toBe("searching");

    // Add typing running -> typing > searching > pondering
    companion.ingestSourceEvent({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 3,
      eventId: "evt-type",
      kind: "subject.upsert",
      subject: {
        key: keyType,
        coverage: "managed",
        freshness: "current",
        execution: "running",
        activityHint: "typing",
        currentTurnId: "turn-t",
        attention: [],
        capabilities: ["prompt", "stop"],
        title: "Typing thread",
      },
    });
    snap = companion.getSnapshot();
    expect(snap.aggregate.activityHint).toBe("typing");

    // Delayed old-turn outcome on typing thread preserves running + activityHint
    companion.ingestSourceEvent({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 4,
      eventId: "evt-old-turn",
      kind: "subject.upsert",
      subject: {
        key: keyType,
        coverage: "managed",
        freshness: "current",
        execution: "idle",
        attention: [],
        turnOutcome: { turnId: "turn-old", result: "completed" },
        capabilities: ["prompt"],
        title: "Typing thread",
      },
    });
    snap = companion.getSnapshot();
    expect(snap.subjects.find((s) => s.key.nativeId === "t-type")?.activityHint).toBe("typing");
    expect(snap.aggregate.activityHint).toBe("typing");

    // Typing finishes -> drops back to searching
    companion.ingestSourceEvent({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 5,
      eventId: "evt-type-done",
      kind: "subject.upsert",
      subject: {
        key: keyType,
        coverage: "managed",
        freshness: "current",
        execution: "idle",
        attention: [],
        turnOutcome: { turnId: "turn-t", result: "completed" },
        capabilities: ["prompt"],
        title: "Typing thread",
      },
    });
    snap = companion.getSnapshot();
    expect(snap.aggregate.activityHint).toBe("searching");

    // All running subjects finish -> aggregate.activityHint becomes undefined
    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 6,
      subjects: [
        {
          key: keyPonder,
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          capabilities: ["prompt"],
          title: "Pondering thread",
        },
      ],
    });
    snap = companion.getSnapshot();
    expect(snap.aggregate.priority).toBe("idle");
    expect(snap.aggregate.activityHint).toBeUndefined();
  });

  it("keeps enabled defaults, replaces disabled defaults preferring ready, clears at zero, recovers on re-enable, and keeps running threads/history intact (Issue #148 AC2/AC3)", async () => {
    const startCalls: Array<Record<string, unknown>> = [];
    const companion = createCompanion();
    companion.registerSourceHandlers("t3-engine", {
      async start(cmd) {
        startCalls.push(cmd as unknown as Record<string, unknown>);
        return {
          environmentId: "env-local",
          kind: "agent-thread",
          providerId: cmd.providerId ?? "codex",
          providerInstanceId: cmd.providerInstanceId ?? "codex:work",
          nativeId: `t-${startCalls.length}`,
        };
      },
      async getHistory(input) {
        return {
          subjectId: formatSubjectKey(input.subjectKey),
          entries: [{ id: "m1", kind: "assistant_message", summary: "Preserved reply", markdown: "Preserved reply" }],
          nextCursor: null,
          hasMore: false,
        };
      },
      async mutateProviderInstance(input) {
        return {
          operation: input.operation,
          instanceId: input.instanceId,
          ...(input.operation !== "remove" ? { providerId: input.providerId } : {}),
        };
      },
    });

    const runningKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex:work",
      nativeId: "t-running",
    };
    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: runningKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          attention: [],
          capabilities: ["prompt", "stop"],
          title: "Active work thread",
        },
      ],
    });

    companion.setEngineStatus({
      connected: true,
      providers: [
        { instanceId: "codex:work", providerId: "codex", enabled: true, setupMode: "existing", status: "ready" },
        { instanceId: "claude:unauth", providerId: "claudeAgent", enabled: true, setupMode: "existing", status: "unauthenticated" },
        { instanceId: "codex:personal", providerId: "codex", enabled: true, setupMode: "existing", status: "ready" },
      ],
    });

    await companion.dispatch({ type: "setDefaultProviderInstance", providerInstanceId: "codex:work" });
    expect(companion.getSettings().defaultProviderInstanceId).toBe("codex:work");

    // 1. Disabling a non-default account keeps the enabled default unchanged
    companion.setEngineStatus({
      connected: true,
      providers: [
        { instanceId: "codex:work", providerId: "codex", enabled: true, setupMode: "existing", status: "ready" },
        { instanceId: "claude:unauth", providerId: "claudeAgent", enabled: true, setupMode: "existing", status: "unauthenticated" },
        { instanceId: "codex:personal", providerId: "codex", enabled: false, setupMode: "existing", status: "disabled" },
      ],
    });
    expect(companion.getSettings().defaultProviderInstanceId).toBe("codex:work");

    // Setting default to a disabled account is rejected
    await expect(
      companion.dispatch({ type: "setDefaultProviderInstance", providerInstanceId: "codex:personal" }),
    ).rejects.toMatchObject({ code: "capability_unavailable" });

    // Re-enable codex:personal (ready), then disable codex:work (default with a running thread)
    companion.setEngineStatus({
      connected: true,
      providers: [
        { instanceId: "codex:work", providerId: "codex", enabled: true, setupMode: "existing", status: "ready" },
        { instanceId: "claude:unauth", providerId: "claudeAgent", enabled: true, setupMode: "existing", status: "unauthenticated" },
        { instanceId: "codex:personal", providerId: "codex", enabled: true, setupMode: "existing", status: "ready" },
      ],
    });
    // AC2: Running thread does not block disabling
    await expect(
      companion.dispatch({
        type: "mutateProviderInstance",
        operation: "upsert",
        providerId: "codex",
        instanceId: "codex:work",
        enabled: false,
      }),
    ).resolves.toMatchObject({ type: "provider_instance_mutated", instanceId: "codex:work" });

    // 2. Disabling default replaces it with an enabled account, preferring ready (codex:personal over claude:unauth)
    // First launch on codex:work so lastLaunch points to codex:work before disabling it
    await companion.dispatch({ type: "start", mode: "blank", prompt: "Seed lastLaunch on codex:work" });
    expect(startCalls.at(-1)?.providerInstanceId).toBe("codex:work");

    companion.setEngineStatus({
      connected: true,
      providers: [
        { instanceId: "codex:work", providerId: "codex", enabled: false, setupMode: "existing", status: "disabled" },
        { instanceId: "claude:unauth", providerId: "claudeAgent", enabled: true, setupMode: "existing", status: "unauthenticated" },
        { instanceId: "codex:personal", providerId: "codex", enabled: true, setupMode: "existing", status: "ready" },
      ],
    });
    expect(companion.getSettings().defaultProviderInstanceId).toBe("codex:personal");
    expect(companion.getSnapshot().settings?.defaultProviderInstanceId).toBe("codex:personal");

    // Blank start skips disabled lastLaunch (codex:work) and uses the reassigned enabled default (codex:personal)
    await companion.dispatch({ type: "start", mode: "blank", prompt: "Use reassigned default" });
    expect(startCalls.at(-1)?.providerInstanceId).toBe("codex:personal");
    const callsBeforeUnready = startCalls.length;

    // AC2: Running thread identity stays unchanged and history remains accessible
    const runningSubject = companion.getSnapshot().subjects[0]!;
    expect(runningSubject.key.providerInstanceId).toBe("codex:work");
    expect(runningSubject.execution).toBe("running");
    const history = await companion.getHistory({ subjectKey: runningSubject.key });
    expect(history.entries[0]?.summary).toBe("Preserved reply");

    // 3. Disabling codex:personal leaves only unauthenticated claude:unauth -> default becomes claude:unauth,
    //    and start refuses to send to an unready fallback.
    companion.setEngineStatus({
      connected: true,
      providers: [
        { instanceId: "codex:work", providerId: "codex", enabled: false, setupMode: "existing", status: "disabled" },
        { instanceId: "claude:unauth", providerId: "claudeAgent", enabled: true, setupMode: "existing", status: "unauthenticated" },
        { instanceId: "codex:personal", providerId: "codex", enabled: false, setupMode: "existing", status: "disabled" },
      ],
    });
    expect(companion.getSettings().defaultProviderInstanceId).toBe("claude:unauth");
    await expect(
      companion.dispatch({ type: "start", cwd: "/tmp/ws", prompt: "Should not send to unready fallback" }),
    ).rejects.toMatchObject({ code: "capability_unavailable" });
    expect(startCalls).toHaveLength(callsBeforeUnready);

    // 4. Disabling the last enabled account clears the default
    companion.setEngineStatus({
      connected: true,
      providers: [
        { instanceId: "codex:work", providerId: "codex", enabled: false, setupMode: "existing", status: "disabled" },
        { instanceId: "claude:unauth", providerId: "claudeAgent", enabled: false, setupMode: "existing", status: "disabled" },
        { instanceId: "codex:personal", providerId: "codex", enabled: false, setupMode: "existing", status: "disabled" },
      ],
    });
    expect(companion.getSettings().defaultProviderInstanceId).toBeUndefined();
    expect(companion.getSnapshot().settings?.defaultProviderInstanceId).toBeUndefined();

    // 5. Re-enabling an account recovers the default
    companion.setEngineStatus({
      connected: true,
      providers: [
        { instanceId: "codex:work", providerId: "codex", enabled: true, setupMode: "existing", status: "ready" },
        { instanceId: "claude:unauth", providerId: "claudeAgent", enabled: false, setupMode: "existing", status: "disabled" },
        { instanceId: "codex:personal", providerId: "codex", enabled: false, setupMode: "existing", status: "disabled" },
      ],
    });
    expect(companion.getSettings().defaultProviderInstanceId).toBe("codex:work");
    expect(companion.getSnapshot().settings?.defaultProviderInstanceId).toBe("codex:work");
  });
});

