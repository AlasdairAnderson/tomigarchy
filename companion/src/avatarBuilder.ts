import * as FS from "node:fs";
import * as Path from "node:path";
import { fileURLToPath } from "node:url";

import {
  DEFAULT_FALLBACK_AVATAR_ID,
  LEGACY_DEFAULT_AVATAR_IDS,
  MAX_AVATAR_FPS,
  MIN_AVATAR_FPS,
} from "./avatarPack.ts";
import { formatSubjectKey } from "./companion.ts";
import { resolveHomeDir } from "./paths.ts";
import {
  COMPANION_RUNTIME_MODES,
  CompanionCommandError,
  isCompanionRuntimeMode,
  type Companion,
  type CompanionRuntimeMode,
  type SubjectKey,
} from "./types.ts";

export const MIN_AVATAR_FRAME_SIZE = 8;
export const MAX_AVATAR_FRAME_SIZE = 512;

export const AVATAR_BUILDER_PRESETS = [
  "retro-pixel",
  "smooth-arcade",
  "hd-illustrated",
  "custom",
] as const;
export type AvatarBuilderPresetId = (typeof AVATAR_BUILDER_PRESETS)[number];

export const AVATAR_ART_STYLES = [
  "pixel-art",
  "16-bit-sprite",
  "clean-vector",
  "hand-drawn",
] as const;
export type AvatarArtStyle = (typeof AVATAR_ART_STYLES)[number];

export const AVATAR_ROW_SETS = ["core-6", "extended-10+"] as const;
export type AvatarRowSet = (typeof AVATAR_ROW_SETS)[number];

export const CORE_AVATAR_ROWS = [
  "idle",
  "running",
  "attention",
  "unread",
  "failed",
  "stale",
] as const;

export const EXTENDED_10_AVATAR_ROWS = [
  ...CORE_AVATAR_ROWS,
  "completed",
  "dragging-left",
  "dragging-right",
  "sleeping",
] as const;

export const HD_EXTENDED_AVATAR_ROWS = [
  ...EXTENDED_10_AVATAR_ROWS,
  "waving",
  "jumping",
] as const;

export interface AvatarThemePalette {
  readonly background?: string;
  readonly foreground?: string;
  readonly muted?: string;
  readonly accent?: string;
  readonly urgent?: string;
}

export interface AvatarBuilderRequest {
  readonly prompt: string;
  readonly displayName?: string;
  readonly preset?: AvatarBuilderPresetId;
  readonly artStyle?: AvatarArtStyle;
  readonly frameWidth?: number;
  readonly frameHeight?: number;
  readonly fps?: number;
  readonly rowSet?: AvatarRowSet;
  readonly smooth?: boolean;
  readonly seedFromOmarchyTheme?: boolean;
  readonly themePalette?: AvatarThemePalette;
  readonly providerId?: string;
  readonly providerInstanceId?: string;
  readonly model?: string;
  readonly runtimeMode?: CompanionRuntimeMode;
}

export interface ResolvedAvatarBuilderSpec {
  readonly preset: AvatarBuilderPresetId;
  readonly presetLabel: string;
  readonly artStyle: AvatarArtStyle;
  readonly artStyleLabel: string;
  readonly frameWidth: number;
  readonly frameHeight: number;
  readonly fps: number;
  readonly fpsGuidance: string;
  readonly framesPerRowGuidance: string;
  readonly defaultFrameCount: number;
  readonly rowSet: AvatarRowSet;
  readonly rows: ReadonlyArray<string>;
  readonly smooth: boolean;
  readonly scalingMode: "pixel" | "smooth";
  readonly seedFromOmarchyTheme: boolean;
  readonly themePalette?: AvatarThemePalette;
}

export interface ProvisionedAvatarStudio {
  readonly studioDir: string;
  readonly userAvatarsDir: string;
  readonly agentsPath: string;
  readonly skillPath: string;
  readonly schemaPath: string;
  readonly validatorScriptPath: string;
  readonly referenceGeneratorPath: string;
}

export function isAvatarBuilderPresetId(value: string): value is AvatarBuilderPresetId {
  return (AVATAR_BUILDER_PRESETS as ReadonlyArray<string>).includes(value);
}

export function isAvatarArtStyle(value: string): value is AvatarArtStyle {
  return (AVATAR_ART_STYLES as ReadonlyArray<string>).includes(value);
}

export function isAvatarRowSet(value: string): value is AvatarRowSet {
  return (AVATAR_ROW_SETS as ReadonlyArray<string>).includes(value);
}

const ART_STYLE_LABELS: Record<AvatarArtStyle, string> = {
  "pixel-art": "Pixel Art",
  "16-bit-sprite": "16-Bit Sprite",
  "clean-vector": "Clean Vector",
  "hand-drawn": "Hand-Drawn",
};

const HEX_COLOR_RE = /^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/;

export function sanitizeThemePalette(raw: unknown): AvatarThemePalette | undefined {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    return undefined;
  }
  const obj = raw as Record<string, unknown>;
  const pick = (key: keyof AvatarThemePalette): string | undefined => {
    const val = obj[key];
    if (typeof val !== "string") return undefined;
    const trimmed = val.trim();
    return HEX_COLOR_RE.test(trimmed) ? trimmed : undefined;
  };
  const background = pick("background");
  const foreground = pick("foreground");
  const muted = pick("muted");
  const accent = pick("accent");
  const urgent = pick("urgent");
  if (!background && !foreground && !muted && !accent && !urgent) {
    return undefined;
  }
  return {
    ...(background ? { background } : {}),
    ...(foreground ? { foreground } : {}),
    ...(muted ? { muted } : {}),
    ...(accent ? { accent } : {}),
    ...(urgent ? { urgent } : {}),
  };
}

