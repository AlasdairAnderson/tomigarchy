import * as FS from "node:fs";
import * as Path from "node:path";

export interface AvatarAnimationDef {
  readonly row: number;
  readonly frameCount: number;
  readonly fps?: number;
  readonly loop?: boolean;
  readonly frameDurations?: ReadonlyArray<number>;
  readonly loopDelayMs?: number;
  readonly next?: string;
  readonly flipX?: boolean;
}

export type AvatarState =
  | "idle"
  | "running"
  | "attention"
  | "unread_outcome"
  | "failed"
  | "stale";

export type AvatarScalingMode = "pixel" | "smooth";

export const MAX_AVATAR_SOUND_BYTES = 524288;

export interface AvatarManifest {
  readonly schemaVersion: 1;
  readonly id: string;
  readonly name: string;
  readonly version: string;
  readonly author: string;
  readonly license: string;
  readonly description?: string;
  readonly spriteSheet: string;
  readonly frameWidth: number;
  readonly frameHeight: number;
  readonly fps?: number;
  readonly scalingMode?: AvatarScalingMode;
  readonly smooth?: boolean;
  readonly sounds?: Readonly<Record<string, string>>;
  readonly animations: Readonly<Record<string, AvatarAnimationDef>>;
}

export interface ValidatedAvatarPack {
  readonly manifest: AvatarManifest;
  readonly manifestPath?: string;
  readonly absoluteSpriteSheetPath?: string;
  readonly absoluteSoundPaths?: Readonly<Record<string, string>>;
  readonly isBundled: boolean;
}

export interface ValidationResult {
  readonly valid: boolean;
  readonly manifest?: AvatarManifest;
  readonly absoluteSpriteSheetPath?: string;
  readonly absoluteSoundPaths?: Readonly<Record<string, string>>;
  readonly errors: ReadonlyArray<string>;
}

export interface ResolvedAnimation extends AvatarAnimationDef {
  readonly effectiveState: string;
  readonly effectiveFps: number;
  readonly loopDelayMs: number;
  readonly flipX: boolean;
}

const DEFAULT_IDLE_ANIMATION: AvatarAnimationDef = {
  row: 0,
  frameCount: 1,
  fps: 2,
  loop: true,
};

function isSafeRelativePath(candidate: string): boolean {
  if (candidate.trim().length === 0) return false;
  if (Path.isAbsolute(candidate) || candidate.startsWith("/") || candidate.startsWith("\\")) {
    return false;
  }
  if (/^[a-zA-Z]:/.test(candidate) || candidate.includes("://")) {
    return false;
  }
  const segments = candidate.split(/[\\/]/);
  if (segments.includes("..")) {
    return false;
  }
  return true;
}

export function isValidAnimationDef(val: unknown): val is AvatarAnimationDef {
  if (!val || typeof val !== "object" || Array.isArray(val)) return false;
  const def = val as Record<string, unknown>;
  if (typeof def.row !== "number" || !Number.isInteger(def.row) || def.row < 0) {
    return false;
  }
  if (typeof def.frameCount !== "number" || !Number.isInteger(def.frameCount) || def.frameCount < 1) {
    return false;
  }
  if (def.fps !== undefined && (typeof def.fps !== "number" || !Number.isFinite(def.fps) || def.fps <= 0)) {
    return false;
  }
  if (def.loop !== undefined && typeof def.loop !== "boolean") {
    return false;
  }
  if (def.frameDurations !== undefined) {
    if (!Array.isArray(def.frameDurations) || def.frameDurations.length !== def.frameCount) {
      return false;
    }
    for (const dur of def.frameDurations) {
      if (typeof dur !== "number" || !Number.isFinite(dur) || dur <= 0) {
        return false;
      }
    }
  }
  if (
    def.loopDelayMs !== undefined &&
    (typeof def.loopDelayMs !== "number" || !Number.isFinite(def.loopDelayMs) || def.loopDelayMs < 0)
  ) {
    return false;
  }
  if (def.next !== undefined && (typeof def.next !== "string" || def.next.trim().length === 0)) {
    return false;
  }
  if (def.flipX !== undefined && typeof def.flipX !== "boolean") {
    return false;
  }
  return true;
}

