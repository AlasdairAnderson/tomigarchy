import * as FS from "node:fs";
import * as OS from "node:os";
import * as Path from "node:path";
import { fileURLToPath } from "node:url";

import { CompanionCommandError } from "./types.ts";

export function resolveWorkspacePath(
  inputPath: string,
  homeDir: string = OS.homedir(),
): string {
  const trimmed = inputPath.trim();
  let expanded = trimmed;
  if (trimmed === "~") {
    expanded = homeDir;
  } else if (trimmed.startsWith("~/") || trimmed.startsWith("~\\")) {
    expanded = Path.join(homeDir, trimmed.slice(2));
  }
  return Path.resolve(expanded);
}

export function isValidDirectory(path: string): boolean {
  try {
    return FS.statSync(path).isDirectory();
  } catch {
    return false;
  }
}

export function resolveAndValidateWorkspaceDirectory(
  workspacePath: string,
): { ok: true; path: string } | { ok: false; error: string } {
  const resolved = resolveWorkspacePath(workspacePath);
  if (!isValidDirectory(resolved)) {
    return {
      ok: false,
      error: `Workspace directory does not exist or is not a directory: ${resolved}`,
    };
  }
  return { ok: true, path: resolved };
}

export function validateWorkspaceDirectory(
  inputPath: string,
  homeDir: string = OS.homedir(),
): string {
  const resolved = resolveWorkspacePath(inputPath, homeDir);
  let stat: FS.Stats;
  try {
    stat = FS.statSync(resolved);
  } catch {
    throw new Error(`Workspace directory does not exist: ${resolved}`);
  }
  if (!stat.isDirectory()) {
    throw new Error(`Workspace path is not a directory: ${resolved}`);
  }
  return resolved;
}

export function resolveHomeDir(): string {
  const envHome = process.env.HOME?.trim();
  return envHome && Path.isAbsolute(envHome) ? envHome : OS.homedir();
}

export function resolveXdgBaseDir(envValue: string | undefined, fallback: string): string {
  const trimmed = envValue?.trim();
  return trimmed && Path.isAbsolute(trimmed) ? trimmed : fallback;
}

export function resolveDefaultScratchWorkspaceDir(options?: {
  readonly stateDir?: string;
}): string {
  if (options?.stateDir && options.stateDir.trim().length > 0) {
    return Path.join(Path.resolve(options.stateDir.trim()), "scratch");
  }
  const homeDir = resolveHomeDir();
  const stateHome = resolveXdgBaseDir(
    process.env.XDG_STATE_HOME,
    Path.join(homeDir, ".local", "state"),
  );
  return Path.join(stateHome, "tomigarchy", "scratch");
}

export function resolveXdgPaths(): {
  configDir: string;
  dataDir: string;
  stateDir: string;
  runtimeDir: string;
  snapshotPath: string;
  statePath: string;
  scratchWorkspaceDir: string;
  companionSettingsPath: string;
  socketPath: string;
  userAvatarsDir: string;
  avatarStudioDir: string;
  bundledAvatarsDir: string;
} {
  const home = resolveHomeDir();
  const configHome = resolveXdgBaseDir(process.env.XDG_CONFIG_HOME, Path.join(home, ".config"));
  const dataHome = resolveXdgBaseDir(process.env.XDG_DATA_HOME, Path.join(home, ".local", "share"));
  const stateHome = resolveXdgBaseDir(process.env.XDG_STATE_HOME, Path.join(home, ".local", "state"));
  const runtimeHome = resolveXdgBaseDir(process.env.XDG_RUNTIME_DIR, stateHome);

  const configDir = Path.join(configHome, "tomigarchy");
  const dataDir = Path.join(dataHome, "tomigarchy");
  const stateDir = Path.join(stateHome, "tomigarchy");
  const runtimeDir = Path.join(runtimeHome, "tomigarchy");

  const snapshotPath = Path.join(stateDir, "snapshot.json");
  const statePath = Path.join(stateDir, "companion.json");
  const scratchWorkspaceDir = resolveDefaultScratchWorkspaceDir({ stateDir });
  // Kept separate from T3 Engine's schema-enforced settings.json
  const companionSettingsPath = Path.join(configDir, "companion-settings.json");
  const socketPath = Path.join(runtimeDir, "companion.sock");
  const userAvatarsDir = Path.join(dataDir, "avatars");
  const avatarStudioDir = Path.join(dataDir, "avatar-studio");

  // Locate bundled avatars relative to this file or repository root
  const currentDir = Path.dirname(fileURLToPath(import.meta.url));
  let bundledAvatarsDir = Path.resolve(currentDir, "../../avatars");
  if (!FS.existsSync(bundledAvatarsDir)) {
    bundledAvatarsDir = Path.resolve(currentDir, "../avatars");
  }

  return {
    configDir,
    dataDir,
    stateDir,
    runtimeDir,
    snapshotPath,
    statePath,
    scratchWorkspaceDir,
    companionSettingsPath,
    socketPath,
    userAvatarsDir,
    avatarStudioDir,
    bundledAvatarsDir,
  };
}

function safeRealpath(targetPath: string): string {
  try {
    return FS.realpathSync(targetPath);
  } catch {
    return Path.resolve(targetPath);
  }
}

function isSameOrInside(candidate: string, baseDir: string): boolean {
  return candidate === baseDir || candidate.startsWith(baseDir + Path.sep);
}

export function ensureScratchWorkspaceDir(scratchWorkspaceDir: string): string {
  const resolved = Path.resolve(scratchWorkspaceDir);
  const homeDir = Path.resolve(resolveHomeDir());
  const realHome = safeRealpath(homeDir);
  const currentCwd = Path.resolve(process.cwd());
  const realCurrentCwd = safeRealpath(currentCwd);
  const rootDir = Path.parse(resolved).root;
  const cwdIsHomeOrRoot =
    currentCwd === homeDir ||
    realCurrentCwd === realHome ||
    currentCwd === rootDir ||
    realCurrentCwd === rootDir;

  const assertSafeTarget = (candidate: string) => {
    if (
      candidate === homeDir ||
      candidate === realHome ||
      candidate === currentCwd ||
      candidate === realCurrentCwd ||
      candidate === rootDir ||
      (!cwdIsHomeOrRoot &&
        (isSameOrInside(candidate, currentCwd) || isSameOrInside(candidate, realCurrentCwd)))
    ) {
      throw new CompanionCommandError(
        "capability_unavailable",
        `Refusing to use unsafe scratch workspace directory: ${candidate}`,
      );
    }
  };

  assertSafeTarget(resolved);

  // Reject symlinks that resolve to unsafe locations before mkdir/use
  try {
    const lstat = FS.lstatSync(resolved);
    if (lstat.isSymbolicLink()) {
      const linkReal = safeRealpath(resolved);
      assertSafeTarget(linkReal);
      throw new CompanionCommandError(
        "capability_unavailable",
        `Refusing to use symlinked scratch workspace directory: ${resolved}`,
      );
    }
  } catch (err: any) {
    if (err instanceof CompanionCommandError) throw err;
    // Path does not exist yet; re-check after mkdir via realpathSync
  }

  FS.mkdirSync(resolved, { recursive: true, mode: 0o700 });
  const realResolved = safeRealpath(resolved);
  assertSafeTarget(realResolved);
  if (!FS.statSync(realResolved).isDirectory()) {
    throw new CompanionCommandError(
      "capability_unavailable",
      `Scratch workspace path is not a directory: ${realResolved}`,
    );
  }
  return realResolved;
}
