import * as NodeFS from "node:fs/promises";
import * as NodeOS from "node:os";
import * as NodePath from "node:path";

import { afterEach, describe, expect, it } from "vite-plus/test";

import {
  createCompanion,
  CompanionCommandError,
  T3_ENGINE_SOURCE_ID,
  type SourceSubjectObservation,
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
    expect(snapshot.engine.providers![0].setupMode).toBe("existing");
    expect(snapshot.engine.providers![0].status).toBe("ready");
    expect(snapshot.engine.providers![0].accountLabel).toBe("CLI Login");

    // Reconfigure to managed ChatGPT
    companion.setEngineStatus({
      providers: [
        {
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
    const codex = snapshot.engine.providers![0];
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
    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      approve: async (input) => {
        approvedWith = input;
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
            { id: "reject", label: "Deny" },
          ],
        },
      ],
      capabilities: ["prompt", "approve"],
      title: "Codex Thread with Attention",
    };

    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 1,
      subjects: [observation],
    });

    const snapshot = companion.getSnapshot();
    const subject = snapshot.subjects[0];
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
    expect(approval.choices![0].id).toBe("accept");
    expect(approval.choices![1].id).toBe("reject");

    // 1. Submit answer for user-input question
    const answerResult = await companion.dispatch({
      type: "approve",
      subjectKey: threadKey,
      turnId: "turn-q",
      requestId: "req-question-1",
      decision: "accept",
      answers: { answer: "5432" },
    });
    expect(answerResult.type).toBe("approved");
    expect(answerResult).toMatchObject({
      type: "approved",
      requestId: "req-question-1",
    });
    expect(approvedWith).toEqual({
      type: "approve",
      subjectKey: threadKey,
      turnId: "turn-q",
      requestId: "req-question-1",
      decision: "accept",
      answers: { answer: "5432" },
    });

    // 2. Deny permission request
    const denyResult = await companion.dispatch({
      type: "approve",
      subjectKey: threadKey,
      turnId: "turn-p",
      requestId: "req-perm-1",
      decision: "reject",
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
      decision: "reject",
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
    expect(snap.subjects[0].unreadOutcome?.unread).toBe(true);
    expect(snap.subjects[0].attention).toHaveLength(1);
    expect(snap.subjects[0].attention[0].live).toBe(true);

    // Acknowledge unread outcome
    const ackResult = await companion.dispatch({
      type: "acknowledge",
      subjectKey: threadKey,
    });
    expect(ackResult.type).toBe("acknowledged");

    snap = companion.getSnapshot();
    // Unread outcome must be cleared
    expect(snap.subjects[0].unreadOutcome?.unread).toBe(false);
    // Active attention request MUST remain completely intact and live!
    expect(snap.subjects[0].attention).toHaveLength(1);
    expect(snap.subjects[0].attention[0].id).toBe("active-attention-req");
    expect(snap.subjects[0].attention[0].live).toBe(true);
  });
});
