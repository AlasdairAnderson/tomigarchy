import * as NodeChildProcess from "node:child_process";
import * as NodeFS from "node:fs";
import * as NodeOS from "node:os";
import * as NodePath from "node:path";
import { afterEach, describe, expect, it } from "vite-plus/test";

import {
  SYNC_LABEL,
  SYNC_TITLE_PREFIX,
  buildIssueBody,
  buildSyncMarker,
  findOverlayOverlaps,
  runWatchUpstream,
} from "../../scripts/watch-upstream-t3code.mjs";

const REPO_ROOT = NodePath.resolve(import.meta.dirname, "../..");
const WORKFLOW_PATH = NodePath.join(REPO_ROOT, ".github", "workflows", "watch-upstream-t3code.yml");
const WATCH_SCRIPT = NodePath.join(REPO_ROOT, "scripts", "watch-upstream-t3code.mjs");

const tempDirs: string[] = [];

function makeManifest(commit: string, extra: Record<string, unknown> = {}): string {
  const dir = NodeFS.mkdtempSync(NodePath.join(NodeOS.tmpdir(), "tomigarchy-watch-upstream-"));
  tempDirs.push(dir);
  const manifestPath = NodePath.join(dir, "UPSTREAM.json");
  NodeFS.writeFileSync(
    manifestPath,
    JSON.stringify(
      {
        repository: "https://github.com/pingdotgg/t3code",
        commit,
        ...extra,
      },
      null,
      2,
    ),
    "utf8",
  );
  return manifestPath;
}

interface RecordedRequest {
  method: string;
  url: string;
  body: unknown;
}

function createMockFetch(
  handler: (req: RecordedRequest) => { status?: number; body?: unknown },
): {
  fetchImpl: typeof globalThis.fetch;
  requests: RecordedRequest[];
} {
  const requests: RecordedRequest[] = [];
  const fetchImpl = (async (input: string | URL | Request, init?: RequestInit) => {
    const url = typeof input === "string" ? input : input instanceof URL ? input.href : input.url;
    const method = (init?.method ?? "GET").toUpperCase();
    const rawBody = typeof init?.body === "string" ? init.body : undefined;
    const parsedBody = rawBody ? JSON.parse(rawBody) : undefined;
    const rec: RecordedRequest = { method, url, body: parsedBody };
    requests.push(rec);

    const res = handler(rec);
    const status = res.status ?? 200;
    const text = res.body === undefined ? "" : JSON.stringify(res.body);
    return new Response(text, {
      status,
      headers: { "Content-Type": "application/json" },
    });
  }) as typeof globalThis.fetch;

  return { fetchImpl, requests };
}

afterEach(() => {
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop()!;
    NodeFS.rmSync(dir, { recursive: true, force: true });
  }
});

