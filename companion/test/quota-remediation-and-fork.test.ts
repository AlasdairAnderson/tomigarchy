import * as NodeFS from "node:fs/promises";
import * as NodeOS from "node:os";
import * as NodePath from "node:path";
import { fileURLToPath } from "node:url";

import { afterEach, describe, expect, it } from "vite-plus/test";

import { handleDaemonRequest } from "../src/index.ts";
import {
  createCompanion,
  formatSubjectKey,
  startCompanionRuntime,
  T3_ENGINE_SOURCE_ID,
  type CompanionRuntime,
  type CompanionSnapshot,
  type SubjectCapability,
  type SubjectKey,
} from "../src/index.ts";

const tempDirs: string[] = [];
const activeDisposers: Array<() => Promise<void>> = [];

const REPO_ROOT = NodePath.resolve(NodePath.dirname(fileURLToPath(import.meta.url)), "../..");
const FAKE_CODEX_BIN = NodePath.join(REPO_ROOT, "scripts/sandbox/fake-codex");

async function makeTempDir(prefix: string): Promise<string> {
  const dir = await NodeFS.mkdtemp(NodePath.join(NodeOS.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

async function waitForSnapshot(
  runtime: CompanionRuntime,
  predicate: (snapshot: CompanionSnapshot) => boolean,
  timeoutMs = 15_000,
): Promise<CompanionSnapshot> {
  const immediate = runtime.companion.getSnapshot();
  if (predicate(immediate)) return immediate;

  return await new Promise<CompanionSnapshot>((resolve, reject) => {
    const timer = setTimeout(() => {
      unsubscribe();
      reject(
        new Error(
          `Timed out waiting for companion snapshot condition; latest=${JSON.stringify(runtime.companion.getSnapshot())}`,
        ),
      );
    }, timeoutMs);
    const unsubscribe = runtime.companion.subscribe((snapshot) => {
      if (predicate(snapshot)) {
        clearTimeout(timer);
        unsubscribe();
        resolve(snapshot);
      }
    });
  });
}

afterEach(async () => {
  while (activeDisposers.length > 0) {
    const dispose = activeDisposers.pop()!;
    await dispose();
  }
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop()!;
    await NodeFS.rm(dir, { recursive: true, force: true });
  }
});

describe("Issue #58: Quota degradation, remediation cards, and thread forking", () => {
  const workKey: SubjectKey = {
    environmentId: "env-local",
    kind: "agent-thread",
    providerId: "claudeAgent",
    providerInstanceId: "claude:work",
    nativeId: "thread-work-1",
  };
  const idleWorkKey: SubjectKey = {
    environmentId: "env-local",
    kind: "agent-thread",
    providerId: "claudeAgent",
    providerInstanceId: "claude:work",
    nativeId: "thread-work-idle",
  };
  const healthyKey: SubjectKey = {
    environmentId: "env-local",
    kind: "agent-thread",
    providerId: "claudeAgent",
    providerInstanceId: "claude:personal",
    nativeId: "thread-personal-1",
  };

  it("mutes disabled profile alerts without losing running threads or another profile’s failure", async () => {
    const companion = createCompanion();
    activeDisposers.push(() => companion.dispose());
    const setProfiles = (work: boolean, personal: boolean) => companion.setEngineStatus({
      connected: true,
      providers: [workKey, healthyKey].map((key) => ({
        instanceId: key.providerInstanceId, providerId: key.providerId,
        setupMode: "existing", status: "ready", enabled: key === workKey ? work : personal,
      })),
    });
    setProfiles(true, true);
    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID, epoch: 1, sequence: 1,
      subjects: [
        {
          key: workKey, title: "Running", coverage: "managed", freshness: "current",
          execution: "running", capabilities: ["stop"],
          attention: [{ kind: "approval", requestId: "approval", live: true }],
        },
        ...[idleWorkKey, healthyKey].map((key) => ({
          key, title: "Failed", coverage: "managed", freshness: "current", execution: "idle",
          capabilities: [], attention: [], turnOutcome: { turnId: key.nativeId, result: "failed" },
        } as const)),
      ],
    });
    const initial = companion.getSnapshot();
    expect(initial.aggregate.counts).toMatchObject({ attention: 1, failed: 2, unreadOutcome: 2 });
    setProfiles(false, true);
    expect(companion.getSnapshot().aggregate).toMatchObject({
      priority: "failed", counts: { attention: 0, failed: 1, unreadOutcome: 1 },
    });
    setProfiles(false, false);
    expect(companion.getSnapshot().aggregate).toMatchObject({
      priority: "running", counts: { total: 3, running: 1, attention: 0, failed: 0, unreadOutcome: 0 },
    });
    expect(companion.getSnapshot().subjects).toEqual(initial.subjects);
    setProfiles(true, true);
    expect(companion.getSnapshot().aggregate).toEqual(initial.aggregate);
  });

  it("projects actionable remediation cards onto active/failed threads when their bound provider is rate-limited, supports waiting, and clears on recovery", async () => {
    const companion = createCompanion();
    activeDisposers.push(() => companion.dispose());

    const resetAt = "2099-05-01T12:00:00.000Z";
    companion.setEngineStatus({
      connected: true,
      providers: [
        {
          instanceId: "claude:work",
          providerId: "claudeAgent",
          label: "Claude Work",
          setupMode: "existing",
          status: "rate_limited",
          rateLimitResetAt: resetAt,
        },
        {
          instanceId: "codex:default",
          providerId: "codex",
          label: "Codex Default",
          setupMode: "existing",
          status: "ready",
        },
        {
          instanceId: "claude:personal",
          providerId: "claudeAgent",
          label: "Claude Personal",
          setupMode: "managed",
          status: "ready",
        },
        {
          instanceId: "claude:broken",
          providerId: "claudeAgent",
          label: "Claude Broken",
          setupMode: "existing",
          status: "unauthenticated",
        },
      ],
    });

    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: workKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-42",
          attention: [],
          capabilities: ["prompt", "stop"],
          title: "Refactor auth flow",
        },
        {
          key: idleWorkKey,
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          capabilities: ["prompt"],
          title: "Old idle thread",
        },
        {
          key: healthyKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-99",
          attention: [],
          capabilities: ["prompt", "stop"],
          title: "Healthy personal thread",
        },
      ],
    });

    const snap = companion.getSnapshot();
    expect(snap.aggregate.priority).toBe("attention");
    expect(snap.aggregate.counts.attention).toBe(1);

    const workSubject = snap.subjects.find((s) => s.id === formatSubjectKey(workKey))!;
    const idleSubject = snap.subjects.find((s) => s.id === formatSubjectKey(idleWorkKey))!;
    const healthySubject = snap.subjects.find((s) => s.id === formatSubjectKey(healthyKey))!;

    // Only active/blocked threads on the rate-limited instance get the remediation card
    expect(idleSubject.attention).toHaveLength(0);
    expect(healthySubject.attention).toHaveLength(0);
    expect(workSubject.attention).toHaveLength(1);

    const card = workSubject.attention[0]!;
    expect(card).toMatchObject({
      requestId: "rate-limit:claude:work",
      kind: "remediation",
      turnId: "turn-42",
      live: true,
      operation: "rate_limit",
      resource: "Claude Work",
      scope: "provider",
      rateLimitResetAt: resetAt,
    });
    expect(card.prompt).toContain(resetAt);

    // Same-driver ready instance sorted first, then other ready instances, then Wait for reset;
    // unauthenticated instances are excluded from fork choices.
    expect(card.choices).toEqual([
      {
        id: "fork:claude:personal",
        label: "Fork to Claude Personal",
        style: "accent",
        action: "fork",
        targetProviderId: "claudeAgent",
        targetInstanceId: "claude:personal",
      },
      {
        id: "fork:codex:default",
        label: "Fork to Codex Default",
        style: "accent",
        action: "fork",
        targetProviderId: "codex",
        targetInstanceId: "codex:default",
      },
      {
        id: "wait",
        label: "Wait for reset",
        style: "neutral",
        action: "wait",
      },
    ]);

    // Strict SubjectCapability boundary is preserved
    const allowedCaps: ReadonlyArray<SubjectCapability> = [
      "acknowledge",
      "prompt",
      "stop",
      "approve",
      "answer",
      "start",
      "resume",
    ];
    for (const cap of workSubject.capabilities) {
      expect(allowedCaps).toContain(cap);
    }

    // Dismissing via "Wait for reset" clears the remediation card for this window
    const dismissResp = await handleDaemonRequest(companion, {
      command: "dismissRemediation",
      subjectId: formatSubjectKey(workKey),
      requestId: card.requestId,
    });
    expect(dismissResp).toEqual({
      ok: true,
      result: {
        type: "remediation_dismissed",
        subjectId: formatSubjectKey(workKey),
        requestId: "rate-limit:claude:work",
      },
    });

    const afterWait = companion.getSnapshot();
    expect(afterWait.aggregate.priority).toBe("running");
    expect(afterWait.subjects.find((s) => s.id === formatSubjectKey(workKey))!.attention).toHaveLength(0);

    // Regression (STD-1/SPEC-1): repeated provider status updates for the same rate-limit window on a
    // colon-delimited instanceId (`claude:work`) must NOT wipe the dismissal or re-surface the card.
    companion.setEngineStatus({
      providers: [
        {
          instanceId: "claude:work",
          providerId: "claudeAgent",
          label: "Claude Work",
          setupMode: "existing",
          status: "rate_limited",
          rateLimitResetAt: resetAt,
        },
        {
          instanceId: "claude:personal",
          providerId: "claudeAgent",
          label: "Claude Personal",
          setupMode: "managed",
          status: "ready",
        },
      ],
    });
    const afterSameWindowRefresh = companion.getSnapshot();
    expect(afterSameWindowRefresh.aggregate.priority).toBe("running");
    expect(
      afterSameWindowRefresh.subjects.find((s) => s.id === formatSubjectKey(workKey))!.attention,
    ).toHaveLength(0);

    // A new rate-limit window (different reset timestamp) re-surfaces the remediation card
    const nextResetAt = "2099-05-01T14:00:00.000Z";
    companion.setEngineStatus({
      providers: [
        {
          instanceId: "claude:work",
          providerId: "claudeAgent",
          label: "Claude Work",
          setupMode: "existing",
          status: "rate_limited",
          rateLimitResetAt: nextResetAt,
        },
        {
          instanceId: "claude:personal",
          providerId: "claudeAgent",
          label: "Claude Personal",
          setupMode: "managed",
          status: "ready",
        },
      ],
    });
    const afterNewWindow = companion.getSnapshot();
    expect(afterNewWindow.aggregate.priority).toBe("attention");
    expect(
      afterNewWindow.subjects.find((s) => s.id === formatSubjectKey(workKey))!.attention[0]?.rateLimitResetAt,
    ).toBe(nextResetAt);

    // Disabling one profile clears its stale quota without changing the running thread.
    companion.setEngineStatus({
      providers: afterNewWindow.engine.providers!.map(p =>
        p.instanceId === "claude:work" ? { ...p, enabled: false } : p),
    });
    const quiet = companion.getSnapshot();
    expect(quiet.engine.providers?.find(p => p.instanceId === "claude:work")).toMatchObject({
      enabled: false, status: "disabled",
    });
    expect(quiet.aggregate.priority).toBe("running");
    expect(quiet.subjects.find(s => s.id === formatSubjectKey(workKey))!.attention).toHaveLength(0);

    // Provider recovery removes the remediation card automatically
    companion.setEngineStatus({
      providers: [
        {
          instanceId: "claude:work",
          providerId: "claudeAgent",
          label: "Claude Work",
          setupMode: "existing",
          status: "ready",
        },
        {
          instanceId: "claude:personal",
          providerId: "claudeAgent",
          label: "Claude Personal",
          setupMode: "managed",
          status: "ready",
        },
      ],
    });
    const afterRecovery = companion.getSnapshot();
    expect(afterRecovery.aggregate.priority).toBe("running");
    expect(afterRecovery.subjects.find((s) => s.id === formatSubjectKey(workKey))!.attention).toHaveLength(0);
  });

  it("also projects remediation cards on threads with an unread failed turn when their provider is rate-limited", async () => {
    const companion = createCompanion();
    activeDisposers.push(() => companion.dispose());

    companion.setEngineStatus({
      connected: true,
      providers: [
        {
          instanceId: "claude:work",
          providerId: "claudeAgent",
          label: "Claude Work",
          setupMode: "existing",
          status: "rate_limited",
          rateLimitResetAt: "2099-05-01T13:00:00.000Z",
        },
        {
          instanceId: "claude:personal",
          providerId: "claudeAgent",
          label: "Claude Personal",
          setupMode: "existing",
          status: "ready",
        },
      ],
    });

    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: workKey,
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          turnOutcome: { turnId: "turn-rate-limited", result: "failed" },
          capabilities: ["prompt"],
          title: "Rate-limited turn",
        },
      ],
    });

    const snap = companion.getSnapshot();
    expect(snap.aggregate.priority).toBe("attention");
    const subject = snap.subjects[0]!;
    expect(subject.attention).toHaveLength(1);
    expect(subject.attention[0]?.kind).toBe("remediation");
    expect(subject.attention[0]?.turnId).toBe("turn-rate-limited");
  });

  it("integrates with the unpatched T3 engine to project remediation on a rate-limited active thread and fork conversation history to an alternate instance without mutating the source thread", async () => {
    const root = await makeTempDir("tomigarchy-quota-fork-int-");
    const homeDir = NodePath.join(root, "home");
    const workspaceDir = NodePath.join(root, "workspace");
    await NodeFS.mkdir(NodePath.join(homeDir, ".config/tomigarchy"), { recursive: true });
    await NodeFS.mkdir(workspaceDir, { recursive: true });

    const scenarioPath = NodePath.join(root, "chatgpt-scenario.json");
    await NodeFS.writeFile(
      scenarioPath,
      JSON.stringify({
        account: { type: "chatgpt", email: "primary@example.com", planType: "plus" },
      }),
    );

    await NodeFS.writeFile(
      NodePath.join(homeDir, ".config/tomigarchy/settings.json"),
      JSON.stringify({
        providerInstances: {
          codex: {
            driver: "codex",
            displayName: "Codex Primary",
            enabled: true,
            environment: [
              { name: "TOMIGARCHY_FAKE_CODEX_SCENARIO", value: scenarioPath, sensitive: false },
            ],
            config: { binaryPath: FAKE_CODEX_BIN },
          },
          "codex-backup": {
            driver: "codex",
            displayName: "Codex Backup",
            enabled: true,
            environment: [
              { name: "TOMIGARCHY_FAKE_CODEX_SCENARIO", value: scenarioPath, sensitive: false },
            ],
            config: { binaryPath: FAKE_CODEX_BIN },
          },
        },
      }),
    );

    const runtime = await startCompanionRuntime({
      engine: {
        mode: "managed-headless",
        homeDir,
        cwd: workspaceDir,
      },
    });
    activeDisposers.push(() => runtime.dispose());

    await waitForSnapshot(
      runtime,
      (snap) =>
        snap.engine.connected &&
        Boolean(
          snap.engine.providers?.some(
            (p) => p.instanceId === "codex" && p.status === "ready" && p.authMethod === "chatgpt",
          ),
        ) &&
        Boolean(
          snap.engine.providers?.some(
            (p) =>
              p.instanceId === "codex-backup" && p.status === "ready" && p.authMethod === "chatgpt",
          ),
        ),
    );

    // 1. Start a live thread on `codex` and complete a turn so it has real conversation history
    const startResult = await runtime.companion.dispatch({
      type: "start",
      cwd: workspaceDir,
      providerId: "codex",
      providerInstanceId: "codex",
      prompt: "Remember secret project codename ALPHA-58",
      title: "Quota Remediation Integration",
    });
    expect(startResult.type).toBe("started");
    if (startResult.type !== "started") throw new Error("Expected started result");
    const sourceKey = startResult.subjectKey;
    const sourceSubjectId = formatSubjectKey(sourceKey);

    await waitForSnapshot(runtime, (snap) => {
      const s = snap.subjects.find((item) => item.id === sourceSubjectId);
      return Boolean(s && s.execution === "idle" && s.unreadOutcome?.result === "completed");
    });

    // 2. Start a second active turn with [rate_limit] so the provider emits a real
    //    `account/rateLimits/updated` notification through the unpatched T3 engine -> RPC stream -> adapter.
    await runtime.companion.dispatch({
      type: "prompt",
      subjectKey: sourceKey,
      text: "[rate_limit] continue working on ALPHA-58",
    });

    const expectedResetAt = "2099-06-01T15:00:00.000Z";
    const degradedSnap = await waitForSnapshot(runtime, (snap) => {
      const s = snap.subjects.find((item) => item.id === sourceSubjectId);
      const p = snap.engine.providers?.find((item) => item.instanceId === "codex");
      return Boolean(
        p?.status === "rate_limited" &&
          p?.rateLimitResetAt === expectedResetAt &&
          snap.aggregate.priority === "attention" &&
          s?.execution === "running" &&
          s?.attention.some((a) => a.live && a.kind === "remediation"),
      );
    });

    const degradedProvider = degradedSnap.engine.providers?.find((p) => p.instanceId === "codex");
    expect(degradedProvider?.status).toBe("rate_limited");
    expect(degradedProvider?.rateLimitResetAt).toBe(expectedResetAt);

    const sourceBeforeFork = degradedSnap.subjects.find((item) => item.id === sourceSubjectId)!;
    const remediation = sourceBeforeFork.attention.find((a) => a.kind === "remediation")!;
    const forkChoice = remediation.choices?.find(
      (c) => c.action === "fork" && c.targetInstanceId === "codex-backup",
    );
    expect(forkChoice).toBeDefined();

    // Regression (SPEC-2): mismatched provider/instance must fail BEFORE creating an orphaned thread
    const subjectCountBeforeInvalidFork = runtime.companion.getSnapshot().subjects.length;
    await expect(
      runtime.companion.dispatch({
        type: "fork",
        subjectKey: sourceKey,
        providerId: "claudeAgent",
        providerInstanceId: "codex-backup",
      }),
    ).rejects.toMatchObject({ code: "identity_mismatch" });
    expect(runtime.companion.getSnapshot().subjects.length).toBe(subjectCountBeforeInvalidFork);

    // 4. Fork the thread to the alternate account profile (`codex-backup`)
    const forkResp = await handleDaemonRequest(runtime.companion, {
      command: "fork",
      subjectId: sourceSubjectId,
      instanceId: forkChoice!.targetInstanceId,
      providerId: forkChoice!.targetProviderId,
      title: "Quota Remediation Forked",
    });
    expect(forkResp.ok).toBe(true);
    const forkResult = forkResp.result as { type: string; subjectKey: SubjectKey };
    expect(forkResult.type).toBe("forked");
    if (forkResult.type !== "forked") throw new Error("Expected forked result");

    const forkedKey = forkResult.subjectKey;
    expect(forkedKey.nativeId).not.toBe(sourceKey.nativeId);
    expect(forkedKey.providerInstanceId).toBe("codex-backup");

    // Wait for the forked thread to appear in the live snapshot on `codex-backup`
    const afterForkSnap = await waitForSnapshot(runtime, (snap) => {
      const forked = snap.subjects.find((item) => item.key.nativeId === forkedKey.nativeId);
      return Boolean(forked && forked.key.providerInstanceId === "codex-backup");
    });

    // 5. Verify conversation history was preserved on the forked thread
    const forkedHistory = await runtime.companion.getHistory({ subjectKey: forkedKey });
    const forkedTexts = forkedHistory.entries.map((e) => e.markdown ?? e.summary).join("\n");
    expect(forkedTexts).toContain("ALPHA-58");

    // 6. Verify the original live thread was NOT mutated in-place (still bound to `codex`, pristine history)
    const sourceAfterFork = afterForkSnap.subjects.find((item) => item.key.nativeId === sourceKey.nativeId)!;
    expect(sourceAfterFork).toBeDefined();
    expect(sourceAfterFork.key.providerInstanceId).toBe("codex");
    expect(sourceAfterFork.execution).toBe("running");

    const sourceHistory = await runtime.companion.getHistory({ subjectKey: sourceKey });
    const sourceTexts = sourceHistory.entries.map((e) => e.markdown ?? e.summary).join("\n");
    expect(sourceTexts).toContain("ALPHA-58");
  }, 45_000);
});
