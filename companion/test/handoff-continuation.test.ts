import * as NodeFS from "node:fs/promises";
import * as NodeOS from "node:os";
import * as NodePath from "node:path";
import { fileURLToPath } from "node:url";

import { afterEach, describe, expect, it } from "vite-plus/test";

import {
  createCompanion,
  formatSubjectKey,
  handleDaemonRequest,
  mapServerProviderToCompanionStatus,
  startCompanionRuntime,
  T3_ENGINE_SOURCE_ID,
  type CompanionRuntime,
  type CompanionSnapshot,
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

describe("Issue #149: Continue an unavailable thread on a ready default", () => {
  const disabledSourceKey: SubjectKey = {
    environmentId: "env-local",
    kind: "agent-thread",
    providerId: "claudeAgent",
    providerInstanceId: "claude:work",
    nativeId: "thread-disabled-1",
  };

  const historicalSourceKey: SubjectKey = {
    environmentId: "env-local",
    kind: "agent-thread",
    providerId: "codex",
    providerInstanceId: "codex:work",
    nativeId: "thread-historic-1",
  };

  it("validates displayed target readiness on send and rejects stale or unavailable targets without calling handoff", async () => {
    const companion = createCompanion();
    activeDisposers.push(() => companion.dispose());

    let handoffCalls = 0;
    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      handoff: async (input) => {
        handoffCalls += 1;
        return {
          environmentId: "env-local",
          kind: "agent-thread",
          providerId: input.providerId ?? "codex",
          providerInstanceId: input.providerInstanceId,
          nativeId: "thread-copy-1",
        };
      },
    });

    companion.setEngineStatus({
      connected: true,
      providers: [
        {
          instanceId: "claude:work",
          providerId: "claudeAgent",
          label: "Claude Work",
          setupMode: "existing",
          enabled: false,
          status: "disabled",
        },
        {
          instanceId: "codex:default",
          providerId: "codex",
          label: "Codex Default",
          setupMode: "existing",
          enabled: true,
          status: "ready",
          defaultModel: "gpt-5.4",
        },
        {
          instanceId: "codex:limited",
          providerId: "codex",
          label: "Codex Limited",
          setupMode: "existing",
          enabled: true,
          status: "rate_limited",
          rateLimitResetAt: "2099-05-01T12:00:00.000Z",
        },
        {
          instanceId: "claude:signedout",
          providerId: "claudeAgent",
          label: "Claude Signed Out",
          setupMode: "managed",
          enabled: true,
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
          key: disabledSourceKey,
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          capabilities: ["prompt", "settle"],
          title: "Disabled thread",
          model: "claude-sonnet-4-6",
        },
        {
          key: historicalSourceKey,
          coverage: "historical",
          freshness: "unknown",
          execution: "unknown",
          attention: [],
          capabilities: ["resume"],
          title: "Historical thread",
          model: "gpt-5.4",
        },
      ],
    });

    const sourceId = formatSubjectKey(disabledSourceKey);

    // 1. Stale target: disabled account rejected with zero handoff calls
    const disabledTargetResp = await handleDaemonRequest(companion, {
      command: "handoff",
      subjectId: sourceId,
      prompt: "Continue please",
      instanceId: "claude:work",
      providerId: "claudeAgent",
    });
    expect(disabledTargetResp.ok).toBe(false);
    expect(disabledTargetResp.error).toMatch(/disabled/i);
    expect(handoffCalls).toBe(0);

    // 2. Stale target: rate-limited account rejected without silent rerouting
    const limitedTargetResp = await handleDaemonRequest(companion, {
      command: "handoff",
      subjectId: sourceId,
      prompt: "Continue please",
      instanceId: "codex:limited",
      providerId: "codex",
    });
    expect(limitedTargetResp.ok).toBe(false);
    expect(limitedTargetResp.error).toMatch(/usage limit/i);
    expect(handoffCalls).toBe(0);

    // 3. Stale target: unauthenticated account rejected
    const unauthTargetResp = await handleDaemonRequest(companion, {
      command: "handoff",
      subjectId: sourceId,
      prompt: "Continue please",
      instanceId: "claude:signedout",
    });
    expect(unauthTargetResp.ok).toBe(false);
    expect(unauthTargetResp.error).toMatch(/signed out/i);
    expect(handoffCalls).toBe(0);

    // 4. Stale target: removed/unknown instance rejected
    const missingTargetResp = await handleDaemonRequest(companion, {
      command: "handoff",
      subjectId: sourceId,
      prompt: "Continue please",
      instanceId: "codex:deleted",
    });
    expect(missingTargetResp.ok).toBe(false);
    expect(missingTargetResp.error).toMatch(/not available/i);
    expect(handoffCalls).toBe(0);

    // 5. Provider mismatch rejected
    const mismatchResp = await handleDaemonRequest(companion, {
      command: "handoff",
      subjectId: sourceId,
      prompt: "Continue please",
      instanceId: "codex:default",
      providerId: "claudeAgent",
    });
    expect(mismatchResp.ok).toBe(false);
    expect(mismatchResp.error).toMatch(/uses provider/i);
    expect(handoffCalls).toBe(0);

    // 6. Empty prompt rejected at protocol boundary
    const emptyPromptResp = await handleDaemonRequest(companion, {
      command: "handoff",
      subjectId: sourceId,
      prompt: "   ",
      instanceId: "codex:default",
    });
    expect(emptyPromptResp.ok).toBe(false);
    expect(handoffCalls).toBe(0);

    // 6b. Empty provider list must never bypass target readiness validation
    companion.setEngineStatus({ connected: true, providers: [] });
    const emptyProvidersResp = await handleDaemonRequest(companion, {
      command: "handoff",
      subjectId: sourceId,
      prompt: "Continue please",
      instanceId: "codex:default",
    });
    expect(emptyProvidersResp.ok).toBe(false);
    expect(emptyProvidersResp.error).toMatch(/not available/i);
    expect(handoffCalls).toBe(0);

    // Restore providers for success checks
    companion.setEngineStatus({
      connected: true,
      providers: [
        {
          instanceId: "claude:work",
          providerId: "claudeAgent",
          label: "Claude Work",
          setupMode: "existing",
          enabled: false,
          status: "disabled",
        },
        {
          instanceId: "codex:default",
          providerId: "codex",
          label: "Codex Default",
          setupMode: "existing",
          enabled: true,
          status: "ready",
          defaultModel: "gpt-5.4",
        },
      ],
    });

    // 7. Valid ready target succeeds for both managed and historical threads
    const okManaged = await handleDaemonRequest(companion, {
      command: "handoff",
      subjectId: sourceId,
      prompt: "Continue on default",
      instanceId: "codex:default",
      providerId: "codex",
      model: "gpt-5.4",
    });
    expect(okManaged.ok).toBe(true);
    expect(okManaged.result).toMatchObject({
      type: "handed_off",
      sourceSubjectId: sourceId,
      subjectKey: {
        providerId: "codex",
        providerInstanceId: "codex:default",
        nativeId: "thread-copy-1",
      },
    });
    expect(handoffCalls).toBe(1);

    const okHistorical = await handleDaemonRequest(companion, {
      command: "handoff",
      subjectId: formatSubjectKey(historicalSourceKey),
      prompt: "Continue historical thread",
      instanceId: "codex:default",
    });
    expect(okHistorical.ok).toBe(true);
    expect(handoffCalls).toBe(2);
  });

  it("propagates failures at fork, switch, and send boundaries without silent rerouting or duplicate delivery", async () => {
    for (const stage of ["fork", "switch", "send"] as const) {
      const companion = createCompanion();
      activeDisposers.push(() => companion.dispose());

      const calls: string[] = [];
      companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
        handoff: async (input) => {
          calls.push(`fork:${input.subjectKey.nativeId}`);
          if (stage === "fork") {
            throw new Error("Simulated fork failure");
          }
          calls.push(`switch:${input.providerInstanceId}:${input.model ?? ""}`);
          if (stage === "switch") {
            throw new Error("Simulated provider switch failure");
          }
          calls.push(`send:${input.prompt}`);
          if (stage === "send") {
            throw new Error("Simulated message delivery failure");
          }
          return {
            ...input.subjectKey,
            providerInstanceId: input.providerInstanceId,
            nativeId: "never-reached",
          };
        },
      });

      companion.setEngineStatus({
        connected: true,
        providers: [
          {
            instanceId: "claude:work",
            providerId: "claudeAgent",
            setupMode: "existing",
            enabled: false,
            status: "disabled",
          },
          {
            instanceId: "codex:default",
            providerId: "codex",
            setupMode: "existing",
            enabled: true,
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
            key: disabledSourceKey,
            coverage: "managed",
            freshness: "current",
            execution: "idle",
            attention: [],
            capabilities: ["prompt"],
            title: "Original thread",
          },
        ],
      });

      const resp = await handleDaemonRequest(companion, {
        command: "handoff",
        subjectId: formatSubjectKey(disabledSourceKey),
        prompt: "Keep my draft safe",
        instanceId: "codex:default",
        model: "gpt-5.4",
      });
      expect(resp.ok).toBe(false);
      expect(resp.error).toContain(stage === "fork" ? "fork" : stage === "switch" ? "switch" : "delivery");
      if (stage === "fork") {
        expect(calls).toEqual(["fork:thread-disabled-1"]);
      } else if (stage === "switch") {
        expect(calls).toEqual(["fork:thread-disabled-1", "switch:codex:default:gpt-5.4"]);
      } else {
        expect(calls).toEqual([
          "fork:thread-disabled-1",
          "switch:codex:default:gpt-5.4",
          "send:Keep my draft safe",
        ]);
      }
      // Original subject remains intact in snapshot
      expect(companion.getSnapshot().subjects).toHaveLength(1);
      expect(companion.getSnapshot().subjects[0]?.id).toBe(formatSubjectKey(disabledSourceKey));
    }
  });

  it("executes a real engine handoff fork -> switch -> send-once journey preserving original history", async () => {
    const homeDir = await makeTempDir("tomigarchy-handoff-home-");
    const workDir = await makeTempDir("tomigarchy-handoff-work-");
    await NodeFS.mkdir(NodePath.join(homeDir, ".config/tomigarchy"), { recursive: true });
    await NodeFS.writeFile(NodePath.join(workDir, "README.md"), "# handoff test\n", "utf8");
    const scenarioPath = NodePath.join(homeDir, "fake-codex-scenario.json");
    await NodeFS.writeFile(
      scenarioPath,
      JSON.stringify({
        account: { type: "chatgpt", email: "handoff@example.com", planType: "plus" },
      }),
    );

    await NodeFS.writeFile(
      NodePath.join(homeDir, ".config/tomigarchy/settings.json"),
      JSON.stringify({
        providerInstances: {
          "codex-a": {
            driver: "codex",
            displayName: "Codex A",
            enabled: true,
            environment: [
              { name: "TOMIGARCHY_FAKE_CODEX_SCENARIO", value: scenarioPath, sensitive: false },
            ],
            config: { binaryPath: FAKE_CODEX_BIN },
          },
          "codex-b": {
            driver: "codex",
            displayName: "Codex B",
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
        cwd: workDir,
      },
    });
    activeDisposers.push(() => runtime.dispose());

    await waitForSnapshot(
      runtime,
      (s) =>
        s.engine.connected &&
        Boolean(s.engine.providers?.some((p) => p.instanceId === "codex-a" && p.status === "ready")) &&
        Boolean(s.engine.providers?.some((p) => p.instanceId === "codex-b" && p.status === "ready")),
    );

    // Start a real chat on codex-a and wait for its first turn to complete
    const startResp = await handleDaemonRequest(runtime.companion, {
      command: "start",
      providerId: "codex",
      providerInstanceId: "codex-a",
      cwd: workDir,
      prompt: "Initial context message",
      title: "Handoff source thread",
    });
    expect(startResp.ok).toBe(true);
    const startResult = startResp.result as { subjectKey: SubjectKey };
    const sourceSubjectId = formatSubjectKey(startResult.subjectKey);

    await waitForSnapshot(runtime, (s) => {
      const subj = s.subjects.find((item) => item.id === sourceSubjectId);
      return Boolean(subj && subj.execution === "idle" && subj.unreadOutcome?.result === "completed");
    });

    const sourceHistoryBefore = await handleDaemonRequest(runtime.companion, {
      command: "getHistory",
      subjectId: sourceSubjectId,
    });
    expect(sourceHistoryBefore.ok).toBe(true);
    const sourceEntriesBefore = (sourceHistoryBefore.history as { entries: Array<any> }).entries;
    const beforeCount = runtime.companion.getSnapshot().subjects.length;

    // Disable codex-a so the source chat becomes unavailable
    const disableA = await handleDaemonRequest(runtime.companion, {
      command: "mutateProviderInstance",
      operation: "upsert",
      providerId: "codex",
      instanceId: "codex-a",
      displayName: "Codex A",
      setupMode: "existing",
      binaryPath: FAKE_CODEX_BIN,
      enabled: false,
    });
    expect(disableA.ok).toBe(true);

    await waitForSnapshot(
      runtime,
      (s) => Boolean(s.engine.providers?.some((p) => p.instanceId === "codex-a" && p.status === "disabled")),
    );

    // Opening/reading history makes NO copy
    const inspectAgain = await handleDaemonRequest(runtime.companion, {
      command: "getHistory",
      subjectId: sourceSubjectId,
    });
    expect(inspectAgain.ok).toBe(true);
    expect(runtime.companion.getSnapshot().subjects.length).toBe(beforeCount);

    // Stale/removed model must be rejected BEFORE forking (thread count unchanged)
    const staleModelResp = await handleDaemonRequest(runtime.companion, {
      command: "handoff",
      subjectId: sourceSubjectId,
      prompt: "Should not fork with stale model",
      instanceId: "codex-b",
      providerId: "codex",
      model: "nonexistent-stale-model-999",
    });
    expect(staleModelResp.ok).toBe(false);
    expect(staleModelResp.error).toMatch(/no longer available/i);
    expect(runtime.companion.getSnapshot().subjects.length).toBe(beforeCount);

    // Handoff to ready codex-b: fork -> switch -> send once
    const handoffResp = await handleDaemonRequest(runtime.companion, {
      command: "handoff",
      subjectId: sourceSubjectId,
      prompt: "Continue on Codex B",
      instanceId: "codex-b",
      providerId: "codex",
      model: "gpt-5.4",
    });
    expect(handoffResp.ok).toBe(true);
    const handoffResult = handoffResp.result as {
      type: string;
      subjectId: string;
      subjectKey: SubjectKey;
    };
    expect(handoffResult.type).toBe("handed_off");
    const copySubjectId = handoffResult.subjectId;
    expect(copySubjectId).not.toBe(sourceSubjectId);
    expect(handoffResult.subjectKey.providerInstanceId).toBe("codex-b");

    // Wait for the copy turn to complete
    await waitForSnapshot(runtime, (s) => {
      const copy = s.subjects.find((item) => item.id === copySubjectId);
      return Boolean(copy && copy.execution === "idle" && copy.unreadOutcome?.result === "completed");
    });

    // Verify copy has both the forked history AND exactly one new handoff message
    const copyHistoryResp = await handleDaemonRequest(runtime.companion, {
      command: "getHistory",
      subjectId: copySubjectId,
    });
    expect(copyHistoryResp.ok).toBe(true);
    const copyEntries = (copyHistoryResp.history as { entries: Array<any> }).entries;
    const copyUserMessages = copyEntries.filter((e) => e.kind === "user_message");
    expect(copyUserMessages.some((e) => String(e.summary ?? "").includes("Initial context message"))).toBe(true);
    const handoffDeliveries = copyUserMessages.filter((e) =>
      String(e.summary ?? "").includes("Continue on Codex B"),
    );
    expect(handoffDeliveries).toHaveLength(1);

    // Verify original chat history is untouched and did not receive the new prompt
    const sourceHistoryAfter = await handleDaemonRequest(runtime.companion, {
      command: "getHistory",
      subjectId: sourceSubjectId,
    });
    expect(sourceHistoryAfter.ok).toBe(true);
    const sourceEntriesAfter = (sourceHistoryAfter.history as { entries: Array<any> }).entries;
    const sourceUserMessagesAfter = sourceEntriesAfter.filter((e) => e.kind === "user_message");
    expect(
      sourceUserMessagesAfter.some((e) => String(e.summary ?? "").includes("Continue on Codex B")),
    ).toBe(false);
    expect(sourceEntriesAfter.length).toBe(sourceEntriesBefore.length);
  }, 90_000);
});

