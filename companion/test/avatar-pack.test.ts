import * as FS from "node:fs";
import * as OS from "node:os";
import * as Path from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vite-plus/test";

import {
  discoverAvatarPacks,
  isValidAnimationDef,
  resolveAvatarAnimation,
  validateAvatarManifest,
  type AvatarManifest,
} from "../src/index.ts";

describe("Avatar pack manifest validation, animation resolution, and fallback safety", () => {
  let tempDir: string;

  beforeEach(() => {
    tempDir = FS.mkdtempSync(Path.join(OS.tmpdir(), "tomigarchy-avatar-tests-"));
  });

  afterEach(() => {
    FS.rmSync(tempDir, { recursive: true, force: true });
  });

  const validStarterManifest: AvatarManifest = {
    schemaVersion: 1,
    id: "test-bot",
    name: "Test Bot",
    version: "1.0.0",
    author: "Test Author",
    license: "CC0-1.0",
    spriteSheet: "sprites.png",
    frameWidth: 32,
    frameHeight: 32,
    fps: 8,
    animations: {
      idle: { row: 0, frameCount: 4, fps: 4, loop: true },
      running: { row: 1, frameCount: 4, fps: 8, loop: true },
      attention: { row: 2, frameCount: 4, fps: 6, loop: true },
      unread: { row: 3, frameCount: 4, fps: 6, loop: true },
      failed: { row: 4, frameCount: 4, fps: 4, loop: true },
      stale: { row: 5, frameCount: 2, fps: 2, loop: true },
    },
  };

  it("validates a complete, conformant avatar pack manifest", () => {
    const dummySprite = Path.join(tempDir, "sprites.png");
    FS.writeFileSync(dummySprite, "fake-png-data");

    const result = validateAvatarManifest(validStarterManifest, {
      baseDir: tempDir,
      checkFileExists: true,
    });

    expect(result.valid).toBe(true);
    expect(result.errors).toHaveLength(0);
    expect(result.manifest?.id).toBe("test-bot");
    expect(result.manifest?.frameWidth).toBe(32);
    expect(result.manifest?.frameHeight).toBe(32);
    expect(result.absoluteSpriteSheetPath).toBe(dummySprite);
  });

  it("rejects manifest with unsupported schemaVersion or missing required fields", () => {
    const badSchema = { ...validStarterManifest, schemaVersion: 2 };
    const res1 = validateAvatarManifest(badSchema);
    expect(res1.valid).toBe(false);
    expect(res1.errors.some((e) => e.includes("schemaVersion"))).toBe(true);

    const missingId = { ...validStarterManifest, id: "" };
    const res2 = validateAvatarManifest(missingId);
    expect(res2.valid).toBe(false);
    expect(res2.errors.some((e) => e.includes("id"))).toBe(true);

    const nonObject = "not a manifest object";
    const res3 = validateAvatarManifest(nonObject);
    expect(res3.valid).toBe(false);
  });

  it("rejects invalid dimensions and non-positive numbers", () => {
    const zeroWidth = { ...validStarterManifest, frameWidth: 0 };
    expect(validateAvatarManifest(zeroWidth).valid).toBe(false);

    const negativeHeight = { ...validStarterManifest, frameHeight: -16 };
    expect(validateAvatarManifest(negativeHeight).valid).toBe(false);

    const floatWidth = { ...validStarterManifest, frameWidth: 32.5 };
    expect(validateAvatarManifest(floatWidth).valid).toBe(false);
  });

  it("prevents directory traversal in spriteSheet path", () => {
    const escapingManifest = {
      ...validStarterManifest,
      spriteSheet: "../../etc/shadow",
    };
    const res = validateAvatarManifest(escapingManifest, { baseDir: tempDir });
    expect(res.valid).toBe(false);
    expect(res.errors.some((e) => e.includes("escapes"))).toBe(true);
  });

  it("falls back gracefully to idle when optional animation rows are missing or malformed", () => {
    // Only idle is provided
    const minimalManifest: AvatarManifest = {
      schemaVersion: 1,
      id: "minimal-bot",
      name: "Minimal Bot",
      version: "1.0.0",
      author: "Minimal",
      license: "MIT",
      spriteSheet: "sprites.png",
      frameWidth: 24,
      frameHeight: 24,
      fps: 6,
      animations: {
        idle: { row: 0, frameCount: 2, fps: 3, loop: true },
      },
    };

    // When running is requested but missing -> falls back to idle
    const runningAnim = resolveAvatarAnimation(minimalManifest, "running");
    expect(runningAnim.effectiveState).toBe("idle");
    expect(runningAnim.row).toBe(0);
    expect(runningAnim.frameCount).toBe(2);

    // When attention is requested but missing -> falls back to idle
    const attnAnim = resolveAvatarAnimation(minimalManifest, "attention");
    expect(attnAnim.effectiveState).toBe("idle");

    // When failed is requested but missing -> falls back to idle
    const failAnim = resolveAvatarAnimation(minimalManifest, "failed");
    expect(failAnim.effectiveState).toBe("idle");

    // When stale is requested but missing -> falls back to idle
    const staleAnim = resolveAvatarAnimation(minimalManifest, "stale");
    expect(staleAnim.effectiveState).toBe("idle");
  });

  it("falls back to safe default if entire manifest or animations object is undefined", () => {
    const resolved = resolveAvatarAnimation(undefined, "running");
    expect(resolved.effectiveState).toBe("idle");
    expect(resolved.row).toBe(0);
    expect(resolved.frameCount).toBe(1);
  });

  it("discovers both bundled and user avatar packs and prioritizes user pack if IDs match", () => {
    const bundledDir = Path.join(tempDir, "bundled");
    const userDir = Path.join(tempDir, "user");

    const starterPackDir = Path.join(bundledDir, "starter");
    FS.mkdirSync(starterPackDir, { recursive: true });
    FS.writeFileSync(Path.join(starterPackDir, "sprites.png"), "bundled-sprite");
    FS.writeFileSync(
      Path.join(starterPackDir, "avatar.json"),
      JSON.stringify(validStarterManifest),
    );

    const userPackDir = Path.join(userDir, "custom-pack");
    FS.mkdirSync(userPackDir, { recursive: true });
    FS.writeFileSync(Path.join(userPackDir, "sprites.png"), "user-sprite");
    const userManifest = {
      ...validStarterManifest,
      id: "custom-pack",
      name: "User Custom Pack",
    };
    FS.writeFileSync(
      Path.join(userPackDir, "avatar.json"),
      JSON.stringify(userManifest),
    );

    // Also place a malformed pack that should be skipped cleanly
    const badPackDir = Path.join(userDir, "corrupted-pack");
    FS.mkdirSync(badPackDir, { recursive: true });
    FS.writeFileSync(Path.join(badPackDir, "avatar.json"), "{ invalid json ");

    const discovered = discoverAvatarPacks(userDir, bundledDir);
    expect(discovered).toHaveLength(2);

    const ids = discovered.map((p) => p.manifest.id);
    expect(ids).toContain("custom-pack");
    expect(ids).toContain("test-bot");

    const customEntry = discovered.find((p) => p.manifest.id === "custom-pack");
    expect(customEntry?.isBundled).toBe(false);

    const bundledEntry = discovered.find((p) => p.manifest.id === "test-bot");
    expect(bundledEntry?.isBundled).toBe(true);
  });

  it("verifies bundled starter avatar in repository", () => {
    const repoStarterPath = Path.resolve(__dirname, "../../avatars/starter/avatar.json");
    expect(FS.existsSync(repoStarterPath)).toBe(true);

    const raw = JSON.parse(FS.readFileSync(repoStarterPath, "utf8"));
    const res = validateAvatarManifest(raw, {
      baseDir: Path.dirname(repoStarterPath),
      checkFileExists: true,
    });

    expect(res.valid).toBe(true);
    expect(res.manifest?.id).toBe("starter-sentinel");
    expect(res.manifest?.animations.idle).toBeDefined();
    expect(res.manifest?.animations.running).toBeDefined();
    expect(res.manifest?.animations.attention).toBeDefined();
    expect(res.manifest?.animations.unread).toBeDefined();
    expect(res.manifest?.animations.failed).toBeDefined();
    expect(res.manifest?.animations.stale).toBeDefined();
  });
});
