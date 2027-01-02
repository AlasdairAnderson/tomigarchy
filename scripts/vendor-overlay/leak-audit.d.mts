export type VendorLeakCategory = "xdg-path" | "branding" | "deep-link";

export interface VendorLeakPattern {
  readonly category: VendorLeakCategory;
  readonly label: string;
  readonly regex: RegExp;
}

export interface VendorLeakAllowlist {
  readonly "xdg-path": readonly string[];
  readonly branding: readonly string[];
  readonly "deep-link": readonly string[];
}

export interface VendorLeakFinding {
  readonly category: VendorLeakCategory;
  readonly file: string;
  readonly line: number;
  readonly match: string;
  readonly snippet: string;
}

export interface VendorLeakLineAllowlistEntry {
  readonly file: string;
  readonly category: VendorLeakCategory;
  readonly substring: string;
}

export interface VendorLeakAuditOptions {
  readonly allowlist?: Partial<VendorLeakAllowlist>;
  readonly lineAllowlist?: readonly VendorLeakLineAllowlistEntry[];
  readonly excludedFiles?: readonly string[];
  readonly excludedPrefixes?: readonly string[];
}

export interface VendorLeakAuditResult {
  readonly findings: readonly VendorLeakFinding[];
  readonly scannedFileCount: number;
}

export declare const LEAK_PATTERNS: readonly VendorLeakPattern[];
export declare const LEAK_AUDIT_EXCLUDED_FILES: readonly string[];
export declare const LEAK_AUDIT_EXCLUDED_PREFIXES: readonly string[];
export declare const LEAK_AUDIT_ALLOWLIST: VendorLeakAllowlist;
export declare const LEAK_AUDIT_LINE_ALLOWLIST: readonly VendorLeakLineAllowlistEntry[];

export declare class VendorLeakAuditError extends Error {
  readonly findings: readonly VendorLeakFinding[];
  constructor(message: string, findings?: readonly VendorLeakFinding[]);
}

export declare function auditVendorLeaks(
  targetDir: string,
  options?: VendorLeakAuditOptions,
): VendorLeakAuditResult;

export declare function formatVendorLeakFindings(findings: readonly VendorLeakFinding[]): string;

export declare function assertNoVendorLeaks(
  targetDir: string,
  options?: VendorLeakAuditOptions,
): VendorLeakAuditResult;
