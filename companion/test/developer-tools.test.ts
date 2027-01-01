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
  type SubjectKey,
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
    expect(isTuiDiffCommand("smerge .")).toBe(false);
    expect(isTuiDiffCommand("kdiff3")).toBe(false);
    expect(isTuiDiffCommand("code .")).toBe(false);
    expect(isTuiDiffCommand(["kitty", "-e", "lazygit"])).toBe(false);
    expect(isTuiDiffCommand(["lazygit"])).toBe(false);

    const customWrap = buildTerminalWrappedCommandArgs("lazygit", "/tmp/repo", {
      terminalCommand: "ghostty",
      env: {},
      isExecutable: () => false,
    });
    expect(customWrap?.bin).toBe("bash");
    expect(customWrap?.args[1]).toContain("-e");
    expect(customWrap?.args).toContain("ghostty");
    expect(customWrap?.args).toContain("lazygit");

    const customKittyWrap = buildTerminalWrappedCommandArgs("gitui", "/tmp/repo", {
      terminalCommand: "kitty --single-instance",
      env: {},
      isExecutable: () => false,
    });
    expect(customKittyWrap?.bin).toBe("bash");
    expect(customKittyWrap?.args[1]).not.toContain("-e");
    expect(customKittyWrap?.args).toContain("kitty --single-instance");
    expect(customKittyWrap?.args).toContain("gitui");

    const customGnomeWrap = buildTerminalWrappedCommandArgs("lazygit", "/tmp/repo", {
      terminalCommand: "gnome-terminal",
      env: {},
      isExecutable: () => false,
    });
    expect(customGnomeWrap?.bin).toBe("bash");
    expect(customGnomeWrap?.args[1]).toContain("--");
    expect(customGnomeWrap?.args[1]).not.toContain("-e");
    expect(customGnomeWrap?.args).toContain("gnome-terminal");
    expect(customGnomeWrap?.args).toContain("lazygit");

    const xdgWrap = buildTerminalWrappedCommandArgs("tig", "/tmp/repo", {
      env: { TERMINAL: "alacritty" },
      isExecutable: (bin) => bin === "xdg-terminal-exec" || bin === "alacritty",
    });
    expect(xdgWrap).toEqual({
      bin: "xdg-terminal-exec",
      args: ["bash", "-lc", "tig"],
    });

    const envTermWrap = buildTerminalWrappedCommandArgs("lazygit", "/tmp/repo", {
      env: { TERMINAL: "alacritty --class diff" },
      isExecutable: (bin) => bin === "alacritty",
    });
    expect(envTermWrap?.bin).toBe("bash");
    expect(envTermWrap?.args[1]).toContain("-e");
    expect(envTermWrap?.args).toContain("alacritty --class diff");

    const ghosttyWrap = buildTerminalWrappedCommandArgs("lazygit", "/tmp/repo", {
      env: {},
      isExecutable: (bin) => bin === "ghostty",
    });
    expect(ghosttyWrap).toEqual({
      bin: "ghostty",
      args: ["--working-directory=/tmp/repo", "-e", "bash", "-lc", "lazygit"],
    });

    const alacrittyWrap = buildTerminalWrappedCommandArgs("lazygit", "/tmp/repo", {
      env: {},
      isExecutable: (bin) => bin === "alacritty",
    });
    expect(alacrittyWrap).toEqual({
      bin: "alacritty",
      args: ["--working-directory", "/tmp/repo", "-e", "bash", "-lc", "lazygit"],
    });

    const kittyWrap = buildTerminalWrappedCommandArgs("gitui", "/tmp/repo", {
      env: {},
      isExecutable: (bin) => bin === "kitty",
    });
    expect(kittyWrap).toEqual({
      bin: "kitty",
      args: ["--directory", "/tmp/repo", "bash", "-lc", "gitui"],
    });

    const footWrap = buildTerminalWrappedCommandArgs("tig", "/tmp/repo", {
      env: {},
      isExecutable: (bin) => bin === "foot",
    });
    expect(footWrap).toEqual({
      bin: "foot",
      args: ["--working-directory", "/tmp/repo", "bash", "-lc", "tig"],
    });

    const noneWrap = buildTerminalWrappedCommandArgs("tig", "/tmp/repo", {
      env: {},
      isExecutable: () => false,
    });
    expect(noneWrap).toBeUndefined();
  });

  it("Issue #170 AC1: Companion openDiff reads terminalCommand from user settings, wraps TUI diff tools, and keeps GUI/array diff commands direct", async () => {
    const tmp = makeTempDir("tomigarchy-dev-tools-170-");
    const workspaceDir = Path.join(tmp, "workspace");
    FS.mkdirSync(workspaceDir, { recursive: true });
    const realWorkspaceDir = FS.realpathSync(workspaceDir);
    const settingsFile = Path.join(tmp, "companion-settings.json");
    const termLogFile = Path.join(tmp, "term-launch.log");
    const directLogFile = Path.join(tmp, "direct-launch.log");
    const fakeTerm = Path.join(tmp, "fake-term");
    const fakeGnomeTerm = Path.join(tmp, "gnome-terminal");
    const fakeDirectDiff = Path.join(tmp, "fake-gui-diff");

    const writeLoggerStub = (binPath: string, logPath: string): void => {
      FS.writeFileSync(
        binPath,
        `#!/usr/bin/env bash\nprintf '%s|%s\\n' "$PWD" "$*" >> "${logPath}"\n`,
        { mode: 0o755 },
      );
    };
    const readLogLines = (file: string): string[] =>
      FS.existsSync(file)
        ? FS.readFileSync(file, "utf8").trim().split("\n").filter(Boolean)
        : [];

    writeLoggerStub(fakeTerm, termLogFile);
    writeLoggerStub(fakeGnomeTerm, termLogFile);
    writeLoggerStub(fakeDirectDiff, directLogFile);

    const waitForLines = async (file: string, count: number): Promise<string[]> => {
      const deadline = Date.now() + 2000;
      while (Date.now() < deadline) {
        const lines = readLogLines(file);
        if (lines.length >= count) return lines;
        await new Promise((r) => setTimeout(r, 25));
      }
      return readLogLines(file);
    };

    const subjectKey: SubjectKey = {
      environmentId: "env-local",
      kind: "agent-thread",
      providerId: "codex",
      providerInstanceId: "codex-main",
      nativeId: "thread-diff-170",
    };
    const companion = createCompanion({
      stateFile: Path.join(tmp, "state.json"),
      snapshotFile: Path.join(tmp, "snapshot.json"),
      settingsFile,
      scratchWorkspaceDir: Path.join(tmp, "scratch"),
    });
    companion.ingestSourceSnapshot({
      sourceId: "t3-engine",
      epoch: 1,
      sequence: 1,
      subjects: [
        {
          key: subjectKey,
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          capabilities: ["prompt"],
          title: "TUI diff parity thread",
          workspaceLabel: "workspace",
        },
      ],
    });
    companion.registerSourceHandlers("t3-engine", {
      resolveWorkspaceDir: async () => workspaceDir,
    });

    try {
      // 1. TUI diff commands (lazygit, gitui, tig) wrap inside configured terminalCommand with workspace cwd
      const tuiCommands = ["lazygit", "gitui", "tig", "tig\t--all"];
      for (const [idx, tuiCmd] of tuiCommands.entries()) {
        FS.writeFileSync(
          settingsFile,
          JSON.stringify({ terminalCommand: fakeTerm, diffCommand: tuiCmd }),
          "utf8",
        );
        expect(readTerminalCommandFromUserConfig(settingsFile)).toBe(fakeTerm);
        await companion.openDiff({ subjectKey });
        const lines = await waitForLines(termLogFile, idx + 1);
        expect(lines).toHaveLength(idx + 1);
        expect(lines[idx]).toBe(`${realWorkspaceDir}|-e bash -lc ${tuiCmd}`);
      }

      // 1b. gnome-terminal uses `--` instead of `-e` for multi-arg command wrapping
      FS.writeFileSync(
        settingsFile,
        JSON.stringify({ terminalCommand: fakeGnomeTerm, diffCommand: "lazygit" }),
        "utf8",
      );
      await companion.openDiff({ subjectKey });
      const expectedLaunches = tuiCommands.length + 1;
      const gnomeLines = await waitForLines(termLogFile, expectedLaunches);
      expect(gnomeLines).toHaveLength(expectedLaunches);
      expect(gnomeLines.at(-1)).toBe(`${realWorkspaceDir}|-- bash -lc lazygit`);

      // 2. GUI diff string command launches directly without terminal wrapping even when terminalCommand is set
      FS.writeFileSync(
        settingsFile,
        JSON.stringify({ terminalCommand: fakeTerm, diffCommand: `${fakeDirectDiff} .` }),
        "utf8",
      );
      await companion.openDiff({ subjectKey });
      const guiLines = await waitForLines(directLogFile, 1);
      expect(guiLines).toEqual([`${realWorkspaceDir}|.`]);

      // 3. Argument-array diffCommand launches directly without terminal wrapping even when terminalCommand is set
      FS.writeFileSync(
        settingsFile,
        JSON.stringify({
          terminalCommand: fakeTerm,
          diffCommand: [fakeDirectDiff, "--array-mode", "lazygit"],
        }),
        "utf8",
      );
      await companion.openDiff({ subjectKey });
      const arrayLines = await waitForLines(directLogFile, 2);
      expect(arrayLines).toEqual([
        `${realWorkspaceDir}|.`,
        `${realWorkspaceDir}|--array-mode lazygit`,
      ]);

      // Confirm fakeTerm was NEVER invoked for GUI string or array diff commands
      expect(readLogLines(termLogFile)).toHaveLength(expectedLaunches);

      // 4. Rejects cleanly with capability_unavailable when TUI diff tool has no terminal emulator available
      await expect(
        launchExternalDiffCommand("lazygit", realWorkspaceDir, {
          env: {},
          isExecutable: () => false,
        }),
      ).rejects.toMatchObject({ code: "capability_unavailable" });
    } finally {
      await companion.dispose();
    }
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
