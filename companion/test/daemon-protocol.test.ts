import { describe, expect, it } from "vite-plus/test";

import {
  CLI_SOCKET_COMMANDS,
  DAEMON_COMMAND_NAMES,
  createCompanion,
  formatSubjectKey,
  getDaemonCommandSpec,
  handleDaemonRequest,
  parseCliSocketCommand,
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

  it("exposes all 38 daemon commands and preserves subject-ID error code distinctions", async () => {
    const companion = createCompanion();
    expect(DAEMON_COMMAND_NAMES).toHaveLength(38);
    expect(getDaemonCommandSpec("acknowledge")?.kind).toBe("dispatch");
    expect(getDaemonCommandSpec("getSnapshot")?.kind).toBe("query");
    expect(getDaemonCommandSpec("openArtifact")?.kind).toBe("action");
    expect(getDaemonCommandSpec("toString")).toBeUndefined();

    // Legacy subject-only commands return invalid_subject_id when subjectId is omitted
    expect(await handleDaemonRequest(companion, { command: "acknowledge" })).toEqual({
      ok: false,
      error: "invalid_subject_id",
    });
    expect(await handleDaemonRequest(companion, { command: "stop" })).toEqual({
      ok: false,
      error: "invalid_subject_id",
    });
    // Newer commands distinguish missing_subject_id vs invalid_subject_id
    expect(await handleDaemonRequest(companion, { command: "prompt" })).toEqual({
      ok: false,
      error: "missing_subject_id",
    });
    expect(
      await handleDaemonRequest(companion, { command: "prompt", subjectId: "not-a-key" }),
    ).toEqual({
      ok: false,
      error: "invalid_subject_id",
    });
  });

  it("routes socket-backed CLI commands through the shared command registry", () => {
    const subjectId = formatSubjectKey({
      environmentId: "env-cli",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex",
      nativeId: "thread-9",
    });

    expect(Object.keys(CLI_SOCKET_COMMANDS)).toContain("handoff");
    expect(parseCliSocketCommand("unknown-cli-cmd", [])).toBeUndefined();
    expect(parseCliSocketCommand("toString", [])).toBeUndefined();

    expect(parseCliSocketCommand("acknowledge", [subjectId])).toEqual({
      ok: true,
      payload: { command: "acknowledge", subjectId },
    });
    expect(parseCliSocketCommand("prompt", [subjectId, "hello", "world", "--queue"])).toEqual({
      ok: true,
      payload: { command: "prompt", subjectId, text: "hello world", deliveryMode: "queue" },
    });
    expect(
      parseCliSocketCommand("handoff", [
        subjectId,
        "continue",
        "work",
        "--instance=claude:work",
        "--model=sonnet",
        "--thinking=high",
      ]),
    ).toEqual({
      ok: true,
      payload: {
        command: "handoff",
        subjectId,
        prompt: "continue work",
        instanceId: "claude:work",
        model: "sonnet",
        thinking: "high",
      },
    });
    expect(parseCliSocketCommand("snooze-draft", [subjectId])).toEqual({
      ok: true,
      payload: { command: "getSnoozeDraft", subjectId },
    });
    expect(parseCliSocketCommand("snooze-draft", [subjectId, "--text=retry now"])).toEqual({
      ok: true,
      payload: { command: "updateSnoozeDraft", subjectId, draft: "retry now" },
    });
    expect(parseCliSocketCommand("stop", ["bad-id"])).toEqual({
      ok: false,
      usage: 'Invalid subject ID format: "bad-id".\nUsage: tomigarchy [companion] stop <subjectId>',
    });
    expect(parseCliSocketCommand("auth", ["toString"])).toEqual({
      ok: false,
      usage:
        "Usage: tomigarchy [companion] auth <status|setup|login|respond|cancel|logout> [--provider=ID] [--instance=ID]",
    });
  });
});
