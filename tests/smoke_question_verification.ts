import * as Net from "node:net";
import * as Path from "node:path";
import { decodeAnswerRequest } from "../companion/src/cli.ts";
import { normalizeAnswerMap } from "../companion/src/companion.ts";

const socketPath = Path.join(process.env.XDG_RUNTIME_DIR || "", "tomigarchy", "companion.sock");

function sendCmd(payload: Record<string, unknown>): Promise<Record<string, unknown>> {
  return new Promise((resolve, reject) => {
    const client = Net.createConnection(socketPath, () => {
      client.write(JSON.stringify(payload) + "\n");
    });
    let buffer = "";
    client.on("data", (chunk) => {
      buffer += chunk.toString("utf8");
      const idx = buffer.indexOf("\n");
      if (idx !== -1) {
        const line = buffer.slice(0, idx).trim();
        client.end();
        resolve(JSON.parse(line));
      }
    });
    client.on("error", reject);
    client.setTimeout(6000, () => {
      client.destroy(new Error("Socket command timed out"));
    });
  });
}

async function verify() {
  // 1. Verify answering non-existent or mismatched request is cleanly rejected
  const fakeSubjectId = "env-local:agent-thread:codex:main:thread-smoke-1";
  const rejectResp = await sendCmd({
    command: "answer",
    subjectId: fakeSubjectId,
    turnId: "turn-1",
    requestId: "req-fake-1",
    answer: "5432",
  });
  if (rejectResp.ok !== false) {
    throw new Error("Expected answer against non-existent subject to be rejected");
  }
  console.log("  ✓ Daemon strictly rejects unissued/expired question answer requests");

  // 2. Query engine status
  const statusResp = await sendCmd({ command: "status" });
  if (!statusResp.ok || !statusResp.engine) {
    throw new Error("Failed to query engine status via socket");
  }
  console.log(
    "  ✓ Daemon engine status query verified (engine mode: " + (statusResp.engine as any).mode + ")",
  );

  // 3. Test question response decoding and schema normalization
  const decoded = decodeAnswerRequest({
    subjectId: fakeSubjectId,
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