export function resolveAvatarBuilderSpec(request: AvatarBuilderRequest): ResolvedAvatarBuilderSpec {
  const preset: AvatarBuilderPresetId = request.preset ?? "smooth-arcade";
  const seedFromOmarchyTheme = request.seedFromOmarchyTheme === true;
  const themePalette = seedFromOmarchyTheme ? sanitizeThemePalette(request.themePalette) : undefined;

  if (preset === "retro-pixel") {
    return {
      preset,
      presetLabel: "Retro Pixel",
      artStyle: "pixel-art",
      artStyleLabel: ART_STYLE_LABELS["pixel-art"],
      frameWidth: 32,
      frameHeight: 32,
      fps: 8,
      fpsGuidance: "6-8 fps",
      framesPerRowGuidance: "4-6 frames/row",
      defaultFrameCount: 4,
      rowSet: "core-6",
      rows: CORE_AVATAR_ROWS,
      smooth: false,
      scalingMode: "pixel",
      seedFromOmarchyTheme,
      ...(themePalette ? { themePalette } : {}),
    };
  }

  if (preset === "smooth-arcade") {
    return {
      preset,
      presetLabel: "Smooth Arcade",
      artStyle: "16-bit-sprite",
      artStyleLabel: ART_STYLE_LABELS["16-bit-sprite"],
      frameWidth: 64,
      frameHeight: 64,
      fps: 14,
      fpsGuidance: "12-16 fps",
      framesPerRowGuidance: "8-12 frames/row",
      defaultFrameCount: 8,
      rowSet: "extended-10+",
      rows: EXTENDED_10_AVATAR_ROWS,
      smooth: false,
      scalingMode: "pixel",
      seedFromOmarchyTheme,
      ...(themePalette ? { themePalette } : {}),
    };
  }

  if (preset === "hd-illustrated") {
    return {
      preset,
      presetLabel: "HD Illustrated",
      artStyle: "clean-vector",
      artStyleLabel: ART_STYLE_LABELS["clean-vector"],
      frameWidth: 128,
      frameHeight: 128,
      fps: 20,
      fpsGuidance: "16-24 fps",
      framesPerRowGuidance: "12-16 frames/row",
      defaultFrameCount: 12,
      rowSet: "extended-10+",
      rows: HD_EXTENDED_AVATAR_ROWS,
      smooth: true,
      scalingMode: "smooth",
      seedFromOmarchyTheme,
      ...(themePalette ? { themePalette } : {}),
    };
  }

  // Custom preset
  const artStyle: AvatarArtStyle = request.artStyle ?? "16-bit-sprite";
  const rowSet: AvatarRowSet = request.rowSet ?? "extended-10+";
  const defaultDim =
    artStyle === "pixel-art" ? 32 : artStyle === "16-bit-sprite" ? 64 : 128;
  const frameWidth =
    typeof request.frameWidth === "number" &&
    Number.isInteger(request.frameWidth) &&
    request.frameWidth >= MIN_AVATAR_FRAME_SIZE &&
    request.frameWidth <= MAX_AVATAR_FRAME_SIZE
      ? request.frameWidth
      : defaultDim;
  const frameHeight =
    typeof request.frameHeight === "number" &&
    Number.isInteger(request.frameHeight) &&
    request.frameHeight >= MIN_AVATAR_FRAME_SIZE &&
    request.frameHeight <= MAX_AVATAR_FRAME_SIZE
      ? request.frameHeight
      : defaultDim;
  const fps =
    typeof request.fps === "number" &&
    Number.isFinite(request.fps) &&
    request.fps >= MIN_AVATAR_FPS &&
    request.fps <= MAX_AVATAR_FPS
      ? request.fps
      : 16;
  const smooth =
    typeof request.smooth === "boolean"
      ? request.smooth
      : artStyle === "clean-vector" || artStyle === "hand-drawn";
  const rows = rowSet === "core-6" ? CORE_AVATAR_ROWS : HD_EXTENDED_AVATAR_ROWS;
  const defaultFrameCount = fps >= 16 ? 12 : fps >= 8 ? 8 : 4;
  const framesPerRowGuidance =
    fps >= 16 ? "10-16 frames/row" : fps >= 8 ? "6-10 frames/row" : "4-6 frames/row";

  return {
    preset: "custom",
    presetLabel: "Custom",
    artStyle,
    artStyleLabel: ART_STYLE_LABELS[artStyle],
    frameWidth,
    frameHeight,
    fps,
    fpsGuidance: `${fps} fps`,
    framesPerRowGuidance,
    defaultFrameCount,
    rowSet,
    rows,
    smooth,
    scalingMode: smooth ? "smooth" : "pixel",
    seedFromOmarchyTheme,
    ...(themePalette ? { themePalette } : {}),
  };
}

function slugifyPackName(text: string): string {
  const cleaned = text
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 36)
    .replace(/-+$/g, "");
  return cleaned;
}

const RESERVED_PACK_IDS = new Set([
  DEFAULT_FALLBACK_AVATAR_ID,
  ...LEGACY_DEFAULT_AVATAR_IDS,
  "starter",
]);

