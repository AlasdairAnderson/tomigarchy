import * as FS from "node:fs";
import * as OS from "node:os";
import * as Path from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vite-plus/test";

import {
  DEFAULT_FALLBACK_AVATAR_ID,
  EXTENDED_AVATAR_STATES,
  LEGACY_DEFAULT_AVATAR_IDS,
  deleteUserAvatarPack,
  discoverAvatarPacks,
  isBundledDefaultAvatarId,
  isValidAnimationDef,
  normalizeAvatarPackId,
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
    const pluginStarterPath = Path.resolve(__dirname, "../../plugin/avatars/starter/avatar.json");
    expect(FS.existsSync(repoStarterPath)).toBe(true);
    expect(FS.existsSync(pluginStarterPath)).toBe(true);

    // Both avatars/starter/ and plugin/avatars/starter/ must stay in sync
    expect(FS.readFileSync(pluginStarterPath, "utf8")).toBe(FS.readFileSync(repoStarterPath, "utf8"));
    const repoSpriteBuf = FS.readFileSync(Path.resolve(__dirname, "../../avatars/starter/sprites.png"));
    const pluginSpriteBuf = FS.readFileSync(Path.resolve(__dirname, "../../plugin/avatars/starter/sprites.png"));
    expect(pluginSpriteBuf.equals(repoSpriteBuf)).toBe(true);

    const raw = JSON.parse(FS.readFileSync(repoStarterPath, "utf8"));
    const res = validateAvatarManifest(raw, {
      baseDir: Path.dirname(repoStarterPath),
      checkFileExists: true,
    });

    expect(res.valid).toBe(true);
    expect(res.manifest?.id).toBe("starter-tomigarchy");
    expect(res.manifest?.name).toBe("Starter Tomigarchy");
    expect(res.manifest?.version).toBe("3.0.0");
    expect(res.manifest?.frameWidth).toBe(64);
    expect(res.manifest?.frameHeight).toBe(64);
    expect(res.manifest?.scalingMode).toBe("pixel");

    const requiredStates = [
      "idle",
      "idle:blink",
      "idle:fidget",
      "idle:read",
      "idle:sleep",
      "idle:wake",
      "stale",
      "running",
      "running:typing",
      "running:searching",
      "running:pondering",
      "attention",
      "attention:wave",
      "attention:bounce",
      "attention:tap_glass",
      "unread_outcome",
      "unread",
      "unread_outcome:celebrate",
      "failed",
      "failed:dizzy",
      "pet:drag",
      "pet:fall",
      "pet:land",
      "pet:walk",
    ];
    for (const state of requiredStates) {
      expect(res.manifest?.animations[state]).toBeDefined();
    }

    // Verify loopDelayMs, one-shot next chaining, and directional pet:walk mirroring
    expect(res.manifest?.animations.idle?.loopDelayMs).toBeGreaterThan(0);
    expect(res.manifest?.animations["idle:wake"]?.loop).toBe(false);
    expect(res.manifest?.animations["idle:wake"]?.next).toBe("idle");
    expect(res.manifest?.animations["unread_outcome:celebrate"]?.loop).toBe(false);
    expect(res.manifest?.animations["unread_outcome:celebrate"]?.next).toBe("unread_outcome");
    expect(res.manifest?.animations["failed:dizzy"]?.loop).toBe(false);
    expect(res.manifest?.animations["failed:dizzy"]?.next).toBe("failed");
    expect(res.manifest?.animations["pet:land"]?.loop).toBe(false);
    expect(res.manifest?.animations["pet:land"]?.next).toBe("idle");

    const walkLeft = resolveAvatarAnimation(res.manifest, "pet:walk_left");
    const walkRight = resolveAvatarAnimation(res.manifest, "pet:walk_right");
    expect(walkLeft.effectiveState).toBe("pet:walk");
    expect(walkLeft.flipX).toBe(true);
    expect(walkRight.effectiveState).toBe("pet:walk");
    expect(walkRight.flipX).toBe(false);

    // Verify PNG header dimensions cover all declared rows
    const pngWidth = repoSpriteBuf.readUInt32BE(16);
    const pngHeight = repoSpriteBuf.readUInt32BE(20);
    const maxRow = Math.max(...Object.values(res.manifest!.animations).map((a) => a.row));
    expect(pngWidth).toBeGreaterThanOrEqual(res.manifest!.frameWidth * 4);
    expect(pngHeight).toBeGreaterThanOrEqual((maxRow + 1) * res.manifest!.frameHeight);
  });

  it("validates extended animationDef properties (frameDurations, loopDelayMs, next, flipX)", () => {
    const validExtended = {
      ...validStarterManifest,
      animations: {
        idle: {
          row: 0,
          frameCount: 4,
          fps: 4,
          loop: true,
          frameDurations: [200, 120, 120, 180],
          loopDelayMs: 2500,
          flipX: false,
        },
        "running:wake": {
          row: 1,
          frameCount: 3,
          loop: false,
          frameDurations: [80, 90, 110],
          next: "running",
          flipX: true,
        },
      },
    };

    const ok = validateAvatarManifest(validExtended);
    expect(ok.valid).toBe(true);
    expect(ok.manifest?.animations.idle?.frameDurations).toEqual([200, 120, 120, 180]);
    expect(ok.manifest?.animations.idle?.loopDelayMs).toBe(2500);
    expect(ok.manifest?.animations["running:wake"]?.next).toBe("running");
    expect(ok.manifest?.animations["running:wake"]?.flipX).toBe(true);

    // Mismatched frameDurations length
    expect(
      isValidAnimationDef({
        row: 0,
        frameCount: 4,
        frameDurations: [100, 100],
      }),
    ).toBe(false);
    expect(
      validateAvatarManifest({
        ...validStarterManifest,
        animations: {
          idle: validStarterManifest.animations.idle,
          running: { row: 1, frameCount: 4, frameDurations: [100, 100] },
        },
      }).valid,
    ).toBe(false);

    // Non-positive frameDurations element
    expect(
      isValidAnimationDef({
        row: 0,
        frameCount: 2,
        frameDurations: [100, 0],
      }),
    ).toBe(false);
    expect(
      isValidAnimationDef({
        row: 0,
        frameCount: 2,
        frameDurations: [100, -50],
      }),
    ).toBe(false);

    // Negative loopDelayMs
    expect(
      isValidAnimationDef({
        row: 0,
        frameCount: 2,
        loopDelayMs: -1,
      }),
    ).toBe(false);
    expect(
      isValidAnimationDef({
        row: 0,
        frameCount: 2,
        loopDelayMs: 0,
      }),
    ).toBe(true);

    // Empty or non-string next
    expect(
      isValidAnimationDef({
        row: 0,
        frameCount: 2,
        loop: false,
        next: "",
      }),
    ).toBe(false);

    // Non-boolean flipX
    expect(
      isValidAnimationDef({
        row: 0,
        frameCount: 2,
        flipX: "yes",
      }),
    ).toBe(false);
  });

  it("validates scalingMode, smooth shorthand, and sandboxed sounds assets", () => {
    const soundDir = Path.join(tempDir, "sfx");
    FS.mkdirSync(soundDir, { recursive: true });
    FS.writeFileSync(Path.join(tempDir, "sprites.png"), "fake-png");
    const validOgg = Path.join(soundDir, "ping.ogg");
    const validWav = Path.join(soundDir, "land.wav");
    FS.writeFileSync(validOgg, Buffer.alloc(1024));
    FS.writeFileSync(validWav, Buffer.alloc(524288)); // exact 512 KB limit

    const resDefault = validateAvatarManifest(validStarterManifest, {
      baseDir: tempDir,
      checkFileExists: true,
    });
    expect(resDefault.valid).toBe(true);
    expect(resDefault.manifest?.scalingMode).toBe("pixel");

    const resSmoothMode = validateAvatarManifest({
      ...validStarterManifest,
      scalingMode: "smooth",
      sounds: {
        attention: "sfx/ping.ogg",
        "pet:land": "sfx/land.wav",
      },
    }, {
      baseDir: tempDir,
      checkFileExists: true,
    });
    expect(resSmoothMode.valid).toBe(true);
    expect(resSmoothMode.manifest?.scalingMode).toBe("smooth");
    expect(resSmoothMode.manifest?.sounds).toEqual({
      attention: "sfx/ping.ogg",
      "pet:land": "sfx/land.wav",
    });
    expect(resSmoothMode.absoluteSoundPaths).toEqual({
      attention: validOgg,
      "pet:land": validWav,
    });

    const resSmoothFlag = validateAvatarManifest({
      ...validStarterManifest,
      smooth: true,
    });
    expect(resSmoothFlag.valid).toBe(true);
    expect(resSmoothFlag.manifest?.smooth).toBe(true);
    expect(resSmoothFlag.manifest?.scalingMode).toBe("smooth");

    // Invalid scalingMode or smooth
    expect(
      validateAvatarManifest({
        ...validStarterManifest,
        scalingMode: "nearest",
      }).valid,
    ).toBe(false);
    expect(
      validateAvatarManifest({
        ...validStarterManifest,
        smooth: "true",
      }).valid,
    ).toBe(false);

    // Reject path traversal & absolute paths in sounds (even without baseDir)
    expect(
      validateAvatarManifest({
        ...validStarterManifest,
        sounds: { attention: "../escape.ogg" },
      }).valid,
    ).toBe(false);
    expect(
      validateAvatarManifest({
        ...validStarterManifest,
        sounds: { attention: "/tmp/abs.wav" },
      }).valid,
    ).toBe(false);
    expect(
      validateAvatarManifest({
        ...validStarterManifest,
        sounds: { attention: "sfx/../../etc/passwd.ogg" },
      }, { baseDir: tempDir }).valid,
    ).toBe(false);

    // Reject unsupported audio extensions
    expect(
      validateAvatarManifest({
        ...validStarterManifest,
        sounds: { attention: "sfx/ping.mp3" },
      }).valid,
    ).toBe(false);

    // Reject missing sound file on disk
    expect(
      validateAvatarManifest({
        ...validStarterManifest,
        sounds: { attention: "sfx/missing.ogg" },
      }, { baseDir: tempDir, checkFileExists: true }).valid,
    ).toBe(false);

    // Reject sound file > 524288 bytes (512 KB)
    const oversizedWav = Path.join(soundDir, "oversized.wav");
    FS.writeFileSync(oversizedWav, Buffer.alloc(524289));
    const oversizedRes = validateAvatarManifest({
      ...validStarterManifest,
      sounds: { attention: "sfx/oversized.wav" },
    }, { baseDir: tempDir, checkFileExists: true });
    expect(oversizedRes.valid).toBe(false);
    expect(oversizedRes.errors.some((e) => e.includes("524288"))).toBe(true);

    // Reject symlink escaping pack directory
    const outsideOgg = Path.join(OS.tmpdir(), `outside-${Date.now()}.ogg`);
    FS.writeFileSync(outsideOgg, Buffer.alloc(64));
    try {
      const symlinkPath = Path.join(soundDir, "escape-link.ogg");
      FS.symlinkSync(outsideOgg, symlinkPath);
      const symlinkRes = validateAvatarManifest({
        ...validStarterManifest,
        sounds: { attention: "sfx/escape-link.ogg" },
      }, { baseDir: tempDir, checkFileExists: true });
      expect(symlinkRes.valid).toBe(false);
    } finally {
      FS.rmSync(outsideOgg, { force: true });
    }
  });

  it("resolves <state>:<substate> hierarchically and auto-flips pet:walk_left from pet:walk", () => {
    const richManifest: AvatarManifest = {
      ...validStarterManifest,
      animations: {
        idle: { row: 0, frameCount: 4, fps: 3, loop: true, loopDelayMs: 2000 },
        "idle:blink": {
          row: 6,
          frameCount: 3,
          frameDurations: [80, 60, 80],
          loop: false,
          next: "idle",
        },
        running: { row: 1, frameCount: 4, fps: 6, loop: true },
        "running:searching": { row: 7, frameCount: 4, fps: 8, loop: true },
        unread: { row: 3, frameCount: 4, fps: 4, loop: true },
        "pet:walk": { row: 8, frameCount: 4, fps: 8, loop: true, flipX: false },
      },
    };

    // 1. Exact <state>:<substate> match preserves extended timing/chaining metadata
    const blink = resolveAvatarAnimation(richManifest, "idle:blink");
    expect(blink.effectiveState).toBe("idle:blink");
    expect(blink.row).toBe(6);
    expect(blink.frameDurations).toEqual([80, 60, 80]);
    expect(blink.loop).toBe(false);
    expect(blink.next).toBe("idle");
    expect(blink.loopDelayMs).toBe(0);
    expect(blink.flipX).toBe(false);

    const searching = resolveAvatarAnimation(richManifest, "running:searching");
    expect(searching.effectiveState).toBe("running:searching");
    expect(searching.row).toBe(7);

    // 2. Missing substate falls back to top-level <state>
    const pondering = resolveAvatarAnimation(richManifest, "running:pondering");
    expect(pondering.effectiveState).toBe("running");
    expect(pondering.row).toBe(1);

    // 3. Preserves unread_outcome <-> unread alias during <state>:<substate> fallback
    const celebrate = resolveAvatarAnimation(richManifest, "unread_outcome:celebrate");
    expect(celebrate.effectiveState).toBe("unread");
    expect(celebrate.row).toBe(3);

    // 4. Missing top-level state falls back to idle
    const tapGlass = resolveAvatarAnimation(richManifest, "attention:tap_glass");
    expect(tapGlass.effectiveState).toBe("idle");
    expect(tapGlass.row).toBe(0);
    expect(tapGlass.loopDelayMs).toBe(2000);

    // 5. Directional walk fallback from pet:walk
    const walkLeft = resolveAvatarAnimation(richManifest, "pet:walk_left");
    expect(walkLeft.effectiveState).toBe("pet:walk");
    expect(walkLeft.row).toBe(8);
    expect(walkLeft.flipX).toBe(true);

    const walkRight = resolveAvatarAnimation(richManifest, "pet:walk_right");
    expect(walkRight.effectiveState).toBe("pet:walk");
    expect(walkRight.row).toBe(8);
    expect(walkRight.flipX).toBe(false);

    // Inverted base pet:walk (e.g. sprite drawn facing left by default)
    const leftFacingManifest: AvatarManifest = {
      ...validStarterManifest,
      animations: {
        idle: { row: 0, frameCount: 4, fps: 3, loop: true },
        "pet:walk": { row: 8, frameCount: 4, fps: 8, loop: true, flipX: true },
      },
    };
    expect(resolveAvatarAnimation(leftFacingManifest, "pet:walk_left").flipX).toBe(false);
    expect(resolveAvatarAnimation(leftFacingManifest, "pet:walk_right").flipX).toBe(true);

    // Explicit pet:walk_left overrides directional fallback without inversion
    const explicitWalkManifest: AvatarManifest = {
      ...richManifest,
      animations: {
        ...richManifest.animations,
        "pet:walk_left": { row: 9, frameCount: 4, fps: 8, loop: true, flipX: false },
      },
    };
    const explicitLeft = resolveAvatarAnimation(explicitWalkManifest, "pet:walk_left");
    expect(explicitLeft.effectiveState).toBe("pet:walk_left");
    expect(explicitLeft.row).toBe(9);
    expect(explicitLeft.flipX).toBe(false);
  });

  it("declares extended timing, chaining, scaling, and sound properties in avatars/schema.json", () => {
    const schemaPath = Path.resolve(__dirname, "../../avatars/schema.json");
    const schema = JSON.parse(FS.readFileSync(schemaPath, "utf8")) as {
      properties: Record<string, unknown> & {
        sounds?: { additionalProperties?: { pattern?: string } };
      };
      $defs: { animationDef: { properties: Record<string, unknown> } };
    };

    expect(schema.properties.scalingMode).toBeDefined();
    expect(schema.properties.smooth).toBeDefined();
    expect(schema.properties.sounds).toBeDefined();
    expect(schema.$defs.animationDef.properties.frameDurations).toBeDefined();
    expect(schema.$defs.animationDef.properties.loopDelayMs).toBeDefined();
    expect(schema.$defs.animationDef.properties.next).toBeDefined();
    expect(schema.$defs.animationDef.properties.flipX).toBeDefined();

    const soundPattern = new RegExp(schema.properties.sounds!.additionalProperties!.pattern!);
    expect(soundPattern.test("sfx/ping.ogg")).toBe(true);
    expect(soundPattern.test("sfx/LAND.WAV")).toBe(true);
    expect(soundPattern.test("../escape.ogg")).toBe(false);
    expect(soundPattern.test("/abs/sound.wav")).toBe(false);
    expect(soundPattern.test("\\unc\\sound.wav")).toBe(false);
    expect(soundPattern.test("C:sound.wav")).toBe(false);
    expect(soundPattern.test("file://sound.ogg")).toBe(false);
    expect(soundPattern.test("sfx/bad.mp3")).toBe(false);
  });

  it("validates >6-row sprite sheets, up to 64 frames, fps 0.5..60, rowSpan/columnsPerRow, and smooth default false", () => {
    const multiRowManifest = {
      ...validStarterManifest,
      id: "highres-multi-row",
      fps: 0.5,
      smooth: true,
      animations: {
        idle: { row: 0, frameCount: 8, fps: 12, loop: true },
        running: { row: 1, frameCount: 64, rowSpan: 4, columnsPerRow: 16, fps: 60, loop: true },
        attention: { row: 5, frameCount: 12, rowSpan: 2, columnsPerRow: 6, fps: 8, loop: true },
        completed: { row: 7, frameCount: 10, rowSpan: 2, columnsPerRow: 5, fps: 12 },
        dragging: { row: 9, frameCount: 6, fps: 10 },
        "dragging-left": { row: 10, frameCount: 6, fps: 10 },
        "dragging-right": { row: 11, frameCount: 6, fps: 10 },
        waving: { row: 12, frameCount: 8, fps: 10 },
        jumping: { row: 13, frameCount: 8, fps: 12 },
        sleeping: { row: 14, frameCount: 4, fps: 0.5 },
      },
    };

    const res = validateAvatarManifest(multiRowManifest);
    expect(res.valid).toBe(true);
    expect(res.manifest?.smooth).toBe(true);
    expect(res.manifest?.scalingMode).toBe("smooth");
    expect(res.manifest?.animations.running?.frameCount).toBe(64);
    expect(res.manifest?.animations.running?.rowSpan).toBe(4);
    expect(res.manifest?.animations.running?.columnsPerRow).toBe(16);
    expect(res.manifest?.animations.sleeping?.row).toBe(14);

    // Default smooth is false when omitted
    const defaultRes = validateAvatarManifest(validStarterManifest);
    expect(defaultRes.valid).toBe(true);
    expect(defaultRes.manifest?.smooth).toBe(false);
    expect(defaultRes.manifest?.scalingMode).toBe("pixel");

    // Reject frameCount > 64
    expect(isValidAnimationDef({ row: 0, frameCount: 65 })).toBe(false);

    // Reject fps outside 0.5..60
    expect(isValidAnimationDef({ row: 0, frameCount: 4, fps: 0.4 })).toBe(false);
    expect(isValidAnimationDef({ row: 0, frameCount: 4, fps: 61 })).toBe(false);
    expect(validateAvatarManifest({ ...validStarterManifest, fps: 0.25 }).valid).toBe(false);
    expect(validateAvatarManifest({ ...validStarterManifest, fps: 120 }).valid).toBe(false);

    // Reject invalid rowSpan / columnsPerRow or insufficient capacity
    expect(isValidAnimationDef({ row: 0, frameCount: 4, rowSpan: 0 })).toBe(false);
    expect(isValidAnimationDef({ row: 0, frameCount: 4, columnsPerRow: 0 })).toBe(false);
    expect(isValidAnimationDef({ row: 0, frameCount: 4, columnsPerRow: 65 })).toBe(false);
    expect(isValidAnimationDef({ row: 0, frameCount: 10, rowSpan: 2, columnsPerRow: 4 })).toBe(false);
  });

  it("resolves extended behavioral states with completed defaulting to loop:false and falls back to idle when omitted", () => {
    const extendedManifest: AvatarManifest = {
      ...validStarterManifest,
      animations: {
        idle: { row: 0, frameCount: 4, fps: 4, loop: true },
        completed: { row: 6, frameCount: 8, rowSpan: 2, columnsPerRow: 4, fps: 10 },
        dragging: { row: 8, frameCount: 4, fps: 8 },
        "dragging-left": { row: 9, frameCount: 4, fps: 8 },
        "dragging-right": { row: 10, frameCount: 4, fps: 8 },
        waving: { row: 11, frameCount: 6, fps: 8 },
        jumping: { row: 12, frameCount: 6, fps: 12 },
        sleeping: { row: 13, frameCount: 4, fps: 2 },
      },
    };

    const completed = resolveAvatarAnimation(extendedManifest, "completed");
    expect(completed.effectiveState).toBe("completed");
    expect(completed.row).toBe(6);
    expect(completed.rowSpan).toBe(2);
    expect(completed.columnsPerRow).toBe(4);
    expect(completed.loop).toBe(false);

    for (const state of EXTENDED_AVATAR_STATES) {
      const resolved = resolveAvatarAnimation(extendedManifest, state);
      expect(resolved.effectiveState).toBe(state);
    }

    // Minimal manifest falls back gracefully to idle for all extended states
    const minimalManifest: AvatarManifest = {
      ...validStarterManifest,
      animations: {
        idle: { row: 0, frameCount: 4, fps: 4, loop: true },
      },
    };
    for (const state of EXTENDED_AVATAR_STATES) {
      const fallback = resolveAvatarAnimation(minimalManifest, state);
      expect(fallback.effectiveState).toBe("idle");
      expect(fallback.row).toBe(0);
    }
  });

  it("deletes custom user avatar packs safely and refuses bundled packs or path traversal", () => {
    const bundledDir = Path.join(tempDir, "bundled");
    const userDir = Path.join(tempDir, "user");

    const starterDir = Path.join(bundledDir, "starter");
    FS.mkdirSync(starterDir, { recursive: true });
    FS.writeFileSync(Path.join(starterDir, "sprites.png"), "bundled");
    FS.writeFileSync(
      Path.join(starterDir, "avatar.json"),
      JSON.stringify({ ...validStarterManifest, id: DEFAULT_FALLBACK_AVATAR_ID }),
    );

    const customDir = Path.join(userDir, "my-custom-pack");
    FS.mkdirSync(customDir, { recursive: true });
    FS.writeFileSync(Path.join(customDir, "sprites.png"), "custom");
    FS.writeFileSync(
      Path.join(customDir, "avatar.json"),
      JSON.stringify({ ...validStarterManifest, id: "my-custom-pack" }),
    );

    // Refuses to delete bundled pack (both current and legacy default IDs)
    const bundledRes = deleteUserAvatarPack(DEFAULT_FALLBACK_AVATAR_ID, userDir, bundledDir);
    expect(bundledRes.deleted).toBe(false);
    expect(FS.existsSync(starterDir)).toBe(true);
    expect(normalizeAvatarPackId("starter-sentinel")).toBe(DEFAULT_FALLBACK_AVATAR_ID);
    expect(isBundledDefaultAvatarId("starter-sentinel")).toBe(true);
    expect(isBundledDefaultAvatarId(DEFAULT_FALLBACK_AVATAR_ID)).toBe(true);
    expect(LEGACY_DEFAULT_AVATAR_IDS).toContain("starter-sentinel");
    expect(deleteUserAvatarPack("starter-sentinel", userDir, bundledDir).deleted).toBe(false);

    // Stale legacy starter-sentinel copy in userDir must be skipped when bundled starter-tomigarchy is present
    const legacyUserStarter = Path.join(userDir, "legacy-starter");
    FS.mkdirSync(legacyUserStarter, { recursive: true });
    FS.writeFileSync(Path.join(legacyUserStarter, "sprites.png"), "legacy");
    FS.writeFileSync(
      Path.join(legacyUserStarter, "avatar.json"),
      JSON.stringify({ ...validStarterManifest, id: "starter-sentinel" }),
    );
    const withLegacy = discoverAvatarPacks(userDir, bundledDir);
    expect(withLegacy.some((p) => p.manifest.id === "starter-sentinel")).toBe(false);
    expect(withLegacy.some((p) => p.manifest.id === DEFAULT_FALLBACK_AVATAR_ID && p.isBundled)).toBe(true);
    FS.rmSync(legacyUserStarter, { recursive: true, force: true });

    // Installer layout regression (VF-1): starter-tomigarchy copied into userDir/starter must still be isBundled:true and undeletable
    const userStarterCopy = Path.join(userDir, "starter");
    FS.mkdirSync(userStarterCopy, { recursive: true });
    FS.writeFileSync(Path.join(userStarterCopy, "sprites.png"), "bundled-copy");
    FS.writeFileSync(
      Path.join(userStarterCopy, "avatar.json"),
      JSON.stringify({ ...validStarterManifest, id: DEFAULT_FALLBACK_AVATAR_ID }),
    );
    const installedPacks = discoverAvatarPacks(userDir, bundledDir);
    const installedStarter = installedPacks.find((p) => p.manifest.id === DEFAULT_FALLBACK_AVATAR_ID);
    expect(installedStarter?.isBundled).toBe(true);
    expect(deleteUserAvatarPack(DEFAULT_FALLBACK_AVATAR_ID, userDir, bundledDir).deleted).toBe(false);
    expect(FS.existsSync(userStarterCopy)).toBe(true);

    // Refuses invalid / path-traversal pack IDs
    expect(deleteUserAvatarPack("../bundled", userDir, bundledDir).deleted).toBe(false);
    expect(deleteUserAvatarPack("foo/bar", userDir, bundledDir).deleted).toBe(false);

    // Refuses symlink escaping userDir
    const outsideDir = Path.join(tempDir, "outside-dir");
    FS.mkdirSync(outsideDir, { recursive: true });
    FS.symlinkSync(outsideDir, Path.join(userDir, "symlink-pack"));
    const symlinkRes = deleteUserAvatarPack("symlink-pack", userDir, bundledDir);
    expect(symlinkRes.deleted).toBe(false);
    expect(FS.existsSync(outsideDir)).toBe(true);

    // Deletes valid custom user pack and returns starter-sentinel fallback
    const okRes = deleteUserAvatarPack("my-custom-pack", userDir, bundledDir);
    expect(okRes.deleted).toBe(true);
    expect(okRes.fallbackAvatarId).toBe(DEFAULT_FALLBACK_AVATAR_ID);
    expect(FS.existsSync(customDir)).toBe(false);
    expect(FS.existsSync(starterDir)).toBe(true);
  });

  it("declares extended behavioral states and multi-row fields in avatars/schema.json", () => {
    const schemaPath = Path.resolve(__dirname, "../../avatars/schema.json");
    const schema = JSON.parse(FS.readFileSync(schemaPath, "utf8")) as {
      properties: {
        fps: { minimum: number; maximum: number };
        smooth: { default: boolean };
        animations: { properties: Record<string, unknown> };
      };
      $defs: { animationDef: { properties: Record<string, unknown> } };
    };

    expect(schema.properties.fps.minimum).toBe(0.5);
    expect(schema.properties.fps.maximum).toBe(60);
    expect(schema.properties.smooth.default).toBe(false);
    expect(schema.$defs.animationDef.properties.rowSpan).toBeDefined();
    expect(schema.$defs.animationDef.properties.columnsPerRow).toBeDefined();
    for (const state of EXTENDED_AVATAR_STATES) {
      expect(schema.properties.animations.properties[state]).toBeDefined();
    }
  });
});
