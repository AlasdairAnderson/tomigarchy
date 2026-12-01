import * as ChildProcess from "node:child_process";
import * as FS from "node:fs";
import * as OS from "node:os";
import * as Path from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vite-plus/test";

import {
  buildAvatarBuilderThreadTitle,
  buildAvatarGenerationPrompt,
  createCompanion,
  createDaemonSocketServer,
  decodeAvatarGenerateRequest,
  deriveAvatarPackId,
  discoverAvatarPacks,
  parseAvatarGenerateCliArgs,
  provisionAvatarStudioWorkspace,
  resolveAvatarBuilderSpec,
  sendSocketCommand,
  type StartThreadInput,
} from "../src/index.ts";

describe("Tomigarchy Avatar Builder, presets, studio workspace provisioning, and socket dispatch", () => {
  let tempDir: string;
  let origXdgDataHome: string | undefined;

  beforeEach(() => {
    tempDir = FS.mkdtempSync(Path.join(OS.tmpdir(), "tomigarchy-avatar-builder-test-"));
    origXdgDataHome = process.env.XDG_DATA_HOME;
    process.env.XDG_DATA_HOME = Path.join(tempDir, "xdg-data");
  });

  afterEach(() => {
    if (origXdgDataHome === undefined) {
      delete process.env.XDG_DATA_HOME;
    } else {
      process.env.XDG_DATA_HOME = origXdgDataHome;
    }
    FS.rmSync(tempDir, { recursive: true, force: true });
  });

  it("resolves Retro Pixel, Smooth Arcade (default), HD Illustrated, and Custom presets accurately", () => {
    // Default preset is smooth-arcade
    const defaultSpec = resolveAvatarBuilderSpec({ prompt: "Cyber fox" });
    expect(defaultSpec.preset).toBe("smooth-arcade");
    expect(defaultSpec.frameWidth).toBe(64);
    expect(defaultSpec.frameHeight).toBe(64);
    expect(defaultSpec.rows).toHaveLength(10);
    expect(defaultSpec.rows).toContain("completed");
    expect(defaultSpec.rows).toContain("dragging-left");
    expect(defaultSpec.rows).toContain("dragging-right");
    expect(defaultSpec.rows).toContain("sleeping");
    expect(defaultSpec.smooth).toBe(false);
    expect(defaultSpec.scalingMode).toBe("pixel");

    const retro = resolveAvatarBuilderSpec({ prompt: "Retro bot", preset: "retro-pixel" });
    expect(retro.frameWidth).toBe(32);
    expect(retro.frameHeight).toBe(32);
    expect(retro.rows).toEqual(["idle", "running", "attention", "unread", "failed", "stale"]);
    expect(retro.smooth).toBe(false);
    expect(retro.fps).toBe(8);

    const hd = resolveAvatarBuilderSpec({ prompt: "Illustrated owl", preset: "hd-illustrated" });
    expect(hd.frameWidth).toBe(128);
    expect(hd.frameHeight).toBe(128);
    expect(hd.rows.length).toBeGreaterThanOrEqual(11);
    expect(hd.rows).toContain("waving");
    expect(hd.rows).toContain("jumping");
    expect(hd.smooth).toBe(true);
    expect(hd.scalingMode).toBe("smooth");
    expect(hd.fps).toBeGreaterThanOrEqual(16);

    const custom = resolveAvatarBuilderSpec({
      prompt: "Hand-drawn cat",
      preset: "custom",
      artStyle: "hand-drawn",
      fps: 24,
      rowSet: "core-6",
      seedFromOmarchyTheme: true,
      themePalette: {
        background: "#111827",
        foreground: "#f8fafc",
        accent: "#38bdf8",
        urgent: "not-a-color",
      },
    });
    expect(custom.preset).toBe("custom");
    expect(custom.artStyle).toBe("hand-drawn");
    expect(custom.fps).toBe(24);
    expect(custom.rows).toHaveLength(6);
    expect(custom.smooth).toBe(true);
    expect(custom.seedFromOmarchyTheme).toBe(true);
    expect(custom.themePalette).toEqual({
      background: "#111827",
      foreground: "#f8fafc",
      accent: "#38bdf8",
    });
  });

  it("derives unique safe pack IDs avoiding starter-tomigarchy, starter-sentinel, and existing directories", () => {
    const userAvatarsDir = Path.join(tempDir, "avatars");
    FS.mkdirSync(userAvatarsDir, { recursive: true });

    expect(
      deriveAvatarPackId({ displayName: "Cyber Fox!", prompt: "fox", userAvatarsDir }),
    ).toBe("cyber-fox");

    // Never collides with reserved starter IDs
    expect(
      deriveAvatarPackId({ displayName: "starter-tomigarchy", prompt: "bot", userAvatarsDir }),
    ).toBe("custom-tomigarchy");
    expect(
      deriveAvatarPackId({ displayName: "starter-sentinel", prompt: "bot", userAvatarsDir }),
    ).toBe("custom-tomigarchy");

    // Appends numeric suffixes for unlimited custom packs
    FS.mkdirSync(Path.join(userAvatarsDir, "cyber-fox"), { recursive: true });
    expect(
      deriveAvatarPackId({ displayName: "Cyber Fox", prompt: "fox", userAvatarsDir }),
    ).toBe("cyber-fox-2");

    FS.mkdirSync(Path.join(userAvatarsDir, "cyber-fox-2"), { recursive: true });
    expect(
      deriveAvatarPackId({ displayName: "Cyber Fox", prompt: "fox", userAvatarsDir }),
    ).toBe("cyber-fox-3");
  });

  it("provisions isolated Avatar Studio workspace with valid generator and validator scripts", () => {
    const studioDir = Path.join(tempDir, "xdg-data", "tomigarchy", "avatar-studio");
    const userAvatarsDir = Path.join(tempDir, "xdg-data", "tomigarchy", "avatars");

    const studio = provisionAvatarStudioWorkspace({ studioDir, userAvatarsDir });
    expect(FS.existsSync(studio.agentsPath)).toBe(true);
    expect(FS.existsSync(studio.skillPath)).toBe(true);
    expect(FS.existsSync(studio.schemaPath)).toBe(true);
    expect(FS.existsSync(studio.validatorScriptPath)).toBe(true);
    expect(FS.existsSync(studio.referenceGeneratorPath)).toBe(true);

    // Exercise seeded reference_generator.py CLI directly + validate_avatar_pack.py end-to-end
    const testPackDir = Path.join(userAvatarsDir, "generated-panda");
    const genRun = ChildProcess.spawnSync(
      "python3",
      [studio.referenceGeneratorPath, testPackDir, "generated-panda", "Generated Panda"],
      { encoding: "utf8" },
    );
    expect(genRun.status).toBe(0);

    const valRun = ChildProcess.spawnSync("python3", [studio.validatorScriptPath, testPackDir], {
      encoding: "utf8",
    });
    expect(valRun.status).toBe(0);
    expect(valRun.stdout).toContain("VALID avatar pack");

    // Daemon pack discovery immediately recognizes the generated pack
    const discovered = discoverAvatarPacks(userAvatarsDir);
    expect(discovered.some((p) => p.manifest.id === "generated-panda")).toBe(true);

    // Reserved starter-tomigarchy and legacy starter-sentinel IDs must both be rejected by validator
    for (const reservedId of ["starter-tomigarchy", "starter-sentinel"]) {
      const reservedPackDir = Path.join(userAvatarsDir, `reserved-${reservedId}`);
      FS.mkdirSync(reservedPackDir, { recursive: true });
      FS.copyFileSync(Path.join(testPackDir, "sprites.png"), Path.join(reservedPackDir, "sprites.png"));
      FS.writeFileSync(
        Path.join(reservedPackDir, "avatar.json"),
        JSON.stringify({
          schemaVersion: 1,
          id: reservedId,
          name: "Fake Starter",
          version: "1.0.0",
          author: "Test",
          license: "MIT",
          spriteSheet: "sprites.png",
          frameWidth: 32,
          frameHeight: 32,
          animations: { idle: { row: 0, frameCount: 4 } },
        }),
      );
      const reservedVal = ChildProcess.spawnSync("python3", [studio.validatorScriptPath, reservedPackDir], {
        encoding: "utf8",
      });
      expect(reservedVal.status).toBe(1);
      expect(reservedVal.stderr).toContain("Reserved pack id");
    }

    // Out-of-bounds row must be rejected by validator
    const badPackDir = Path.join(userAvatarsDir, "oob-pack");
    FS.mkdirSync(badPackDir, { recursive: true });
    FS.copyFileSync(Path.join(testPackDir, "sprites.png"), Path.join(badPackDir, "sprites.png"));
    FS.writeFileSync(
      Path.join(badPackDir, "avatar.json"),
      JSON.stringify({
        schemaVersion: 1,
        id: "oob-pack",
        name: "OOB Pack",
        version: "1.0.0",
        author: "Test",
        license: "MIT",
        spriteSheet: "sprites.png",
        frameWidth: 32,
        frameHeight: 32,
        animations: {
          idle: { row: 0, frameCount: 4 },
          sleeping: { row: 12, frameCount: 4 },
        },
      }),
    );
    const badVal = ChildProcess.spawnSync("python3", [studio.validatorScriptPath, badPackDir], {
      encoding: "utf8",
    });
    expect(badVal.status).toBe(1);
    expect(badVal.stderr).toContain("exceed sheet height");
  });

  it("constructs structured builder prompts with preset constraints and optional Omarchy theme palette", () => {
    const req = decodeAvatarGenerateRequest({
      prompt: "Neon space cat with headset",
      displayName: "Space Cat",
      preset: "hd-illustrated",
      seedFromOmarchyTheme: true,
      themePalette: {
        background: "#0f172a",
        accent: "#38bdf8",
        urgent: "#f43f5e",
      },
    });
    const spec = resolveAvatarBuilderSpec(req);
    const prompt = buildAvatarGenerationPrompt({
      request: req,
      spec,
      packId: "space-cat",
      packDir: "/tmp/avatars/space-cat",
      studioDir: "/tmp/avatar-studio",
    });

    expect(buildAvatarBuilderThreadTitle(req)).toBe("Avatar Builder: Space Cat");
    expect(prompt).toContain("Neon space cat with headset");
    expect(prompt).toContain("128x128");
    expect(prompt).toContain("smooth: true");
    expect(prompt).toContain("waving");
    expect(prompt).toContain("jumping");
    expect(prompt).toContain("#38bdf8");
    expect(prompt).toContain("#f43f5e");
    expect(prompt).toContain("/tmp/avatars/space-cat");
    expect(prompt).toContain("validate_avatar_pack.py");

    const parsedCli = parseAvatarGenerateCliArgs([
      "--prompt=Neon space cat",
      "--preset=custom",
      "--frame-width=128",
      "--frame-height=128",
      "--fps=24",
      "--row-set=extended-10+",
      "--seed-theme",
    ]);
    expect(parsedCli.ok).toBe(true);
    if (parsedCli.ok) {
      expect(parsedCli.payload.frameWidth).toBe(128);
      expect(parsedCli.payload.frameHeight).toBe(128);
      expect(parsedCli.payload.fps).toBe(24);
      expect(parsedCli.payload.seedFromOmarchyTheme).toBe(true);
    }
  });

  it("handles daemon socket avatarGenerate command, provisions studio, and starts a managed builder thread", async () => {
    const companion = createCompanion();
    companion.setEngineStatus({ connected: true });
    const startCalls: Array<StartThreadInput & { cwd: string; providerId: string }> = [];
    let threadSeq = 0;

    companion.registerSourceHandlers("t3-engine", {
      start: async (input) => {
        startCalls.push(input);
        threadSeq += 1;
        return {
          subjectKey: {
            environmentId: "env-local",
            kind: "agent-thread",
            providerId: input.providerId,
            providerInstanceId: input.providerInstanceId ?? "codex:default",
            nativeId: `builder-thread-${threadSeq}`,
          },
        };
      },
    });

    const sockDir = FS.mkdtempSync(Path.join("/tmp", "tg-avb-"));
    const socketPath = Path.join(sockDir, "c.sock");
    const server = createDaemonSocketServer(companion);
    await new Promise<void>((resolve, reject) => {
      server.once("error", reject);
      server.listen(socketPath, () => {
        server.off("error", reject);
        resolve();
      });
    });

    try {
      const resp = await sendSocketCommand(socketPath, {
        command: "avatarGenerate",
        prompt: "Cozy pixel red panda with lantern",
        displayName: "Lantern Panda",
        preset: "smooth-arcade",
        seedFromOmarchyTheme: true,
        themePalette: {
          accent: "#22c55e",
          foreground: "#e2e8f0",
        },
      });

      expect(resp).toMatchObject({ ok: true });
      const result = resp.result as Record<string, unknown>;
      expect(result.type).toBe("started");
      expect(result.subjectId).toBe("env-local:agent-thread:codex:codex%3Adefault:builder-thread-1");
      expect(result.packId).toBe("lantern-panda");
      expect(result.preset).toBe("smooth-arcade");

      // Create the first pack directory and verify a second builder call derives a unique packId
      FS.mkdirSync(String(result.packDir), { recursive: true });
      const resp2 = await sendSocketCommand(socketPath, {
        command: "avatarGenerate",
        prompt: "Second lantern panda variant",
        displayName: "Lantern Panda",
        preset: "retro-pixel",
      });
      expect(resp2).toMatchObject({ ok: true });
      expect((resp2.result as Record<string, unknown>).packId).toBe("lantern-panda-2");
      expect((resp2.result as Record<string, unknown>).subjectId).toBe(
        "env-local:agent-thread:codex:codex%3Adefault:builder-thread-2",
      );

      const expectedStudioDir = Path.join(
        process.env.XDG_DATA_HOME!,
        "tomigarchy",
        "avatar-studio",
      );
      expect(result.studioDir).toBe(expectedStudioDir);
      expect(FS.existsSync(Path.join(expectedStudioDir, "SKILL.md"))).toBe(true);
      expect(FS.existsSync(Path.join(expectedStudioDir, "validate_avatar_pack.py"))).toBe(true);

      expect(startCalls).toHaveLength(2);
      expect(startCalls[0]!.cwd).toBe(expectedStudioDir);
      expect(startCalls[0]!.title).toBe("Avatar Builder: Lantern Panda");
      expect(startCalls[0]!.prompt).toContain("Cozy pixel red panda with lantern");
      expect(startCalls[0]!.prompt).toContain("64x64");
      expect(startCalls[0]!.prompt).toContain("#22c55e");
      expect(startCalls[1]!.prompt).toContain("32x32");
    } finally {
      server.close();
      await companion.dispose();
      FS.rmSync(sockDir, { recursive: true, force: true });
    }
  });
});
