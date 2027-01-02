#!/usr/bin/env node
/**
 * Dev-only repository sync script for vendor/t3code (ADR-0009).
 *
 * Fetches strictly from the latest stable release tag (`v*.*.*`, excluding
 * `-nightly.*` / `-preview.*` prereleases) of upstream pingdotgg/t3code, copies the
 * headless engine scope (excluding desktop/web/mobile/docs/marketing/evals/infra),
 * applies the tracked Tier 1 + Tier 2 Vendor Overlay (failing loudly on any
 * conflict), updates vendor/t3code/UPSTREAM.json, and installs workspace
 * dependencies inside the repository checkout only.
 *
 * Never touches host XDG directories, Quickshell plugins, or systemctl.
 */
import * as childProcess from "node:child_process";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { fileURLToPath } from "node:url";

import {
  EXCLUDED_PATHS,
  HEADLESS_ROOT_ENTRIES,
  HEADLESS_SCOPE,
  TOMIGARCHY_OVERLAY_SUMMARY,
  UPSTREAM_REPO_URL,
  applyVendorOverlay,
} from "./vendor-overlay/t3code-overlay.mjs";
import { assertNoVendorLeaks } from "./vendor-overlay/leak-audit.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "..");

const STABLE_RELEASE_TAG_RE = /^v(\d+)\.(\d+)\.(\d+)$/;

function parseStableTag(tag) {
  const match = STABLE_RELEASE_TAG_RE.exec(String(tag ?? "").trim());
  if (!match) return null;
  return [Number(match[1]), Number(match[2]), Number(match[3])];
}

function compareSemverDesc(a, b) {
  for (let i = 0; i < 3; i += 1) {
    if (a.parts[i] !== b.parts[i]) return b.parts[i] - a.parts[i];
  }
  return 0;
}

function resolveLatestStableTag(repo) {
  const raw = execCommand("git", ["ls-remote", "--tags", "--refs", repo], { capture: true });
  const candidates = [];
  for (const line of raw.split(/\r?\n/)) {
    const trimmed = line.trim();
    if (!trimmed) continue;
    const [, ref] = trimmed.split(/\s+/);
    if (!ref || !ref.startsWith("refs/tags/")) continue;
    const tag = ref.slice("refs/tags/".length);
    const parts = parseStableTag(tag);
    if (parts) {
      candidates.push({ tag, parts });
    }
  }
  if (candidates.length === 0) {
    throw new Error(`No stable v*.*.* release tags found in ${repo}`);
  }
  candidates.sort(compareSemverDesc);
  return candidates[0].tag;
}

function parseArgs(argv) {
  const args = {
    repo: `${UPSTREAM_REPO_URL}.git`,
    target: path.join(REPO_ROOT, "vendor", "t3code"),
    tag: null,
    skipInstall: false,
  };
  for (let i = 0; i < argv.length; i += 1) {
    const flag = argv[i];
    if (flag === "--repo" && argv[i + 1]) {
      args.repo = argv[++i];
    } else if (flag === "--target" && argv[i + 1]) {
      args.target = path.resolve(argv[++i]);
    } else if (flag === "--tag" && argv[i + 1]) {
      args.tag = argv[++i].trim();
    } else if (flag === "--skip-install") {
      args.skipInstall = true;
    } else if (flag === "--help" || flag === "-h") {
      console.log(`Usage: node scripts/sync-vendor-t3code.mjs [options]

Options:
  --repo <url-or-path>   Upstream git repository (default: ${UPSTREAM_REPO_URL}.git)
  --target <dir>         Target vendor directory (default: vendor/t3code)
  --tag <vX.Y.Z>         Explicit stable release tag to sync (default: latest v*.*.* tag)
  --skip-install         Skip pnpm install inside the vendor workspace
  -h, --help             Show this help message
`);
      process.exit(0);
    } else {
      throw new Error(`Unknown argument: ${flag}`);
    }
  }
  if (args.tag !== null && !parseStableTag(args.tag)) {
    throw new Error(`Invalid stable release tag "${args.tag}": expected v<major>.<minor>.<patch>`);
  }
  return args;
}

function execCommand(cmd, cmdArgs, { capture = false, ...options } = {}) {
  const result = childProcess.spawnSync(cmd, cmdArgs, {
    ...(capture
      ? { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] }
      : { stdio: "inherit" }),
    ...options,
  });
  if (result.error) {
    throw result.error;
  }
  if (result.status !== 0) {
    const detail = capture && result.stderr ? `\n${result.stderr}` : "";
    throw new Error(`Command failed (${result.status}): ${cmd} ${cmdArgs.join(" ")}${detail}`);
  }
  return capture ? (result.stdout ?? "").trim() : "";
}