export function validateAvatarManifest(
  raw: unknown,
  options: { readonly baseDir?: string; readonly checkFileExists?: boolean } = {},
): ValidationResult {
  const errors: string[] = [];

  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    return { valid: false, errors: ["Manifest must be a JSON object"] };
  }

  const obj = raw as Record<string, unknown>;

  if (obj.schemaVersion !== 1) {
    errors.push(`unsupported schemaVersion: expected 1, got ${String(obj.schemaVersion)}`);
  }

  if (typeof obj.id !== "string" || !/^[a-zA-Z0-9_-]+$/.test(obj.id)) {
    errors.push(`invalid or missing 'id': must be an alphanumeric identifier, got ${String(obj.id)}`);
  }

  if (typeof obj.name !== "string" || obj.name.trim().length === 0) {
    errors.push("missing or empty 'name'");
  }

  if (typeof obj.version !== "string" || obj.version.trim().length === 0) {
    errors.push("missing or empty 'version'");
  }

  if (typeof obj.author !== "string" || obj.author.trim().length === 0) {
    errors.push("missing or empty 'author'");
  }

  if (typeof obj.license !== "string" || obj.license.trim().length === 0) {
    errors.push("missing or empty 'license'");
  }

  if (typeof obj.spriteSheet !== "string" || obj.spriteSheet.trim().length === 0) {
    errors.push("missing or empty 'spriteSheet'");
  }

  if (typeof obj.frameWidth !== "number" || !Number.isInteger(obj.frameWidth) || obj.frameWidth <= 0) {
    errors.push(`invalid 'frameWidth': must be positive integer, got ${String(obj.frameWidth)}`);
  }

  if (typeof obj.frameHeight !== "number" || !Number.isInteger(obj.frameHeight) || obj.frameHeight <= 0) {
    errors.push(`invalid 'frameHeight': must be positive integer, got ${String(obj.frameHeight)}`);
  }

  if (obj.scalingMode !== undefined && obj.scalingMode !== "pixel" && obj.scalingMode !== "smooth") {
    errors.push(`invalid 'scalingMode': expected 'pixel' or 'smooth', got ${String(obj.scalingMode)}`);
  }

  if (obj.smooth !== undefined && typeof obj.smooth !== "boolean") {
    errors.push(`invalid 'smooth': expected boolean, got ${String(obj.smooth)}`);
  }

  const defaultFps = typeof obj.fps === "number" && Number.isFinite(obj.fps) && obj.fps > 0 ? obj.fps : 8;
  const resolvedScalingMode: AvatarScalingMode =
    obj.scalingMode === "smooth" || obj.scalingMode === "pixel"
      ? obj.scalingMode
      : obj.smooth === true
        ? "smooth"
        : "pixel";

  const animations: Record<string, AvatarAnimationDef> = {};
  if (!obj.animations || typeof obj.animations !== "object" || Array.isArray(obj.animations)) {
    errors.push("missing or invalid 'animations' map");
  } else {
    const rawAnims = obj.animations as Record<string, unknown>;
    if (!isValidAnimationDef(rawAnims.idle)) {
      errors.push("missing or invalid mandatory 'idle' animation definition");
    }

    for (const [key, val] of Object.entries(rawAnims)) {
      if (isValidAnimationDef(val)) {
        animations[key] = {
          row: val.row,
          frameCount: val.frameCount,
          ...(val.fps !== undefined ? { fps: val.fps } : {}),
          ...(val.loop !== undefined ? { loop: val.loop } : {}),
          ...(val.frameDurations !== undefined ? { frameDurations: [...val.frameDurations] } : {}),
          ...(val.loopDelayMs !== undefined ? { loopDelayMs: val.loopDelayMs } : {}),
          ...(val.next !== undefined ? { next: val.next } : {}),
          ...(val.flipX !== undefined ? { flipX: val.flipX } : {}),
        };
      } else if (key !== "idle") {
        errors.push(`invalid animation definition for '${key}'`);
      }
    }
  }

  let validatedSounds: Record<string, string> | undefined;
  let absoluteSoundPaths: Record<string, string> | undefined;
  if (obj.sounds !== undefined) {
    if (!obj.sounds || typeof obj.sounds !== "object" || Array.isArray(obj.sounds)) {
      errors.push("invalid 'sounds': must be a JSON object mapping state keys to sound files");
    } else {
      validatedSounds = {};
      if (options.baseDir) {
        absoluteSoundPaths = {};
      }
      let realBaseDir: string | undefined;
      if (options.baseDir && options.checkFileExists) {
        try {
          realBaseDir = FS.realpathSync(options.baseDir);
        } catch {
          realBaseDir = undefined;
        }
      }

      for (const [soundKey, soundPath] of Object.entries(obj.sounds as Record<string, unknown>)) {
        if (soundKey.trim().length === 0) {
          errors.push("invalid empty key in 'sounds'");
          continue;
        }
        if (typeof soundPath !== "string" || !isSafeRelativePath(soundPath)) {
          errors.push(`sound '${soundKey}' path '${String(soundPath)}' must be a relative path inside avatar pack directory`);
          continue;
        }
        if (!/\.(ogg|wav)$/i.test(soundPath)) {
          errors.push(`sound '${soundKey}' path '${soundPath}' must use .ogg or .wav extension`);
          continue;
        }
        validatedSounds[soundKey] = soundPath;

        if (options.baseDir) {
          const resolvedSound = Path.resolve(options.baseDir, soundPath);
          const relSound = Path.relative(options.baseDir, resolvedSound);
          if (relSound === "" || relSound.startsWith("..") || Path.isAbsolute(relSound)) {
            errors.push(`sound '${soundKey}' path '${soundPath}' escapes avatar pack directory`);
            continue;
          }
          absoluteSoundPaths![soundKey] = resolvedSound;

          if (options.checkFileExists) {
            try {
              if (!FS.existsSync(resolvedSound)) {
                errors.push(`sound file not found for '${soundKey}': ${resolvedSound}`);
                continue;
              }
              const stat = FS.statSync(resolvedSound);
              if (!stat.isFile()) {
                errors.push(`sound path for '${soundKey}' is not a regular file: ${resolvedSound}`);
                continue;
              }
              if (realBaseDir) {
                const realSound = FS.realpathSync(resolvedSound);
                const realRel = Path.relative(realBaseDir, realSound);
                if (realRel === "" || realRel.startsWith("..") || Path.isAbsolute(realRel)) {
                  errors.push(`sound '${soundKey}' symlink escapes avatar pack directory: ${resolvedSound}`);
                  continue;
                }
              }
              if (stat.size > MAX_AVATAR_SOUND_BYTES) {
                errors.push(
                  `sound file for '${soundKey}' exceeds maximum size of ${MAX_AVATAR_SOUND_BYTES} bytes (${stat.size} bytes)`,
                );
              }
            } catch {
              errors.push(`cannot access sound file for '${soundKey}' at: ${resolvedSound}`);
            }
          }
        }
      }
    }
  }

  let absoluteSpriteSheetPath: string | undefined;
  if (typeof obj.spriteSheet === "string" && options.baseDir) {
    const resolved = Path.resolve(options.baseDir, obj.spriteSheet);
    // Path traversal check: must not escape baseDir
    const rel = Path.relative(options.baseDir, resolved);
    if (rel.startsWith("..") || Path.isAbsolute(rel)) {
      errors.push(`spriteSheet '${obj.spriteSheet}' escapes avatar pack directory`);
    } else {
      absoluteSpriteSheetPath = resolved;
      if (options.checkFileExists) {
        try {
          if (!FS.existsSync(resolved) || !FS.statSync(resolved).isFile()) {
            errors.push(`spriteSheet file not found or not a regular file: ${resolved}`);
          }
        } catch {
          errors.push(`cannot access spriteSheet file at: ${resolved}`);
        }
      }
    }
  }

  if (errors.length > 0) {
    return { valid: false, errors };
  }

  const manifest: AvatarManifest = {
    schemaVersion: 1,
    id: obj.id as string,
    name: obj.name as string,
    version: obj.version as string,
    author: obj.author as string,
    license: obj.license as string,
    ...(typeof obj.description === "string" ? { description: obj.description } : {}),
    spriteSheet: obj.spriteSheet as string,
    frameWidth: obj.frameWidth as number,
    frameHeight: obj.frameHeight as number,
    fps: defaultFps,
    scalingMode: resolvedScalingMode,
    ...(typeof obj.smooth === "boolean" ? { smooth: obj.smooth } : {}),
    ...(validatedSounds !== undefined ? { sounds: validatedSounds } : {}),
    animations,
  };

  return {
    valid: true,
    manifest,
    ...(absoluteSpriteSheetPath !== undefined ? { absoluteSpriteSheetPath } : {}),
    ...(absoluteSoundPaths !== undefined ? { absoluteSoundPaths } : {}),
    errors: [],
  };
}

