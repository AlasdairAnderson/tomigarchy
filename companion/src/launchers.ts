import * as ChildProcess from "node:child_process";
import * as FS from "node:fs";
import * as Path from "node:path";

import {
  createPathExecutableChecker,
  extractCommandBinaryBase,
  isTuiDiffCommand,
} from "./developerTools.ts";
import { sanitizeOptionalLabel } from "./privacy.ts";
import { CompanionCommandError, type DiffCommandSpec, type ThreadArtifact } from "./types.ts";

/**
 * Returns the relative path from `rootDir` to `targetPath` when `targetPath` is
 * strictly contained inside `rootDir`, or `undefined` if it equals or escapes `rootDir`.
 */
export function relativePathWithinRoot(
  rootDir: string,
  targetPath: string,
): string | undefined {
  const rel = Path.relative(Path.resolve(rootDir), Path.resolve(targetPath));
  if (!rel || rel === "." || rel.startsWith("..") || Path.isAbsolute(rel)) {
    return undefined;
  }
  return rel;
}

/**
 * Normalizes a candidate file path into a safe workspace-relative POSIX path.
 * Rejects URLs, absolute paths outside workspaceDir, NUL bytes, and `..` traversal.
 */
export function normalizeWorkspaceRelativePath(
  rawPath: string | undefined | null,
  workspaceDir?: string,
): string | undefined {
  if (typeof rawPath !== "string") return undefined;
  const trimmed = rawPath.trim();
  if (trimmed.length === 0 || trimmed.includes("\0") || /[\r\n]/u.test(trimmed)) {
    return undefined;
  }
  if (trimmed.includes("://") || /^[a-zA-Z]:/u.test(trimmed)) {
    return undefined;
  }

  let candidate = trimmed;
  if (Path.isAbsolute(candidate) || candidate.startsWith("\\")) {
    if (!workspaceDir) return undefined;
    const rel = relativePathWithinRoot(workspaceDir, candidate);
    if (!rel) return undefined;
    candidate = rel;
  }

  const posixNormalized = Path.posix
    .normalize(candidate.replace(/\\/gu, "/"))
    .replace(/^\.\//u, "")
    .replace(/\/+$/u, "");

  if (
    posixNormalized.length === 0 ||
    posixNormalized === "." ||
    posixNormalized === ".." ||
    posixNormalized.startsWith("../") ||
    posixNormalized.startsWith("/")
  ) {
    return undefined;
  }
  return posixNormalized;
}

export function sanitizeThreadArtifacts(
  artifacts: ReadonlyArray<ThreadArtifact> | undefined,
  workspaceDir?: string,
): ReadonlyArray<ThreadArtifact> {
  if (!Array.isArray(artifacts) || artifacts.length === 0) return [];
  const seen = new Set<string>();
  const out: ThreadArtifact[] = [];
  for (const item of artifacts) {
    if (!item || typeof item.path !== "string") continue;
    const normalized = normalizeWorkspaceRelativePath(item.path, workspaceDir);
    if (!normalized || seen.has(normalized)) continue;
    seen.add(normalized);
    const operation = sanitizeOptionalLabel(item.operation);
    out.push({
      path: normalized,
      ...(operation !== undefined ? { operation } : {}),
      ...(typeof item.additions === "number" && Number.isFinite(item.additions)
        ? { additions: Math.max(0, Math.floor(item.additions)) }
        : {}),
      ...(typeof item.deletions === "number" && Number.isFinite(item.deletions)
        ? { deletions: Math.max(0, Math.floor(item.deletions)) }
        : {}),
    });
  }
  return out;
}

export function normalizeDiffCommand(raw: unknown): DiffCommandSpec | undefined {
  if (typeof raw === "string") {
    const trimmed = raw.trim();
    return trimmed.length > 0 ? trimmed : undefined;
  }
  if (Array.isArray(raw)) {
    const parts: string[] = [];
    for (const part of raw) {
      if (typeof part !== "string") return undefined;
      const trimmed = part.trim();
      if (trimmed.length === 0) continue;
      parts.push(trimmed);
    }
    return parts.length > 0 ? parts : undefined;
  }
  return undefined;
}

export function readDiffLauncherSettings(userSettingsFile: string | undefined): {
  diffCommand?: DiffCommandSpec | undefined;
  terminalCommand?: string | undefined;
} {
  if (!userSettingsFile) return {};
  try {
    const parsed = JSON.parse(FS.readFileSync(userSettingsFile, "utf8")) as {
      diffCommand?: unknown;
      terminalCommand?: unknown;
    };
    return {
      diffCommand: normalizeDiffCommand(parsed?.diffCommand),
      terminalCommand: typeof parsed?.terminalCommand === "string"
        ? parsed.terminalCommand.trim() || undefined
        : undefined,
    };
  } catch {
    return {};
  }
}

// Preserve the individual readers exported by the Companion package.
export function readDiffCommandFromUserConfig(userSettingsFile: string | undefined) {
  return readDiffLauncherSettings(userSettingsFile).diffCommand;
}

export function readTerminalCommandFromUserConfig(userSettingsFile: string | undefined) {
  return readDiffLauncherSettings(userSettingsFile).terminalCommand;
}

function spawnDetachedVerified(
  bin: string,
  args: ReadonlyArray<string>,
  workspaceDir: string,
  actionLabel: string,
): Promise<void> {
  return new Promise((resolve, reject) => {
    let settled = false;
    let child: ChildProcess.ChildProcess;
    try {
      child = ChildProcess.spawn(bin, [...args], {
        cwd: workspaceDir,
        detached: true,
        stdio: "ignore",
      });
    } catch (err: any) {
      reject(
        new CompanionCommandError(
          "capability_unavailable",
          `Failed to ${actionLabel}: ${err?.message || String(err)}`,
        ),
      );
      return;
    }

    child.once("spawn", () => {
      if (settled) return;
      settled = true;
      child.unref();
      resolve();
    });

    child.once("error", (err) => {
      if (settled) return;
      settled = true;
      reject(
        new CompanionCommandError(
          "capability_unavailable",
          `Failed to ${actionLabel}: ${err?.message || String(err)}`,
        ),
      );
    });
  });
}

function spawnDetachedFallback(command: string, args: string[]): void {
  try {
    const child = ChildProcess.spawn(command, args, {
      detached: true,
      stdio: "ignore",
    });
    child.on("error", () => {});
    child.unref();
  } catch {
    /* ignore */
  }
}

export function launchDesktopBrowser(url: string): void {
  if (process.env.NODE_ENV === "test" || process.env.TOMIGARCHY_NO_BROWSER === "1") {
    return;
  }
  try {
    const child = ChildProcess.spawn("omarchy", ["launch", "browser", url], {
      detached: true,
      stdio: "ignore",
    });
    child.on("error", () => {
      spawnDetachedFallback("xdg-open", [url]);
    });
    child.unref();
  } catch {
    spawnDetachedFallback("xdg-open", [url]);
  }
}

export function launchDesktopArtifact(filePath: string, workspaceDir: string): Promise<void> {
  const opener = process.env.TOMIGARCHY_ARTIFACT_OPENER?.trim() || "xdg-open";
  return spawnDetachedVerified(opener, [filePath], workspaceDir, "open workspace artifact");
}

export interface LaunchExternalDiffOptions {
  readonly terminalCommand?: string | undefined;
  readonly env?: NodeJS.ProcessEnv | undefined;
  readonly isExecutable?: ((binary: string) => boolean) | undefined;
}

export function buildTerminalWrappedCommandArgs(
  innerShellCommand: string,
  workspaceDir: string,
  options: LaunchExternalDiffOptions = {},
): { bin: string; args: string[] } | undefined {
  const env = options.env ?? process.env;
  const isExecutable = options.isExecutable ?? createPathExecutableChecker(env);
  const terminalOverride = options.terminalCommand?.trim() ?? "";
  const innerArgs = ["bash", "-lc", innerShellCommand];

  const wrapCustomTerminal = (termCmd: string): { bin: string; args: string[] } => {
    const base = extractCommandBinaryBase(termCmd);
    if (base === "xdg-terminal-exec" || base === "foot" || base === "kitty") {
      return {
        bin: "bash",
        args: ["-c", 'OV="$1"; shift; eval "exec $OV \\"\\$@\\""', "_", termCmd, ...innerArgs],
      };
    }
    if (base === "gnome-terminal") {
      return {
        bin: "bash",
        args: ["-c", 'OV="$1"; shift; eval "exec $OV -- \\"\\$@\\""', "_", termCmd, ...innerArgs],
      };
    }
    return {
      bin: "bash",
      args: ["-c", 'OV="$1"; shift; eval "exec $OV -e \\"\\$@\\""', "_", termCmd, ...innerArgs],
    };
  };

  if (terminalOverride) {
    return wrapCustomTerminal(terminalOverride);
  }
  if (isExecutable("xdg-terminal-exec")) {
    return { bin: "xdg-terminal-exec", args: innerArgs };
  }
  const envTerm = (env.TERMINAL ?? "").trim();
  if (envTerm) {
    const envBin = envTerm.split(/\s+/u)[0] ?? "";
    if (envBin && isExecutable(envBin)) {
      return wrapCustomTerminal(envTerm);
    }
  }
  if (isExecutable("ghostty")) {
    return { bin: "ghostty", args: [`--working-directory=${workspaceDir}`, "-e", ...innerArgs] };
  }
  if (isExecutable("alacritty")) {
    return { bin: "alacritty", args: ["--working-directory", workspaceDir, "-e", ...innerArgs] };
  }
  if (isExecutable("kitty")) {
    return { bin: "kitty", args: ["--directory", workspaceDir, ...innerArgs] };
  }
  if (isExecutable("foot")) {
    return { bin: "foot", args: ["--working-directory", workspaceDir, ...innerArgs] };
  }
  return undefined;
}

export function launchExternalDiffCommand(
  command: DiffCommandSpec,
  workspaceDir: string,
  options: LaunchExternalDiffOptions = {},
): Promise<void> {
  if (typeof command === "string" && isTuiDiffCommand(command)) {
    const wrapped = buildTerminalWrappedCommandArgs(command, workspaceDir, options);
    if (!wrapped) {
      return Promise.reject(
        new CompanionCommandError(
          "capability_unavailable",
          `Failed to launch external diff command: no terminal emulator found for TUI diff tool "${command}".`,
        ),
      );
    }
    return spawnDetachedVerified(
      wrapped.bin,
      wrapped.args,
      workspaceDir,
      "launch external diff command",
    );
  }
  return typeof command === "string"
    ? spawnDetachedVerified("/bin/sh", ["-c", command], workspaceDir, "launch external diff command")
    : spawnDetachedVerified(
        command[0]!,
        command.slice(1),
        workspaceDir,
        "launch external diff command",
      );
}
