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
