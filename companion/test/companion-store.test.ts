import * as FS from "node:fs";
import * as OS from "node:os";
import * as Path from "node:path";
import { afterEach, describe, expect, it } from "vite-plus/test";

import {
  createCompanionStore,
  normalizeCompanionSettings,
  normalizeLastLaunchConfig,
  type StoredSubjectRecord,
} from "../src/companionStore.ts";
import type { CompanionSnapshot } from "../src/types.ts";

const tempDirs: string[] = [];

function makeTempDir(): string {
  const dir = FS.mkdtempSync(Path.join(OS.tmpdir(), "tomigarchy-store-test-"));
  tempDirs.push(dir);
  return dir;
}

afterEach(() => {
  while (tempDirs.length > 0) {
    FS.rmSync(tempDirs.pop()!, { recursive: true, force: true });
  }
});

describe("companionStore", () => {
  it("persists checkpoint, settings, and snapshot atomically with 0o600 permissions", () => {
    const dir = makeTempDir();
    const stateFile = Path.join(dir, "state", "companion.json");
    const snapshotFile = Path.join(dir, "state", "snapshot.json");
    const settingsFile = Path.join(dir, "config", "companion-settings.json");

    const store = createCompanionStore({
      stateFile,
      snapshotFile,
      settingsFile,
      now: () => new Date("2026-12-30T12:00:00.000Z"),
    });

    const record: StoredSubjectRecord = {
      sourceId: "t3-engine",
      completedTurnIds: new Set(["turn-1", "turn-2"]),
      subject: {
        schemaVersion: 1,
        id: "local:agent-thread:codex:codex%3Adefault:thread-1",
        key: {
          environmentId: "local",
          kind: "agent-thread",
          providerId: "codex",
          providerInstanceId: "codex:default",
          nativeId: "thread-1",
        },
        kind: "agent-thread",
        coverage: "managed",
        freshness: "current",
        execution: "idle",
        attention: [],
        capabilities: ["prompt", "settle"],
        title: "Store test",
      },
    };

    store.saveCheckpoint({
      revision: 7,
      settings: { defaultProviderInstanceId: "codex:default" },
      lastLaunch: {
        cwd: "/tmp/project",
        providerId: "codex",
        providerInstanceId: "codex:default",
        updatedAt: "2026-12-30T12:00:00.000Z",
      },
      records: [record],
      snoozes: [{ id: "snz-1" }],
      sources: [{ sourceId: "t3-engine", epoch: 2, lastSequence: 14 }],
    });

    store.saveSettings(
      { defaultProviderInstanceId: "codex:default" },
      {
        cwd: "/tmp/project",
        providerId: "codex",
        updatedAt: "2026-12-30T12:00:00.000Z",
      },
    );

    const snapshot: CompanionSnapshot = {
      schemaVersion: 1,
      revision: 7,
      generatedAt: "2026-12-30T12:00:00.000Z",
      engine: { mode: "custom", connected: true },
      aggregate: {
        priority: "idle",
        freshness: "current",
        hasStaleSubjects: false,
        hasUnknownSubjects: false,
        counts: {
          total: 1,
          attention: 0,
          failed: 0,
          unreadOutcome: 0,
          running: 0,
          idle: 1,
          stale: 0,
          unknown: 0,
        },
      },
      subjects: [record.subject],
    };
    store.saveSnapshot(snapshot);

    for (const file of [stateFile, snapshotFile, settingsFile]) {
      expect(FS.statSync(file).mode & 0o777).toBe(0o600);
    }

    const restored = store.loadCheckpoint();
    expect(restored).toBeDefined();
    expect(restored!.revision).toBe(7);
    expect(restored!.records).toHaveLength(1);
    expect(Array.from(restored!.records[0]!.completedTurnIds)).toEqual(["turn-1", "turn-2"]);
    expect(restored!.snoozes).toEqual([{ id: "snz-1" }]);
    expect(restored!.sources).toEqual([{ sourceId: "t3-engine", epoch: 2, lastSequence: 14 }]);
    expect(restored!.settings).toEqual({ defaultProviderInstanceId: "codex:default" });
  });

  it("preserves unrelated keys when updating companion-settings.json and removes cleared fields", () => {
    const dir = makeTempDir();
    const settingsFile = Path.join(dir, "companion-settings.json");
    FS.writeFileSync(
      settingsFile,
      JSON.stringify({
        schemaVersion: 1,
        diffCommand: "meld",
        defaultProviderInstanceId: "codex:work",
        lastLaunch: { providerId: "codex", updatedAt: "2026-12-30T10:00:00.000Z" },
      }),
      "utf8",
    );

    const store = createCompanionStore({ settingsFile });
    store.saveSettings({}, undefined);

    const written = JSON.parse(FS.readFileSync(settingsFile, "utf8")) as Record<string, unknown>;
    expect(written.diffCommand).toBe("meld");
    expect(written.schemaVersion).toBe(1);
    expect("defaultProviderInstanceId" in written).toBe(false);
    expect("lastLaunch" in written).toBe(false);
    expect("scratchCleanup" in written).toBe(false);
  });

  it("logs a warning and returns undefined when checkpoint or settings files are corrupted", () => {
    const dir = makeTempDir();
    const stateFile = Path.join(dir, "companion.json");
    const settingsFile = Path.join(dir, "companion-settings.json");
    FS.writeFileSync(stateFile, "{ invalid json", "utf8");
    FS.writeFileSync(settingsFile, JSON.stringify({ schemaVersion: 99 }), "utf8");

    const logs: Array<{ level: string; message: string }> = [];
    const store = createCompanionStore({
      stateFile,
      settingsFile,
      onLog: (level, message) => logs.push({ level, message }),
    });

    expect(store.loadCheckpoint()).toBeUndefined();
    expect(store.loadSettings()).toBeUndefined();
    expect(logs).toEqual([
      { level: "warn", message: "Could not restore companion checkpoint" },
      { level: "warn", message: "Could not restore companion settings" },
    ]);
  });

  it("rejects checkpoint records with missing or malformed subject keys safely", () => {
    const dir = makeTempDir();
    const stateFile = Path.join(dir, "companion.json");
    FS.writeFileSync(
      stateFile,
      JSON.stringify({
        schemaVersion: 1,
        revision: 3,
        records: [
          {
            sourceId: "t3-engine",
            completedTurnIds: [],
            subject: { id: "broken", key: { environmentId: "local" } },
          },
        ],
        sources: [],
      }),
      "utf8",
    );

    const logs: Array<{ level: string; message: string }> = [];
    const store = createCompanionStore({
      stateFile,
      onLog: (level, message) => logs.push({ level, message }),
    });

    expect(store.loadCheckpoint()).toBeUndefined();
    expect(logs).toEqual([{ level: "warn", message: "Could not restore companion checkpoint" }]);
  });

  it("normalizes settings and lastLaunchConfig cleanly", () => {
    expect(
      normalizeCompanionSettings({
        defaultProviderInstanceId: "  claude:work  ",
        scratchCleanup: { retention: "never", deleteNonEmpty: false },
      }),
    ).toEqual({
      defaultProviderInstanceId: "claude:work",
    });

    expect(
      normalizeLastLaunchConfig(
        {
          providerId: "claudeAgent",
          workspaceId: "ws-ignored-without-cwd",
          runtimeMode: "approval-required",
        },
        "2026-12-30T12:00:00.000Z",
      ),
    ).toEqual({
      providerId: "claudeAgent",
      runtimeMode: "approval-required",
      updatedAt: "2026-12-30T12:00:00.000Z",
    });
  });
});
