import * as FS from "node:fs";
import * as OS from "node:os";
import * as Path from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vite-plus/test";

import {
  createCompanion,
  formatSubjectKey,
  type CompanionSnapshot,
  type SubjectKey,
} from "../src/index.ts";

describe("Companion snapshot presentation persistence and acknowledge handling", () => {
  let tempDir: string;
  let snapshotFile: string;
  let stateFile: string;

  beforeEach(() => {
    tempDir = FS.mkdtempSync(Path.join(OS.tmpdir(), "tomigarchy-snap-test-"));
    snapshotFile = Path.join(tempDir, "state", "snapshot.json");
    stateFile = Path.join(tempDir, "state", "companion.json");
  });

  afterEach(() => {
    FS.rmSync(tempDir, { recursive: true, force: true });
  });

  const testSubjectKey: SubjectKey = {
    environmentId: "env-1",
    kind: "agent-thread",
    providerId: "codex",
    providerInstanceId: "default",
    nativeId: "thread-abc",
  };

  it("atomically writes initial presentation snapshot with 0600 file mode and 0700 dir mode", () => {
    const companion = createCompanion({ snapshotFile, stateFile });

    expect(FS.existsSync(snapshotFile)).toBe(true);
    const stat = FS.statSync(snapshotFile);
    expect(stat.mode & 0o777).toBe(0o600);

    const dirStat = FS.statSync(Path.dirname(snapshotFile));
    expect(dirStat.mode & 0o777).toBe(0o700);

    const content = JSON.parse(FS.readFileSync(snapshotFile, "utf8")) as CompanionSnapshot;
    expect(content.schemaVersion).toBe(1);
    expect(content.engine.connected).toBe(true);
    expect(content.aggregate.priority).toBe("idle");
    expect(content.subjects).toHaveLength(0);
  });

  it("updates snapshot atomically upon subject observation and acknowledge dispatch", async () => {
    const companion = createCompanion({ snapshotFile, stateFile });

    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: testSubjectKey,
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-10",
          attention: [
            {
              requestId: "req-1",
              kind: "approval",
              turnId: "turn-10",
              live: true,
              summary: "Execute command in terminal",
            },
          ],
          turnOutcome: {
            turnId: "turn-9",
            result: "completed",
          },
          capabilities: ["prompt", "approve"],
          title: "Building next open issue",
          workspaceLabel: "tomigarchy",
        },
      ],
    });

    const snap1 = JSON.parse(FS.readFileSync(snapshotFile, "utf8")) as CompanionSnapshot;
    expect(snap1.aggregate.priority).toBe("attention");
    expect(snap1.subjects).toHaveLength(1);
    expect(snap1.subjects[0]?.unreadOutcome?.unread).toBe(true);
    expect(snap1.subjects[0]?.capabilities).toContain("acknowledge");

    // Dispatch acknowledge
    const result = await companion.dispatch({
      type: "acknowledge",
      subjectKey: testSubjectKey,
    });

    expect(result.type).toBe("acknowledged");

    const snap2 = JSON.parse(FS.readFileSync(snapshotFile, "utf8")) as CompanionSnapshot;
    expect(snap2.subjects[0]?.unreadOutcome?.unread).toBe(false);
    expect(snap2.subjects[0]?.capabilities).not.toContain("acknowledge");
    // Attention remains live even though unread outcome was acknowledged
    expect(snap2.subjects[0]?.attention[0]?.live).toBe(true);
    expect(snap2.aggregate.priority).toBe("attention");

    await companion.dispose();
  });

  it("honestly marks engine offline and subjects stale when engine disconnects", async () => {
    const companion = createCompanion({ snapshotFile, stateFile });

    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: testSubjectKey,
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          capabilities: ["prompt"],
          title: "Idle task",
        },
      ],
    });

    companion.markSourceDisconnected("t3-engine", {
      diagnostic: "Local daemon stopped",
    });

    const snap = JSON.parse(FS.readFileSync(snapshotFile, "utf8")) as CompanionSnapshot;
    expect(snap.engine.connected).toBe(false);
    expect(snap.engine.diagnostic).toBe("Local daemon stopped");
    expect(snap.aggregate.freshness).toBe("stale");
    expect(snap.subjects[0]?.freshness).toBe("stale");
    expect(snap.subjects[0]?.capabilities).not.toContain("prompt");

    await companion.dispose();
  });

  it("persists instance-aware engine.providers array with rate limits to snapshot.json", async () => {
    const companion = createCompanion({ snapshotFile, stateFile });
    const resetAt = new Date(Date.now() + 1800_000).toISOString();

    companion.setEngineStatus({
      mode: "managed-headless",
      connected: true,
      environmentId: "env-multi",
      providers: [
        {
          instanceId: "codex:personal",
          providerId: "codex",
          label: "Codex Personal",
          setupMode: "managed",
          status: "ready",
          authMethod: "chatgpt",
          accountLabel: "personal@example.com",
        },
        {
          instanceId: "claude:work",
          providerId: "claudeAgent",
          label: "Claude Work",
          setupMode: "managed",
          status: "rate_limited",
          authMethod: "oauth",
          accountLabel: "work@example.com",
          message: "Usage quota reached",
          rateLimitResetAt: resetAt,
        },
      ],
    });

    const persisted = JSON.parse(FS.readFileSync(snapshotFile, "utf8")) as CompanionSnapshot;
    expect(persisted.engine.providers).toHaveLength(2);
    expect(persisted.engine.providers?.[0]).toEqual({
      instanceId: "codex:personal",
      providerId: "codex",
      label: "Codex Personal",
      setupMode: "managed",
      enabled: true,
      status: "ready",
      authMethod: "chatgpt",
      accountLabel: "personal@example.com",
    });
    expect(persisted.engine.providers?.[1]).toEqual({
      instanceId: "claude:work",
      providerId: "claudeAgent",
      label: "Claude Work",
      setupMode: "managed",
      enabled: true,
      status: "rate_limited",
      authMethod: "oauth",
      accountLabel: "work@example.com",
      message: "Usage quota reached",
      rateLimitResetAt: resetAt,
    });

    await companion.dispose();
  });

  it("persists preferred default providerInstanceId across settingsFile and stateFile restarts", async () => {
    const settingsFile = Path.join(tempDir, "config", "companion-settings.json");
    const companion = createCompanion({ snapshotFile, stateFile, settingsFile });

    expect(companion.getSettings()).toEqual({});

    const setResult = await companion.dispatch({
      type: "setDefaultProviderInstance",
      providerInstanceId: "claude:work",
    });
    expect(setResult).toEqual({
      type: "default_provider_instance_updated",
      providerInstanceId: "claude:work",
    });
    expect(companion.getSettings()).toEqual({ defaultProviderInstanceId: "claude:work" });

    const settingsDirStat = FS.statSync(Path.dirname(settingsFile));
    expect(settingsDirStat.mode & 0o777).toBe(0o700);
    const settingsStat = FS.statSync(settingsFile);
    expect(settingsStat.mode & 0o777).toBe(0o600);

    const snap = JSON.parse(FS.readFileSync(snapshotFile, "utf8")) as CompanionSnapshot;
    expect(snap.settings).toEqual({ defaultProviderInstanceId: "claude:work" });
    await companion.dispose();

    // Restart with settingsFile -> restores preferred default
    const restored = createCompanion({ snapshotFile, stateFile, settingsFile });
    expect(restored.getSettings()).toEqual({ defaultProviderInstanceId: "claude:work" });
    expect(restored.getSnapshot().settings).toEqual({ defaultProviderInstanceId: "claude:work" });

    // Clear preferred default
    const clearResult = await restored.dispatch({
      type: "setDefaultProviderInstance",
      providerInstanceId: null,
    });
    expect(clearResult).toEqual({ type: "default_provider_instance_updated" });
    expect(restored.getSettings()).toEqual({});
    await restored.dispose();

    const restoredCleared = createCompanion({ settingsFile });
    expect(restoredCleared.getSettings()).toEqual({});
    await restoredCleared.dispose();

    // State-file-only fallback persistence (when settingsFile is omitted)
    const stateOnlyFile = Path.join(tempDir, "state-only", "companion.json");
    const stateOnly = createCompanion({ stateFile: stateOnlyFile });
    await stateOnly.dispatch({
      type: "setDefaultProviderInstance",
      providerInstanceId: "codex:personal",
    });
    await stateOnly.dispose();

    const restoredStateOnly = createCompanion({ stateFile: stateOnlyFile });
    expect(restoredStateOnly.getSettings()).toEqual({ defaultProviderInstanceId: "codex:personal" });
    await restoredStateOnly.dispose();
  });
});
