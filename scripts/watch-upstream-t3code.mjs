#!/usr/bin/env node
/**
 * Upstream watcher for vendor/t3code (Issue #143 / ADR-0009).
 *
 * Compares the pinned commit in vendor/t3code/UPSTREAM.json against upstream
 * pingdotgg/t3code `main` HEAD via the GitHub REST API and opens (or updates)
 * a single deduplicated GitHub issue when upstream has moved ahead.
 *
 * Zero external dependencies: uses built-in Node fetch + fs + path.
 */
import * as fs from "node:fs";
import * as path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

import {
  STRUCTURAL_OVERLAY_TARGETS,
  TEXT_OVERLAY_RULES,
  UPSTREAM_REPO_URL,
} from "./vendor-overlay/t3code-overlay.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const DEFAULT_REPO_ROOT = path.resolve(__dirname, "..");

export const SYNC_LABEL = "upstream-sync";
export const SYNC_TITLE_PREFIX = "[upstream-sync]";
const MAX_DISPLAYED_COMMITS = 30;
const GITHUB_API_BASE = "https://api.github.com";

export function shortSha(sha) {
  return String(sha ?? "").slice(0, 7);
}

export function parseRepoSlug(raw) {
  const trimmed = String(raw ?? "").trim();
  if (!trimmed) {
    throw new Error("Repository identifier must not be empty.");
  }

  const withoutGit = trimmed.replace(/\.git$/i, "").replace(/\/+$/, "");
  const httpsMatch = withoutGit.match(/^https?:\/\/github\.com\/([^/]+)\/([^/]+)$/i);
  if (httpsMatch) {
    const [, owner, repo] = httpsMatch;
    return { owner, repo, slug: `${owner}/${repo}`, url: `https://github.com/${owner}/${repo}` };
  }

  const slugMatch = withoutGit.match(/^([^/\s]+)\/([^/\s]+)$/);
  if (slugMatch) {
    const [, owner, repo] = slugMatch;
    return { owner, repo, slug: `${owner}/${repo}`, url: `https://github.com/${owner}/${repo}` };
  }

  throw new Error(`Unsupported GitHub repository reference: ${raw}`);
}

export function readPinnedUpstream(manifestPath) {
  if (!fs.existsSync(manifestPath)) {
    throw new Error(`Upstream manifest not found: ${manifestPath}`);
  }
  const manifest = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
  const commit = typeof manifest.commit === "string" ? manifest.commit.trim() : "";
  if (!commit) {
    throw new Error(`Missing or invalid "commit" in ${manifestPath}`);
  }
  const repository =
    typeof manifest.repository === "string" && manifest.repository.trim().length > 0
      ? manifest.repository.trim()
      : UPSTREAM_REPO_URL;
  // Issue #143: read optional branch from UPSTREAM.json, defaulting to ADR-0009's "main".
  const branch =
    typeof manifest.branch === "string" && manifest.branch.trim().length > 0
      ? manifest.branch.trim()
      : "main";
  const parsed = parseRepoSlug(repository);

  return {
    ...parsed,
    branch,
    commit,
  };
}

export function getVendorOverlayTargets() {
  const targets = [...STRUCTURAL_OVERLAY_TARGETS];
  for (const rule of TEXT_OVERLAY_RULES) {
    targets.push({
      tier: rule.tier,
      file: rule.file,
      description: rule.description,
    });
  }
  return targets;
}

export function findOverlayOverlaps(changedFiles, overlayTargets = getVendorOverlayTargets()) {
  const targetsByFile = new Map();
  for (const target of overlayTargets) {
    const existing = targetsByFile.get(target.file) ?? [];
    existing.push(target);
    targetsByFile.set(target.file, existing);
  }

  const overlaps = [];
  const seenFiles = new Set();
  for (const fileEntry of changedFiles ?? []) {
    const candidates =
      typeof fileEntry === "string"
        ? [{ path: fileEntry, status: "modified" }]
        : [
            ...(fileEntry?.filename
              ? [{ path: fileEntry.filename, status: fileEntry.status ?? "modified" }]
              : []),
            ...(fileEntry?.previous_filename
              ? [
                  {
                    path: fileEntry.previous_filename,
                    status: fileEntry.filename
                      ? `renamed to ${fileEntry.filename}`
                      : fileEntry.status ?? "renamed",
                  },
                ]
              : []),
          ];

    for (const candidate of candidates) {
      if (!candidate.path || seenFiles.has(candidate.path)) continue;
      const matchedTargets = targetsByFile.get(candidate.path);
      if (!matchedTargets) continue;
      seenFiles.add(candidate.path);
      overlaps.push({
        file: candidate.path,
        status: candidate.status,
        rules: matchedTargets.map((t) => ({ tier: t.tier, description: t.description })),
      });
    }
  }

  return overlaps.sort((a, b) => a.file.localeCompare(b.file));
}