function copyEntry(src, dest) {
  fs.mkdirSync(path.dirname(dest), { recursive: true });
  fs.cpSync(src, dest, {
    recursive: true,
    dereference: false,
    force: true,
    filter: (sourcePath) => {
      const base = path.basename(sourcePath);
      return base !== "node_modules" && base !== ".git" && base !== "dist" && base !== ".vite-plus";
    },
  });
}

function copyRequired(upstreamDir, targetDir, relPath) {
  const src = path.join(upstreamDir, relPath);
  if (!fs.existsSync(src)) {
    throw new Error(`Expected upstream path missing: ${relPath}`);
  }
  copyEntry(src, path.join(targetDir, relPath));
}

function cleanTargetDir(targetDir) {
  if (!fs.existsSync(targetDir)) {
    fs.mkdirSync(targetDir, { recursive: true });
    return;
  }
  for (const entry of fs.readdirSync(targetDir)) {
    if (entry === "node_modules") continue;
    fs.rmSync(path.join(targetDir, entry), { recursive: true, force: true });
  }
}

function syncHeadlessScope(upstreamDir, targetDir) {
  cleanTargetDir(targetDir);

  for (const relPath of [...HEADLESS_ROOT_ENTRIES, "apps/server", "packages", "scripts/lib"]) {
    copyRequired(upstreamDir, targetDir, relPath);
  }

  // Guard: ensure no excluded path exists in targetDir
  for (const excluded of EXCLUDED_PATHS) {
    const excludedPath = path.join(targetDir, excluded);
    if (fs.existsSync(excludedPath)) {
      fs.rmSync(excludedPath, { recursive: true, force: true });
    }
  }
}

function writeUpstreamManifest(targetDir, releaseTag, commitSha) {
  const manifest = {
    repository: UPSTREAM_REPO_URL,
    release: releaseTag,
    commit: commitSha,
    license: "MIT",
    licenseFile: "LICENSE",
    scope: HEADLESS_SCOPE,
    excluded: EXCLUDED_PATHS,
    tomigarchyChanges: TOMIGARCHY_OVERLAY_SUMMARY,
  };
  fs.writeFileSync(
    path.join(targetDir, "UPSTREAM.json"),
    `${JSON.stringify(manifest, null, 2)}\n`,
    "utf8",
  );
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  const tempRoot = fs.mkdtempSync(path.join(os.tmpdir(), "tomigarchy-vendor-sync-"));
  const cloneDir = path.join(tempRoot, "t3code");

  try {
    const releaseTag = args.tag ?? resolveLatestStableTag(args.repo);
    console.log(`[sync-vendor] Cloning upstream stable release ${releaseTag} from ${args.repo}...`);
    execCommand("git", [
      "clone",
      "--depth",
      "1",
      "--branch",
      releaseTag,
      "--single-branch",
      args.repo,
      cloneDir,
    ]);
    const commitSha = execCommand("git", ["-C", cloneDir, "rev-parse", "HEAD"], { capture: true });
    console.log(`[sync-vendor] Resolved upstream stable release ${releaseTag}: ${commitSha}`);

    // Stage into a temp directory first so a conflict never leaves targetDir half-mutated
    const stageDir = path.join(tempRoot, "stage");
    console.log("[sync-vendor] Copying headless engine scope...");
    syncHeadlessScope(cloneDir, stageDir);

    console.log("[sync-vendor] Applying tracked Vendor Overlay (Workspace + Tier 1 + Tier 2)...");
    const { appliedCount } = applyVendorOverlay(stageDir);
    console.log(`[sync-vendor] Applied ${appliedCount} Vendor Overlay rules cleanly.`);

    console.log("[sync-vendor] Running post-overlay upstream leak audit...");
    const { scannedFileCount } = assertNoVendorLeaks(stageDir);
    console.log(
      `[sync-vendor] Post-overlay leak audit passed cleanly (${scannedFileCount} files scanned).`,
    );

    writeUpstreamManifest(stageDir, releaseTag, commitSha);

    // Move staged files into targetDir (preserving targetDir/node_modules if present)
    cleanTargetDir(args.target);
    for (const entry of fs.readdirSync(stageDir)) {
      fs.cpSync(path.join(stageDir, entry), path.join(args.target, entry), {
        recursive: true,
        dereference: false,
        force: true,
      });
    }
    console.log(`[sync-vendor] Synced ${args.target} to upstream ${releaseTag} (${commitSha}).`);

    if (!args.skipInstall) {
      console.log("[sync-vendor] Running pnpm install inside repository vendor workspace...");
      execCommand("pnpm", ["--dir", args.target, "install"]);
    }
  } finally {
    fs.rmSync(tempRoot, { recursive: true, force: true });
  }
}

try {
  main();
} catch (error) {
  console.error(`[sync-vendor] ERROR: ${error instanceof Error ? error.message : String(error)}`);
  process.exit(1);
}
