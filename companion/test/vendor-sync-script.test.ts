import * as NodeChildProcess from "node:child_process";
import * as NodeFS from "node:fs";
import * as NodeOS from "node:os";
import * as NodePath from "node:path";
import { afterEach, describe, expect, it } from "vite-plus/test";

import {
  EXCLUDED_PATHS,
  HEADLESS_ROOT_ENTRIES,
  OverlayConflictError,
  TEXT_OVERLAY_RULES,
  applyVendorOverlay,
} from "../../scripts/vendor-overlay/t3code-overlay.mjs";
import {
  VendorLeakAuditError,
  assertNoVendorLeaks,
  auditVendorLeaks,
} from "../../scripts/vendor-overlay/leak-audit.mjs";

const REPO_ROOT = NodePath.resolve(import.meta.dirname, "../..");
const SYNC_SCRIPT = NodePath.join(REPO_ROOT, "scripts", "sync-vendor-t3code.mjs");
const AUDIT_SCRIPT = NodePath.join(REPO_ROOT, "scripts", "audit-vendor-leaks.mjs");
const VENDOR_T3CODE_DIR = NodePath.join(REPO_ROOT, "vendor", "t3code");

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

  it("reports every drifted structural, missing-file, and text anchor conflict in a single pass without mutating the target tree", () => {
    const { repoDir } = createUpstreamFixtureRepo();
    const targetDir = makeTempDir("tomigarchy-multi-conflict-target-");

    // Break 4 distinct overlay targets across structural + text + missing-file rules:
    // 1. Structural rule (pnpm-workspace.yaml)
    writeFile(repoDir, "pnpm-workspace.yaml", "packages:\n  - apps/custom\n");
    // 2. Missing file (apps/server/src/cliCompileCache.ts)
    NodeFS.rmSync(NodePath.join(repoDir, "apps/server/src/cliCompileCache.ts"));
    // 3. Text anchor mismatch in CodexChatGptAuth.ts
    writeFile(
      repoDir,
      "apps/server/src/provider/CodexChatGptAuth.ts",
      '        : { agent_name_hint: "Drifted Name" }),\n',
    );
    // 4. Multiple drifted replacements in the same file (packages/shared/src/remote.ts)
    writeFile(
      repoDir,
      "packages/shared/src/remote.ts",
      "// completely drifted remote.ts\n",
    );

    const originalCodexAuth = NodeFS.readFileSync(
      NodePath.join(repoDir, "apps/server/src/provider/CodexChatGptAuth.ts"),
      "utf8",
    );
    const originalStartup = NodeFS.readFileSync(
      NodePath.join(repoDir, "apps/server/src/startupAccess.ts"),
      "utf8",
    );

    // Programmatic API check: applyVendorOverlay collects all conflicts and does not mutate disk
    let caughtError: unknown;
    try {
      applyVendorOverlay(repoDir);
    } catch (error) {
      caughtError = error;
    }

    expect(caughtError).toBeInstanceOf(OverlayConflictError);
    const conflictError = caughtError as OverlayConflictError;
    expect(conflictError.conflicts.length).toBe(5);
    const conflictFiles = conflictError.conflicts.map((c) => c.file);
    expect(conflictFiles).toContain("pnpm-workspace.yaml");
    expect(conflictFiles).toContain("apps/server/src/cliCompileCache.ts");
    expect(conflictFiles).toContain("apps/server/src/provider/CodexChatGptAuth.ts");
    expect(conflictFiles.filter((f) => f === "packages/shared/src/remote.ts")).toHaveLength(2);

    // Message includes all drifted files/anchors
    expect(conflictError.message).toContain("pnpm-workspace.yaml");
    expect(conflictError.message).toContain("apps/server/src/cliCompileCache.ts");
    expect(conflictError.message).toContain("apps/server/src/provider/CodexChatGptAuth.ts");
    expect(conflictError.message).toContain("packages/shared/src/remote.ts");

    // Non-conflicting files were not partially mutated on disk
    expect(
      NodeFS.readFileSync(
        NodePath.join(repoDir, "apps/server/src/provider/CodexChatGptAuth.ts"),
        "utf8",
      ),
    ).toBe(originalCodexAuth);
    expect(
      NodeFS.readFileSync(NodePath.join(repoDir, "apps/server/src/startupAccess.ts"), "utf8"),
    ).toBe(originalStartup);

    // CLI sync check: commit the broken anchors on a new stable tag and verify stderr reports all
    git(repoDir, ["add", "-A"]);
    git(repoDir, ["commit", "-m", "inject multiple anchor drifts"]);
    git(repoDir, ["tag", "v0.1.20"]);

    const cliResult = NodeChildProcess.spawnSync(
      process.execPath,
      [SYNC_SCRIPT, "--repo", `file://${repoDir}`, "--target", targetDir, "--skip-install"],
      { encoding: "utf8" },
    );
    expect(cliResult.status).not.toBe(0);
    expect(cliResult.stderr).toContain("pnpm-workspace.yaml");
    expect(cliResult.stderr).toContain("apps/server/src/cliCompileCache.ts");
    expect(cliResult.stderr).toContain("apps/server/src/provider/CodexChatGptAuth.ts");
    expect(cliResult.stderr).toContain("packages/shared/src/remote.ts");
  });

  it("fails sync without mutating target when upstream introduces an unallowlisted leak", () => {
    const { repoDir, stableTag, stableSha } = createUpstreamFixtureRepo();
    const targetDir = makeTempDir("tomigarchy-leak-sync-target-");

    // First clean sync succeeds
    const initialSync = NodeChildProcess.spawnSync(
      process.execPath,
      [SYNC_SCRIPT, "--repo", `file://${repoDir}`, "--target", targetDir, "--skip-install"],
      { encoding: "utf8" },
    );
    expect(initialSync.status, initialSync.stderr).toBe(0);

    // Next upstream stable release adds a new file with unallowlisted branding + XDG + deep-link leaks
    writeFile(
      repoDir,
      "apps/server/src/provider/NewUpstreamProvider.ts",
      [
        'export const home = "~/.t3/new-provider";',
        'export const label = "Powered by T3 Code";',
        'export const link = "t3://new-provider/callback";',
      ].join("\n") + "\n",
    );
    git(repoDir, ["add", "apps/server/src/provider/NewUpstreamProvider.ts"]);
    git(repoDir, ["commit", "-m", "add new upstream provider with leaks"]);
    git(repoDir, ["tag", "v0.1.21"]);

    const leakedSync = NodeChildProcess.spawnSync(
      process.execPath,
      [SYNC_SCRIPT, "--repo", `file://${repoDir}`, "--target", targetDir, "--skip-install"],
      { encoding: "utf8" },
    );
    expect(leakedSync.status).not.toBe(0);
    expect(leakedSync.stderr).toContain("NewUpstreamProvider.ts");
    expect(leakedSync.stderr).toContain("xdg-path");
    expect(leakedSync.stderr).toContain("branding");
    expect(leakedSync.stderr).toContain("deep-link");

    // Previously synced targetDir remains untouched
    const preservedManifest = JSON.parse(
      NodeFS.readFileSync(NodePath.join(targetDir, "UPSTREAM.json"), "utf8"),
    );
    expect(preservedManifest.release).toBe(stableTag);
    expect(preservedManifest.commit).toBe(stableSha);
  });
});

