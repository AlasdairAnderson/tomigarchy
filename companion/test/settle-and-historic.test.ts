import { describe, expect, it, vi } from "vite-plus/test";
import { DateTime } from "effect";

import {
  createCompanion,
  formatSubjectKey,
  handleDaemonRequest,
  mapThreadShellToObservation,
  type SubjectKey,
} from "../src/index.ts";

function makeKey(nativeId: string): SubjectKey {
  return {
    environmentId: "env-local",
    kind: "agent-thread",
    providerId: "codex",
    providerInstanceId: "codex-default",
    nativeId,
  };
}

describe("Settle / Unsettle lifecycle and Historic projection (ADR-0010)", () => {
  it("projects settledOverride and settledAt from T3 thread shells and advertises settle/unsettle capabilities", () => {
    const now = DateTime.nowUnsafe();
    const settledAt = DateTime.makeUnsafe("2026-12-01T10:00:00.000Z");
    const projectsById = new Map<string, any>([
      ["proj-1", { id: "proj-1", title: "tomigarchy", workspaceRoot: "/tmp/tomigarchy" }],
    ]);

    const baseShell: any = {
      id: "thread-1",
      projectId: "proj-1",
      title: "Refactor header",
      providerInstanceId: "codex-default",
      modelSelection: { instanceId: "codex-default", model: "gpt-5.3-codex" },
      status: "completed",
      activityRunStatus: null,
      activeRunId: null,
      latestRunId: "run-1",
      latestRunCompletedAt: now,
      lastVisitedAt: now,
      pendingRuntimeRequest: null,
      pendingBackgroundTasks: [],
      lineage: { kind: "root", relationshipToParent: null, parentThreadId: null },
      deletedAt: null,
      archivedAt: null,
      settledOverride: null,
      settledAt: null,
      updatedAt: now,
      createdAt: now,
    };

    const activeObs = mapThreadShellToObservation({
      thread: baseShell,
      environmentId: "env-local",
      projectsById,
    });
    expect(activeObs).not.toBeNull();
    expect(activeObs!.model).toBe("gpt-5.3-codex");
    expect(activeObs!.workspaceDir).toBe("/tmp/tomigarchy");
    expect(activeObs!.settled).toBeUndefined();
    expect(activeObs!.capabilities).toContain("settle");
    expect(activeObs!.capabilities).not.toContain("unsettle");

    const runningObs = mapThreadShellToObservation({
      thread: { ...baseShell, status: "running", activeRunId: "run-2" },
      environmentId: "env-local",
      projectsById,
    });
    expect(runningObs!.capabilities).toContain("stop");
    expect(runningObs!.capabilities).not.toContain("settle");
    expect(runningObs!.capabilities).not.toContain("unsettle");

    const settledObs = mapThreadShellToObservation({
      thread: { ...baseShell, settledOverride: "settled", settledAt },
      environmentId: "env-local",
      projectsById,
    });
    expect(settledObs!.settled).toBe(true);
    expect(settledObs!.settledAt).toBe("2026-12-01T10:00:00.000Z");
    expect(settledObs!.capabilities).toContain("unsettle");
    expect(settledObs!.capabilities).toContain("prompt");
    expect(settledObs!.capabilities).not.toContain("settle");
  });

  it("excludes settled subjects from aggregate status, routes settle/unsettle commands, and includes settled in searchHistoricalThreads", async () => {
    const companion = createCompanion();
    const settleMock = vi.fn(async () => {});
    const unsettleMock = vi.fn(async () => {});
    companion.registerSourceHandlers("t3-engine", {
      settle: settleMock,
      unsettle: unsettleMock,
    });

    const activeKey = makeKey("t-active");
    const settledKey = makeKey("t-settled");
    const histKey = makeKey("t-hist");

    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: activeKey,
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          capabilities: ["prompt", "settle"],
          title: "Active idle session",
          workspaceLabel: "tomigarchy",
          observedAt: "2026-12-02T10:00:00.000Z",
        },
        {
          key: settledKey,
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          settled: true,
          settledAt: "2026-12-01T15:00:00.000Z",
          attention: [],
          turnOutcome: { turnId: "turn-old", result: "completed" },
          capabilities: ["prompt", "unsettle"],
          title: "Archived feature work",
          workspaceLabel: "tomigarchy",
          observedAt: "2026-12-01T15:00:00.000Z",
        },
        {
          key: histKey,
          coverage: "historical",
          freshness: "unknown",
          execution: "unknown",
          attention: [],
          capabilities: ["resume"],
          title: "Old CLI conversation",
          workspaceLabel: "dotfiles",
          observedAt: "2026-11-20T10:00:00.000Z",
        },
      ],
    });

    const snap = companion.getSnapshot();
    // Settled subject with unreadOutcome must NOT elevate aggregate priority to unread_outcome
    expect(snap.aggregate.priority).toBe("idle");
    expect(snap.aggregate.counts.unreadOutcome).toBe(0);

    const activeSubj = snap.subjects.find((s) => s.id === formatSubjectKey(activeKey))!;
    const settledSubj = snap.subjects.find((s) => s.id === formatSubjectKey(settledKey))!;
    expect(activeSubj.capabilities).toContain("settle");
    expect(settledSubj.settled).toBe(true);
    expect(settledSubj.settledAt).toBe("2026-12-01T15:00:00.000Z");
    expect(settledSubj.capabilities).toContain("unsettle");
    expect(settledSubj.capabilities).not.toContain("settle");

    // Dispatch settle on active subject & unsettle on settled subject via daemon protocol
    const settleRes = await handleDaemonRequest(companion, {
      command: "settle",
      subjectId: activeSubj.id,
    });
    expect(settleRes.ok).toBe(true);
    expect(settleMock).toHaveBeenCalledWith(activeKey);

    const unsettleRes = await handleDaemonRequest(companion, {
      command: "unsettle",
      subjectId: settledSubj.id,
    });
    expect(unsettleRes.ok).toBe(true);
    expect(unsettleMock).toHaveBeenCalledWith(settledKey);

    // Reject settle on already-settled subject
    const badSettle = await handleDaemonRequest(companion, {
      command: "settle",
      subjectId: settledSubj.id,
    });
    expect(badSettle.ok).toBe(false);

    // searchHistoricalThreads returns both settled and historical-coverage threads
    const historical = companion.searchHistoricalThreads({ query: "" });
    expect(historical.threads.map((t) => t.id)).toContain(settledSubj.id);
    expect(historical.threads.map((t) => t.id)).toContain(formatSubjectKey(histKey));
    expect(historical.threads.map((t) => t.id)).not.toContain(activeSubj.id);
  });
});
