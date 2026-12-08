/** Registry driver identity takes precedence; this is a compatibility fallback for older snapshots. */
export function inferProviderId(instanceId?: string): string {
  if (!instanceId) return "unknown";
  const base = instanceId.split(":", 1)[0]!.trim();
  if (base === "claude" || base === "claudeAgent" || base.startsWith("claude-") || base.startsWith("claude_")) {
    return "claudeAgent";
  }
  if (base.startsWith("codex-") || base.startsWith("codex_")) return "codex";
  if (base === "antigravity" || base.startsWith("antigravity-") || base.startsWith("antigravity_")) {
    return "antigravity";
  }
  return base || "unknown";
}
