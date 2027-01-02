import * as fs from "node:fs";
import * as path from "node:path";

import { IGNORED_WORKSPACE_DIRS } from "./t3code-overlay.mjs";

/**
 * Post-overlay leak audit for vendor/t3code (ADR-0009, Spec #218 / Issue #220).
 *
 * Scans runtime source files in a synced vendored T3 Code Engine tree for
 * unallowlisted upstream `.t3` XDG paths, user-visible `T3 Code` branding
 * strings, and `t3://` / `t3code://` deep-link references.
 */

export const LEAK_PATTERNS = [
  {
    category: "xdg-path",
    label: "Upstream .t3 XDG / dot-directory path",
    regex: /(?:^|["'`~/\\\s=])(\.t3)(?=$|["'`/\\\s),:;])/g,
  },
  {
    category: "branding",
    label: "User-visible T3 Code branding string",
    regex: /\b(T3 Code)\b/g,
  },
  {
    category: "deep-link",
    label: "Upstream t3:// or t3code:// deep-link scheme",
    regex: /\b(t3(?:code(?:-[a-z]+)?)?:\/\/)/g,
  },
];

const SKIPPED_DIRECTORY_NAMES = new Set(IGNORED_WORKSPACE_DIRS);

const JS_TS_EXT_RE = /\.[cm]?[jt]sx?$/i;
const HTML_EXT_RE = /\.html?$/i;

const BINARY_OR_NON_TEXT_EXT_RE =
  /\.(?:png|jpe?g|webp|ico|woff2?|ttf|sqlite|bin|gz|zip|wasm|pdf|mp3|ogg|wav)$/i;

const TEST_OR_FIXTURE_FILE_RE = /\.(?:test|spec|testkit|fixture)\.[cm]?[jt]sx?$/;

/**
 * Upstream metadata, license, documentation, lockfile, and test-harness files
 * that are never executed as Tomigarchy runtime code.
 */
export const LEAK_AUDIT_EXCLUDED_FILES = [
  ".gitignore",
  "LICENSE",
  "README.md",
  "UPSTREAM.json",
  "apps/server/README.md",
  "packages/ssh/src/launcherTestHarness.ts",
  "pnpm-lock.yaml",
  "third-party-licenses.config.json",
];

/**
 * Upstream non-runtime directories (pnpm patches, license inventories,
 * benchmarks, dev scripts, testkits, stories, replays, and test-only packages).
 */
export const LEAK_AUDIT_EXCLUDED_PREFIXES = [
  "apps/server/benchmarks/",
  "apps/server/replays/",
  "apps/server/scripts/",
  "apps/server/stories/",
  "apps/server/testkit/",
  "packages/provider-testing/",
  "patches/",
  "third-party-licenses/",
];

/**
 * Explicit, category-scoped allowlist of intentional or unpatched upstream
 * files outside active Vendor Overlay targets in the currently pinned T3 Code
 * stable release.
 *
 * Keeping this per-file and per-category ensures:
 * - Any newly added upstream file with `.t3`, `T3 Code`, or `t3://`/`t3code://` fails loudly.
 * - Any `.t3` or `t3://` leak introduced into a `branding`-only allowlisted file fails loudly.
 * - Active Vendor Overlay target files are NOT whole-file allowlisted (any narrow
 *   unpatched lines in overlay targets live in `LEAK_AUDIT_LINE_ALLOWLIST` below).
 */
export const LEAK_AUDIT_ALLOWLIST = {
  "xdg-path": [
    "apps/server/src/device/SshDeviceHost.ts",
    "apps/server/src/device/sshDevice.raw.cjs",
    "apps/server/src/project/AgentSessionScanner.ts",
    "packages/contracts/src/t3ProjectFile.ts",
    "packages/shared/src/managedPolicyFile.ts",
    "packages/ssh/src/tunnel.ts",
  ],
  "deep-link": ["apps/server/src/httpCors.ts"],
  branding: [
    "apps/server/src/auth/EnvironmentAuth.ts",
    "apps/server/src/binCli.ts",
    "apps/server/src/cli/acpMcpBridge.ts",
    "apps/server/src/cli/app.ts",
    "apps/server/src/cli/automaticPort.ts",
    "apps/server/src/cli/connect.ts",
    "apps/server/src/cli/connectRequest.ts",
    "apps/server/src/cli/doctor.ts",
    "apps/server/src/cli/environment.ts",
    "apps/server/src/cli/feedback.ts",
    "apps/server/src/cli/managedChatGptToken.ts",
    "apps/server/src/cli/pair.ts",
    "apps/server/src/cli/policy.ts",
    "apps/server/src/cli/runningServer.ts",
    "apps/server/src/cli/serverCommand.ts",
    "apps/server/src/cli/service.ts",
    "apps/server/src/cli/theme.ts",
    "apps/server/src/cli/thread.ts",
    "apps/server/src/cli/triage.ts",
    "apps/server/src/cli/uninstall.ts",
    "apps/server/src/cli/up.ts",
    "apps/server/src/cli/update.ts",
    "apps/server/src/cli/updateProgress.ts",
    "apps/server/src/cli/usage.ts",
    "apps/server/src/cloud/ConnectReachability.ts",
    "apps/server/src/cloud/RelayClientLedger.ts",
    "apps/server/src/cloud/bootService.ts",
    "apps/server/src/cloud/relayResponse.ts",
    "apps/server/src/cloud/selfUpdate.ts",
    "apps/server/src/cloud/servicePreflight.ts",
    "apps/server/src/desktopUpdate/DesktopAppUpdate.ts",
    "apps/server/src/device/AgentDeviceShim.ts",
    "apps/server/src/device/DeviceToolchain.ts",
    "apps/server/src/device/EasDeviceHost.ts",
    "apps/server/src/device/SshDeviceHost.ts",
    "apps/server/src/device/agentDeviceLauncher.raw.mjs",
    "apps/server/src/feedback/FeedbackReport.ts",
    "apps/server/src/httpResponseErrorGuard.ts",
    "apps/server/src/issue/IssueService.ts",
    "apps/server/src/mcp/McpGatewayHttp.ts",
    "apps/server/src/mcp/McpInvocationContext.ts",
    "apps/server/src/mcp/McpSignInNotices.ts",
    "apps/server/src/mcp/WorktreeMcpService.ts",
    "apps/server/src/mcp/toolkits/device/handlers.ts",
    "apps/server/src/mcp/toolkits/feedback/tools.ts",
    "apps/server/src/mcp/toolkits/homeWidgets/handlers.ts",
    "apps/server/src/mcp/toolkits/homeWidgets/tools.ts",
    "apps/server/src/mcp/toolkits/issues/tools.ts",
    "apps/server/src/mcp/toolkits/project/tools.ts",
    "apps/server/src/mcp/toolkits/pullRequests/handlers.ts",
    "apps/server/src/mcp/toolkits/theme/tools.ts",
    "apps/server/src/mcp/toolkits/toolSearch/tools.ts",
    "apps/server/src/mcpApps/McpSignIn.ts",
    "apps/server/src/orchestration-v2/Adapters/ClaudeAdapter.ts",
    "apps/server/src/orchestration-v2/Adapters/CodexAdapter.ts",
    "apps/server/src/orchestration-v2/Adapters/CodexFakeClient.ts",
    "apps/server/src/orchestration-v2/Adapters/claudePreparedCompaction.ts",
    "apps/server/src/orchestration-v2/Orchestrator.ts",
    "apps/server/src/orchestration-v2/ProviderTurnStartService.ts",
    "apps/server/src/orchestration-v2/PullRequestWatchReactor.ts",
    "apps/server/src/orchestration-v2/RestartBackgroundNote.ts",
    "apps/server/src/orchestration-v2/RestartContinuation.ts",
    "apps/server/src/orchestration-v2/UserFacingErrors.ts",
    "apps/server/src/orchestration-v2/pullRequestWatch.ts",
    "apps/server/src/peer/PeerClientPairing.ts",
    "apps/server/src/peer/PeerLinks.ts",
    "apps/server/src/peer/PeerThreadRelay.ts",
    "apps/server/src/peer/handoff/HandoffGit.ts",
    "apps/server/src/peer/handoff/ThreadHandoff.ts",
    "apps/server/src/persistence/DatabaseMaintenance.ts",
    "apps/server/src/persistence/DatabaseStorage.ts",
    "apps/server/src/persistence/Migrations.ts",
    "apps/server/src/persistence/Sqlite.ts",
    "apps/server/src/persistence/databaseMigrationHead.ts",
    "apps/server/src/policy/policyTemplates.ts",
    "apps/server/src/preview/PreviewBrowserHost.ts",
    "apps/server/src/preview/PreviewTunnel.ts",
    "apps/server/src/preview/ServerBrowser.ts",
    "apps/server/src/preview/ServerBrowserPage.ts",
    "apps/server/src/preview/passkeys.raw.js",
    "apps/server/src/project/ManagedProjectFolders.ts",
    "apps/server/src/provider/CodexSound.ts",
    "apps/server/src/provider/Drivers/CodexManagedProvider.ts",
    "apps/server/src/provider/VendorCliInstallation.ts",
    "apps/server/src/provider/acp/AntigravityPromptFailure.ts",
    "apps/server/src/provider/providerCompatibility.ts",
    "apps/server/src/provider/providerInstallation.ts",
    "apps/server/src/provider/providerMaintenanceRunner.ts",
    "apps/server/src/serverOwnership.ts",
    "apps/server/src/serviceLauncher.ts",
    "apps/server/src/speech/http.ts",
    "apps/server/src/speech/signIn.raw.html",
    "apps/server/src/startup.raw.html",
    "apps/server/src/textGeneration/textGeneratorDrivers.ts",
    "apps/server/src/triage/triagePrompt.ts",
    "apps/server/src/usage/UsageService.ts",
    "apps/server/src/usage/cliproxyApi.ts",
    "packages/client-runtime/src/accessMatrix.ts",
    "packages/client-runtime/src/chatGptAccounts.ts",
    "packages/client-runtime/src/connection/compatibility.ts",
    "packages/client-runtime/src/connection/diagnosis.ts",
    "packages/client-runtime/src/connection/errors.ts",
    "packages/client-runtime/src/connection/hostFreeze.ts",
    "packages/client-runtime/src/connection/onboarding.ts",
    "packages/client-runtime/src/connection/outdatedHostUpdate.ts",
    "packages/client-runtime/src/contractLabels.ts",
    "packages/client-runtime/src/hostPressureDismissals.ts",
    "packages/client-runtime/src/linkRequest.ts",
    "packages/client-runtime/src/mcpServerForm.ts",
    "packages/client-runtime/src/newProvider.ts",
    "packages/client-runtime/src/providerInstall.ts",
    "packages/client-runtime/src/providerInstanceSettings.ts",
    "packages/client-runtime/src/providerSettingsForm.ts",
    "packages/client-runtime/src/providerSignIn.ts",
    "packages/client-runtime/src/relay/errorPresentation.ts",
    "packages/client-runtime/src/state/peerPairingCode.ts",
    "packages/client-runtime/src/state/projectRemoval.ts",
    "packages/client-runtime/src/state/pullRequestDiffHttp.ts",
    "packages/client-runtime/src/state/sharedSettings.ts",
    "packages/client-runtime/src/state/threadRequests.ts",
    "packages/client-runtime/src/toolsMatrix.ts",
    "packages/client-runtime/src/toolsSettings.ts",
    "packages/contracts/src/agentTools.ts",
    "packages/contracts/src/browserImport.ts",
    "packages/contracts/src/device.ts",
    "packages/contracts/src/editor.ts",
    "packages/contracts/src/managedPolicy.ts",
    "packages/contracts/src/orchestrationV2.ts",
    "packages/contracts/src/preview.ts",
    "packages/contracts/src/pullRequest.ts",
    "packages/contracts/src/relay.ts",
    "packages/contracts/src/t3ProjectFile.ts",
    "packages/provider-acp/src/server/mcpOverAcpBridge.ts",
    "packages/provider-copilot/src/server/adapter.ts",
    "packages/provider-copilot/src/server/sdk.ts",
    "packages/provider-copilot/src/server/status.ts",
    "packages/provider-core/src/server/compatibility.ts",
    "packages/provider-core/src/server/failure.ts",
    "packages/provider-core/src/server/maintenanceResolver.ts",
    "packages/provider-core/src/server/orchestrationInstructions.ts",
    "packages/provider-core/src/server/runtimeInstructions.ts",
    "packages/provider-core/src/server/textGenerationPrompts.ts",
    "packages/provider-cursor/src/server/adapter.ts",
    "packages/provider-cursor/src/server/auth.ts",
    "packages/provider-muse/src/server/adapter.ts",
    "packages/provider-muse/src/server/textGeneration.ts",
    "packages/provider-opencode/src/server/OpenCodeServerLedger.ts",
    "packages/provider-opencode/src/server/textGeneration.ts",
    "packages/provider-opencode/src/server/usageLimits.ts",
    "packages/provider-opencode/src/server/v2/adapter.ts",
    "packages/provider-opencode/src/server/v2/textGeneration.ts",
    "packages/provider-opencode/src/settings.ts",
    "packages/provider-pi/src/server/adapter.ts",
    "packages/provider-pi/src/server/mcpInjection.ts",
    "packages/provider-pi/src/server/textGeneration.ts",
    "packages/shared/src/codexAuthCallback.ts",
    "packages/shared/src/codexAuthHandoff.ts",
    "packages/shared/src/managedPolicyFile.ts",
    "packages/shared/src/mobileTheme.ts",
    "packages/shared/src/otelEnvironment.ts",
    "packages/shared/src/promptLinks.ts",
    "packages/shared/src/promptLinksCopy.ts",
    "packages/shared/src/relayClient.ts",
    "packages/shared/src/themeCss.ts",
    "packages/shared/src/usageLimits.ts",
    "packages/source-control-bitbucket-data-center/src/server/BitbucketDataCenterApi.ts",
    "packages/source-control-bitbucket-data-center/src/server/BitbucketDataCenterPullRequestProvider.ts",
    "packages/source-control-forgejo/src/server/ForgejoCli.ts",
    "packages/source-control-forgejo/src/server/ForgejoPullRequestProvider.ts",
    "packages/source-control-gitcafe/src/server/GitCafePullRequestProvider.ts",
    "packages/source-control-github/src/server/GitHubCredentials.ts",
    "packages/source-control-github/src/shared/definition.ts",
    "packages/source-control-tanstack-source/src/server/TanStackSourcePullRequestProvider.ts",
    "packages/ssh/src/auth.ts",
  ],
};

/**
 * Line-scoped allowlist for active Vendor Overlay target files that retain a
 * specific unpatched upstream message. Using substring-scoped entries instead
 * of whole-file allowlisting ensures regressions in overlaid rules still fail.
 */
export const LEAK_AUDIT_LINE_ALLOWLIST = [
  {
    file: "apps/server/src/cli/browser.ts",
    category: "branding",
    substring: "Opened in T3 Code's browser. If the page does not load, use this URL:",
  },
  {
    file: "apps/server/src/mcp/AcpMcpStdioBridge.ts",
    category: "branding",
    substring: "This command reaches only T3 Code's own tools;",
  },
];

export class VendorLeakAuditError extends Error {
  constructor(message, findings = []) {
    super(message);
    this.name = "VendorLeakAuditError";
    this.findings = findings;
  }
}

function normalizeRelPath(rootDir, absPath) {
  return path.relative(rootDir, absPath).split(path.sep).join("/");
}

/**
 * Strips JS/TS `//` and `/* ... *\/` comments while preserving string literals
 * (including `t3://` and `https://` inside quotes) and preserving line numbers.
 */
function stripJsTsComments(source) {
  let out = "";
  let i = 0;
  let quote = null;
  let inLineComment = false;
  let inBlockComment = false;

  while (i < source.length) {
    const ch = source[i];
    const next = source[i + 1];

    if (inLineComment) {
      if (ch === "\n") {
        inLineComment = false;
        out += "\n";
      }
      i += 1;
      continue;
    }

    if (inBlockComment) {
      if (ch === "*" && next === "/") {
        inBlockComment = false;
        i += 2;
      } else {
        if (ch === "\n") out += "\n";
        i += 1;
      }
      continue;
    }

    if (quote !== null) {
      out += ch;
      if (ch === "\\" && i + 1 < source.length) {
        out += next;
        i += 2;
        continue;
      }
      if (ch === quote || (ch === "\n" && quote !== "`")) {
        quote = null;
      }
      i += 1;
      continue;
    }

    if (ch === "/" && next === "/") {
      inLineComment = true;
      i += 2;
      continue;
    }

    if (ch === "/" && next === "*") {
      inBlockComment = true;
      i += 2;
      continue;
    }

    if (ch === '"' || ch === "'" || ch === "`") {
      quote = ch;
    }

    out += ch;
    i += 1;
  }

  return out;
}

function stripCommentsForFile(relPath, content) {
  if (JS_TS_EXT_RE.test(relPath)) {
    return stripJsTsComments(content);
  }
  if (HTML_EXT_RE.test(relPath)) {
    return content.replace(/<!--[\s\S]*?-->/g, (block) => block.replace(/[^\n]/g, ""));
  }
  return content;
}

function buildAllowlistSets(allowlist) {
  return {
    "xdg-path": new Set(allowlist["xdg-path"] ?? []),
    branding: new Set(allowlist.branding ?? []),
    "deep-link": new Set(allowlist["deep-link"] ?? []),
  };
}

function isLineAllowlisted(lineAllowlist, relPath, category, line) {
  return lineAllowlist.some(
    (entry) =>
      entry.file === relPath && entry.category === category && line.includes(entry.substring),
  );
}

function collectScannableFiles(targetDir, excludedFilesSet, excludedPrefixes) {
  const files = [];

  function walk(currentDir) {
    const entries = fs.readdirSync(currentDir, { withFileTypes: true });
    entries.sort((a, b) => a.name.localeCompare(b.name));

    for (const entry of entries) {
      if (SKIPPED_DIRECTORY_NAMES.has(entry.name)) continue;
      const absPath = path.join(currentDir, entry.name);
      if (entry.isDirectory()) {
        walk(absPath);
        continue;
      }
      if (!entry.isFile()) continue;

      const relPath = normalizeRelPath(targetDir, absPath);
      if (excludedFilesSet.has(relPath)) continue;
      if (excludedPrefixes.some((prefix) => relPath.startsWith(prefix))) continue;
      if (TEST_OR_FIXTURE_FILE_RE.test(relPath)) continue;
      if (BINARY_OR_NON_TEXT_EXT_RE.test(relPath)) continue;

      files.push({ relPath, absPath });
    }
  }

  walk(targetDir);
  return files;
}

export function auditVendorLeaks(targetDir, options = {}) {
  if (!fs.existsSync(targetDir)) {
    throw new Error(`Vendor leak audit target directory does not exist: ${targetDir}`);
  }

  const allowlistSets = buildAllowlistSets(options.allowlist ?? LEAK_AUDIT_ALLOWLIST);
  const lineAllowlist = options.lineAllowlist ?? LEAK_AUDIT_LINE_ALLOWLIST;
  const excludedFilesSet = new Set(options.excludedFiles ?? LEAK_AUDIT_EXCLUDED_FILES);
  const excludedPrefixes = options.excludedPrefixes ?? LEAK_AUDIT_EXCLUDED_PREFIXES;

  const files = collectScannableFiles(targetDir, excludedFilesSet, excludedPrefixes);
  const findings = [];

  for (const { relPath, absPath } of files) {
    const rawContent = fs.readFileSync(absPath, "utf8");
    const scannableContent = stripCommentsForFile(relPath, rawContent);
    const lines = scannableContent.split(/\r?\n/);

    for (let index = 0; index < lines.length; index += 1) {
      const line = lines[index];
      const trimmed = line.trim();
      if (!trimmed) continue;

      for (const pattern of LEAK_PATTERNS) {
        if (allowlistSets[pattern.category].has(relPath)) continue;
        if (isLineAllowlisted(lineAllowlist, relPath, pattern.category, line)) continue;

        pattern.regex.lastIndex = 0;
        const seenMatches = new Set();
        let match;
        while ((match = pattern.regex.exec(line)) !== null) {
          const matchedText = match[1] ?? match[0];
          if (seenMatches.has(matchedText)) continue;
          seenMatches.add(matchedText);
          findings.push({
            category: pattern.category,
            file: relPath,
            line: index + 1,
            match: matchedText,
            snippet: trimmed.slice(0, 140),
          });
        }
      }
    }
  }

  return {
    findings,
    scannedFileCount: files.length,
  };
}

export function formatVendorLeakFindings(findings) {
  const header = `Vendor leak audit failed: ${findings.length} unallowlisted upstream reference(s) detected:`;
  const lines = [header];
  for (let index = 0; index < findings.length; index += 1) {
    const finding = findings[index];
    lines.push(
      `  ${index + 1}. [${finding.category}] ${finding.file}:${finding.line} (${finding.match})`,
      `     ${finding.snippet}`,
    );
  }
  return lines.join("\n");
}

export function assertNoVendorLeaks(targetDir, options = {}) {
  const result = auditVendorLeaks(targetDir, options);
  if (result.findings.length > 0) {
    throw new VendorLeakAuditError(formatVendorLeakFindings(result.findings), result.findings);
  }
  return result;
}