describe("Upstream watcher (scripts/watch-upstream-t3code.mjs)", () => {
  it("ships a GitHub Actions workflow with schedule, workflow_dispatch, and minimal permissions", () => {
    expect(NodeFS.existsSync(WORKFLOW_PATH)).toBe(true);
    const workflow = NodeFS.readFileSync(WORKFLOW_PATH, "utf8");
    expect(workflow).toContain("schedule:");
    expect(workflow).toContain("cron:");
    expect(workflow).toContain("workflow_dispatch:");
    expect(workflow).toMatch(/permissions:\s*\n\s+contents:\s*read\s*\n\s+issues:\s*write/);
    expect(workflow).toContain("node scripts/watch-upstream-t3code.mjs");
  });

  it("exits cleanly as a no-op when UPSTREAM.json already matches latest upstream stable release", async () => {
    const pinnedSha = "1b1564225e3c7482aa0bfe4ffd46ff75eadbc38f";
    const manifestPath = makeManifest(pinnedSha, { release: "v0.1.18" });

    const { fetchImpl, requests } = createMockFetch((req) => {
      if (req.url.endsWith("/repos/pingdotgg/t3code/releases/latest")) {
        return {
          body: {
            tag_name: "v0.1.18",
            html_url: "https://github.com/pingdotgg/t3code/releases/tag/v0.1.18",
          },
        };
      }
      if (req.url.endsWith("/repos/pingdotgg/t3code/commits/v0.1.18")) {
        return {
          body: {
            sha: pinnedSha,
            html_url: `https://github.com/pingdotgg/t3code/commit/${pinnedSha}`,
          },
        };
      }
      throw new Error(`Unexpected request: ${req.method} ${req.url}`);
    });

    const result = await runWatchUpstream({
      manifestPath,
      targetRepo: "AlasdairAnderson/tomigarchy",
      token: "test-token",
      fetchImpl,
      log: () => {},
    });

    expect(result.action).toBe("noop");
    expect(result.pinnedSha).toBe(pinnedSha);
    expect(result.headSha).toBe(pinnedSha);
    expect(result.releaseTag).toBe("v0.1.18");
    expect(result.issueNumber).toBeNull();
    expect(requests).toHaveLength(2);
  });

  it("creates a sync issue with release tag, SHAs, compare URL, commits, overlay overlaps, runbook, and no bare @mentions", async () => {
    const pinnedSha = "1b1564225e3c7482aa0bfe4ffd46ff75eadbc38f";
    const headSha = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    const manifestPath = makeManifest(pinnedSha, { release: "v0.1.17" });

    const { fetchImpl, requests } = createMockFetch((req) => {
      if (req.method === "GET" && req.url.endsWith("/repos/pingdotgg/t3code/releases/latest")) {
        return {
          body: {
            tag_name: "v0.1.18",
            html_url: "https://github.com/pingdotgg/t3code/releases/tag/v0.1.18",
          },
        };
      }
      if (req.method === "GET" && req.url.endsWith("/repos/pingdotgg/t3code/commits/v0.1.18")) {
        return { body: { sha: headSha } };
      }
      if (
        req.method === "GET" &&
        req.url.endsWith(`/repos/pingdotgg/t3code/compare/${pinnedSha}...${headSha}`)
      ) {
        return {
          body: {
            status: "ahead",
            ahead_by: 2,
            behind_by: 0,
            total_commits: 2,
            html_url: `https://github.com/pingdotgg/t3code/compare/${pinnedSha}...${headSha}`,
            commits: [
              {
                sha: "1111111111111111111111111111111111111111",
                html_url:
                  "https://github.com/pingdotgg/t3code/commit/1111111111111111111111111111111111111111",
                commit: { message: "feat(server): refine provider status\n\ndetails" },
                author: { login: "alice" },
              },
              {
                sha: headSha,
                html_url: `https://github.com/pingdotgg/t3code/commit/${headSha}`,
                commit: { message: "fix(config): adjust state directory handling" },
                author: { login: "bob" },
              },
            ],
            files: [
              { filename: "apps/server/src/config.ts", status: "modified" },
              { filename: "pnpm-workspace.yaml", status: "modified" },
              { filename: "apps/web/src/App.tsx", status: "modified" },
            ],
          },
        };
      }
      if (
        req.method === "GET" &&
        req.url.includes("/repos/AlasdairAnderson/tomigarchy/issues?state=open")
      ) {
        return { body: [] };
      }
      if (req.method === "POST" && req.url.endsWith("/repos/AlasdairAnderson/tomigarchy/labels")) {
        return { status: 201, body: { name: SYNC_LABEL } };
      }
      if (req.method === "POST" && req.url.endsWith("/repos/AlasdairAnderson/tomigarchy/issues")) {
        return { status: 201, body: { number: 201 } };
      }
      throw new Error(`Unexpected request: ${req.method} ${req.url}`);
    });

    const result = await runWatchUpstream({
      manifestPath,
      targetRepo: "AlasdairAnderson/tomigarchy",
      token: "test-token",
      fetchImpl,
      log: () => {},
    });

    expect(result.action).toBe("created");
    expect(result.issueNumber).toBe(201);
    expect(result.overlaps.map((o) => o.file)).toEqual([
      "apps/server/src/config.ts",
      "pnpm-workspace.yaml",
    ]);

    const createReq = requests.find(
      (r) => r.method === "POST" && r.url.endsWith("/repos/AlasdairAnderson/tomigarchy/issues"),
    );
    expect(createReq).toBeDefined();
    const payload = createReq!.body as { title: string; body: string; labels: string[] };
    expect(payload.title).toContain(SYNC_TITLE_PREFIX);
    expect(payload.title).toContain("v0.1.18");
    expect(payload.title).toContain("aaaaaaa");
    expect(payload.labels).toEqual([SYNC_LABEL]);
    expect(payload.body).toContain(pinnedSha);
    expect(payload.body).toContain(headSha);
    expect(payload.body).toContain("v0.1.18");
    expect(payload.body).toContain(
      `https://github.com/pingdotgg/t3code/compare/${pinnedSha}...${headSha}`,
    );
    expect(payload.body).toContain("feat(server): refine provider status");
    expect(payload.body).toContain("fix(config): adjust state directory handling");
    expect(payload.body).toContain("(`alice`)");
    expect(payload.body).not.toContain("@alice");
    expect(payload.body).not.toContain("@bob");
    expect(payload.body).toContain("`apps/server/src/config.ts`");
    expect(payload.body).toContain("`pnpm-workspace.yaml`");
    expect(payload.body).not.toContain("apps/web/src/App.tsx");
    expect(payload.body).toContain("npm run sync:vendor");
    expect(payload.body).toContain("npm run typecheck");
    expect(payload.body).toContain("npm test");
    expect(payload.body).toContain("npm run test:e2e");
    expect(payload.body).toContain("Verification Sandbox");
    expect(payload.body).toContain(buildSyncMarker("pingdotgg/t3code"));
  });

  it("deduplicates as unchanged when an open sync issue already tracks the same pinned and head SHAs", async () => {
    const pinnedSha = "1b1564225e3c7482aa0bfe4ffd46ff75eadbc38f";
    const headSha = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
    const manifestPath = makeManifest(pinnedSha);

    const existingBody = [
      "Existing sync issue body",
      buildSyncMarker("pingdotgg/t3code"),
      `<!-- tomigarchy-upstream-sync-pinned:${pinnedSha} -->`,
      `<!-- tomigarchy-upstream-sync-head:${headSha} -->`,
      "<!-- tomigarchy-upstream-sync-release:v0.1.18 -->",
    ].join("\n");

    const { fetchImpl, requests } = createMockFetch((req) => {
      if (req.method === "GET" && req.url.endsWith("/repos/pingdotgg/t3code/releases/latest")) {
        return { body: { tag_name: "v0.1.18" } };
      }
      if (req.method === "GET" && req.url.endsWith("/repos/pingdotgg/t3code/commits/v0.1.18")) {
        return { body: { sha: headSha } };
      }
      if (req.method === "GET" && req.url.includes("/compare/")) {
        return {
          body: {
            status: "ahead",
            ahead_by: 1,
            behind_by: 0,
            total_commits: 1,
            html_url: `https://github.com/pingdotgg/t3code/compare/${pinnedSha}...${headSha}`,
            commits: [],
            files: [],
          },
        };
      }
      if (
        req.method === "GET" &&
        req.url.includes("/repos/AlasdairAnderson/tomigarchy/issues?state=open")
      ) {
        return {
          body: [
            {
              number: 150,
              title: `${SYNC_TITLE_PREFIX} Update vendor/t3code to pingdotgg/t3code@bbbbbbb`,
              body: existingBody,
              labels: [{ name: SYNC_LABEL }],
            },
          ],
        };
      }
      throw new Error(`Unexpected write or extra request: ${req.method} ${req.url}`);
    });

    const result = await runWatchUpstream({
      manifestPath,
      targetRepo: "AlasdairAnderson/tomigarchy",
      token: "test-token",
      fetchImpl,
      log: () => {},
    });

    expect(result.action).toBe("unchanged");
    expect(result.issueNumber).toBe(150);
    expect(requests.some((r) => r.method !== "GET")).toBe(false);
  });

  it("updates the existing open sync issue and adds a concise comment when upstream moves further ahead", async () => {
    const pinnedSha = "1b1564225e3c7482aa0bfe4ffd46ff75eadbc38f";
    const oldHeadSha = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
    const newHeadSha = "cccccccccccccccccccccccccccccccccccccccc";
    const manifestPath = makeManifest(pinnedSha);

    const existingBody = [
      "Older sync issue body",
      buildSyncMarker("pingdotgg/t3code"),
      `<!-- tomigarchy-upstream-sync-pinned:${pinnedSha} -->`,
      `<!-- tomigarchy-upstream-sync-head:${oldHeadSha} -->`,
      "<!-- tomigarchy-upstream-sync-release:v0.1.18 -->",
    ].join("\n");

    const { fetchImpl, requests } = createMockFetch((req) => {
      if (req.method === "GET" && req.url.endsWith("/repos/pingdotgg/t3code/releases/latest")) {
        return { body: { tag_name: "v0.1.19" } };
      }
      if (req.method === "GET" && req.url.endsWith("/repos/pingdotgg/t3code/commits/v0.1.19")) {
        return { body: { sha: newHeadSha } };
      }
      if (req.method === "GET" && req.url.includes("/compare/")) {
        return {
          body: {
            status: "ahead",
            ahead_by: 4,
            behind_by: 0,
            total_commits: 4,
            html_url: `https://github.com/pingdotgg/t3code/compare/${pinnedSha}...${newHeadSha}`,
            commits: [
              {
                sha: newHeadSha,
                commit: { message: "feat: newer upstream change" },
                author: { login: "carol" },
              },
            ],
            files: [],
          },
        };
      }
      if (
        req.method === "GET" &&
        req.url.includes("/repos/AlasdairAnderson/tomigarchy/issues?state=open")
      ) {
        return {
          body: [
            {
              number: 150,
              title: `${SYNC_TITLE_PREFIX} Update vendor/t3code to pingdotgg/t3code@bbbbbbb`,
              body: existingBody,
              labels: [{ name: SYNC_LABEL }],
            },
          ],
        };
      }
      if (
        req.method === "PATCH" &&
        req.url.endsWith("/repos/AlasdairAnderson/tomigarchy/issues/150")
      ) {
        return { status: 200, body: { number: 150 } };
      }
      if (
        req.method === "POST" &&
        req.url.endsWith("/repos/AlasdairAnderson/tomigarchy/issues/150/comments")
      ) {
        return { status: 201, body: { id: 999 } };
      }
      throw new Error(`Unexpected request: ${req.method} ${req.url}`);
    });

    const result = await runWatchUpstream({
      manifestPath,
      targetRepo: "AlasdairAnderson/tomigarchy",
      token: "test-token",
      fetchImpl,
      log: () => {},
    });

    expect(result.action).toBe("updated");
    expect(result.issueNumber).toBe(150);

    // Must not create a second issue
    expect(
      requests.filter(
        (r) => r.method === "POST" && r.url.endsWith("/repos/AlasdairAnderson/tomigarchy/issues"),
      ),
    ).toHaveLength(0);

    const patchReq = requests.find(
      (r) =>
        r.method === "PATCH" && r.url.endsWith("/repos/AlasdairAnderson/tomigarchy/issues/150"),
    );
    expect(patchReq).toBeDefined();
    const patchBody = patchReq!.body as { title: string; body: string };
    expect(patchBody.title).toContain("ccccccc");
    expect(patchBody.body).toContain(`<!-- tomigarchy-upstream-sync-head:${newHeadSha} -->`);

    const commentReq = requests.find(
      (r) =>
        r.method === "POST" &&
        r.url.endsWith("/repos/AlasdairAnderson/tomigarchy/issues/150/comments"),
    );
    expect(commentReq).toBeDefined();
    const commentPayload = commentReq!.body as { body: string };
    expect(commentPayload.body).toContain("bbbbbbb");
    expect(commentPayload.body).toContain("ccccccc");
    expect(commentPayload.body).toContain(`${oldHeadSha}...${newHeadSha}`);
  });

  it("refreshes the issue body without posting a misleading HEAD-moved comment when only pinnedSha changed", async () => {
    const oldPinnedSha = "1111111111111111111111111111111111111111";
    const newPinnedSha = "2222222222222222222222222222222222222222";
    const headSha = "cccccccccccccccccccccccccccccccccccccccc";
    const manifestPath = makeManifest(newPinnedSha);

    const existingBody = [
      "Older sync issue body",
      buildSyncMarker("pingdotgg/t3code"),
      `<!-- tomigarchy-upstream-sync-pinned:${oldPinnedSha} -->`,
      `<!-- tomigarchy-upstream-sync-head:${headSha} -->`,
      "<!-- tomigarchy-upstream-sync-release:v0.1.19 -->",
    ].join("\n");

    const { fetchImpl, requests } = createMockFetch((req) => {
      if (req.method === "GET" && req.url.endsWith("/repos/pingdotgg/t3code/releases/latest")) {
        return { body: { tag_name: "v0.1.19" } };
      }
      if (req.method === "GET" && req.url.endsWith("/repos/pingdotgg/t3code/commits/v0.1.19")) {
        return { body: { sha: headSha } };
      }
      if (req.method === "GET" && req.url.includes("/compare/")) {
        return {
          body: {
            status: "ahead",
            ahead_by: 1,
            behind_by: 0,
            total_commits: 1,
            html_url: `https://github.com/pingdotgg/t3code/compare/${newPinnedSha}...${headSha}`,
            commits: [],
            files: [],
          },
        };
      }
      if (
        req.method === "GET" &&
        req.url.includes("/repos/AlasdairAnderson/tomigarchy/issues?state=open")
      ) {
        return {
          body: [
            {
              number: 151,
              title: `${SYNC_TITLE_PREFIX} Update vendor/t3code to pingdotgg/t3code@ccccccc`,
              body: existingBody,
              labels: [{ name: SYNC_LABEL }],
            },
          ],
        };
      }
      if (
        req.method === "PATCH" &&
        req.url.endsWith("/repos/AlasdairAnderson/tomigarchy/issues/151")
      ) {
        return { status: 200, body: { number: 151 } };
      }
      throw new Error(`Unexpected request: ${req.method} ${req.url}`);
    });

    const result = await runWatchUpstream({
      manifestPath,
      targetRepo: "AlasdairAnderson/tomigarchy",
      token: "test-token",
      fetchImpl,
      log: () => {},
    });

    expect(result.action).toBe("updated");
    expect(result.issueNumber).toBe(151);
    expect(requests.some((r) => r.url.endsWith("/comments"))).toBe(false);
  });

  it("accurately describes commit truncation when GitHub compare API caps at 250 commits", () => {
    const commits = Array.from({ length: 40 }, (_, idx) => ({
      sha: String(idx + 1).padStart(40, "0"),
      commit: { message: `commit ${idx + 1}` },
      author: { login: "dev" },
    }));

    const body = buildIssueBody({
      upstream: {
        owner: "pingdotgg",
        repo: "t3code",
        slug: "pingdotgg/t3code",
        url: "https://github.com/pingdotgg/t3code",
        release: "v0.1.17",
      },
      pinnedSha: "1b1564225e3c7482aa0bfe4ffd46ff75eadbc38f",
      releaseTag: "v0.1.18",
      headSha: "eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee",
      compare: {
        status: "ahead",
        aheadBy: 310,
        behindBy: 0,
        totalCommits: 310,
        htmlUrl:
          "https://github.com/pingdotgg/t3code/compare/1b1564225e3c7482aa0bfe4ffd46ff75eadbc38f...eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee",
        commits,
        files: [],
        filesTruncated: false,
      },
      overlaps: [],
    });

    expect(body).toContain("GitHub's compare API returned the first 40 of 310 commits; showing the first 30 below.");
    expect(body).not.toContain("Showing the most recent 30 of 310 commits");
    expect(body).toContain("commit 1");
    expect(body).not.toContain("commit 40");
  });

  it("formats CLI argument errors cleanly without dumping an uncaught stack trace", () => {
    const res = NodeChildProcess.spawnSync(process.execPath, [WATCH_SCRIPT, "--unknown-flag"], {
      encoding: "utf8",
    });
    expect(res.status).toBe(1);
    expect(res.stderr).toContain("[watch-upstream] ERROR: Unknown argument: --unknown-flag");
    expect(res.stderr).not.toContain("at parseCliArgs");
  });

  it("exits cleanly as a no-op when upstream is behind the pinned commit", async () => {
    const pinnedSha = "1b1564225e3c7482aa0bfe4ffd46ff75eadbc38f";
    const headSha = "9999999999999999999999999999999999999999";
    const manifestPath = makeManifest(pinnedSha);

    const { fetchImpl, requests } = createMockFetch((req) => {
      if (req.method === "GET" && req.url.endsWith("/repos/pingdotgg/t3code/releases/latest")) {
        return { body: { tag_name: "v0.1.18" } };
      }
      if (req.method === "GET" && req.url.endsWith("/repos/pingdotgg/t3code/commits/v0.1.18")) {
        return { body: { sha: headSha } };
      }
      if (req.method === "GET" && req.url.includes("/compare/")) {
        return {
          body: {
            status: "behind",
            ahead_by: 0,
            behind_by: 2,
            total_commits: 0,
            html_url: `https://github.com/pingdotgg/t3code/compare/${pinnedSha}...${headSha}`,
            commits: [],
            files: [],
          },
        };
      }
      throw new Error(`Unexpected request when upstream is behind: ${req.method} ${req.url}`);
    });

    const result = await runWatchUpstream({
      manifestPath,
      targetRepo: "AlasdairAnderson/tomigarchy",
      token: "test-token",
      fetchImpl,
      log: () => {},
    });

    expect(result.action).toBe("noop");
    expect(result.issueNumber).toBeNull();
    expect(requests.every((r) => r.method === "GET")).toBe(true);
  });

  it("detects overlaps against structural, text, and renamed vendor overlay targets", () => {
    const overlaps = findOverlayOverlaps([
      { filename: "package.json", status: "modified" },
      { filename: "apps/server/src/provider/CodexProvider.ts", status: "modified" },
      {
        filename: "apps/server/src/config-v2.ts",
        previous_filename: "apps/server/src/config.ts",
        status: "renamed",
      },
      { filename: "apps/server/src/unrelated.ts", status: "added" },
    ]);

    expect(overlaps.map((o) => o.file)).toEqual([
      "apps/server/src/config.ts",
      "apps/server/src/provider/CodexProvider.ts",
      "package.json",
    ]);
    expect(overlaps[0]?.status).toBe("renamed to apps/server/src/config-v2.ts");
    expect(overlaps[1]?.rules[0]?.tier).toBe("tier1");
    expect(overlaps[2]?.rules[0]?.tier).toBe("workspace");
  });
});
