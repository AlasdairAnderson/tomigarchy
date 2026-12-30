import { describe, expect, it, vi } from "vite-plus/test";

import {
  createSnoozeScheduler,
  normalizeStoredSnoozeRecord,
} from "../src/snoozeScheduler.ts";
import {
  formatSubjectKey,
  type CompanionProviderStatus,
  type SubjectKey,
  type WatchedSubject,
} from "../src/types.ts";

const subjectKey: SubjectKey = {
  environmentId: "local",
  kind: "agent-thread",
  providerId: "claudeAgent",
  providerInstanceId: "claude:work",
  nativeId: "thread-42",
};
const subjectId = formatSubjectKey(subjectKey);

function makeSubject(overrides: Partial<WatchedSubject> = {}): WatchedSubject {
  return {
    schemaVersion: 1,
    id: subjectId,
    key: subjectKey,
    kind: "agent-thread",
    coverage: "managed",
    freshness: "current",
    execution: "idle",
    attention: [],
    capabilities: ["prompt", "settle"],
    title: "Snooze target",
    ...overrides,
  };
}

const rateLimitedProvider: CompanionProviderStatus = {
  providerId: "claudeAgent",
  instanceId: "claude:work",
  label: "Claude Work",
  setupMode: "existing",
  enabled: true,
  status: "rate_limited",
  rateLimitResetAt: "2026-12-30T16:00:00.000Z",
};

const readyProvider: CompanionProviderStatus = {
  providerId: "claudeAgent",
  instanceId: "claude:work",
  label: "Claude Work",
  setupMode: "existing",
  enabled: true,
  status: "ready",
};

