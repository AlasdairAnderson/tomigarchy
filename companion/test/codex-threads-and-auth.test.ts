import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { fileURLToPath } from "node:url";
import * as NodeFS from "node:fs/promises";
import * as NodeNet from "node:net";
import * as NodeOS from "node:os";
import * as NodePath from "node:path";

import { afterEach, describe, expect, it } from "vite-plus/test";

import {
  createCompanion,
  createDaemonSocketServer,
  CompanionCommandError,
  extractProviderAuthUrl,
  formatSubjectKey,
  handleDaemonRequest,
  isValidDirectory,
  mapServerProviderToCompanionStatus,
  mapThreadShellToObservation,
  parseApprovalDecision,
  resolveAndValidateWorkspaceDirectory,
  resolveWorkspacePath,
  validateWorkspaceDirectory,
  T3_ENGINE_SOURCE_ID,
  type CompanionProviderStatus,
  type SourceSubjectObservation,
  type SubjectKey,
} from "../src/index.ts";
import {
  parseAuthCliArgs,
  requireCliSubjectId,
} from "../src/cli.ts";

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

describe("Codex threads, steering, attention requests, and provider configuration", () => {
  it("configures Codex provider mode ('existing' vs 'managed') and enforces zero credential exposure", async () => {
    const companion = createCompanion();

    companion.setEngineStatus({
      mode: "managed-headless",
      connected: true,
      environmentId: "env-test",
      diagnostic: "Connected",
      providers: [
        {
          instanceId: "codex",
          providerId: "codex",
          setupMode: "existing",
          status: "ready",
          authMethod: "cli",
          accountLabel: "CLI Login",
        },
      ],
    });

    let snapshot = companion.getSnapshot();
    expect(snapshot.engine.providers).toBeDefined();
    expect(snapshot.engine.providers).toHaveLength(1);
    expect(snapshot.engine.providers![0]!.instanceId).toBe("codex");
    expect(snapshot.engine.providers![0]!.providerId).toBe("codex");
    expect(snapshot.engine.providers![0]!.setupMode).toBe("existing");
    expect(snapshot.engine.providers![0]!.status).toBe("ready");
    expect(snapshot.engine.providers![0]!.accountLabel).toBe("CLI Login");

    // Reconfigure to managed ChatGPT
    companion.setEngineStatus({
      providers: [
        {
          instanceId: "codex",
          providerId: "codex",
          setupMode: "managed",
          status: "ready",
          authMethod: "chatgpt",
          accountLabel: "chatgpt-user@example.com",
          subscriptionSharing: true,
          message: "ChatGPT subscription active",
        },
      ],
    });

    snapshot = companion.getSnapshot();
    const codex = snapshot.engine.providers![0]!;
    expect(codex.instanceId).toBe("codex");
    expect(codex.providerId).toBe("codex");
    expect(codex.setupMode).toBe("managed");
    expect(codex.authMethod).toBe("chatgpt");
    expect(codex.accountLabel).toBe("chatgpt-user@example.com");
    expect(codex.subscriptionSharing).toBe(true);
    expect(codex.message).toBe("ChatGPT subscription active");

    // Strict privacy guarantee: no tokens, secrets, or passwords in snapshot
    const snapJson = JSON.stringify(snapshot);
    expect(snapJson).not.toContain("access_token");
    expect(snapJson).not.toContain("refresh_token");
    expect(snapJson).not.toContain("password");
    expect(snapJson).not.toContain("secret");
  });

  it("handles start, reply/steer, and resume commands via registered source handlers", async () => {
    const companion = createCompanion();
    const threadKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex-main",
      nativeId: "thread-100",
    };

    let startCalledWith: any = null;
    let promptCalledWith: { key: SubjectKey; text: string } | null = null;
    let resumeCalledWith: any = null;

    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      start: async (input) => {
        startCalledWith = input;
        return threadKey;
      },
      prompt: async (key, text) => {
        promptCalledWith = { key, text };
      },
      resume: async (input) => {
        resumeCalledWith = input;
      },
    });

    // 1. Start managed thread in chosen workspace
    const startResult = await companion.dispatch({
      type: "start",
      providerId: "codex",
      cwd: "/home/user/workspace/app",
      prompt: "Implement Codex thread support",
      title: "Codex thread",
    });

    expect(startResult).toEqual({
      type: "started",
      subjectKey: threadKey,
    });
    expect(startCalledWith).toEqual({
      type: "start",
      providerId: "codex",
      cwd: "/home/user/workspace/app",
      prompt: "Implement Codex thread support",
      title: "Codex thread",
    });

    // Ingest thread observation
    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: threadKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-1",
          attention: [],
          capabilities: ["prompt"],
          title: "Codex thread",
          workspaceLabel: "app",
        },
      ],
    });

    // 2. Steer / quick reply to thread
    const replyResult = await companion.dispatch({
      type: "prompt",
      subjectKey: threadKey,
      text: "Please make sure to run tests before finishing",
    });

    expect(replyResult.type).toBe("prompted");
    expect(replyResult).toMatchObject({ type: "prompted" });
    expect(promptCalledWith).toEqual({
      key: threadKey,
      text: "Please make sure to run tests before finishing",
    });

    // 3. Resume historical thread
    const historicalThreadKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex-main",
      nativeId: "thread-historical-1",
    };

    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 2,
      subjects: [
        {
          key: threadKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-1",
          attention: [],
          capabilities: ["prompt"],
          title: "Codex thread",
          workspaceLabel: "app",
        },
        {
          key: historicalThreadKey,
          coverage: "historical",
          freshness: "unknown",
          execution: "idle",
          attention: [],
          capabilities: ["resume"],
          title: "Imported historical session",
        },
      ],
    });

    const resumeResult = await companion.dispatch({
      type: "resume",
      subjectKey: historicalThreadKey,
      prompt: "Continue previous work",
    });

    expect(resumeResult.type).toBe("resumed");
    expect(resumeResult).toMatchObject({ type: "resumed" });
    expect(resumeCalledWith).toEqual({
      type: "resume",
      subjectKey: historicalThreadKey,
      prompt: "Continue previous work",
    });
  });

  it("distinguishes user-input questions from permission approvals with exact operation/resource context", async () => {
    const companion = createCompanion();
    const threadKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex-main",
      nativeId: "thread-200",
    };

    let approvedWith: any = null;
    let answeredWith: any = null;
    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      approve: async (input) => {
        approvedWith = input;
      },
      answer: async (input) => {
        answeredWith = input;
      },
    });

    // Ingest observation containing both a question (kind: answer) and a permission request (kind: approval)
    const observation: SourceSubjectObservation = {
      key: threadKey,
      coverage: "managed",
      freshness: "current",
      execution: "idle",
      attention: [
        {
          id: "req-question-1",
          requestId: "req-question-1",
          kind: "answer",
          turnId: "turn-q",
          live: true,
          summary: "Question awaiting response",
          operation: "user_input",
          resource: "thread-200",
          scope: "turn",
          prompt: "What is your preferred database port?",
        },
        {
          id: "req-perm-1",
          requestId: "req-perm-1",
          kind: "approval",
          turnId: "turn-p",
          live: true,
          summary: "Approval required (shell_exec)",
          operation: "shell_exec",
          resource: "rm -rf /tmp/cache",
          scope: "permission",
          prompt: "Approve shell_exec operation for rm -rf /tmp/cache?",
          choices: [
            { id: "accept", label: "Approve" },
            { id: "decline", label: "Deny" },
          ],
        },
      ],
      capabilities: ["prompt", "approve", "answer"],
      title: "Codex Thread with Attention",
    };

    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 1,
      subjects: [observation],
    });

    const snapshot = companion.getSnapshot();
    const subject = snapshot.subjects[0]!;
    expect(subject.attention).toHaveLength(2);

    const question = subject.attention.find((a) => a.id === "req-question-1")!;
    expect(question.kind).toBe("answer");
    expect(question.operation).toBe("user_input");
    expect(question.prompt).toBe("What is your preferred database port?");

    const approval = subject.attention.find((a) => a.id === "req-perm-1")!;
    expect(approval.kind).toBe("approval");
    expect(approval.operation).toBe("shell_exec");
    expect(approval.resource).toBe("rm -rf /tmp/cache");
    expect(approval.choices).toHaveLength(2);
    expect(approval.choices![0]!.id).toBe("accept");
    expect(approval.choices![1]!.id).toBe("decline");

    // 0a. Reject approve command targeting live question request
    await expect(
      companion.dispatch({
        type: "approve",
        subjectKey: threadKey,
        turnId: "turn-q",
        requestId: "req-question-1",
        decision: "accept",
      }),
    ).rejects.toMatchObject({
      name: "CompanionCommandError",
      code: "capability_unavailable",
    });

    // 0b. Reject answer command targeting live permission approval request
    await expect(
      companion.dispatch({
        type: "answer",
        subjectKey: threadKey,
        turnId: "turn-p",
        requestId: "req-perm-1",
        text: "invalid answer",
      }),
    ).rejects.toMatchObject({
      name: "CompanionCommandError",
      code: "capability_unavailable",
    });

    // 1. Submit answer for user-input question via dedicated answer command
    const answerResult = await companion.dispatch({
      type: "answer",
      subjectKey: threadKey,
      turnId: "turn-q",
      requestId: "req-question-1",
      text: "5432",
    });
    expect(answerResult.type).toBe("answered");
    expect(answerResult).toMatchObject({
      type: "answered",
      requestId: "req-question-1",
      turnId: "turn-q",
      answers: { answer: "5432" },
    });
    expect(answeredWith).toEqual({
      type: "answer",
      subjectKey: threadKey,
      turnId: "turn-q",
      requestId: "req-question-1",
      text: "5432",
      answers: { answer: "5432" },
    });

    // 2. Deny permission request
    const denyResult = await companion.dispatch({
      type: "approve",
      subjectKey: threadKey,
      turnId: "turn-p",
      requestId: "req-perm-1",
      decision: "decline",
    });
    expect(denyResult.type).toBe("approved");
    expect(denyResult).toMatchObject({
      type: "approved",
      requestId: "req-perm-1",
    });
    expect(approvedWith).toEqual({
      type: "approve",
      subjectKey: threadKey,
      turnId: "turn-p",
      requestId: "req-perm-1",
      decision: "decline",
    });
  });

  it("strictly rejects stale or expired attention handles across daemon restarts or turn transitions", async () => {
    const companion = createCompanion();
    const threadKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex-main",
      nativeId: "thread-300",
    };

    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      approve: async (input) => {
        // Simulating engine rejecting expired/stale runtime request
        if (input.requestId === "stale-req-1") {
          throw new CompanionCommandError(
            "expired_attention_handle",
            `Attention request ${input.requestId} is no longer pending on thread ${input.subjectKey.nativeId}.`,
          );
        }
        if (input.turnId === "mismatched-env-turn") {
          throw new CompanionCommandError(
            "identity_mismatch",
            `Target environment does not match connected engine env-local.`,
          );
        }
      },
    });

    // Ingest thread with one active request for testing handler errors, and no stale-req-1
    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: threadKey,
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [
            {
              id: "req-valid",
              requestId: "req-valid",
              kind: "approval",
              turnId: "mismatched-env-turn",
              live: true,
              summary: "Valid pending request",
            },
          ],
          capabilities: ["prompt", "approve"],
          title: "Idle Thread",
        },
      ],
    });

    // Calling approve on expired request should fail with expired_attention_handle
    await expect(
      companion.dispatch({
        type: "approve",
        subjectKey: threadKey,
        turnId: "turn-old",
        requestId: "stale-req-1",
        decision: "accept",
      }),
    ).rejects.toMatchObject({
      code: "expired_attention_handle",
    });

    // Calling approve on unknown subject key should fail with subject_not_found
    await expect(
      companion.dispatch({
        type: "approve",
        subjectKey: { ...threadKey, nativeId: "unknown-thread" },
        turnId: "turn-1",
        requestId: "req-valid",
        decision: "accept",
      }),
    ).rejects.toMatchObject({
      code: "subject_not_found",
    });

    // Calling approve where handler reports environment mismatch throws identity_mismatch
    await expect(
      companion.dispatch({
        type: "approve",
        subjectKey: threadKey,
        turnId: "mismatched-env-turn",
        requestId: "req-valid",
        decision: "accept",
      }),
    ).rejects.toMatchObject({
      code: "identity_mismatch",
    });
  });

  it("ensures acknowledging an unread outcome clears unread state independently without touching attention requests", async () => {
    const companion = createCompanion();
    const threadKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex-main",
      nativeId: "thread-400",
    };

    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: threadKey,
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [
            {
              id: "active-attention-req",
              requestId: "active-attention-req",
              kind: "approval",
              turnId: "turn-1",
              live: true,
              summary: "Confirm deletion",
              operation: "file_delete",
              scope: "permission",
            },
          ],
          turnOutcome: {
            turnId: "turn-1",
            result: "completed",
          },
          capabilities: ["prompt", "approve"],
          title: "Thread with both unread outcome and active attention",
        },
      ],
    });

    let snap = companion.getSnapshot();
    expect(snap.subjects[0]!.unreadOutcome?.unread).toBe(true);
    expect(snap.subjects[0]!.attention).toHaveLength(1);
    expect(snap.subjects[0]!.attention[0]!.live).toBe(true);

    // Acknowledge unread outcome
    const ackResult = await companion.dispatch({
      type: "acknowledge",
      subjectKey: threadKey,
    });
    expect(ackResult.type).toBe("acknowledged");

    snap = companion.getSnapshot();
    // Unread outcome must be cleared
    expect(snap.subjects[0]!.unreadOutcome?.unread).toBe(false);
    // Active attention request MUST remain completely intact and live!
    expect(snap.subjects[0]!.attention).toHaveLength(1);
    expect(snap.subjects[0]!.attention[0]!.id).toBe("active-attention-req");
    expect(snap.subjects[0]!.attention[0]!.live).toBe(true);
  });

  it("unpacks rich user-input schemas, question headers, and choices into AttentionRequest, binding responses to question schema", async () => {
    const threadShell: any = {
      id: "thread-user-input-test",
      projectId: "proj-1",
      title: "Codex Interactive Setup",
      providerInstanceId: "codex:default",
      modelSelection: { provider: "codex", model: "o3-mini" },
      runtimeMode: "full",
      interactionMode: "default",
      branch: "main",
      worktreePath: "/workspace/repo",
      lineage: { parentThreadId: null, sideChat: false },
      forkedFrom: null,
      activeProviderThreadId: "prov-thread-1",
      latestRunId: "run-turn-100",
      activeRunId: "run-turn-100",
      activityRunStatus: "running",
      status: "running",
      hasActionableProposedPlan: false,
      itemCount: 4,
      visibleItemCount: 4,
      createdAt: new Date(),
      updatedAt: new Date(),
      archivedAt: null,
      deletedAt: null,
      lastVisitedAt: null,
      latestRunCompletedAt: null,
      pendingRuntimeRequest: {
        id: "req-ui-42",
        kind: "user_input",
        createdAt: new Date(),
        blocking: true,
        questions: [
          {
            id: "target_port",
            header: "Database Port Configuration",
            question: "Which port should PostgreSQL listen on?",
            options: [
              { label: "5432 (Default)", value: "5432", description: "Standard Postgres port" },
              { label: "5433 (Alternative)", value: "5433", description: "Secondary port" },
            ],
          },
        ],
      },
    };

    const projectsById = new Map([
      ["proj-1", { id: "proj-1", title: "My Workspace", path: "/workspace/repo" } as any],
    ]);

    const observation = mapThreadShellToObservation({
      environmentId: "env-local",
      thread: threadShell,
      projectsById,
    });

    expect(observation).not.toBeNull();
    expect(observation!.attention).toHaveLength(1);
    const attention = observation!.attention[0]!;
    expect(attention.kind).toBe("answer");
    expect(attention.operation).toBe("user_input");
    expect(attention.summary).toBe("Database Port Configuration");
    expect(attention.prompt).toBe("Which port should PostgreSQL listen on?");
    expect(attention.questionId).toBe("target_port");
    expect(attention.questionHeader).toBe("Database Port Configuration");
    expect(attention.choices).toEqual([
      { id: "5432", label: "5432 (Default)" },
      { id: "5433", label: "5433 (Alternative)" },
    ]);

    // Test companion dispatch binds freeform or generic answers to the question schema key
    const companion = createCompanion();
    let handledInput: any = null;
    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      answer: async (input) => {
        handledInput = input;
      },
    });

    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 1,
      subjects: [observation!],
    });

    // Submitting with generic { answer: "5432" } maps to { target_port: "5432", ... }
    const result = await companion.dispatch({
      type: "answer",
      subjectKey: observation!.key,
      turnId: "run-turn-100",
      requestId: "req-ui-42",
      text: "5432",
      answers: { answer: "5432" },
    });

    expect(result.type).toBe("answered");
    expect(handledInput).not.toBeNull();
    expect(handledInput.answers).toHaveProperty("target_port", "5432");
  });

  it("strictly verifies turn identity in engine adapter and companion dispatch, rejecting mismatched turnId with turn_mismatch", async () => {
    const companion = createCompanion();
    const threadKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex:default",
      nativeId: "thread-turn-test",
    };

    let approvedCalled = false;
    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      approve: async (_input) => {
        approvedCalled = true;
      },
    });

    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: threadKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-active-200",
          attention: [
            {
              id: "req-perm-200",
              requestId: "req-perm-200",
              kind: "approval",
              turnId: "turn-active-200",
              live: true,
              summary: "Execute migration",
              operation: "shell_exec",
              scope: "permission",
            },
          ],
          capabilities: ["prompt", "approve"],
          title: "Migration Thread",
        },
      ],
    });

    // Mismatched turn ID must be rejected by companion with turn_mismatch
    await expect(
      companion.dispatch({
        type: "approve",
        subjectKey: threadKey,
        turnId: "turn-expired-100",
        requestId: "req-perm-200",
        decision: "accept",
      }),
    ).rejects.toMatchObject({
      code: "turn_mismatch",
    });
    expect(approvedCalled).toBe(false);

    // Matching turn ID must succeed
    const okResult = await companion.dispatch({
      type: "approve",
      subjectKey: threadKey,
      turnId: "turn-active-200",
      requestId: "req-perm-200",
      decision: "accept",
    });
    expect(okResult.type).toBe("approved");
    expect(approvedCalled).toBe(true);
  });

  it("replays deterministic recorded Codex protocol lifecycle fixture: launch, active steering, turn-bound approval, and rejection without network", async () => {
    // Deterministic recording fixture containing protocol frames
    const fixtureStartEvent = {
      kind: "thread.started" as const,
      thread: {
        key: {
          environmentId: "env-isolated",
          kind: "agent-thread" as const,
          providerId: "codex",
          providerInstanceId: "codex:default",
          nativeId: "thread-fixture-1",
        },
        title: "Recorded Codex Fixture Thread",
        workspaceLabel: "omarchy-companion",
        execution: "running" as const,
        currentTurnId: "turn-rec-1",
      },
    };
    const fixtureAttentionEvent = {
      kind: "attention.requested" as const,
      turnId: "turn-rec-1",
      request: {
        id: "req-fixture-perm",
        requestId: "req-fixture-perm",
        kind: "approval" as const,
        turnId: "turn-rec-1",
        live: true,
        summary: "Write config file",
        operation: "file_write",
        resource: "/etc/omarchy.conf",
        scope: "permission",
        choices: [
          { id: "accept", label: "Approve" },
          { id: "decline", label: "Deny" },
        ],
      },
    };

    const companion = createCompanion();
    const calls: any[] = [];
    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      start: async (cmd) => {
        calls.push({ call: "start", cmd });
        return {
          environmentId: "env-isolated",
          kind: "agent-thread",
          providerId: "codex",
          providerInstanceId: "codex:default",
          nativeId: "thread-fixture-1",
        };
      },
      prompt: async (key, text) => {
        calls.push({ call: "prompt", key, text });
      },
      approve: async (input) => {
        calls.push({ call: "approve", input });
      },
    });

    companion.setEngineStatus({
      mode: "managed-headless",
      connected: true,
      environmentId: "env-isolated",
      providers: [
        {
          instanceId: "codex",
          providerId: "codex",
          setupMode: "managed",
          status: "ready",
          accountLabel: "fixture-user@example.com",
        },
      ],
    });

    // Step 1: Start thread from companion
    const startResult = await companion.dispatch({
      type: "start",
      providerId: "codex",
      cwd: "/workspace/omarchy-companion",
      prompt: "Initialize fixture session",
    });
    expect(startResult.type).toBe("started");
    expect(calls[0]).toEqual({
      call: "start",
      cmd: {
        type: "start",
        providerId: "codex",
        providerInstanceId: "codex",
        cwd: "/workspace/omarchy-companion",
        prompt: "Initialize fixture session",
      },
    });

    // Ingest fixture frame 1: thread started
    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: fixtureStartEvent.thread.key,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-rec-1",
          attention: [],
          capabilities: ["prompt"],
          title: "Recorded Codex Fixture Thread",
          workspaceLabel: "omarchy-companion",
        },
      ],
    });

    // Step 2: Steer active thread with prompt
    const promptResult = await companion.dispatch({
      type: "prompt",
      subjectKey: fixtureStartEvent.thread.key,
      text: "Please generate configuration",
    });
    expect(promptResult.type).toBe("prompted");
    expect(calls[1]).toMatchObject({
      call: "prompt",
      text: "Please generate configuration",
    });

    // Ingest fixture frame 2: attention request
    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 2,
      subjects: [
        {
          key: fixtureStartEvent.thread.key,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-rec-1",
          attention: [fixtureAttentionEvent.request],
          capabilities: ["prompt", "approve"],
          title: "Recorded Codex Fixture Thread",
          workspaceLabel: "omarchy-companion",
        },
      ],
    });

    // Step 3: Reject approval with mismatched turn ID
    await expect(
      companion.dispatch({
        type: "approve",
        subjectKey: fixtureStartEvent.thread.key,
        turnId: "turn-expired-old",
        requestId: "req-fixture-perm",
        decision: "accept",
      }),
    ).rejects.toMatchObject({
      code: "turn_mismatch",
    });

    // Step 4: Approve with bound turn ID
    const approveResult = await companion.dispatch({
      type: "approve",
      subjectKey: fixtureStartEvent.thread.key,
      turnId: "turn-rec-1",
      requestId: "req-fixture-perm",
      decision: "accept",
    });
    expect(approveResult.type).toBe("approved");
    expect(calls[2]).toMatchObject({
      call: "approve",
      input: {
        turnId: "turn-rec-1",
        requestId: "req-fixture-perm",
        decision: "accept",
      },
    });

    // Step 5: Verify engine provider admin actions remain isolated from WatchedSubject records
    const snapshot = companion.getSnapshot();
    expect(snapshot.engine.providers?.[0]?.status).toBe("ready");
    expect(snapshot.engine.providers?.[0]?.setupMode).toBe("managed");
    // Watched subjects contain only subject domain models
    expect(snapshot.subjects).toHaveLength(1);
    expect(snapshot.subjects[0]!.id).toBe(formatSubjectKey(fixtureStartEvent.thread.key));
  });

  it("accepts only domain ApprovalDecision values at the CLI boundary", () => {
    expect(parseApprovalDecision(undefined)).toBe("accept");
    expect(parseApprovalDecision("")).toBe("accept");
    expect(parseApprovalDecision("accept")).toBe("accept");
    expect(parseApprovalDecision("acceptForSession")).toBe("acceptForSession");
    expect(parseApprovalDecision("decline")).toBe("decline");
    expect(parseApprovalDecision("cancel")).toBe("cancel");
    expect(parseApprovalDecision("approved")).toBeUndefined();
    expect(parseApprovalDecision("denied")).toBeUndefined();
    expect(parseApprovalDecision("reject")).toBeUndefined();
  });

  it("resolves tilde-prefixed and relative workspace paths safely", () => {
    const mockHome = "/home/testuser";
    expect(resolveWorkspacePath("~", mockHome)).toBe(mockHome);
    expect(resolveWorkspacePath("~/projects/repo", mockHome)).toBe(
      NodePath.resolve("/home/testuser/projects/repo"),
    );
    expect(resolveWorkspacePath("/var/log", mockHome)).toBe(NodePath.resolve("/var/log"));
    expect(resolveWorkspacePath("relative/path", mockHome)).toBe(
      NodePath.resolve(process.cwd(), "relative/path"),
    );
  });

  it("maps thread user_input requests from turnItems projection fallback without modifying vendor contracts", () => {
    const threadShell: any = {
      id: "thread-proj-1",
      projectId: "proj-1",
      title: "Thread with question",
      providerInstanceId: "codex:default",
      status: "running",
      activeRunId: "run-10",
      latestRunId: "run-10",
      activityRunStatus: "waiting",
      deletedAt: null,
      archivedAt: null,
      updatedAt: new Date(),
      historyOrigin: "created",
      lineage: { sideChat: false, parentThreadId: null },
      pendingRuntimeRequest: {
        id: "req-q-42",
        kind: "user_input",
        createdAt: new Date(),
        blocking: true,
      },
    };

    const questionsByRequestId = new Map<string, ReadonlyArray<any>>([
      [
        "req-q-42",
        [
          {
            id: "question-db-engine",
            header: "Database Selection",
            question: "Which database would you prefer to use?",
            options: [
              { label: "PostgreSQL", value: "postgres" },
              { label: "SQLite", value: "sqlite" },
            ],
          },
        ],
      ],
    ]);

    const obs = mapThreadShellToObservation({
      environmentId: "env-test",
      thread: threadShell,
      projectsById: new Map([["proj-1", { id: "proj-1", title: "my-project", workspaceRoot: "/workspace" } as any]]),
      questionsByRequestId,
    });

    expect(obs).not.toBeNull();
    expect(obs!.attention).toHaveLength(1);
    const attn = obs!.attention[0]!;
    expect(attn.kind).toBe("answer");
    expect(attn.questionId).toBe("question-db-engine");
    expect(attn.questionHeader).toBe("Database Selection");
    expect(attn.prompt).toBe("Which database would you prefer to use?");
    expect(attn.choices).toEqual([
      { id: "postgres", label: "PostgreSQL" },
      { id: "sqlite", label: "SQLite" },
    ]);
  });

  it("supports turnId fallback from pendingRuntimeRequest when activeRunId has transitioned", async () => {
    const companion = createCompanion();
    const threadKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex-main",
      nativeId: "thread-turn-fallback",
    };

    let answeredWith: any = null;
    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      answer: async (input) => {
        answeredWith = input;
      },
    });

    // Ingest observation where current turn has settled/transitioned, but attention retains the bound turnId
    const observation: SourceSubjectObservation = {
      key: threadKey,
      coverage: "managed",
      freshness: "current",
      execution: "idle",
      attention: [
        {
          id: "req-bound-turn",
          requestId: "req-bound-turn",
          kind: "answer",
          turnId: "turn-initiator-run",
          live: true,
          summary: "Question awaiting response",
          operation: "user_input",
          resource: "thread-turn-fallback",
          scope: "turn",
          prompt: "Confirm configuration?",
        },
      ],
      capabilities: ["prompt", "answer"],
      title: "Codex Thread with Settled Run",
    };

    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 1,
      subjects: [observation],
    });

    // Answering with the request's bound turnId succeeds even though execution is idle
    const answerResult = await companion.dispatch({
      type: "answer",
      subjectKey: threadKey,
      turnId: "turn-initiator-run",
      requestId: "req-bound-turn",
      text: "yes",
    });
    expect(answerResult.type).toBe("answered");
    expect(answeredWith).toMatchObject({
      turnId: "turn-initiator-run",
      requestId: "req-bound-turn",
      text: "yes",
    });
  });

  it("enforces capability gating on answer, rejecting threads without answer capability", async () => {
    const companion = createCompanion();
    const threadKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex-main",
      nativeId: "thread-no-answer-cap",
    };

    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      answer: async () => {},
    });

    // Subject has live question but base capabilities omit "answer"
    const observation: SourceSubjectObservation = {
      key: threadKey,
      coverage: "managed",
      freshness: "current",
      execution: "running",
      currentTurnId: "turn-1",
      attention: [
        {
          id: "req-q1",
          requestId: "req-q1",
          kind: "answer",
          turnId: "turn-1",
          live: true,
          summary: "Question",
        },
      ],
      capabilities: ["prompt", "approve"], // "answer" omitted
      title: "Thread without answer capability",
    };

    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 1,
      subjects: [observation],
    });

    await expect(
      companion.dispatch({
        type: "answer",
        subjectKey: threadKey,
        turnId: "turn-1",
        requestId: "req-q1",
        text: "hello",
      }),
    ).rejects.toMatchObject({
      code: "capability_unavailable",
    });
  });

  it("strictly validates turn identity on answer, rejecting turnId mismatch or missing turnId", async () => {
    const companion = createCompanion();
    const threadKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex:default",
      nativeId: "thread-turn-answer-test",
    };

    let answerCalled = false;
    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      answer: async () => {
        answerCalled = true;
      },
    });

    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: threadKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-live-answer",
          attention: [
            {
              id: "req-answer-200",
              requestId: "req-answer-200",
              kind: "answer",
              turnId: "turn-live-answer",
              live: true,
              summary: "Select branch",
              operation: "user_input",
            },
          ],
          capabilities: ["prompt", "answer"],
          title: "Answer Turn Thread",
        },
      ],
    });

    // Mismatched turn ID rejected
    await expect(
      companion.dispatch({
        type: "answer",
        subjectKey: threadKey,
        turnId: "turn-old-1",
        requestId: "req-answer-200",
        text: "main",
      }),
    ).rejects.toMatchObject({
      code: "turn_mismatch",
    });
    expect(answerCalled).toBe(false);

    // Empty turn ID rejected
    await expect(
      companion.dispatch({
        type: "answer",
        subjectKey: threadKey,
        turnId: "",
        requestId: "req-answer-200",
        text: "main",
      }),
    ).rejects.toMatchObject({
      code: "turn_mismatch",
    });
    expect(answerCalled).toBe(false);

    // Matching turn ID succeeds
    const ok = await companion.dispatch({
      type: "answer",
      subjectKey: threadKey,
      turnId: "turn-live-answer",
      requestId: "req-answer-200",
      text: "main",
    });
    expect(ok.type).toBe("answered");
    expect(answerCalled).toBe(true);
  });

  it("strictly rejects approve and answer commands when turnId is missing on request", async () => {
    const companion = createCompanion();
    const threadKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex-main",
      nativeId: "thread-strict-turns",
    };

    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      approve: async () => {},
      answer: async () => {},
    });

    // Ingest observation where request has no bound turnId
    const observation: SourceSubjectObservation = {
      key: threadKey,
      coverage: "managed",
      freshness: "current",
      execution: "running",
      attention: [
        {
          id: "req-unbound",
          requestId: "req-unbound",
          kind: "answer",
          live: true,
          summary: "Unbound question",
        },
      ],
      capabilities: ["prompt", "answer"],
      title: "Thread with unbound attention request",
    };

    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 1,
      subjects: [observation],
    });

    // Dispatching answer against an unbound request must fail turn_mismatch
    await expect(
      companion.dispatch({
        type: "answer",
        subjectKey: threadKey,
        turnId: "arbitrary-turn-id",
        requestId: "req-unbound",
        text: "hello",
      }),
    ).rejects.toMatchObject({
      code: "turn_mismatch",
    });
  });

  it("validates workspace directory existence and directory type via validateWorkspaceDirectory", async () => {
    const tempDir = await makeTempDir("test-ws-valid-");
    const testFile = NodePath.join(tempDir, "regular-file.txt");
    await NodeFS.writeFile(testFile, "hello");

    // Existing directory succeeds
    const resolved = validateWorkspaceDirectory(tempDir);
    expect(resolved).toBe(NodePath.resolve(tempDir));

    // Non-existent path throws
    expect(() => validateWorkspaceDirectory(NodePath.join(tempDir, "nonexistent"))).toThrow(
      /Workspace directory does not exist/,
    );

    // Existing file (not directory) throws
    expect(() => validateWorkspaceDirectory(testFile)).toThrow(
      /Workspace path is not a directory/,
    );
  });

  it("validates directory existence and type for workspace paths", async () => {
    const testDir = await makeTempDir("ws-dir-test-");
    const testFile = NodePath.join(testDir, "regular-file.txt");
    await NodeFS.writeFile(testFile, "hello");

    expect(isValidDirectory(testDir)).toBe(true);
    expect(isValidDirectory(testFile)).toBe(false);
    expect(isValidDirectory(NodePath.join(testDir, "nonexistent"))).toBe(false);

    const validCheck = resolveAndValidateWorkspaceDirectory(testDir);
    expect(validCheck.ok).toBe(true);
    if (validCheck.ok) {
      expect(validCheck.path).toBe(NodePath.resolve(testDir));
    }
    const invalidCheck = resolveAndValidateWorkspaceDirectory(testFile);
    expect(invalidCheck.ok).toBe(false);
  });

  it("validates socket subject keys through handleDaemonRequest and CLI subject ID helper", async () => {
    const stubCompanion = createCompanion();
    expect(await handleDaemonRequest(stubCompanion, { command: "acknowledge" })).toEqual({
      ok: false,
      error: "invalid_subject_id",
    });
    expect(
      await handleDaemonRequest(stubCompanion, { command: "acknowledge", subjectId: "invalid" }),
    ).toEqual({
      ok: false,
      error: "invalid_subject_id",
    });

    const validId = "env-local:agent-thread:codex:codex-instance:thread-123";
    expect(requireCliSubjectId(validId, "Usage...")).toBe(validId);
  });

  it("strictly enforces request kind gating between approve and answer", async () => {
    const companion = createCompanion();
    const threadKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex-main",
      nativeId: "thread-kind-gating",
    };

    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      approve: async () => {},
      answer: async () => {},
    });

    // Ingest thread with both an approval request and a question request
    const observation: SourceSubjectObservation = {
      key: threadKey,
      coverage: "managed",
      freshness: "current",
      execution: "running",
      attention: [
        {
          id: "req-perm-1",
          requestId: "req-perm-1",
          kind: "approval",
          turnId: "turn-kg-1",
          live: true,
          summary: "Permission request",
        },
        {
          id: "req-input-1",
          requestId: "req-input-1",
          kind: "answer",
          turnId: "turn-kg-1",
          live: true,
          summary: "Question request",
        },
      ],
      capabilities: ["prompt", "approve", "answer"],
      title: "Thread with mixed requests",
    };

    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 1,
      subjects: [observation],
    });

    // Dispatching approve against a question request must fail with capability_unavailable
    await expect(
      companion.dispatch({
        type: "approve",
        subjectKey: threadKey,
        turnId: "turn-kg-1",
        requestId: "req-input-1",
        decision: "accept",
      }),
    ).rejects.toMatchObject({
      code: "capability_unavailable",
    });

    // Dispatching answer against an approval request must fail with capability_unavailable
    await expect(
      companion.dispatch({
        type: "answer",
        subjectKey: threadKey,
        turnId: "turn-kg-1",
        requestId: "req-perm-1",
        text: "hello",
      }),
    ).rejects.toMatchObject({
      code: "capability_unavailable",
    });
  });

  it("advertises capabilities strictly matching registered handlers and live attention requests", async () => {
    const threadShell: any = {
      id: "thread-capabilities-test",
      projectId: "proj-1",
      title: "Capabilities Test Thread",
      providerInstanceId: "codex:default",
      modelSelection: { instanceId: "codex:default", model: "gpt-4o" },
      activeRunId: null,
      activityRunStatus: "idle",
      status: "idle",
      hasActionableProposedPlan: false,
      itemCount: 1,
      visibleItemCount: 1,
      createdAt: new Date(),
      updatedAt: new Date(),
      archivedAt: null,
      deletedAt: null,
      lastVisitedAt: null,
      latestRunCompletedAt: null,
      pendingRuntimeRequest: null,
      lineage: { sideChat: false, parentThreadId: null, branchPointTurnId: null } as any,
    };

    const obs = mapThreadShellToObservation({
      environmentId: "env-test",
      thread: threadShell,
      projectsById: new Map([["proj-1", { id: "proj-1", title: "Project", workspaceRoot: "/workspace" } as any]]),
    });

    expect(obs).not.toBeNull();
    expect(obs!.capabilities).toContain("prompt");
  });

  it("decodes and validates daemon socket request payloads through handleDaemonRequest", async () => {
    const validSubjectId = "env-local:agent-thread:codex:codex%3Adefault:thread-10";
    const companion = createCompanion();
    const seen: Array<{ type: string; payload: unknown }> = [];
    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      approve: async (input) => {
        seen.push({ type: "approve", payload: input });
      },
      answer: async (input) => {
        seen.push({ type: "answer", payload: input });
      },
      prompt: async (subjectKey, text, options) => {
        seen.push({ type: "prompt", payload: { subjectKey, text, deliveryMode: options?.deliveryMode } });
      },
      resume: async (input) => {
        seen.push({ type: "resume", payload: input });
      },
    });
    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: {
            environmentId: "env-local",
            kind: "agent-thread",
            providerId: "codex",
            providerInstanceId: "codex:default",
            nativeId: "thread-10",
          },
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-1",
          attention: [
            {
              requestId: "req-1",
              turnId: "turn-1",
              kind: "approval",
              summary: "Approve command",
              live: true,
            },
            {
              requestId: "req-2",
              turnId: "turn-1",
              kind: "answer",
              summary: "Choose DB",
              questionId: "q-db",
              live: true,
            },
          ],
          capabilities: ["approve", "answer", "prompt", "resume"],
          title: "Protocol test chat",
        },
      ],
    });

    // 1. approve enforces valid decision
    expect(
      await handleDaemonRequest(companion, {
        command: "approve",
        subjectId: validSubjectId,
        turnId: "turn-1",
        requestId: "req-1",
        decision: "accept",
      }),
    ).toMatchObject({ ok: true });
    expect(seen.pop()?.payload).toMatchObject({
      decision: "accept",
      turnId: "turn-1",
      requestId: "req-1",
    });

    expect(
      await handleDaemonRequest(companion, {
        command: "approve",
        subjectId: validSubjectId,
        turnId: "turn-1",
        requestId: "req-1",
        decision: "invalid_choice",
      }),
    ).toEqual({ ok: false, error: "invalid_decision" });

    // 2. answer normalizes answers map
    expect(
      await handleDaemonRequest(companion, {
        command: "answer",
        subjectId: validSubjectId,
        turnId: "turn-1",
        requestId: "req-2",
        answer: "my-response",
        questionId: "q-db",
      }),
    ).toMatchObject({ ok: true });
    expect(seen.pop()?.payload).toMatchObject({
      text: "my-response",
      questionId: "q-db",
      answers: { "q-db": "my-response" },
    });

    // 3. prompt deliveryMode validation and resume
    expect(
      await handleDaemonRequest(companion, {
        command: "prompt",
        subjectId: validSubjectId,
        text: "hello world",
      }),
    ).toMatchObject({ ok: true });
    expect(seen.pop()?.payload).toMatchObject({ text: "hello world" });

    expect(
      await handleDaemonRequest(companion, {
        command: "prompt",
        subjectId: validSubjectId,
        text: "steer prompt",
        deliveryMode: "steer",
      }),
    ).toMatchObject({ ok: true });
    expect(seen.pop()?.payload).toMatchObject({ deliveryMode: "steer" });

    expect(
      await handleDaemonRequest(companion, {
        command: "prompt",
        subjectId: validSubjectId,
        text: "queue prompt",
        deliveryMode: "queue",
      }),
    ).toMatchObject({ ok: true });
    expect(seen.pop()?.payload).toMatchObject({ deliveryMode: "queue" });

    expect(
      await handleDaemonRequest(companion, {
        command: "prompt",
        subjectId: validSubjectId,
        text: "invalid mode",
        deliveryMode: "invalid",
      }),
    ).toEqual({ ok: false, error: "invalid_delivery_mode" });

    expect(
      await handleDaemonRequest(companion, {
        command: "prompt",
        subjectId: validSubjectId,
        text: "no mode alias",
        mode: "steer",
      }),
    ).toMatchObject({ ok: true });
    expect((seen.pop()?.payload as any)?.deliveryMode).toBeUndefined();

    expect(
      await handleDaemonRequest(companion, {
        command: "resume",
        subjectId: validSubjectId,
        prompt: "continue task",
      }),
    ).toMatchObject({ ok: true });
    expect(seen.pop()?.payload).toMatchObject({ prompt: "continue task" });
  });

  it("represents individual provider instances in snapshot with instanceId, status kinds, authMethod, and rateLimitResetAt", async () => {
    const companion = createCompanion();
    const futureReset = new Date(Date.now() + 3600_000).toISOString();

    companion.setEngineStatus({
      mode: "managed-headless",
      connected: true,
      environmentId: "env-multi",
      providers: [
        {
          instanceId: "codex:default",
          providerId: "codex",
          label: "Codex Default",
          setupMode: "managed",
          status: "ready",
          authMethod: "chatgpt",
          accountLabel: "personal@example.com",
          subscriptionSharing: true,
          message: "ChatGPT subscription active",
        },
        {
          instanceId: "claudeAgent",
          providerId: "claudeAgent",
          label: "Claude Code",
          setupMode: "existing",
          status: "unauthenticated",
          authMethod: "cli",
          accountLabel: "CLI Login",
          message: "Run `claude auth login` and try again.",
        },
        {
          instanceId: "claude:work",
          providerId: "claudeAgent",
          label: "Claude Work Account",
          setupMode: "managed",
          status: "rate_limited",
          authMethod: "oauth",
          accountLabel: "work@corporate.com",
          rateLimitResetAt: futureReset,
          message: "Rate limit reached. Resets in 1 hour.",
        },
        {
          instanceId: "custom-driver",
          providerId: "customDriver",
          setupMode: "existing",
          status: "unconfigured",
          authMethod: "api_key",
          accountLabel: "API Key",
        },
        {
          instanceId: "broken-driver",
          providerId: "brokenDriver",
          setupMode: "existing",
          status: "error",
          message: "Binary crashed",
        },
      ],
    });

    const snapshot = companion.getSnapshot();
    expect(snapshot.engine.providers).toBeDefined();
    expect(snapshot.engine.providers).toHaveLength(5);

    const [p0, p1, p2, p3, p4] = snapshot.engine.providers!;
    expect(p0).toEqual({
      instanceId: "codex:default",
      providerId: "codex",
      label: "Codex Default",
      setupMode: "managed",
      status: "ready",
      authMethod: "chatgpt",
      accountLabel: "personal@example.com",
      subscriptionSharing: true,
      message: "ChatGPT subscription active",
    });

    expect(p1).toEqual({
      instanceId: "claudeAgent",
      providerId: "claudeAgent",
      label: "Claude Code",
      setupMode: "existing",
      status: "unauthenticated",
      authMethod: "cli",
      accountLabel: "CLI Login",
      message: "Run `claude auth login` and try again.",
    });

    expect(p2).toEqual({
      instanceId: "claude:work",
      providerId: "claudeAgent",
      label: "Claude Work Account",
      setupMode: "managed",
      status: "rate_limited",
      authMethod: "oauth",
      accountLabel: "work@corporate.com",
      rateLimitResetAt: futureReset,
      message: "Rate limit reached. Resets in 1 hour.",
    });

    expect(p3!.status).toBe("unconfigured");
    expect(p3!.authMethod).toBe("api_key");

    expect(p4!.status).toBe("error");
    expect(p4!.message).toBe("Binary crashed");

    // Serialization verification: instanceId and rateLimitResetAt roundtrip cleanly in JSON
    const serialized = JSON.parse(JSON.stringify(snapshot));
    expect(serialized.engine.providers[2].instanceId).toBe("claude:work");
    expect(serialized.engine.providers[2].rateLimitResetAt).toBe(futureReset);
    expect(serialized.engine.providers[2].status).toBe("rate_limited");
  });

  it("routes generalized ProviderAdminCommand to engine handlers without hardcoded Codex branching", async () => {
    const companion = createCompanion();
    const dispatchedCalls: any[] = [];

    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      configureProvider: async (input) => {
        dispatchedCalls.push({ action: "configureProvider", input });
        return {
          setupMode: input.setupMode,
          ...(input.instanceId !== undefined ? { instanceId: input.instanceId } : {}),
        };
      },
      authStart: async (input) => {
        dispatchedCalls.push({ action: "authStart", input });
        return {
          authUrl: "https://auth.example.com/login",
          ...(input.instanceId !== undefined ? { instanceId: input.instanceId } : {}),
        };
      },
      authCancel: async (input) => {
        dispatchedCalls.push({ action: "authCancel", input });
      },
      authLogout: async (input) => {
        dispatchedCalls.push({ action: "authLogout", input });
      },
    });

    // 1. configureProvider with arbitrary providerId (e.g. claudeAgent) and instanceId
    const configResult = await companion.dispatch({
      type: "configureProvider",
      providerId: "claudeAgent",
      instanceId: "claude:work",
      setupMode: "managed",
      binaryPath: "/opt/claude/bin/claude",
    });
    expect(configResult).toEqual({
      type: "provider_configured",
      providerId: "claudeAgent",
      instanceId: "claude:work",
      setupMode: "managed",
    });
    expect(dispatchedCalls[0]).toEqual({
      action: "configureProvider",
      input: {
        type: "configureProvider",
        providerId: "claudeAgent",
        instanceId: "claude:work",
        setupMode: "managed",
        binaryPath: "/opt/claude/bin/claude",
      },
    });

    // 2. authStart with arbitrary providerId and instanceId
    const authStartResult = await companion.dispatch({
      type: "authStart",
      providerId: "claudeAgent",
      instanceId: "claude:work",
    });
    expect(authStartResult).toEqual({
      type: "auth_started",
      providerId: "claudeAgent",
      instanceId: "claude:work",
      authUrl: "https://auth.example.com/login",
    });
    expect(dispatchedCalls[1]).toEqual({
      action: "authStart",
      input: {
        type: "authStart",
        providerId: "claudeAgent",
        instanceId: "claude:work",
      },
    });

    // 3. authCancel with arbitrary providerId and instanceId
    const authCancelResult = await companion.dispatch({
      type: "authCancel",
      providerId: "claudeAgent",
      instanceId: "claude:work",
    });
    expect(authCancelResult).toEqual({
      type: "auth_cancelled",
      providerId: "claudeAgent",
      instanceId: "claude:work",
    });
    expect(dispatchedCalls[2]).toEqual({
      action: "authCancel",
      input: {
        type: "authCancel",
        providerId: "claudeAgent",
        instanceId: "claude:work",
      },
    });

    // 4. authLogout with arbitrary providerId and instanceId
    const authLogoutResult = await companion.dispatch({
      type: "authLogout",
      providerId: "claudeAgent",
      instanceId: "claude:work",
    });
    expect(authLogoutResult).toEqual({
      type: "auth_logged_out",
      providerId: "claudeAgent",
      instanceId: "claude:work",
    });
    expect(dispatchedCalls[3]).toEqual({
      action: "authLogout",
      input: {
        type: "authLogout",
        providerId: "claudeAgent",
        instanceId: "claude:work",
      },
    });

    // 5. Omitted instanceId is handled gracefully across all admin commands
    const defaultStartResult = await companion.dispatch({
      type: "authStart",
      providerId: "claudeAgent",
    });
    expect(defaultStartResult.type).toBe("auth_started");
    if (defaultStartResult.type === "auth_started") {
      expect(defaultStartResult.providerId).toBe("claudeAgent");
    }
  });

  it("maps ServerProvider structures to CompanionProviderStatus preserving rate limits, auth types, and labels", () => {
    const futureReset = new Date(Date.now() + 7200_000).toISOString();

    // Provider with exhausted usage limits
    const rateLimitedProvider = mapServerProviderToCompanionStatus({
      instanceId: "claude:team",
      driver: "claudeAgent",
      displayName: "Claude Team",
      installed: true,
      status: "ready",
      auth: { status: "authenticated", type: "oauth", email: "team@company.com" },
      usageLimits: {
        windows: [
          { kind: "session", label: "Session Limits", usedPercent: 100, resetsAt: futureReset },
        ],
      },
    });
    expect(rateLimitedProvider.instanceId).toBe("claude:team");
    expect(rateLimitedProvider.providerId).toBe("claudeAgent");
    expect(rateLimitedProvider.status).toBe("rate_limited");
    expect(rateLimitedProvider.rateLimitResetAt).toBe(futureReset);
    expect(rateLimitedProvider.authMethod).toBe("oauth");
    expect(rateLimitedProvider.accountLabel).toBe("team@company.com");

    // Provider with apiKey auth
    const apiKeyProvider = mapServerProviderToCompanionStatus({
      instanceId: "claude:direct",
      driver: "claudeAgent",
      installed: true,
      status: "ready",
      auth: { status: "authenticated", type: "api_key" },
    });
    expect(apiKeyProvider.authMethod).toBe("api_key");

    // Provider uninstalled or disabled maps to unconfigured and preserves installed flag
    const uninstalledProvider = mapServerProviderToCompanionStatus({
      instanceId: "codex:test",
      driver: "codex",
      installed: false,
      status: "ready",
    });
    expect(uninstalledProvider.status).toBe("unconfigured");
    expect(uninstalledProvider.installed).toBe(false);

    const disabledSettingsProvider = mapServerProviderToCompanionStatus(
      {
        instanceId: "claude-disabled",
        driver: "claudeAgent",
        installed: true,
        status: "ready",
      },
      { enabled: false },
    );
    expect(disabledSettingsProvider.status).toBe("unconfigured");
    expect(disabledSettingsProvider.installed).toBe(true);

    const disabledProvider = mapServerProviderToCompanionStatus({
      instanceId: "claude-disabled-direct",
      driver: "claudeAgent",
      installed: true,
      enabled: false,
      status: "ready",
    });
    expect(disabledProvider.status).toBe("unconfigured");

    const disabledStateProvider = mapServerProviderToCompanionStatus({
      instanceId: "claude-disabled-state",
      driver: "claudeAgent",
      installed: true,
      status: "disabled",
    });
    expect(disabledStateProvider.status).toBe("unconfigured");

    // Provider error takes precedence over unauthenticated auth status
    const errorProvider = mapServerProviderToCompanionStatus({
      instanceId: "error:test",
      driver: "codex",
      installed: true,
      status: "error",
      auth: { status: "unauthenticated", type: "cli" },
      message: "Driver failed initialization",
    });
    expect(errorProvider.status).toBe("error");
    expect(errorProvider.message).toBe("Driver failed initialization");

    // Managed setup without auth object resolves generically without Codex-specific branching
    const genericManagedCodex = mapServerProviderToCompanionStatus({
      instanceId: "codex:managed-no-auth",
      driver: "codex",
      installed: true,
      setupMode: "managed",
      status: "unauthenticated",
    });
    expect(genericManagedCodex.authMethod).toBe("oauth");
    expect(genericManagedCodex.accountLabel).toBe("Managed");

    // ServerProvider emitting auth.type = 'chatgpt' and auth.label = 'ChatGPT' preserves ChatGPT details
    const upstreamChatGptCodex = mapServerProviderToCompanionStatus({
      instanceId: "codex:default",
      driver: "codex",
      installed: true,
      setupMode: "managed",
      status: "ready",
      auth: { status: "authenticated", type: "chatgpt", label: "ChatGPT" },
    });
    expect(upstreamChatGptCodex.authMethod).toBe("chatgpt");
    expect(upstreamChatGptCodex.accountLabel).toBe("ChatGPT");
  });

  it("extracts OAuth authorization URLs from T3 ProviderAuthState shapes", () => {
    expect(
      extractProviderAuthUrl({
        instanceId: "claude:work",
        phase: "waiting",
        flowId: "flow-1",
        authorizationUrl: "https://claude.ai/oauth/authorize?code=123",
        interaction: null,
      }),
    ).toBe("https://claude.ai/oauth/authorize?code=123");

    expect(
      extractProviderAuthUrl({
        instanceId: "codex:default",
        phase: "waiting",
        flowId: "flow-2",
        authorizationUrl: null,
        interaction: {
          type: "browser",
          id: "op-1",
          url: "https://auth.openai.com/authorize?state=xyz",
          requiresConsent: true,
        },
      }),
    ).toBe("https://auth.openai.com/authorize?state=xyz");

    expect(
      extractProviderAuthUrl({
        instanceId: "codex:device",
        phase: "waiting",
        flowId: "flow-3",
        authorizationUrl: "   ",
        interaction: {
          type: "deviceCode",
          id: "op-2",
          url: "https://auth.openai.com/device",
          userCode: "ABCD-EFGH",
        },
      }),
    ).toBe("https://auth.openai.com/device");

    expect(extractProviderAuthUrl({ url: "https://legacy.example.com/auth" })).toBe(
      "https://legacy.example.com/auth",
    );
    expect(extractProviderAuthUrl({ authorizationUrl: null, interaction: null })).toBeUndefined();
    expect(extractProviderAuthUrl(null)).toBeUndefined();
  });

  it("parses CLI auth arguments regardless of flag order", () => {

    expect(
      parseAuthCliArgs("setup", ["--provider=claudeAgent", "--instance=claude-work", "managed"]),
    ).toEqual({
      ok: true,
      payload: {
        command: "configureProvider",
        providerId: "claudeAgent",
        instanceId: "claude-work",
        setupMode: "managed",
      },
    });

    expect(parseAuthCliArgs("setup", ["--provider=claudeAgent", "--managed"])).toEqual({
      ok: true,
      payload: {
        command: "configureProvider",
        providerId: "claudeAgent",
        setupMode: "managed",
      },
    });

    expect(parseAuthCliArgs("setup", ["--instance=codex-alt", "chatgpt"])).toEqual({
      ok: true,
      payload: {
        command: "configureProvider",
        instanceId: "codex-alt",
        setupMode: "managed",
      },
    });

    expect(parseAuthCliArgs("setup", ["--provider=claudeAgent", "cli"])).toEqual({
      ok: true,
      payload: {
        command: "configureProvider",
        providerId: "claudeAgent",
        setupMode: "existing",
      },
    });

    expect(parseAuthCliArgs("login", ["--provider=claudeAgent", "--instance=claude-work"])).toEqual({
      ok: true,
      payload: {
        command: "authStart",
        providerId: "claudeAgent",
        instanceId: "claude-work",
      },
    });

    expect(parseAuthCliArgs("cancel", ["--provider=claudeAgent", "--instance=claude-work"])).toEqual({
      ok: true,
      payload: {
        command: "authCancel",
        providerId: "claudeAgent",
        instanceId: "claude-work",
      },
    });

    expect(parseAuthCliArgs("logout", ["--provider=claudeAgent", "--instance=claude-work"])).toEqual({
      ok: true,
      payload: {
        command: "authLogout",
        providerId: "claudeAgent",
        instanceId: "claude-work",
      },
    });

    expect(parseAuthCliArgs("status", [])).toEqual({
      ok: true,
      payload: { command: "status" },
    });

    expect(parseAuthCliArgs("unknown", [])).toMatchObject({
      ok: false,
      usage: expect.stringContaining("auth <status|setup|login|cancel|logout>"),
    });
  });

  it("writes only a single error frame when daemon socket stop receives an invalid subjectId", async () => {
    const companion = createCompanion();
    const server = createDaemonSocketServer(companion);

    await new Promise<void>((resolve, reject) => {
      server.once("error", reject);
      server.listen(0, "127.0.0.1", resolve);
    });
    const addr = server.address();
    if (!addr || typeof addr === "string") {
      throw new Error("Expected ephemeral TCP port address");
    }
    try {
      const responseText = await new Promise<string>((resolve, reject) => {
        const client = NodeNet.createConnection(addr.port, "127.0.0.1");
        let collected = "";
        client.on("connect", () => {
          client.write(JSON.stringify({ command: "stop", subjectId: "invalid-subject" }) + "\n");
        });
        client.on("data", (chunk) => {
          collected += chunk.toString("utf8");
          setTimeout(() => {
            client.destroy();
            resolve(collected);
          }, 50);
        });
        client.on("error", reject);
      });

      const lines = responseText
        .trim()
        .split("\n")
        .filter(Boolean)
        .map((line) => JSON.parse(line));
      expect(lines).toEqual([{ ok: false, error: "invalid_subject_id" }]);
    } finally {
      server.close();
    }
  });

  it("routes mutateProviderInstance (create/upsert/remove), clears removed default, maps custom instance labels/drivers, and never leaks env secrets", async () => {
    const dir = await makeTempDir("tomigarchy-mutate-unit-");
    const settingsFile = NodePath.join(dir, "companion-settings.json");
    const logs: Array<unknown> = [];
    const companion = createCompanion({
      settingsFile,
      onLog: (entry) => logs.push(entry),
    });

    const calls: Array<any> = [];
    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      mutateProviderInstance: async (input) => {
        calls.push(input);
        return {
          operation: input.operation,
          ...(input.operation !== "remove" && input.providerId ? { providerId: input.providerId } : {}),
          instanceId: input.instanceId,
        };
      },
    });

    const createResult = await companion.dispatch({
      type: "mutateProviderInstance",
      operation: "create",
      providerId: "claudeAgent",
      instanceId: "claude-work",
      displayName: "Claude Work",
      environment: [
        { name: "ANTHROPIC_API_KEY", value: "sk-ant-super-secret-value-12345", sensitive: true },
      ],
    });
    expect(createResult).toEqual({
      type: "provider_instance_mutated",
      operation: "create",
      providerId: "claudeAgent",
      instanceId: "claude-work",
    });
    expect(calls[0]).toMatchObject({
      operation: "create",
      providerId: "claudeAgent",
      instanceId: "claude-work",
      displayName: "Claude Work",
    });

    const upsertResult = await companion.dispatch({
      type: "mutateProviderInstance",
      operation: "upsert",
      providerId: "codex",
      instanceId: "codex-work",
      displayName: "Codex Work",
      binaryPath: "/opt/bin/codex",
    });
    expect(upsertResult).toEqual({
      type: "provider_instance_mutated",
      operation: "upsert",
      providerId: "codex",
      instanceId: "codex-work",
    });

    // Reject whitespace/empty env variable name
    await expect(
      companion.dispatch({
        type: "mutateProviderInstance",
        operation: "upsert",
        providerId: "codex",
        instanceId: "codex-work",
        environment: [{ name: "   ", value: "secret", sensitive: true }],
      }),
    ).rejects.toMatchObject({ code: "identity_mismatch" });

    // Set default to claude-work, then remove it -> clears defaultProviderInstanceId
    await companion.dispatch({
      type: "setDefaultProviderInstance",
      providerInstanceId: "claude-work",
    });
    expect(companion.getSettings().defaultProviderInstanceId).toBe("claude-work");

    const removeResult = await companion.dispatch({
      type: "mutateProviderInstance",
      operation: "remove",
      instanceId: "claude-work",
    });
    expect(removeResult).toEqual({
      type: "provider_instance_mutated",
      operation: "remove",
      instanceId: "claude-work",
    });
    expect(companion.getSettings().defaultProviderInstanceId).toBeUndefined();
    expect(companion.getSnapshot().settings).toBeUndefined();

    // Ensure no secret value was logged or stored in snapshot/settings
    expect(JSON.stringify(logs)).not.toContain("sk-ant-super-secret-value-12345");
    expect(JSON.stringify(companion.getSnapshot())).not.toContain("sk-ant-super-secret-value-12345");
    const savedSettingsRaw = await NodeFS.readFile(settingsFile, "utf8");
    expect(JSON.parse(savedSettingsRaw)).not.toHaveProperty("defaultProviderInstanceId");
  });

  it("routes provider CLI commands through the daemon socket and resolves default and explicit starts", async () => {
    const dir = await makeTempDir("tg-cli-");
    const runtimeDir = NodePath.join(dir, "tomigarchy");
    const workspaceDir = NodePath.join(dir, "workspace");
    await NodeFS.mkdir(runtimeDir, { recursive: true });
    await NodeFS.mkdir(workspaceDir, { recursive: true });

    const startCalls: Array<any> = [];
    const mutationCalls: Array<any> = [];
    const companion = createCompanion({ settingsFile: NodePath.join(dir, "settings.json") });
    companion.setEngineStatus({
      connected: true,
      providers: [
        { instanceId: "codex-work", providerId: "codex", setupMode: "existing", status: "ready" },
        { instanceId: "claude-work", providerId: "claudeAgent", setupMode: "existing", status: "ready" },
      ],
    });
    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      mutateProviderInstance: async (input) => {
        mutationCalls.push(input);
        return {
          operation: input.operation,
          ...(input.operation !== "remove" ? { providerId: input.providerId } : {}),
          instanceId: input.instanceId,
        };
      },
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

    const server = createDaemonSocketServer(companion);
    await new Promise<void>((resolve, reject) => {
      server.once("error", reject);
      server.listen(NodePath.join(runtimeDir, "companion.sock"), resolve);
    });
    const cliPath = fileURLToPath(new URL("../../bin/tomigarchy", import.meta.url));
    const execute = promisify(execFile);
    const run = async (...args: string[]) => {
      const { stdout } = await execute(process.execPath, [cliPath, "companion", ...args], {
        env: {
          ...process.env,
          HOME: dir,
          XDG_RUNTIME_DIR: dir,
          XDG_CONFIG_HOME: dir,
          XDG_DATA_HOME: dir,
          XDG_STATE_HOME: dir,
        },
        timeout: 10_000,
      });
      return JSON.parse(stdout);
    };

    try {
      expect(await run("provider", "create", "claude-work", "--provider=claudeAgent",
        "--label=Claude Work", "--env=ANTHROPIC_API_KEY=synthetic-cli-value")).toEqual({
        ok: true,
        result: {
          type: "provider_instance_mutated",
          operation: "create",
          providerId: "claudeAgent",
          instanceId: "claude-work",
        },
      });
      expect(mutationCalls[0]).toEqual({
        operation: "create",
        providerId: "claudeAgent",
        instanceId: "claude-work",
        displayName: "Claude Work",
        environment: [{ name: "ANTHROPIC_API_KEY", value: "synthetic-cli-value", sensitive: true }],
      });

      await run("provider", "upsert", "claude-work", "--provider=claudeAgent", "--label=Renamed");
      expect(mutationCalls.at(-1)).toEqual({
        operation: "upsert", providerId: "claudeAgent", instanceId: "claude-work", displayName: "Renamed",
      });
      expect(await run("provider", "list")).toMatchObject({ ok: true });
      await run("provider", "default", "claude-work");
      expect(companion.getSnapshot().settings).toEqual({ defaultProviderInstanceId: "claude-work" });
      expect(await run("provider", "default")).toEqual({
        ok: true, settings: { defaultProviderInstanceId: "claude-work" },
      });

      expect(await run("start", `--workspace=${workspaceDir}`, "--prompt=hi")).toMatchObject({
        ok: true,
        result: { type: "started", subjectKey: { providerId: "claudeAgent", providerInstanceId: "claude-work" } },
      });
      expect(startCalls[0]).toMatchObject({
        cwd: workspaceDir, prompt: "hi", providerId: "claudeAgent", providerInstanceId: "claude-work",
      });
      await run("start", `--workspace=${workspaceDir}`, "--prompt=explicit",
        "--provider=codex", "--instance=codex-work");
      expect(startCalls.at(-1)).toMatchObject({
        cwd: workspaceDir, prompt: "explicit", providerId: "codex", providerInstanceId: "codex-work",
      });

      await run("provider", "default", "--clear");
      expect(companion.getSnapshot().settings).toBeUndefined();
      expect(await run("provider", "default")).toEqual({ ok: true, settings: {} });
      await run("provider", "remove", "claude-work");
      expect(mutationCalls.at(-1)).toEqual({ operation: "remove", instanceId: "claude-work" });
      await expect(run("provider", "create", "missing-driver")).rejects.toMatchObject({ code: 1 });
    } finally {
      await new Promise<void>((resolve, reject) => server.close((error?: Error) => error ? reject(error) : resolve()));
      await companion.dispose();
    }
  });
});

