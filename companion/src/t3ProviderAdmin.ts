import { DEFAULT_MODEL, DEFAULT_MODEL_BY_PROVIDER } from "@t3tools/contracts/model";
import {
  ProviderDriverKind,
  ProviderInstanceEnvironmentVariableName,
  ProviderInstanceId,
} from "@t3tools/contracts/providerInstance";
import type { ProviderAuthInteraction } from "@t3tools/contracts/providerSetup";
import type { ServerConfig as EngineServerConfig } from "@t3tools/contracts/server";
import { isReasoningSelect, selectableProviderOptionChoices } from "@t3tools/client-runtime/model-traits";
import { exhaustedUsageWindow } from "@t3tools/shared/usageLimits";

import { launchDesktopBrowser } from "./launchers.ts";
import { redactSecrets, sanitizeDisplayLabel } from "./privacy.ts";
import { inferProviderId, isProviderEnabled, resolveProviderAdminTarget, supportsSetupMode } from "./providerIdentity.ts";
import {
  type CompanionAuthMethod,
  CompanionCommandError,
  type CompanionProviderAuthField,
  type CompanionProviderAuthInteraction,
  type CompanionProviderModelStatus,
  type CompanionProviderSetupMode,
  type CompanionProviderStatus,
  type CompanionProviderStatusKind,
  type CompanionProviderThinkingLevel,
  type LaunchSelection,
  type MutateProviderInstanceInput,
  type ProviderAdminCommandHandlers,
  type ProviderInstanceLaunchConfig,
  type ProviderStatusSource,
  type ProviderTarget,
} from "./types.ts";

export const SUPPORTED_START_PROVIDERS: ReadonlySet<string> = new Set(
  Object.keys(DEFAULT_MODEL_BY_PROVIDER),
);

export interface ProviderModelDescriptor {
  readonly slug: string;
  readonly thinking?: { readonly id: string; readonly levels: readonly string[] };
  readonly isDefault?: boolean;
}

function resolveThinkingOption(
  catalog: readonly ProviderModelDescriptor[] | undefined,
  model: string,
  level: string | undefined,
) {
  if (!level) return undefined;
  if (!catalog?.length) {
    throw new CompanionCommandError("capability_unavailable", "Model options unavailable. Try again after the provider connects.");
  }
  const thinking = catalog.find((entry) => entry.slug === model)?.thinking;
  if (!thinking?.levels.includes(level)) {
    throw new CompanionCommandError("capability_unavailable", "Unsupported thinking level for this model.");
  }
  return { id: thinking.id, value: level };
}

export type ProviderConfigSnapshot = Pick<EngineServerConfig, "providers" | "settings">;

export interface ProviderAuthStateLike {
  readonly phase?: string | undefined;
  readonly flowId?: string | null | undefined;
  readonly operationId?: string | null | undefined;
  readonly authorizationUrl?: string | null | undefined;
  readonly url?: string | null | undefined;
  readonly message?: string | null | undefined;
  readonly interaction?: unknown;
}

export interface ProviderInstallStateLike {
  readonly phase?: string | undefined;
  readonly operationId?: string | null | undefined;
  readonly message?: string | null | undefined;
}

export interface T3ProviderAdminRpc {
  getServerConfig(): Promise<ProviderConfigSnapshot>;
  updateSettings(input: {
    readonly patch: Record<string, unknown>;
    readonly providerInstanceMutation:
      | { readonly operation: "remove"; readonly instanceId: ProviderInstanceId }
      | {
          readonly operation: "create" | "upsert";
          readonly instanceId: ProviderInstanceId;
          readonly instance: Record<string, unknown>;
        };
  }): Promise<unknown>;
  refreshProviders(input: {
    readonly instanceId?: ProviderInstanceId;
    readonly fresh?: boolean;
    readonly reloadSecrets?: boolean;
  }): Promise<unknown>;
  authStart(input: { readonly instanceId: ProviderInstanceId }): Promise<unknown>;
  authRespond?(input: {
    readonly instanceId: ProviderInstanceId;
    readonly flowId: string;
    readonly interactionId: string;
    readonly values: Readonly<Record<string, string>>;
  }): Promise<unknown>;
  authSubscribe?(
    input: { readonly instanceId: ProviderInstanceId },
    callbacks: {
      readonly onState: (state: ProviderAuthStateLike) => void;
      readonly onError?: (err: unknown) => void;
      readonly onComplete?: () => void;
    },
  ): () => void;
  authCancel(input: {
    readonly instanceId: ProviderInstanceId;
    readonly flowId: string;
  }): Promise<unknown>;
  authLogout(input: { readonly instanceId: ProviderInstanceId }): Promise<unknown>;
  installStart?(input: { readonly instanceId: ProviderInstanceId }): Promise<unknown>;
  installSubscribe?(
    input: { readonly instanceId: ProviderInstanceId },
    callbacks: {
      readonly onState: (state: ProviderInstallStateLike) => void;
      readonly onError?: (err: unknown) => void;
      readonly onComplete?: () => void;
    },
  ): () => void;
}

export interface T3ProviderAdmin extends Required<ProviderAdminCommandHandlers> {
  readonly providerIdByInstanceId: ReadonlyMap<string, string>;
  readonly providerModelsByInstanceId: ReadonlyMap<string, ReadonlyArray<ProviderModelDescriptor>>;
  isKnownDriver(driver: string): boolean;
  registerInstanceDriver(instanceId: string, driver: string): void;
  refreshProvider(instanceId: string): Promise<void>;
  updateProviderConfig(config: ProviderConfigSnapshot): void;
  applyServerConfigEvent(event: {
    readonly type: string;
    readonly config?: ProviderConfigSnapshot;
    readonly payload?: {
      readonly providers?: ProviderConfigSnapshot["providers"];
      readonly settings?: ProviderConfigSnapshot["settings"];
    };
  }): void;
  refreshProviderStatus(): Promise<void>;
  resolveValidatedProviderTarget(input: {
    readonly providerId: string;
    readonly instanceId?: string;
    readonly validateRequestedProvider?: boolean;
  }): {
    readonly resolvedInstanceId: string;
    readonly instanceId: ProviderInstanceId;
    readonly effectiveProviderId: string;
  };
  resolveLaunchModel(
    providerId: string,
    instanceId: string,
    selection: Pick<LaunchSelection, "model" | "thinking">,
  ): Promise<{ model: string; options?: { id: string; value: string }[] }>;
  assertModelAvailable(instanceId: string, requestedModel?: string): void;
  resolveModel(input: {
    readonly providerId: string;
    readonly instanceId?: string;
    readonly requestedModel?: string;
  }): string;
  dispose(): void;
}

