#!/usr/bin/env node
import * as NodeCrypto from "node:crypto";
import * as NodeFS from "node:fs";
import * as NodeReadline from "node:readline";

const VERSION = "0.160.0";
const logPath = process.env.TOMIGARCHY_FAKE_CODEX_LOG || "";
const scenarioPath = process.env.TOMIGARCHY_FAKE_CODEX_SCENARIO || "";

function logEvent(direction, payload) {
  if (!logPath) return;
  try {
    NodeFS.appendFileSync(
      logPath,
      `${JSON.stringify({ ts: new Date().toISOString(), direction, payload })}\n`,
    );
  } catch {
    // Ignore logging errors in fake shim
  }
}

const args = process.argv.slice(2);

if (args.includes("--version") || args.includes("-V")) {
  process.stdout.write(`codex-cli ${VERSION}\n`);
  process.exit(0);
}

if (args[0] === "app-server" && (args.includes("--help") || args.includes("-h"))) {
  process.stdout.write("codex app-server (Tomigarchy Verification Sandbox fake shim)\n");
  process.exit(0);
}

if (args[0] !== "app-server") {
  process.stdout.write(`codex-cli ${VERSION} (fake shim)\n`);
  process.exit(0);
}

function loadScenario() {
  if (!scenarioPath || !NodeFS.existsSync(scenarioPath)) {
    return { turns: [] };
  }
  try {
    return JSON.parse(NodeFS.readFileSync(scenarioPath, "utf8"));
  } catch (error) {
    logEvent("error", { message: "Failed to parse scenario", error: String(error) });
    return { turns: [] };
  }
}

const scenario = loadScenario();
const threads = new Map();
const activeTurns = new Map();
const openServerRequests = new Map();
let nextServerReqId = 9000;
let turnCounter = 0;

function write(message) {
  logEvent("out", message);
  process.stdout.write(`${JSON.stringify(message)}\n`);
}

function nowSec() {
  return Math.floor(Date.now() / 1000);
}

function extractPromptText(input) {
  if (typeof input === "string") return input;
  if (!Array.isArray(input)) return "";
  return input
    .map((part) => {
      if (typeof part === "string") return part;
      if (part && typeof part === "object") {
        if (typeof part.text === "string") return part.text;
        if (typeof part.value === "string") return part.value;
      }
      return "";
    })
    .filter(Boolean)
    .join("\n");
}

function emitAssistantMessage(threadId, turnId, text) {
  const itemId = `msg_${NodeCrypto.randomUUID().slice(0, 8)}`;
  const item = {
    type: "agentMessage",
    id: itemId,
    text,
    phase: "final_answer",
  };
  write({
    jsonrpc: "2.0",
    method: "item/started",
    params: { threadId, turnId, startedAtMs: Date.now(), item: { ...item, text: "" } },
  });
  write({
    jsonrpc: "2.0",
    method: "item/agentMessage/delta",
    params: { threadId, turnId, itemId, delta: text },
  });
  write({
    jsonrpc: "2.0",
    method: "item/completed",
    params: { threadId, turnId, completedAtMs: Date.now(), item },
  });
}

function finishTurn(threadId, status, extra = {}) {
  const state = activeTurns.get(threadId);
  if (!state || state.finished) return;
  state.finished = true;
  if (state.timer) {
    clearTimeout(state.timer);
    state.timer = null;
  }
  activeTurns.delete(threadId);
  const completedAt = nowSec();
  write({
    jsonrpc: "2.0",
    method: "turn/completed",
    params: {
      threadId,
      turn: {
        ...state.turn,
        status,
        error: extra.error ?? null,
        completedAt,
        durationMs: Math.max(1, (completedAt - state.turn.startedAt) * 1000),
      },
    },
  });
  write({
    jsonrpc: "2.0",
    method: "thread/status/changed",
    params: { threadId, status: { type: "idle" } },
  });
}