export function deriveAvatarPackId(options: {
  readonly displayName?: string;
  readonly prompt: string;
  readonly userAvatarsDir?: string;
}): string {
  const source =
    options.displayName && options.displayName.trim().length > 0
      ? options.displayName.trim()
      : options.prompt
          .trim()
          .split(/\s+/)
          .slice(0, 4)
          .join(" ");

  let base = slugifyPackName(source);
  if (!base || RESERVED_PACK_IDS.has(base)) {
    base = "custom-tomigarchy";
  }

  const userDir = options.userAvatarsDir;
  if (!userDir || !FS.existsSync(userDir)) {
    return base;
  }

  let candidate = base;
  let suffix = 2;
  while (
    RESERVED_PACK_IDS.has(candidate) ||
    FS.existsSync(Path.join(userDir, candidate))
  ) {
    candidate = `${base}-${suffix}`;
    suffix += 1;
  }
  return candidate;
}

export function buildAvatarBuilderThreadTitle(request: AvatarBuilderRequest): string {
  const displayName = request.displayName?.trim();
  if (displayName) {
    return `Avatar Builder: ${displayName}`;
  }
  const snippet = request.prompt.trim().replace(/\s+/g, " ").slice(0, 48);
  return snippet ? `Avatar Builder: ${snippet}` : "Avatar Builder: Custom Tomigarchy";
}

export function buildAvatarGenerationPrompt(input: {
  readonly request: AvatarBuilderRequest;
  readonly spec: ResolvedAvatarBuilderSpec;
  readonly packId: string;
  readonly packDir: string;
  readonly studioDir: string;
}): string {
  const { request, spec, packId, packDir, studioDir } = input;
  const displayName =
    request.displayName && request.displayName.trim().length > 0
      ? request.displayName.trim()
      : packId
          .split(/[-_]+/)
          .map((part) => (part ? part[0]!.toUpperCase() + part.slice(1) : ""))
          .join(" ");

  const rowTable = spec.rows
    .map((stateName, idx) => {
      const notes =
        stateName === "completed"
          ? " (one-shot celebratory animation, set `loop: false`)"
          : stateName === "idle"
            ? " (mandatory base state)"
            : "";
      return `  - Row ${idx}: \`${stateName}\`${notes}`;
    })
    .join("\n");

  const paletteSection = spec.seedFromOmarchyTheme
    ? spec.themePalette
      ? [
          "### Color Palette (Seeded from Current Omarchy Theme)",
          "Harmonize the character's main colors, shading, and state accents with the user's active Omarchy desktop theme:",
          ...(spec.themePalette.background ? [`- Background: \`${spec.themePalette.background}\``] : []),
          ...(spec.themePalette.foreground ? [`- Foreground: \`${spec.themePalette.foreground}\``] : []),
          ...(spec.themePalette.muted ? [`- Muted: \`${spec.themePalette.muted}\``] : []),
          ...(spec.themePalette.accent ? [`- Accent: \`${spec.themePalette.accent}\``] : []),
          ...(spec.themePalette.urgent ? [`- Urgent / Alert: \`${spec.themePalette.urgent}\``] : []),
        ].join("\n")
      : "### Color Palette (Seeded from Current Omarchy Theme)\nUse a restrained desktop-harmonized palette that pairs cleanly with dark and light Omarchy panels."
    : "### Color Palette\nDesign a cohesive, distinct character color palette with strong silhouette contrast against dark and light desktop panels.";

  return [
    `Build a custom Tomigarchy avatar pack for: **${displayName}**`,
    "",
    "### Character Description",
    request.prompt.trim(),
    "",
    "### Output Location & Pack Identity",
    `- Pack ID: \`${packId}\``,
    `- Display Name: \`${displayName}\``,
    `- Target Pack Directory: \`${packDir}\``,
    `- Write \`${Path.join(packDir, "sprites.png")}\` (transparent RGBA PNG sprite sheet)`,
    `- Write \`${Path.join(packDir, "avatar.json")}\` (schemaVersion 1 manifest)`,
    "",
    "### Preset & Animation Constraints",
    `- Preset: **${spec.presetLabel}** (\`${spec.preset}\`)`,
    `- Art Style: **${spec.artStyleLabel}** (\`${spec.artStyle}\`)`,
    `- Frame Cell Size: \`${spec.frameWidth}x${spec.frameHeight}\` pixels`,
    `- Scaling Mode: \`scalingMode: "${spec.scalingMode}"\`, \`smooth: ${spec.smooth}\``,
    `- Frame Rate: target \`${spec.fpsGuidance}\` (default \`fps: ${spec.fps}\`)`,
    `- Frames per Row: \`${spec.framesPerRowGuidance}\` (recommended \`${spec.defaultFrameCount}\` frames/row; up to 64 frames supported with optional \`rowSpan\`/\`columnsPerRow\`)`,
    `- Row Layout (${spec.rows.length} rows total):`,
    rowTable,
    "",
    paletteSection,
    "",
    "### Workflow & Validation",
    `1. Read \`SKILL.md\` and \`reference_generator.py\` in this Avatar Studio workspace (\`${studioDir}\`).`,
    `2. Create \`${packDir}\` and generate both \`sprites.png\` and \`avatar.json\` matching the specification above.`,
    `3. Run \`python3 "${Path.join(studioDir, "validate_avatar_pack.py")}" "${packDir}"\` and verify it exits 0 with zero errors.`,
    "4. Summarize the generated avatar pack and let the user know they can ask for visual refinements in follow-up turns.",
  ].join("\n");
}

