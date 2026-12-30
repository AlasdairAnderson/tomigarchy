import * as NodeChildProcess from "node:child_process";
import * as NodeFS from "node:fs";
import * as NodeOS from "node:os";
import * as NodePath from "node:path";
import { afterEach, describe, expect, it } from "vite-plus/test";

import {
  EXCLUDED_PATHS,
  HEADLESS_ROOT_ENTRIES,
  TEXT_OVERLAY_RULES,
} from "../../scripts/vendor-overlay/t3code-overlay.mjs";

const REPO_ROOT = NodePath.resolve(import.meta.dirname, "../..");
const SYNC_SCRIPT = NodePath.join(REPO_ROOT, "scripts", "sync-vendor-t3code.mjs");

const tempDirs: string[] = [];

function makeTempDir(prefix: string): string {
  const dir = NodeFS.mkdtempSync(NodePath.join(NodeOS.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

function git(cwd: string, args: string[]): string {
  const res = NodeChildProcess.spawnSync("git", args, {
    cwd,
    encoding: "utf8",
    env: {
      ...process.env,
      GIT_AUTHOR_NAME: "Test",
      GIT_AUTHOR_EMAIL: "test@example.com",
      GIT_COMMITTER_NAME: "Test",
      GIT_COMMITTER_EMAIL: "test@example.com",
    },
  });
  if (res.status !== 0) {
    throw new Error(`git ${args.join(" ")} failed: ${res.stderr}`);
  }
  return (res.stdout ?? "").trim();
}

function writeFile(root: string, relPath: string, content: string): void {
  const abs = NodePath.join(root, relPath);
  NodeFS.mkdirSync(NodePath.dirname(abs), { recursive: true });
  NodeFS.writeFileSync(abs, content, "utf8");
}

/**
 * Builds a minimal local git repository fixture containing:
 * - all headless root entries + scripts/lib
 * - every file targeted by TEXT_OVERLAY_RULES with exact upstream anchors
 * - excluded non-headless apps (desktop, web, mobile, mobile-nitro, marketing, docs, evals, infra)
 */
function createUpstreamFixtureRepo(): {
  repoDir: string;
  stableTag: string;
  stableSha: string;
} {
  const repoDir = makeTempDir("tomigarchy-upstream-fixture-");
  git(repoDir, ["init", "-b", "main"]);

  // Root entries
  for (const entry of HEADLESS_ROOT_ENTRIES) {
    if (entry === "patches" || entry === "third-party-licenses") {
      writeFile(repoDir, NodePath.join(entry, "placeholder.txt"), "placeholder\n");
    } else if (entry === "package.json") {
      writeFile(
        repoDir,
        entry,
        JSON.stringify(
          {
            name: "@t3tools/monorepo",
            private: true,
            type: "module",
            scripts: { dev: "echo upstream" },
            devDependencies: {
              "@effect/tsgo": "0.67.1",
              "@types/node": "catalog:",
              "vite-plus": "catalog:",
            },
            engines: { node: "26.14.0" },
            packageManager: "pnpm@12.26.0",
          },
          null,
          2,
        ) + "\n",
      );
    } else if (entry === "pnpm-workspace.yaml") {
      writeFile(
        repoDir,
        entry,
        `packages:
  - apps/*
  - apps/mobile-nitro/Modules/*
  - evals
  - infra/*
  - oxlint-plugin-t3code
  - packages/*
  - scripts

catalog:
  effect: 4.2.0
`,
      );
    } else {
      writeFile(repoDir, entry, `# ${entry}\n`);
    }
  }

  writeFile(repoDir, "scripts/lib/public-config.ts", "export const loadRepoEnv = () => ({});\n");

  // Synthesize every overlay target file from the declarative rules' upstream anchors
  const fileContents = new Map<string, string[]>();
  for (const rule of TEXT_OVERLAY_RULES) {
    const chunks = fileContents.get(rule.file) ?? [];
    for (const replacement of rule.replacements) {
      const expectedCount = replacement.count ?? 1;
      for (let c = 0; c < expectedCount; c += 1) {
        chunks.push(replacement.find);
      }
    }
    fileContents.set(rule.file, chunks);
  }
  for (const [relPath, chunks] of fileContents.entries()) {
    writeFile(repoDir, relPath, `${chunks.join("\n// ---\n")}\n`);
  }

  // Excluded non-headless apps/directories
  for (const excluded of EXCLUDED_PATHS) {
    writeFile(repoDir, NodePath.join(excluded, "README.md"), `excluded: ${excluded}\n`);
  }

  git(repoDir, ["add", "."]);
  git(repoDir, ["commit", "-m", "initial stable release"]);
  git(repoDir, ["tag", "v0.1.9"]);

  writeFile(repoDir, "apps/server/src/stable-marker.ts", "export const stable = true;\n");
  git(repoDir, ["add", "."]);
  git(repoDir, ["commit", "-m", "latest stable release"]);
  const stableTag = "v0.1.18";
  git(repoDir, ["tag", stableTag]);
  const stableSha = git(repoDir, ["rev-parse", "HEAD"]);

  // Add newer untagged/prerelease commits on main to verify sync ignores them
  writeFile(repoDir, "apps/server/src/nightly-only.ts", "export const nightly = true;\n");
  git(repoDir, ["add", "."]);
  git(repoDir, ["commit", "-m", "nightly commit ahead of stable"]);
  git(repoDir, ["tag", "v0.1.19-nightly.20261230"]);
  git(repoDir, ["tag", "v0.1.19-preview.1"]);

  // Add a side branch commit as well
  git(repoDir, ["checkout", "-b", "other-branch"]);
  writeFile(repoDir, "apps/server/src/other-branch-only.ts", "export const x = 1;\n");
  git(repoDir, ["add", "."]);
  git(repoDir, ["commit", "-m", "side branch commit"]);
  git(repoDir, ["checkout", "main"]);

  return { repoDir, stableTag, stableSha };
}

afterEach(() => {
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop()!;
    NodeFS.rmSync(dir, { recursive: true, force: true });
  }
});

describe("Vendor sync script (scripts/sync-vendor-t3code.mjs)", () => {
  it("resolves latest stable v*.*.* tag, copies headless scope excluding non-headless apps, applies Tier 1 + Tier 2 overlay, updates UPSTREAM.json, and fails loudly on conflict", () => {
    const { repoDir, stableTag, stableSha } = createUpstreamFixtureRepo();
    const targetDir = makeTempDir("tomigarchy-vendor-target-");

    // 1. Clean sync from local fixture repo's latest stable tag (ignoring nightly/preview/main)
    const runResult = NodeChildProcess.spawnSync(
      process.execPath,
      [SYNC_SCRIPT, "--repo", `file://${repoDir}`, "--target", targetDir, "--skip-install"],
      { encoding: "utf8" },
    );
    expect(runResult.status, runResult.stderr).toBe(0);

    // (a) Resolved strictly from latest stable tag (not nightly, preview, untagged main, or side branch)
    expect(NodeFS.existsSync(NodePath.join(targetDir, "apps/server/src/stable-marker.ts"))).toBe(
      true,
    );
    expect(NodeFS.existsSync(NodePath.join(targetDir, "apps/server/src/nightly-only.ts"))).toBe(
      false,
    );
    expect(NodeFS.existsSync(NodePath.join(targetDir, "apps/server/src/other-branch-only.ts"))).toBe(
      false,
    );

    // (b) Headless scope copied; non-headless apps excluded
    expect(NodeFS.existsSync(NodePath.join(targetDir, "apps/server/package.json"))).toBe(true);
    expect(NodeFS.existsSync(NodePath.join(targetDir, "scripts/lib/public-config.ts"))).toBe(true);
    for (const excluded of EXCLUDED_PATHS) {
      expect(NodeFS.existsSync(NodePath.join(targetDir, excluded))).toBe(false);
    }

    // (c) Workspace + Tier 1 + Tier 2 Vendor Overlay applied cleanly
    const rootPkg = JSON.parse(
      NodeFS.readFileSync(NodePath.join(targetDir, "package.json"), "utf8"),
    );
    expect(rootPkg.packageManager).toBe("pnpm@12.26.0");
    expect(rootPkg.scripts.test).toContain("@tomigarchy/companion");

    const wsYaml = NodeFS.readFileSync(NodePath.join(targetDir, "pnpm-workspace.yaml"), "utf8");
    expect(wsYaml).toContain("../../companion");
    expect(wsYaml).toContain("allowUnusedPatches: true");

    const codexAuth = NodeFS.readFileSync(
      NodePath.join(targetDir, "apps/server/src/provider/CodexChatGptAuth.ts"),
      "utf8",
    );
    expect(codexAuth).toContain('agent_name_hint: "Tomigarchy"');
    expect(codexAuth).not.toContain('agent_name_hint: "T3 Code"');

    const antigravitySupport = NodeFS.readFileSync(
      NodePath.join(targetDir, "apps/server/src/provider/acp/AntigravityAcpSupport.ts"),
      "utf8",
    );
    expect(antigravitySupport).toContain('name: "tomigarchy", title: "Tomigarchy"');

    const startupAccess = NodeFS.readFileSync(
      NodePath.join(targetDir, "apps/server/src/startupAccess.ts"),
      "utf8",
    );
    expect(startupAccess).toContain('"Tomigarchy engine is ready."');
    expect(startupAccess).not.toContain('"T3 Code server is ready."');

    const browserCli = NodeFS.readFileSync(
      NodePath.join(targetDir, "apps/server/src/cli/browser.ts"),
      "utf8",
    );
    expect(browserCli).not.toContain("env.T3CODE_HOME");

    const mcpClientOAuth = NodeFS.readFileSync(
      NodePath.join(targetDir, "apps/server/src/mcp/McpClientOAuth.ts"),
      "utf8",
    );
    expect(mcpClientOAuth).toContain('client_name: "Tomigarchy"');

    const antigravityProvider = NodeFS.readFileSync(
      NodePath.join(targetDir, "apps/server/src/provider/AntigravityProvider.ts"),
      "utf8",
    );
    expect(antigravityProvider).toContain('"Antigravity is disabled in Tomigarchy settings."');

    // (d) UPSTREAM.json updated with exact stable release tag + commit SHA
    const upstreamManifest = JSON.parse(
      NodeFS.readFileSync(NodePath.join(targetDir, "UPSTREAM.json"), "utf8"),
    );
    expect(upstreamManifest.release).toBe(stableTag);
    expect(upstreamManifest.commit).toBe(stableSha);
    expect(upstreamManifest.excluded).toEqual(EXCLUDED_PATHS);
    expect(JSON.stringify(upstreamManifest.tomigarchyChanges)).not.toContain("Codex-only");

    // (e) Conflict detection: break an upstream overlay anchor on a newer stable tag and verify
    //     loud non-zero failure while leaving the previously synced targetDir intact.
    writeFile(
      repoDir,
      "apps/server/src/provider/CodexChatGptAuth.ts",
      '        : { agent_name_hint: "Upstream Refactored Name" }),\n',
    );
    git(repoDir, ["add", "apps/server/src/provider/CodexChatGptAuth.ts"]);
    git(repoDir, ["commit", "-m", "break overlay anchor"]);
    git(repoDir, ["tag", "v0.1.19"]);

    const conflictResult = NodeChildProcess.spawnSync(
      process.execPath,
      [SYNC_SCRIPT, "--repo", `file://${repoDir}`, "--target", targetDir, "--skip-install"],
      { encoding: "utf8" },
    );
    expect(conflictResult.status).not.toBe(0);
    expect(conflictResult.stderr).toContain("Overlay conflict");
    expect(conflictResult.stderr).toContain("CodexChatGptAuth.ts");

    // Target directory was not clobbered by the failed sync
    const preservedManifest = JSON.parse(
      NodeFS.readFileSync(NodePath.join(targetDir, "UPSTREAM.json"), "utf8"),
    );
    expect(preservedManifest.release).toBe(stableTag);
    expect(preservedManifest.commit).toBe(stableSha);
  });
});
