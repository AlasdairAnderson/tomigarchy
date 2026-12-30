import { sanitizeDisplayLabel, sanitizeOptionalLabel } from "./privacy.ts";
import { providerDisplayLabel } from "./providerIdentity.ts";
import {
  CompanionCommandError,
  type AttentionChoice,
  type AttentionRequest,
  type CompanionProviderStatus,
  type WatchedSubject,
} from "./types.ts";

export interface RateLimitWindow {
  readonly instanceId: string;
  readonly resetAt: string;
}

export interface RateLimitRemediationContext {
  readonly engineConnected: boolean;
  readonly providers: ReadonlyArray<CompanionProviderStatus>;
  readonly hasBlockingSnooze: (subjectId: string, providerInstanceId: string) => boolean;
}

export interface ResolvedRateLimitRemediation {
  readonly request: AttentionRequest;
  readonly window: RateLimitWindow;
}

export interface RateLimitRemediationTracker {
  resolve(
    subject: WatchedSubject,
    context: RateLimitRemediationContext,
  ): ResolvedRateLimitRemediation | undefined;
  decorateSubject(
    subject: WatchedSubject,
    context: RateLimitRemediationContext,
  ): WatchedSubject;
  dismiss(
    subject: WatchedSubject,
    context: RateLimitRemediationContext,
    requestId?: string,
  ): ResolvedRateLimitRemediation;
  reconcileProviders(providers: ReadonlyArray<CompanionProviderStatus>): void;
}

export function createRateLimitRemediation(): RateLimitRemediationTracker {
  const dismissedRateLimitWindows = new Map<string, RateLimitWindow>();

  const resolve = (
    subject: WatchedSubject,
    context: RateLimitRemediationContext,
  ): ResolvedRateLimitRemediation | undefined => {
    if (!context.engineConnected) return undefined;
    if (subject.coverage !== "managed" || subject.freshness !== "current") return undefined;
    const isActiveOrRateLimitFailed =
      subject.execution === "running" ||
      (subject.unreadOutcome?.unread === true && subject.unreadOutcome.result === "failed");
    if (!isActiveOrRateLimitFailed) return undefined;

    const boundProvider = context.providers.find(
      (p) => p.instanceId === subject.key.providerInstanceId,
    );
    if (!boundProvider || boundProvider.status !== "rate_limited") return undefined;

    if (context.hasBlockingSnooze(subject.id, boundProvider.instanceId)) {
      return undefined;
    }

    const window: RateLimitWindow = {
      instanceId: boundProvider.instanceId,
      resetAt: boundProvider.rateLimitResetAt ?? "active",
    };
    const dismissed = dismissedRateLimitWindows.get(subject.id);
    if (
      dismissed &&
      dismissed.instanceId === window.instanceId &&
      dismissed.resetAt === window.resetAt
    ) {
      return undefined;
    }

    const alternateProviders = context.providers
      .filter((p) => p.instanceId !== boundProvider.instanceId && p.status === "ready")
      .sort((a, b) => {
        const aSameDriver = a.providerId === boundProvider.providerId ? 0 : 1;
        const bSameDriver = b.providerId === boundProvider.providerId ? 0 : 1;
        if (aSameDriver !== bSameDriver) return aSameDriver - bSameDriver;
        return providerDisplayLabel(a).localeCompare(providerDisplayLabel(b));
      });

    const choices: AttentionChoice[] = alternateProviders.map((alt) => {
      const altLabel = sanitizeDisplayLabel(providerDisplayLabel(alt), alt.instanceId);
      return {
        id: `fork:${alt.instanceId}`,
        label: sanitizeDisplayLabel(`Fork to ${altLabel}`, `Fork to ${alt.instanceId}`),
        style: "accent",
        action: "fork",
        targetProviderId: alt.providerId,
        targetInstanceId: alt.instanceId,
      };
    });
    choices.push({
      id: "wait",
      label: "Wait for reset",
      style: "neutral",
      action: "wait",
    });

    const resource = sanitizeDisplayLabel(
      providerDisplayLabel(boundProvider),
      boundProvider.instanceId,
    );
    const resetClause = boundProvider.rateLimitResetAt
      ? ` (resets at ${boundProvider.rateLimitResetAt})`
      : "";
    const promptText =
      alternateProviders.length > 0
        ? `Provider ${resource} is rate-limited${resetClause}. Wait for reset or fork this chat to an alternate account profile.`
        : `Provider ${resource} is rate-limited${resetClause}. Wait for reset or configure another account profile in Settings to fork.`;
    const requestId = `rate-limit:${boundProvider.instanceId}`;
    const turnId = subject.currentTurnId ?? subject.unreadOutcome?.turnId;
    const summary = sanitizeOptionalLabel(`Rate limit reached on ${resource}`);
    const prompt = sanitizeOptionalLabel(promptText);
    const rateLimitResetAt =
      typeof boundProvider.rateLimitResetAt === "string" &&
      boundProvider.rateLimitResetAt.trim().length > 0
        ? boundProvider.rateLimitResetAt.trim()
        : undefined;

    return {
      window,
      request: {
        id: requestId,
        requestId,
        kind: "remediation",
        ...(turnId !== undefined ? { turnId } : {}),
        live: true,
        ...(summary !== undefined ? { summary } : {}),
        operation: "rate_limit",
        resource,
        scope: "provider",
        ...(prompt !== undefined ? { prompt } : {}),
        choices,
        ...(rateLimitResetAt !== undefined ? { rateLimitResetAt } : {}),
      },
    };
  };

  return {
    resolve,

    decorateSubject(
      subject: WatchedSubject,
      context: RateLimitRemediationContext,
    ): WatchedSubject {
      const remediation = resolve(subject, context);
      if (!remediation) return subject;
      if (subject.attention.some((item) => item.requestId === remediation.request.requestId)) {
        return subject;
      }
      return {
        ...subject,
        attention: [...subject.attention, remediation.request],
      };
    },

    dismiss(
      subject: WatchedSubject,
      context: RateLimitRemediationContext,
      requestId?: string,
    ): ResolvedRateLimitRemediation {
      const remediation = resolve(subject, context);
      if (
        !remediation ||
        (requestId !== undefined &&
          requestId.trim() !== "" &&
          remediation.request.requestId !== requestId.trim())
      ) {
        throw new CompanionCommandError(
          "expired_attention_handle",
          `No active remediation card matches subject ${subject.id}.`,
        );
      }
      dismissedRateLimitWindows.set(subject.id, remediation.window);
      return remediation;
    },

    reconcileProviders(providers: ReadonlyArray<CompanionProviderStatus>): void {
      if (dismissedRateLimitWindows.size === 0) return;
      const activeRateLimitedInstances = new Set(
        providers
          .filter((p) => p.status === "rate_limited")
          .map((p) => p.instanceId),
      );
      for (const [subjectId, dismissed] of dismissedRateLimitWindows.entries()) {
        if (!activeRateLimitedInstances.has(dismissed.instanceId)) {
          dismissedRateLimitWindows.delete(subjectId);
        }
      }
    },
  };
}