function findCatalogDefaultModel(
  providerId: string,
  reportedModels?: ReadonlyArray<{ readonly slug?: unknown; readonly isDefault?: unknown }>,
): string | undefined {
  const reportedDefault = reportedModels?.find(
    (m) => m?.isDefault && typeof m.slug === "string" && m.slug.trim().length > 0,
  )?.slug;
  if (typeof reportedDefault === "string") {
    return reportedDefault.trim();
  }
  const driverDefault = DEFAULT_MODEL_BY_PROVIDER[providerId as ProviderDriverKind];
  if (driverDefault) {
    return driverDefault;
  }
  const firstReported = reportedModels?.find(
    (m) => typeof m?.slug === "string" && m.slug.trim().length > 0,
  )?.slug;
  return typeof firstReported === "string" ? firstReported.trim() : undefined;
}

export function resolveDefaultModelForProvider(input: {
  readonly providerId: string;
  readonly instanceId?: string;
  readonly requestedModel?: string;
  readonly providerModelsByInstanceId?: ReadonlyMap<string, ReadonlyArray<ProviderModelDescriptor>>;
}): string {
  const explicit = input.requestedModel?.trim();
  if (explicit) {
    return explicit;
  }
  const instanceKey = input.instanceId ?? input.providerId;
  const reportedModels = input.providerModelsByInstanceId?.get(instanceKey);
  return findCatalogDefaultModel(input.providerId, reportedModels) ?? DEFAULT_MODEL;
}

function resolveTargetInstance(input: ProviderTarget): {
  readonly resolvedInstanceId: string;
  readonly instanceId: ProviderInstanceId;
} {
  const resolvedInstanceId = input.instanceId ?? input.providerId;
  try {
    return {
      resolvedInstanceId,
      instanceId: ProviderInstanceId.make(resolvedInstanceId),
    };
  } catch (err: any) {
    throw new CompanionCommandError(
      "identity_mismatch",
      `Invalid provider instanceId "${resolvedInstanceId}": ${err?.message || String(err)}`,
    );
  }
}

export type ProviderAuthInteractionKind = ProviderAuthInteraction["type"];

export type CompanionProviderAuthInteractionHandling =
  | "browser_url"
  | "credentials_form"
  | "passive_status";

export const PROVIDER_AUTH_INTERACTION_HANDLING: Readonly<
  Record<ProviderAuthInteractionKind, CompanionProviderAuthInteractionHandling>
> = {
  browser: "browser_url",
  deviceCode: "browser_url",
  credentials: "credentials_form",
  terminal: "passive_status",
  plaintextStorage: "passive_status",
};

function extractAuthFlowId(state: unknown): string | undefined {
  if (!state || typeof state !== "object") return undefined;
  const candidate = state as { flowId?: unknown; operationId?: unknown };
  return typeof candidate.flowId === "string"
    ? candidate.flowId
    : typeof candidate.operationId === "string"
      ? candidate.operationId
      : undefined;
}

export function extractProviderAuthInteraction(
  state: unknown,
  fallbackFlowId?: string,
): CompanionProviderAuthInteraction | undefined {
  if (!state || typeof state !== "object") return undefined;
  const candidate = state as ProviderAuthStateLike;
  if (candidate.phase !== "waiting") return undefined;
  const raw = candidate.interaction;
  if (!raw || typeof raw !== "object") return undefined;
  const typed = raw as Partial<ProviderAuthInteraction>;
  if (
    typeof typed.type !== "string" ||
    !Object.hasOwn(PROVIDER_AUTH_INTERACTION_HANDLING, typed.type)
  ) {
    return undefined;
  }
  const interaction = raw as ProviderAuthInteraction;
  switch (interaction.type) {
    case "credentials": {
      const interactionId =
        typeof interaction.id === "string" && interaction.id.trim().length > 0
          ? interaction.id.trim()
          : undefined;
      if (!interactionId || !Array.isArray(interaction.fields)) return undefined;
      const fields: CompanionProviderAuthField[] = [];
      for (const rawField of interaction.fields) {
        if (!rawField || typeof rawField !== "object") continue;
        const field = rawField as { readonly name?: unknown; readonly label?: unknown; readonly secret?: unknown };
        const name = typeof field.name === "string" ? field.name.trim() : "";
        const label = typeof field.label === "string" ? field.label.trim() : "";
        if (!name || !label) continue;
        fields.push({
          name,
          label,
          ...(typeof field.secret === "boolean" ? { secret: field.secret } : {}),
        });
      }
      if (fields.length === 0) return undefined;
      const flowId = extractAuthFlowId(state) ?? fallbackFlowId ?? interactionId;
      const authorizationUrl = extractProviderAuthUrl(state);
      return {
        type: "credentials",
        flowId,
        interactionId,
        ...(authorizationUrl !== undefined ? { authorizationUrl } : {}),
        fields,
      };
    }
    case "browser":
    case "deviceCode":
    case "terminal":
    case "plaintextStorage":
      return undefined;
    default: {
      const _exhaustive: never = interaction;
      void _exhaustive;
      return undefined;
    }
  }
}

export function extractProviderAuthUrl(authState: unknown): string | undefined {
  if (!authState || typeof authState !== "object") return undefined;
  const candidate = authState as {
    authorizationUrl?: unknown;
    url?: unknown;
    interaction?: { url?: unknown } | null;
  };
  const raw =
    typeof candidate.authorizationUrl === "string" && candidate.authorizationUrl.trim() !== ""
      ? candidate.authorizationUrl
      : typeof candidate.interaction?.url === "string" && candidate.interaction.url.trim() !== ""
        ? candidate.interaction.url
        : typeof candidate.url === "string" && candidate.url.trim() !== ""
          ? candidate.url
          : undefined;
  return raw?.trim() || undefined;
}

