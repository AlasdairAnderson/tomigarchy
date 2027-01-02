import { createModelCapabilities } from "@t3tools/shared/model";
import { ProviderDriverKind, ProviderInstanceId } from "@t3tools/contracts/providerInstance";
import { ProviderAuthInteraction } from "@t3tools/contracts/providerSetup";
import * as Schema from "effect/Schema";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";

import {
  PROVIDER_AUTH_INTERACTION_HANDLING,
  createT3ProviderAdmin,
  extractProviderAuthInteraction,
  mapServerProviderToCompanionStatus,
  type CompanionProviderStatus,
  type ProviderAuthStateLike,
  type ProviderConfigSnapshot,
  type ProviderInstallStateLike,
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

  it("preserves Pi's advertised thinking option and rejects unavailable levels", async () => {
    const base = makeBaseSnapshot();
    const provider = {
      ...base.providers[0]!,
      instanceId: ProviderInstanceId.make("pi-work"),
      driver: ProviderDriverKind.make("pi"),
      models: [{
        name: "Test", slug: "test", isCustom: false,
        capabilities: createModelCapabilities({
          optionDescriptors: [{
            id: "thinking", type: "select", label: "Thinking",
            options: [{ id: "high", label: "High" }],
          }],
        }),
      }],
    };
    const admin = createT3ProviderAdmin({
      rpc: makeFakeProviderRpc({ ...base, providers: [provider] }).rpc,
      getPublishedProviders: () => undefined,
      publishProviders: () => {},
    });
    try {
      const selection = { model: "test", thinking: "high" };
      await expect(admin.resolveLaunchModel("pi", "pi-work", selection)).resolves.toEqual({
        model: "test", options: [{ id: "thinking", value: "high" }],
      });
      await expect(admin.resolveLaunchModel("pi", "pi-work", { ...selection, thinking: "low" }))
        .rejects.toThrow(/Unsupported/);
      await expect(admin.resolveLaunchModel("pi", "unknown", selection)).rejects.toThrow(/unavailable/);
    } finally {
      admin.dispose();
    }
  });

  it("keeps a disabled profile quiet even with stale errors and quota", () => {
    const stale = {
      driver: "codex", instanceId: "codex:work", installed: false, status: "error",
      auth: { status: "unauthenticated" }, message: "stale error",
      rateLimitResetAt: "2099-01-01T00:00:00Z",
    };
    for (const profile of [
      mapServerProviderToCompanionStatus(stale, { enabled: false }),
      mapServerProviderToCompanionStatus({ ...stale, enabled: false }),
      mapServerProviderToCompanionStatus({ ...stale, status: "disabled" }),
    ]) {
      expect(profile).toMatchObject({ enabled: false, status: "disabled" });
      expect(profile.message).toBeUndefined();
      expect(profile.rateLimitResetAt).toBeUndefined();
    }
    expect(mapServerProviderToCompanionStatus(stale)).toMatchObject({
      enabled: true, status: "unconfigured", supportsSetupMode: true,
    });
  });

  it("rejects nested and direct Claude setup mode before writing while preserving legacy settings", async () => {
    const fake = makeFakeProviderRpc(makeBaseSnapshot());
    const admin = createT3ProviderAdmin({
      rpc: fake.rpc,
      getPublishedProviders: () => undefined,
      publishProviders: () => {},
    });
    const target = { providerId: "claudeAgent", instanceId: "claude-work" };
    for (const operation of ["create", "upsert"] as const) {
      for (const fields of [{ setupMode: "managed" }, { config: { setupMode: "managed" } }] as const) {
        await expect(admin.mutateProviderInstance!({ operation, ...target, ...fields }))
          .rejects.toMatchObject({ code: "capability_unavailable" });
      }
    }
    expect(fake.calls.some(call => call.method === "updateSettings")).toBe(false);
    await admin.mutateProviderInstance!({ operation: "upsert", ...target, displayName: "Renamed" });
    expect(fake.getState().settings.providerInstances).toMatchObject({
      "claude-work": { displayName: "Renamed", config: { setupMode: "existing" } },
    });
    await admin.dispose();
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

    expect(published?.find(p => p.instanceId === "claude-work")?.supportsSetupMode).toBe(false);
    await expect(admin.configureProvider!({
      providerId: "claudeAgent", instanceId: "claude-work", setupMode: "managed",
    })).rejects.toMatchObject({ code: "capability_unavailable" });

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

  it("maps Antigravity warning/unknown auth status to unauthenticated and normalizes Antigravity auth methods", () => {
    const uncheckedAntigravity = mapServerProviderToCompanionStatus({
      instanceId: "antigravity",
      driver: "antigravity",
      displayName: "Antigravity",
      installed: true,
      enabled: true,
      status: "warning",
      auth: { status: "unknown", type: "oauth-personal" },
      setup: { canAuthenticate: true, canInstall: true },
      message: "Antigravity is installed. Google account access is not checked yet.",
    });
    expect(uncheckedAntigravity.status).toBe("unauthenticated");
    expect(uncheckedAntigravity.authMethod).toBe("oauth");
    expect(uncheckedAntigravity.supportsSetupMode).toBe(false);

    const apiKeyAntigravity = mapServerProviderToCompanionStatus({
      instanceId: "antigravity-key",
      driver: "antigravity",
      displayName: "Antigravity API",
      installed: true,
      enabled: true,
      status: "ready",
      auth: { status: "authenticated", type: "gemini-api-key", label: "Gemini API key" },
    });
    expect(apiKeyAntigravity.status).toBe("ready");
    expect(apiKeyAntigravity.authMethod).toBe("api_key");
    expect(apiKeyAntigravity.supportsSetupMode).toBe(false);

    const unknownWarningOther = mapServerProviderToCompanionStatus({
      instanceId: "cursor",
      driver: "cursor",
      displayName: "Cursor",
      installed: true,
      enabled: true,
      status: "warning",
      auth: { status: "unknown" },
      message: "Sign in to Cursor.",
    });
    expect(unknownWarningOther.status).toBe("unauthenticated");
    expect(unknownWarningOther.supportsSetupMode).toBe(false);
  });

  it("clears stale auth failure messages when a provider transitions to ready or a new authStart begins", async () => {
    const snapshot: ProviderConfigSnapshot = {
      providers: [
        {
          instanceId: "antigravity" as any,
          driver: "antigravity" as any,
          displayName: "Antigravity",
          installed: true,
          enabled: true,
          status: "warning",
          auth: { status: "unauthenticated", type: "oauth-personal" },
          setup: { canAuthenticate: true, canInstall: true },
          message: "Sign in with Google to use Antigravity.",
        } as any,
      ],
      settings: {
        providerInstances: {
          antigravity: { driver: "antigravity", enabled: true, config: { authMethod: "oauth-personal" } },
        },
      } as any,
    };

    const fake = makeFakeProviderRpc(snapshot);
    let authListener: ((state: ProviderAuthStateLike) => void) | undefined;
    const publishedHistory: Array<ReadonlyArray<CompanionProviderStatus>> = [];

    fake.setNextAuthResponse({
      phase: "starting",
      flowId: "ag-fail-1",
      authorizationUrl: null,
      message: "Starting Google sign-in.",
    });

    const rpc: T3ProviderAdminRpc = {
      ...fake.rpc,
      authSubscribe: (_input, callbacks) => {
        authListener = callbacks.onState;
        return () => {
          authListener = undefined;
        };
      },
    };

    const admin = createT3ProviderAdmin({
      rpc,
      getPublishedProviders: () => publishedHistory[publishedHistory.length - 1],
      publishProviders: (next) => {
        publishedHistory.push(next);
      },
      launchBrowser: () => {},
    });

    await admin.refreshProviderStatus();
    await admin.authStart!({ providerId: "antigravity", instanceId: "antigravity" });
    authListener!({
      phase: "failed",
      flowId: "ag-fail-1",
      authorizationUrl: null,
      message: "Google sign-in was not approved.",
    });
    await new Promise((resolve) => setTimeout(resolve, 10));
    expect(publishedHistory[publishedHistory.length - 1]?.[0]?.message).toBe(
      "Google sign-in was not approved.",
    );

    // When the engine later reports the provider as ready, the stale failure message must clear
    admin.applyServerConfigEvent({
      type: "providerStatuses",
      payload: {
        providers: [
          {
            instanceId: "antigravity" as any,
            driver: "antigravity" as any,
            displayName: "Antigravity",
            installed: true,
            enabled: true,
            status: "ready",
            auth: { status: "authenticated", type: "oauth-personal", label: "Google account" },
          } as any,
        ],
      },
    });
    expect(publishedHistory[publishedHistory.length - 1]?.[0]?.status).toBe("ready");
    expect(publishedHistory[publishedHistory.length - 1]?.[0]?.message).toBeUndefined();

    admin.dispose();
  });

  it("supports Antigravity async authStart via provider.auth.subscribe, auto-enabling disabled instances and launching browser when waiting", async () => {
    const initialSnapshot: ProviderConfigSnapshot = {
      providers: [
        {
          instanceId: "antigravity" as any,
          driver: "antigravity" as any,
          displayName: "Antigravity",
          installed: true,
          enabled: false,
          status: "disabled",
          auth: { status: "unknown", type: "oauth-personal" },
          setup: { canAuthenticate: true, canInstall: true },
          message: "Antigravity is disabled in T3 Code settings.",
        } as any,
      ],
      settings: {
        providerInstances: {
          antigravity: {
            driver: "antigravity",
            enabled: false,
            config: { authMethod: "oauth-personal" },
          },
        },
      } as any,
    };

    const fake = makeFakeProviderRpc(initialSnapshot);
    let authListener: ((state: ProviderAuthStateLike) => void) | undefined;
    let authUnsubscribed = false;
    const launchedUrls: string[] = [];
    const publishedHistory: Array<ReadonlyArray<CompanionProviderStatus>> = [];

    fake.setNextAuthResponse({
      instanceId: "antigravity",
      phase: "starting",
      flowId: "ag-flow-1",
      authorizationUrl: null,
      expiresAt: new Date(Date.now() + 300_000).toISOString(),
      message: "Starting Google sign-in.",
    });

    const rpc: T3ProviderAdminRpc = {
      ...fake.rpc,
      updateSettings: async (input) => {
        const res = await fake.rpc.updateSettings(input);
        const cur = fake.getState();
        fake.setState({
          ...cur,
          providers: cur.providers.map((p: any) =>
            p.instanceId === "antigravity"
              ? {
                  ...p,
                  enabled: true,
                  status: "warning",
                  message: "Antigravity is installed. Google account access is not checked yet.",
                }
              : p,
          ),
        });
        return res;
      },
      authSubscribe: (_input, callbacks) => {
        authListener = callbacks.onState;
        return () => {
          authUnsubscribed = true;
          authListener = undefined;
        };
      },
    };

    const admin = createT3ProviderAdmin({
      rpc,
      getPublishedProviders: () => publishedHistory[publishedHistory.length - 1],
      publishProviders: (next) => {
        publishedHistory.push(next);
      },
      launchBrowser: (url) => {
        launchedUrls.push(url);
      },
    });

    await admin.refreshProviderStatus();
    expect(publishedHistory[publishedHistory.length - 1]?.[0]?.status).toBe("disabled");

    const startRes = await admin.authStart!({
      providerId: "antigravity",
      instanceId: "antigravity",
    });
    expect(startRes).toEqual({ instanceId: "antigravity" });
    expect((fake.getState().settings.providerInstances as Record<string, any>).antigravity.enabled).toBe(true);
    expect(launchedUrls).toEqual([]);
    expect(publishedHistory[publishedHistory.length - 1]?.[0]?.message).toBe("Starting Google sign-in.");
    expect(authListener).toBeDefined();

    // Antigravity runtime emits Google OAuth URL asynchronously on authSubscribe
    const googleUrl = "https://accounts.google.com/o/oauth2/v2/auth?state=abc&redirect_uri=http%3A%2F%2F127.0.0.1%3A45678%2F&response_type=code";
    authListener!({
      phase: "waiting",
      flowId: "ag-flow-1",
      authorizationUrl: googleUrl,
      interaction: { type: "browser", id: "ag-flow-1", url: googleUrl, requiresConsent: false, acceptsCallback: true },
      message: "Open the Google sign-in link.",
    });
    expect(launchedUrls).toEqual([googleUrl]);
    expect(publishedHistory[publishedHistory.length - 1]?.[0]?.message).toBe("Open the Google sign-in link.");

    // Duplicate waiting emission should not re-launch browser
    authListener!({
      phase: "waiting",
      flowId: "ag-flow-1",
      authorizationUrl: googleUrl,
      message: "Open the Google sign-in link.",
    });
    expect(launchedUrls).toEqual([googleUrl]);

    // Sign-in completes: server config reflects authenticated ready status
    fake.setState({
      ...fake.getState(),
      providers: [
        {
          instanceId: "antigravity" as any,
          driver: "antigravity" as any,
          displayName: "Antigravity",
          installed: true,
          enabled: true,
          status: "ready",
          auth: { status: "authenticated", type: "oauth-personal", label: "Google account" },
        } as any,
      ],
    });
    authListener!({
      phase: "succeeded",
      flowId: "ag-flow-1",
      authorizationUrl: null,
      message: "Signed in with Google.",
    });
    expect(authUnsubscribed).toBe(true);
    await new Promise((resolve) => setTimeout(resolve, 10));
    expect(publishedHistory[publishedHistory.length - 1]?.[0]?.status).toBe("ready");

    admin.dispose();
  });

  it("installs uninstalled Antigravity runtime before chaining into authStart", async () => {
    const initialSnapshot: ProviderConfigSnapshot = {
      providers: [
        {
          instanceId: "antigravity" as any,
          driver: "antigravity" as any,
          displayName: "Antigravity",
          installed: false,
          enabled: true,
          status: "error",
          auth: { status: "unknown", type: "oauth-personal" },
          setup: { canAuthenticate: true, canInstall: true },
          message: "Antigravity ACP runtime is not installed.",
        } as any,
      ],
      settings: {
        providerInstances: {
          antigravity: {
            driver: "antigravity",
            enabled: true,
            config: { authMethod: "oauth-personal" },
          },
        },
      } as any,
    };

    const fake = makeFakeProviderRpc(initialSnapshot);
    let installListener: ((state: ProviderInstallStateLike) => void) | undefined;
    let authListener: ((state: ProviderAuthStateLike) => void) | undefined;
    let installStarted = false;
    const launchedUrls: string[] = [];
    const publishedHistory: Array<ReadonlyArray<CompanionProviderStatus>> = [];

    fake.setNextAuthResponse({
      phase: "starting",
      flowId: "ag-post-install",
      authorizationUrl: null,
      message: "Starting Google sign-in.",
    });

    const rpc: T3ProviderAdminRpc = {
      ...fake.rpc,
      installStart: async () => {
        installStarted = true;
        return { phase: "downloading", operationId: "inst-1", message: "Downloading Antigravity..." };
      },
      installSubscribe: (_input, callbacks) => {
        installListener = callbacks.onState;
        return () => {
          installListener = undefined;
        };
      },
      authSubscribe: (_input, callbacks) => {
        authListener = callbacks.onState;
        return () => {
          authListener = undefined;
        };
      },
    };

    const admin = createT3ProviderAdmin({
      rpc,
      getPublishedProviders: () => publishedHistory[publishedHistory.length - 1],
      publishProviders: (next) => {
        publishedHistory.push(next);
      },
      launchBrowser: (url) => {
        launchedUrls.push(url);
      },
    });

    await admin.refreshProviderStatus();
    await admin.authStart!({ providerId: "antigravity", instanceId: "antigravity" });
    expect(installStarted).toBe(true);
    expect(fake.calls.some((c) => c.method === "authStart")).toBe(false);
    expect(publishedHistory[publishedHistory.length - 1]?.[0]?.message).toBe("Downloading Antigravity...");

    installListener!({ phase: "succeeded", operationId: "inst-1", message: "Installed." });
    await new Promise((resolve) => setTimeout(resolve, 10));
    expect(fake.calls.some((c) => c.method === "authStart")).toBe(true);
    expect(authListener).toBeDefined();

    const googleUrl = "https://accounts.google.com/o/oauth2/v2/auth?state=xyz&redirect_uri=http%3A%2F%2F127.0.0.1%3A45679%2F&response_type=code";
    authListener!({
      phase: "waiting",
      flowId: "ag-post-install",
      authorizationUrl: googleUrl,
      message: "Open the Google sign-in link.",
    });
    expect(launchedUrls).toEqual([googleUrl]);

    admin.dispose();
  });

  it("publishes credentials authInteraction for Antigravity code login and submits via authRespond", async () => {
    const initialSnapshot: ProviderConfigSnapshot = {
      providers: [
        {
          instanceId: "antigravity" as any,
          driver: "antigravity" as any,
          displayName: "Antigravity",
          installed: true,
          enabled: true,
          status: "unauthenticated",
          auth: { status: "unauthenticated", type: "oauth-personal", label: "Antigravity" },
        } as any,
      ],
      settings: {
        providerInstances: {
          antigravity: { driver: "antigravity", enabled: true, config: { authMethod: "oauth-personal" } },
        },
      } as any,
    };

    const fake = makeFakeProviderRpc(initialSnapshot);
    const launchedUrls: string[] = [];
    const respondCalls: Array<Record<string, unknown>> = [];
    const publishedHistory: Array<ReadonlyArray<CompanionProviderStatus>> = [];
    let authListener: ((state: any) => void) | undefined;
    let rejectNextRespond = true;

    const rpc: T3ProviderAdminRpc = {
      ...fake.rpc,
      authStart: async (input) => {
        fake.calls.push({ method: "authStart", input });
        return {
          instanceId: input.instanceId,
          phase: "starting",
          flowId: "ag-code-flow-1",
          authorizationUrl: null,
          message: "Starting Google sign-in.",
        };
      },
      authRespond: async (input) => {
        respondCalls.push(input as unknown as Record<string, unknown>);
        if (rejectNextRespond) {
          rejectNextRespond = false;
          throw new Error("Paste the code from the Antigravity page, or that page's full URL.");
        }
        return {
          instanceId: input.instanceId,
          phase: "verifying",
          flowId: input.flowId,
          authorizationUrl: null,
          message: "Waiting for Google to finish sign-in.",
        };
      },
      authSubscribe: (_input, callbacks) => {
        authListener = callbacks.onState;
        return () => {
          authListener = undefined;
        };
      },
    };

    const admin = createT3ProviderAdmin({
      rpc,
      getPublishedProviders: () => publishedHistory[publishedHistory.length - 1],
      publishProviders: (next) => {
        publishedHistory.push(next);
      },
      launchBrowser: (url) => {
        launchedUrls.push(url);
      },
    });

    await admin.refreshProviderStatus();
    await admin.authStart!({ providerId: "antigravity", instanceId: "antigravity" });
    expect(authListener).toBeDefined();

    const googleUrl = "https://accounts.google.com/o/oauth2/v2/auth?state=code-login";
    authListener!({
      phase: "waiting",
      flowId: "ag-code-flow-1",
      authorizationUrl: googleUrl,
      interaction: {
        type: "credentials",
        id: "ag-code-flow-1",
        fields: [{ name: "code", label: "Code from the Antigravity page", secret: false }],
      },
      message: "Open the Google sign-in link, then paste the code from the Antigravity page here.",
    });

    expect(launchedUrls).toEqual([googleUrl]);
    expect(publishedHistory[publishedHistory.length - 1]?.[0]?.authInteraction).toEqual({
      type: "credentials",
      flowId: "ag-code-flow-1",
      interactionId: "ag-code-flow-1",
      authorizationUrl: googleUrl,
      fields: [{ name: "code", label: "Code from the Antigravity page", secret: false }],
    });

    // Rejected code keeps authInteraction active so user can retry
    await expect(
      admin.authRespond!({
        providerId: "antigravity",
        instanceId: "antigravity",
        values: { code: "bad-code" },
      }),
    ).rejects.toThrow("Paste the code from the Antigravity page");
    expect(publishedHistory[publishedHistory.length - 1]?.[0]?.authInteraction?.flowId).toBe(
      "ag-code-flow-1",
    );

    // Valid code forwards flowId + interactionId + values and clears authInteraction
    const respondRes = await admin.authRespond!({
      providerId: "antigravity",
      instanceId: "antigravity",
      values: { code: "4/0Abco6ValidCode" },
    });
    expect(respondRes).toEqual({ instanceId: "antigravity" });
    expect(respondCalls[1]).toEqual({
      instanceId: "antigravity",
      flowId: "ag-code-flow-1",
      interactionId: "ag-code-flow-1",
      values: { code: "4/0Abco6ValidCode" },
    });
    expect(publishedHistory[publishedHistory.length - 1]?.[0]?.authInteraction).toBeUndefined();
    expect(publishedHistory[publishedHistory.length - 1]?.[0]?.message).toBe(
      "Waiting for Google to finish sign-in.",
    );

    admin.dispose();
  });

  it("enables and disables accounts without opening auth, logging out, or altering sibling profiles (Issue #148 AC1/AC2)", async () => {
    const initialSnapshot: ProviderConfigSnapshot = {
      providers: [
        {
          instanceId: "codex-work" as any,
          driver: "codex" as any,
          displayName: "Codex Work",
          installed: true,
          enabled: false,
          status: "disabled",
          auth: { status: "authenticated", type: "chatgpt", label: "work@example.com" },
        } as any,
        {
          instanceId: "codex-personal" as any,
          driver: "codex" as any,
          displayName: "Codex Personal",
          installed: true,
          enabled: true,
          status: "ready",
          auth: { status: "authenticated", type: "chatgpt", label: "personal@example.com" },
        } as any,
        {
          instanceId: "claude-signedout" as any,
          driver: "claudeAgent" as any,
          displayName: "Claude Signed Out",
          installed: true,
          enabled: false,
          status: "disabled",
          auth: { status: "unauthenticated", type: "oauth" },
        } as any,
      ],
      settings: {
        providerInstances: {
          "codex-work": {
            driver: "codex",
            displayName: "Codex Work",
            enabled: false,
            environment: [{ name: "WORK_TOKEN", value: "redacted-marker", sensitive: true }],
            config: { homePath: "/tmp/codex-work" },
          },
          "codex-personal": {
            driver: "codex",
            displayName: "Codex Personal",
            enabled: true,
            config: { homePath: "/tmp/codex-personal" },
          },
          "claude-signedout": {
            driver: "claudeAgent",
            displayName: "Claude Signed Out",
            enabled: false,
            config: {},
          },
        },
      } as any,
    };

    const fake = makeFakeProviderRpc(initialSnapshot);
    const launchedUrls: string[] = [];
    const publishedHistory: Array<ReadonlyArray<CompanionProviderStatus>> = [];

    const rpc: T3ProviderAdminRpc = {
      ...fake.rpc,
      refreshProviders: async (input) => {
        const res = await fake.rpc.refreshProviders(input);
        const cur = fake.getState();
        fake.setState({
          ...cur,
          providers: cur.providers.map((p: any) => {
            const inst = (cur.settings.providerInstances as Record<string, any>)[p.instanceId];
            const isEnabled = inst?.enabled !== false;
            if (!isEnabled) {
              return { ...p, enabled: false, status: "disabled" };
            }
            if (p.auth?.status === "authenticated") {
              return { ...p, enabled: true, status: "ready" };
            }
            return { ...p, enabled: true, status: "unauthenticated" };
          }),
        });
        return res;
      },
    };

    const admin = createT3ProviderAdmin({
      rpc,
      getPublishedProviders: () => publishedHistory[publishedHistory.length - 1],
      publishProviders: (next) => {
        publishedHistory.push(next);
      },
      launchBrowser: (url) => {
        launchedUrls.push(url);
      },
    });

    await admin.refreshProviderStatus();

    // AC1: Enable signed-in account -> becomes ready immediately without authStart or browser launch
    await admin.mutateProviderInstance!({
      operation: "upsert",
      instanceId: "codex-work",
      providerId: "codex",
      enabled: true,
    });
    let latest = publishedHistory[publishedHistory.length - 1]!;
    expect(latest.find((p) => p.instanceId === "codex-work")).toMatchObject({
      enabled: true,
      status: "ready",
    });
    expect(fake.calls.some((c) => c.method === "authStart")).toBe(false);
    expect(launchedUrls).toEqual([]);

    // AC1: Enable signed-out account -> refreshes to unauthenticated without opening authentication
    await admin.mutateProviderInstance!({
      operation: "upsert",
      instanceId: "claude-signedout",
      providerId: "claudeAgent",
      enabled: true,
    });
    latest = publishedHistory[publishedHistory.length - 1]!;
    expect(latest.find((p) => p.instanceId === "claude-signedout")).toMatchObject({
      enabled: true,
      status: "unauthenticated",
    });
    expect(fake.calls.some((c) => c.method === "authStart")).toBe(false);
    expect(launchedUrls).toEqual([]);

    // AC2: Disable codex-work -> no authLogout, preserves credentials/env/config and sibling codex-personal
    await admin.mutateProviderInstance!({
      operation: "upsert",
      instanceId: "codex-work",
      providerId: "codex",
      enabled: false,
    });
    expect(fake.calls.some((c) => c.method === "authLogout")).toBe(false);
    const instancesAfterDisable = fake.getState().settings.providerInstances as Record<string, any>;
    expect(instancesAfterDisable["codex-work"]).toMatchObject({
      driver: "codex",
      displayName: "Codex Work",
      enabled: false,
      environment: [{ name: "WORK_TOKEN", value: "redacted-marker", sensitive: true }],
      config: { homePath: "/tmp/codex-work" },
    });
    expect(instancesAfterDisable["codex-personal"]).toMatchObject({
      driver: "codex",
      displayName: "Codex Personal",
      enabled: true,
      config: { homePath: "/tmp/codex-personal" },
    });
    latest = publishedHistory[publishedHistory.length - 1]!;
    expect(latest.find((p) => p.instanceId === "codex-work")).toMatchObject({
      enabled: false,
      status: "disabled",
    });
    expect(latest.find((p) => p.instanceId === "codex-personal")).toMatchObject({
      enabled: true,
      status: "ready",
    });

    // Re-enable codex-work -> existing login works immediately
    await admin.mutateProviderInstance!({
      operation: "upsert",
      instanceId: "codex-work",
      providerId: "codex",
      enabled: true,
    });
    latest = publishedHistory[publishedHistory.length - 1]!;
    expect(latest.find((p) => p.instanceId === "codex-work")).toMatchObject({
      enabled: true,
      status: "ready",
    });

    admin.dispose();
  });

  it("refreshProvider re-reads server config and force-publishes confirmed readiness even when unchanged from pre-connect startup", async () => {
    const snapshot: ProviderConfigSnapshot = {
      providers: [
        {
          instanceId: "claude-work" as any,
          driver: "claudeAgent" as any,
          displayName: "Claude Work",
          installed: true,
          enabled: true,
          status: "ready",
          auth: { status: "authenticated" },
        } as any,
      ],
      settings: {
        providerInstances: {
          "claude-work": { driver: "claudeAgent", displayName: "Claude Work", enabled: true },
        },
      } as any,
    };

    const fake = makeFakeProviderRpc(snapshot);
    const publishEvents: Array<{
      providers: ReadonlyArray<CompanionProviderStatus>;
      source: string | undefined;
    }> = [];

    const admin = createT3ProviderAdmin({
      rpc: fake.rpc,
      getPublishedProviders: () => publishEvents[publishEvents.length - 1]?.providers,
      publishProviders: (next, meta) => {
        publishEvents.push({ providers: next, source: meta?.providerStatusSource });
      },
      launchBrowser: () => {},
    });

    // Simulate pre-connect startup: refreshProviderStatus() publishes ready before connected=true
    await admin.refreshProviderStatus();
    expect(publishEvents).toHaveLength(1);
    expect(publishEvents[0]?.source).toBe("confirmed");

    // Simulate post-connect snooze recheck: engine emits no stream delta, status is still ready
    await admin.refreshProvider("claude-work");
    expect(fake.calls.some((c) => c.method === "refreshProviders")).toBe(true);
    expect(publishEvents).toHaveLength(2);
    expect(publishEvents[1]?.source).toBe("confirmed");
    expect(publishEvents[1]?.providers[0]).toMatchObject({
      instanceId: "claude-work",
      status: "ready",
    });

    admin.dispose();
  });

  it("refreshProvider keeps fresh confirmed providers if settingsUpdated arrives mid-flight", async () => {
    const rateLimitedSnapshot: ProviderConfigSnapshot = {
      providers: [
        {
          instanceId: "claude-work" as any,
          driver: "claudeAgent" as any,
          displayName: "Claude Work",
          installed: true,
          enabled: true,
          status: "ready",
          auth: { status: "authenticated" },
          rateLimitResetAt: new Date(Date.now() + 60_000).toISOString(),
        } as any,
      ],
      settings: {
        providerInstances: {
          "claude-work": { driver: "claudeAgent", displayName: "Claude Work", enabled: true },
        },
      } as any,
    };

    const recoveredSnapshot: ProviderConfigSnapshot = {
      providers: [
        {
          instanceId: "claude-work" as any,
          driver: "claudeAgent" as any,
          displayName: "Claude Work",
          installed: true,
          enabled: true,
          status: "ready",
          auth: { status: "authenticated" },
        } as any,
      ],
      settings: rateLimitedSnapshot.settings,
    };

    const fake = makeFakeProviderRpc(rateLimitedSnapshot);
    let releaseGetConfig: (() => void) | undefined;
    let interceptNextGetConfig = false;
    const rpc: T3ProviderAdminRpc = {
      ...fake.rpc,
      getServerConfig: async () => {
        if (!interceptNextGetConfig) {
          return fake.rpc.getServerConfig();
        }
        interceptNextGetConfig = false;
        await new Promise<void>((resolve) => {
          releaseGetConfig = resolve;
        });
        return recoveredSnapshot;
      },
    };

    const publishEvents: Array<{
      providers: ReadonlyArray<CompanionProviderStatus>;
      source: string | undefined;
    }> = [];
    const admin = createT3ProviderAdmin({
      rpc,
      getPublishedProviders: () => publishEvents[publishEvents.length - 1]?.providers,
      publishProviders: (next, meta) => {
        publishEvents.push({ providers: next, source: meta?.providerStatusSource });
      },
      launchBrowser: () => {},
    });

    await admin.refreshProviderStatus();
    expect(publishEvents[0]?.providers[0]?.status).toBe("rate_limited");

    interceptNextGetConfig = true;
    const refreshPromise = admin.refreshProvider("claude-work");
    while (!releaseGetConfig) {
      await new Promise((r) => setTimeout(r, 1));
    }

    // Interleave a settings-only ("clock") event while getServerConfig is in flight
    admin.applyServerConfigEvent({
      type: "settingsUpdated",
      payload: {
        settings: {
          providerInstances: {
            "claude-work": {
              driver: "claudeAgent",
              displayName: "Claude Work",
              accentColor: "#22aa88",
              enabled: true,
            },
          },
        } as any,
      },
    });

    releaseGetConfig();
    await refreshPromise;

    const latest = publishEvents[publishEvents.length - 1];
    expect(latest?.source).toBe("confirmed");
    expect(latest?.providers[0]).toMatchObject({
      instanceId: "claude-work",
      enabled: true,
      status: "ready",
    });

    admin.dispose();
  });

  it("exhaustively handles every upstream ProviderAuthInteraction kind defined by the vendored T3 Code Engine", async () => {
    // 1. Discover every runtime union member kind from the vendored Effect Schema
    const unionAst = ProviderAuthInteraction.ast as {
      readonly _tag?: string;
      readonly types?: ReadonlyArray<{
        readonly propertySignatures?: ReadonlyArray<{
          readonly name?: unknown;
          readonly type?: { readonly literal?: unknown };
        }>;
      }>;
    };
    expect(unionAst._tag).toBe("Union");
    const unionTypes = unionAst.types ?? [];
    const schemaKinds = unionTypes
      .map((member) => {
        const typeProp = member.propertySignatures?.find((prop) => prop.name === "type");
        return typeProp?.type?.literal;
      })
      .filter((kind): kind is string => typeof kind === "string")
      .sort();

    expect(schemaKinds.length).toBeGreaterThan(0);
    expect(schemaKinds).toHaveLength(unionTypes.length);
    expect(Object.keys(PROVIDER_AUTH_INTERACTION_HANDLING).sort()).toEqual(schemaKinds);
    expect(
      extractProviderAuthInteraction({
        phase: "waiting",
        flowId: "flow-proto",
        interaction: { type: "toString" },
      }),
    ).toBeUndefined();

    // 2. Compile-time exhaustive fixture table keyed by ProviderAuthInteraction["type"]
    const fixtures: Record<ProviderAuthInteraction["type"], ProviderAuthInteraction> = {
      browser: {
        type: "browser",
        id: "interaction-browser-1",
        url: "https://auth.example.test/browser",
        requiresConsent: true,
        acceptsCallback: true,
        callbackKind: "url",
      },
      deviceCode: {
        type: "deviceCode",
        id: "interaction-device-1",
        url: "https://auth.example.test/device",
        userCode: "ABCD-1234",
      },
      terminal: {
        type: "terminal",
        id: "interaction-terminal-1",
        output: "Follow the login instructions in terminal.",
        outputOffset: 0,
      },
      credentials: {
        type: "credentials",
        id: "interaction-credentials-1",
        fields: [{ name: "code", label: "Authorization code", secret: false }],
      },
      plaintextStorage: {
        type: "plaintextStorage",
        id: "interaction-plaintext-1",
      },
    };

    const decodeInteraction = Schema.decodeUnknownSync(ProviderAuthInteraction);
    expect(Object.keys(fixtures).sort()).toEqual(schemaKinds);

    // 3. Exercise every variant through the real createT3ProviderAdmin authStart + authSubscribe seam
    for (const kind of schemaKinds as ReadonlyArray<ProviderAuthInteraction["type"]>) {
      const interaction = decodeInteraction(fixtures[kind]);
      const initialSnapshot: ProviderConfigSnapshot = {
        providers: [
          {
            instanceId: "antigravity" as any,
            driver: "antigravity" as any,
            displayName: "Antigravity",
            installed: true,
            enabled: true,
            status: "unauthenticated",
            auth: { status: "unauthenticated", type: "oauth-personal", label: "Antigravity" },
          } as any,
        ],
        settings: {
          providerInstances: {
            antigravity: { driver: "antigravity", enabled: true, config: { authMethod: "oauth-personal" } },
          },
        } as any,
      };

      const fake = makeFakeProviderRpc(initialSnapshot);
      const launchedUrls: string[] = [];
      const publishedHistory: Array<ReadonlyArray<CompanionProviderStatus>> = [];
      let authListener: ((state: ProviderAuthStateLike) => void) | undefined;

      const rpc: T3ProviderAdminRpc = {
        ...fake.rpc,
        authStart: async (input) => ({
          instanceId: input.instanceId,
          phase: "starting",
          flowId: `flow-${kind}`,
          authorizationUrl: null,
          message: `Starting ${kind} auth.`,
        }),
        authSubscribe: (_input, callbacks) => {
          authListener = callbacks.onState;
          return () => {
            authListener = undefined;
          };
        },
      };

      const admin = createT3ProviderAdmin({
        rpc,
        getPublishedProviders: () => publishedHistory[publishedHistory.length - 1],
        publishProviders: (next) => {
          publishedHistory.push(next);
        },
        launchBrowser: (url) => {
          launchedUrls.push(url);
        },
      });

      await admin.refreshProviderStatus();
      await admin.authStart!({ providerId: "antigravity", instanceId: "antigravity" });
      expect(authListener).toBeDefined();

      const waitingState: ProviderAuthStateLike = {
        phase: "waiting",
        flowId: `flow-${kind}`,
        authorizationUrl: kind === "credentials" ? "https://auth.example.test/credentials" : null,
        interaction,
        message: `Waiting on ${kind} interaction.`,
      };
      authListener!(waitingState);

      const latestProvider = publishedHistory[publishedHistory.length - 1]?.[0];
      expect(latestProvider?.message).toBe(`Waiting on ${kind} interaction.`);

      const handling = PROVIDER_AUTH_INTERACTION_HANDLING[kind];
      switch (handling) {
        case "browser_url":
          expect(launchedUrls).toEqual([(interaction as { url: string }).url]);
          expect(latestProvider?.authInteraction).toBeUndefined();
          expect(extractProviderAuthInteraction(waitingState)).toBeUndefined();
          break;
        case "credentials_form":
          expect(launchedUrls).toEqual(["https://auth.example.test/credentials"]);
          expect(latestProvider?.authInteraction).toEqual({
            type: "credentials",
            flowId: `flow-${kind}`,
            interactionId: interaction.id,
            authorizationUrl: "https://auth.example.test/credentials",
            fields: [{ name: "code", label: "Authorization code", secret: false }],
          });
          expect(extractProviderAuthInteraction(waitingState)).toEqual(
            latestProvider?.authInteraction,
          );
          break;
        case "passive_status":
          expect(launchedUrls).toEqual([]);
          expect(latestProvider?.authInteraction).toBeUndefined();
          expect(extractProviderAuthInteraction(waitingState)).toBeUndefined();
          break;
      }

      admin.dispose();
    }
  });
});