function safeRealpath(targetPath: string): string {
  try {
    return FS.realpathSync(targetPath);
  } catch {
    return Path.resolve(targetPath);
  }
}

function assertSafeStudioDir(studioDir: string): string {
  const resolved = Path.resolve(studioDir);
  const homeDir = Path.resolve(resolveHomeDir());
  const realHome = safeRealpath(homeDir);
  const rootDir = Path.parse(resolved).root;

  const check = (candidate: string) => {
    if (candidate === homeDir || candidate === realHome || candidate === rootDir) {
      throw new CompanionCommandError(
        "capability_unavailable",
        `Refusing to use unsafe Avatar Studio directory: ${candidate}`,
      );
    }
  };

  check(resolved);

  try {
    const lstat = FS.lstatSync(resolved);
    if (lstat.isSymbolicLink()) {
      throw new CompanionCommandError(
        "capability_unavailable",
        `Refusing to use symlinked Avatar Studio directory: ${resolved}`,
      );
    }
  } catch (err) {
    if (err instanceof CompanionCommandError) throw err;
  }

  FS.mkdirSync(resolved, { recursive: true, mode: 0o700 });
  const realResolved = safeRealpath(resolved);
  check(realResolved);
  if (!FS.statSync(realResolved).isDirectory()) {
    throw new CompanionCommandError(
      "capability_unavailable",
      `Avatar Studio path is not a directory: ${realResolved}`,
    );
  }
  return realResolved;
}

function buildStudioSkillMarkdown(userAvatarsDir: string): string {
  return `# Tomigarchy Avatar Studio Skill

You are working inside the isolated **Tomigarchy Avatar Studio** workspace. Your job is to create and iteratively refine custom Tomigarchy desktop avatar packs.

## Output Contract

Every avatar pack MUST be written to its own subdirectory under:

\`${userAvatarsDir}/<pack-id>/\`

Containing:
1. \`avatar.json\` — Tomigarchy \`schemaVersion: 1\` manifest (see \`schema.json\` in this directory).
2. \`sprites.png\` — Transparent RGBA PNG sprite sheet organized into uniform \`frameWidth x frameHeight\` cells.

## Manifest Rules (\`avatar.json\`)

- \`schemaVersion\`: must be \`1\`
- \`id\`: alphanumeric/hyphen/underscore identifier matching \`^[a-zA-Z0-9_-]+$\` (never ${Array.from(RESERVED_PACK_IDS).map((id) => `\`${id}\``).join(", ")})
- \`name\`, \`version\`, \`author\`, \`license\`: non-empty strings
- \`spriteSheet\`: \`"sprites.png"\` (relative path inside the pack directory)
- \`frameWidth\`, \`frameHeight\`: positive integers (\`8..512\`), e.g. \`32\`, \`64\`, or \`128\`
- \`fps\`: number in \`0.5..60\`
- \`smooth\`: boolean (\`false\` for crisp nearest-neighbor pixel art; \`true\` for smooth high-res illustrated packs)
- \`scalingMode\`: \`"pixel"\` when \`smooth: false\`, \`"smooth"\` when \`smooth: true\`
- \`animations\`: map of state names to \`{ row, frameCount, fps?, loop?, rowSpan?, columnsPerRow?, frameDurations?, loopDelayMs?, next?, flipX? }\`
  - \`idle\` is mandatory.
  - \`completed\` defaults to \`loop: false\` (one-shot celebratory animation).
  - Supported states: \`idle\`, \`running\`, \`attention\`, \`unread\`, \`failed\`, \`stale\`, \`completed\`, \`dragging\`, \`dragging-left\`, \`dragging-right\`, \`waving\`, \`jumping\`, \`sleeping\`.
  - Every animation's \`row\` and \`frameCount\` (and optional \`rowSpan\`/\`columnsPerRow\`) MUST fit inside \`sprites.png\`'s actual pixel dimensions (\`width >= maxCols * frameWidth\`, \`height >= maxRows * frameHeight\`).

## Reference Tools in This Workspace

- \`reference_generator.py\`: Pure Python 3 stdlib RGBA PNG writer + example multi-row sprite-sheet generator. Copy or import its \`write_rgba_png\` helper to draw crisp custom art without external dependencies (or use Pillow if installed).
- \`validate_avatar_pack.py\`: Validates \`avatar.json\`, checks PNG dimensions, and confirms every declared animation row/frame is within sheet bounds.

Always run:
\`\`\`bash
python3 validate_avatar_pack.py "${userAvatarsDir}/<pack-id>"
\`\`\`
before concluding a turn. Once valid, Tomigarchy automatically hot-reloads the pack into the Docked \`Avatars\` gallery and active desktop surface.
`;
}