function formatResolvedAnimation(
  def: AvatarAnimationDef,
  effectiveState: string,
  packFps: number,
  overrideFlipX?: boolean,
): ResolvedAnimation {
  const effectiveFps = def.fps ?? packFps;
  return {
    row: def.row,
    frameCount: def.frameCount,
    fps: effectiveFps,
    loop: def.loop ?? true,
    ...(def.frameDurations !== undefined ? { frameDurations: [...def.frameDurations] } : {}),
    loopDelayMs: def.loopDelayMs ?? 0,
    ...(def.next !== undefined ? { next: def.next } : {}),
    flipX: overrideFlipX !== undefined ? overrideFlipX : (def.flipX ?? false),
    effectiveState,
    effectiveFps,
  };
}

function findAnimationWithUnreadAlias(
  animations: Readonly<Record<string, AvatarAnimationDef>>,
  stateKey: string,
): { readonly key: string; readonly def: AvatarAnimationDef } | undefined {
  if (Object.prototype.hasOwnProperty.call(animations, stateKey)) {
    const direct = animations[stateKey];
    if (direct && isValidAnimationDef(direct)) {
      return { key: stateKey, def: direct };
    }
  }
  if (stateKey === "unread_outcome" && Object.prototype.hasOwnProperty.call(animations, "unread")) {
    const unread = animations.unread;
    if (unread && isValidAnimationDef(unread)) {
      return { key: "unread", def: unread };
    }
  }
  if (stateKey === "unread" && Object.prototype.hasOwnProperty.call(animations, "unread_outcome")) {
    const unreadOutcome = animations.unread_outcome;
    if (unreadOutcome && isValidAnimationDef(unreadOutcome)) {
      return { key: "unread_outcome", def: unreadOutcome };
    }
  }
  return undefined;
}

