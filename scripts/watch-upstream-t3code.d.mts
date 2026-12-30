export declare const SYNC_LABEL: string;
export declare const SYNC_TITLE_PREFIX: string;

export interface ParsedRepoSlug {
  readonly owner: string;
  readonly repo: string;
  readonly slug: string;
  readonly url: string;
}

export interface PinnedUpstream extends ParsedRepoSlug {
  readonly release: string | null;
  readonly commit: string;
}

export interface OverlayTarget {
  readonly tier: "workspace" | "tier1" | "tier2";
  readonly file: string;
  readonly description: string;
}

export interface OverlayOverlap {
  readonly file: string;
  readonly status: string;
  readonly rules: readonly { readonly tier: string; readonly description: string }[];
}

export interface WatchUpstreamOptions {
  readonly manifestPath?: string;
  readonly targetRepo?: string;
  readonly token?: string;
  readonly fetchImpl?: typeof globalThis.fetch;
  readonly log?: (message: string) => void;
}

export interface WatchUpstreamResult {
  readonly action: "noop" | "unchanged" | "created" | "updated";
  readonly pinnedSha: string;
  readonly headSha: string;
  readonly releaseTag: string;
  readonly issueNumber: number | null;
  readonly overlaps: readonly OverlayOverlap[];
}

export declare function shortSha(sha: string): string;
export declare function isStableReleaseTag(tag: string): boolean;
export declare function parseRepoSlug(raw: string): ParsedRepoSlug;
export declare function readPinnedUpstream(manifestPath: string): PinnedUpstream;
export declare function getVendorOverlayTargets(): OverlayTarget[];
export declare function findOverlayOverlaps(
  changedFiles: readonly (
    | string
    | { readonly filename?: string; readonly previous_filename?: string; readonly status?: string }
  )[],
  overlayTargets?: readonly OverlayTarget[],
): OverlayOverlap[];
export declare function buildSyncMarker(upstreamSlug: string): string;
export declare function extractSyncMetadata(body: string): {
  readonly pinnedSha: string | null;
  readonly headSha: string | null;
  readonly releaseTag: string | null;
};
export declare function findExistingSyncIssue(
  openIssues: readonly Record<string, unknown>[],
  upstreamSlug: string,
): Record<string, unknown> | null;
export declare function buildIssueTitle(params: {
  readonly upstreamSlug: string;
  readonly releaseTag?: string | null;
  readonly headSha: string;
  readonly aheadBy: number | null;
}): string;
export declare function buildIssueBody(params: {
  readonly upstream: ParsedRepoSlug & { readonly release?: string | null };
  readonly pinnedSha: string;
  readonly pinnedRelease?: string | null;
  readonly releaseTag?: string | null;
  readonly releaseUrl?: string | null;
  readonly headSha: string;
  readonly compare: Record<string, unknown>;
  readonly overlaps: readonly OverlayOverlap[];
}): string;
export declare function buildUpdateComment(params: {
  readonly upstream: ParsedRepoSlug & { readonly release?: string | null };
  readonly previousReleaseTag?: string | null;
  readonly releaseTag?: string | null;
  readonly previousHeadSha: string | null;
  readonly headSha: string;
  readonly aheadBy: number | null;
}): string;
export declare function runWatchUpstream(
  options?: WatchUpstreamOptions,
): Promise<WatchUpstreamResult>;
