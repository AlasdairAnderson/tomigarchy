import * as Path from "node:path";

import type { DiffCommandSpec, ThreadArtifact } from "./types.ts";

const SECRET_PATTERNS: ReadonlyArray<RegExp> = [
  /\bBearer\s+[A-Za-z0-9\-._~+/]+=*/giu,
  /\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b/gu,
  /\bsk-(?:proj-|ant-|live-|test-)?[A-Za-z0-9_-]{12,}\b/gu,
  /\bAIza[0-9A-Za-z_-]{20,}\b/gu,
  /\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}\b/gu,
  /\bgithub_pat_[A-Za-z0-9_]{20,}\b/gu,
  /\bxox[baprs]-[A-Za-z0-9-]{12,}\b/gu,
  /\b(?:access_token|refresh_token|id_token|oauth_token|api_key|apikey|client_secret|authorization|secret|password)\s*[:=]\s*["']?[^\s"',;]+["']?/giu,
];

const MAX_DISPLAY_CHARS = 120;

export function redactSecrets(input: string): string {
  let result = input;
  for (const pattern of SECRET_PATTERNS) {
    result = result.replace(pattern, "[REDACTED]");
  }
  return result;
}

/**
 * Produces a short single-line redacted display string suitable for QML snapshots and logs.
 * Never allows multi-line transcript dumps or raw credentials through.
 */
export function sanitizeDisplayLabel(
  raw: string | undefined | null,
  fallback = "Untitled",
): string {
  if (!raw) return fallback;
  const firstNonEmptyLine =
    raw
      .split(/\r?\n/u)
      .map((line) => line.trim())
      .find((line) => line.length > 0) ?? "";
  if (firstNonEmptyLine.length === 0) return fallback;
  const redacted = redactSecrets(firstNonEmptyLine).replace(/\s+/gu, " ").trim();
  if (redacted.length === 0) return fallback;
  return redacted.length > MAX_DISPLAY_CHARS
    ? `${redacted.slice(0, MAX_DISPLAY_CHARS - 1)}…`
    : redacted;
}

export function sanitizeOptionalLabel(raw: string | undefined | null): string | undefined {
  if (!raw) return undefined;
  const sanitized = sanitizeDisplayLabel(raw, "");
  return sanitized.length > 0 ? sanitized : undefined;
}

export function sanitizeEndpointUrl(raw: string | undefined | null): string | undefined {
  if (!raw) return undefined;
  const trimmed = raw.trim();
  if (trimmed.length === 0) return undefined;
  try {
    const parsed = new URL(trimmed);
    parsed.username = "";
    parsed.password = "";
    parsed.search = "";
    parsed.hash = "";
    return parsed.toString();
  } catch {
    return sanitizeOptionalLabel(trimmed);
  }
}

export function sanitizeLogFields(
  fields: Readonly<Record<string, unknown>> | undefined,
): Readonly<Record<string, string | number | boolean>> | undefined {
  if (!fields) return undefined;
  const out: Record<string, string | number | boolean> = {};
  for (const [key, value] of Object.entries(fields)) {
    if (
      /token|secret|password|authorization|apikey|api_key|transcript|prompt|message/iu.test(key)
    ) {
      out[key] = "[REDACTED]";
      continue;
    }
    if (typeof value === "number" || typeof value === "boolean") {
      out[key] = value;
    } else if (typeof value === "string") {
      out[key] = sanitizeDisplayLabel(value, "");
    }
  }
  return Object.keys(out).length > 0 ? out : undefined;
}

/**
 * Normalizes a candidate file path into a safe workspace-relative POSIX path.
 * Rejects URLs, absolute paths outside workspaceDir, NUL bytes, and `..` traversal.
 */
export function normalizeWorkspaceRelativePath(
  rawPath: string | undefined | null,
  workspaceDir?: string,
): string | undefined {
  if (typeof rawPath !== "string") return undefined;
  const trimmed = rawPath.trim();
  if (trimmed.length === 0 || trimmed.includes("\0") || /[\r\n]/u.test(trimmed)) {
    return undefined;
  }
  if (trimmed.includes("://") || /^[a-zA-Z]:/u.test(trimmed)) {
    return undefined;
  }

  let candidate = trimmed;
  if (Path.isAbsolute(candidate) || candidate.startsWith("\\")) {
    if (!workspaceDir) return undefined;
    const resolvedRoot = Path.resolve(workspaceDir);
    const resolvedTarget = Path.resolve(candidate);
    const rel = Path.relative(resolvedRoot, resolvedTarget);
    if (!rel || rel === "." || rel.startsWith("..") || Path.isAbsolute(rel)) {
      return undefined;
    }
    candidate = rel;
  }

  const posixNormalized = Path.posix
    .normalize(candidate.replace(/\\/gu, "/"))
    .replace(/^\.\//u, "")
    .replace(/\/+$/u, "");

  if (
    posixNormalized.length === 0 ||
    posixNormalized === "." ||
    posixNormalized === ".." ||
    posixNormalized.startsWith("../") ||
    posixNormalized.startsWith("/")
  ) {
    return undefined;
  }
  return posixNormalized;
}

export function sanitizeThreadArtifacts(
  artifacts: ReadonlyArray<ThreadArtifact> | undefined,
  workspaceDir?: string,
): ReadonlyArray<ThreadArtifact> {
  if (!Array.isArray(artifacts) || artifacts.length === 0) return [];
  const seen = new Set<string>();
  const out: ThreadArtifact[] = [];
  for (const item of artifacts) {
    if (!item || typeof item.path !== "string") continue;
    const normalized = normalizeWorkspaceRelativePath(item.path, workspaceDir);
    if (!normalized || seen.has(normalized)) continue;
    seen.add(normalized);
    const operation = sanitizeOptionalLabel(item.operation);
    out.push({
      path: normalized,
      ...(operation !== undefined ? { operation } : {}),
      ...(typeof item.additions === "number" && Number.isFinite(item.additions)
        ? { additions: Math.max(0, Math.floor(item.additions)) }
        : {}),
      ...(typeof item.deletions === "number" && Number.isFinite(item.deletions)
        ? { deletions: Math.max(0, Math.floor(item.deletions)) }
        : {}),
    });
  }
  return out;
}

export function normalizeDiffCommand(raw: unknown): DiffCommandSpec | undefined {
  if (typeof raw === "string") {
    const trimmed = raw.trim();
    return trimmed.length > 0 ? trimmed : undefined;
  }
  if (Array.isArray(raw)) {
    const parts: string[] = [];
    for (const part of raw) {
      if (typeof part !== "string") return undefined;
      const trimmed = part.trim();
      if (trimmed.length === 0) continue;
      parts.push(trimmed);
    }
    return parts.length > 0 ? parts : undefined;
  }
  return undefined;
}