const VALIDATE_AVATAR_PACK_PY = `#!/usr/bin/env python3
"""Validate a Tomigarchy avatar pack directory (avatar.json + sprites.png)."""
from __future__ import annotations

import json
import math
import re
import struct
import sys
from pathlib import Path

ID_RE = re.compile(r"^[a-zA-Z0-9_-]+$")


def read_png_dimensions(path: Path) -> tuple[int, int]:
    data = path.read_bytes()
    if len(data) < 24 or data[:8] != b"\\x89PNG\\r\\n\\x1a\\n":
        raise ValueError("Not a valid PNG file (bad signature)")
    if data[12:16] != b"IHDR":
        raise ValueError("PNG missing IHDR chunk")
    width, height = struct.unpack(">II", data[16:24])
    if width <= 0 or height <= 0:
        raise ValueError(f"Invalid PNG dimensions: {width}x{height}")
    return width, height


def validate_pack(pack_dir: Path) -> list[str]:
    errors: list[str] = []
    manifest_path = pack_dir / "avatar.json"
    if not manifest_path.is_file():
        return [f"Missing avatar.json in {pack_dir}"]

    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except Exception as exc:
        return [f"Invalid JSON in avatar.json: {exc}"]

    if not isinstance(manifest, dict):
        return ["avatar.json must be a JSON object"]

    if manifest.get("schemaVersion") != 1:
        errors.append(f"schemaVersion must be 1, got {manifest.get('schemaVersion')!r}")

    pack_id = manifest.get("id")
    if not isinstance(pack_id, str) or not ID_RE.match(pack_id):
        errors.append(f"Invalid id: {pack_id!r}")
    elif pack_id in (${Array.from(RESERVED_PACK_IDS).map((id) => JSON.stringify(id)).join(", ")}):
        errors.append(f"Reserved pack id not allowed for custom packs: {pack_id!r}")

    for field in ("name", "version", "author", "license", "spriteSheet"):
        val = manifest.get(field)
        if not isinstance(val, str) or not val.strip():
            errors.append(f"Missing or empty '{field}'")

    fw = manifest.get("frameWidth")
    fh = manifest.get("frameHeight")
    if not isinstance(fw, int) or isinstance(fw, bool) or fw < 8 or fw > 512:
        errors.append(f"Invalid frameWidth: {fw!r} (expected integer 8..512)")
    if not isinstance(fh, int) or isinstance(fh, bool) or fh < 8 or fh > 512:
        errors.append(f"Invalid frameHeight: {fh!r} (expected integer 8..512)")

    fps = manifest.get("fps", 8)
    if not isinstance(fps, (int, float)) or isinstance(fps, bool) or fps < 0.5 or fps > 60:
        errors.append(f"Invalid fps: {fps!r} (expected 0.5..60)")

    smooth = manifest.get("smooth")
    if smooth is not None and not isinstance(smooth, bool):
        errors.append(f"Invalid smooth flag: {smooth!r} (expected boolean)")

    scaling = manifest.get("scalingMode")
    if scaling is not None and scaling not in ("pixel", "smooth"):
        errors.append(f"Invalid scalingMode: {scaling!r}")

    sheet_w = 0
    sheet_h = 0
    sprite_rel = manifest.get("spriteSheet")
    if isinstance(sprite_rel, str) and sprite_rel.strip():
        sprite_path = (pack_dir / sprite_rel).resolve()
        try:
            sprite_path.relative_to(pack_dir.resolve())
        except ValueError:
            errors.append(f"spriteSheet escapes pack directory: {sprite_rel}")
        else:
            if not sprite_path.is_file():
                errors.append(f"spriteSheet file not found: {sprite_path}")
            elif sprite_path.suffix.lower() == ".png":
                try:
                    sheet_w, sheet_h = read_png_dimensions(sprite_path)
                except Exception as exc:
                    errors.append(f"Invalid spriteSheet PNG: {exc}")

    animations = manifest.get("animations")
    if not isinstance(animations, dict):
        errors.append("Missing or invalid 'animations' map")
    else:
        if "idle" not in animations:
            errors.append("Missing mandatory 'idle' animation")
        for state, anim in animations.items():
            if not isinstance(anim, dict):
                errors.append(f"Animation '{state}' must be an object")
                continue
            row = anim.get("row")
            fc = anim.get("frameCount")
            if not isinstance(row, int) or isinstance(row, bool) or row < 0:
                errors.append(f"Animation '{state}' has invalid row: {row!r}")
                continue
            if not isinstance(fc, int) or isinstance(fc, bool) or fc < 1 or fc > 64:
                errors.append(f"Animation '{state}' has invalid frameCount: {fc!r} (expected 1..64)")
                continue
            afps = anim.get("fps")
            if afps is not None and (
                not isinstance(afps, (int, float)) or isinstance(afps, bool) or afps < 0.5 or afps > 60
            ):
                errors.append(f"Animation '{state}' has invalid fps: {afps!r}")
            row_span = anim.get("rowSpan")
            cols_per_row = anim.get("columnsPerRow")
            if row_span is not None and (not isinstance(row_span, int) or row_span < 1):
                errors.append(f"Animation '{state}' has invalid rowSpan: {row_span!r}")
            if cols_per_row is not None and (
                not isinstance(cols_per_row, int) or cols_per_row < 1 or cols_per_row > 64
            ):
                errors.append(f"Animation '{state}' has invalid columnsPerRow: {cols_per_row!r}")
            if isinstance(row_span, int) and isinstance(cols_per_row, int) and fc > row_span * cols_per_row:
                errors.append(
                    f"Animation '{state}' frameCount ({fc}) exceeds rowSpan * columnsPerRow ({row_span * cols_per_row})"
                )
            if sheet_w > 0 and sheet_h > 0 and isinstance(fw, int) and isinstance(fh, int) and fw > 0 and fh > 0:
                eff_cols = (
                    cols_per_row
                    if isinstance(cols_per_row, int) and cols_per_row > 0
                    else (math.ceil(fc / row_span) if isinstance(row_span, int) and row_span > 1 else fc)
                )
                rows_needed = max(1, math.ceil(fc / max(1, eff_cols)))
                used_cols = eff_cols if rows_needed > 1 else min(fc, eff_cols)
                if (row + rows_needed) * fh > sheet_h:
                    errors.append(
                        f"Animation '{state}' rows {row}..{row + rows_needed - 1} exceed sheet height {sheet_h}px (frameHeight={fh})"
                    )
                if used_cols * fw > sheet_w:
                    errors.append(
                        f"Animation '{state}' needs {used_cols * fw}px width, exceeding sheet width {sheet_w}px"
                    )

    return errors


def main() -> int:
    if len(sys.argv) < 2:
        print("Usage: validate_avatar_pack.py <pack-dir>", file=sys.stderr)
        return 2
    pack_dir = Path(sys.argv[1]).expanduser().resolve()
    errors = validate_pack(pack_dir)
    if errors:
        print(f"INVALID avatar pack at {pack_dir}:", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1
    print(f"VALID avatar pack: {pack_dir}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
`;