export function buildSyncMarker(upstreamSlug) {
  return `<!-- tomigarchy-upstream-sync:${upstreamSlug} -->`;
}

export function extractSyncMetadata(body) {
  const text = String(body ?? "");
  const pinnedMatch = text.match(/<!--\s*tomigarchy-upstream-sync-pinned:([0-9a-f]{7,40})\s*-->/i);
  const headMatch = text.match(/<!--\s*tomigarchy-upstream-sync-head:([0-9a-f]{7,40})\s*-->/i);
  return {
    pinnedSha: pinnedMatch ? pinnedMatch[1] : null,
    headSha: headMatch ? headMatch[1] : null,
  };
}

export function findExistingSyncIssue(openIssues, upstreamSlug) {
  const marker = buildSyncMarker(upstreamSlug);
  const matching = (openIssues ?? [])
    .filter((issue) => !issue.pull_request)
    .filter((issue) => {
      const body = String(issue.body ?? "");
      const title = String(issue.title ?? "");
      const labels = Array.isArray(issue.labels)
        ? issue.labels.map((l) => (typeof l === "string" ? l : l?.name ?? ""))
        : [];
      return (
        body.includes(marker) ||
        title.startsWith(SYNC_TITLE_PREFIX) ||
        labels.includes(SYNC_LABEL)
      );
    })
    .sort((a, b) => a.number - b.number);

  return matching[0] ?? null;
}

export function buildIssueTitle({ upstreamSlug, headSha, aheadBy }) {
  const countSuffix =
    typeof aheadBy === "number" && aheadBy > 0
      ? ` (${aheadBy} commit${aheadBy === 1 ? "" : "s"} ahead)`
      : "";
  return `${SYNC_TITLE_PREFIX} Update vendor/t3code to ${upstreamSlug}@${shortSha(headSha)}${countSuffix}`;
}

function formatCommitLine(upstreamUrl, commit) {
  const sha = commit.sha ?? "";
  const short = shortSha(sha);
  const rawMessage = commit.commit?.message ?? commit.message ?? "";
  const subject = rawMessage.split(/\r?\n/, 1)[0].trim() || "(no subject)";
  // Avoid bare @login mentions so automated issues never ping upstream contributors.
  const author = commit.author?.login
    ? `\`${commit.author.login}\``
    : commit.commit?.author?.name ?? "unknown";
  const commitUrl = commit.html_url ?? `${upstreamUrl}/commit/${sha}`;
  return `- [\`${short}\`](${commitUrl}) ${subject} (${author})`;
}