describe("Issue #150: Choose a handoff account, model and thinking level", () => {
  it("projects model catalogs with selectable thinking levels while omitting prompt-injected and unsupported levels", () => {
    const status = mapServerProviderToCompanionStatus({
      instanceId: "claude:personal",
      driver: "claudeAgent",
      displayName: "Claude Personal",
      enabled: true,
      status: "ready",
      installed: true,
      models: [
        {
          slug: "claude-sonnet-4-6",
          name: "Claude Sonnet 4.6",
          shortName: "Sonnet 4.6",
          isDefault: true,
          capabilities: {
            optionDescriptors: [
              {
                id: "effort",
                label: "Effort",
                type: "select",
                role: "reasoning",
                currentValue: "medium",
                promptInjectedValues: ["ultrathink"],
                options: [
                  { id: "low", label: "Low" },
                  { id: "medium", label: "Medium", isDefault: true },
                  { id: "high", label: "High" },
                  { id: "ultrathink", label: "Ultrathink" },
                ],
              },
            ],
          },
        },
        {
          slug: "claude-haiku-4-5",
          name: "Claude Haiku 4.5",
          shortName: "Haiku 4.5",
          capabilities: {
            optionDescriptors: [],
          },
        },
      ],
    });

    expect(status.defaultModel).toBe("claude-sonnet-4-6");
    expect(status.models).toEqual([
      {
        slug: "claude-sonnet-4-6",
        name: "Claude Sonnet 4.6",
        shortName: "Sonnet 4.6",
        isDefault: true,
        thinkingLevels: [
          { id: "low", label: "Low" },
          { id: "medium", label: "Medium", isDefault: true },
          { id: "high", label: "High" },
        ],
        defaultThinking: "medium",
      },
      {
        slug: "claude-haiku-4-5",
        name: "Claude Haiku 4.5",
        shortName: "Haiku 4.5",
      },
    ]);
  });

  it("delivers the exact chosen account, model and thinking level without mutating global default settings", async () => {
    const companion = createCompanion();
    activeDisposers.push(() => companion.dispose());

    const captured: Array<{
      providerInstanceId: string;
      providerId?: string;
      model?: string;
      thinking?: string;
      prompt: string;
    }> = [];

    companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      handoff: async (input) => {
        captured.push({
          providerInstanceId: input.providerInstanceId,
          ...(input.providerId !== undefined ? { providerId: input.providerId } : {}),
          ...(input.model !== undefined ? { model: input.model } : {}),
          ...(input.thinking !== undefined ? { thinking: input.thinking } : {}),
          prompt: input.prompt,
        });
        return {
          environmentId: "env-local",
          kind: "agent-thread",
          providerId: input.providerId ?? "claudeAgent",
          providerInstanceId: input.providerInstanceId,
          nativeId: "thread-copy-150",
        };
      },
    });

    companion.setEngineStatus({
      connected: true,
      providers: [
        {
          instanceId: "claude:work",
          providerId: "claudeAgent",
          label: "Claude Work",
          setupMode: "existing",
          enabled: false,
          status: "disabled",
        },
        {
          instanceId: "codex:default",
          providerId: "codex",
          label: "Codex Default",
          setupMode: "existing",
          enabled: true,
          status: "ready",
          defaultModel: "gpt-5.4",
        },
        {
          instanceId: "claude:personal",
          providerId: "claudeAgent",
          label: "Claude Personal",
          setupMode: "existing",
          enabled: true,
          status: "ready",
          defaultModel: "claude-sonnet-4-6",
        },
      ],
    });

    await companion.dispatch({
      type: "setDefaultProviderInstance",
      providerInstanceId: "codex:default",
    });

    const sourceKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "claudeAgent",
      providerInstanceId: "claude:work",
      nativeId: "thread-disabled-150",
    };

    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: sourceKey,
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          capabilities: ["prompt", "settle"],
          title: "Disabled thread",
          model: "claude-sonnet-4-5",
        },
      ],
    });

    const sourceId = formatSubjectKey(sourceKey);
    const resp = await handleDaemonRequest(companion, {
      command: "handoff",
      subjectId: sourceId,
      prompt: "Continue on explicit choice",
      instanceId: "claude:personal",
      providerId: "claudeAgent",
      model: "claude-opus-4-6",
      thinking: "high",
    });

    expect(resp.ok).toBe(true);
    expect(captured).toEqual([
      {
        providerInstanceId: "claude:personal",
        providerId: "claudeAgent",
        model: "claude-opus-4-6",
        thinking: "high",
        prompt: "Continue on explicit choice",
      },
    ]);
    // Global default account remains unchanged
    expect(companion.getSettings().defaultProviderInstanceId).toBe("codex:default");
    expect(companion.getSnapshot().settings?.defaultProviderInstanceId).toBe("codex:default");

    // Now disable the chosen target before Send -> rejected cleanly with zero calls and no rerouting
    companion.setEngineStatus({
      connected: true,
      providers: [
        {
          instanceId: "claude:work",
          providerId: "claudeAgent",
          label: "Claude Work",
          setupMode: "existing",
          enabled: false,
          status: "disabled",
        },
        {
          instanceId: "codex:default",
          providerId: "codex",
          label: "Codex Default",
          setupMode: "existing",
          enabled: true,
          status: "ready",
          defaultModel: "gpt-5.4",
        },
        {
          instanceId: "claude:personal",
          providerId: "claudeAgent",
          label: "Claude Personal",
          setupMode: "existing",
          enabled: false,
          status: "disabled",
        },
      ],
    });

    const disabledResp = await handleDaemonRequest(companion, {
      command: "handoff",
      subjectId: sourceId,
      prompt: "Should not reroute",
      instanceId: "claude:personal",
      providerId: "claudeAgent",
      model: "claude-opus-4-6",
      thinking: "high",
    });
    expect(disabledResp.ok).toBe(false);
    expect(disabledResp.error).toMatch(/disabled/i);
    expect(captured).toHaveLength(1);
    expect(companion.getSettings().defaultProviderInstanceId).toBe("codex:default");
  });

  it("real engine handoff validates thinking levels before forking and delivers explicit model + thinking without altering default", async () => {
    const homeDir = await makeTempDir("tomigarchy-handoff-150-home-");
    const workDir = await makeTempDir("tomigarchy-handoff-150-work-");
    await NodeFS.mkdir(NodePath.join(homeDir, ".config/tomigarchy"), { recursive: true });
    await NodeFS.writeFile(NodePath.join(workDir, "README.md"), "# handoff 150 test\n", "utf8");
    const scenarioPath = NodePath.join(homeDir, "fake-codex-scenario.json");
    await NodeFS.writeFile(
      scenarioPath,
      JSON.stringify({
        account: { type: "chatgpt", email: "handoff150@example.com", planType: "plus" },
      }),
    );

    await NodeFS.writeFile(
      NodePath.join(homeDir, ".config/tomigarchy/settings.json"),
      JSON.stringify({
        providerInstances: {
          "codex-a": {
            driver: "codex",
            displayName: "Codex A",
            enabled: true,
            environment: [
              { name: "TOMIGARCHY_FAKE_CODEX_SCENARIO", value: scenarioPath, sensitive: false },
            ],
            config: { binaryPath: FAKE_CODEX_BIN },
          },
          "codex-b": {
            driver: "codex",
            displayName: "Codex B",
            enabled: true,
            environment: [
              { name: "TOMIGARCHY_FAKE_CODEX_SCENARIO", value: scenarioPath, sensitive: false },
            ],
            config: { binaryPath: FAKE_CODEX_BIN },
          },
          "codex-default": {
            driver: "codex",
            displayName: "Codex Default",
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
        cwd: workDir,
      },
    });
    activeDisposers.push(() => runtime.dispose());

    const readySnap = await waitForSnapshot(
      runtime,
      (s) =>
        s.engine.connected &&
        Boolean(s.engine.providers?.some((p) => p.instanceId === "codex-a" && p.status === "ready")) &&
        Boolean(s.engine.providers?.some((p) => p.instanceId === "codex-b" && p.status === "ready" && (p.models?.length ?? 0) > 0)) &&
        Boolean(s.engine.providers?.some((p) => p.instanceId === "codex-default" && p.status === "ready")),
      30_000,
    );

    // Verify snapshot exposes models and thinkingLevels for codex-b
    const codexB = readySnap.engine.providers?.find((p) => p.instanceId === "codex-b");
    expect(codexB?.models?.length).toBeGreaterThan(0);
    const modelWithThinking = codexB?.models?.find((m) => (m.thinkingLevels?.length ?? 0) > 0);
    expect(modelWithThinking).toBeDefined();
    const chosenModel = modelWithThinking!.slug;
    const chosenThinking = modelWithThinking!.thinkingLevels![modelWithThinking!.thinkingLevels!.length - 1]!.id;

    // Pin global default to "codex-default" so we can verify choosing codex-b does not change it
    const setDef = await handleDaemonRequest(runtime.companion, {
      command: "setDefaultProviderInstance",
      providerInstanceId: "codex-default",
    });
    expect(setDef.ok).toBe(true);

    // Start a session on codex-a
    const startResp = await handleDaemonRequest(runtime.companion, {
      command: "start",
      cwd: workDir,
      providerId: "codex",
      providerInstanceId: "codex-a",
      prompt: "Seed context for #150",
    });
    expect(startResp.ok).toBe(true);
    const sourceKey = (startResp.result as { subjectKey: SubjectKey }).subjectKey;
    const sourceSubjectId = formatSubjectKey(sourceKey);

    await waitForSnapshot(runtime, (s) => {
      const subj = s.subjects.find((item) => item.id === sourceSubjectId);
      return Boolean(subj && subj.execution === "idle" && subj.unreadOutcome?.result === "completed");
    });

    // Disable codex-a
    const disableA = await handleDaemonRequest(runtime.companion, {
      command: "mutateProviderInstance",
      operation: "upsert",
      providerId: "codex",
      instanceId: "codex-a",
      displayName: "Codex A",
      enabled: false,
    });
    expect(disableA.ok).toBe(true);
    await waitForSnapshot(runtime, (s) =>
      Boolean(s.engine.providers?.some((p) => p.instanceId === "codex-a" && p.status === "disabled")),
    );

    const beforeCount = runtime.companion.getSnapshot().subjects.length;

    // Unsupported thinking level must be rejected BEFORE forking
    const badThinkingResp = await handleDaemonRequest(runtime.companion, {
      command: "handoff",
      subjectId: sourceSubjectId,
      prompt: "Should not fork with invalid thinking",
      instanceId: "codex-b",
      providerId: "codex",
      model: chosenModel,
      thinking: "unsupported-level-999",
    });
    expect(badThinkingResp.ok).toBe(false);
    expect(badThinkingResp.error).toMatch(/unsupported thinking level/i);
    expect(runtime.companion.getSnapshot().subjects.length).toBe(beforeCount);

    // Valid explicit non-default account + model + supported thinking level succeeds
    const okResp = await handleDaemonRequest(runtime.companion, {
      command: "handoff",
      subjectId: sourceSubjectId,
      prompt: "Continue with explicit thinking",
      instanceId: "codex-b",
      providerId: "codex",
      model: chosenModel,
      thinking: chosenThinking,
    });
    expect(okResp.ok).toBe(true);
    const okResult = okResp.result as { subjectId: string; subjectKey: SubjectKey };
    expect(okResult.subjectKey.providerInstanceId).toBe("codex-b");

    const afterSnap = await waitForSnapshot(runtime, (s) => {
      const copy = s.subjects.find((item) => item.id === okResult.subjectId);
      return Boolean(copy && copy.execution === "idle" && copy.unreadOutcome?.result === "completed");
    });
    const copySubject = afterSnap.subjects.find((item) => item.id === okResult.subjectId);
    expect(copySubject?.model).toBe(chosenModel);
    expect(afterSnap.settings?.defaultProviderInstanceId).toBe("codex-default");
  }, 90_000);
});