describe("Vendor post-overlay leak audit (scripts/vendor-overlay/leak-audit.mjs)", () => {
  it("flags unallowlisted .t3 XDG paths, T3 Code branding strings, and t3:// / t3code:// deep links while respecting allowlisted files and categories", () => {
    const fixtureDir = makeTempDir("tomigarchy-leak-audit-fixture-");

    // Unallowlisted leaks across all 3 categories
    writeFile(
      fixtureDir,
      "apps/server/src/newFeature.ts",
      [
        'const dir = path.join(home, ".t3", "cache");',
        'const title = "Welcome to T3 Code";',
        'const uri = "t3://open?session=1";',
        'const legacyUri = "t3code://app/settings";',
      ].join("\n") + "\n",
    );

    // Allowlisted metadata, docs, and test files must NOT be flagged
    writeFile(fixtureDir, "README.md", "# T3 Code\nUse ~/.t3 and t3://open\n");
    writeFile(fixtureDir, "UPSTREAM.json", '{"repository":"https://github.com/pingdotgg/t3code"}\n');
    writeFile(
      fixtureDir,
      "apps/server/src/newFeature.test.ts",
      'expect("T3 Code ~/.t3 t3://test").toBeTruthy();\n',
    );
    // Comments (standalone, trailing, and multi-line) are not user-visible branding strings,
    // while code following an inline block comment MUST still be scanned.
    writeFile(
      fixtureDir,
      "apps/server/src/commentOnly.ts",
      [
        "// Upstream T3 Code note",
        'export const ok = true; // T3 Code trailing comment',
        '/* inline note */ export const hiddenLeak = "t3://after-comment";',
        'export const envLeak = "HOME=.t3/state";',
      ].join("\n") + "\n",
    );
    // Active overlay target with line-scoped allowlist: known unpatched line passes,
    // but a branding regression in the same file MUST be flagged.
    writeFile(
      fixtureDir,
      "apps/server/src/mcp/AcpMcpStdioBridge.ts",
      [
        'const allowed = "This command reaches only T3 Code\'s own tools;";',
        'const regression = "T3 Code MCP bridge request failed:";',
      ].join("\n") + "\n",
    );
    // Category-scoped allowlist: apps/server/src/cli/app.ts is allowlisted for branding only, NOT xdg-path
    writeFile(
      fixtureDir,
      "apps/server/src/cli/app.ts",
      [
        'export const msg = "Opened in T3 Code.";',
        'export const leakedPath = "~/.t3/unexpected";',
      ].join("\n") + "\n",
    );

    const { findings } = auditVendorLeaks(fixtureDir);
    const summary = findings.map((f) => `${f.file}:${f.category}:${f.match}`);

    expect(summary).toContain("apps/server/src/newFeature.ts:xdg-path:.t3");
    expect(summary).toContain("apps/server/src/newFeature.ts:branding:T3 Code");
    expect(summary).toContain("apps/server/src/newFeature.ts:deep-link:t3://");
    expect(summary).toContain("apps/server/src/newFeature.ts:deep-link:t3code://");
    expect(summary).toContain("apps/server/src/commentOnly.ts:deep-link:t3://");
    expect(summary).toContain("apps/server/src/commentOnly.ts:xdg-path:.t3");
    expect(summary).toContain("apps/server/src/mcp/AcpMcpStdioBridge.ts:branding:T3 Code");
    expect(summary).toContain("apps/server/src/cli/app.ts:xdg-path:.t3");

    // Allowlisted items and comments are not reported
    expect(findings.some((f) => f.file === "README.md")).toBe(false);
    expect(findings.some((f) => f.file === "apps/server/src/newFeature.test.ts")).toBe(false);
    expect(
      findings.some((f) => f.file === "apps/server/src/commentOnly.ts" && f.category === "branding"),
    ).toBe(false);
    expect(
      findings.filter((f) => f.file === "apps/server/src/mcp/AcpMcpStdioBridge.ts"),
    ).toHaveLength(1);
    expect(
      findings.some((f) => f.file === "apps/server/src/cli/app.ts" && f.category === "branding"),
    ).toBe(false);

    // assertNoVendorLeaks throws VendorLeakAuditError with structured findings
    expect(() => assertNoVendorLeaks(fixtureDir)).toThrow(VendorLeakAuditError);

    // CLI entrypoint exits non-zero and prints findings
    const cliFail = NodeChildProcess.spawnSync(
      process.execPath,
      [AUDIT_SCRIPT, "--target", fixtureDir],
      { encoding: "utf8" },
    );
    expect(cliFail.status).not.toBe(0);
    expect(cliFail.stderr).toContain("apps/server/src/newFeature.ts");
    expect(cliFail.stderr).toContain("xdg-path");
    expect(cliFail.stderr).toContain("branding");
    expect(cliFail.stderr).toContain("deep-link");
  });

  it("passes cleanly on a leak-free fixture and on the current synced vendor/t3code tree", () => {
    const cleanDir = makeTempDir("tomigarchy-leak-audit-clean-");
    writeFile(
      cleanDir,
      "apps/server/src/clean.ts",
      'export const app = "Tomigarchy";\nexport const link = "tomigarchy://app";\n',
    );

    const cleanResult = auditVendorLeaks(cleanDir);
    expect(cleanResult.findings).toEqual([]);
    expect(cleanResult.scannedFileCount).toBe(1);

    const vendorResult = auditVendorLeaks(VENDOR_T3CODE_DIR);
    expect(vendorResult.findings).toEqual([]);
    expect(vendorResult.scannedFileCount).toBeGreaterThan(0);

    const cliPass = NodeChildProcess.spawnSync(
      process.execPath,
      [AUDIT_SCRIPT, "--target", VENDOR_T3CODE_DIR],
      { encoding: "utf8" },
    );
    expect(cliPass.status, cliPass.stderr).toBe(0);
    expect(cliPass.stdout).toContain("passed");
  });
});
