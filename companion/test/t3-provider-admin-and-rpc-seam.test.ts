import { afterEach, describe, expect, it, vi } from "vite-plus/test";

import {
  createT3ProviderAdmin,
  type CompanionProviderStatus,
  type ProviderConfigSnapshot,
  type T3ProviderAdminRpc,
} from "../src/index.ts";

function makeFakeProviderRpc(initial: ProviderConfigSnapshot) {
  let state: ProviderConfigSnapshot = structuredClone(initial);
  const calls: Array<{ method: string; input: unknown }> = [];
  let nextAuthResponse: unknown = {
    flowId: "flow-123",
    authorizationUrl: "https://auth.example.test/start",
  };

  const rpc: T3ProviderAdminRpc = {
    getServerConfig: async () => {
      calls.push({ method: "getServerConfig", input: {} });
      return structuredClone(state);
    },
    updateSettings: async (input) => {
      calls.push({ method: "updateSettings", input });
      const instances = { ...(state.settings.providerInstances as Record<string, any>) };
      const mut = input.providerInstanceMutation;
      if (mut.operation === "remove") {
        delete instances[mut.instanceId];
      } else {
        instances[mut.instanceId] = mut.instance;
      }
      state = {
        ...state,
        settings: {
          ...state.settings,
          providerInstances: instances as any,
        },
      };
      return {};
    },
    refreshProviders: async (input) => {
      calls.push({ method: "refreshProviders", input });
      return {};
    },
    authStart: async (input) => {
      calls.push({ method: "authStart", input });
      return nextAuthResponse;
    },
    authCancel: async (input) => {
      calls.push({ method: "authCancel", input });
      return {};
    },
    authLogout: async (input) => {
      calls.push({ method: "authLogout", input });
      return {};
    },
  };

  return {
    rpc,
    calls,
    getState: () => state,
    setState: (next: ProviderConfigSnapshot) => {
      state = structuredClone(next);
    },
    setNextAuthResponse: (resp: unknown) => {
      nextAuthResponse = resp;
    },
  };
}

function makeBaseSnapshot(overrides?: Partial<ProviderConfigSnapshot>): ProviderConfigSnapshot {
  return {
    providers: [
      {
        instanceId: "codex" as any,
        driver: "codex" as any,
        displayName: "Codex",
        installed: true,
        enabled: true,
        status: "ready",
        models: [{ slug: "gpt-5.4", isDefault: true }],
      } as any,
      {
        instanceId: "claude-work" as any,
        driver: "claudeAgent" as any,
        displayName: "Claude Work",
        installed: true,
        enabled: true,
        status: "ready",
        models: [{ slug: "claude-sonnet-4-6", isDefault: true }],
      } as any,
    ],
    settings: {
      providerInstances: {
        codex: {
          driver: "codex",
          enabled: true,
          config: { setupMode: "existing", existingFlag: true },
        },
        "claude-work": {
          driver: "claudeAgent",
          displayName: "Claude Work",
          enabled: true,
          config: { setupMode: "existing" },
        },
      },
    } as any,
    ...overrides,
  };
}

