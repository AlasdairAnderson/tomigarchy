import { describe, expect, it } from "vite-plus/test";

import { createRateLimitRemediation } from "../src/remediation.ts";
import {
  CompanionCommandError,
  formatSubjectKey,
  type CompanionProviderStatus,
  type WatchedSubject,
} from "../src/types.ts";

function makeSubject(overrides: Partial<WatchedSubject> = {}): WatchedSubject {
  const key = {
    environmentId: "local",
    kind: "agent-thread" as const,
    providerId: "claudeAgent",
    providerInstanceId: "claude:work",
    nativeId: "thread-1",
  };
  return {
    schemaVersion: 1,
    id: formatSubjectKey(key),
    key,
    kind: "agent-thread",
    coverage: "managed",
    freshness: "current",
    execution: "running",
    currentTurnId: "turn-9",
    attention: [],
    capabilities: ["prompt", "stop"],
    title: "Refactor companion",
    ...overrides,
  };
}

const rateLimitedWork: CompanionProviderStatus = {
  providerId: "claudeAgent",
  instanceId: "claude:work",
  label: "Claude Work",
  setupMode: "existing",
  enabled: true,
  status: "rate_limited",
  rateLimitResetAt: "2026-12-30T16:00:00.000Z",
};

const readyPersonal: CompanionProviderStatus = {
  providerId: "claudeAgent",
  instanceId: "claude:personal",
  label: "Claude Personal",
  setupMode: "existing",
  enabled: true,
  status: "ready",
};

const readyCodex: CompanionProviderStatus = {
  providerId: "codex",
  instanceId: "codex:default",
  label: "Codex Alpha",
  setupMode: "existing",
  enabled: true,
  status: "ready",
};

describe("createRateLimitRemediation", () => {
  it("derives a sorted remediation card preferring same-driver alternates before other drivers and wait", () => {
    const remediation = createRateLimitRemediation();
    const subject = makeSubject();

    const resolved = remediation.resolve(subject, {
      engineConnected: true,
      providers: [rateLimitedWork, readyCodex, readyPersonal],
      hasBlockingSnooze: () => false,
    });

    expect(resolved).toBeDefined();
    expect(resolved!.request.requestId).toBe("rate-limit:claude:work");
    expect(resolved!.request.turnId).toBe("turn-9");
    expect(resolved!.request.choices?.map((c) => c.id)).toEqual([
      "fork:claude:personal",
      "fork:codex:default",
      "wait",
    ]);

    const decorated = remediation.decorateSubject(subject, {
      engineConnected: true,
      providers: [rateLimitedWork, readyCodex, readyPersonal],
      hasBlockingSnooze: () => false,
    });
    expect(decorated.attention).toHaveLength(1);
    // Decorating again does not duplicate the request.
    const decoratedAgain = remediation.decorateSubject(decorated, {
      engineConnected: true,
      providers: [rateLimitedWork, readyCodex, readyPersonal],
      hasBlockingSnooze: () => false,
    });
    expect(decoratedAgain.attention).toHaveLength(1);
  });

  it("suppresses remediation when a blocking snooze is active for the bound provider", () => {
    const remediation = createRateLimitRemediation();
    const subject = makeSubject();

    expect(
      remediation.resolve(subject, {
        engineConnected: true,
        providers: [rateLimitedWork, readyPersonal],
        hasBlockingSnooze: (subjectId, instanceId) =>
          subjectId === subject.id && instanceId === "claude:work",
      }),
    ).toBeUndefined();
  });

  it("tracks dismissed windows per resetAt and clears them once the provider recovers", () => {
    const remediation = createRateLimitRemediation();
    const subject = makeSubject();
    const context = {
      engineConnected: true,
      providers: [rateLimitedWork, readyPersonal],
      hasBlockingSnooze: () => false,
    };

    expect(() => remediation.dismiss(subject, context, "rate-limit:wrong")).toThrow(
      CompanionCommandError,
    );

    const dismissed = remediation.dismiss(subject, context, "rate-limit:claude:work");
    expect(dismissed.window).toEqual({
      instanceId: "claude:work",
      resetAt: "2026-12-30T16:00:00.000Z",
    });

    // Hidden for the same reset window.
    expect(remediation.resolve(subject, context)).toBeUndefined();

    // Re-appears for a new reset window.
    const nextWindowContext = {
      ...context,
      providers: [
        { ...rateLimitedWork, rateLimitResetAt: "2026-12-30T18:00:00.000Z" },
        readyPersonal,
      ],
    };
    expect(remediation.resolve(subject, nextWindowContext)).toBeDefined();

    // Clearing via reconcileProviders when no longer rate_limited resets dismissal.
    remediation.reconcileProviders([{ ...rateLimitedWork, status: "ready" }, readyPersonal]);
    expect(remediation.resolve(subject, context)).toBeDefined();
  });
});
