import * as FS from "node:fs/promises";
import * as OS from "node:os";
import * as Path from "node:path";
import { fileURLToPath } from "node:url";
import { expect, it, vi } from "vite-plus/test";
import { startCompanionRuntime } from "../src/index.ts";

const REPO_ROOT = Path.resolve(Path.dirname(fileURLToPath(import.meta.url)), "../..");
const FAKE_CODEX_BIN = Path.join(REPO_ROOT, "scripts/sandbox/fake-codex");

let failProjectRootUpdateFor: string | undefined;
vi.mock("effect/rpc/RpcClient", async (importOriginal) => {
  const original = await importOriginal<typeof import("effect/rpc/RpcClient")>();
  const Effect = await import("effect/Effect");
  return {
    ...original,
    make: (...args: Parameters<typeof original.make>) =>
      Effect.map(original.make(...args), (client) =>
        new Proxy(client, {
          get(target, key, receiver) {
            const method = Reflect.get(target, key, receiver);
            if (key === "projects.mutate") {
              return (input: { type?: string; workspaceRoot?: string }) => {
                if (
                  failProjectRootUpdateFor &&
                  input?.type === "project.update" &&
                  input?.workspaceRoot === failProjectRootUpdateFor
                ) {
                  return Effect.fail(new Error("Simulated engine project update failure"));
                }
                return method(input);
              };
            }
            return method;
          },
        }),
      ),
  };
});

async function readWorkspaceRegistry(settingsFile: string): Promise<Array<Record<string, unknown>>> {
  const registryPath = Path.join(Path.dirname(settingsFile), "workspaces.json");
  const raw = await FS.readFile(registryPath, "utf8");
  return JSON.parse(raw) as Array<Record<string, unknown>>;
}

