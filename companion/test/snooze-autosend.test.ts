import * as FS from "node:fs";
import * as OS from "node:os";
import * as Path from "node:path";
import { afterEach, describe, expect, it } from "vite-plus/test";

import {
  CompanionCommandError,
  createCompanion,
  formatSubjectKey,
  handleDaemonRequest,
  T3_ENGINE_SOURCE_ID,
  type CompanionLogEntry,
  type CompanionProviderStatus,
  type SourceSubjectObservation,
  type SubjectKey,
} from "../src/index.ts";

const tempDirs: string[] = [];

function makeTempDir(prefix: string): string {
  const dir = FS.mkdtempSync(Path.join(OS.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

async function flushMicrotasks(ticks = 6): Promise<void> {
  for (let i = 0; i < ticks; i += 1) {
    await Promise.resolve();
  }
}

afterEach(() => {
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop()!;
    FS.rmSync(dir, { recursive: true, force: true });
  }
});

describe("Issue #152: Auto-send one queued draft on the original account", () => {
  const threadKey: SubjectKey = {
    environmentId: "env-local",
    kind: "agent-thread",
    providerId: "claudeAgent",
    providerInstanceId: "claude:work",
    nativeId: "thread-autosend-1",
  };
  const threadId = formatSubjectKey(threadKey);

  function makeObservation(
    overrides: Partial<SourceSubjectObservation> = {},
  ): SourceSubjectObservation {
    return {
      key: threadKey,
      coverage: "managed",
      freshness: "current",
      execution: "idle",
      turnOutcome: { turnId: "turn-1", result: "failed" },
      attention: [
        {
          requestId: "approval-unrelated",
          kind: "approval",
          turnId: "turn-1",
          live: true,
          summary: "Pending manual approval",
        },
      ],
      capabilities: ["prompt", "approve", "settle"],
      title: "Auto-send test thread",
      ...overrides,
    };
  }

  function makeRateLimitedProviders(resetAt?: string): CompanionProviderStatus[] {
    return [
      {
        instanceId: "claude:work",
        providerId: "claudeAgent",
        label: "Claude Work",
        setupMode: "existing",
        enabled: true,
        status: "rate_limited",
        ...(resetAt !== undefined ? { rateLimitResetAt: resetAt } : {}),
      },
      {
        instanceId: "codex:alt",
        providerId: "codex",
        label: "Codex Alt",
        setupMode: "existing",
        enabled: true,
        status: "ready",
      },
    ];
  }

  function makeReadyProviders(): CompanionProviderStatus[] {
    return [
      {
        instanceId: "claude:work",
        providerId: "claudeAgent",
        label: "Claude Work",
        setupMode: "existing",
        enabled: true,
        status: "ready",
      },
      {
        instanceId: "codex:alt",
        providerId: "codex",
        label: "Codex Alt",
        setupMode: "existing",
        enabled: true,
        status: "ready",
      },
    ];
  }

  it("AC1: requires a non-empty draft, locks draft edits while queued, keeps draft private, and restores editing on Cancel send", async () => {
    const dir = makeTempDir("tomigarchy-autosend-ac1-");
    const stateFile = Path.join(dir, "companion.json");
    const snapshotFile = Path.join(dir, "snapshot.json");
    const logs: CompanionLogEntry[] = [];
    const promptCalls: Array<{ key: SubjectKey; text: string }> = [];

    const companion = createCompanion({
      stateFile,
      snapshotFile,
      onLog: (entry) => logs.push(entry),
    });

    try {
      companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
        prompt: async (key, text) => {
          promptCalls.push({ key, text });
        },
      });
      companion.setEngineStatus({
        connected: true,
        providers: makeRateLimitedProviders("2099-06-01T12:00:00.000Z"),
      });
      companion.ingestSourceSnapshot({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch: 1,
        sequence: 1,
        subjects: [makeObservation()],
      });

      // Empty or whitespace-only draft is rejected
      await expect(
        companion.dispatch({
          type: "snooze",
          subjectKey: threadKey,
          mode: "auto_send",
          draft: "   \n  ",
        }),
      ).rejects.toThrowError(CompanionCommandError);

      // Explicit Auto-send with non-empty draft succeeds via daemon protocol too
      const secretDraft = "Please continue the refactor with token=sk-secret-999";
      const snoozeResp = await handleDaemonRequest(companion, {
        command: "snooze",
        subjectId: threadId,
        mode: "auto_send",
        draft: secretDraft,
      });
      expect(snoozeResp.ok).toBe(true);

      const subj = companion.getSnapshot().subjects.find((s) => s.id === threadId);
      expect(subj?.snooze?.mode).toBe("auto_send");
      expect(subj?.snooze?.status).toBe("active");
      expect(subj?.snooze?.hasDraft).toBe(true);
      // Suppresses rate-limit remediation while keeping unrelated approval visible
      expect(subj?.attention.some((a) => a.kind === "remediation")).toBe(false);
      expect(subj?.attention.some((a) => a.requestId === "approval-unrelated")).toBe(true);

      // Privacy: draft must never appear in public snapshot.json or logs
      expect(FS.readFileSync(snapshotFile, "utf8")).not.toContain(secretDraft);
      expect(JSON.stringify(logs)).not.toContain(secretDraft);

      // Draft cannot be silently mutated while Auto-send is active
      await expect(
        companion.dispatch({
          type: "updateSnoozeDraft",
          subjectKey: threadKey,
          draft: "mutated draft",
        }),
      ).rejects.toThrowError(CompanionCommandError);

      // Cancel send restores editing with exact queued draft preserved and no send
      const cancelResult = await companion.dispatch({
        type: "cancelSnooze",
        subjectKey: threadKey,
      });
      expect(cancelResult.type).toBe("snooze_cancelled");
      if (cancelResult.type === "snooze_cancelled") {
        expect(cancelResult.snooze.status).toBe("cancelled");
        expect(cancelResult.snooze.cancelReason).toBe("user");
        expect(cancelResult.snooze.hasDraft).toBe(true);
      }
      expect(companion.getSnoozeDraft(threadKey)?.draft).toBe(secretDraft);
      expect(promptCalls).toHaveLength(0);
    } finally {
      await companion.dispose();
    }
  });

  it("AC2: survives restart and offline reset, waits for confirmed readiness (never clock-only), and sends queued draft once on original thread and account with no fork/approve/switch", async () => {
    const dir = makeTempDir("tomigarchy-autosend-ac2-");
    const stateFile = Path.join(dir, "companion.json");
    const snapshotFile = Path.join(dir, "snapshot.json");
    const secretDraft = "Continue implementing step 2 cleanly.";

    const first = createCompanion({ stateFile, snapshotFile });
    try {
      first.setEngineStatus({
        connected: true,
        providers: makeRateLimitedProviders(undefined), // No known reset time
      });
      first.ingestSourceSnapshot({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch: 1,
        sequence: 1,
        subjects: [makeObservation()],
      });
      await first.dispatch({
        type: "snooze",
        subjectKey: threadKey,
        mode: "auto_send",
        draft: secretDraft,
      });
    } finally {
      await first.dispose();
    }

    // Reopen saved state in a fresh process (simulating reboot / daemon restart with offline reset)
    const promptCalls: Array<{ key: SubjectKey; text: string; options?: unknown }> = [];
    const forbiddenCalls: string[] = [];
    const recheckCalls: string[] = [];

    const second = createCompanion({ stateFile, snapshotFile });
    try {
      // Auto-send choice and draft survived restart unchanged
      const restoredSubj = second.getSnapshot().subjects.find((s) => s.id === threadId);
      expect(restoredSubj?.snooze?.mode).toBe("auto_send");
      expect(restoredSubj?.snooze?.status).toBe("active");
      expect(restoredSubj?.snooze?.hasDraft).toBe(true);
      expect(second.getSnoozeDraft(threadKey)?.draft).toBe(secretDraft);

      second.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
        prompt: async (key, text, opts) => {
          promptCalls.push({ key, text, options: opts });
        },
        fork: async () => {
          forbiddenCalls.push("fork");
          return threadKey;
        },
        handoff: async () => {
          forbiddenCalls.push("handoff");
          return threadKey;
        },
        approve: async () => {
          forbiddenCalls.push("approve");
        },
        answer: async () => {
          forbiddenCalls.push("answer");
        },
        recheckProvider: (instanceId) => {
          recheckCalls.push(instanceId);
        },
      });

      // 1. Clock-only "ready" status MUST NOT authorize sending, even if a subsequent
      //    setEngineStatus omits providers (e.g. connection or diagnostic update).
      second.setEngineStatus(
        { connected: true, providers: makeReadyProviders() },
        { providerStatusSource: "clock" },
      );
      second.setEngineStatus({ diagnostic: "stream heartbeat" });
      second.ingestSourceSnapshot({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch: 2,
        sequence: 1,
        subjects: [makeObservation()],
      });
      await flushMicrotasks();
      expect(promptCalls).toHaveLength(0);
      expect(recheckCalls).toContain("claude:work");

      // 2. Repeated rate_limited updates with extended reset time still do not send
      second.setEngineStatus({
        connected: true,
        providers: makeRateLimitedProviders("2099-06-01T14:00:00.000Z"),
      });
      await flushMicrotasks();
      expect(promptCalls).toHaveLength(0);

      // 3. Confirmed readiness delivers queued draft ONCE on original thread & account
      second.setEngineStatus(
        { connected: true, providers: makeReadyProviders() },
        { providerStatusSource: "confirmed" },
      );
      // Duplicate confirmed ready updates right away must not double-send
      second.setEngineStatus(
        { connected: true, providers: makeReadyProviders() },
        { providerStatusSource: "confirmed" },
      );
      await flushMicrotasks();

      expect(promptCalls).toHaveLength(1);
      expect(promptCalls[0]?.key).toEqual(threadKey);
      expect(promptCalls[0]?.text).toBe(secretDraft);
      expect(forbiddenCalls).toHaveLength(0);

      const delivered = second.getSnapshot().subjects.find((s) => s.id === threadId);
      expect(delivered?.snooze?.status).toBe("sent");
      expect(delivered?.snooze?.sentAt).toBeTruthy();
      expect(delivered?.snooze?.hasDraft).toBe(false);
    } finally {
      await second.dispose();
    }

    // Reopen AFTER delivery: completed delivery is never replayed
    const third = createCompanion({ stateFile, snapshotFile });
    try {
      const replayCalls: string[] = [];
      third.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
        prompt: async (_key, text) => {
          replayCalls.push(text);
        },
      });
      third.setEngineStatus(
        { connected: true, providers: makeReadyProviders() },
        { providerStatusSource: "confirmed" },
      );
      third.ingestSourceSnapshot({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch: 3,
        sequence: 1,
        subjects: [makeObservation()],
      });
      await flushMicrotasks();
      expect(replayCalls).toHaveLength(0);
      expect(third.getSnapshot().subjects.find((s) => s.id === threadId)?.snooze?.status).toBe(
        "sent",
      );
    } finally {
      await third.dispose();
    }
  });

  it("AC2 startup ordering: waits for fresh source snapshot when confirmed ready arrives before ingestSourceSnapshot", async () => {
    const dir = makeTempDir("tomigarchy-autosend-order-");
    const stateFile = Path.join(dir, "companion.json");
    const draft = "Send after snapshot syncs";

    const first = createCompanion({ stateFile });
    try {
      first.setEngineStatus({
        connected: true,
        providers: makeRateLimitedProviders("2099-06-01T12:00:00.000Z"),
      });
      first.ingestSourceSnapshot({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch: 1,
        sequence: 1,
        subjects: [makeObservation()],
      });
      await first.dispatch({
        type: "snooze",
        subjectKey: threadKey,
        mode: "auto_send",
        draft,
      });
    } finally {
      await first.dispose();
    }

    const second = createCompanion({ stateFile });
    try {
      const promptCalls: string[] = [];
      second.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
        prompt: async (_key, text) => {
          promptCalls.push(text);
        },
      });
      // Confirmed ready arrives while restored subject is still stale
      second.setEngineStatus(
        { connected: true, providers: makeReadyProviders() },
        { providerStatusSource: "confirmed" },
      );
      await flushMicrotasks();
      expect(promptCalls).toHaveLength(0);

      // Once fresh source snapshot arrives confirming unchanged thread, auto-send fires once
      second.ingestSourceSnapshot({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch: 2,
        sequence: 1,
        subjects: [makeObservation()],
      });
      await flushMicrotasks();
      expect(promptCalls).toEqual([draft]);
    } finally {
      await second.dispose();
    }
  });

  it("AC3: never replays cancelled or ambiguous/uncertain deliveries across restarts and preserves draft for review", async () => {
    const dir = makeTempDir("tomigarchy-autosend-ac3-uncertain-");
    const stateFile = Path.join(dir, "companion.json");
    const draft = "Do not duplicate this message";

    // Case 1: Ambiguous send result (prompt rejects)
    let attempts = 0;
    const first = createCompanion({ stateFile });
    try {
      first.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
        prompt: async () => {
          attempts += 1;
          throw new Error("socket closed before ack");
        },
      });
      first.setEngineStatus({
        connected: true,
        providers: makeRateLimitedProviders("2099-06-01T12:00:00.000Z"),
      });
      first.ingestSourceSnapshot({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch: 1,
        sequence: 1,
        subjects: [makeObservation()],
      });
      await first.dispatch({
        type: "snooze",
        subjectKey: threadKey,
        mode: "auto_send",
        draft,
      });

      // Trigger recovery -> prompt throws -> uncertain, draft preserved
      first.setEngineStatus(
        { connected: true, providers: makeReadyProviders() },
        { providerStatusSource: "confirmed" },
      );
      await flushMicrotasks();

      expect(attempts).toBe(1);
      const subj = first.getSnapshot().subjects.find((s) => s.id === threadId);
      expect(subj?.snooze?.status).toBe("uncertain");
      expect(subj?.snooze?.hasDraft).toBe(true);
      expect(first.getSnoozeDraft(threadKey)?.draft).toBe(draft);

      // Repeated ready updates must not retry
      first.setEngineStatus(
        { connected: true, providers: makeReadyProviders() },
        { providerStatusSource: "confirmed" },
      );
      await flushMicrotasks();
      expect(attempts).toBe(1);
    } finally {
      await first.dispose();
    }

    // Restart after uncertain delivery -> still uncertain, never retried, draft preserved
    const second = createCompanion({ stateFile });
    try {
      second.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
        prompt: async () => {
          attempts += 1;
        },
      });
      second.setEngineStatus(
        { connected: true, providers: makeReadyProviders() },
        { providerStatusSource: "confirmed" },
      );
      second.ingestSourceSnapshot({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch: 2,
        sequence: 1,
        subjects: [makeObservation()],
      });
      await flushMicrotasks();
      expect(attempts).toBe(1);
      expect(second.getSnapshot().subjects.find((s) => s.id === threadId)?.snooze?.status).toBe(
        "uncertain",
      );
      expect(second.getSnoozeDraft(threadKey)?.draft).toBe(draft);
    } finally {
      await second.dispose();
    }

    // Case 2: Crash mid-send (persisted status === "sending") -> restored as "uncertain", never retried
    const crashDir = makeTempDir("tomigarchy-autosend-crash-");
    const crashStateFile = Path.join(crashDir, "companion.json");
    const crashFirst = createCompanion({ stateFile: crashStateFile });
    try {
      let resolveStuckPrompt: (() => void) | undefined;
      crashFirst.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
        prompt: () =>
          new Promise<void>((resolve) => {
            resolveStuckPrompt = resolve;
          }),
      });
      crashFirst.setEngineStatus({
        connected: true,
        providers: makeRateLimitedProviders("2099-06-01T12:00:00.000Z"),
      });
      crashFirst.ingestSourceSnapshot({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch: 1,
        sequence: 1,
        subjects: [makeObservation()],
      });
      await crashFirst.dispatch({
        type: "snooze",
        subjectKey: threadKey,
        mode: "auto_send",
        draft,
      });
      crashFirst.setEngineStatus(
        { connected: true, providers: makeReadyProviders() },
        { providerStatusSource: "confirmed" },
      );
      expect(
        crashFirst.getSnapshot().subjects.find((s) => s.id === threadId)?.snooze?.status,
      ).toBe("sending");
      // Dispose without resolving prompt to simulate crash while in-flight
      void resolveStuckPrompt;
    } finally {
      await crashFirst.dispose();
    }

    const crashRecovered = createCompanion({ stateFile: crashStateFile });
    try {
      let retryCount = 0;
      crashRecovered.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
        prompt: async () => {
          retryCount += 1;
        },
      });
      expect(
        crashRecovered.getSnapshot().subjects.find((s) => s.id === threadId)?.snooze?.status,
      ).toBe("uncertain");
      expect(crashRecovered.getSnoozeDraft(threadKey)?.draft).toBe(draft);
      crashRecovered.setEngineStatus(
        { connected: true, providers: makeReadyProviders() },
        { providerStatusSource: "confirmed" },
      );
      crashRecovered.ingestSourceSnapshot({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch: 2,
        sequence: 1,
        subjects: [makeObservation()],
      });
      await flushMicrotasks();
      expect(retryCount).toBe(0);
    } finally {
      await crashRecovered.dispose();
    }
  });

  it("AC3: cancels Auto-send and preserves draft for review if account becomes disabled or chat changes", async () => {
    const draft = "Preserved draft for review";

    // Subcase A: Account becomes disabled -> re-enabling later must not send
    const dirA = makeTempDir("tomigarchy-autosend-disabled-");
    const compA = createCompanion({ stateFile: Path.join(dirA, "companion.json") });
    try {
      let sent = 0;
      compA.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
        prompt: async () => {
          sent += 1;
        },
      });
      compA.setEngineStatus({
        connected: true,
        providers: makeRateLimitedProviders("2099-06-01T12:00:00.000Z"),
      });
      compA.ingestSourceSnapshot({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch: 1,
        sequence: 1,
        subjects: [makeObservation()],
      });
      await compA.dispatch({
        type: "snooze",
        subjectKey: threadKey,
        mode: "auto_send",
        draft,
      });

      // Disable the account
      compA.setEngineStatus({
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
        ],
      });
      const disabledSubj = compA.getSnapshot().subjects.find((s) => s.id === threadId);
      expect(disabledSubj?.snooze?.status).toBe("cancelled");
      expect(disabledSubj?.snooze?.cancelReason).toBe("provider_disabled");
      expect(disabledSubj?.snooze?.hasDraft).toBe(true);
      expect(compA.getSnoozeDraft(threadKey)?.draft).toBe(draft);

      // Re-enable and mark ready -> must NOT send
      compA.setEngineStatus(
        { connected: true, providers: makeReadyProviders() },
        { providerStatusSource: "confirmed" },
      );
      await flushMicrotasks();
      expect(sent).toBe(0);
    } finally {
      await compA.dispose();
    }

    // Subcase B: Chat changes (new turn occurs before recovery)
    const dirB = makeTempDir("tomigarchy-autosend-changed-turn-");
    const compB = createCompanion({ stateFile: Path.join(dirB, "companion.json") });
    try {
      let sent = 0;
      compB.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
        prompt: async () => {
          sent += 1;
        },
      });
      compB.setEngineStatus({
        connected: true,
        providers: makeRateLimitedProviders("2099-06-01T12:00:00.000Z"),
      });
      compB.ingestSourceSnapshot({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch: 1,
        sequence: 1,
        subjects: [makeObservation()],
      });
      await compB.dispatch({
        type: "snooze",
        subjectKey: threadKey,
        mode: "auto_send",
        draft,
      });

      // A new turn occurs on the thread before recovery
      compB.ingestSourceEvent({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch: 1,
        sequence: 2,
        eventId: "evt-new-turn",
        kind: "subject.upsert",
        subject: makeObservation({
          currentTurnId: "turn-2",
          execution: "running",
        }),
      });
      const changedSubj = compB.getSnapshot().subjects.find((s) => s.id === threadId);
      expect(changedSubj?.snooze?.status).toBe("cancelled");
      expect(changedSubj?.snooze?.cancelReason).toBe("thread_changed");
      expect(compB.getSnoozeDraft(threadKey)?.draft).toBe(draft);

      // Recovery must NOT send
      compB.setEngineStatus(
        { connected: true, providers: makeReadyProviders() },
        { providerStatusSource: "confirmed" },
      );
      await flushMicrotasks();
      expect(sent).toBe(0);
    } finally {
      await compB.dispose();
    }

    // Subcase C: Chat is archived/settled while offline across restart
    const dirC = makeTempDir("tomigarchy-autosend-settled-");
    const stateFileC = Path.join(dirC, "companion.json");
    const compC1 = createCompanion({ stateFile: stateFileC });
    try {
      compC1.setEngineStatus({
        connected: true,
        providers: makeRateLimitedProviders("2099-06-01T12:00:00.000Z"),
      });
      compC1.ingestSourceSnapshot({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch: 1,
        sequence: 1,
        subjects: [makeObservation()],
      });
      await compC1.dispatch({
        type: "snooze",
        subjectKey: threadKey,
        mode: "auto_send",
        draft,
      });
    } finally {
      await compC1.dispose();
    }

    const compC2 = createCompanion({ stateFile: stateFileC });
    try {
      let sent = 0;
      compC2.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
        prompt: async () => {
          sent += 1;
        },
      });
      compC2.setEngineStatus(
        { connected: true, providers: makeReadyProviders() },
        { providerStatusSource: "confirmed" },
      );
      // Fresh snapshot reports the thread was settled while offline
      compC2.ingestSourceSnapshot({
        sourceId: T3_ENGINE_SOURCE_ID,
        epoch: 2,
        sequence: 1,
        subjects: [makeObservation({ settled: true })],
      });
      await flushMicrotasks();
      expect(sent).toBe(0);
      const settledSubj = compC2.getSnapshot().subjects.find((s) => s.id === threadId);
      expect(settledSubj?.snooze?.status).toBe("cancelled");
      expect(settledSubj?.snooze?.cancelReason).toBe("thread_changed");
      expect(compC2.getSnoozeDraft(threadKey)?.draft).toBe(draft);
    } finally {
      await compC2.dispose();
    }
  });
});