const REFERENCE_GENERATOR_PY = `#!/usr/bin/env python3
"""Zero-dependency RGBA PNG sprite-sheet helper for Tomigarchy Avatar Studio."""
from __future__ import annotations

import json
import struct
import zlib
from pathlib import Path


def _png_chunk(chunk_type: bytes, data: bytes) -> bytes:
    crc = zlib.crc32(chunk_type + data) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + chunk_type + data + struct.pack(">I", crc)


def write_rgba_png(
    output_path: Path,
    width: int,
    height: int,
    pixels: list[list[tuple[int, int, int, int]]],
) -> None:
    """Write a 2D [y][x] list of (r, g, b, a) tuples to an RGBA PNG file."""
    raw = bytearray()
    for y in range(height):
        raw.append(0)  # Filter type 0 (None)
        row = pixels[y]
        for x in range(width):
            r, g, b, a = row[x]
            raw.extend((r & 0xFF, g & 0xFF, b & 0xFF, a & 0xFF))
    compressed = zlib.compress(bytes(raw), level=9)
    png = bytearray(b"\\x89PNG\\r\\n\\x1a\\n")
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    png.extend(_png_chunk(b"IHDR", ihdr))
    png.extend(_png_chunk(b"IDAT", compressed))
    png.extend(_png_chunk(b"IEND", b""))
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_bytes(png)


def hex_to_rgba(hex_color: str, alpha: int = 255) -> tuple[int, int, int, int]:
    cleaned = hex_color.strip().lstrip("#")
    if len(cleaned) == 3:
        cleaned = "".join(ch * 2 for ch in cleaned)
    if len(cleaned) == 8:
        # #AARRGGBB or #RRGGBBAA -> prefer RRGGBB
        cleaned = cleaned[2:8]
    r = int(cleaned[0:2], 16)
    g = int(cleaned[2:4], 16)
    b = int(cleaned[4:6], 16)
    return (r, g, b, alpha)


def write_manifest(output_path: Path, manifest: dict) -> None:
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(json.dumps(manifest, indent=2) + "\\n", encoding="utf-8")


def generate_example_pack(
    output_dir: Path,
    pack_id: str = "example-mascot",
    name: str = "Example Mascot",
    accent_hex: str = "#38bdf8",
) -> None:
    """Generate a minimal valid 6-row (32x32, 4 frames/row) example avatar pack."""
    fw, fh, cols = 32, 32, 4
    states = ["idle", "running", "attention", "unread", "failed", "stale"]
    width, height = fw * cols, fh * len(states)
    grid: list[list[tuple[int, int, int, int]]] = [
        [(0, 0, 0, 0) for _ in range(width)] for _ in range(height)
    ]
    accent = hex_to_rgba(accent_hex)
    outline = (15, 23, 42, 255)
    for row_idx in range(len(states)):
        for col_idx in range(cols):
            ox, oy = col_idx * fw, row_idx * fh
            bob = 1 if (col_idx % 2 == 1) else 0
            for y in range(oy + 8 + bob, oy + 24 + bob):
                for x in range(ox + 8, ox + 24):
                    is_border = x in (ox + 8, ox + 23) or y in (oy + 8 + bob, oy + 23 + bob)
                    grid[y][x] = outline if is_border else accent
    write_rgba_png(output_dir / "sprites.png", width, height, grid)
    write_manifest(
        output_dir / "avatar.json",
        {
            "schemaVersion": 1,
            "id": pack_id,
            "name": name,
            "version": "1.0.0",
            "author": "Tomigarchy Avatar Studio",
            "license": "CC0-1.0",
            "spriteSheet": "sprites.png",
            "frameWidth": fw,
            "frameHeight": fh,
            "fps": 8,
            "smooth": False,
            "scalingMode": "pixel",
            "animations": {
                state: {"row": idx, "frameCount": cols, "fps": 8, "loop": True}
                for idx, state in enumerate(states)
            },
        },
    )


if __name__ == "__main__":
    import sys

    if len(sys.argv) < 2:
        print("Usage: reference_generator.py <output-pack-dir> [pack-id] [name]", file=sys.stderr)
        raise SystemExit(2)
    out_dir = Path(sys.argv[1]).expanduser().resolve()
    pid = sys.argv[2] if len(sys.argv) > 2 else out_dir.name
    pname = sys.argv[3] if len(sys.argv) > 3 else pid.replace("-", " ").title()
    generate_example_pack(out_dir, pack_id=pid, name=pname)
    print(f"Generated example avatar pack at {out_dir}")
`;