export function buildIssueBody({ upstream, pinnedSha, headSha, compare, overlaps }) {
  const compareUrl =
    compare?.htmlUrl ?? `${upstream.url}/compare/${pinnedSha}...${headSha}`;
  const pinnedUrl = `${upstream.url}/commit/${pinnedSha}`;
  const headUrl = `${upstream.url}/commit/${headSha}`;

  const introAction =
    compare?.status === "diverged"
      ? "has diverged from"
      : compare?.compareUnavailableReason
        ? "differs from"
        : "has moved ahead of";

  const lines = [
    `Upstream [\`${upstream.slug}\`](${upstream.url}) (\`${upstream.branch}\`) ${introAction} the commit pinned in \`vendor/t3code/UPSTREAM.json\`.`,
    "",
    "## Upstream Delta",
    "",
    "| Field | Value |",
    "| --- | --- |",
    `| **Upstream repository** | [\`${upstream.slug}\`](${upstream.url}) (\`${upstream.branch}\`) |`,
    `| **Pinned SHA** (\`vendor/t3code/UPSTREAM.json\`) | [\`${pinnedSha}\`](${pinnedUrl}) |`,
    `| **Upstream \`${upstream.branch}\` \`HEAD\`** | [\`${headSha}\`](${headUrl}) |`,
  ];

  if (typeof compare?.aheadBy === "number") {
    const behindNote =
      typeof compare.behindBy === "number" && compare.behindBy > 0
        ? ` (and ${compare.behindBy} behind)`
        : "";
    lines.push(
      `| **Status** | \`${compare.status}\` — ${compare.aheadBy} commit${compare.aheadBy === 1 ? "" : "s"} ahead${behindNote} |`,
    );
  } else if (compare?.compareUnavailableReason) {
    lines.push(`| **Status** | Compare API unavailable (${compare.compareUnavailableReason}) |`);
  }

  lines.push(`| **Compare** | [\`${shortSha(pinnedSha)}...${shortSha(headSha)}\`](${compareUrl}) |`);
  lines.push("");

  // Overlay overlap section
  lines.push("## Vendor Overlay Overlap Check");
  lines.push("");
  if (compare?.compareUnavailableReason) {
    lines.push(
      `_Skipped automatic overlay overlap check because the GitHub compare API was unavailable (${compare.compareUnavailableReason})._`,
    );
  } else if (overlaps.length > 0) {
    lines.push(
      `Upstream changed **${overlaps.length}** file${overlaps.length === 1 ? "" : "s"} targeted by \`scripts/vendor-overlay/t3code-overlay.mjs\` — expect potential overlay conflicts during \`npm run sync:vendor\`:`,
    );
    lines.push("");
    for (const overlap of overlaps) {
      const ruleSummary = overlap.rules
        .map((r) => `\`${r.tier}\`: ${r.description}`)
        .join("; ");
      lines.push(`- \`${overlap.file}\` (${overlap.status}) — ${ruleSummary}`);
    }
  } else {
    lines.push(
      "No changed files in the GitHub compare response overlap with `scripts/vendor-overlay/t3code-overlay.mjs` targets.",
    );
  }
  if (compare?.filesTruncated) {
    lines.push("");
    lines.push(
      "> Note: GitHub's compare API returns at most 300 changed files, so additional files beyond that limit were not inspected.",
    );
  }
  lines.push("");

  // Commit summary section
  lines.push("## Upstream Commits Since Pinned SHA");
  lines.push("");
  const commits = Array.isArray(compare?.commits) ? compare.commits : [];
  if (commits.length === 0) {
    lines.push(`See full diff on GitHub: [${shortSha(pinnedSha)}...${shortSha(headSha)}](${compareUrl})`);
  } else {
    const totalCommits =
      typeof compare?.totalCommits === "number" && compare.totalCommits > commits.length
        ? compare.totalCommits
        : commits.length;
    const compareCappedByApi = totalCommits > commits.length;
    const displayed = compareCappedByApi
      ? commits.slice(0, MAX_DISPLAYED_COMMITS)
      : commits.slice(-MAX_DISPLAYED_COMMITS);
    if (compareCappedByApi) {
      lines.push(
        `_GitHub's compare API returned the first ${commits.length} of ${totalCommits} commits; showing the first ${displayed.length} below. View all commits in the [full comparison](${compareUrl})._`,
      );
      lines.push("");
    } else if (totalCommits > displayed.length) {
      lines.push(
        `_Showing the most recent ${displayed.length} of ${totalCommits} commits. View all commits in the [full comparison](${compareUrl})._`,
      );
      lines.push("");
    }
    for (const commit of displayed) {
      lines.push(formatCommitLine(upstream.url, commit));
    }
  }
  lines.push("");

  // Runbook section
  lines.push("## Sync Runbook");
  lines.push("");
  lines.push("1. Refresh `vendor/t3code/` from upstream `main` `HEAD`:");
  lines.push("   ```bash");
  lines.push("   npm run sync:vendor");
  lines.push("   ```");
  lines.push(
    "2. Resolve any Vendor Overlay (`scripts/vendor-overlay/t3code-overlay.mjs`) conflicts or Companion (`companion/`) compatibility breaks.",
  );
  lines.push("3. Verify locally before opening a PR:");
  lines.push("   ```bash");
  lines.push("   npm run typecheck");
  lines.push("   TMPDIR=/tmp npm test");
  lines.push("   npm run test:e2e");
  lines.push("   ```");
  lines.push(
    "4. Run end-to-end / visual verification inside the **Verification Sandbox** (`docs/agents/verification.md`).",
  );
  lines.push("");
  lines.push(buildSyncMarker(upstream.slug));
  lines.push(`<!-- tomigarchy-upstream-sync-pinned:${pinnedSha} -->`);
  lines.push(`<!-- tomigarchy-upstream-sync-head:${headSha} -->`);
  lines.push("");

  return lines.join("\n");
}

