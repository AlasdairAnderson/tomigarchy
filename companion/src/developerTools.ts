import * as ChildProcess from "node:child_process";
import * as FS from "node:fs";
import * as Path from "node:path";

import type { DiffCommandSpec } from "./types.ts";

export type DeveloperToolCategoryKey =
  | "terminalCommand"
  | "editorCommand"
  | "fileManagerCommand"
  | "diffCommand";

export interface DeveloperToolCatalogEntry {
  readonly id: string;
  readonly label: string;
  readonly binaries: ReadonlyArray<string>;
  readonly commandForBinary?: (binary: string) => string;
  readonly tui?: boolean;
}

export interface DetectedDeveloperTool {
  readonly id: string;
  readonly label: string;
  readonly binary: string;
  readonly command: string;
  readonly tui: boolean;
}

export interface DetectedDeveloperToolCategory {
  readonly defaultHint: string;
  readonly tools: ReadonlyArray<DetectedDeveloperTool>;
}

export interface DetectedDeveloperToolsResult {
  readonly ok: true;
  readonly categories: Record<DeveloperToolCategoryKey, DetectedDeveloperToolCategory>;
}

export interface DetectDeveloperToolsOptions {
  readonly env?: NodeJS.ProcessEnv;
  readonly isExecutable?: (binary: string) => boolean;
  readonly queryXdgFileManager?: () => string | undefined;
}

export const DEVELOPER_TOOL_CATALOG: Readonly<
  Record<DeveloperToolCategoryKey, ReadonlyArray<DeveloperToolCatalogEntry>>
> = {
  terminalCommand: [
    { id: "ghostty", label: "Ghostty", binaries: ["ghostty"] },
    { id: "alacritty", label: "Alacritty", binaries: ["alacritty"] },
    { id: "kitty", label: "Kitty", binaries: ["kitty"] },
    { id: "foot", label: "Foot", binaries: ["foot"] },
    { id: "wezterm", label: "WezTerm", binaries: ["wezterm"] },
    { id: "konsole", label: "Konsole", binaries: ["konsole"] },
    { id: "gnome-terminal", label: "GNOME Terminal", binaries: ["gnome-terminal"] },
  ],
  editorCommand: [
    { id: "nvim", label: "Neovim", binaries: ["nvim"], tui: true },
    { id: "code", label: "VS Code", binaries: ["code"] },
    { id: "cursor", label: "Cursor", binaries: ["cursor"] },
    { id: "zed", label: "Zed", binaries: ["zed", "zeditor"] },
    { id: "windsurf", label: "Windsurf", binaries: ["windsurf"] },
    { id: "hx", label: "Helix", binaries: ["hx", "helix"], tui: true },
    { id: "vim", label: "Vim", binaries: ["vim"], tui: true },
    { id: "nano", label: "Nano", binaries: ["nano"], tui: true },
  ],
  fileManagerCommand: [
    { id: "folio", label: "Folio", binaries: ["folio"] },
    { id: "nautilus", label: "Nautilus", binaries: ["nautilus"] },
    { id: "dolphin", label: "Dolphin", binaries: ["dolphin"] },
    { id: "thunar", label: "Thunar", binaries: ["thunar"] },
    { id: "nemo", label: "Nemo", binaries: ["nemo"] },
    { id: "yazi", label: "Yazi", binaries: ["yazi"], tui: true },
    { id: "ranger", label: "Ranger", binaries: ["ranger"], tui: true },
    { id: "lf", label: "lf", binaries: ["lf"], tui: true },
  ],
  diffCommand: [
    { id: "meld", label: "Meld", binaries: ["meld"], commandForBinary: (bin) => `${bin} .` },
    { id: "lazygit", label: "Lazygit", binaries: ["lazygit"], tui: true },
    { id: "gitui", label: "GitUI", binaries: ["gitui"], tui: true },
    { id: "tig", label: "Tig", binaries: ["tig"], tui: true },
    { id: "smerge", label: "Sublime Merge", binaries: ["smerge"], commandForBinary: (bin) => `${bin} .` },
    { id: "kdiff3", label: "KDiff3", binaries: ["kdiff3"] },
    { id: "code", label: "VS Code", binaries: ["code"], commandForBinary: (bin) => `${bin} .` },
  ],
};