function extractProviderModelStatuses(
  reportedModels: ReadonlyArray<any>,
): ReadonlyArray<CompanionProviderModelStatus> {
  const out: CompanionProviderModelStatus[] = [];
  for (const m of reportedModels) {
    if (!m || typeof m.slug !== "string") continue;
    const slug = m.slug.trim();
    if (slug.length === 0) continue;

    const name = typeof m.name === "string" && m.name.trim().length > 0
      ? sanitizeDisplayLabel(m.name.trim())
      : undefined;
    const shortName = typeof m.shortName === "string" && m.shortName.trim().length > 0
      ? sanitizeDisplayLabel(m.shortName.trim())
      : undefined;

    let thinkingLevels: CompanionProviderThinkingLevel[] | undefined;
    let defaultThinking: string | undefined;

    const descriptors = Array.isArray(m.capabilities?.optionDescriptors)
      ? m.capabilities.optionDescriptors
      : undefined;
    const control = descriptors?.find(isReasoningSelect);
    if (control) {
      const selectable = selectableProviderOptionChoices(control);
      if (selectable.length > 0) {
        thinkingLevels = selectable.map((choice) => ({
          id: String(choice.id),
          label: typeof choice.label === "string" && choice.label.trim().length > 0
            ? choice.label.trim()
            : String(choice.id),
          ...(choice.isDefault === true ? { isDefault: true } : {}),
        }));
        const explicitDefault = selectable.find((choice) => choice.isDefault === true)?.id;
        if (explicitDefault) {
          defaultThinking = String(explicitDefault);
        } else if (
          typeof control.currentValue === "string" &&
          selectable.some((choice) => choice.id === control.currentValue)
        ) {
          defaultThinking = control.currentValue;
        }
      }
    } else if (Array.isArray(m.thinkingLevels) && m.thinkingLevels.length > 0) {
      const normalized: CompanionProviderThinkingLevel[] = [];
      for (const lvl of m.thinkingLevels) {
        if (!lvl || typeof lvl.id !== "string" || lvl.id.trim().length === 0) continue;
        const id = lvl.id.trim();
        normalized.push({
          id,
          label: typeof lvl.label === "string" && lvl.label.trim().length > 0 ? lvl.label.trim() : id,
          ...(lvl.isDefault === true ? { isDefault: true } : {}),
        });
      }
      if (normalized.length > 0) {
        thinkingLevels = normalized;
        if (typeof m.defaultThinking === "string" && normalized.some((l) => l.id === m.defaultThinking)) {
          defaultThinking = m.defaultThinking;
        } else {
          defaultThinking = normalized.find((l) => l.isDefault === true)?.id;
        }
      }
    }

    out.push({
      slug,
      ...(name ? { name } : {}),
      ...(shortName ? { shortName } : {}),
      ...(m.isDefault === true ? { isDefault: true } : {}),
      ...(thinkingLevels ? { thinkingLevels } : {}),
      ...(defaultThinking ? { defaultThinking } : {}),
    });
  }
  return out;
}

export function mapServerProviderToCompanionStatus(
  provider: any,
  settingsInstance?: any,
): CompanionProviderStatus {
  const instanceId = String(
    provider.instanceId ?? provider.id ?? provider.driver ?? provider.providerId ?? "",
  );
  const providerId = String(provider.driver ?? provider.providerId ?? inferProviderId(instanceId));
  const setupMode: CompanionProviderSetupMode =
    settingsInstance?.config?.setupMode === "managed" || provider.setupMode === "managed"
      ? "managed"
      : "existing";
  const enabled = settingsInstance?.enabled !== false && isProviderEnabled(provider);

  let isRateLimited = false;
  let rateLimitResetAt: string | undefined = undefined;

  const exhausted = exhaustedUsageWindow(provider, Date.now());
  if (exhausted) {
    isRateLimited = true;
    rateLimitResetAt = exhausted.resetsAt ?? undefined;
  } else if (provider.rateLimitResetAt && Date.parse(provider.rateLimitResetAt) > Date.now()) {
    isRateLimited = true;
    rateLimitResetAt = String(provider.rateLimitResetAt);
  } else if (provider.status === "warning" && /rate.?limit|quota/i.test(provider.message ?? "")) {
    isRateLimited = true;
  }

  let status: CompanionProviderStatusKind = "ready";
  if (!enabled) {
    status = "disabled";
  } else if (provider.installed === false) {
    status = "unconfigured";
  } else if (provider.status === "error") {
    status = "error";
  } else if (provider.auth?.status === "unauthenticated" || provider.status === "unauthenticated") {
    status = "unauthenticated";
  } else if (isRateLimited || provider.status === "rate_limited") {
    status = "rate_limited";
  } else if (provider.status === "warning" && provider.auth?.status === "unknown") {
    status = "unauthenticated";
  } else if (provider.status === "unconfigured") {
    status = "unconfigured";
  } else {
    status = "ready";
  }

  let authMethod: CompanionAuthMethod | undefined = undefined;
  if (provider.authMethod) {
    authMethod = provider.authMethod;
  } else {
    const authType = provider.auth?.type;
    if (authType === "chatgpt" || authType === "chatgptAuthTokens") {
      authMethod = "chatgpt";
    } else if (
      authType === "apiKey" ||
      authType === "api_key" ||
      authType === "gemini-api-key" ||
      authType === "agent-platform"
    ) {
      authMethod = "api_key";
    } else if (
      authType === "oauth" ||
      authType === "browser" ||
      authType === "oauth-personal" ||
      authType === "oauth-business"
    ) {
      authMethod = "oauth";
    } else if (authType === "cli" || authType === "terminal") {
      authMethod = "cli";
    } else if (setupMode === "managed" || provider.setup?.canAuthenticate === true) {
      authMethod = "oauth";
    } else {
      authMethod = "cli";
    }
  }

  const accountLabel =
    provider.accountLabel ??
    provider.auth?.email ??
    provider.auth?.label ??
    provider.auth?.profileId ??
    provider.displayName ??
    (setupMode === "managed" ? "Managed" : "CLI Login");

  const label =
    provider.displayName ??
    provider.label ??
    settingsInstance?.displayName;

  const installed = typeof provider.installed === "boolean" ? provider.installed : undefined;

  const reportedModels: ReadonlyArray<any> = Array.isArray(provider.models) ? provider.models : [];
  const projectedModels = extractProviderModelStatuses(reportedModels);
  const reportedDefaultModel =
    typeof provider.defaultModel === "string" && provider.defaultModel.trim().length > 0
      ? provider.defaultModel.trim()
      : findCatalogDefaultModel(providerId, reportedModels);

  return {
    instanceId,
    providerId,
    ...(label ? { label: sanitizeDisplayLabel(String(label)) } : {}),
    setupMode,
    supportsSetupMode: supportsSetupMode(providerId),
    enabled,
    status,
    ...(installed !== undefined ? { installed } : {}),
    ...(authMethod !== undefined ? { authMethod } : {}),
    ...(accountLabel !== undefined ? { accountLabel } : {}),
    ...(enabled && provider.message ? { message: String(provider.message) } : {}),
    ...(reportedDefaultModel ? { defaultModel: reportedDefaultModel } : {}),
    ...(projectedModels.length > 0 ? { models: projectedModels } : {}),
    ...(provider.auth?.subscriptionSharing !== undefined
      ? { subscriptionSharing: provider.auth.subscriptionSharing }
      : provider.subscriptionSharing !== undefined
        ? { subscriptionSharing: provider.subscriptionSharing }
        : {}),
    ...(status === "rate_limited" && rateLimitResetAt ? { rateLimitResetAt } : {}),
  };
}

