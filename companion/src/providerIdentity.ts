import { CompanionCommandError, type CompanionProviderStatus } from "./types.ts";

export function isProviderEnabled(provider: { readonly enabled?: boolean; readonly status?: string }): boolean {
  return provider.enabled !== false && provider.status !== "disabled";
}

export function providerDisplayLabel(provider: {
  readonly instanceId: string;
  readonly label?: string;
  readonly accountLabel?: string;
}): string {
  return provider.label || provider.accountLabel || provider.instanceId;
}

export function supportsSetupMode(providerId: string): boolean {
  return providerId === "codex";
}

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

// Instance IDs are opaque; resolve their driver from engine records, never from a prefix.
export function resolveProviderAdminTarget(
  input: { readonly providerId?: string; readonly instanceId?: string },
  providers: ReadonlyArray<Pick<CompanionProviderStatus, "instanceId" | "providerId">>,
): { providerId: string; instanceId?: string } {
  const existing = input.instanceId
    ? providers.find((provider) => provider.instanceId === input.instanceId)
    : undefined;
  if (existing && input.providerId && input.providerId !== existing.providerId) {
    throw new CompanionCommandError(
      "identity_mismatch",
      `Provider ${input.providerId} does not match instance ${input.instanceId}.`,
    );
  }
  const providerId = input.providerId || existing?.providerId;
  if (input.instanceId && !providerId) {
    throw new CompanionCommandError(
      "identity_mismatch",
      `Unknown provider instance ${input.instanceId}; specify providerId explicitly.`,
    );
  }
  return {
    providerId: providerId || "codex",
    ...(input.instanceId ? { instanceId: input.instanceId } : {}),
  };
}