function extractBaseState(stateKey: string): string {
  const colonIdx = stateKey.indexOf(":");
  return colonIdx > 0 ? stateKey.slice(0, colonIdx) : "";
}

export function resolveAvatarAnimation(
  manifest: AvatarManifest | undefined,
  requestedState: string,
): ResolvedAnimation {
  if (!manifest || !manifest.animations) {
    return {
      ...DEFAULT_IDLE_ANIMATION,
      loopDelayMs: 0,
      flipX: false,
      effectiveState: "idle",
      effectiveFps: DEFAULT_IDLE_ANIMATION.fps ?? 2,
    };
  }

  const packFps = manifest.fps ?? 8;
  const animations = manifest.animations;

  // 1. Exact match on manifest.animations[requestedState] (and top-level unread_outcome <-> unread alias)
  const exact = findAnimationWithUnreadAlias(animations, requestedState);
  if (exact) {
    return formatResolvedAnimation(exact.def, exact.key, packFps);
  }

  // 2. Directional walk fallback from pet:walk
  if (
    (requestedState === "pet:walk_left" || requestedState === "pet:walk_right") &&
    Object.prototype.hasOwnProperty.call(animations, "pet:walk")
  ) {
    const petWalk = animations["pet:walk"];
    if (petWalk && isValidAnimationDef(petWalk)) {
      const flipX = requestedState === "pet:walk_left" ? !(petWalk.flipX ?? false) : (petWalk.flipX ?? false);
      return formatResolvedAnimation(petWalk, "pet:walk", packFps, flipX);
    }
  }

  // 3. Hierarchical <state>:<substate> fallback to base state prefix
  const baseState = extractBaseState(requestedState);
  if (baseState !== "") {
    const baseMatch = findAnimationWithUnreadAlias(animations, baseState);
    if (baseMatch) {
      return formatResolvedAnimation(baseMatch.def, baseMatch.key, packFps);
    }
  }

  // 4. Fall back to manifest.animations.idle
  if (Object.prototype.hasOwnProperty.call(animations, "idle")) {
    const idleDef = animations.idle;
    if (idleDef && isValidAnimationDef(idleDef)) {
      return formatResolvedAnimation(idleDef, "idle", packFps);
    }
  }

  // 5. Safe default animation
  return {
    ...DEFAULT_IDLE_ANIMATION,
    loopDelayMs: 0,
    flipX: false,
    effectiveState: "idle",
    effectiveFps: packFps,
  };
}

export function discoverAvatarPacks(
  userPacksDir?: string,
  bundledPacksDir?: string,
): ValidatedAvatarPack[] {
  const packs: ValidatedAvatarPack[] = [];
  const seenIds = new Set<string>();

  const scanDirectory = (dir: string | undefined, isBundled: boolean) => {
    if (!dir) return;
    try {
      if (!FS.existsSync(dir) || !FS.statSync(dir).isDirectory()) return;
      const entries = FS.readdirSync(dir, { withFileTypes: true });
      for (const entry of entries) {
        if (!entry.isDirectory()) continue;
        const subDir = Path.join(dir, entry.name);
        const manifestFile = Path.join(subDir, "avatar.json");
        if (!FS.existsSync(manifestFile)) continue;
        try {
          const raw = JSON.parse(FS.readFileSync(manifestFile, "utf8"));
          const result = validateAvatarManifest(raw, {
            baseDir: subDir,
            checkFileExists: true,
          });
          if (result.valid && result.manifest && !seenIds.has(result.manifest.id)) {
            seenIds.add(result.manifest.id);
            packs.push({
              manifest: result.manifest,
              manifestPath: manifestFile,
              ...(result.absoluteSpriteSheetPath !== undefined
                ? { absoluteSpriteSheetPath: result.absoluteSpriteSheetPath }
                : {}),
              ...(result.absoluteSoundPaths !== undefined
                ? { absoluteSoundPaths: result.absoluteSoundPaths }
                : {}),
              isBundled,
            });
          }
        } catch {
          // Gracefully skip corrupted or invalid files
        }
      }
    } catch {
      // Gracefully handle unreadable directories
    }
  };

  // User packs take precedence if id matches, followed by bundled packs
  scanDirectory(userPacksDir, false);
  scanDirectory(bundledPacksDir, true);

  return packs;
}
