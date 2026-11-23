import * as NodeFS from "node:fs";
import * as NodePath from "node:path";
import { formatSubjectKey, sendSocketCommand } from "../companion/src/index.ts";
import type { CompanionSnapshot, SubjectKey, WatchedSubject } from "../companion/src/types.ts";

const socketPath = NodePath.join(process.env.XDG_RUNTIME_DIR || "", "tomigarchy", "companion.sock");
const workspaceDir =
  process.env.SANDBOX_WORKSPACE || NodePath.join(process.env.HOME || "", "workspace");

interface SocketResponse<T = unknown> {
  ok: boolean;
  result?: T;
  snapshot?: CompanionSnapshot;
  error?: string;
}

async function getSnapshot(): Promise<CompanionSnapshot> {
  const resp = (await sendSocketCommand(socketPath, {
    command: "getSnapshot",
  })) as SocketResponse<unknown>;
  if (!resp.ok || !resp.snapshot) {
    throw new Error(`getSnapshot failed: ${resp.error}`);
  }
  return resp.snapshot;
}

async function waitForSubject(
  nativeId: string,
  predicate: (subject: WatchedSubject) => boolean,
  label: string,
  timeoutMs = 15000,
): Promise<WatchedSubject> {
  const deadline = Date.now() + timeoutMs;
  let last: WatchedSubject | undefined;
  while (Date.now() < deadline) {
    const snap = await getSnapshot();
    last = snap.subjects.find((s) => s.key.nativeId === nativeId);
    if (last && predicate(last)) {
      return last;
    }
    await new Promise((r) => setTimeout(r, 150));
  }
  throw new Error(
    `Timed out waiting for "${label}" on thread ${nativeId}. Last state: ${JSON.stringify(last ?? null)}`,
  );
}

