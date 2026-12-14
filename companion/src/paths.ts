import * as FS from "node:fs";
import * as OS from "node:os";
import * as Path from "node:path";
import { fileURLToPath } from "node:url";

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

export function resolveDefaultScratchWorkspaceDir(): string {
  const dataHome = resolveXdgBaseDir(
    process.env.XDG_DATA_HOME,
    Path.join(resolveHomeDir(), ".local", "share"),
  );
  return Path.join(dataHome, "tomigarchy", "scratch");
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
  const scratchWorkspaceDir = Path.join(dataDir, "scratch");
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
