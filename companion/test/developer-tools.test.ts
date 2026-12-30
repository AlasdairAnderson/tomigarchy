import * as ChildProcess from "node:child_process";
import * as FS from "node:fs";
import * as OS from "node:os";
import * as Path from "node:path";
import { fileURLToPath } from "node:url";
import { afterEach, describe, expect, it } from "vite-plus/test";

import {
  buildTerminalWrappedCommandArgs,
  createCompanion,
  createPathExecutableChecker,
  detectDeveloperTools,
  isTuiDiffCommand,
  launchExternalDiffCommand,
  readTerminalCommandFromUserConfig,
} from "../src/index.ts";

const REPO_ROOT = Path.resolve(Path.dirname(fileURLToPath(import.meta.url)), "../..");
const TOMIGARCHY_BIN = Path.join(REPO_ROOT, "bin/tomigarchy");

const tempDirs: string[] = [];

function makeTempDir(prefix: string): string {
  const dir = FS.mkdtempSync(Path.join(OS.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

function writeFakeBinary(dir: string, name: string, mode = 0o755): string {
  const filePath = Path.join(dir, name);
  FS.writeFileSync(filePath, "#!/usr/bin/env bash\nexit 0\n", { mode });
  return filePath;
}

afterEach(() => {
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop()!;
    FS.rmSync(dir, { recursive: true, force: true });
  }
});

describe("developerTools detection & TUI diff wrapping", () => {
  it("detects installed tools from the curated catalog including alternate binary names", () => {
    const installed = new Set([
      "ghostty",
      "kitty",
      "nvim",
      "zeditor",
      "helix",
      "nautilus",
      "yazi",
      "meld",
      "lazygit",
      "smerge",
      "code",
    ]);

    const result = detectDeveloperTools({
      env: { VISUAL: "nvim", TERMINAL: "ghostty" },
      isExecutable: (bin) => installed.has(bin),
      queryXdgFileManager: () => "org.gnome.Nautilus.desktop",
    });

    expect(result.ok).toBe(true);

    expect(result.categories.terminalCommand.defaultHint).toBe("Ghostty");
    expect(result.categories.terminalCommand.tools.map((t) => [t.id, t.command])).toEqual([
      ["ghostty", "ghostty"],
      ["kitty", "kitty"],
    ]);

    expect(result.categories.editorCommand.defaultHint).toBe("Neovim");
    expect(result.categories.editorCommand.tools.map((t) => [t.id, t.binary, t.command])).toEqual([
      ["nvim", "nvim", "nvim"],
      ["code", "code", "code"],
      ["zed", "zeditor", "zeditor"],
      ["hx", "helix", "helix"],
    ]);

    expect(result.categories.fileManagerCommand.defaultHint).toBe("Nautilus");
    expect(result.categories.fileManagerCommand.tools.map((t) => [t.id, t.tui])).toEqual([
      ["nautilus", false],
      ["yazi", true],
    ]);

    expect(result.categories.diffCommand.defaultHint).toBe("");
    expect(
      result.categories.diffCommand.tools.map((t) => [t.id, t.command, t.tui]),
    ).toEqual([
      ["meld", "meld .", false],
      ["lazygit", "lazygit", true],
      ["smerge", "smerge .", false],
      ["code", "code .", false],
    ]);
  });

  it("prefers xdg-terminal-exec and falls back to installed terminals/editors/xdg-open for default hints", () => {
    const withXdg = detectDeveloperTools({
      env: {},
      isExecutable: (bin) => bin === "xdg-terminal-exec" || bin === "code" || bin === "xdg-open",
      queryXdgFileManager: () => undefined,
    });
    expect(withXdg.categories.terminalCommand.defaultHint).toBe("xdg-terminal-exec");
    expect(withXdg.categories.editorCommand.defaultHint).toBe("VS Code");
    expect(withXdg.categories.fileManagerCommand.defaultHint).toBe("xdg-open");

    const withFallback = detectDeveloperTools({
      env: {},
      isExecutable: (bin) => bin === "alacritty" || bin === "nvim",
      queryXdgFileManager: () => undefined,
    });
    expect(withFallback.categories.terminalCommand.defaultHint).toBe("Alacritty");
    expect(withFallback.categories.editorCommand.defaultHint).toBe("Neovim");
    expect(withFallback.categories.fileManagerCommand.defaultHint).toBe("");
  });

  it("identifies TUI diff commands and wraps them in the configured or fallback terminal", () => {
    expect(isTuiDiffCommand("lazygit")).toBe(true);
    expect(isTuiDiffCommand("/usr/bin/gitui --watcher")).toBe(true);
    expect(isTuiDiffCommand("tig status")).toBe(true);
    expect(isTuiDiffCommand("meld .")).toBe(false);
    expect(isTuiDiffCommand(["kitty", "-e", "lazygit"])).toBe(false);

    const customWrap = buildTerminalWrappedCommandArgs("lazygit", "/tmp/repo", {
      terminalCommand: "ghostty",
      env: {},
      isExecutable: () => false,
    });
    expect(customWrap?.bin).toBe("bash");
    expect(customWrap?.args).toContain("ghostty");
    expect(customWrap?.args).toContain("lazygit");

    const kittyWrap = buildTerminalWrappedCommandArgs("gitui", "/tmp/repo", {
      env: {},
      isExecutable: (bin) => bin === "kitty",
    });
    expect(kittyWrap).toEqual({
      bin: "kitty",
      args: ["--directory", "/tmp/repo", "bash", "-lc", "gitui"],
    });

    const noneWrap = buildTerminalWrappedCommandArgs("tig", "/tmp/repo", {
      env: {},
      isExecutable: () => false,
    });
    expect(noneWrap).toBeUndefined();
  });

  it("reads terminalCommand from companion-settings.json and launches TUI diff tools through it", async () => {
    const tmp = makeTempDir("tomigarchy-dev-tools-");
    const settingsFile = Path.join(tmp, "companion-settings.json");
    const logFile = Path.join(tmp, "term-launch.log");
    const fakeTerm = Path.join(tmp, "fake-term");

    FS.writeFileSync(
      fakeTerm,
      `#!/usr/bin/env bash\nprintf '%s|%s\\n' "$PWD" "$*" > "${logFile}"\n`,
      { mode: 0o755 },
    );
    FS.writeFileSync(
      settingsFile,
      JSON.stringify({ terminalCommand: fakeTerm, diffCommand: "lazygit" }),
      "utf8",
    );

    expect(readTerminalCommandFromUserConfig(settingsFile)).toBe(fakeTerm);

    await launchExternalDiffCommand("lazygit", tmp, {
      terminalCommand: readTerminalCommandFromUserConfig(settingsFile),
    });

    const deadline = Date.now() + 2000;
    while (!FS.existsSync(logFile) && Date.now() < deadline) {
      await new Promise((r) => setTimeout(r, 25));
    }
    expect(FS.existsSync(logFile)).toBe(true);
    const logged = FS.readFileSync(logFile, "utf8").trim();
    expect(logged).toContain(`${tmp}|-e bash -lc lazygit`);
  });

  it("AC1: probes injectable PATH for installed tools, Folio, alternate binaries, and GUI/TUI diff commands while omitting uninstalled entries", () => {
    const binDir = makeTempDir("tomigarchy-path-probe-");

    // Executables across all four categories
    writeFakeBinary(binDir, "ghostty");
    writeFakeBinary(binDir, "zeditor");
    writeFakeBinary(binDir, "helix");
    writeFakeBinary(binDir, "folio");
    writeFakeBinary(binDir, "meld");
    writeFakeBinary(binDir, "lazygit");
    writeFakeBinary(binDir, "gitui");
    writeFakeBinary(binDir, "tig");
    writeFakeBinary(binDir, "smerge");
    writeFakeBinary(binDir, "kdiff3");
    writeFakeBinary(binDir, "code");

    // Non-executable file and directory should NOT be detected
    writeFakeBinary(binDir, "kitty", 0o644);
    FS.mkdirSync(Path.join(binDir, "alacritty"));

    const checker = createPathExecutableChecker({ PATH: binDir });
    expect(checker("ghostty")).toBe(true);
    expect(checker("kitty")).toBe(false);
    expect(checker("alacritty")).toBe(false);
    expect(checker("nonexistent-bin")).toBe(false);

    const result = detectDeveloperTools({
      env: { PATH: binDir },
      queryXdgFileManager: () => undefined,
    });

    expect(result.ok).toBe(true);

    expect(result.categories.terminalCommand.tools).toEqual([
      { id: "ghostty", label: "Ghostty", binary: "ghostty", command: "ghostty", tui: false },
    ]);

    expect(result.categories.editorCommand.tools).toEqual([
      { id: "code", label: "VS Code", binary: "code", command: "code", tui: false },
      { id: "zed", label: "Zed", binary: "zeditor", command: "zeditor", tui: false },
      { id: "hx", label: "Helix", binary: "helix", command: "helix", tui: true },
    ]);

    expect(result.categories.fileManagerCommand.tools).toEqual([
      { id: "folio", label: "Folio", binary: "folio", command: "folio", tui: false },
    ]);

    expect(result.categories.diffCommand.tools).toEqual([
      { id: "meld", label: "Meld", binary: "meld", command: "meld .", tui: false },
      { id: "lazygit", label: "Lazygit", binary: "lazygit", command: "lazygit", tui: true },
      { id: "gitui", label: "GitUI", binary: "gitui", command: "gitui", tui: true },
      { id: "tig", label: "Tig", binary: "tig", command: "tig", tui: true },
      { id: "smerge", label: "Sublime Merge", binary: "smerge", command: "smerge .", tui: false },
      { id: "kdiff3", label: "KDiff3", binary: "kdiff3", command: "kdiff3", tui: false },
      { id: "code", label: "VS Code", binary: "code", command: "code .", tui: false },
    ]);
  });

  it("AC2: resolves system default hints across all fallback branches and keeps Diff Viewer hint empty", () => {
    // 1. $TERMINAL non-executable falls through to fallback terminals; $EDITOR used when $VISUAL unset; Folio desktop ID recognized
    const envFallback = detectDeveloperTools({
      env: { TERMINAL: "missing-term", EDITOR: "helix" },
      isExecutable: (bin) => bin === "kitty" || bin === "meld",
      queryXdgFileManager: () => "org.omarchy.Folio.desktop",
    });
    expect(envFallback.categories.terminalCommand.defaultHint).toBe("Kitty");
    expect(envFallback.categories.editorCommand.defaultHint).toBe("Helix");
    expect(envFallback.categories.fileManagerCommand.defaultHint).toBe("Folio");
    expect(envFallback.categories.diffCommand.defaultHint).toBe("");

    // 2. $VISUAL takes precedence over $EDITOR; unknown .desktop stem avoids false substring matches (e.g. "lf" inside "SelfManager")
    const visualAndDesktopStem = detectDeveloperTools({
      env: { VISUAL: "code --wait", EDITOR: "nvim" },
      isExecutable: () => false,
      queryXdgFileManager: () => "org.example.SelfManager.desktop",
    });
    expect(visualAndDesktopStem.categories.terminalCommand.defaultHint).toBe("");
    expect(visualAndDesktopStem.categories.editorCommand.defaultHint).toBe("VS Code");
    expect(visualAndDesktopStem.categories.fileManagerCommand.defaultHint).toBe("SelfManager");
    expect(visualAndDesktopStem.categories.diffCommand.defaultHint).toBe("");

    // 3. Nothing set or installed yields empty hints across all categories
    const emptyEnv = detectDeveloperTools({
      env: {},
      isExecutable: () => false,
      queryXdgFileManager: () => undefined,
    });
    expect(emptyEnv.categories.terminalCommand.defaultHint).toBe("");
    expect(emptyEnv.categories.editorCommand.defaultHint).toBe("");
    expect(emptyEnv.categories.fileManagerCommand.defaultHint).toBe("");
    expect(emptyEnv.categories.diffCommand.defaultHint).toBe("");
  });

  it("AC3: runs detect-tools CLI offline without a daemon and leaves the public daemon snapshot untouched", async () => {
    const tmp = makeTempDir("tomigarchy-cli-detect-");
    const binDir = Path.join(tmp, "bin");
    FS.mkdirSync(binDir, { recursive: true });
    writeFakeBinary(binDir, "foot");
    writeFakeBinary(binDir, "nvim");
    writeFakeBinary(binDir, "folio");
    writeFakeBinary(binDir, "lazygit");
    writeFakeBinary(binDir, "meld");

    const res = ChildProcess.spawnSync(process.execPath, [TOMIGARCHY_BIN, "companion", "detect-tools"], {
      encoding: "utf8",
      env: {
        PATH: binDir,
        HOME: tmp,
        XDG_RUNTIME_DIR: Path.join(tmp, "nonexistent-runtime"),
        XDG_CONFIG_HOME: Path.join(tmp, "config"),
        XDG_STATE_HOME: Path.join(tmp, "state"),
        EDITOR: "nvim",
      },
      timeout: 10000,
    });

    expect(res.status).toBe(0);
    const parsed = JSON.parse(res.stdout);
    expect(parsed.ok).toBe(true);
    expect(Object.keys(parsed.categories).sort()).toEqual([
      "diffCommand",
      "editorCommand",
      "fileManagerCommand",
      "terminalCommand",
    ]);
    expect(parsed.categories.terminalCommand.defaultHint).toBe("Foot");
    expect(parsed.categories.terminalCommand.tools.map((t: { id: string }) => t.id)).toEqual(["foot"]);
    expect(parsed.categories.editorCommand.defaultHint).toBe("Neovim");
    expect(parsed.categories.fileManagerCommand.tools.map((t: { id: string }) => t.id)).toEqual(["folio"]);
    expect(parsed.categories.diffCommand.defaultHint).toBe("");
    expect(parsed.categories.diffCommand.tools.map((t: { command: string }) => t.command)).toEqual([
      "meld .",
      "lazygit",
    ]);

    // Public daemon snapshot must remain completely untouched (no local developer tools leaked)
    const companion = createCompanion({
      stateFile: Path.join(tmp, "state.json"),
      snapshotFile: Path.join(tmp, "snapshot.json"),
      settingsFile: Path.join(tmp, "settings.json"),
      scratchWorkspaceDir: Path.join(tmp, "scratch"),
    });
    try {
      const snapshot = companion.getSnapshot() as unknown as Record<string, unknown>;
      expect(snapshot).not.toHaveProperty("developerTools");
      expect(snapshot).not.toHaveProperty("categories");
      expect(snapshot).not.toHaveProperty("terminalCommand");
      expect(snapshot).not.toHaveProperty("editorCommand");
      expect(snapshot).not.toHaveProperty("fileManagerCommand");
      expect(snapshot).not.toHaveProperty("diffCommand");
    } finally {
      await companion.dispose();
    }
  });
});
