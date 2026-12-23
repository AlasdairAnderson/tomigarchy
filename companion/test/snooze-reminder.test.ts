import * as FS from "node:fs";
import * as OS from "node:os";
import * as Path from "node:path";
import { afterEach, describe, expect, it } from "vite-plus/test";

import {
  CompanionCommandError,
  createCompanion,
  createT3ProviderAdmin,
  formatSubjectKey,
  handleDaemonRequest,
  T3_ENGINE_SOURCE_ID,
  type CompanionLogEntry,
  type CompanionProviderStatus,
  type CompanionReminderNotification,
  type ProviderStatusSource,
  type SubjectKey,
} from "../src/index.ts";

const tempDirs: string[] = [];

function makeTempDir(prefix: string): string {
  const dir = FS.mkdtempSync(Path.join(OS.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

afterEach(() => {
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop()!;
    FS.rmSync(dir, { recursive: true, force: true });
  }
});

describe("Issue #151: Snooze usage limit and remind me after recovery", () => {
  const threadAKey: SubjectKey = {
    environmentId: "env-local",
    kind: "agent-thread",
    providerId: "claudeAgent",
    providerInstanceId: "claude:work",
    nativeId: "thread-a",
  };
  const threadBKey: SubjectKey = {
    environmentId: "env-local",
    kind: "agent-thread",
    providerId: "claudeAgent",
    providerInstanceId: "claude:work",
    nativeId: "thread-b",
  };
  const disabledThreadKey: SubjectKey = {
    environmentId: "env-local",
    kind: "agent-thread",
    providerId: "codex",
    providerInstanceId: "codex:disabled",
    nativeId: "thread-disabled",
  };

  function seedSubjects(
    companion: ReturnType<typeof createCompanion>,
    epoch = 1,
  ) {
    companion.ingestSourceSnapshot({
      sourceId: T3_ENGINE_SOURCE_ID,
      epoch,
      sequence: 1,
      subjects: [
        {
          key: threadAKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-1",
          attention: [
            {
              requestId: "approval-1",
              kind: "approval",
              turnId: "turn-1",
              live: true,
              summary: "Run git status",
            },
          ],
          capabilities: ["prompt", "stop", "approve"],
          title: "Primary work thread",
        },
        {
          key: threadBKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-2",
          attention: [],
          capabilities: ["prompt", "stop"],
          title: "Second work thread",
        },
        {
          key: disabledThreadKey,
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          capabilities: ["prompt"],
          title: "Disabled account thread",
        },
      ],
    });
  }

  it("AC1: allows snooze without alternatives, rejects disablement, suppresses repeat limit prompts for this thread only, keeps draft editable and private, and supports Undo", async () => {
    const dir = makeTempDir("tomigarchy-snooze-ac1-");
    const stateFile = Path.join(dir, "companion.json");
    const snapshotFile = Path.join(dir, "snapshot.json");
    const logs: CompanionLogEntry[] = [];
    const companion = createCompanion({
      stateFile,
      snapshotFile,
      onLog: (entry) => logs.push(entry),
    });

    try {
      const resetAt = "2099-06-01T12:00:00.000Z";
      // No ready alternative exists (claude:work is rate_limited, codex:disabled is disabled)
      companion.setEngineStatus({
        connected: true,
        providers: [
          {
            instanceId: "claude:work",
            providerId: "claudeAgent",
            label: "Claude Work",
            setupMode: "existing",
            enabled: true,
            status: "rate_limited",
            rateLimitResetAt: resetAt,
          },
          {
            instanceId: "codex:disabled",
            providerId: "codex",
            label: "Codex Disabled",
            setupMode: "existing",
            enabled: false,
            status: "disabled",
          },
        ],
      });
      seedSubjects(companion);

      // Never allow snooze for disablement
      await expect(
        companion.dispatch({
          type: "snooze",
          subjectKey: disabledThreadKey,
          mode: "remind",
          draft: "Should not snooze",
        }),
      ).rejects.toThrow(CompanionCommandError);

      // Both chatA and chatB initially have rate-limit remediation prompts
      const threadAId = formatSubjectKey(threadAKey);
      const threadBId = formatSubjectKey(threadBKey);
      const beforeA = companion.getSnapshot().subjects.find((s) => s.id === threadAId)!;
      const beforeB = companion.getSnapshot().subjects.find((s) => s.id === threadBId)!;
      expect(beforeA.attention.some((a) => a.kind === "remediation")).toBe(true);
      expect(beforeB.attention.some((a) => a.kind === "remediation")).toBe(true);

      // Snooze chatA with a sensitive draft
      const secretDraft = "SUPER_SECRET_DRAFT_TOKEN_12345";
      const snoozeRes = await companion.dispatch({
        type: "snooze",
        subjectKey: threadAKey,
        mode: "remind",
        draft: secretDraft,
      });
      expect(snoozeRes.type).toBe("snoozed");

      // Suppress repeat limit prompts for chatA only; unrelated approval on chatA and limit prompt on chatB remain visible
      const afterA = companion.getSnapshot().subjects.find((s) => s.id === threadAId)!;
      const afterB = companion.getSnapshot().subjects.find((s) => s.id === threadBId)!;
      expect(afterA.snooze).toMatchObject({
        mode: "remind",
        status: "active",
        providerInstanceId: "claude:work",
        rateLimitResetAt: resetAt,
        hasDraft: true,
      });
      expect(afterA.attention.some((a) => a.kind === "remediation")).toBe(false);
      expect(afterA.attention.some((a) => a.requestId === "approval-1")).toBe(true);
      expect(afterB.attention.some((a) => a.kind === "remediation")).toBe(true);

      // Keep draft editable via updateSnoozeDraft and keep draft out of public snapshot & logs
      const updatedDraft = "EDITED_PRIVATE_DRAFT_67890";
      await companion.dispatch({
        type: "updateSnoozeDraft",
        subjectKey: threadAKey,
        draft: updatedDraft,
      });
      expect(companion.getSnoozeDraft(threadAKey)?.draft).toBe(updatedDraft);

      const snapshotRaw = FS.readFileSync(snapshotFile, "utf8");
      expect(snapshotRaw).not.toContain(secretDraft);
      expect(snapshotRaw).not.toContain(updatedDraft);
      expect(JSON.stringify(logs)).not.toContain(secretDraft);
      expect(JSON.stringify(logs)).not.toContain(updatedDraft);
      expect(FS.statSync(stateFile).mode & 0o777).toBe(0o600);

      // Undo (cancelSnooze) restores rate-limit remediation and preserves the draft
      const cancelRes = await companion.dispatch({
        type: "cancelSnooze",
        subjectKey: threadAKey,
      });
      expect(cancelRes.type).toBe("snooze_cancelled");
      const afterCancelA = companion.getSnapshot().subjects.find((s) => s.id === threadAId)!;
      expect(afterCancelA.snooze?.status).toBe("cancelled");
      expect(afterCancelA.attention.some((a) => a.kind === "remediation")).toBe(true);
      expect(companion.getSnoozeDraft(threadAKey)?.draft).toBe(updatedDraft);
    } finally {
      await companion.dispose();
    }
  });

  it("AC2: notifies once on confirmed recovery, never on clock alone, handles missing/extended estimates and duplicates with zero sends", async () => {
    const notifications: CompanionReminderNotification[] = [];
    let promptCalls = 0;
    let handoffCalls = 0;
    let forkCalls = 0;

    const companion = createCompanion({
      onNotification: (n) => notifications.push(n),
    });

    try {
      companion.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
        prompt: async () => {
          promptCalls += 1;
        },
        handoff: async () => {
          handoffCalls += 1;
          return threadAKey;
        },
        fork: async () => {
          forkCalls += 1;
          return threadAKey;
        },
      });

      // Start with missing reset estimate
      companion.setEngineStatus({
        connected: true,
        providers: [
          {
            instanceId: "claude:work",
            providerId: "claudeAgent",
            label: "Claude Work",
            setupMode: "existing",
            enabled: true,
            status: "rate_limited",
          },
        ],
      });
      seedSubjects(companion);

      await companion.dispatch({
        type: "snooze",
        subjectKey: threadAKey,
        mode: "remind",
        draft: "Continue refactor after reset",
      });

      // Extended reset estimate arrives -> still active, no notification, no send
      const extendedReset = "2099-07-01T15:00:00.000Z";
      companion.setEngineStatus({
        providers: [
          {
            instanceId: "claude:work",
            providerId: "claudeAgent",
            label: "Claude Work",
            setupMode: "existing",
            enabled: true,
            status: "rate_limited",
            rateLimitResetAt: extendedReset,
          },
        ],
      });
      expect(notifications).toHaveLength(0);
      const threadAId = formatSubjectKey(threadAKey);
      expect(companion.getSnapshot().subjects.find((s) => s.id === threadAId)?.snooze).toMatchObject({
        status: "active",
        rateLimitResetAt: extendedReset,
      });

      // Clock-only ready transition MUST NOT notify or send
      companion.setEngineStatus(
        {
          providers: [
            {
              instanceId: "claude:work",
              providerId: "claudeAgent",
              label: "Claude Work",
              setupMode: "existing",
              enabled: true,
              status: "ready",
            },
          ],
        },
        { providerStatusSource: "clock" },
      );
      expect(notifications).toHaveLength(0);
      expect(companion.getSnapshot().subjects.find((s) => s.id === threadAId)?.snooze?.status).toBe(
        "active",
      );

      // Confirmed recovery notifies ONCE
      companion.setEngineStatus(
        {
          providers: [
            {
              instanceId: "claude:work",
              providerId: "claudeAgent",
              label: "Claude Work",
              setupMode: "existing",
              enabled: true,
              status: "ready",
            },
          ],
        },
        { providerStatusSource: "confirmed" },
      );
      expect(notifications).toHaveLength(1);
      expect(notifications[0]).toMatchObject({
        kind: "snooze_recovered",
        subjectId: threadAId,
        providerInstanceId: "claude:work",
      });

      // Duplicate confirmed ready updates never repeat notification or send
      companion.setEngineStatus({
        providers: [
          {
            instanceId: "claude:work",
            providerId: "claudeAgent",
            label: "Claude Work",
            setupMode: "existing",
            enabled: true,
            status: "ready",
          },
        ],
      });
      expect(notifications).toHaveLength(1);
      expect(promptCalls).toBe(0);
      expect(handoffCalls).toBe(0);
      expect(forkCalls).toBe(0);
    } finally {
      await companion.dispose();
    }
  });

  it("AC3: preserves reminder, latest draft and original thread across restarts, rechecks at startup, and keeps cancelled/completed reminders inactive", async () => {
    const dir = makeTempDir("tomigarchy-snooze-ac3-");
    const stateFile = Path.join(dir, "companion.json");
    const threadAId = formatSubjectKey(threadAKey);
    const threadBId = formatSubjectKey(threadBKey);

    // Process 1: snooze chatA (active) and chatB (cancelled)
    const first = createCompanion({ stateFile });
    first.setEngineStatus({
      connected: true,
      providers: [
        {
          instanceId: "claude:work",
          providerId: "claudeAgent",
          label: "Claude Work",
          setupMode: "existing",
          enabled: true,
          status: "rate_limited",
          rateLimitResetAt: "2099-08-01T00:00:00.000Z",
        },
      ],
    });
    seedSubjects(first, 1);

    await first.dispatch({
      type: "snooze",
      subjectKey: threadAKey,
      mode: "remind",
      draft: "Initial draft A",
    });
    await first.dispatch({
      type: "updateSnoozeDraft",
      subjectKey: threadAKey,
      draft: "Latest edited draft A",
    });
    await first.dispatch({
      type: "snooze",
      subjectKey: threadBKey,
      mode: "remind",
      draft: "Draft B",
    });
    await first.dispatch({
      type: "cancelSnooze",
      subjectKey: threadBKey,
    });
    await first.dispose();

    // Process 2 (fresh restart before recovery): verifies restored state, startup recheck, and recovery notification
    const recheckedInstances: string[] = [];
    const notificationsProcess2: CompanionReminderNotification[] = [];
    const second = createCompanion({
      stateFile,
      onNotification: (n) => notificationsProcess2.push(n),
    });
    second.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      recheckProvider: (instanceId) => {
        recheckedInstances.push(instanceId);
      },
    });

    // Draft and snooze status restored immediately from disk
    expect(second.getSnoozeDraft(threadAKey)?.draft).toBe("Latest edited draft A");
    expect(second.getSnapshot().subjects.find((s) => s.id === threadAId)?.snooze?.status).toBe(
      "active",
    );
    expect(second.getSnapshot().subjects.find((s) => s.id === threadBId)?.snooze?.status).toBe(
      "cancelled",
    );

    // Engine connects -> triggers startup recheck for active snooze's provider only
    second.setEngineStatus({
      connected: true,
      providers: [
        {
          instanceId: "claude:work",
          providerId: "claudeAgent",
          label: "Claude Work",
          setupMode: "existing",
          enabled: true,
          status: "rate_limited",
          rateLimitResetAt: "2099-08-01T00:00:00.000Z",
        },
      ],
    });
    expect(recheckedInstances).toEqual(["claude:work"]);
    expect(notificationsProcess2).toHaveLength(0);

    // Confirmed recovery arrives -> notifies chatA ONCE, cancelled chatB stays inactive
    second.setEngineStatus({
      providers: [
        {
          instanceId: "claude:work",
          providerId: "claudeAgent",
          label: "Claude Work",
          setupMode: "existing",
          enabled: true,
          status: "ready",
        },
      ],
    });
    expect(notificationsProcess2).toHaveLength(1);
    expect(notificationsProcess2[0]?.subjectId).toBe(threadAId);
    expect(second.getSnapshot().subjects.find((s) => s.id === threadAId)?.snooze?.status).toBe(
      "notified",
    );
    expect(second.getSnapshot().subjects.find((s) => s.id === threadBId)?.snooze?.status).toBe(
      "cancelled",
    );
    await second.dispose();

    // Process 3 (fresh restart AFTER recovery): completed & cancelled reminders stay inactive, draft still preserved
    const notificationsProcess3: CompanionReminderNotification[] = [];
    const recheckedProcess3: string[] = [];
    const third = createCompanion({
      stateFile,
      onNotification: (n) => notificationsProcess3.push(n),
    });
    third.registerSourceHandlers(T3_ENGINE_SOURCE_ID, {
      recheckProvider: (instanceId) => {
        recheckedProcess3.push(instanceId);
      },
    });
    third.setEngineStatus({
      connected: true,
      providers: [
        {
          instanceId: "claude:work",
          providerId: "claudeAgent",
          label: "Claude Work",
          setupMode: "existing",
          enabled: true,
          status: "ready",
        },
      ],
    });

    expect(recheckedProcess3).toEqual([]);
    expect(notificationsProcess3).toHaveLength(0);
    expect(third.getSnoozeDraft(threadAKey)?.draft).toBe("Latest edited draft A");
    expect(third.getSnapshot().subjects.find((s) => s.id === threadAId)?.snooze?.status).toBe(
      "notified",
    );
    expect(third.getSnapshot().subjects.find((s) => s.id === threadBId)?.snooze?.status).toBe(
      "cancelled",
    );
    await third.dispose();
  });

  it("exposes snooze, updateSnoozeDraft, getSnoozeDraft and cancelSnooze over the daemon protocol", async () => {
    const companion = createCompanion();
    try {
      companion.setEngineStatus({
        connected: true,
        providers: [
          {
            instanceId: "claude:work",
            providerId: "claudeAgent",
            label: "Claude Work",
            setupMode: "existing",
            enabled: true,
            status: "rate_limited",
          },
        ],
      });
      seedSubjects(companion);
      const threadAId = formatSubjectKey(threadAKey);

      const snoozeResp = await handleDaemonRequest(companion, {
        command: "snooze",
        subjectId: threadAId,
        mode: "remind",
        draft: "Hello via socket",
      });
      expect(snoozeResp.ok).toBe(true);

      const updateResp = await handleDaemonRequest(companion, {
        command: "updateSnoozeDraft",
        subjectId: threadAId,
        draft: "Updated via socket",
      });
      expect(updateResp.ok).toBe(true);

      const draftResp = await handleDaemonRequest(companion, {
        command: "getSnoozeDraft",
        subjectId: threadAId,
      });
      expect(draftResp).toMatchObject({
        ok: true,
        subjectId: threadAId,
        draft: "Updated via socket",
      });

      const cancelResp = await handleDaemonRequest(companion, {
        command: "cancelSnooze",
        subjectId: threadAId,
      });
      expect(cancelResp.ok).toBe(true);
    } finally {
      await companion.dispose();
    }
  });

  it("deactivates active snooze while preserving draft when provider becomes disabled, and persists markSnoozeDelivered across restarts", async () => {
    const dir = makeTempDir("tomigarchy-snooze-disable-delivered-");
    const stateFile = Path.join(dir, "companion.json");
    const notifications: CompanionReminderNotification[] = [];
    const companion = createCompanion({
      stateFile,
      onNotification: (n) => notifications.push(n),
    });

    try {
      companion.setEngineStatus({
        connected: true,
        providers: [
          {
            instanceId: "claude:work",
            providerId: "claudeAgent",
            label: "Claude Work",
            setupMode: "existing",
            enabled: true,
            status: "rate_limited",
          },
        ],
      });
      seedSubjects(companion);
      const threadAId = formatSubjectKey(threadAKey);

      await companion.dispatch({
        type: "snooze",
        subjectKey: threadAKey,
        mode: "remind",
        draft: "Keep me safe on disable",
      });

      // Disabling the provider deactivates the snooze while retaining the draft
      companion.setEngineStatus({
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
      expect(companion.getSnapshot().subjects.find((s) => s.id === threadAId)?.snooze?.status).toBe(
        "cancelled",
      );
      expect(companion.getSnoozeDraft(threadAKey)?.draft).toBe("Keep me safe on disable");

      // Re-enabling as ready MUST NOT fire a stale reminder
      companion.setEngineStatus({
        providers: [
          {
            instanceId: "claude:work",
            providerId: "claudeAgent",
            label: "Claude Work",
            setupMode: "existing",
            enabled: true,
            status: "ready",
          },
        ],
      });
      expect(notifications).toHaveLength(0);

      // Re-snooze -> recover -> markSnoozeDelivered persists across restart
      companion.setEngineStatus({
        providers: [
          {
            instanceId: "claude:work",
            providerId: "claudeAgent",
            label: "Claude Work",
            setupMode: "existing",
            enabled: true,
            status: "rate_limited",
          },
        ],
      });
      const snoozed = await companion.dispatch({
        type: "snooze",
        subjectKey: threadAKey,
        mode: "remind",
        draft: "Draft for reboot delivery",
      });
      expect(snoozed.type).toBe("snoozed");
      if (snoozed.type !== "snoozed") return;

      companion.setEngineStatus({
        providers: [
          {
            instanceId: "claude:work",
            providerId: "claudeAgent",
            label: "Claude Work",
            setupMode: "existing",
            enabled: true,
            status: "ready",
          },
        ],
      });
      expect(notifications).toHaveLength(1);
      expect(
        companion.getSnapshot().subjects.find((s) => s.id === threadAId)?.snooze?.reminderDelivered,
      ).toBeUndefined();

      const deliveredResp = await handleDaemonRequest(companion, {
        command: "markSnoozeDelivered",
        subjectId: threadAId,
        snoozeId: snoozed.snooze.id,
      });
      expect(deliveredResp.ok).toBe(true);
      await companion.dispose();

      const reopened = createCompanion({ stateFile });
      expect(
        reopened.getSnapshot().subjects.find((s) => s.id === threadAId)?.snooze?.reminderDelivered,
      ).toBe(true);
      await reopened.dispose();
    } finally {
      await companion.dispose();
    }
  });

  it("t3ProviderAdmin marks settingsUpdated as clock-only and still republishes confirmed recovery after a clock-only ready transition", () => {
    const published: Array<{
      readonly providers: ReadonlyArray<CompanionProviderStatus>;
      readonly source?: ProviderStatusSource | undefined;
    }> = [];
    let currentProviders: ReadonlyArray<CompanionProviderStatus> | undefined;

    const admin = createT3ProviderAdmin({
      rpc: {
        getServerConfig: async () => ({ providers: [], settings: { providerInstances: {} } }) as any,
        updateSettings: async () => ({}),
        refreshProviders: async () => ({}),
        authStart: async () => ({}),
        authCancel: async () => ({}),
        authLogout: async () => ({}),
      },
      getPublishedProviders: () => currentProviders,
      publishProviders: (providers, statusOptions) => {
        currentProviders = providers;
        published.push({ providers, source: statusOptions?.providerStatusSource });
      },
    });

    try {
      const baseProvider = {
        instanceId: "claude:work",
        driver: "claudeAgent",
        enabled: true,
        installed: true,
        status: "ready",
        auth: { status: "authenticated", type: "oauth" },
      };
      const elapsedWindow = {
        checkedAt: new Date(Date.now() - 10_000).toISOString(),
        windows: [
          {
            id: "session",
            kind: "session",
            label: "Session",
            usedPercent: 100,
            resetsAt: new Date(Date.now() - 1_000).toISOString(),
          },
        ],
      };

      // Initial snapshot with future reset -> confirmed rate_limited
      admin.applyServerConfigEvent({
        type: "snapshot",
        config: {
          providers: [
            {
              ...baseProvider,
              usageLimits: {
                checkedAt: new Date().toISOString(),
                windows: [
                  {
                    id: "session",
                    kind: "session",
                    label: "Session",
                    usedPercent: 100,
                    resetsAt: new Date(Date.now() + 60_000).toISOString(),
                  },
                ],
              },
            },
          ],
          settings: { providerInstances: { "claude:work": { driver: "claudeAgent", enabled: true } } },
        } as any,
      });
      expect(published[published.length - 1]?.source).toBe("confirmed");

      // settingsUpdated re-evaluating cached providers must publish with "clock", never "confirmed"
      admin.applyServerConfigEvent({
        type: "settingsUpdated",
        payload: {
          settings: {
            providerInstances: {
              "claude:work": { driver: "claudeAgent", enabled: true, displayName: "Claude Work Renamed" },
            },
          },
        } as any,
      });
      expect(published[published.length - 1]?.source).toBe("clock");

      // Subsequent confirmed providerStatuses with identical ready payload MUST still republish as "confirmed"
      admin.applyServerConfigEvent({
        type: "providerStatuses",
        payload: {
          providers: [{ ...baseProvider, usageLimits: elapsedWindow }],
        } as any,
      });
      expect(published[published.length - 1]?.source).toBe("confirmed");
      expect(published[published.length - 1]?.providers[0]?.status).toBe("ready");
    } finally {
      admin.dispose();
    }
  });
});