export function buildUpdateComment({ upstream, previousHeadSha, headSha, aheadBy }) {
  const stepCompareUrl = previousHeadSha
    ? `${upstream.url}/compare/${previousHeadSha}...${headSha}`
    : `${upstream.url}/commit/${headSha}`;
  const headUrl = `${upstream.url}/commit/${headSha}`;
  const deltaText = previousHeadSha
    ? `Upstream \`${upstream.slug}\` (\`${upstream.branch}\`) moved from [\`${shortSha(previousHeadSha)}\`](${upstream.url}/commit/${previousHeadSha}) to [\`${shortSha(headSha)}\`](${headUrl}) ([diff](${stepCompareUrl})).`
    : `Upstream \`${upstream.slug}\` (\`${upstream.branch}\`) is now at [\`${shortSha(headSha)}\`](${headUrl}).`;
  const countText =
    typeof aheadBy === "number"
      ? ` Total distance from pinned \`vendor/t3code/UPSTREAM.json\`: **${aheadBy}** commit${aheadBy === 1 ? "" : "s"} ahead.`
      : "";
  return `${deltaText}${countText}\n\nThe issue description above has been updated with the latest comparison, commit list, and overlay overlap check.`;
}

async function githubRequest(fetchImpl, url, { method = "GET", token, body, allowStatuses = [] } = {}) {
  const headers = {
    Accept: "application/vnd.github+json",
    "X-GitHub-Api-Version": "2022-11-28",
    "User-Agent": "tomigarchy-upstream-watcher",
  };
  if (token) {
    headers.Authorization = `Bearer ${token}`;
  }
  if (body !== undefined) {
    headers["Content-Type"] = "application/json";
  }

  const response = await fetchImpl(url, {
    method,
    headers,
    ...(body !== undefined ? { body: JSON.stringify(body) } : {}),
  });

  const text = await response.text();
  let json = null;
  if (text) {
    try {
      json = JSON.parse(text);
    } catch {
      json = null;
    }
  }

  if (!response.ok && !allowStatuses.includes(response.status)) {
    const detail = json?.message ? `: ${json.message}` : text ? `: ${text.slice(0, 200)}` : "";
    throw new Error(`GitHub API ${method} ${url} failed (${response.status})${detail}`);
  }

  return { status: response.status, ok: response.ok, data: json };
}

async function fetchUpstreamHead({ upstream, fetchImpl, token }) {
  const url = `${GITHUB_API_BASE}/repos/${upstream.owner}/${upstream.repo}/commits/${encodeURIComponent(upstream.branch)}`;
  const { data } = await githubRequest(fetchImpl, url, { token });
  if (!data?.sha) {
    throw new Error(`GitHub API returned no commit SHA for ${upstream.slug}@${upstream.branch}`);
  }
  return {
    sha: data.sha,
    htmlUrl: data.html_url ?? `${upstream.url}/commit/${data.sha}`,
  };
}