export const TUI_DIFF_BINARIES: ReadonlySet<string> = new Set(
  DEVELOPER_TOOL_CATALOG.diffCommand.filter((tool) => tool.tui).flatMap((tool) => tool.binaries),
);

export function extractCommandBinaryBase(command: string): string {
  const trimmed = command.trim();
  if (!trimmed) return "";
  const firstToken = trimmed.split(/\s+/u)[0] ?? "";
  if (!firstToken) return "";
  const slashIdx = firstToken.lastIndexOf("/");
  return slashIdx >= 0 ? firstToken.slice(slashIdx + 1) : firstToken;
}

export function isTuiDiffCommand(command: DiffCommandSpec): boolean {
  if (typeof command !== "string") return false;
  const base = extractCommandBinaryBase(command);
  return base.length > 0 && TUI_DIFF_BINARIES.has(base);
}

export function createPathExecutableChecker(
  env: NodeJS.ProcessEnv = process.env,
): (binary: string) => boolean {
  const pathDirs = (env.PATH ?? "")
    .split(Path.delimiter)
    .map((entry) => entry.trim())
    .filter((entry) => entry.length > 0);
  const cache = new Map<string, boolean>();

  return (binary: string): boolean => {
    const trimmed = binary.trim();
    if (!trimmed) return false;
    const cached = cache.get(trimmed);
    if (cached !== undefined) return cached;

    let found = false;
    if (trimmed.includes("/")) {
      try {
        const stat = FS.statSync(trimmed);
        if (stat.isFile()) {
          FS.accessSync(trimmed, FS.constants.X_OK);
          found = true;
        }
      } catch {
        found = false;
      }
    } else {
      for (const dir of pathDirs) {
        const candidate = Path.join(dir, trimmed);
        try {
          const stat = FS.statSync(candidate);
          if (stat.isFile()) {
            FS.accessSync(candidate, FS.constants.X_OK);
            found = true;
            break;
          }
        } catch {
          // keep scanning PATH
        }
      }
    }

    cache.set(trimmed, found);
    return found;
  };
}

function defaultQueryXdgFileManager(isExecutable: (binary: string) => boolean): string | undefined {
  if (!isExecutable("xdg-mime")) return undefined;
  try {
    const res = ChildProcess.spawnSync("xdg-mime", ["query", "default", "inode/directory"], {
      encoding: "utf8",
      timeout: 750,
      stdio: ["ignore", "pipe", "ignore"],
    });
    if (res.status !== 0 || typeof res.stdout !== "string") return undefined;
    const desktopId = res.stdout.trim();
    return desktopId.length > 0 ? desktopId : undefined;
  } catch {
    return undefined;
  }
}

function friendlyLabelForCommand(
  category: DeveloperToolCategoryKey,
  commandOrDesktopId: string,
): string {
  const cleaned = commandOrDesktopId.trim();
  if (!cleaned) return "";
  const lower = cleaned.toLowerCase();
  const base = extractCommandBinaryBase(cleaned).toLowerCase();
  const isDesktopId = lower.endsWith(".desktop");
  const desktopTokens = isDesktopId
    ? lower
        .slice(0, -".desktop".length)
        .split(/[._-]+/u)
        .filter((token) => token.length > 0)
    : [];

  for (const entry of DEVELOPER_TOOL_CATALOG[category]) {
    const entryIdLower = entry.id.toLowerCase();
    if (
      entryIdLower === lower ||
      entry.binaries.some((bin) => bin.toLowerCase() === base) ||
      (isDesktopId &&
        desktopTokens.some(
          (token) =>
            token === entryIdLower || entry.binaries.some((bin) => bin.toLowerCase() === token),
        ))
    ) {
      return entry.label;
    }
  }

  if (isDesktopId) {
    const stem = cleaned.slice(0, -".desktop".length);
    const parts = stem.split(".");
    const tail = parts[parts.length - 1] ?? stem;
    return tail || cleaned;
  }

  return extractCommandBinaryBase(cleaned) || cleaned;
}

