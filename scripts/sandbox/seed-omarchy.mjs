#!/usr/bin/env node
import * as NodeFS from "node:fs";
import * as NodePath from "node:path";

const homeDir = process.env.HOME;
if (!homeDir) {
  console.error("seed-omarchy: HOME must be set");
  process.exit(1);
}

const xdgConfigHome = process.env.XDG_CONFIG_HOME || NodePath.join(homeDir, ".config");
const xdgStateHome = process.env.XDG_STATE_HOME || NodePath.join(homeDir, ".local/state");
const omarchyPath = process.env.OMARCHY_PATH || "/usr/share/omarchy";
const themeName = process.env.TOMIGARCHY_SANDBOX_THEME || "tokyo-night";

const omarchyConfigDir = NodePath.join(xdgConfigHome, "omarchy");
const omarchyThemeDir = NodePath.join(xdgStateHome, "omarchy", "current", "theme");

NodeFS.mkdirSync(omarchyConfigDir, { recursive: true });
NodeFS.mkdirSync(omarchyThemeDir, { recursive: true });

// 1. Seed deterministic Omarchy theme colors
const sourceThemeDir = NodePath.join(omarchyPath, "themes", themeName);
const sourceColorsToml = NodePath.join(sourceThemeDir, "colors.toml");
const targetColorsToml = NodePath.join(omarchyThemeDir, "colors.toml");

if (NodeFS.existsSync(sourceColorsToml)) {
  NodeFS.copyFileSync(sourceColorsToml, targetColorsToml);
} else {
  NodeFS.writeFileSync(
    targetColorsToml,
    [
      'accent = "#7aa2f7"',
      'cursor = "#c0caf5"',
      'foreground = "#c0caf5"',
      'background = "#1a1b26"',
      'selection_foreground = "#c0caf5"',
      'selection_background = "#33467c"',
      'color1 = "#f7768e"',
      'color2 = "#9ece6a"',
      'color3 = "#e0af68"',
      'color4 = "#7aa2f7"',
      'color8 = "#565f89"',
    ].join("\n") + "\n",
    "utf8",
  );
}

// 2. Seed deterministic minimal shell.json with Tomigarchy bar widget docked on the right
const shellConfig = {
  version: 1,
  idle: {
    screensaver: 0,
    lock: 0,
  },
  bar: {
    position: "top",
    background: "opaque",
    layout: {
      left: [{ id: "omarchy.menu" }],
      center: [
        {
          id: "omarchy.clock",
          format: "HH:mm",
          formatAlt: "yyyy-MM-dd",
          verticalFormat: "HH\nmm",
        },
      ],
      right: [{ id: "tomigarchy.companion" }],
    },
  },
};

NodeFS.writeFileSync(
  NodePath.join(omarchyConfigDir, "shell.json"),
  `${JSON.stringify(shellConfig, null, 2)}\n`,
  "utf8",
);