async function fetchUpstreamCompare({ upstream, pinnedSha, headSha, fetchImpl, token }) {
  const fallbackUrl = `${upstream.url}/compare/${pinnedSha}...${headSha}`;
  const url = `${GITHUB_API_BASE}/repos/${upstream.owner}/${upstream.repo}/compare/${encodeURIComponent(pinnedSha)}...${encodeURIComponent(headSha)}`;
  const res = await githubRequest(fetchImpl, url, { token, allowStatuses: [404] });
  if (res.status === 404) {
    return {
      status: "unknown",
      aheadBy: null,
      behindBy: null,
      totalCommits: null,
      htmlUrl: fallbackUrl,
      commits: [],
      files: [],
      filesTruncated: false,
      compareUnavailableReason: "pinned commit not found in upstream history",
    };
  }

  const data = res.data ?? {};
  const files = Array.isArray(data.files) ? data.files : [];
  return {
    status: data.status ?? "ahead",
    aheadBy: typeof data.ahead_by === "number" ? data.ahead_by : null,
    behindBy: typeof data.behind_by === "number" ? data.behind_by : null,
    totalCommits: typeof data.total_commits === "number" ? data.total_commits : null,
    htmlUrl: data.html_url ?? fallbackUrl,
    commits: Array.isArray(data.commits) ? data.commits : [],
    files,
    filesTruncated: files.length >= 300,
    compareUnavailableReason: null,
  };
}

async function listOpenIssues({ target, fetchImpl, token }) {
  const issues = [];
  const maxPages = 10;
  for (let page = 1; page <= maxPages; page += 1) {
    const url = `${GITHUB_API_BASE}/repos/${target.owner}/${target.repo}/issues?state=open&per_page=100&page=${page}`;
    const { data } = await githubRequest(fetchImpl, url, { token });
    if (!Array.isArray(data) || data.length === 0) {
      break;
    }
    issues.push(...data);
    if (data.length < 100) {
      break;
    }
  }
  return issues;
}

async function ensureSyncLabel({ target, fetchImpl, token }) {
  const url = `${GITHUB_API_BASE}/repos/${target.owner}/${target.repo}/labels`;
  const res = await githubRequest(fetchImpl, url, {
    method: "POST",
    token,
    body: {
      name: SYNC_LABEL,
      color: "0E8A16",
      description: "Automated upstream vendor/t3code sync tracking",
    },
    allowStatuses: [422, 403, 404],
  });
  return res.ok || res.status === 422;
}

