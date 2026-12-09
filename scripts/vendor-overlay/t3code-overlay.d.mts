export declare const UPSTREAM_REPO_URL: string;
export declare const HEADLESS_ROOT_ENTRIES: readonly string[];
export declare const HEADLESS_SCOPE: readonly string[];
export declare const EXCLUDED_PATHS: readonly string[];
export declare const TOMIGARCHY_OVERLAY_SUMMARY: readonly string[];

export interface OverlayReplacement {
  readonly find: string;
  readonly replace: string;
  readonly count?: number;
}

export interface StructuralOverlayTarget {
  readonly tier: "workspace" | "tier1" | "tier2";
  readonly file: string;
  readonly description: string;
}

export declare const STRUCTURAL_OVERLAY_TARGETS: readonly StructuralOverlayTarget[];

export interface TextOverlayRule {
  readonly tier: "workspace" | "tier1" | "tier2";
  readonly file: string;
  readonly description: string;
  readonly replacements: readonly OverlayReplacement[];
}

export declare const TEXT_OVERLAY_RULES: readonly TextOverlayRule[];

export declare class OverlayConflictError extends Error {}

export declare function applyVendorOverlay(targetDir: string): { readonly appliedCount: number };