function resolveBundledSchemaPath(): string | undefined {
  const currentDir = Path.dirname(fileURLToPath(import.meta.url));
  const candidates = [
    Path.resolve(currentDir, "../../avatars/schema.json"),
    Path.resolve(currentDir, "../avatars/schema.json"),
  ];
  for (const candidate of candidates) {
    if (FS.existsSync(candidate)) {
      return candidate;
    }
  }
  return undefined;
}

export function provisionAvatarStudioWorkspace(options: {
  readonly studioDir: string;
  readonly userAvatarsDir: string;
  readonly schemaSourcePath?: string;
}): ProvisionedAvatarStudio {
  const realStudioDir = assertSafeStudioDir(options.studioDir);
  FS.mkdirSync(options.userAvatarsDir, { recursive: true, mode: 0o700 });

  const skillContent = buildStudioSkillMarkdown(options.userAvatarsDir);
  const skillPath = Path.join(realStudioDir, "SKILL.md");
  const agentsPath = Path.join(realStudioDir, "AGENTS.md");
  const schemaPath = Path.join(realStudioDir, "schema.json");
  const validatorScriptPath = Path.join(realStudioDir, "validate_avatar_pack.py");
  const referenceGeneratorPath = Path.join(realStudioDir, "reference_generator.py");

  FS.writeFileSync(skillPath, skillContent, { mode: 0o644 });
  FS.writeFileSync(agentsPath, skillContent, { mode: 0o644 });
  FS.writeFileSync(validatorScriptPath, VALIDATE_AVATAR_PACK_PY, { mode: 0o755 });
  FS.writeFileSync(referenceGeneratorPath, REFERENCE_GENERATOR_PY, { mode: 0o755 });

  const sourceSchema = options.schemaSourcePath ?? resolveBundledSchemaPath();
  if (sourceSchema && FS.existsSync(sourceSchema)) {
    FS.copyFileSync(sourceSchema, schemaPath);
  } else {
    FS.writeFileSync(
      schemaPath,
      JSON.stringify({ schemaVersion: 1, title: "TomigarchyAvatarManifest" }, null, 2) + "\n",
      { mode: 0o644 },
    );
  }

  return {
    studioDir: realStudioDir,
    userAvatarsDir: options.userAvatarsDir,
    agentsPath,
    skillPath,
    schemaPath,
    validatorScriptPath,
    referenceGeneratorPath,
  };
}

export interface AvatarBuilderLaunchResult {
  readonly type: "started";
  readonly subjectKey: SubjectKey;
  readonly subjectId: string;
  readonly packId: string;
  readonly packDir: string;
  readonly studioDir: string;
  readonly preset: AvatarBuilderPresetId;
  readonly spec: ResolvedAvatarBuilderSpec;
}

export async function launchAvatarBuilderThread(options: {
  readonly companion: Pick<Companion, "dispatch">;
  readonly request: AvatarBuilderRequest;
  readonly studioDir: string;
  readonly userAvatarsDir: string;
}): Promise<AvatarBuilderLaunchResult> {
  const { companion, request, studioDir, userAvatarsDir } = options;
  const spec = resolveAvatarBuilderSpec(request);
  const studio = provisionAvatarStudioWorkspace({
    studioDir,
    userAvatarsDir,
  });
  const packId = deriveAvatarPackId({
    ...(request.displayName ? { displayName: request.displayName } : {}),
    prompt: request.prompt,
    userAvatarsDir,
  });
  const packDir = Path.join(userAvatarsDir, packId);
  const structuredPrompt = buildAvatarGenerationPrompt({
    request,
    spec,
    packId,
    packDir,
    studioDir: studio.studioDir,
  });
  const threadTitle = buildAvatarBuilderThreadTitle(request);
  const started = await companion.dispatch({
    type: "start",
    cwd: studio.studioDir,
    prompt: structuredPrompt,
    title: threadTitle,
    ...(request.providerId ? { providerId: request.providerId } : {}),
    ...(request.providerInstanceId
      ? { providerInstanceId: request.providerInstanceId }
      : {}),
    ...(request.model ? { model: request.model } : {}),
    ...(request.runtimeMode ? { runtimeMode: request.runtimeMode } : {}),
  });
  if (started.type !== "started") {
    throw new Error("avatar_builder_start_failed");
  }
  return {
    ...started,
    subjectId: formatSubjectKey(started.subjectKey),
    packId,
    packDir,
    studioDir: studio.studioDir,
    preset: spec.preset,
    spec,
  };
}

export type ParsedAvatarGenerateCliCommand =
  | { readonly ok: true; readonly payload: Record<string, unknown> }
  | { readonly ok: false; readonly error: string };

const AVATAR_GENERATE_CLI_USAGE =
  "Usage: tomigarchy [companion] avatars generate --prompt=TEXT [--name=NAME] [--preset=retro-pixel|smooth-arcade|hd-illustrated|custom] [--art-style=STYLE] [--frame-width=N] [--frame-height=N] [--fps=N] [--row-set=core-6|extended-10+] [--seed-theme] [--theme-palette=JSON]";