function resolveTerminalDefaultHint(
  env: NodeJS.ProcessEnv,
  isExecutable: (binary: string) => boolean,
): string {
  if (isExecutable("xdg-terminal-exec")) return "xdg-terminal-exec";
  const envTerm = (env.TERMINAL ?? "").trim();
  if (envTerm) {
    const envBin = envTerm.split(/\s+/u)[0] ?? "";
    if (envBin && isExecutable(envBin)) {
      return friendlyLabelForCommand("terminalCommand", envTerm);
    }
  }
  for (const fallback of ["ghostty", "alacritty", "kitty", "foot"]) {
    if (isExecutable(fallback)) {
      return friendlyLabelForCommand("terminalCommand", fallback);
    }
  }
  return "";
}

function resolveEditorDefaultHint(
  env: NodeJS.ProcessEnv,
  isExecutable: (binary: string) => boolean,
): string {
  const envEditor = (env.VISUAL ?? "").trim() || (env.EDITOR ?? "").trim();
  if (envEditor) {
    return friendlyLabelForCommand("editorCommand", envEditor);
  }
  for (const fallback of ["code", "nvim"]) {
    if (isExecutable(fallback)) {
      return friendlyLabelForCommand("editorCommand", fallback);
    }
  }
  return "";
}

function resolveFileManagerDefaultHint(
  isExecutable: (binary: string) => boolean,
  queryXdgFileManager: () => string | undefined,
): string {
  const xdgDesktop = queryXdgFileManager();
  if (xdgDesktop) {
    return friendlyLabelForCommand("fileManagerCommand", xdgDesktop);
  }
  return isExecutable("xdg-open") ? "xdg-open" : "";
}

export function detectDeveloperTools(
  options: DetectDeveloperToolsOptions = {},
): DetectedDeveloperToolsResult {
  const env = options.env ?? process.env;
  const isExecutable = options.isExecutable ?? createPathExecutableChecker(env);
  const queryXdgFileManager =
    options.queryXdgFileManager ?? (() => defaultQueryXdgFileManager(isExecutable));

  const detectCategory = (
    key: DeveloperToolCategoryKey,
  ): ReadonlyArray<DetectedDeveloperTool> => {
    const detected: DetectedDeveloperTool[] = [];
    for (const entry of DEVELOPER_TOOL_CATALOG[key]) {
      const matchedBin = entry.binaries.find((bin) => isExecutable(bin));
      if (!matchedBin) continue;
      detected.push({
        id: entry.id,
        label: entry.label,
        binary: matchedBin,
        command: entry.commandForBinary ? entry.commandForBinary(matchedBin) : matchedBin,
        tui: Boolean(entry.tui),
      });
    }
    return detected;
  };

  return {
    ok: true,
    categories: {
      terminalCommand: {
        defaultHint: resolveTerminalDefaultHint(env, isExecutable),
        tools: detectCategory("terminalCommand"),
      },
      editorCommand: {
        defaultHint: resolveEditorDefaultHint(env, isExecutable),
        tools: detectCategory("editorCommand"),
      },
      fileManagerCommand: {
        defaultHint: resolveFileManagerDefaultHint(isExecutable, queryXdgFileManager),
        tools: detectCategory("fileManagerCommand"),
      },
      diffCommand: {
        defaultHint: "",
        tools: detectCategory("diffCommand"),
      },
    },
  };
}
