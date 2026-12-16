import * as FS from "node:fs";
import * as OS from "node:os";
import * as Path from "node:path";
import { afterEach, describe, expect, it } from "vite-plus/test";

import {
  buildTerminalWrappedCommandArgs,
  detectDeveloperTools,
  isTuiDiffCommand,
  launchExternalDiffCommand,
  readTerminalCommandFromUserConfig,
} from "../src/index.ts";

const tempDirs: string[] = [];

function makeTempDir(prefix: string): string {
  const dir = FS.mkdtempSync(Path.join(OS.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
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
});
