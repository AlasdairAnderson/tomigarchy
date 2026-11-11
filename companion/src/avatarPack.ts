import * as FS from "node:fs";
import * as Path from "node:path";

export interface AvatarAnimationDef {
  readonly row: number;
  readonly frameCount: number;
  readonly fps?: number;
  readonly loop?: boolean;
}

export type AvatarState =
  | "idle"
  | "running"
  | "attention"
  | "unread_outcome"
  | "unread"
  | "failed"
  | "stale";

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
  readonly animations: Readonly<Record<string, AvatarAnimationDef>>;
}

export interface ValidatedAvatarPack {
  readonly manifest: AvatarManifest;
  readonly manifestPath?: string;
  readonly absoluteSpriteSheetPath?: string;
  readonly isBundled: boolean;
}

export interface ValidationResult {
  readonly valid: boolean;
  readonly manifest?: AvatarManifest;
  readonly absoluteSpriteSheetPath?: string;
  readonly errors: ReadonlyArray<string>;
}

export interface ResolvedAnimation extends AvatarAnimationDef {
  readonly effectiveState: string;
  readonly effectiveFps: number;
}

const DEFAULT_IDLE_ANIMATION: AvatarAnimationDef = {
  row: 0,
  frameCount: 1,
  fps: 2,
  loop: true,
};

export function isValidAnimationDef(val: unknown): val is AvatarAnimationDef {
  if (!val || typeof val !== "object") return false;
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

  const defaultFps = typeof obj.fps === "number" && Number.isFinite(obj.fps) && obj.fps > 0 ? obj.fps : 8;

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
        };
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
    animations,
  };

  return {
    valid: true,
    manifest,
    ...(absoluteSpriteSheetPath !== undefined ? { absoluteSpriteSheetPath } : {}),
    errors: [],
  };
}

export function resolveAvatarAnimation(
  manifest: AvatarManifest | undefined,
  requestedState: string,
): ResolvedAnimation {
  if (!manifest) {
    return {
      ...DEFAULT_IDLE_ANIMATION,
      effectiveState: "idle",
      effectiveFps: DEFAULT_IDLE_ANIMATION.fps ?? 2,
    };
  }

  const packFps = manifest.fps ?? 8;
  let targetDef = manifest.animations[requestedState];

  if (!targetDef && requestedState === "unread_outcome" && manifest.animations.unread) {
    targetDef = manifest.animations.unread;
  } else if (!targetDef && requestedState === "unread" && manifest.animations.unread_outcome) {
    targetDef = manifest.animations.unread_outcome;
  }

  if (targetDef && isValidAnimationDef(targetDef)) {
    return {
      row: targetDef.row,
      frameCount: targetDef.frameCount,
      fps: targetDef.fps ?? packFps,
      loop: targetDef.loop ?? true,
      effectiveState: requestedState,
      effectiveFps: targetDef.fps ?? packFps,
    };
  }

  // Graceful fallback to idle
  const idleDef = manifest.animations.idle;
  if (idleDef && isValidAnimationDef(idleDef)) {
    return {
      row: idleDef.row,
      frameCount: idleDef.frameCount,
      fps: idleDef.fps ?? packFps,
      loop: idleDef.loop ?? true,
      effectiveState: "idle",
      effectiveFps: idleDef.fps ?? packFps,
    };
  }

  return {
    ...DEFAULT_IDLE_ANIMATION,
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
