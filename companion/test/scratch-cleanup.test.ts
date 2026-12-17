import * as FS from "node:fs/promises";
import * as OS from "node:os";
import * as Path from "node:path";
import { fileURLToPath } from "node:url";
import { expect, it } from "vite-plus/test";
import {
  createCompanion,
  evaluateAndCleanScratchFolders,
  recreateCleanedScratchFolder,
  startCompanionRuntime,
  type ScratchCleanupProjectInfo,
  type ScratchCleanupThreadCandidate,
} from "../src/index.ts";
import { parseScratchCleanupCliArgs } from "../src/cli.ts";

const REPO_ROOT = Path.resolve(Path.dirname(fileURLToPath(import.meta.url)), "../..");
const FAKE_CODEX_BIN = Path.join(REPO_ROOT, "scripts/sandbox/fake-codex");
const MS_PER_DAY = 24 * 60 * 60 * 1000;

async function exists(p: string): Promise<boolean> {
  return FS.lstat(p).then(() => true, () => false);
}

async function waitFor(predicate: () => boolean, timeoutMs: number, message: string): Promise<void> {
  const deadline = Date.now() + timeoutMs;
  while (!predicate()) {
    if (Date.now() > deadline) {
      throw new Error(message);
    }
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
}

function makeCandidate(
  id: string,
  worktreePath: string | null,
  overrides: Partial<ScratchCleanupThreadCandidate> = {},
): ScratchCleanupThreadCandidate {
  return {
    id,
    projectId: "proj-scratch",
    worktreePath,
    settledOverride: "settled",
    settledAt: null,
    activeRunId: null,
    archivedAt: null,
    deletedAt: null,
    ...overrides,
  };
}

it("parses scratch-cleanup CLI arguments and validates retention options", () => {
  expect(parseScratchCleanupCliArgs("get", [])).toEqual({
    ok: true,
    payload: { command: "getSettings" },
  });
  expect(parseScratchCleanupCliArgs("run", [])).toEqual({
    ok: true,
    payload: { command: "runScratchCleanup" },
  });
  for (const days of [7, 30, 60, 90]) {
    expect(parseScratchCleanupCliArgs("set", [`--retention=${days}`])).toEqual({
      ok: true,
      payload: { command: "setScratchCleanup", retention: days },
    });
  }
  expect(
    parseScratchCleanupCliArgs("set", ["--retention=never", "--delete-non-empty=true"]),
  ).toEqual({
    ok: true,
    payload: { command: "setScratchCleanup", retention: "never", deleteNonEmpty: true },
  });
  expect(parseScratchCleanupCliArgs("set", ["--retention=14"]).ok).toBe(false);
  expect(parseScratchCleanupCliArgs("set", []).ok).toBe(false);
});

it("persists Scratch cleanup policy across companion restarts without clobbering default provider", async () => {
  const dir = await FS.mkdtemp(Path.join(OS.tmpdir(), "scratch-cleanup-settings-"));
  const settingsFile = Path.join(dir, "companion-settings.json");
  const stateFile = Path.join(dir, "companion.json");
  try {
    const first = createCompanion({ settingsFile, stateFile });
    expect(first.getSettings().scratchCleanup).toBeUndefined();
    expect(first.getSnapshot().settings).toBeUndefined();

    await first.dispatch({
      type: "setDefaultProviderInstance",
      providerInstanceId: "codex-work",
    });
    const updated = await first.dispatch({
      type: "setScratchCleanup",
      retention: 30,
      deleteNonEmpty: true,
    });
    expect(updated).toEqual({
      type: "scratch_cleanup_updated",
      scratchCleanup: { retention: 30, deleteNonEmpty: true },
    });
    expect(first.getSettings()).toEqual({
      defaultProviderInstanceId: "codex-work",
      scratchCleanup: { retention: 30, deleteNonEmpty: true },
    });

    // Updating default provider preserves scratchCleanup
    await first.dispatch({
      type: "setDefaultProviderInstance",
      providerInstanceId: null,
    });
    expect(first.getSettings()).toEqual({
      scratchCleanup: { retention: 30, deleteNonEmpty: true },
    });
    await first.dispose();

    // Restart from persisted files
    const restarted = createCompanion({ settingsFile, stateFile });
    expect(restarted.getSettings()).toEqual({
      scratchCleanup: { retention: 30, deleteNonEmpty: true },
    });
    expect(restarted.getSnapshot().settings).toEqual({
      scratchCleanup: { retention: 30, deleteNonEmpty: true },
    });
    await restarted.dispose();
  } finally {
    await FS.rm(dir, { recursive: true, force: true });
  }
});

it("enforces every retention boundary (7, 30, 60, 90 days), hidden files, opt-in, symlinks, races, promotion, shared/legacy/unrecognised paths, git repos, and failures", async () => {
  const baseDir = await FS.mkdtemp(Path.join(OS.tmpdir(), "scratch-cleanup-unit-"));
  try {
    const scratchRoot = Path.join(baseDir, "scratch");
    const externalDir = Path.join(baseDir, "external-target");
    const gitRepoDir = Path.join(baseDir, "my-git-project");
    await FS.mkdir(scratchRoot, { recursive: true });
    await FS.mkdir(externalDir, { recursive: true });
    await FS.mkdir(Path.join(gitRepoDir, ".git"), { recursive: true });
    await FS.writeFile(Path.join(externalDir, "sentinel.txt"), "external-sentinel");
    await FS.writeFile(Path.join(gitRepoDir, "sentinel.txt"), "git-sentinel");
    // Legacy shared Scratch data directly in scratchRoot + unrecognised directory
    await FS.writeFile(Path.join(scratchRoot, "legacy-note.txt"), "legacy-data");
    const unrecognisedDir = Path.join(scratchRoot, "unrecognised-folder");
    await FS.mkdir(unrecognisedDir, { recursive: true });

    const baseTime = Date.parse("2026-06-01T00:00:00.000Z");

    // 1. Test exact retention boundaries for 7, 30, 60, 90 days
    for (const days of [7, 30, 60, 90] as const) {
      const justUnderDir = Path.join(scratchRoot, `boundary-${days}-under`);
      const exactDir = Path.join(scratchRoot, `boundary-${days}-exact`);
      await FS.mkdir(justUnderDir, { recursive: true });
      await FS.mkdir(exactDir, { recursive: true });

      const threads: ScratchCleanupThreadCandidate[] = [
        makeCandidate(`t-under-${days}`, justUnderDir, {
          settledAt: new Date(baseTime - days * MS_PER_DAY + 1).toISOString(),
        }),
        makeCandidate(`t-exact-${days}`, exactDir, {
          settledAt: new Date(baseTime - days * MS_PER_DAY).toISOString(),
        }),
      ];
      const projects: ScratchCleanupProjectInfo[] = [
        { id: "proj-scratch", workspaceRoot: scratchRoot },
        { id: "proj-git", workspaceRoot: gitRepoDir },
      ];

      const summary = await evaluateAndCleanScratchFolders({
        policy: { retention: days, deleteNonEmpty: false },
        now: () => new Date(baseTime),
        scratchRoot,
        rootKnown: true,
        getLiveThreads: () => threads,
        getLiveProjects: () => projects,
        isScratchProject: (id) => id === "proj-scratch",
      });

      expect(summary.removed).toEqual([`t-exact-${days}`]);
      expect(await exists(exactDir)).toBe(false);
      expect(await exists(justUnderDir)).toBe(true);
      await FS.rm(justUnderDir, { recursive: true, force: true });
    }

    // 2. Hidden file, opt-in, symlink, active, restored race, promoted, shared, legacy, ordinary git
    const hiddenFileDir = Path.join(scratchRoot, "with-hidden");
    const symlinkDir = Path.join(scratchRoot, "linked-scratch");
    const activeDir = Path.join(scratchRoot, "active-scratch");
    const raceRestoreDir = Path.join(scratchRoot, "race-restore");
    const raceFileDir = Path.join(scratchRoot, "race-file");
    const promotedDir = Path.join(scratchRoot, "promoted-in-place");
    const sharedDir = Path.join(scratchRoot, "shared-scratch");
    const nestedParentDir = Path.join(scratchRoot, "nested-parent");
    const nestedChildDir = Path.join(nestedParentDir, "sub");
    const failedDir = Path.join(scratchRoot, "failed-cleanup");

    for (const d of [
      hiddenFileDir,
      activeDir,
      raceRestoreDir,
      raceFileDir,
      promotedDir,
      sharedDir,
      nestedParentDir,
      nestedChildDir,
      failedDir,
    ]) {
      await FS.mkdir(d, { recursive: true });
    }
    await FS.writeFile(Path.join(hiddenFileDir, ".hidden"), "secret");
    await FS.symlink(externalDir, symlinkDir);

    const oldSettledAt = new Date(baseTime - 35 * MS_PER_DAY).toISOString();
    let liveThreads: ScratchCleanupThreadCandidate[] = [
      makeCandidate("t-hidden", hiddenFileDir, { settledAt: oldSettledAt }),
      makeCandidate("t-symlink", symlinkDir, { settledAt: oldSettledAt }),
      makeCandidate("t-active", activeDir, { settledOverride: null }),
      makeCandidate("t-race-restore", raceRestoreDir, { settledAt: oldSettledAt }),
      makeCandidate("t-race-file", raceFileDir, { settledAt: oldSettledAt }),
      makeCandidate("t-promoted", promotedDir, { settledAt: oldSettledAt }),
      makeCandidate("t-shared-a", sharedDir, { settledAt: oldSettledAt }),
      makeCandidate("t-shared-b", sharedDir, { settledOverride: null }),
      makeCandidate("t-nested-parent", nestedParentDir, { settledAt: oldSettledAt }),
      makeCandidate("t-nested-child", nestedChildDir, { settledOverride: null }),
      makeCandidate("t-legacy", null, { settledAt: oldSettledAt }),
      makeCandidate("t-git", gitRepoDir, { projectId: "proj-git", settledAt: oldSettledAt }),
    ];
    const projects: ScratchCleanupProjectInfo[] = [
      { id: "proj-scratch", workspaceRoot: scratchRoot },
      { id: "proj-promoted", workspaceRoot: promotedDir },
      { id: "proj-git", workspaceRoot: gitRepoDir },
    ];

    const defaultSummary = await evaluateAndCleanScratchFolders({
      policy: { retention: 30, deleteNonEmpty: false },
      now: () => new Date(baseTime),
      scratchRoot,
      rootKnown: true,
      getLiveThreads: () => liveThreads,
      getLiveProjects: () => projects,
      isScratchProject: (id) => id === "proj-scratch",
      beforeRemove: async ({ threadId }) => {
        if (threadId === "t-race-restore") {
          liveThreads = liveThreads.map((t) =>
            t.id === "t-race-restore" ? { ...t, settledOverride: "active", settledAt: null } : t,
          );
        }
        if (threadId === "t-race-file") {
          await FS.writeFile(Path.join(raceFileDir, ".late-file"), "arrived-late");
        }
      },
    });

    expect(defaultSummary.removed).toEqual([]);
    expect(defaultSummary.skipped).toEqual(
      expect.arrayContaining([
        { threadId: "t-hidden", reason: "non_empty" },
        { threadId: "t-symlink", reason: "symlink" },
        { threadId: "t-active", reason: "not_archived" },
        { threadId: "t-race-restore", reason: "not_archived" },
        { threadId: "t-race-file", reason: "non_empty" },
        { threadId: "t-promoted", reason: "promoted_or_project_folder" },
        { threadId: "t-shared-a", reason: "shared_folder" },
        { threadId: "t-legacy", reason: "not_managed_scratch_child" },
        { threadId: "t-git", reason: "not_scratch_project" },
      ]),
    );
    expect(await exists(hiddenFileDir)).toBe(true);
    expect(await exists(symlinkDir)).toBe(true);
    expect(await exists(Path.join(externalDir, "sentinel.txt"))).toBe(true);
    expect(await exists(Path.join(gitRepoDir, "sentinel.txt"))).toBe(true);
    expect(await exists(Path.join(scratchRoot, "legacy-note.txt"))).toBe(true);
    expect(await exists(unrecognisedDir)).toBe(true);
    expect(await exists(raceRestoreDir)).toBe(true);
    expect(await exists(raceFileDir)).toBe(true);
    expect(await exists(promotedDir)).toBe(true);
    expect(await exists(sharedDir)).toBe(true);

    // 3. Opt-in deleteNonEmpty: true removes hidden-file folder, still skips symlink/promoted/shared/git/legacy/unrecognised
    const optInSummary = await evaluateAndCleanScratchFolders({
      policy: { retention: 30, deleteNonEmpty: true },
      now: () => new Date(baseTime),
      scratchRoot,
      rootKnown: true,
      getLiveThreads: () => liveThreads.filter((t) => t.id !== "t-race-file"),
      getLiveProjects: () => projects,
      isScratchProject: (id) => id === "proj-scratch",
    });
    expect(optInSummary.removed).toEqual(["t-hidden"]);
    expect(optInSummary.skipped).toEqual(
      expect.arrayContaining([{ threadId: "t-nested-parent", reason: "shared_folder" }]),
    );
    expect(await exists(hiddenFileDir)).toBe(false);
    expect(await exists(nestedParentDir)).toBe(true);
    expect(await exists(Path.join(externalDir, "sentinel.txt"))).toBe(true);
    expect(await exists(Path.join(gitRepoDir, "sentinel.txt"))).toBe(true);
    expect(await exists(Path.join(scratchRoot, "legacy-note.txt"))).toBe(true);
    expect(await exists(unrecognisedDir)).toBe(true);

    // 4. Recreating cleaned folder works and rejects symlinks
    const recreated = await recreateCleanedScratchFolder({
      scratchRoot,
      folder: hiddenFileDir,
    });
    expect(recreated).toEqual({ recreated: true });
    expect(await exists(hiddenFileDir)).toBe(true);
    expect(await FS.readdir(hiddenFileDir)).toEqual([]);
    await expect(
      recreateCleanedScratchFolder({ scratchRoot, folder: symlinkDir }),
    ).rejects.toThrow(/unavailable/);

    // 5. Failed cleanup (read-only scratchRoot) reports failure and remains recoverable
    const failThreads: ScratchCleanupThreadCandidate[] = [
      makeCandidate("t-fail", failedDir, { settledAt: oldSettledAt }),
    ];
    await FS.chmod(scratchRoot, 0o500);
    try {
      const failSummary = await evaluateAndCleanScratchFolders({
        policy: { retention: 7, deleteNonEmpty: false },
        now: () => new Date(baseTime),
        scratchRoot,
        rootKnown: true,
        getLiveThreads: () => failThreads,
        getLiveProjects: () => [{ id: "proj-scratch", workspaceRoot: scratchRoot }],
        isScratchProject: (id) => id === "proj-scratch",
      });
      expect(failSummary.removed).toEqual([]);
      expect(failSummary.failed).toHaveLength(1);
      expect(failSummary.failed[0]?.threadId).toBe("t-fail");
      expect(await exists(failedDir)).toBe(true);
    } finally {
      await FS.chmod(scratchRoot, 0o700);
    }

    // Recovery after permissions are restored: retrying cleanup now succeeds
    const retrySummary = await evaluateAndCleanScratchFolders({
      policy: { retention: 7, deleteNonEmpty: false },
      now: () => new Date(baseTime),
      scratchRoot,
      rootKnown: true,
      getLiveThreads: () => failThreads,
      getLiveProjects: () => [{ id: "proj-scratch", workspaceRoot: scratchRoot }],
      isScratchProject: (id) => id === "proj-scratch",
    });
    expect(retrySummary.failed).toEqual([]);
    expect(retrySummary.removed).toEqual(["t-fail"]);
    expect(await exists(failedDir)).toBe(false);
  } finally {
    await FS.rm(baseDir, { recursive: true, force: true });
  }
});

it("cleans up archived Scratch folders in a live runtime, preserves Historic history, persists policy across restarts, and recreates an empty folder on restore", async () => {
  const homeDir = await FS.mkdtemp(Path.join(OS.tmpdir(), "scratch-cleanup-runtime-"));
  let currentNow = new Date();
  const boot = () =>
    startCompanionRuntime({
      engine: { homeDir, cwd: homeDir },
      scratchCleanupIntervalMs: 0,
      scratchCleanupNow: () => currentNow,
    });

  let runtime = await boot();
  try {
    await runtime.companion.dispatch({
      type: "configureProvider",
      providerId: "codex",
      setupMode: "existing",
      binaryPath: FAKE_CODEX_BIN,
    });
    const started = await runtime.companion.dispatch({
      type: "start",
      mode: "blank",
      providerId: "codex",
      prompt: "Remember this historic scratch conversation",
    });
    if (started.type !== "started") throw new Error("Expected started Scratch thread");
    const subjectKey = started.subjectKey;
    const findSubject = () =>
      runtime.companion.getSnapshot().subjects.find((s) => s.key.nativeId === subjectKey.nativeId);

    // Wait for folder allocation and initial fake-codex turn to complete
    await waitFor(
      () => {
        const s = findSubject();
        return Boolean(s?.workspaceDir && s.execution === "idle" && s.unreadOutcome?.result === "completed");
      },
      15_000,
      "Timed out waiting for Scratch thread turn to complete",
    );
    const folder = findSubject()!.workspaceDir!;
    expect(await exists(folder)).toBe(true);

    // Archive (settle) the Scratch session
    await runtime.companion.dispatch({ type: "settle", subjectKey });
    await waitFor(() => findSubject()?.settled === true, 10_000, "Timed out waiting for settle");

    // Enable 7-day retention (empty-only by default)
    await runtime.companion.dispatch({ type: "setScratchCleanup", retention: 7 });

    // Before 7 days: folder must remain
    currentNow = new Date(Date.now() + 6 * MS_PER_DAY);
    const earlyRun = await runtime.companion.dispatch({ type: "runScratchCleanup" });
    expect(earlyRun.type).toBe("scratch_cleanup_completed");
    if (earlyRun.type === "scratch_cleanup_completed") {
      expect(earlyRun.summary.removed).toEqual([]);
    }
    expect(await exists(folder)).toBe(true);

    // Advance past 7 days: empty archived Scratch folder is cleaned up
    currentNow = new Date(Date.now() + 8 * MS_PER_DAY);
    const dueRun = await runtime.companion.dispatch({ type: "runScratchCleanup" });
    expect(dueRun.type).toBe("scratch_cleanup_completed");
    if (dueRun.type === "scratch_cleanup_completed") {
      expect(dueRun.summary.removed).toEqual([subjectKey.nativeId]);
    }
    expect(await exists(folder)).toBe(false);
    expect(findSubject()?.settled).toBe(true);
    expect(findSubject()?.scratchFolderState).toBe("cleaned");

    // Conversation history is preserved in Historic
    const historyAfterCleanup = await runtime.companion.getHistory({ subjectKey });
    expect(
      historyAfterCleanup.entries.some((e) =>
        e.summary.includes("Remember this historic scratch conversation") ||
        (e.markdown ?? "").includes("Remember this historic scratch conversation"),
      ),
    ).toBe(true);

    // Restart runtime: policy & cleaned state persist
    await runtime.dispose();
    runtime = await boot();
    expect(runtime.companion.getSettings().scratchCleanup).toEqual({
      retention: 7,
      deleteNonEmpty: false,
    });
    await waitFor(
      () => findSubject()?.scratchFolderState === "cleaned",
      10_000,
      "Timed out waiting for cleaned state after restart",
    );

    // Restore (unsettle): recreates empty folder, preserves history, marks recreated
    const unsettled = await runtime.companion.dispatch({ type: "unsettle", subjectKey });
    expect(unsettled).toMatchObject({
      type: "unsettled",
      recreatedScratchFolder: true,
    });
    expect(await exists(folder)).toBe(true);
    expect(await FS.readdir(folder)).toEqual([]);
    expect(findSubject()?.scratchFolderState).toBe("recreated");

    // Restart again after restore: recreated notice persists across restarts
    await runtime.dispose();
    runtime = await boot();
    expect(findSubject()?.scratchFolderState).toBe("recreated");

    const historyAfterRestore = await runtime.companion.getHistory({ subjectKey });
    expect(
      historyAfterRestore.entries.some((e) =>
        e.summary.includes("Remember this historic scratch conversation") ||
        (e.markdown ?? "").includes("Remember this historic scratch conversation"),
      ),
    ).toBe(true);
    expect(
      historyAfterRestore.entries.some((e) => e.kind === "assistant_message"),
    ).toBe(true);

    // Verify shared T3 engine settings never had worktree cleanup rules enabled
    const engineSettingsPath = Path.join(homeDir, ".t3", "userdata", "settings.json");
    if (await exists(engineSettingsPath)) {
      const engineSettings = JSON.parse(await FS.readFile(engineSettingsPath, "utf8")) as Record<
        string,
        unknown
      >;
      expect(engineSettings.worktreeCleanupRules).toBeUndefined();
      expect(engineSettings.worktreeRetentionDays).toBeUndefined();
    }
  } finally {
    await runtime.dispose();
    await FS.rm(homeDir, { recursive: true, force: true });
  }
}, 30_000);