export function parseAvatarGenerateCliArgs(
  restArgs: ReadonlyArray<string>,
): ParsedAvatarGenerateCliCommand {
  let prompt = "";
  let displayName: string | undefined;
  let preset: AvatarBuilderPresetId | undefined;
  let artStyle: AvatarArtStyle | undefined;
  let rowSet: AvatarRowSet | undefined;
  let frameWidth: number | undefined;
  let frameHeight: number | undefined;
  let fps: number | undefined;
  let smooth: boolean | undefined;
  let seedFromOmarchyTheme = false;
  let themePalette: Record<string, unknown> | undefined;
  let providerId: string | undefined;
  let providerInstanceId: string | undefined;
  let model: string | undefined;
  let runtimeMode: CompanionRuntimeMode | undefined;

  for (const arg of restArgs) {
    if (!arg) continue;
    if (arg.startsWith("--prompt=")) {
      prompt = arg.slice("--prompt=".length);
    } else if (arg.startsWith("--name=")) {
      const val = arg.slice("--name=".length).trim();
      if (val) displayName = val;
    } else if (arg.startsWith("--preset=")) {
      const val = arg.slice("--preset=".length).trim();
      if (!isAvatarBuilderPresetId(val)) {
        return {
          ok: false,
          error: `Invalid preset "${val}". Expected one of: ${AVATAR_BUILDER_PRESETS.join(", ")}`,
        };
      }
      preset = val;
    } else if (arg.startsWith("--art-style=")) {
      const val = arg.slice("--art-style=".length).trim();
      if (!isAvatarArtStyle(val)) {
        return {
          ok: false,
          error: `Invalid art style "${val}". Expected one of: ${AVATAR_ART_STYLES.join(", ")}`,
        };
      }
      artStyle = val;
    } else if (arg.startsWith("--row-set=")) {
      const val = arg.slice("--row-set=".length).trim();
      if (!isAvatarRowSet(val)) {
        return {
          ok: false,
          error: `Invalid row set "${val}". Expected one of: ${AVATAR_ROW_SETS.join(", ")}`,
        };
      }
      rowSet = val;
    } else if (arg.startsWith("--frame-width=")) {
      const val = Number(arg.slice("--frame-width=".length).trim());
      if (!Number.isInteger(val) || val < MIN_AVATAR_FRAME_SIZE || val > MAX_AVATAR_FRAME_SIZE) {
        return {
          ok: false,
          error: `Invalid --frame-width value. Expected integer ${MIN_AVATAR_FRAME_SIZE}..${MAX_AVATAR_FRAME_SIZE}.`,
        };
      }
      frameWidth = val;
    } else if (arg.startsWith("--frame-height=")) {
      const val = Number(arg.slice("--frame-height=".length).trim());
      if (!Number.isInteger(val) || val < MIN_AVATAR_FRAME_SIZE || val > MAX_AVATAR_FRAME_SIZE) {
        return {
          ok: false,
          error: `Invalid --frame-height value. Expected integer ${MIN_AVATAR_FRAME_SIZE}..${MAX_AVATAR_FRAME_SIZE}.`,
        };
      }
      frameHeight = val;
    } else if (arg.startsWith("--fps=")) {
      const val = Number(arg.slice("--fps=".length).trim());
      if (!Number.isFinite(val) || val < MIN_AVATAR_FPS || val > MAX_AVATAR_FPS) {
        return {
          ok: false,
          error: `Invalid --fps value. Expected ${MIN_AVATAR_FPS}..${MAX_AVATAR_FPS}.`,
        };
      }
      fps = val;
    } else if (arg === "--smooth") {
      smooth = true;
    } else if (arg === "--pixel") {
      smooth = false;
    } else if (arg === "--seed-theme") {
      seedFromOmarchyTheme = true;
    } else if (arg.startsWith("--theme-palette=")) {
      const rawJson = arg.slice("--theme-palette=".length).trim();
      try {
        const parsed = JSON.parse(rawJson);
        if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
          themePalette = parsed as Record<string, unknown>;
        }
      } catch {
        return { ok: false, error: "Invalid JSON for --theme-palette" };
      }
    } else if (arg.startsWith("--provider=")) {
      const val = arg.slice("--provider=".length).trim();
      if (val) providerId = val;
    } else if (arg.startsWith("--instance=")) {
      const val = arg.slice("--instance=".length).trim();
      if (val) providerInstanceId = val;
    } else if (arg.startsWith("--model=")) {
      const val = arg.slice("--model=".length).trim();
      if (val) model = val;
    } else if (arg.startsWith("--runtime-mode=")) {
      const val = arg.slice("--runtime-mode=".length).trim();
      if (!isCompanionRuntimeMode(val)) {
        return {
          ok: false,
          error: `Invalid runtime mode "${val}". Expected one of: ${COMPANION_RUNTIME_MODES.join(", ")}`,
        };
      }
      runtimeMode = val;
    } else if (!prompt) {
      prompt = arg;
    }
  }

  if (!prompt.trim()) {
    return { ok: false, error: AVATAR_GENERATE_CLI_USAGE };
  }

  return {
    ok: true,
    payload: {
      command: "avatarGenerate",
      prompt: prompt.trim(),
      ...(displayName ? { displayName } : {}),
      ...(preset !== undefined ? { preset } : {}),
      ...(artStyle !== undefined ? { artStyle } : {}),
      ...(rowSet !== undefined ? { rowSet } : {}),
      ...(frameWidth !== undefined ? { frameWidth } : {}),
      ...(frameHeight !== undefined ? { frameHeight } : {}),
      ...(fps !== undefined ? { fps } : {}),
      ...(smooth !== undefined ? { smooth } : {}),
      seedFromOmarchyTheme,
      ...(themePalette ? { themePalette } : {}),
      ...(providerId ? { providerId } : {}),
      ...(providerInstanceId ? { providerInstanceId } : {}),
      ...(model ? { model } : {}),
      ...(runtimeMode ? { runtimeMode } : {}),
    },
  };
}