async function verifyFullStack() {
  // 1. Start a managed Codex thread backed by the unpatched vendor/t3code engine + fake codex shim
  const startResp = (await sendSocketCommand(socketPath, {
    command: "start",
    cwd: workspaceDir,
    prompt: "",
    title: "Verification Sandbox E2E Thread",
  })) as SocketResponse<{ subjectKey: SubjectKey }>;

  if (!startResp.ok || !startResp.result?.subjectKey) {
    throw new Error(`Failed to start managed thread: ${startResp.error}`);
  }
  const subjectKey = startResp.result.subjectKey;
  const subjectId = formatSubjectKey(subjectKey);
  const nativeId = subjectKey.nativeId;
  console.log(`  ✓ Started managed thread: ${subjectId}`);

  await waitForSubject(nativeId, (s) => s.execution === "idle", "initial idle projection");

  // 2. Normal prompt -> completed unread outcome
  const p1 = (await sendSocketCommand(socketPath, {
    command: "prompt",
    subjectId,
    text: "Hello Verification Sandbox",
  })) as SocketResponse<unknown>;
  if (!p1.ok) throw new Error(`Normal prompt failed: ${p1.error}`);

  await waitForSubject(
    nativeId,
    (s) => s.execution === "idle" && s.unreadOutcome?.result === "completed",
    "completed turn outcome",
  );
  console.log("  ✓ Normal prompt completed via fake codex shim through unpatched T3 engine");

  // 3. Approval prompt -> attention request -> approve -> completed
  const pApprove = (await sendSocketCommand(socketPath, {
    command: "prompt",
    subjectId,
    text: "[approve] Run sandbox verification command",
  })) as SocketResponse<unknown>;
  if (!pApprove.ok) throw new Error(`Approval prompt failed: ${pApprove.error}`);

  const awaitingApproval = await waitForSubject(
    nativeId,
    (s) => s.attention.some((a) => a.kind === "approval"),
    "approval attention request",
  );
  const approvalReq = awaitingApproval.attention.find((a) => a.kind === "approval")!;
  console.log(`  ✓ Approval attention projected (requestId=${approvalReq.requestId})`);

  const approveResp = (await sendSocketCommand(socketPath, {
    command: "approve",
    subjectId,
    turnId: approvalReq.turnId,
    requestId: approvalReq.requestId,
    decision: "accept",
  })) as SocketResponse<unknown>;
  if (!approveResp.ok) throw new Error(`Approve command failed: ${approveResp.error}`);

  await waitForSubject(
    nativeId,
    (s) => s.execution === "idle" && s.attention.length === 0,
    "approval resolved & turn completed",
  );
  console.log("  ✓ Approval resolved and turn completed");

  // 4. Question prompt -> attention request -> answer -> completed
  const pQuestion = (await sendSocketCommand(socketPath, {
    command: "prompt",
    subjectId,
    text: "[question] Choose sandbox port",
  })) as SocketResponse<unknown>;
  if (!pQuestion.ok) throw new Error(`Question prompt failed: ${pQuestion.error}`);

  const awaitingQuestion = await waitForSubject(
    nativeId,
    (s) => s.attention.some((a) => a.kind === "answer"),
    "question attention request",
  );
  const questionReq = awaitingQuestion.attention.find((a) => a.kind === "answer")!;
  console.log(`  ✓ Question attention projected (requestId=${questionReq.requestId})`);

  const answerResp = (await sendSocketCommand(socketPath, {
    command: "answer",
    subjectId,
    turnId: questionReq.turnId,
    requestId: questionReq.requestId,
    answer: "5432",
  })) as SocketResponse<unknown>;
  if (!answerResp.ok) throw new Error(`Answer command failed: ${answerResp.error}`);

  await waitForSubject(
    nativeId,
    (s) => s.execution === "idle" && s.attention.length === 0,
    "question resolved & turn completed",
  );
  console.log("  ✓ Question answered and turn completed");

  // 5. Slow turn -> running with stop capability -> steer -> stop -> interrupted
  const pSlow = (await sendSocketCommand(socketPath, {
    command: "prompt",
    subjectId,
    text: "[slow] Hold turn open for steer and stop",
  })) as SocketResponse<unknown>;
  if (!pSlow.ok) throw new Error(`Slow prompt failed: ${pSlow.error}`);

  await waitForSubject(
    nativeId,
    (s) => s.execution === "running" && s.capabilities.includes("stop"),
    "running state with stop capability",
  );
  console.log("  ✓ Slow turn is running and advertises 'stop' capability");

  const steerResp = (await sendSocketCommand(socketPath, {
    command: "prompt",
    subjectId,
    text: "Keep going while steered",
    deliveryMode: "steer",
  })) as SocketResponse<unknown>;
  if (!steerResp.ok) throw new Error(`Steer command failed: ${steerResp.error}`);
  console.log("  ✓ Mid-turn steer dispatched cleanly");

  const stopResp = (await sendSocketCommand(socketPath, {
    command: "stop",
    subjectId,
  })) as SocketResponse<unknown>;
  if (!stopResp.ok) throw new Error(`Stop command failed: ${stopResp.error}`);

  await waitForSubject(
    nativeId,
    (s) => s.execution === "idle" && s.unreadOutcome?.result === "interrupted",
    "interrupted turn outcome after stop",
  );
  console.log("  ✓ Stop settled running turn cleanly as 'interrupted'");

  // 6. Failed turn -> failed outcome -> acknowledge -> idle
  const pFail = (await sendSocketCommand(socketPath, {
    command: "prompt",
    subjectId,
    text: "[fail] Trigger deterministic error",
  })) as SocketResponse<unknown>;
  if (!pFail.ok) throw new Error(`Fail prompt failed: ${pFail.error}`);

  await waitForSubject(
    nativeId,
    (s) => s.execution === "idle" && s.unreadOutcome?.result === "failed",
    "failed turn outcome",
  );
  console.log("  ✓ Failed turn projected cleanly");

  const ackResp = (await sendSocketCommand(socketPath, {
    command: "acknowledge",
    subjectId,
  })) as SocketResponse<unknown>;
  if (!ackResp.ok) throw new Error(`Acknowledge failed: ${ackResp.error}`);

  await waitForSubject(
    nativeId,
    (s) => s.unreadOutcome == null || s.unreadOutcome.unread === false,
    "unread outcome cleared after acknowledge",
  );
  console.log("  ✓ Unread outcome acknowledged and cleared");

  // 7. Verify fake provider log was written
  const fakeLog = process.env.TOMIGARCHY_FAKE_CODEX_LOG || "";
  if (!fakeLog || !NodeFS.existsSync(fakeLog) || NodeFS.statSync(fakeLog).size === 0) {
    throw new Error(`Expected non-empty fake provider log at ${fakeLog}`);
  }
  console.log("  ✓ Fake codex RPC log recorded cleanly");
}

verifyFullStack().catch((err) => {
  console.error("FAIL:", err);
  process.exit(1);
});