function resolveTurnSpec(promptText, index) {
  const configured = Array.isArray(scenario.turns) ? scenario.turns[index] : undefined;
  if (configured && typeof configured === "object") {
    return configured;
  }
  if (/\[approve\]/i.test(promptText)) {
    return {
      mode: "approval",
      command: "npm test",
      reason: "Verification Sandbox approval check",
    };
  }
  if (/\[question\]/i.test(promptText)) {
    return {
      mode: "question",
      questionId: "target_port",
      header: "Sandbox Question",
      question: "Which port should the sandbox service use?",
      options: [
        { label: "5432", description: "Default PostgreSQL port" },
        { label: "8080", description: "HTTP alternate port" },
      ],
    };
  }
  if (/\[rate_limit\]/i.test(promptText)) {
    return {
      mode: "rate_limit",
      delayMs: 60000,
    };
  }
  if (/\[slow\]/i.test(promptText)) {
    return {
      mode: "slow",
      delayMs: 60000,
    };
  }
  if (/\[fail\]/i.test(promptText)) {
    return {
      mode: "fail",
      errorMessage: "Simulated Verification Sandbox turn failure",
    };
  }
  return { mode: "complete" };
}

function startTurnBehavior(threadId, turn, promptText, spec) {
  const state = {
    threadId,
    turn,
    spec,
    finished: false,
    timer: null,
  };
  activeTurns.set(threadId, state);

  write({
    jsonrpc: "2.0",
    method: "thread/status/changed",
    params: { threadId, status: { type: "active", activeFlags: [] } },
  });
  write({
    jsonrpc: "2.0",
    method: "turn/started",
    params: { threadId, turn },
  });

  const mode = spec.mode || "complete";

  if (mode === "approval") {
    const reqId = nextServerReqId++;
    const itemId = `cmd_${NodeCrypto.randomUUID().slice(0, 8)}`;
    openServerRequests.set(reqId, {
      kind: "approval",
      threadId,
      turnId: turn.id,
      itemId,
      command: spec.command || "npm test",
    });
    write({
      jsonrpc: "2.0",
      id: reqId,
      method: "item/commandExecution/requestApproval",
      params: {
        threadId,
        turnId: turn.id,
        itemId,
        command: spec.command || "npm test",
        cwd: threads.get(threadId)?.cwd || process.cwd(),
        reason: spec.reason || "Run verification command",
        startedAtMs: Date.now(),
      },
    });
    return;
  }

  if (mode === "question") {
    const reqId = nextServerReqId++;
    const itemId = `ask_${NodeCrypto.randomUUID().slice(0, 8)}`;
    openServerRequests.set(reqId, {
      kind: "question",
      threadId,
      turnId: turn.id,
      itemId,
    });
    write({
      jsonrpc: "2.0",
      id: reqId,
      method: "item/tool/requestUserInput",
      params: {
        threadId,
        turnId: turn.id,
        itemId,
        isBlocking: true,
        questions: [
          {
            id: spec.questionId || "sandbox_choice",
            header: spec.header || "Sandbox Question",
            question: spec.question || "Select an option to continue",
            options: spec.options || [
              { label: "Option A", description: "Primary choice" },
              { label: "Option B", description: "Alternative choice" },
            ],
          },
        ],
      },
    });
    return;
  }

  if (mode === "rate_limit") {
    const resetAtSec =
      typeof spec.resetsAt === "number"
        ? spec.resetsAt
        : Math.floor(Date.parse("2099-06-01T15:00:00.000Z") / 1000);
    write({
      jsonrpc: "2.0",
      method: "account/rateLimits/updated",
      params: {
        rateLimits: {
          limitId: "codex",
          rateLimitReachedType: "rate_limit_reached",
          primary: {
            usedPercent: 100,
            resetsAt: resetAtSec,
            windowDurationMins: 300,
          },
        },
      },
    });
    const delayMs = typeof spec.delayMs === "number" ? spec.delayMs : 60000;
    state.timer = setTimeout(() => {
      emitAssistantMessage(threadId, turn.id, spec.reply || `Completed after rate limit: ${promptText}`);
      finishTurn(threadId, "completed");
    }, delayMs);
    return;
  }

  if (mode === "slow") {
    const delayMs = typeof spec.delayMs === "number" ? spec.delayMs : 60000;
    state.timer = setTimeout(() => {
      emitAssistantMessage(threadId, turn.id, spec.reply || `Completed slow turn: ${promptText}`);
      finishTurn(threadId, "completed");
    }, delayMs);
    return;
  }

  if (mode === "fail") {
    const message = spec.errorMessage || "Simulated Verification Sandbox turn failure";
    emitAssistantMessage(threadId, turn.id, `Encountered error: ${message}`);
    finishTurn(threadId, "failed", { error: { message } });
    return;
  }

  const reply = spec.reply || `Sandbox reply: ${promptText || "ok"}`;
  emitAssistantMessage(threadId, turn.id, reply);
  finishTurn(threadId, "completed");
}