describe("snoozeScheduler", () => {
  it("downgrades persisted in-flight sending records to uncertain on restore without replaying", () => {
    const fixedNow = () => new Date("2026-12-30T15:00:00.000Z");
    const restored = normalizeStoredSnoozeRecord(
      {
        id: "snz-inflight",
        subjectKey,
        mode: "auto_send",
        status: "sending",
        providerInstanceId: "claude:work",
        draft: "Continue the refactor",
        createdAt: "2026-12-30T14:00:00.000Z",
        updatedAt: "2026-12-30T14:59:00.000Z",
      },
      fixedNow,
    );

    expect(restored).toBeDefined();
    expect(restored!.status).toBe("uncertain");
    expect(restored!.uncertainAt).toBe("2026-12-30T15:00:00.000Z");
    expect(restored!.failureReason).toContain("not retried");
    expect(restored!.draft).toBe("Continue the refactor");
  });

  it("triggers remind notifications only on confirmed provider recovery and marks delivery idempotently", () => {
    const scheduler = createSnoozeScheduler({
      now: () => new Date("2026-12-30T15:00:00.000Z"),
    });

    const summary = scheduler.snooze({
      subjectId,
      subject: makeSubject(),
      sourceId: "t3-engine",
      engineConnected: true,
      providers: [rateLimitedProvider],
      mode: "remind",
      draft: "Pick up where we left off",
    });
    expect(summary.status).toBe("active");
    expect(scheduler.hasBlockingSnooze(subjectId, "claude:work")).toBe(true);

    // Clock-only status update must not notify.
    const clockNotifications = scheduler.onEngineStatusUpdated({
      connected: true,
      providers: [readyProvider],
      providerStatusSource: "clock",
      getSubjectTitle: () => "Snooze target",
    });
    expect(clockNotifications).toHaveLength(0);
    expect(scheduler.getSummary(subjectId)?.status).toBe("active");

    // Confirmed status update notifies.
    const confirmedNotifications = scheduler.onEngineStatusUpdated({
      connected: true,
      providers: [readyProvider],
      providerStatusSource: "confirmed",
      getSubjectTitle: () => "Snooze target",
    });
    expect(confirmedNotifications).toHaveLength(1);
    expect(confirmedNotifications[0]!.subjectId).toBe(subjectId);
    expect(scheduler.getSummary(subjectId)?.status).toBe("notified");

    const firstDelivery = scheduler.markDelivered(subjectId, summary.id);
    expect(firstDelivery.changed).toBe(true);
    expect(firstDelivery.summary.reminderDelivered).toBe(true);

    const secondDelivery = scheduler.markDelivered(subjectId, summary.id);
    expect(secondDelivery.changed).toBe(false);

    scheduler.dispose();
  });

  it("dispatches auto_send once on confirmed recovery and transitions through sending to sent", async () => {
    let mutations = 0;
    const scheduler = createSnoozeScheduler({
      now: () => new Date("2026-12-30T15:00:00.000Z"),
      onMutated: () => {
        mutations += 1;
      },
    });

    scheduler.snooze({
      subjectId,
      subject: makeSubject(),
      sourceId: "t3-engine",
      engineConnected: true,
      providers: [rateLimitedProvider],
      mode: "auto_send",
      draft: "Resume work now",
    });

    scheduler.onEngineStatusUpdated({
      connected: true,
      providers: [readyProvider],
      providerStatusSource: "confirmed",
      getSubjectTitle: () => "Snooze target",
    });

    const promptHandler = vi.fn(async () => ({}));
    scheduler.tryDispatchReadyAutoSends({
      engineConnected: true,
      providers: [readyProvider],
      getSubjectDispatchTarget: (id) =>
        id === subjectId ? { subject: makeSubject(), promptHandler } : undefined,
    });

    expect(scheduler.getSummary(subjectId)?.status).toBe("sending");
    expect(mutations).toBe(1);

    await vi.waitFor(() => {
      expect(scheduler.getSummary(subjectId)?.status).toBe("sent");
    });
    expect(promptHandler).toHaveBeenCalledTimes(1);
    expect(promptHandler).toHaveBeenCalledWith(subjectKey, "Resume work now");
    expect(scheduler.getDraft(subjectKey)?.draft).toBe("");
    expect(mutations).toBe(2);

    scheduler.dispose();
  });

  it("cancels active auto_send when a manual prompt is sent or the provider is disabled", () => {
    const scheduler = createSnoozeScheduler({
      now: () => new Date("2026-12-30T15:00:00.000Z"),
    });

    scheduler.snooze({
      subjectId,
      subject: makeSubject(),
      sourceId: "t3-engine",
      engineConnected: true,
      providers: [rateLimitedProvider],
      mode: "auto_send",
      draft: "Queued text",
    });

    expect(scheduler.onBeforePrompt(subjectId)).toBe(true);
    expect(scheduler.getSummary(subjectId)?.status).toBe("cancelled");
    expect(scheduler.getSummary(subjectId)?.cancelReason).toBe("thread_changed");

    // Re-snooze and disable provider
    scheduler.snooze({
      subjectId,
      subject: makeSubject(),
      sourceId: "t3-engine",
      engineConnected: true,
      providers: [rateLimitedProvider],
      mode: "remind",
      draft: "Queued text",
    });
    scheduler.onEngineStatusUpdated({
      connected: true,
      providers: [{ ...rateLimitedProvider, enabled: false, status: "disabled" }],
      providerStatusSource: "confirmed",
      getSubjectTitle: () => "Snooze target",
    });
    expect(scheduler.getSummary(subjectId)?.status).toBe("cancelled");
    expect(scheduler.getSummary(subjectId)?.cancelReason).toBe("provider_disabled");

    scheduler.dispose();
  });

  it("does not mutate state or invoke onMutated when an in-flight auto-send settles after dispose()", async () => {
    let mutations = 0;
    const scheduler = createSnoozeScheduler({
      now: () => new Date("2026-12-30T15:00:00.000Z"),
      onMutated: () => {
        mutations += 1;
      },
    });

    scheduler.snooze({
      subjectId,
      subject: makeSubject(),
      sourceId: "t3-engine",
      engineConnected: true,
      providers: [rateLimitedProvider],
      mode: "auto_send",
      draft: "In-flight draft",
    });

    scheduler.onEngineStatusUpdated({
      connected: true,
      providers: [readyProvider],
      providerStatusSource: "confirmed",
      getSubjectTitle: () => "Snooze target",
    });

    let resolvePrompt!: () => void;
    const promptHandler = vi.fn(
      () =>
        new Promise<Record<string, never>>((resolve) => {
          resolvePrompt = () => resolve({});
        }),
    );

    scheduler.tryDispatchReadyAutoSends({
      engineConnected: true,
      providers: [readyProvider],
      getSubjectDispatchTarget: (id) =>
        id === subjectId ? { subject: makeSubject(), promptHandler } : undefined,
    });

    expect(scheduler.getSummary(subjectId)?.status).toBe("sending");
    expect(mutations).toBe(1);

    await vi.waitFor(() => {
      expect(promptHandler).toHaveBeenCalledTimes(1);
    });

    scheduler.dispose();
    resolvePrompt();
    await Promise.resolve();
    await Promise.resolve();

    expect(scheduler.getSummary(subjectId)?.status).toBe("sending");
    expect(mutations).toBe(1);
  });

  it("clears confirmed ready instances and cancels pending recheck timers on restore()", async () => {
    vi.useFakeTimers();
    try {
      const rechecked: string[] = [];
      const scheduler = createSnoozeScheduler({
        now: () => new Date("2026-12-30T15:00:00.000Z"),
        onRecheckProviders: (ids) => {
          rechecked.push(...ids);
        },
      });

      scheduler.snooze({
        subjectId,
        subject: makeSubject(),
        sourceId: "t3-engine",
        engineConnected: true,
        providers: [
          {
            ...rateLimitedProvider,
            rateLimitResetAt: "2026-12-30T15:00:05.000Z",
          },
        ],
        mode: "auto_send",
        draft: "Wait for reset",
      });

      // Mark provider as confirmed ready, then restore a fresh active auto_send snooze.
      scheduler.onEngineStatusUpdated({
        connected: true,
        providers: [readyProvider],
        providerStatusSource: "confirmed",
        getSubjectTitle: () => "Snooze target",
      });

      scheduler.restore([
        {
          id: "snz-restored",
          subjectKey,
          mode: "auto_send",
          status: "active",
          providerInstanceId: "claude:work",
          draft: "Restored draft",
          createdAt: "2026-12-30T15:00:00.000Z",
          updatedAt: "2026-12-30T15:00:00.000Z",
        },
      ]);

      // Pending timer from before restore() must not fire.
      await vi.advanceTimersByTimeAsync(10_000);
      expect(rechecked).toEqual([]);

      // Stale confirmedReadyInstances must be cleared, so auto-send does not dispatch until re-confirmed.
      const promptHandler = vi.fn(async () => ({}));
      scheduler.tryDispatchReadyAutoSends({
        engineConnected: true,
        providers: [readyProvider],
        getSubjectDispatchTarget: (id) =>
          id === subjectId ? { subject: makeSubject(), promptHandler } : undefined,
      });
      expect(promptHandler).not.toHaveBeenCalled();
      expect(scheduler.getSummary(subjectId)?.status).toBe("active");

      scheduler.dispose();
    } finally {
      vi.useRealTimers();
    }
  });
});