it("promotes Scratch sessions in-place and to alternate destinations with rollback safety", async () => {
  const homeDir = await FS.mkdtemp(Path.join(OS.tmpdir(), "promote-scratch-"));
  const settingsFile = Path.join(homeDir, "config", "companion-settings.json");
  const projectsParent = Path.join(homeDir, "projects");
  await FS.mkdir(projectsParent, { recursive: true });

  const boot = () =>
    startCompanionRuntime({
      engine: { homeDir, cwd: homeDir },
      companionOptions: { settingsFile },
    });

  let runtime = await boot();
  try {
    await runtime.companion.dispatch({
      type: "configureProvider",
      providerId: "codex",
      setupMode: "existing",
      binaryPath: FAKE_CODEX_BIN,
    });
    const findSubject = (nativeId: string) =>
      runtime.companion.getSnapshot().subjects.find((s) => s.key.nativeId === nativeId);
    await vi.waitFor(
      () =>
        expect(
          runtime.companion
            .getSnapshot()
            .engine.providers?.some((p) => p.instanceId === "codex" && p.status === "ready"),
        ).toBe(true),
      { timeout: 10000 },
    );

    // 1. In-place promotion (default) with custom name & marker files
    const startedInPlace = await runtime.companion.dispatch({
      type: "start",
      mode: "blank",
      providerId: "codex",
      prompt: "in-place scratch prompt",
    });
    if (startedInPlace.type !== "started") throw new Error("Expected Scratch thread");
    const inPlaceKey = startedInPlace.subjectKey;
    await vi.waitFor(
      () => {
        const s = findSubject(inPlaceKey.nativeId);
        expect(s?.workspaceDir).toBeTruthy();
        expect(s?.execution).toBe("idle");
        expect(s?.unreadOutcome?.result).toBe("completed");
      },
      { timeout: 15000 },
    );
    const inPlaceFolder = findSubject(inPlaceKey.nativeId)!.workspaceDir!;
    expect(findSubject(inPlaceKey.nativeId)?.isScratch).toBe(true);

    await FS.writeFile(Path.join(inPlaceFolder, "marker.txt"), "keep-me-in-place", "utf8");
    await FS.mkdir(Path.join(inPlaceFolder, "nested"), { recursive: true });
    await FS.writeFile(Path.join(inPlaceFolder, "nested", "info.json"), '{"ok":true}', "utf8");

    const inPlaceResult = await runtime.companion.dispatch({
      type: "promote",
      subjectKey: inPlaceKey,
      name: "In-Place Project",
    });
    expect(inPlaceResult).toMatchObject({
      type: "promoted",
      workspaceDir: inPlaceFolder,
      name: "In-Place Project",
      moved: false,
    });

    await vi.waitFor(
      () =>
        expect(findSubject(inPlaceKey.nativeId)).toMatchObject({
          isScratch: false,
          workspaceLabel: "In-Place Project",
          workspaceDir: inPlaceFolder,
        }),
      { timeout: 5000 },
    );

    // Marker files & history preserved
    expect(await FS.readFile(Path.join(inPlaceFolder, "marker.txt"), "utf8")).toBe("keep-me-in-place");
    expect(await FS.readFile(Path.join(inPlaceFolder, "nested", "info.json"), "utf8")).toBe('{"ok":true}');
    const inPlaceHistory = await runtime.companion.getHistory({ subjectKey: inPlaceKey });
    expect(inPlaceHistory.entries.some((e) => e.summary.includes("in-place scratch prompt"))).toBe(true);

    // Registered in Tomigarchy workspaces.json
    let registry = await readWorkspaceRegistry(settingsFile);
    expect(registry).toContainEqual(
      expect.objectContaining({
        path: inPlaceFolder,
        name: "In-Place Project",
      }),
    );

    // Promoting an already-promoted session is rejected
    await expect(
      runtime.companion.dispatch({
        type: "promote",
        subjectKey: inPlaceKey,
        name: "Again",
      }),
    ).rejects.toThrow(/Only Scratch sessions/i);

    // 2. Alternate destination promotion with marker files
    const startedMove = await runtime.companion.dispatch({
      type: "start",
      mode: "blank",
      providerId: "codex",
      prompt: "move scratch prompt",
    });
    if (startedMove.type !== "started") throw new Error("Expected Scratch thread");
    const moveKey = startedMove.subjectKey;
    await vi.waitFor(
      () => {
        const s = findSubject(moveKey.nativeId);
        expect(s?.workspaceDir).toBeTruthy();
        expect(s?.execution).toBe("idle");
        expect(s?.unreadOutcome?.result).toBe("completed");
      },
      { timeout: 15000 },
    );
    const moveSourceFolder = findSubject(moveKey.nativeId)!.workspaceDir!;
    await FS.writeFile(Path.join(moveSourceFolder, "moved-marker.txt"), "move-me-safely", "utf8");
    await FS.mkdir(Path.join(moveSourceFolder, "sub"), { recursive: true });
    await FS.writeFile(Path.join(moveSourceFolder, "sub", "data.txt"), "nested-payload", "utf8");

    // 2a. Collision: occupied directory must not overwrite files or orphan session
    const occupiedDir = Path.join(projectsParent, "occupied-dir");
    await FS.mkdir(occupiedDir, { recursive: true });
    await FS.writeFile(Path.join(occupiedDir, "existing.txt"), "do-not-overwrite", "utf8");
    await expect(
      runtime.companion.dispatch({
        type: "promote",
        subjectKey: moveKey,
        name: "Occupied",
        destinationDir: occupiedDir,
      }),
    ).rejects.toThrow(/already exists/i);
    expect(await FS.readFile(Path.join(occupiedDir, "existing.txt"), "utf8")).toBe("do-not-overwrite");
    expect(await FS.readFile(Path.join(moveSourceFolder, "moved-marker.txt"), "utf8")).toBe("move-me-safely");
    expect(findSubject(moveKey.nativeId)?.isScratch).toBe(true);

    // 2b. Invalid destinations: inside source folder, missing parent, trailing whitespace
    await expect(
      runtime.companion.dispatch({
        type: "promote",
        subjectKey: moveKey,
        name: "Inside",
        destinationDir: Path.join(moveSourceFolder, "child"),
      }),
    ).rejects.toThrow(/inside the current Scratch folder/i);

    await expect(
      runtime.companion.dispatch({
        type: "promote",
        subjectKey: moveKey,
        name: "MissingParent",
        destinationDir: Path.join(projectsParent, "no-such-parent", "app"),
      }),
    ).rejects.toThrow(/parent folder does not exist/i);

    await expect(
      runtime.companion.dispatch({
        type: "promote",
        subjectKey: moveKey,
        name: "Trailing",
        destinationDir: `${Path.join(projectsParent, "trailing")} `,
      }),
    ).rejects.toThrow(/whitespace/i);

    // 2c. Pre-flight failure (read-only parent) must fail before touching disk or engine
    const readonlyParent = Path.join(homeDir, "readonly-parent");
    await FS.mkdir(readonlyParent, { recursive: true });
    await FS.chmod(readonlyParent, 0o555);
    try {
      await expect(
        runtime.companion.dispatch({
          type: "promote",
          subjectKey: moveKey,
          name: "ReadonlyFail",
          destinationDir: Path.join(readonlyParent, "cannot-create"),
        }),
      ).rejects.toThrow(/Could not move Scratch folder/i);
    } finally {
      await FS.chmod(readonlyParent, 0o755);
    }
    expect(await FS.readFile(Path.join(moveSourceFolder, "moved-marker.txt"), "utf8")).toBe("move-me-safely");
    expect(findSubject(moveKey.nativeId)?.isScratch).toBe(true);
    expect(findSubject(moveKey.nativeId)?.workspaceDir).toBe(moveSourceFolder);

    // 2d. Successful move to alternate destination
    const targetDest = Path.join(projectsParent, "moved-project");
    const moveResult = await runtime.companion.dispatch({
      type: "promote",
      subjectKey: moveKey,
      name: "Moved Project",
      destinationDir: targetDest,
    });
    expect(moveResult).toMatchObject({
      type: "promoted",
      workspaceDir: targetDest,
      name: "Moved Project",
      moved: true,
    });

    await vi.waitFor(
      () =>
        expect(findSubject(moveKey.nativeId)).toMatchObject({
          isScratch: false,
          workspaceLabel: "Moved Project",
          workspaceDir: targetDest,
        }),
      { timeout: 5000 },
    );

    // Files moved, old scratch folder gone, history preserved
    expect(await FS.readFile(Path.join(targetDest, "moved-marker.txt"), "utf8")).toBe("move-me-safely");
    expect(await FS.readFile(Path.join(targetDest, "sub", "data.txt"), "utf8")).toBe("nested-payload");
    expect(await FS.lstat(moveSourceFolder).catch(() => undefined)).toBeUndefined();
    const moveHistory = await runtime.companion.getHistory({ subjectKey: moveKey });
    expect(moveHistory.entries.some((e) => e.summary.includes("move scratch prompt"))).toBe(true);

    registry = await readWorkspaceRegistry(settingsFile);
    expect(registry).toContainEqual(
      expect.objectContaining({
        path: targetDest,
        name: "Moved Project",
      }),
    );

    // 2e. Simulated engine project.update failure after file move must roll back files & not orphan session
    const startedRollback = await runtime.companion.dispatch({
      type: "start",
      mode: "blank",
      providerId: "codex",
      prompt: "rollback scratch prompt",
    });
    if (startedRollback.type !== "started") throw new Error("Expected Scratch thread");
    const rollbackKey = startedRollback.subjectKey;
    await vi.waitFor(
      () => {
        const s = findSubject(rollbackKey.nativeId);
        expect(s?.workspaceDir).toBeTruthy();
        expect(s?.execution).toBe("idle");
        expect(s?.unreadOutcome?.result).toBe("completed");
      },
      { timeout: 15000 },
    );
    const rollbackSourceFolder = findSubject(rollbackKey.nativeId)!.workspaceDir!;
    await FS.writeFile(Path.join(rollbackSourceFolder, "rollback-marker.txt"), "stay-safe", "utf8");

    const rollbackDest = Path.join(projectsParent, "rollback-target");
    failProjectRootUpdateFor = rollbackDest;
    await expect(
      runtime.companion.dispatch({
        type: "promote",
        subjectKey: rollbackKey,
        name: "Rollback Test",
        destinationDir: rollbackDest,
      }),
    ).rejects.toThrow(/Could not turn Scratch session into a project/i);
    failProjectRootUpdateFor = undefined;

    expect(await FS.lstat(rollbackDest).catch(() => undefined)).toBeUndefined();
    expect(await FS.readFile(Path.join(rollbackSourceFolder, "rollback-marker.txt"), "utf8")).toBe("stay-safe");
    await vi.waitFor(
      () =>
        expect(findSubject(rollbackKey.nativeId)).toMatchObject({
          isScratch: true,
          workspaceDir: rollbackSourceFolder,
        }),
      { timeout: 5000 },
    );

    // Retrying promote immediately after rollback succeeds cleanly
    const retryDest = Path.join(projectsParent, "rollback-retried");
    const retryResult = await runtime.companion.dispatch({
      type: "promote",
      subjectKey: rollbackKey,
      name: "Rollback Retried",
      destinationDir: retryDest,
    });
    expect(retryResult).toMatchObject({
      type: "promoted",
      workspaceDir: retryDest,
      name: "Rollback Retried",
      moved: true,
    });
    expect(await FS.readFile(Path.join(retryDest, "rollback-marker.txt"), "utf8")).toBe("stay-safe");

    // 3. Restart companion runtime and verify both promoted sessions persist cleanly
    await runtime.dispose();
    runtime = await boot();

    await vi.waitFor(
      () => {
        expect(findSubject(inPlaceKey.nativeId)).toMatchObject({
          isScratch: false,
          workspaceLabel: "In-Place Project",
          workspaceDir: inPlaceFolder,
        });
        expect(findSubject(moveKey.nativeId)).toMatchObject({
          isScratch: false,
          workspaceLabel: "Moved Project",
          workspaceDir: targetDest,
        });
      },
      { timeout: 10000 },
    );

    const restartedInPlaceHistory = await runtime.companion.getHistory({ subjectKey: inPlaceKey });
    expect(restartedInPlaceHistory.entries.some((e) => e.summary.includes("in-place scratch prompt"))).toBe(true);
    const restartedMoveHistory = await runtime.companion.getHistory({ subjectKey: moveKey });
    expect(restartedMoveHistory.entries.some((e) => e.summary.includes("move scratch prompt"))).toBe(true);
  } finally {
    failProjectRootUpdateFor = undefined;
    await runtime.dispose();
    await FS.rm(homeDir, { recursive: true, force: true });
  }
}, 45000);
