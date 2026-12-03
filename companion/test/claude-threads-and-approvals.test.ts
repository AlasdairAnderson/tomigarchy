import * as NodeFS from "node:fs/promises";
import * as NodeOS from "node:os";
import * as NodePath from "node:path";

import { afterEach, describe, expect, it } from "vite-plus/test";

import {
  createCompanion,
  handleDaemonRequest,
  mapThreadShellToObservation,
  mapTurnItemsToHistoryEntries,
  resolveDefaultModelForProvider,
  T3_ENGINE_SOURCE_ID,
  type SubjectKey,
} from "../src/index.ts";

const tempDirs: string[] = [];

async function makeTempDir(prefix: string): Promise<string> {
  const dir = await NodeFS.mkdtemp(NodePath.join(NodeOS.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

afterEach(async () => {
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop()!;
    await NodeFS.rm(dir, { recursive: true, force: true });
  }
});

function makeClaudeThreadShell(overrides: Record<string, unknown> = {}): any {
  return {
    id: "thread-claude-approval",
    projectId: "proj-1",
    title: "Claude Build Fix",
    providerInstanceId: "claude-work",
    modelSelection: { instanceId: "claude-work", model: "claude-opus-5-5" },
    runtimeMode: "approval-required",
    interactionMode: "default",
    branch: "main",
    worktreePath: "/workspace/repo",
    lineage: { parentThreadId: null, sideChat: false },
    forkedFrom: null,
    activeProviderThreadId: "claude-native-1",
    latestRunId: "run-claude-1",
    activeRunId: "run-claude-1",
    activityRunStatus: "waiting",
    status: "waiting",
    hasActionableProposedPlan: false,
    itemCount: 3,
    visibleItemCount: 3,
    createdAt: new Date(),
    updatedAt: new Date(),
    archivedAt: null,
    deletedAt: null,
    lastVisitedAt: null,
    latestRunCompletedAt: null,
    pendingRuntimeRequest: {
      id: "req-bash-1",
      kind: "command",
      createdAt: new Date(),
      blocking: true,
    },
    ...overrides,
  };
}

describe("Claude Code thread lifecycle, model resolution, and session-scoped approvals", () => {
  it("resolves provider-appropriate default models and honors explicit model overrides", () => {
    const claudeDefault = resolveDefaultModelForProvider({
      providerId: "claudeAgent",
      instanceId: "claude-work",
    });
    expect(claudeDefault).toContain("claude");
    expect(claudeDefault).not.toContain("gpt");

    const codexDefault = resolveDefaultModelForProvider({
      providerId: "codex",
      instanceId: "codex",
    });
    expect(codexDefault).not.toContain("claude");

    const reportedModels = new Map([
      [
        "claude-work",
        [
          { slug: "claude-sonnet-5-5", isDefault: false },
          { slug: "claude-opus-5-5", isDefault: true },
        ],
      ],
    ]);
    expect(
      resolveDefaultModelForProvider({
        providerId: "claudeAgent",
        instanceId: "claude-work",
        providerModelsByInstanceId: reportedModels,
      }),
    ).toBe("claude-opus-5-5");

    expect(
      resolveDefaultModelForProvider({
        providerId: "claudeAgent",
        instanceId: "claude-work",
        requestedModel: "  claude-haiku-5-5  ",
        providerModelsByInstanceId: reportedModels,
      }),
    ).toBe("claude-haiku-5-5");
  });

  it("validates start requests with Claude runtimeMode/model and rejects provider/instance driver mismatches", async () => {
    const workspaceDir = await makeTempDir("tg-claude-start-");

    const companion = createCompanion();
    companion.setEngineStatus({
      connected: true,
      providers: [
        { instanceId: "claude-work", providerId: "claudeAgent", setupMode: "existing", status: "ready" },
        { instanceId: "codex-work", providerId: "codex", setupMode: "existing", status: "ready" },
      ],
    });

    const startCalls: Array<any> = [];
    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      start: async (input) => {
        startCalls.push(input);
        return {
          environmentId: "env-local",
          kind: "agent-thread",
          providerId: input.providerId,
          providerInstanceId: input.providerInstanceId ?? input.providerId,
          nativeId: "thread-claude-1",
        };
      },
    });

    expect(
      await handleDaemonRequest(companion, {
        command: "start",
        cwd: workspaceDir,
        prompt: "Inspect repo",
        runtimeMode: "invalid-mode",
      }),
    ).toEqual({ ok: false, error: "invalid_runtime_mode" });

    const validResp = await handleDaemonRequest(companion, {
      command: "start",
      cwd: workspaceDir,
      prompt: "Inspect repo",
      providerId: "claudeAgent",
      providerInstanceId: "claude-work",
      runtimeMode: "approval-required",
      model: "claude-sonnet-5-5",
    });
    expect(validResp.ok).toBe(true);
    expect(startCalls[0]).toMatchObject({
      cwd: workspaceDir,
      prompt: "Inspect repo",
      providerId: "claudeAgent",
      providerInstanceId: "claude-work",
      runtimeMode: "approval-required",
      model: "claude-sonnet-5-5",
    });
    startCalls.length = 0;

    // Starting by configured instance ID binds to claudeAgent without requiring providerId
    const started = await companion.dispatch({
      type: "start",
      providerInstanceId: "claude-work",
      cwd: workspaceDir,
      prompt: "Run tests",
      runtimeMode: "approval-required",
    });
    expect(started).toEqual({
      type: "started",
      subjectKey: {
        environmentId: "env-local",
        kind: "agent-thread",
        providerId: "claudeAgent",
        providerInstanceId: "claude-work",
        nativeId: "thread-claude-1",
      },
    });
    expect(startCalls[0]).toMatchObject({
      providerId: "claudeAgent",
      providerInstanceId: "claude-work",
      runtimeMode: "approval-required",
    });

    // Explicit providerId contradicting the registered instance driver is rejected
    await expect(
      companion.dispatch({
        type: "start",
        providerId: "codex",
        providerInstanceId: "claude-work",
        cwd: workspaceDir,
        prompt: "Conflicting driver",
      }),
    ).rejects.toMatchObject({ code: "identity_mismatch" });
  });

  it("enriches Claude tool approvals with prompt, reason, and acceptForSession choices, and honors upstream option restrictions", async () => {
    const baseThreadShell = makeClaudeThreadShell();
    const projectsById = new Map([
      ["proj-1", { id: "proj-1", title: "Tomigarchy" } as any],
    ]);
    const providerIdByInstanceId = new Map([["claude-work", "claudeAgent"]]);

    // Unhydrated live approval omits acceptForSession until upstream options confirm it is allowed
    const unhydratedObs = mapThreadShellToObservation({
      environmentId: "env-local",
      thread: baseThreadShell,
      projectsById,
      providerIdByInstanceId,
      approvalDetailsByRequestId: new Map(),
    });
    expect(unhydratedObs!.attention[0]!.choices?.map((c) => c.id)).toEqual(["accept", "decline"]);

    // Enriched Bash command approval includes concrete command prompt and acceptForSession choice
    const approvalDetailsByRequestId = new Map([
      [
        "req-bash-1",
        {
          prompt: "pnpm --dir vendor/t3code test",
          reason: "Run project test suite",
        },
      ],
    ]);
    const obs = mapThreadShellToObservation({
      environmentId: "env-local",
      thread: baseThreadShell,
      projectsById,
      providerIdByInstanceId,
      approvalDetailsByRequestId,
    });
    expect(obs).not.toBeNull();
    expect(obs!.key).toEqual({
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "claudeAgent",
      providerInstanceId: "claude-work",
      nativeId: "thread-claude-approval",
    });
    expect(obs!.capabilities).toContain("approve");
    expect(obs!.capabilities).toContain("stop");
    expect(obs!.attention).toHaveLength(1);
    const req = obs!.attention[0]!;
    expect(req.kind).toBe("approval");
    expect(req.operation).toBe("command");
    expect(req.prompt).toBe("pnpm --dir vendor/t3code test");
    expect(req.summary).toContain("Run project test suite");
    expect(req.choices?.map((c) => c.id)).toEqual(["accept", "acceptForSession", "decline"]);

    // Upstream restricted options (e.g. suppressAlwaysAllowRule) omit acceptForSession
    const restrictedDetails = new Map([
      [
        "req-bash-1",
        {
          prompt: "rm -rf ./dist",
          options: [
            { decision: "decline", label: "Decline" },
            { decision: "accept", label: "Approve" },
          ],
        },
      ],
    ]);
    const restrictedObs = mapThreadShellToObservation({
      environmentId: "env-local",
      thread: baseThreadShell,
      projectsById,
      providerIdByInstanceId,
      approvalDetailsByRequestId: restrictedDetails,
    });
    expect(restrictedObs!.attention[0]!.choices).toEqual([
      { id: "decline", label: "Decline" },
      { id: "accept", label: "Approve" },
    ]);

    // acceptAlways normalizes to acceptForSession without keeping permanent labels and deduplicates
    const dedupeOptions = [
      { decision: "accept", label: "Approve" },
      { decision: "acceptAlways", label: "Always Allow" },
      { decision: "acceptForSession", label: "Approve for Session" },
      { decision: "decline", label: "Deny" },
    ];
    const dedupeObs = mapThreadShellToObservation({
      environmentId: "env-local",
      thread: baseThreadShell,
      projectsById,
      providerIdByInstanceId,
      approvalDetailsByRequestId: new Map([
        ["req-bash-1", { prompt: "npm test", options: dedupeOptions }],
      ]),
    });
    expect(dedupeObs!.attention[0]!.choices).toEqual([
      { id: "accept", label: "Approve" },
      { id: "acceptForSession", label: "Approve for Session" },
      { id: "decline", label: "Deny" },
    ]);

    const aliasOnlyObs = mapThreadShellToObservation({
      environmentId: "env-local",
      thread: baseThreadShell,
      projectsById,
      providerIdByInstanceId,
      approvalDetailsByRequestId: new Map([
        [
          "req-bash-1",
          {
            prompt: "npm test",
            options: [
              { decision: "acceptAlways", label: "Always Allow" },
              { decision: "decline", label: "Deny" },
            ],
          },
        ],
      ]),
    });
    expect(aliasOnlyObs!.attention[0]!.choices).toEqual([
      { id: "acceptForSession", label: "Approve for Chat" },
      { id: "decline", label: "Deny" },
    ]);

    const historyEntries = mapTurnItemsToHistoryEntries({
      items: [
        {
          id: "item-approval-1",
          type: "approval_request",
          requestId: "req-bash-1",
          requestKind: "command",
          prompt: "npm test",
          options: dedupeOptions,
          status: "waiting",
        },
        {
          id: "item-mcp-1",
          type: "approval_request",
          requestId: "req-mcp-1",
          requestKind: "mcp-elicitation",
          prompt: "Allow MCP form submission?",
          status: "waiting",
        },
      ],
      pendingRequestId: "req-bash-1",
    });
    expect(historyEntries[0]!.attention!.choices?.map((c) => c.id)).toEqual([
      "accept",
      "acceptForSession",
      "decline",
    ]);
    expect(historyEntries[1]!.attention!.choices?.map((c) => c.id)).toEqual([
      "accept",
      "decline",
    ]);

    const mcpObs = mapThreadShellToObservation({
      environmentId: "env-local",
      thread: {
        ...baseThreadShell,
        pendingRuntimeRequest: {
          id: "req-mcp-1",
          kind: "mcp-elicitation",
          createdAt: new Date(),
          blocking: true,
        },
      },
      projectsById,
      providerIdByInstanceId,
    });
    expect(mcpObs!.attention[0]!.choices?.map((c) => c.id)).toEqual(["accept", "decline"]);

    // Dispatching acceptForSession through companion forwards decision and resolves attention
    const companion = createCompanion();
    let approvedInput: any = null;
    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      approve: async (input) => {
        approvedInput = input;
      },
    });
    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 1,
      subjects: [obs!],
    });

    const approveResult = await companion.dispatch({
      type: "approve",
      subjectKey: obs!.key,
      turnId: "run-claude-1",
      requestId: "req-bash-1",
      decision: "acceptForSession",
    });
    expect(approveResult).toEqual({
      type: "approved",
      subjectId: companion.getSnapshot().subjects[0]!.id,
      requestId: "req-bash-1",
    });
    expect(approvedInput).toMatchObject({
      requestId: "req-bash-1",
      turnId: "run-claude-1",
      decision: "acceptForSession",
    });
    expect(companion.getSnapshot().subjects[0]!.attention[0]!.live).toBe(false);
  });

  it("normalizes Claude AskUserQuestion payloads (id === question, label-only options) into decoupled answer commands", async () => {
    const questionText = "Which test framework should we configure?";
    const threadShell = makeClaudeThreadShell({
      id: "thread-claude-question",
      title: "Claude Setup Question",
      activeProviderThreadId: "claude-native-2",
      latestRunId: "run-claude-2",
      activeRunId: "run-claude-2",
      itemCount: 2,
      visibleItemCount: 2,
      pendingRuntimeRequest: {
        id: "req-ask-1",
        kind: "user_input",
        createdAt: new Date(),
        blocking: true,
      },
    });
    const questionsByRequestId = new Map([
      [
        "req-ask-1",
        [
          {
            id: questionText,
            header: "Test Runner",
            question: questionText,
            options: [
              { label: "Vitest", description: "Fast Vite-native runner" },
              { label: "Node Test", description: "Built-in node:test" },
            ],
            multiSelect: false,
          },
        ],
      ],
    ]);

    const obs = mapThreadShellToObservation({
      environmentId: "env-local",
      thread: threadShell,
      projectsById: new Map([["proj-1", { id: "proj-1", title: "Tomigarchy" } as any]]),
      questionsByRequestId,
      providerIdByInstanceId: new Map([["claude-work", "claudeAgent"]]),
    });

    expect(obs).not.toBeNull();
    expect(obs!.capabilities).toContain("answer");
    const qReq = obs!.attention[0]!;
    expect(qReq.kind).toBe("answer");
    expect(qReq.questionId).toBe(questionText);
    expect(qReq.questionHeader).toBe("Test Runner");
    expect(qReq.prompt).toBe(questionText);
    expect(qReq.choices).toEqual([
      { id: "Vitest", label: "Vitest" },
      { id: "Node Test", label: "Node Test" },
    ]);

    const companion = createCompanion();
    let capturedAnswer: any = null;
    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      answer: async (input) => {
        capturedAnswer = input;
      },
    });
    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 1,
      subjects: [obs!],
    });

    const subjectKey: SubjectKey = obs!.key;
    const answerResp = await companion.dispatch({
      type: "answer",
      subjectKey,
      turnId: "run-claude-2",
      requestId: "req-ask-1",
      text: "Vitest",
    });
    expect(answerResp).toMatchObject({
      type: "answered",
      requestId: "req-ask-1",
      turnId: "run-claude-2",
      answers: { [questionText]: "Vitest" },
    });
    expect(capturedAnswer.answers).toEqual({ [questionText]: "Vitest" });
  });
});