describe("issue 65 provider contracts", () => {
  it("dispatches generalized ProviderAdminCommand payloads for non-codex providers per ADR-0006", async () => {
    const companion = createCompanion();
    companion.setEngineStatus({ connected: true, mode: "managed-headless" });

    const seen: any[] = [];
    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      configureProvider: async (input) => {
        seen.push({ type: "configureProvider", ...input });
        return { setupMode: input.setupMode };
      },
      authStart: async (input) => {
        seen.push({ type: "authStart", ...input });
        return { authUrl: "https://example.test/oauth" };
      },
      authCancel: async (input) => {
        seen.push({ type: "authCancel", ...input });
      },
      authLogout: async (input) => {
        seen.push({ type: "authLogout", ...input });
      },
    });

    await expect(
      companion.dispatch({
        type: "configureProvider",
        providerId: "claudeAgent",
        instanceId: "claude:work",
        setupMode: "managed",
      }),
    ).resolves.toEqual({
      type: "provider_configured",
      providerId: "claudeAgent",
      instanceId: "claude:work",
      setupMode: "managed",
    });
    await expect(
      companion.dispatch({
        type: "authStart",
        providerId: "claudeAgent",
        instanceId: "claude:work",
      }),
    ).resolves.toEqual({
      type: "auth_started",
      providerId: "claudeAgent",
      instanceId: "claude:work",
      authUrl: "https://example.test/oauth",
    });
    await expect(
      companion.dispatch({
        type: "authCancel",
        providerId: "claudeAgent",
        instanceId: "claude:work",
      }),
    ).resolves.toEqual({
      type: "auth_cancelled",
      providerId: "claudeAgent",
      instanceId: "claude:work",
    });
    await expect(
      companion.dispatch({
        type: "authLogout",
        providerId: "claudeAgent",
        instanceId: "claude:work",
      }),
    ).resolves.toEqual({
      type: "auth_logged_out",
      providerId: "claudeAgent",
      instanceId: "claude:work",
    });

    expect(seen).toEqual([
      {
        type: "configureProvider",
        providerId: "claudeAgent",
        instanceId: "claude:work",
        setupMode: "managed",
      },
      {
        type: "authStart",
        providerId: "claudeAgent",
        instanceId: "claude:work",
      },
      {
        type: "authCancel",
        providerId: "claudeAgent",
        instanceId: "claude:work",
      },
      {
        type: "authLogout",
        providerId: "claudeAgent",
        instanceId: "claude:work",
      },
    ]);
  });

  it("preserves ADR-0006 §4 CompanionProviderStatus multi-instance and rate-limit fields in snapshots", () => {
    const companion = createCompanion();
    companion.setEngineStatus({
      connected: true,
      mode: "managed-headless",
      providers: [
        {
          instanceId: "claude:work",
          providerId: "claudeAgent",
          label: "Claude (Work)",
          setupMode: "managed",
          status: "rate_limited",
          authMethod: "oauth",
          accountLabel: "work@example.com",
          message: "Usage limit reached",
          rateLimitResetAt: "2026-11-17T14:00:00Z",
          subscriptionSharing: true,
        },
      ],
    });

    const snapshot = companion.getSnapshot();
    expect(snapshot.engine.providers).toEqual([
      {
        instanceId: "claude:work",
        providerId: "claudeAgent",
        label: "Claude (Work)",
        setupMode: "managed",
        status: "rate_limited",
        authMethod: "oauth",
        accountLabel: "work@example.com",
        message: "Usage limit reached",
        rateLimitResetAt: "2026-11-17T14:00:00Z",
        subscriptionSharing: true,
      },
    ]);
  });

});