describe("t3ProviderAdmin over in-memory Engine RPC seam", () => {
  afterEach(() => {
    vi.useRealTimers();
  });

  it("unifies configureProvider with mutateProviderInstance while preserving existing config fields", async () => {
    const fake = makeFakeProviderRpc(makeBaseSnapshot());
    let published: ReadonlyArray<CompanionProviderStatus> | undefined;

    const admin = createT3ProviderAdmin({
      rpc: fake.rpc,
      getPublishedProviders: () => published,
      publishProviders: (next) => {
        published = next;
      },
      launchBrowser: () => {},
    });

    await admin.refreshProviderStatus();
    expect(published?.map((p) => p.instanceId)).toEqual(["codex", "claude-work"]);

    const res = await admin.configureProvider!({
      providerId: "codex",
      setupMode: "managed",
      binaryPath: "/usr/local/bin/codex",
    });

    expect(res).toEqual({ setupMode: "managed", instanceId: "codex" });
    const updatedInstance = (fake.getState().settings.providerInstances as Record<string, any>).codex;
    expect(updatedInstance.driver).toBe("codex");
    expect(updatedInstance.config).toEqual({
      setupMode: "managed",
      existingFlag: true,
      binaryPath: "/usr/local/bin/codex",
    });
    expect(fake.calls.some((c) => c.method === "refreshProviders")).toBe(true);
    admin.dispose();
  });

  it("manages authStart/authCancel/authLogout flows and launches browser via injected adapter", async () => {
    const fake = makeFakeProviderRpc(makeBaseSnapshot());
    const launchedUrls: string[] = [];
    let published: ReadonlyArray<CompanionProviderStatus> | undefined;

    const admin = createT3ProviderAdmin({
      rpc: fake.rpc,
      getPublishedProviders: () => published,
      publishProviders: (next) => {
        published = next;
      },
      launchBrowser: (url) => {
        launchedUrls.push(url);
      },
    });

    const startRes = await admin.authStart!({ providerId: "codex" });
    expect(startRes).toEqual({
      authUrl: "https://auth.example.test/start",
      instanceId: "codex",
    });
    expect(launchedUrls).toEqual(["https://auth.example.test/start"]);

    await admin.authCancel!({ providerId: "codex" });
    const cancelCall = fake.calls.find((c) => c.method === "authCancel");
    expect(cancelCall?.input).toEqual({ instanceId: "codex", flowId: "flow-123" });

    await admin.authLogout!({ providerId: "codex" });
    expect(fake.calls.some((c) => c.method === "authLogout")).toBe(true);
    admin.dispose();
  });

  it("validates opaque provider instance drivers and rejects mismatched driver targets", async () => {
    const fake = makeFakeProviderRpc(makeBaseSnapshot());
    let published: ReadonlyArray<CompanionProviderStatus> | undefined;

    const admin = createT3ProviderAdmin({
      rpc: fake.rpc,
      getPublishedProviders: () => published,
      publishProviders: (next) => {
        published = next;
      },
      launchBrowser: () => {},
    });

    await admin.refreshProviderStatus();

    const resolved = admin.resolveValidatedProviderTarget({
      providerId: "claude-work",
      instanceId: "claude-work",
      validateRequestedProvider: false,
    });
    expect(resolved.effectiveProviderId).toBe("claudeAgent");
    expect(admin.resolveModel({ providerId: "claudeAgent", instanceId: "claude-work" })).toBe(
      "claude-sonnet-4-6",
    );

    expect(() =>
      admin.resolveValidatedProviderTarget({
        providerId: "codex",
        instanceId: "claude-work",
      }),
    ).toThrow(/uses driver "claudeAgent", not "codex"/u);

    admin.dispose();
  });

  it("handles remove mutations and re-evaluates expired rate-limit windows on timer", async () => {
    vi.useFakeTimers();
    const resetAt = new Date(Date.now() + 5000).toISOString();
    const snapshot = makeBaseSnapshot({
      providers: [
        {
          instanceId: "codex" as any,
          driver: "codex" as any,
          displayName: "Codex",
          installed: true,
          enabled: true,
          status: "ready",
          rateLimitResetAt: resetAt,
        } as any,
      ],
    });
    const fake = makeFakeProviderRpc(snapshot);
    const publishedHistory: Array<ReadonlyArray<CompanionProviderStatus>> = [];

    const admin = createT3ProviderAdmin({
      rpc: fake.rpc,
      getPublishedProviders: () => publishedHistory[publishedHistory.length - 1],
      publishProviders: (next) => {
        publishedHistory.push(next);
      },
      launchBrowser: () => {},
    });

    admin.applyServerConfigEvent({ type: "snapshot", config: snapshot });
    expect(publishedHistory[0]?.[0]?.status).toBe("rate_limited");

    vi.advanceTimersByTime(5100);
    expect(publishedHistory[publishedHistory.length - 1]?.[0]?.status).toBe("ready");

    const removeRes = await admin.mutateProviderInstance!({
      operation: "remove",
      instanceId: "claude-work",
    });
    expect(removeRes).toEqual({ operation: "remove", instanceId: "claude-work" });
    expect((fake.getState().settings.providerInstances as Record<string, any>)["claude-work"]).toBeUndefined();

    admin.dispose();
  });
});