function makeThreadRecord(id, cwd) {
  const ts = nowSec();
  return {
    id,
    extra: null,
    sessionId: id,
    forkedFromId: null,
    parentThreadId: null,
    preview: "",
    projectId: null,
    ephemeral: false,
    historyMode: "legacy",
    modelProvider: "openai",
    createdAt: ts,
    updatedAt: ts,
    recencyAt: ts,
    status: { type: "idle" },
    path: `${process.env.XDG_STATE_HOME || "/tmp"}/fake-codex-${id}.jsonl`,
    cwd: cwd || process.cwd(),
    cliVersion: VERSION,
    source: "vscode",
    canAcceptDirectInput: true,
    threadSource: null,
    agentNickname: null,
    agentRole: null,
    gitInfo: null,
    name: null,
    turns: [],
  };
}

const rl = NodeReadline.createInterface({ input: process.stdin });

rl.on("line", (line) => {
  if (!line.trim()) return;
  let message;
  try {
    message = JSON.parse(line);
  } catch {
    return;
  }
  logEvent("in", message);

  const { id, method, params } = message;

  // Client response to one of our server requests (approval / user input)
  if (method === undefined && openServerRequests.has(id)) {
    const req = openServerRequests.get(id);
    openServerRequests.delete(id);
    write({
      jsonrpc: "2.0",
      method: "serverRequest/resolved",
      params: {
        threadId: req.threadId,
        requestId: req.itemId,
      },
    });
    if (req.kind === "approval") {
      const decision = message.result?.decision ?? "accept";
      emitAssistantMessage(
        req.threadId,
        req.turnId,
        `Approval resolved (${typeof decision === "string" ? decision : JSON.stringify(decision)}) for ${req.command}.`,
      );
      finishTurn(req.threadId, "completed");
    } else if (req.kind === "question") {
      emitAssistantMessage(
        req.threadId,
        req.turnId,
        `User input received: ${JSON.stringify(message.result?.answers ?? message.result ?? {})}.`,
      );
      finishTurn(req.threadId, "completed");
    }
    return;
  }

  if (method === "initialize") {
    write({
      id,
      result: {
        userAgent: `tomigarchy-fake-codex/${VERSION}`,
        codexHome: process.env.CODEX_HOME || process.env.HOME || "/tmp",
        platformFamily: "unix",
        platformOs: "linux",
      },
    });
    return;
  }

  if (method === "initialized") {
    return;
  }

  if (method === "account/read") {
    const account = scenario.account ?? { type: "apiKey" };
    write({
      id,
      result: {
        account,
        requiresOpenaiAuth: account.type === "chatgpt",
      },
    });
    return;
  }

  if (method === "account/rateLimits/read") {
    if (scenario.account && scenario.account.type === "chatgpt") {
      write({
        id,
        result: {
          rateLimits: {
            limitId: "codex",
            primary: { usedPercent: 0, windowDurationMins: 300 },
          },
        },
      });
    } else {
      write({ id, result: { rateLimits: null } });
    }
    return;
  }

  if (method === "config/read") {
    write({ id, result: { config: {}, origins: {}, layers: null } });
    return;
  }

  if (method === "skills/list") {
    write({ id, result: { data: [] } });
    return;
  }

  if (method === "model/list") {
    write({
      id,
      result: {
        data: [
          {
            id: "gpt-5.4",
            model: "gpt-5.4",
            displayName: "GPT-5.4 (Sandbox)",
            description: "Deterministic Verification Sandbox fake model",
            hidden: false,
            isDefault: true,
            defaultReasoningEffort: "medium",
            supportedReasoningEfforts: [
              { reasoningEffort: "low", description: "Low" },
              { reasoningEffort: "medium", description: "Medium" },
              { reasoningEffort: "high", description: "High" },
            ],
          },
        ],
      },
    });
    return;
  }

  if (method === "thread/start") {
    const threadId = `fake-thread-${NodeCrypto.randomUUID().slice(0, 8)}`;
    const thread = makeThreadRecord(threadId, params?.cwd);
    threads.set(threadId, thread);
    write({
      id,
      result: {
        thread,
        model: params?.model || "gpt-5.4",
        modelProvider: "openai",
        serviceTier: "default",
        cwd: thread.cwd,
        runtimeWorkspaceRoots: [thread.cwd],
        instructionSources: [],
        approvalPolicy: params?.approvalPolicy || "on-request",
        approvalsReviewer: "user",
        sandbox: {
          type: "workspaceWrite",
          writableRoots: [],
          networkAccess: false,
          excludeTmpdirEnvVar: false,
          excludeSlashTmp: false,
        },
        activePermissionProfile: null,
        reasoningEffort: "medium",
        multiAgentMode: "explicitRequestOnly",
      },
    });
    write({
      jsonrpc: "2.0",
      method: "thread/started",
      params: { thread },
    });
    return;
  }

  if (method === "thread/resume") {
    const threadId = params?.threadId || `fake-thread-${NodeCrypto.randomUUID().slice(0, 8)}`;
    const thread = threads.get(threadId) || makeThreadRecord(threadId, params?.cwd);
    threads.set(threadId, thread);
    write({
      id,
      result: {
        thread,
        model: params?.model || "gpt-5.4",
        modelProvider: "openai",
        serviceTier: "default",
        cwd: thread.cwd,
        runtimeWorkspaceRoots: [thread.cwd],
        instructionSources: [],
        approvalPolicy: params?.approvalPolicy || "on-request",
        approvalsReviewer: "user",
        sandbox: {
          type: "workspaceWrite",
          writableRoots: [],
          networkAccess: false,
          excludeTmpdirEnvVar: false,
          excludeSlashTmp: false,
        },
        activePermissionProfile: null,
        reasoningEffort: "medium",
        multiAgentMode: "explicitRequestOnly",
      },
    });
    return;
  }

  if (method === "turn/start") {
    const threadId = params?.threadId;
    const turnId = `fake-turn-${++turnCounter}-${NodeCrypto.randomUUID().slice(0, 6)}`;
    const turn = {
      id: turnId,
      items: [],
      itemsView: "notLoaded",
      status: "inProgress",
      error: null,
      startedAt: nowSec(),
      completedAt: null,
      durationMs: null,
    };
    const promptText = extractPromptText(params?.input);
    const spec = resolveTurnSpec(promptText, turnCounter - 1);
    write({ id, result: { turn } });
    startTurnBehavior(threadId, turn, promptText, spec);
    return;
  }

  if (method === "turn/steer") {
    const threadId = params?.threadId;
    const steerText = extractPromptText(params?.input);
    const state = activeTurns.get(threadId);
    write({ id, result: { turnId: state?.turn?.id ?? params?.expectedTurnId ?? "" } });
    if (state && !state.finished) {
      emitAssistantMessage(threadId, state.turn.id, `Steered active turn: ${steerText}`);
      if (/\[complete\]/i.test(steerText)) {
        finishTurn(threadId, "completed");
      }
    }
    return;
  }

  if (method === "turn/interrupt") {
    const threadId = params?.threadId;
    write({ id, result: {} });
    for (const [reqId, req] of openServerRequests.entries()) {
      if (req.threadId === threadId) {
        openServerRequests.delete(reqId);
        write({
          jsonrpc: "2.0",
          method: "serverRequest/resolved",
          params: { threadId, requestId: req.itemId },
        });
      }
    }
    finishTurn(threadId, "interrupted");
    return;
  }

  if (id !== undefined) {
    write({ id, result: {} });
  }
});
