import * as Path from "node:path";
import { decodeAnswerRequest, formatSubjectKey, sendSocketCommand } from "../companion/src/index.ts";
import type {
  CompanionEngineStatus,
  CompanionSnapshot,
  SubjectKey,
} from "../companion/src/types.ts";

const socketPath = Path.join(process.env.XDG_RUNTIME_DIR || "", "tomigarchy", "companion.sock");

interface SocketResponse<T = unknown> {
  ok: boolean;
  result?: T;
  engine?: CompanionEngineStatus;
  snapshot?: CompanionSnapshot;
  error?: string;
}

async function verify() {
  // 1. Query engine status using typed responses from companion/src/types.ts
  const statusResp = (await sendSocketCommand(socketPath, {
    command: "status",
  })) as SocketResponse<unknown>;

  if (!statusResp.ok || !statusResp.engine) {
    throw new Error(`Failed to query engine status via socket: ${statusResp.error}`);
  }
  const engineMode = statusResp.engine.mode;
  console.log(`  ✓ Daemon engine status query verified (engine mode: ${engineMode})`);

  // 2. Start a live managed thread via companion socket on the running headless engine
  const workspaceDir =
    process.env.SANDBOX_WORKSPACE || Path.join(process.env.HOME || "", "workspace");
  const startResp = (await sendSocketCommand(socketPath, {
    command: "start",
    cwd: workspaceDir,
    prompt: "",
    title: "Live Smoke Test Managed Thread",
  })) as SocketResponse<{ subjectKey: SubjectKey }>;

  if (!startResp.ok || !startResp.result?.subjectKey) {
    throw new Error(`Failed to start live managed thread via socket: ${startResp.error}`);
  }
  const liveSubjectKey = startResp.result.subjectKey;
  const liveSubjectId = formatSubjectKey(liveSubjectKey);
  console.log(`  ✓ Started live managed thread via socket: ${liveSubjectId}`);

  // 3. Wait for the engine to stream the new thread into the companion presentation snapshot
  let foundSubject: any;
  for (let i = 0; i < 30; i++) {
    const snapResp = (await sendSocketCommand(socketPath, {
      command: "getSnapshot",
    })) as SocketResponse<unknown>;

    if (snapResp.ok && snapResp.snapshot) {
      foundSubject = snapResp.snapshot.subjects.find(
        (s) => s.key.nativeId === liveSubjectKey.nativeId,
      );
      if (foundSubject) break;
    }
    await new Promise((r) => setTimeout(r, 100));
  }

  if (!foundSubject) {
    throw new Error("Live thread was not projected into companion snapshot within timeout");
  }
  if (!foundSubject.capabilities.includes("prompt")) {
    throw new Error("Expected live thread to advertise 'prompt' capability");
  }
  console.log(
    `  ✓ Live snapshot verified with projected subject (coverage: ${foundSubject.coverage}, execution: ${foundSubject.execution})`,
  );

  // 4. Dispatch a prompt to steer the live thread
  const promptResp = (await sendSocketCommand(socketPath, {
    command: "prompt",
    subjectId: liveSubjectId,
    text: "Verify live headless engine prompt dispatch",
  })) as SocketResponse<{ type: string }>;

  if (!promptResp.ok) {
    throw new Error(`Failed to dispatch prompt to live thread: ${promptResp.error}`);
  }
  console.log("  ✓ Prompt dispatched to live managed thread via engine socket");

  // 5. Verify answering non-existent or mismatched request on live thread is strictly rejected
  const rejectResp = (await sendSocketCommand(socketPath, {
    command: "answer",
    subjectId: liveSubjectId,
    turnId: "turn-expired-1",
    requestId: "req-expired-1",
    answer: "5432",
  })) as SocketResponse<unknown>;

  if (rejectResp.ok !== false) {
    throw new Error("Expected answer against non-existent request to be rejected");
  }
  console.log("  ✓ Daemon strictly rejects unissued/expired question answer requests");

  // 6. Test question response decoding and schema normalization
  const decoded = decodeAnswerRequest({
    subjectId: liveSubjectId,
    turnId: "turn-smoke-100",
    requestId: "req-q-42",
    answer: "5432",
    questionId: "db_port",
  });

  if (decoded.answers.db_port !== "5432") {
    throw new Error("decodeAnswerRequest failed to map questionId key");
  }
  console.log("  ✓ Question answering schema normalization and key-binding verified");
}

verify().catch((err) => {
  console.error("LIVE QUESTION VERIFICATION FAILED:", err);
  process.exit(1);
});