export async function runWatchUpstream({
  manifestPath = path.join(DEFAULT_REPO_ROOT, "vendor", "t3code", "UPSTREAM.json"),
  targetRepo = process.env.GITHUB_REPOSITORY ?? "",
  token = process.env.GITHUB_TOKEN ?? "",
  fetchImpl = globalThis.fetch,
  log = console.log,
} = {}) {
  const upstream = readPinnedUpstream(manifestPath);
  const pinnedSha = upstream.commit;

  log(`[watch-upstream] Pinned ${upstream.slug}@${upstream.branch}: ${pinnedSha}`);
  const head = await fetchUpstreamHead({ upstream, fetchImpl, token });
  log(`[watch-upstream] Upstream ${upstream.slug}@${upstream.branch} HEAD: ${head.sha}`);

  if (head.sha === pinnedSha) {
    log("[watch-upstream] Pinned commit matches upstream HEAD. No action needed.");
    return {
      action: "noop",
      pinnedSha,
      headSha: head.sha,
      issueNumber: null,
      overlaps: [],
    };
  }

  const compare = await fetchUpstreamCompare({
    upstream,
    pinnedSha,
    headSha: head.sha,
    fetchImpl,
    token,
  });

  if (compare.status === "identical" || compare.status === "behind") {
    log(
      `[watch-upstream] Upstream ${upstream.slug}@${upstream.branch} is ${compare.status} relative to pinned commit (${pinnedSha}). No action needed.`,
    );
    return {
      action: "noop",
      pinnedSha,
      headSha: head.sha,
      issueNumber: null,
      overlaps: [],
    };
  }

  const overlaps = findOverlayOverlaps(compare.files);

  log(
    `[watch-upstream] Upstream ${compare.status === "diverged" ? "diverged" : "moved ahead"} (${compare.aheadBy ?? "?"} commits, ${overlaps.length} overlay overlap(s)).`,
  );

  const title = buildIssueTitle({
    upstreamSlug: upstream.slug,
    headSha: head.sha,
    aheadBy: compare.aheadBy,
  });
  const body = buildIssueBody({
    upstream,
    pinnedSha,
    headSha: head.sha,
    compare,
    overlaps,
  });

  if (!targetRepo) {
    throw new Error("Missing target repository (set GITHUB_REPOSITORY or pass --target-repo).");
  }

  const target = parseRepoSlug(targetRepo);
  const openIssues = await listOpenIssues({ target, fetchImpl, token });
  const existingIssue = findExistingSyncIssue(openIssues, upstream.slug);

  if (existingIssue) {
    const prev = extractSyncMetadata(existingIssue.body);
    if (prev.headSha === head.sha && prev.pinnedSha === pinnedSha) {
      log(
        `[watch-upstream] Open sync issue #${existingIssue.number} already reflects ${shortSha(pinnedSha)}...${shortSha(head.sha)}. No update needed.`,
      );
      return {
        action: "unchanged",
        pinnedSha,
        headSha: head.sha,
        issueNumber: existingIssue.number,
        overlaps,
      };
    }

    if (!token) {
      throw new Error("Missing GITHUB_TOKEN required to update GitHub issues.");
    }

    await githubRequest(
      fetchImpl,
      `${GITHUB_API_BASE}/repos/${target.owner}/${target.repo}/issues/${existingIssue.number}`,
      {
        method: "PATCH",
        token,
        body: { title, body },
      },
    );

    if (prev.headSha !== head.sha) {
      const commentBody = buildUpdateComment({
        upstream,
        previousHeadSha: prev.headSha,
        headSha: head.sha,
        aheadBy: compare.aheadBy,
      });
      await githubRequest(
        fetchImpl,
        `${GITHUB_API_BASE}/repos/${target.owner}/${target.repo}/issues/${existingIssue.number}/comments`,
        {
          method: "POST",
          token,
          body: { body: commentBody },
        },
      );
    }

    log(`[watch-upstream] Updated existing sync issue #${existingIssue.number} for ${shortSha(head.sha)}.`);
    return {
      action: "updated",
      pinnedSha,
      headSha: head.sha,
      issueNumber: existingIssue.number,
      overlaps,
    };
  }

  if (!token) {
    throw new Error("Missing GITHUB_TOKEN required to create GitHub issues.");
  }

  const hasLabel = await ensureSyncLabel({ target, fetchImpl, token });
  const createPayload = {
    title,
    body,
    ...(hasLabel ? { labels: [SYNC_LABEL] } : {}),
  };

  const created = await githubRequest(
    fetchImpl,
    `${GITHUB_API_BASE}/repos/${target.owner}/${target.repo}/issues`,
    {
      method: "POST",
      token,
      body: createPayload,
    },
  );

  const issueNumber = created.data?.number ?? null;
  log(`[watch-upstream] Created sync issue #${issueNumber} in ${target.slug}.`);
  return {
    action: "created",
    pinnedSha,
    headSha: head.sha,
    issueNumber,
    overlaps,
  };
}

function parseCliArgs(argv) {
  const args = {
    manifestPath: path.join(DEFAULT_REPO_ROOT, "vendor", "t3code", "UPSTREAM.json"),
    targetRepo: process.env.GITHUB_REPOSITORY ?? "",
  };
  for (let i = 0; i < argv.length; i += 1) {
    const flag = argv[i];
    if (flag === "--manifest" && argv[i + 1]) {
      args.manifestPath = path.resolve(argv[++i]);
    } else if (flag === "--target-repo" && argv[i + 1]) {
      args.targetRepo = argv[++i];
    } else if (flag === "--help" || flag === "-h") {
      console.log(`Usage: node scripts/watch-upstream-t3code.mjs [options]

Options:
  --manifest <path>       Path to UPSTREAM.json (default: vendor/t3code/UPSTREAM.json)
  --target-repo <o/r>     Target GitHub repo for issues (default: $GITHUB_REPOSITORY)
  -h, --help              Show this help message
`);
      process.exit(0);
    } else {
      throw new Error(`Unknown argument: ${flag}`);
    }
  }
  return args;
}

async function main() {
  const cliArgs = parseCliArgs(process.argv.slice(2));
  await runWatchUpstream({
    manifestPath: cliArgs.manifestPath,
    targetRepo: cliArgs.targetRepo,
    token: process.env.GITHUB_TOKEN ?? "",
  });
}

const isMain =
  process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href;

if (isMain) {
  main().catch((error) => {
    console.error(
      `[watch-upstream] ERROR: ${error instanceof Error ? error.message : String(error)}`,
    );
    process.exit(1);
  });
}