export function mapServerProvidersToCompanionStatuses(
  config: ProviderConfigSnapshot | undefined,
): ReadonlyArray<CompanionProviderStatus> {
  if (!config) return [];
  const instances = config.settings.providerInstances;
  const reported = config.providers;
  const statuses = reported.map((provider) =>
    mapServerProviderToCompanionStatus(provider, instances[provider.instanceId]),
  );
  const reportedIds = new Set(statuses.map((provider) => provider.instanceId));
  for (const [instanceId, instance] of Object.entries(instances)) {
    if (reportedIds.has(instanceId)) continue;
    statuses.push(mapServerProviderToCompanionStatus({
      instanceId,
      driver: instance.driver,
      status: "unconfigured",
    }, instance));
  }
  return statuses;
}

function buildProviderConfigObject(
  input: ProviderInstanceLaunchConfig & { readonly config?: Readonly<Record<string, unknown>> },
): Record<string, unknown> {
  return {
    ...(input.config ?? {}),
    ...(input.setupMode !== undefined ? { setupMode: input.setupMode } : {}),
    ...(input.binaryPath ? { binaryPath: input.binaryPath } : {}),
    ...(input.homePath ? { homePath: input.homePath } : {}),
    ...(input.shadowHomePath ? { shadowHomePath: input.shadowHomePath } : {}),
    ...(input.launchArgs ? { launchArgs: input.launchArgs } : {}),
  };
}

