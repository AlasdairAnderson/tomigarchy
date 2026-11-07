import { describe, expect, it } from "vite-plus/test";

import {
  createCompanion,
  formatSubjectKey,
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
          capabilities: ["focus"],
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
});
