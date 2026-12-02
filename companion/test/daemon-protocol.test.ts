import { describe, expect, it } from "vite-plus/test";

import {
  createCompanion,
  formatSubjectKey,
  handleDaemonRequest,
  T3_ENGINE_SOURCE_ID,
  type SubjectKey,
} from "../src/index.ts";

describe("daemonProtocol handleDaemonRequest in-process seam", () => {
  it("preserves wire-level response envelopes across query and dispatch commands", async () => {
    const companion = createCompanion();
    companion.setEngineStatus({
      connected: true,
      mode: "managed-headless",
      environmentId: "env-proto",
      providers: [
        { instanceId: "codex", providerId: "codex", setupMode: "existing", status: "ready" },
      ],
    });

    const key: SubjectKey = {
      environmentId: "env-proto",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex",
      nativeId: "thread-1",
    };
    const subjectId = formatSubjectKey(key);

    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      getHistory: async () => ({
        subjectId,
        entries: [],
        hasMore: false,
        nextCursor: null,
      }),
      getDetail: async () => ({
        subjectId,
        kind: "attention_request",
        requestId: "req-1",
        summary: "Run check",
        command: "echo ok",
        artifacts: [],
      }),
      resolveWorkspaceDir: async () => "/tmp",
    });

    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key,
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          capabilities: ["prompt"],
          title: "Protocol Chat",
        },
      ],
    });

    expect(await handleDaemonRequest(companion, { command: "unknown_xyz" })).toEqual({
      ok: false,
      error: "unknown_command",
    });

    const snapResp = await handleDaemonRequest(companion, { command: "getSnapshot" });
    expect(snapResp.ok).toBe(true);
    expect((snapResp.snapshot as any).subjects).toHaveLength(1);

    const statusResp = await handleDaemonRequest(companion, { command: "status" });
    expect(statusResp).toMatchObject({ ok: true, engine: { connected: true } });

    const settingsResp = await handleDaemonRequest(companion, { command: "getSettings" });
    expect(settingsResp).toMatchObject({ ok: true, settings: {} });

    const historyResp = await handleDaemonRequest(companion, { command: "getHistory", subjectId });
    expect(historyResp).toEqual({
      ok: true,
      history: { subjectId, entries: [], hasMore: false, nextCursor: null },
    });

    const detailResp = await handleDaemonRequest(companion, {
      command: "getDetail",
      subjectId,
      requestId: "req-1",
    });
    expect(detailResp).toMatchObject({ ok: true, detail: { command: "echo ok" } });

    const wsResp = await handleDaemonRequest(companion, { command: "getWorkspace", subjectId });
    expect(wsResp).toEqual({ ok: true, subjectId, workspaceDir: "/tmp" });

    const ctxResp = await handleDaemonRequest(companion, { command: "getNewThreadContext" });
    expect(ctxResp.ok).toBe(true);
    expect((ctxResp.context as any).scratchWorkspaceDir).toContain("tomigarchy");
  });
});