export function createT3ProviderAdmin(options: {
  readonly rpc: T3ProviderAdminRpc;
  readonly getPublishedProviders: () => ReadonlyArray<CompanionProviderStatus> | undefined;
  readonly publishProviders: (
    providers: ReadonlyArray<CompanionProviderStatus>,
    statusOptions?: { readonly providerStatusSource?: ProviderStatusSource },
  ) => void;
  readonly launchBrowser?: (url: string) => void;
}): T3ProviderAdmin {
  const { rpc, getPublishedProviders, publishProviders } = options;
  const launchBrowser = options.launchBrowser ?? launchDesktopBrowser;

  const providerIdByInstanceId = new Map<string, string>();
  const providerModelsByInstanceId = new Map<string, ReadonlyArray<ProviderModelDescriptor>>();
  const knownEngineDrivers = new Set<string>(SUPPORTED_START_PROVIDERS);
  const authFlowIdsByInstance = new Map<string, string>();
  const authSubscriptionsByInstance = new Map<string, () => void>();
  const installSubscriptionsByInstance = new Map<string, () => void>();
  const transientMessageByInstance = new Map<string, string>();
  const authInteractionByInstance = new Map<string, CompanionProviderAuthInteraction>();

  let providerConfig: ProviderConfigSnapshot | undefined;
  let providerConfigVersion = 0;
  let confirmedProvidersVersion = 0;
  let quotaResetTimer: ReturnType<typeof setTimeout> | undefined;
  let lastPublishedSource: ProviderStatusSource | undefined;
  let disposed = false;

  const stopSubscription = (map: Map<string, () => void>, instanceKey: string): void => {
    const unsubscribe = map.get(instanceKey);
    if (unsubscribe) {
      map.delete(instanceKey);
      try {
        unsubscribe();
      } catch {
        // Best-effort cleanup
      }
    }
  };

  const clearAllSubscriptions = (map: Map<string, () => void>): void => {
    for (const instanceKey of Array.from(map.keys())) {
      stopSubscription(map, instanceKey);
    }
  };

  const publishProviderStatus = (source: ProviderStatusSource, force = false): void => {
    if (quotaResetTimer) clearTimeout(quotaResetTimer);
    quotaResetTimer = undefined;
    if (disposed || !providerConfig) return;
    const baseProviders = mapServerProvidersToCompanionStatuses(providerConfig);
    const providers =
      transientMessageByInstance.size === 0 && authInteractionByInstance.size === 0
        ? baseProviders
        : baseProviders.map((provider) => {
            if (!provider.enabled || provider.status === "ready" || provider.status === "rate_limited") {
              transientMessageByInstance.delete(provider.instanceId);
              authInteractionByInstance.delete(provider.instanceId);
              return provider;
            }
            const overlay = transientMessageByInstance.get(provider.instanceId);
            const authInteraction = authInteractionByInstance.get(provider.instanceId);
            if (overlay === undefined && authInteraction === undefined) return provider;
            return {
              ...provider,
              ...(overlay !== undefined ? { message: overlay } : {}),
              ...(authInteraction !== undefined ? { authInteraction } : {}),
            };
          });
    const currentProviders = getPublishedProviders();
    const shouldPublish =
      force ||
      !currentProviders ||
      JSON.stringify(providers) !== JSON.stringify(currentProviders) ||
      (source === "confirmed" && lastPublishedSource !== "confirmed");
    if (shouldPublish) {
      lastPublishedSource = source;
      publishProviders(providers, { providerStatusSource: source });
    }
    // Re-evaluate cached windows at their reset boundary even if the engine emits no event.
    // Mark timer-only updates as "clock" so snooze recovery waits for confirmed readiness.
    const resets = providers.flatMap((provider) => {
      const at = provider.rateLimitResetAt ? Date.parse(provider.rateLimitResetAt) : NaN;
      return Number.isFinite(at) ? [at] : [];
    });
    if (resets.length > 0) {
      const delay = Math.max(1, Math.min(Math.min(...resets) - Date.now(), 2_147_483_647));
      quotaResetTimer = setTimeout(() => publishProviderStatus("clock"), delay);
      quotaResetTimer.unref();
    }
  };

  const setTransientMessage = (instanceKey: string, message: string | undefined): void => {
    if (message && message.trim().length > 0) {
      transientMessageByInstance.set(instanceKey, message.trim());
    } else {
      transientMessageByInstance.delete(instanceKey);
    }
    publishProviderStatus("clock");
  };

  const setAuthInteraction = (
    instanceKey: string,
    interaction: CompanionProviderAuthInteraction | undefined,
  ): void => {
    if (interaction) {
      authInteractionByInstance.set(instanceKey, interaction);
    } else {
      authInteractionByInstance.delete(instanceKey);
    }
    publishProviderStatus("clock");
  };

  const clearAuthUiState = (instanceKey: string, message?: string): void => {
    authInteractionByInstance.delete(instanceKey);
    if (message && message.trim().length > 0) {
      transientMessageByInstance.set(instanceKey, message.trim());
    } else {
      transientMessageByInstance.delete(instanceKey);
    }
    publishProviderStatus("clock");
  };

  const updateProviderConfig = (
    config: ProviderConfigSnapshot,
    source: ProviderStatusSource = "confirmed",
    force = false,
  ): void => {
    providerConfig = config;
    providerConfigVersion += 1;
    if (source === "confirmed") {
      confirmedProvidersVersion += 1;
    }
    providerIdByInstanceId.clear();
    providerModelsByInstanceId.clear();
    for (const [id, instance] of Object.entries(config.settings.providerInstances)) {
      providerIdByInstanceId.set(id, instance.driver);
      knownEngineDrivers.add(instance.driver);
    }
    for (const provider of config.providers) {
      const instanceKey = String(provider.instanceId);
      providerIdByInstanceId.set(instanceKey, provider.driver);
      knownEngineDrivers.add(provider.driver);
      if (provider.models?.length) {
        const models: ProviderModelDescriptor[] = [];
        for (const m of provider.models) {
          if (typeof m?.slug === "string" && m.slug.trim().length > 0) {
            const control = m.capabilities?.optionDescriptors?.find(isReasoningSelect);
            const selectableLevels = control
              ? selectableProviderOptionChoices(control).map((choice) => choice.id)
              : [];
            models.push({
              ...(control && selectableLevels.length > 0
                ? { thinking: { id: control.id, levels: selectableLevels } }
                : {}),
              slug: m.slug.trim(),
              ...(m.isDefault === true ? { isDefault: true } : {}),
            });
          }
        }
        if (models.length > 0) {
          providerModelsByInstanceId.set(instanceKey, models);
        }
      }
    }
    publishProviderStatus(source, force);
  };

  const refreshProviderStatus = async (force = false): Promise<void> => {
    const version = providerConfigVersion;
    const providersVersion = confirmedProvidersVersion;
    try {
      const config = await rpc.getServerConfig();
      // An in-flight admin refresh must not replace a newer stream update or revive disposal.
      if (disposed) return;
      if (version === providerConfigVersion) {
        updateProviderConfig(config, "confirmed", force);
      } else if (providersVersion === confirmedProvidersVersion) {
        // Only a settings-only ("clock") update intervened; keep newer settings with fresh confirmed providers.
        updateProviderConfig(
          providerConfig ? { ...config, settings: providerConfig.settings } : config,
          "confirmed",
          force,
        );
      } else if (force) {
        publishProviderStatus("confirmed", true);
      }
    } catch {
      // Keep the last observed providers; the engine streams own connection state.
    }
  };

  const mutateProviderInstance = async (
    input: MutateProviderInstanceInput,
  ): Promise<{
    readonly operation: "create" | "upsert" | "remove";
    readonly providerId?: string;
    readonly instanceId: string;
  }> => {
    const trimmedInstanceId = input.instanceId.trim();
    let instanceId: ProviderInstanceId;
    try {
      instanceId = ProviderInstanceId.make(trimmedInstanceId);
    } catch (err: any) {
      throw new CompanionCommandError(
        "identity_mismatch",
        `Invalid provider instanceId "${trimmedInstanceId}": ${err?.message || String(err)}`,
      );
    }

    if (input.operation === "remove") {
      try {
        await rpc.updateSettings({
          patch: {},
          providerInstanceMutation: {
            operation: "remove",
            instanceId,
          },
        });
        providerIdByInstanceId.delete(trimmedInstanceId);
        authFlowIdsByInstance.delete(trimmedInstanceId);
        try {
          await rpc.refreshProviders({ reloadSecrets: true });
        } catch {
          /* Refresh error is non-fatal */
        }
      } catch (err: any) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Failed to remove provider instance ${trimmedInstanceId}: ${redactSecrets(err?.message || String(err))}`,
        );
      }
      await refreshProviderStatus();
      return {
        operation: "remove",
        instanceId: trimmedInstanceId,
      };
    }

    const trimmedProviderId = input.providerId.trim();
    // Check both incoming forms before merging with any stored legacy settings.
    const mergedConfig = buildProviderConfigObject(input);
    if (Object.hasOwn(mergedConfig, "setupMode") && !supportsSetupMode(trimmedProviderId)) {
      throw new CompanionCommandError("capability_unavailable", "Only Codex supports setup mode.");
    }
    let driver: ProviderDriverKind;
    try {
      driver = ProviderDriverKind.make(trimmedProviderId);
    } catch (err: any) {
      throw new CompanionCommandError(
        "identity_mismatch",
        `Invalid provider driver "${trimmedProviderId}": ${err?.message || String(err)}`,
      );
    }

    const environmentEntries = input.environment?.map((entry) => {
      const trimmedName = entry.name.trim();
      try {
        return {
          name: ProviderInstanceEnvironmentVariableName.make(trimmedName),
          value: entry.value,
          sensitive: entry.sensitive ?? true,
        };
      } catch (err: any) {
        throw new CompanionCommandError(
          "identity_mismatch",
          `Invalid environment variable name "${trimmedName}": ${err?.message || String(err)}`,
        );
      }
    });

    const trimmedDisplayName = input.displayName?.trim();
    const trimmedAccentColor = input.accentColor?.trim();
    try {
      // Native upsert replaces the whole envelope. Read current settings at mutation time
      // and echo redacted secret markers/references so the engine retains their values.
      const current =
        input.operation === "upsert"
          ? (await rpc.getServerConfig()).settings.providerInstances[instanceId]
          : undefined;
      const currentConfig = current?.config;
      const config =
        Object.keys(mergedConfig).length > 0
          ? {
              ...(currentConfig && typeof currentConfig === "object" && !Array.isArray(currentConfig)
                ? currentConfig
                : {}),
              ...mergedConfig,
            }
          : currentConfig;
      await rpc.updateSettings({
        patch: {},
        providerInstanceMutation: {
          operation: input.operation,
          instanceId,
          instance: {
            ...current,
            driver,
            ...(trimmedDisplayName ? { displayName: trimmedDisplayName } : {}),
            ...(trimmedAccentColor ? { accentColor: trimmedAccentColor } : {}),
            ...(input.enabled !== undefined ? { enabled: input.enabled } : {}),
            ...(environmentEntries !== undefined ? { environment: environmentEntries } : {}),
            ...(config !== undefined ? { config } : {}),
          },
        },
      });
      providerIdByInstanceId.set(trimmedInstanceId, driver);
      if (input.enabled === false) {
        stopSubscription(authSubscriptionsByInstance, trimmedInstanceId);
        stopSubscription(installSubscriptionsByInstance, trimmedInstanceId);
        transientMessageByInstance.delete(trimmedInstanceId);
      }
      try {
        await rpc.refreshProviders({
          instanceId,
          fresh: true,
          reloadSecrets: true,
        });
      } catch {
        /* Refresh error is non-fatal */
      }
    } catch (err: any) {
      throw new CompanionCommandError(
        "capability_unavailable",
        `Failed to ${input.operation} provider instance ${trimmedInstanceId}: ${redactSecrets(err?.message || String(err))}`,
      );
    }
    await refreshProviderStatus();
    return {
      operation: input.operation,
      providerId: driver,
      instanceId: trimmedInstanceId,
    };
  };

  const configureProvider: NonNullable<ProviderAdminCommandHandlers["configureProvider"]> = async (
    input,
  ) => {
    const resolvedInstanceId = input.instanceId ?? input.providerId ?? "codex";
    let config: ProviderConfigSnapshot;
    try {
      config = await rpc.getServerConfig();
    } catch (err: any) {
      throw new CompanionCommandError(
        "capability_unavailable",
        `Failed to configure provider ${input.providerId}: ${redactSecrets(err?.message || String(err))}`,
      );
    }

    const { providerId } = resolveProviderAdminTarget(input, [
      ...Object.entries(config.settings.providerInstances).map(([id, instance]) => ({
        instanceId: id,
        providerId: instance.driver,
      })),
      ...config.providers.map((provider) => ({
        instanceId: String(provider.instanceId),
        providerId: provider.driver,
      })),
    ]);
    const existing = config.settings.providerInstances[resolvedInstanceId as ProviderInstanceId];

    await mutateProviderInstance({
      operation: "upsert",
      instanceId: resolvedInstanceId,
      providerId,
      ...(existing === undefined ? { enabled: true } : {}),
      setupMode: input.setupMode,
      ...(input.binaryPath ? { binaryPath: input.binaryPath } : {}),
      ...(input.homePath ? { homePath: input.homePath } : {}),
      ...(input.shadowHomePath ? { shadowHomePath: input.shadowHomePath } : {}),
      ...(input.launchArgs ? { launchArgs: input.launchArgs } : {}),
    });

    return { setupMode: input.setupMode, instanceId: resolvedInstanceId };
  };

  const isActiveAuthPhase = (phase: unknown): boolean =>
    phase === "starting" || phase === "waiting" || phase === "verifying";

  const isTerminalAuthPhase = (phase: unknown): boolean =>
    phase === "succeeded" || phase === "failed" || phase === "cancelled";

  const startAuthFlow = async (
    resolvedInstanceId: string,
    instanceId: ProviderInstanceId,
  ): Promise<{ readonly authUrl?: string; readonly instanceId: string }> => {
    stopSubscription(authSubscriptionsByInstance, resolvedInstanceId);
    clearAuthUiState(resolvedInstanceId);
    const authState: any = await rpc.authStart({ instanceId });
    let authUrl: string | undefined;
    let launchedUrl: string | undefined;
    let initialPhase: string | undefined;
    if (authState && typeof authState === "object") {
      const flowId = extractAuthFlowId(authState);
      if (flowId) {
        authFlowIdsByInstance.set(resolvedInstanceId, flowId);
      }
      initialPhase = typeof authState.phase === "string" ? authState.phase : undefined;
      authUrl = extractProviderAuthUrl(authState);
      if (authUrl) {
        launchedUrl = authUrl;
        launchBrowser(authUrl);
      }
      setAuthInteraction(resolvedInstanceId, extractProviderAuthInteraction(authState, flowId));
      if (isActiveAuthPhase(initialPhase) && typeof authState.message === "string" && authState.message.trim()) {
        setTransientMessage(resolvedInstanceId, authState.message);
      }
    }

    if (
      rpc.authSubscribe &&
      !disposed &&
      (isActiveAuthPhase(initialPhase) || (!authUrl && !isTerminalAuthPhase(initialPhase) && initialPhase !== "idle"))
    ) {
      const unsubscribe = rpc.authSubscribe(
        { instanceId },
        {
          onState: (state) => {
            if (disposed) {
              stopSubscription(authSubscriptionsByInstance, resolvedInstanceId);
              return;
            }
            const nextFlowId = extractAuthFlowId(state);
            if (nextFlowId) {
              authFlowIdsByInstance.set(resolvedInstanceId, nextFlowId);
            }
            const nextUrl = extractProviderAuthUrl(state);
            if (nextUrl && nextUrl !== launchedUrl) {
              launchedUrl = nextUrl;
              launchBrowser(nextUrl);
            }
            if (isActiveAuthPhase(state.phase)) {
              setAuthInteraction(
                resolvedInstanceId,
                extractProviderAuthInteraction(state, nextFlowId ?? authFlowIdsByInstance.get(resolvedInstanceId)),
              );
              if (typeof state.message === "string" && state.message.trim()) {
                setTransientMessage(resolvedInstanceId, state.message);
              }
              return;
            }
            if (isTerminalAuthPhase(state.phase)) {
              stopSubscription(authSubscriptionsByInstance, resolvedInstanceId);
              authFlowIdsByInstance.delete(resolvedInstanceId);
              const failMessage =
                state.phase === "failed" && typeof state.message === "string" && state.message.trim()
                  ? state.message.trim()
                  : undefined;
              clearAuthUiState(resolvedInstanceId, failMessage);
              void refreshProviderStatus();
            }
          },
          onError: () => {
            stopSubscription(authSubscriptionsByInstance, resolvedInstanceId);
            clearAuthUiState(resolvedInstanceId);
            void refreshProviderStatus();
          },
          onComplete: () => {
            stopSubscription(authSubscriptionsByInstance, resolvedInstanceId);
          },
        },
      );
      authSubscriptionsByInstance.set(resolvedInstanceId, unsubscribe);
    }

    await refreshProviderStatus();
    return { ...(authUrl !== undefined ? { authUrl } : {}), instanceId: resolvedInstanceId };
  };

  const authStart: NonNullable<ProviderAdminCommandHandlers["authStart"]> = async (input) => {
    const { resolvedInstanceId, instanceId } = resolveTargetInstance(input);
    setTransientMessage(resolvedInstanceId, undefined);
    try {
      let config = providerConfig;
      if (!config) {
        try {
          config = await rpc.getServerConfig();
          if (!disposed) updateProviderConfig(config);
        } catch {
          // Proceed directly to authStart if config fetch fails.
        }
      }

      if (config) {
        const settingsInstance = config.settings.providerInstances[instanceId];
        const reportedProvider = config.providers.find(
          (provider) => String(provider.instanceId) === resolvedInstanceId,
        );
        const driver = String(
          reportedProvider?.driver ?? settingsInstance?.driver ?? input.providerId,
        );
        const isDisabled =
          settingsInstance?.enabled === false ||
          reportedProvider?.enabled === false ||
          reportedProvider?.status === "disabled";
        if (isDisabled) {
          await mutateProviderInstance({
            operation: "upsert",
            instanceId: resolvedInstanceId,
            providerId: driver,
            enabled: true,
          });
          config = providerConfig ?? config;
        }

        const refreshedSettings = config.settings.providerInstances[instanceId];
        const refreshedProvider = config.providers.find(
          (provider) => String(provider.instanceId) === resolvedInstanceId,
        ) as
          | {
              readonly installed?: boolean;
              readonly setup?: { readonly canInstall?: boolean };
            }
          | undefined;
        const customBinaryPath =
          typeof (refreshedSettings?.config as { readonly binaryPath?: unknown } | undefined)
            ?.binaryPath === "string" &&
          String(
            (refreshedSettings?.config as { readonly binaryPath?: unknown }).binaryPath,
          ).trim().length > 0;

        if (
          refreshedProvider?.installed === false &&
          refreshedProvider.setup?.canInstall === true &&
          !customBinaryPath &&
          rpc.installStart &&
          rpc.installSubscribe
        ) {
          stopSubscription(installSubscriptionsByInstance, resolvedInstanceId);
          const installState: any = await rpc.installStart({ instanceId });
          if (installState?.phase === "succeeded") {
            try {
              await rpc.refreshProviders({ instanceId, fresh: true });
            } catch {
              // Non-fatal
            }
            return await startAuthFlow(resolvedInstanceId, instanceId);
          }
          setTransientMessage(
            resolvedInstanceId,
            typeof installState?.message === "string" && installState.message.trim()
              ? installState.message
              : "Installing provider runtime...",
          );
          const unsubscribeInstall = rpc.installSubscribe(
            { instanceId },
            {
              onState: (state) => {
                if (disposed) {
                  stopSubscription(installSubscriptionsByInstance, resolvedInstanceId);
                  return;
                }
                if (
                  state.phase === "downloading" ||
                  state.phase === "extracting" ||
                  state.phase === "verifying"
                ) {
                  if (typeof state.message === "string" && state.message.trim()) {
                    setTransientMessage(resolvedInstanceId, state.message);
                  }
                  return;
                }
                if (state.phase === "succeeded") {
                  stopSubscription(installSubscriptionsByInstance, resolvedInstanceId);
                  setTransientMessage(resolvedInstanceId, "Starting sign-in...");
                  void (async () => {
                    try {
                      await rpc.refreshProviders({ instanceId, fresh: true });
                    } catch {
                      // Non-fatal
                    }
                    try {
                      await startAuthFlow(resolvedInstanceId, instanceId);
                    } catch (err: any) {
                      setTransientMessage(
                        resolvedInstanceId,
                        redactSecrets(err?.message || "Failed to start sign-in after install."),
                      );
                    }
                  })();
                  return;
                }
                if (state.phase === "failed" || state.phase === "cancelled") {
                  stopSubscription(installSubscriptionsByInstance, resolvedInstanceId);
                  setTransientMessage(
                    resolvedInstanceId,
                    state.phase === "failed" && typeof state.message === "string" && state.message.trim()
                      ? state.message.trim()
                      : undefined,
                  );
                  void refreshProviderStatus();
                }
              },
              onError: () => {
                stopSubscription(installSubscriptionsByInstance, resolvedInstanceId);
                setTransientMessage(resolvedInstanceId, undefined);
                void refreshProviderStatus();
              },
              onComplete: () => {
                stopSubscription(installSubscriptionsByInstance, resolvedInstanceId);
              },
            },
          );
          installSubscriptionsByInstance.set(resolvedInstanceId, unsubscribeInstall);
          await refreshProviderStatus();
          return { instanceId: resolvedInstanceId };
        }
      }

      return await startAuthFlow(resolvedInstanceId, instanceId);
    } catch (err: any) {
      throw new CompanionCommandError(
        "capability_unavailable",
        `Failed to start provider auth: ${err?.message || String(err)}`,
      );
    }
  };

  const authRespond: NonNullable<ProviderAdminCommandHandlers["authRespond"]> = async (input) => {
    const { resolvedInstanceId, instanceId } = resolveTargetInstance(input);
    if (!rpc.authRespond) {
      throw new CompanionCommandError(
        "capability_unavailable",
        "Connected engine does not support interactive authentication responses.",
      );
    }
    const activeInteraction = authInteractionByInstance.get(resolvedInstanceId);
    const flowId = input.flowId?.trim() || activeInteraction?.flowId || authFlowIdsByInstance.get(resolvedInstanceId);
    if (!flowId) {
      throw new CompanionCommandError(
        "capability_unavailable",
        "No active sign-in flow for this provider. Click Sign In again.",
      );
    }
    const interactionId = input.interactionId?.trim() || activeInteraction?.interactionId || flowId;
    try {
      const nextState: any = await rpc.authRespond({
        instanceId,
        flowId,
        interactionId,
        values: input.values,
      });
      setAuthInteraction(resolvedInstanceId, undefined);
      if (
        nextState &&
        typeof nextState === "object" &&
        typeof nextState.message === "string" &&
        nextState.message.trim()
      ) {
        setTransientMessage(resolvedInstanceId, nextState.message);
      }
      return { instanceId: resolvedInstanceId };
    } catch (err: any) {
      throw new CompanionCommandError(
        "capability_unavailable",
        err?.message || String(err) || "Could not submit authentication code.",
      );
    }
  };

  const authCancel: NonNullable<ProviderAdminCommandHandlers["authCancel"]> = async (input) => {
    const { resolvedInstanceId, instanceId } = resolveTargetInstance(input);
    try {
      stopSubscription(authSubscriptionsByInstance, resolvedInstanceId);
      stopSubscription(installSubscriptionsByInstance, resolvedInstanceId);
      clearAuthUiState(resolvedInstanceId);
      const flowId = authFlowIdsByInstance.get(resolvedInstanceId);
      if (flowId) {
        await rpc.authCancel({ instanceId, flowId });
        authFlowIdsByInstance.delete(resolvedInstanceId);
      }
      await refreshProviderStatus();
    } catch (err: any) {
      throw new CompanionCommandError(
        "capability_unavailable",
        `Failed to cancel provider auth: ${err?.message || String(err)}`,
      );
    }
  };

  const authLogout: NonNullable<ProviderAdminCommandHandlers["authLogout"]> = async (input) => {
    const { resolvedInstanceId, instanceId } = resolveTargetInstance(input);
    try {
      stopSubscription(authSubscriptionsByInstance, resolvedInstanceId);
      stopSubscription(installSubscriptionsByInstance, resolvedInstanceId);
      clearAuthUiState(resolvedInstanceId);
      await rpc.authLogout({ instanceId });
      authFlowIdsByInstance.delete(resolvedInstanceId);
      await refreshProviderStatus();
    } catch (err: any) {
      throw new CompanionCommandError(
        "capability_unavailable",
        `Failed to logout provider: ${err?.message || String(err)}`,
      );
    }
  };

  const resolveValidatedProviderTarget: T3ProviderAdmin["resolveValidatedProviderTarget"] = (
    input,
  ) => {
    const resolved = resolveTargetInstance({
      providerId: input.providerId,
      ...(input.instanceId !== undefined ? { instanceId: input.instanceId } : {}),
    });
    const registeredDriver = providerIdByInstanceId.get(resolved.resolvedInstanceId);
    if (
      registeredDriver !== undefined &&
      input.validateRequestedProvider !== false &&
      knownEngineDrivers.has(input.providerId) &&
      input.providerId !== registeredDriver
    ) {
      throw new CompanionCommandError(
        "identity_mismatch",
        `Provider instance "${resolved.resolvedInstanceId}" uses driver "${registeredDriver}", not "${input.providerId}".`,
      );
    }
    const effectiveProviderId =
      registeredDriver &&
      (!knownEngineDrivers.has(input.providerId) || input.validateRequestedProvider === false)
        ? registeredDriver
        : input.providerId;
    return {
      ...resolved,
      effectiveProviderId,
    };
  };

  return {
    providerIdByInstanceId,
    providerModelsByInstanceId,
    isKnownDriver: (driver: string) => knownEngineDrivers.has(driver),
    registerInstanceDriver: (instanceId: string, driver: string) => {
      providerIdByInstanceId.set(instanceId, driver);
      knownEngineDrivers.add(driver);
    },
    updateProviderConfig,
    applyServerConfigEvent: (event) => {
      if (event.type === "snapshot" && event.config) {
        updateProviderConfig(event.config, "confirmed");
      } else if (event.type === "providerStatuses" && providerConfig && event.payload?.providers) {
        updateProviderConfig({ ...providerConfig, providers: event.payload.providers }, "confirmed");
      } else if (event.type === "settingsUpdated" && providerConfig && event.payload?.settings) {
        updateProviderConfig({ ...providerConfig, settings: event.payload.settings }, "clock");
      }
    },
    refreshProviderStatus,
    async refreshProvider(instanceId: string): Promise<void> {
      const trimmed = instanceId.trim();
      if (!trimmed || disposed) return;
      await rpc.refreshProviders({
        instanceId: ProviderInstanceId.make(trimmed),
        fresh: true,
      });
      await refreshProviderStatus(true);
    },
    resolveValidatedProviderTarget,
    async resolveLaunchModel(providerId, instanceId, selection) {
      if (selection.thinking && !providerModelsByInstanceId.has(instanceId)) {
        await refreshProviderStatus();
      }
      const model = resolveDefaultModelForProvider({
        providerId,
        instanceId,
        providerModelsByInstanceId,
        ...(selection.model ? { requestedModel: selection.model } : {}),
      });
      const option = resolveThinkingOption(providerModelsByInstanceId.get(instanceId), model, selection.thinking);
      return option ? { model, options: [option] } : { model };
    },
    assertModelAvailable: (instanceId: string, requestedModel?: string) => {
      const slug = requestedModel?.trim();
      if (!slug) return;
      const reportedModels = providerModelsByInstanceId.get(instanceId);
      if (reportedModels && reportedModels.length > 0 && !reportedModels.some((m) => m.slug === slug)) {
        throw new CompanionCommandError(
          "capability_unavailable",
          `Selected model "${slug}" is no longer available on "${instanceId}".`,
        );
      }
    },
    resolveModel: (input) =>
      resolveDefaultModelForProvider({
        ...input,
        providerModelsByInstanceId,
      }),
    configureProvider,
    mutateProviderInstance,
    authStart,
    authRespond,
    authCancel,
    authLogout,
    dispose: () => {
      disposed = true;
      clearAllSubscriptions(authSubscriptionsByInstance);
      clearAllSubscriptions(installSubscriptionsByInstance);
      transientMessageByInstance.clear();
      authInteractionByInstance.clear();
      if (quotaResetTimer) {
        clearTimeout(quotaResetTimer);
        quotaResetTimer = undefined;
      }
    },
  };
}
