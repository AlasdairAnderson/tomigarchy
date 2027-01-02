import * as fs from "node:fs";
import * as path from "node:path";

export const UPSTREAM_REPO_URL = "https://github.com/pingdotgg/t3code";

export const HEADLESS_ROOT_ENTRIES = [
  ".gitignore",
  ".pnpmfile.cjs",
  "LICENSE",
  "README.md",
  "package.json",
  "patches",
  "pnpm-lock.yaml",
  "pnpm-workspace.yaml",
  "third-party-licenses",
  "third-party-licenses.config.json",
  "tsconfig.base.json",
  "tsconfig.effect.json",
];

export const HEADLESS_SCOPE = ["apps/server", "packages/*", "scripts/lib"];

export const EXCLUDED_PATHS = [
  "apps/desktop",
  "apps/web",
  "apps/mobile",
  "apps/mobile-nitro",
  "apps/marketing",
  "apps/docs",
  "evals",
  "infra",
];

export const TOMIGARCHY_OVERLAY_SUMMARY = [
  "Workspace wiring: headless-only workspace scripts, companion workspace package, and @t3tools/web dependency removal",
  "Tier 1 (functional isolation & primary identity): TOMIGARCHY_* env vars, isolated XDG config/data/state/cache roots, tomigarchy:// deep links, and Tomigarchy OAuth/MCP/Codex/Antigravity client identity",
  "Tier 2 (branding hygiene): Tomigarchy branding in startup/auth logs, provider status messages, fallback git metadata, and secondary provider clientInfo headers",
];

export class OverlayConflictError extends Error {
  constructor(message, conflicts = []) {
    super(message);
    this.name = "OverlayConflictError";
    this.conflicts = conflicts;
  }
}

/**
 * Declarative Workspace + Tier 1 + Tier 2 exact-match overlay rules.
 * Every replacement validates its exact expected match count and fails loudly on upstream drift.
 */
export const TEXT_OVERLAY_RULES = [
  // --- Workspace wiring ---
  {
    tier: "workspace",
    file: "apps/server/package.json",
    description: "Remove excluded @t3tools/web devDependency from headless server package",
    replacements: [{ find: '    "@t3tools/web": "workspace:*",\n', replace: "" }],
  },
  {
    tier: "workspace",
    file: "apps/server/vite.config.ts",
    description: "Remove @t3tools/web#build task dependency from headless server build",
    replacements: [{ find: '          dependsOn: ["@t3tools/web#build"],\n', replace: "" }],
  },
  {
    tier: "workspace",
    file: "apps/server/tsconfig.json",
    description: "Exclude standalone @t3tools/scripts/lib and SEA CLI scripts from headless server typecheck",
    replacements: [
      {
        find: `  "include": [
    "src",
    "stories",
    "replays",
    "testkit",
    "vite.config.ts",
    "scripts",
    "benchmarks",
    "../../scripts/lib"
  ]`,
        replace: `  "include": [
    "src",
    "stories",
    "replays",
    "testkit",
    "vite.config.ts",
    "benchmarks"
  ]`,
      },
    ],
  },

  // --- Tier 1: functional isolation & primary identity ---
  {
    tier: "tier1",
    file: "apps/server/src/os-jank.ts",
    description: "Use TOMIGARCHY_FEATURE_FLAGS and Tomigarchy isolated XDG roots",
    replacements: [
      { find: "T3CODE_FEATURE_FLAGS", replace: "TOMIGARCHY_FEATURE_FLAGS", count: 5 },
      {
        find: `export const resolveBaseDir = Effect.fn(function* (raw: string | undefined) {
  const { join, resolve } = yield* Path.Path;
  if (!raw || raw.trim().length === 0) {
    return join(yield* HostProcess.HomeDirectory, ".t3");
  }
  return resolve(yield* expandHomePath(raw.trim()));
});`,
        replace: `export interface TomigarchyXdgRoots {
  readonly configDir: string;
  readonly dataDir: string;
  readonly stateDir: string;
  readonly cacheDir: string;
}

export const resolveTomigarchyXdgRoots = Effect.fn(function* (): Effect.fn.Return<
  TomigarchyXdgRoots,
  never,
  Path.Path
> {
  const { join, resolve } = yield* Path.Path;
  const home = yield* HostProcess.HomeDirectory;
  const env = yield* HostProcess.Environment;

  const resolveRoot = Effect.fn(function* (raw: string | undefined, fallbackSegments: string[]) {
    if (raw && raw.trim().length > 0) {
      return resolve(yield* expandHomePath(raw.trim()));
    }
    return join(home, ...fallbackSegments);
  });

  const configRoot = yield* resolveRoot(env.XDG_CONFIG_HOME, [".config"]);
  const dataRoot = yield* resolveRoot(env.XDG_DATA_HOME, [".local", "share"]);
  const stateRoot = yield* resolveRoot(env.XDG_STATE_HOME, [".local", "state"]);
  const cacheRoot = yield* resolveRoot(env.XDG_CACHE_HOME, [".cache"]);

  return {
    configDir: join(configRoot, "tomigarchy"),
    dataDir: join(dataRoot, "tomigarchy"),
    stateDir: join(stateRoot, "tomigarchy"),
    cacheDir: join(cacheRoot, "tomigarchy"),
  };
});

export const resolveBaseDir = Effect.fn(function* (raw: string | undefined) {
  const { resolve } = yield* Path.Path;
  if (!raw || raw.trim().length === 0) {
    const xdg = yield* resolveTomigarchyXdgRoots();
    return xdg.dataDir;
  }
  return resolve(yield* expandHomePath(raw.trim()));
});`,
      },
    ],
  },
  {
    tier: "tier1",
    file: "apps/server/src/config.ts",
    description: "Use Tomigarchy isolated XDG roots, 0700 permissions, and OTLP identity",
    replacements: [
      {
        find: 'import { markNoCopyOnWrite } from "./noCopyOnWrite.ts";',
        replace:
          'import { markNoCopyOnWrite } from "./noCopyOnWrite.ts";\nimport { resolveTomigarchyXdgRoots } from "./os-jank.ts";',
      },
      {
        find: `  serviceName: "t3code-server",
  serviceVersion: packageJson.version,
  attributes: {
    "service.namespace": "t3code",
    "service.runtime": "t3-server",
    "t3code.server.managed_by": config.mode === "desktop" ? "desktop" : "standalone",`,
        replace: `  serviceName: "tomigarchy-engine",
  serviceVersion: packageJson.version,
  attributes: {
    "service.namespace": "tomigarchy",
    "service.runtime": "tomigarchy-engine",
    "tomigarchy.server.managed_by": config.mode === "desktop" ? "companion" : "standalone",`,
      },
      {
        find: `  const { join } = yield* Path.Path;
  const stateDir = join(
    baseDir,
    devUrl !== undefined && !options.baseDirIsExplicit ? "dev" : "userdata",
  );
  const dbPath = join(stateDir, "statev2.sqlite");
  const attachmentsDir = join(stateDir, "attachments");
  const logsDir = join(stateDir, "logs");
  const providerLogsDir = join(logsDir, "provider");
  const providerStatusCacheDir = join(baseDir, "caches");
  return {
    stateDir,
    dbPath,
    keybindingsConfigPath: join(stateDir, "keybindings.json"),
    settingsPath: join(stateDir, "settings.json"),
    environmentThemesDir: join(stateDir, "themes"),
    providerStatusCacheDir,
    worktreesDir: join(baseDir, "worktrees"),
    workflowsDir: join(baseDir, "workflows"),
    worktreeCheckoutCacheDir: join(providerStatusCacheDir, "worktree-checkouts"),
    attachmentsDir,
    browserArtifactsDir: join(stateDir, "browser-artifacts"),
    logsDir,
    serverTracePath: join(logsDir, "server.trace.ndjson"),
    providerLogsDir,
    providerEventLogPath: join(providerLogsDir, "events.log"),
    terminalLogsDir: join(logsDir, "terminals"),
    anonymousIdPath: join(stateDir, "anonymous-id"),
    environmentIdPath: join(stateDir, "environment-id"),
    serverRuntimeStatePath: join(stateDir, "server-runtime.json"),
    secretsDir: join(stateDir, "secrets"),
  };`,
        replace: `  const { join } = yield* Path.Path;
  const xdg = yield* resolveTomigarchyXdgRoots();
  const useXdgLayout = options.baseDirIsExplicit !== true && baseDir === xdg.dataDir;

  const configDir = useXdgLayout ? xdg.configDir : join(baseDir, "config");
  const dataDir = useXdgLayout ? xdg.dataDir : join(baseDir, "data");
  const baseStateDir = useXdgLayout ? xdg.stateDir : join(baseDir, "state");
  const cacheDir = useXdgLayout ? xdg.cacheDir : join(baseDir, "cache");

  const stateDir =
    devUrl !== undefined && !options.baseDirIsExplicit ? join(baseStateDir, "dev") : baseStateDir;
  const dbPath = join(stateDir, "statev2.sqlite");
  const attachmentsDir = join(dataDir, "attachments");
  const logsDir = join(stateDir, "logs");
  const providerLogsDir = join(logsDir, "provider");
  const providerStatusCacheDir = join(cacheDir, "caches");
  return {
    stateDir,
    dbPath,
    keybindingsConfigPath: join(configDir, "keybindings.json"),
    settingsPath: join(configDir, "settings.json"),
    environmentThemesDir: join(configDir, "themes"),
    providerStatusCacheDir,
    worktreesDir: join(dataDir, "worktrees"),
    workflowsDir: join(dataDir, "workflows"),
    worktreeCheckoutCacheDir: join(providerStatusCacheDir, "worktree-checkouts"),
    attachmentsDir,
    browserArtifactsDir: join(stateDir, "browser-artifacts"),
    logsDir,
    serverTracePath: join(logsDir, "server.trace.ndjson"),
    providerLogsDir,
    providerEventLogPath: join(providerLogsDir, "events.log"),
    terminalLogsDir: join(logsDir, "terminals"),
    anonymousIdPath: join(stateDir, "anonymous-id"),
    environmentIdPath: join(stateDir, "environment-id"),
    serverRuntimeStatePath: join(stateDir, "server-runtime.json"),
    secretsDir: join(dataDir, "secrets"),
  };`,
      },
      {
        find: `  const fs = yield* FileSystem.FileSystem;
  const path = yield* Path.Path;

  yield* fs.makeDirectory(derivedPaths.stateDir, { recursive: true });
  // Only before the database exists: a No_COW WAL beside an existing copy-on-write database
  // could not be reflinked into one backup folder with it. When unsure, leave the folder as is.
  if (!(yield* fs.exists(derivedPaths.dbPath).pipe(Effect.orElseSucceed(() => true)))) {
    yield* Effect.promise(() => markNoCopyOnWrite(derivedPaths.stateDir));
  }
  yield* Effect.all(
    [
      fs.makeDirectory(derivedPaths.logsDir, { recursive: true }),
      fs.makeDirectory(derivedPaths.providerLogsDir, { recursive: true }),
      fs.makeDirectory(derivedPaths.terminalLogsDir, { recursive: true }),
      fs.makeDirectory(derivedPaths.attachmentsDir, { recursive: true }),
      fs.makeDirectory(derivedPaths.worktreesDir, { recursive: true }),
      fs.makeDirectory(path.dirname(derivedPaths.keybindingsConfigPath), { recursive: true }),
      fs.makeDirectory(path.dirname(derivedPaths.settingsPath), { recursive: true }),
      fs.makeDirectory(derivedPaths.providerStatusCacheDir, { recursive: true }),
      fs.makeDirectory(path.dirname(derivedPaths.anonymousIdPath), { recursive: true }),
      fs.makeDirectory(path.dirname(derivedPaths.serverRuntimeStatePath), { recursive: true }),
    ],
    { concurrency: "unbounded" },
  );
  // Logs, traces and the database are written with the process umask; keep them owner-only.
  yield* fs
    .chmod(derivedPaths.stateDir, 0o700)
    .pipe(
      Effect.catch((cause) =>
        Effect.logWarning("Could not restrict state directory permissions.", { cause }),
      ),
    );`,
        replace: `  const fs = yield* FileSystem.FileSystem;
  const path = yield* Path.Path;
  const configDir = path.dirname(derivedPaths.settingsPath);
  const dataDir = path.dirname(derivedPaths.secretsDir);
  const cacheDir = path.dirname(derivedPaths.providerStatusCacheDir);

  yield* fs.makeDirectory(derivedPaths.stateDir, { recursive: true });
  // Only before the database exists: a No_COW WAL beside an existing copy-on-write database
  // could not be reflinked into one backup folder with it. When unsure, leave the folder as is.
  if (!(yield* fs.exists(derivedPaths.dbPath).pipe(Effect.orElseSucceed(() => true)))) {
    yield* Effect.promise(() => markNoCopyOnWrite(derivedPaths.stateDir));
  }
  yield* Effect.all(
    [
      fs.makeDirectory(configDir, { recursive: true }),
      fs.makeDirectory(dataDir, { recursive: true }),
      fs.makeDirectory(derivedPaths.secretsDir, { recursive: true }),
      fs.makeDirectory(derivedPaths.stateDir, { recursive: true }),
      fs.makeDirectory(cacheDir, { recursive: true }),
      fs.makeDirectory(derivedPaths.logsDir, { recursive: true }),
      fs.makeDirectory(derivedPaths.providerLogsDir, { recursive: true }),
      fs.makeDirectory(derivedPaths.terminalLogsDir, { recursive: true }),
      fs.makeDirectory(derivedPaths.attachmentsDir, { recursive: true }),
      fs.makeDirectory(derivedPaths.worktreesDir, { recursive: true }),
      fs.makeDirectory(path.dirname(derivedPaths.keybindingsConfigPath), { recursive: true }),
      fs.makeDirectory(derivedPaths.providerStatusCacheDir, { recursive: true }),
      fs.makeDirectory(path.dirname(derivedPaths.anonymousIdPath), { recursive: true }),
      fs.makeDirectory(path.dirname(derivedPaths.serverRuntimeStatePath), { recursive: true }),
    ],
    { concurrency: "unbounded" },
  );
  // Config, data, secrets, state, and cache directories stay owner-only (0700).
  yield* Effect.forEach(
    [configDir, dataDir, derivedPaths.secretsDir, derivedPaths.stateDir, cacheDir],
    (dir) =>
      fs
        .chmod(dir, 0o700)
        .pipe(
          Effect.catch((cause) =>
            Effect.logWarning("Could not restrict directory permissions.", { dir, cause }),
          ),
        ),
    { concurrency: "unbounded" },
  );`,
      },
      {
        find: "  const derivedPaths = yield* deriveServerPaths(baseDir, devUrl);",
        replace:
          "  const derivedPaths = yield* deriveServerPaths(baseDir, devUrl, { baseDirIsExplicit: true });",
      },
    ],
  },
  {
    tier: "tier1",
    file: "apps/server/src/cli/serverFlags.ts",
    description: "Use TOMIGARCHY_* env vars and Tomigarchy branding in CLI server flag descriptions",
    replacements: [
      {
        find: '"Explicit T3 Code data directory; runtime state is stored under userdata (equivalent to T3CODE_HOME)."',
        replace:
          '"Explicit Tomigarchy data directory; runtime state is stored under state (equivalent to TOMIGARCHY_HOME)."',
      },
      {
        find: '"Emit server-side logs for outbound WebSocket push traffic (equivalent to T3CODE_LOG_WS_EVENTS)."',
        replace:
          '"Emit server-side logs for outbound WebSocket push traffic (equivalent to TOMIGARCHY_LOG_WS_EVENTS)."',
      },
      {
        find: '"Accept connections from your local network and tailnet, not only this machine (equivalent to T3CODE_LAN)."',
        replace:
          '"Accept connections from your local network and tailnet, not only this machine (equivalent to TOMIGARCHY_LAN)."',
      },
    ],
  },
  {
    tier: "tier1",
    file: "apps/server/src/cli/config.ts",
    description: "Use TOMIGARCHY_* env vars and Tomigarchy branding in CLI server config",
    replacements: [
      { find: '"T3CODE_TRACE_FILE"', replace: '"TOMIGARCHY_TRACE_FILE"' },
      { find: '"T3CODE_TRACE_MAX_FILES"', replace: '"TOMIGARCHY_TRACE_MAX_FILES"' },
      { find: '"T3CODE_LOG_LEVEL"', replace: '"TOMIGARCHY_LOG_LEVEL"' },
      { find: '"T3CODE_TRACE_MIN_LEVEL"', replace: '"TOMIGARCHY_TRACE_MIN_LEVEL"' },
      { find: '"T3CODE_TRACE_TIMING_ENABLED"', replace: '"TOMIGARCHY_TRACE_TIMING_ENABLED"' },
      { find: '"T3CODE_TRACE_MAX_BYTES"', replace: '"TOMIGARCHY_TRACE_MAX_BYTES"' },
      { find: '"T3CODE_TRACE_BATCH_WINDOW_MS"', replace: '"TOMIGARCHY_TRACE_BATCH_WINDOW_MS"' },
      { find: '"T3CODE_OTLP_TRACES_URL"', replace: '"TOMIGARCHY_OTLP_TRACES_URL"' },
      { find: '"T3CODE_OTLP_METRICS_URL"', replace: '"TOMIGARCHY_OTLP_METRICS_URL"' },
      { find: '"T3CODE_OTLP_LOGS_URL"', replace: '"TOMIGARCHY_OTLP_LOGS_URL"' },
      { find: '"T3CODE_OTLP_EXPORT_INTERVAL_MS"', replace: '"TOMIGARCHY_OTLP_EXPORT_INTERVAL_MS"' },
      { find: '"T3CODE_OTLP_HEADERS"', replace: '"TOMIGARCHY_OTLP_HEADERS"' },
      { find: '"T3CODE_OTLP_PROTOCOL"', replace: '"TOMIGARCHY_OTLP_PROTOCOL"' },
      { find: '"T3CODE_MODE"', replace: '"TOMIGARCHY_MODE"' },
      { find: '"T3CODE_PORT"', replace: '"TOMIGARCHY_PORT"' },
      { find: '"T3CODE_HOST"', replace: '"TOMIGARCHY_HOST"' },
      { find: '"T3CODE_HOME"', replace: '"TOMIGARCHY_HOME"' },
      { find: '"T3CODE_DEV_ALLOWED_ORIGINS"', replace: '"TOMIGARCHY_DEV_ALLOWED_ORIGINS"' },
      { find: '"T3CODE_NO_BROWSER"', replace: '"TOMIGARCHY_NO_BROWSER"' },
      { find: '"T3CODE_BOOTSTRAP_FD"', replace: '"TOMIGARCHY_BOOTSTRAP_FD"' },
      {
        find: '"T3CODE_AUTO_BOOTSTRAP_PROJECT_FROM_CWD"',
        replace: '"TOMIGARCHY_AUTO_BOOTSTRAP_PROJECT_FROM_CWD"',
      },
      { find: '"T3CODE_LOG_WS_EVENTS"', replace: '"TOMIGARCHY_LOG_WS_EVENTS"' },
      { find: '"T3CODE_TAILSCALE_SERVE"', replace: '"TOMIGARCHY_TAILSCALE_SERVE"' },
      { find: '"T3CODE_TAILSCALE_SERVE_PORT"', replace: '"TOMIGARCHY_TAILSCALE_SERVE_PORT"' },
      { find: '"T3CODE_LAN"', replace: '"TOMIGARCHY_LAN"' },
      { find: '"T3CODE_DEV_AUTH_TOKEN"', replace: '"TOMIGARCHY_DEV_AUTH_TOKEN"' },
      {
        find: '"T3CODE_DEV_AUTH_TOKEN must contain at least 32 characters."',
        replace: '"TOMIGARCHY_DEV_AUTH_TOKEN must contain at least 32 characters."',
      },
      {
        find: "A T3 Code server is already running for ${baseDir}",
        replace: "A Tomigarchy engine is already running for ${baseDir}",
      },
    ],
  },
  {
    tier: "tier1",
    file: "apps/server/src/cli/browser.ts",
    description: "Use TOMIGARCHY_HOME and XDG data dir in browser setup",
    replacements: [
      { find: "env.T3CODE_HOME", replace: "env.TOMIGARCHY_HOME", count: 2 },
      {
        find: '  return home ? path.join(home, ".t3") : yield* resolveBaseDir(undefined);',
        replace:
          '  return home ? path.join(home, ".local", "share", "tomigarchy") : yield* resolveBaseDir(undefined);',
      },
    ],
  },
  {
    tier: "tier1",
    file: "apps/server/src/cliCompileCache.ts",
    description: "Isolate Node compile cache under tomigarchy cache directory",
    replacements: [
      {
        find: 'const directory = NodePath.join(cacheRoot, "t3code", "compile-cache");',
        replace: 'const directory = NodePath.join(cacheRoot, "tomigarchy", "compile-cache");',
      },
    ],
  },
  {
    tier: "tier1",
    file: "packages/shared/src/devHome.ts",
    description: "Use .tomigarchy for worktree dev home",
    replacements: [
      {
        find: '  return path.join(worktreePath, ".t3");',
        replace: '  return path.join(worktreePath, ".tomigarchy");',
      },
    ],
  },
  {
    tier: "tier1",
    file: "packages/shared/src/providerAuthReturnUrl.ts",
    description: "Allow tomigarchy:// deep links and reject t3code:// and app.t3.codes",
    replacements: [
      {
        find: `    const desktop = ["t3code:", "t3code-dev:"].includes(url.protocol) && url.host === "app";
    const web =
      ["http:", "https:"].includes(url.protocol) &&
      (isLoopbackHost(url.hostname) || url.origin === "https://app.t3.codes");`,
        replace: `    const desktop = ["tomigarchy:", "tomigarchy-dev:"].includes(url.protocol) && url.host === "app";
    const web = ["http:", "https:"].includes(url.protocol) && isLoopbackHost(url.hostname);`,
      },
    ],
  },
  {
    tier: "tier1",
    file: "packages/shared/src/remote.ts",
    description: "Use tomigarchy:// pairing link scheme",
    replacements: [
      {
        find: "const APP_LINK_PROTOCOL = /^t3code(?:-[a-z]+)?:$/;",
        replace: "const APP_LINK_PROTOCOL = /^tomigarchy(?:-[a-z]+)?:$/;",
      },
      {
        find: "`t3code://pair?${new URLSearchParams([[PAIRING_APP_LINK_PARAM, pairingUrl]])}`",
        replace: "`tomigarchy://pair?${new URLSearchParams([[PAIRING_APP_LINK_PARAM, pairingUrl]])}`",
      },
    ],
  },
  {
    tier: "tier1",
    file: "apps/server/src/workflows/Workflows.ts",
    description: "Point workflow-disabled guidance to Tomigarchy XDG settings path",
    replacements: [
      {
        find: "in userdata/settings.json in its T3 home (~/.t3 by default).",
        replace: "in its Tomigarchy settings (~/.config/tomigarchy/settings.json by default).",
      },
    ],
  },
  {
    tier: "tier1",
    file: "apps/server/src/auth/McpOAuth.ts",
    description: "Identify MCP OAuth resource and error copy as Tomigarchy",
    replacements: [
      { find: '  resource_name: "T3 Code",', replace: '  resource_name: "Tomigarchy",' },
      {
        find: '"This T3 Code server doesn\'t recognize the app.',
        replace: '"This Tomigarchy engine doesn\'t recognize the app.',
      },
    ],
  },
  {
    tier: "tier1",
    file: "apps/server/src/mcp/McpClientOAuth.ts",
    description: "Identify outbound MCP OAuth dynamic client registration as Tomigarchy",
    replacements: [
      { find: '      client_name: "T3 Code",', replace: '      client_name: "Tomigarchy",' },
      {
        find: "${server.name} didn't register T3 Code as a client.",
        replace: "${server.name} didn't register Tomigarchy as a client.",
      },
    ],
  },
  {
    tier: "tier1",
    file: "apps/server/src/mcp/McpServerIcons.ts",
    description: "Identify MCP server icon probe client as tomigarchy",
    replacements: [
      {
        find: 'McpClient.make({ name: "t3-code", version: "1.0.0" })',
        replace: 'McpClient.make({ name: "tomigarchy", version: "1.0.0" })',
      },
    ],
  },
  {
    tier: "tier1",
    file: "apps/server/src/mcp/AcpMcpStdioBridge.ts",
    description: "Identify ACP MCP stdio bridge client and errors as Tomigarchy",
    replacements: [
      { find: 'clientName: "t3-code-acp-cli"', replace: 'clientName: "tomigarchy-acp-cli"' },
      { find: "T3 Code MCP endpoint responded", replace: "Tomigarchy MCP endpoint responded", count: 2 },
      { find: "T3 Code MCP ${method} failed", replace: "Tomigarchy MCP ${method} failed" },
      { find: "T3 Code MCP bridge request failed:", replace: "Tomigarchy MCP bridge request failed:" },
    ],
  },
  {
    tier: "tier1",
    file: "apps/server/src/mcp/McpHttpServer.ts",
    description: "Identify MCP HTTP server, fallback clientInfo, and error copy as Tomigarchy",
    replacements: [
      { find: '    name: "T3 Code",', replace: '    name: "Tomigarchy",' },
      {
        find: '  clientInfo: { name: "t3-code", version: packageJson.version },',
        replace: '  clientInfo: { name: "tomigarchy", version: packageJson.version },',
      },
      {
        find: 'message: "A valid T3 Code MCP credential is required.",',
        replace: 'message: "A valid Tomigarchy MCP credential is required.",',
      },
      {
        find: '"Invoke any T3 Code MCP tool by exact name (find schemas with tool_search first).",',
        replace: '"Invoke any Tomigarchy MCP tool by exact name (find schemas with tool_search first).",',
      },
    ],
  },
  {
    tier: "tier1",
    file: "apps/server/src/provider/CodexProvider.ts",
    description: "Set Codex client identity and disabled message to Tomigarchy",
    replacements: [
      {
        find: 'const CODEX_CLIENT_NAME = "T3 Code";',
        replace: 'const CODEX_CLIENT_NAME = "Tomigarchy";\nconst CODEX_CLIENT_ID = "tomigarchy";',
      },
      {
        find: `    clientInfo: {
      name: CODEX_CLIENT_NAME,
      title: CODEX_CLIENT_NAME,
      version: packageJson.version,
    },`,
        replace: `    clientInfo: {
      name: CODEX_CLIENT_ID,
      title: CODEX_CLIENT_NAME,
      version: packageJson.version,
    },`,
      },
      {
        find: '"Codex is disabled in T3 Code settings."',
        replace: '"Codex is disabled in Tomigarchy settings."',
        count: 2,
      },
    ],
  },
  {
    tier: "tier1",
    file: "apps/server/src/provider/CodexChatGptAuth.ts",
    description: "Set Codex ChatGPT OAuth agent_name_hint to Tomigarchy",
    replacements: [
      {
        find: '        : { agent_name_hint: "T3 Code" }),',
        replace: '        : { agent_name_hint: "Tomigarchy" }),',
      },
    ],
  },
  {
    tier: "tier1",
    file: "apps/server/src/provider/codexAuthCallback.raw.html",
    description: "Brand Codex OAuth callback HTML template as Tomigarchy",
    replacements: [
      {
        find: "<title>__title__ · T3 Code</title>",
        replace: "<title>__title__ · Tomigarchy</title>",
      },
      {
        find: '<div class="brand"><strong>T3</strong> Code</div>',
        replace: '<div class="brand"><strong>Tomigarchy</strong></div>',
      },
    ],
  },
  {
    tier: "tier1",
    file: "apps/server/src/provider/CodexAuthCallbackPage.ts",
    description: "Brand Codex OAuth callback page as Tomigarchy",
    replacements: [{ find: "T3 Code", replace: "Tomigarchy", count: 4 }],
  },
  {
    tier: "tier1",
    file: "apps/server/src/provider/acp/AntigravityAcpSupport.ts",
    description: "Set Antigravity ACP clientInfo to Tomigarchy",
    replacements: [
      {
        find: '      clientInfo: { name: "t3-code", title: "T3 Code", version: packageJson.version },',
        replace:
          '      clientInfo: { name: "tomigarchy", title: "Tomigarchy", version: packageJson.version },',
      },
    ],
  },

  // --- Tier 2: full branding hygiene ---
  {
    tier: "tier2",
    file: "apps/server/src/background/KeepAwake.ts",
    description: "Identify systemd-inhibit keep-awake caller as Tomigarchy",
    replacements: [{ find: '"--who=T3 Code",', replace: '"--who=Tomigarchy",' }],
  },
  {
    tier: "tier2",
    file: "apps/server/src/cloud/cliAuthHtml.ts",
    description: "Brand CLI auth HTML channel labels as Tomigarchy",
    replacements: [
      {
        find: `  dev: "T3 Code (Dev)",
  nightly: "T3 Code (Nightly)",
  latest: "T3 Code",`,
        replace: `  dev: "Tomigarchy (Dev)",
  nightly: "Tomigarchy (Nightly)",
  latest: "Tomigarchy",`,
      },
    ],
  },
  {
    tier: "tier2",
    file: "apps/server/src/peer/PeerMcpClient.ts",
    description: "Brand peer MCP clientInfo and error copy as Tomigarchy",
    replacements: [
      {
        find: '            clientInfo: { name: "t3code-peer", version: "1" },',
        replace: '            clientInfo: { name: "tomigarchy-peer", version: "1" },',
      },
      {
        find: "instead of T3 Code. That is usually a tunnel or proxy in front of it reporting that T3 Code there",
        replace:
          "instead of Tomigarchy. That is usually a tunnel or proxy in front of it reporting that Tomigarchy there",
      },
    ],
  },
  {
    tier: "tier2",
    file: "apps/server/src/provider/ProviderAuthService.ts",
    description: "Brand unsupported sign-in message as Tomigarchy",
    replacements: [
      {
        find: '"This provider does not support sign-in in T3 Code."',
        replace: '"This provider does not support sign-in in Tomigarchy."',
      },
    ],
  },
  {
    tier: "tier2",
    file: "apps/server/src/provider/AntigravityProvider.ts",
    description: "Brand Antigravity disabled status message as Tomigarchy",
    replacements: [
      {
        find: '"Antigravity is disabled in T3 Code settings."',
        replace: '"Antigravity is disabled in Tomigarchy settings."',
      },
    ],
  },
  {
    tier: "tier2",
    file: "apps/server/src/provider/AntigravityInstallation.ts",
    description: "Brand Antigravity release compatibility messages as Tomigarchy",
    replacements: [
      { find: "this T3 Code release.", replace: "this Tomigarchy release.", count: 2 },
    ],
  },
  {
    tier: "tier2",
    file: "apps/server/src/provider/Drivers/AntigravityDriver.ts",
    description: "Brand Antigravity allowlist refusal message as Tomigarchy",
    replacements: [
      {
        find: "only serves allowlisted editors, not T3 Code.",
        replace: "only serves allowlisted editors, not Tomigarchy.",
      },
    ],
  },
  {
    tier: "tier2",
    file: "apps/server/src/provider/ClaudeProvider.ts",
    description: "Brand Claude disabled status messages as Tomigarchy",
    replacements: [
      {
        find: '"Claude is disabled in T3 Code settings."',
        replace: '"Claude is disabled in Tomigarchy settings."',
        count: 2,
      },
    ],
  },
  {
    tier: "tier2",
    file: "apps/server/src/provider/CodexInstallation.ts",
    description: "Brand Codex missing-install message as Tomigarchy",
    replacements: [
      {
        find: '"Codex is not installed in T3 Code. Install it to continue."',
        replace: '"Codex is not installed in Tomigarchy. Install it to continue."',
      },
    ],
  },
  {
    tier: "tier2",
    file: "apps/server/src/vcs/GitVcsDriver.ts",
    description: "Brand fallback git author/committer metadata as Tomigarchy",
    replacements: [
      { find: 'GIT_AUTHOR_NAME: "T3 Code",', replace: 'GIT_AUTHOR_NAME: "Tomigarchy",', count: 2 },
      {
        find: 'GIT_AUTHOR_EMAIL: "t3code@users.noreply.github.com",',
        replace: 'GIT_AUTHOR_EMAIL: "tomigarchy@users.noreply.github.com",',
        count: 2,
      },
      {
        find: 'GIT_COMMITTER_NAME: "T3 Code",',
        replace: 'GIT_COMMITTER_NAME: "Tomigarchy",',
        count: 2,
      },
      {
        find: 'GIT_COMMITTER_EMAIL: "t3code@users.noreply.github.com",',
        replace: 'GIT_COMMITTER_EMAIL: "tomigarchy@users.noreply.github.com",',
        count: 2,
      },
    ],
  },
  {
    tier: "tier2",
    file: "apps/server/src/serverRuntimeStartup.ts",
    description: "Brand runtime startup auth log as Tomigarchy",
    replacements: [
      {
        find: 'Effect.logInfo("Authentication required. Open T3 Code using the pairing URL.")',
        replace: 'Effect.logInfo("Authentication required. Open Tomigarchy using the pairing URL.")',
      },
    ],
  },
  {
    tier: "tier2",
    file: "apps/server/src/startupAccess.ts",
    description: "Brand engine readiness log as Tomigarchy",
    replacements: [
      { find: '"T3 Code server is ready."', replace: '"Tomigarchy engine is ready."', count: 2 },
    ],
  },
  {
    tier: "tier2",
    file: "packages/effect-acp/src/client.ts",
    description: "Brand default effect-acp clientInfo as tomigarchy",
    replacements: [
      {
        find: '    info: request.clientInfo ?? { name: "t3-code", version: "unknown" },',
        replace: '    info: request.clientInfo ?? { name: "tomigarchy", version: "unknown" },',
      },
    ],
  },
  {
    tier: "tier2",
    file: "packages/provider-acp-registry/src/server/auth.ts",
    description: "Brand ACP registry auth clientInfo as tomigarchy-provider-auth",
    replacements: [
      {
        find: '            clientInfo: { name: "t3-code-provider-auth", version: "0.0.0" },',
        replace: '            clientInfo: { name: "tomigarchy-provider-auth", version: "0.0.0" },',
      },
    ],
  },
  {
    tier: "tier2",
    file: "packages/provider-acp-registry/src/server/driver.ts",
    description: "Brand ACP registry status messages as Tomigarchy",
    replacements: [
      {
        find: '"ACP Registry is disabled in T3 Code settings."',
        replace: '"ACP Registry is disabled in Tomigarchy settings."',
      },
      {
        find: "T3 Code will detect it on the next provider refresh.",
        replace: "Tomigarchy will detect it on the next provider refresh.",
      },
    ],
  },
  {
    tier: "tier2",
    file: "packages/provider-acp-registry/src/server/probe.ts",
    description: "Brand ACP registry probe and session manager clientInfo as Tomigarchy",
    replacements: [
      {
        find: '          clientInfo: { name: "t3-code-provider-test", version: "0.0.0" },',
        replace: '          clientInfo: { name: "tomigarchy-provider-test", version: "0.0.0" },',
      },
      {
        find: '        clientInfo: { name: "t3-code-session-manager", version: "0.0.0" },',
        replace: '        clientInfo: { name: "tomigarchy-session-manager", version: "0.0.0" },',
      },
    ],
  },
  {
    tier: "tier2",
    file: "packages/provider-acp/src/server/adapter.ts",
    description: "Brand ACP adapter fallback clientInfo and user-visible notices as Tomigarchy",
    replacements: [
      {
        find: '            clientInfo: { name: "t3-code", version: "0.0.0" },',
        replace: '            clientInfo: { name: "tomigarchy", version: "0.0.0" },',
      },
      {
        find: "so T3 Code left them out of this session.",
        replace: "so Tomigarchy left them out of this session.",
      },
      {
        find: "so T3 Code stopped the turn and restarted the agent.",
        replace: "so Tomigarchy stopped the turn and restarted the agent.",
      },
    ],
  },
  {
    tier: "tier2",
    file: "packages/provider-cursor/src/server/status.ts",
    description: "Brand Cursor/Grok Build status messages as Tomigarchy",
    replacements: [
      {
        find: '"Grok Build is disabled in T3 Code settings."',
        replace: '"Grok Build is disabled in Tomigarchy settings."',
        count: 2,
      },
      {
        find: "Grok Build needs a paid plan to run in T3 Code.",
        replace: "Grok Build needs a paid plan to run in Tomigarchy.",
        count: 2,
      },
    ],
  },
  {
    tier: "tier2",
    file: "packages/provider-cursor/src/server/textGeneration.ts",
    description: "Brand Cursor/Grok Build disabled detail message as Tomigarchy",
    replacements: [
      {
        find: '"Grok Build is disabled in T3 Code settings."',
        replace: '"Grok Build is disabled in Tomigarchy settings."',
      },
    ],
  },
  {
    tier: "tier2",
    file: "packages/provider-fx/src/server/status.ts",
    description: "Brand fx disabled status messages as Tomigarchy",
    replacements: [
      {
        find: '"fx is disabled in T3 Code settings."',
        replace: '"fx is disabled in Tomigarchy settings."',
        count: 2,
      },
    ],
  },
  {
    tier: "tier2",
    file: "packages/provider-kiro/src/server/status.ts",
    description: "Brand Kiro probe clientInfo and disabled messages as Tomigarchy",
    replacements: [
      {
        find: '    clientInfo: { name: "t3-code-provider-probe", version: "0.0.0" },',
        replace: '    clientInfo: { name: "tomigarchy-provider-probe", version: "0.0.0" },',
      },
      {
        find: '"Kiro is disabled in T3 Code settings."',
        replace: '"Kiro is disabled in Tomigarchy settings."',
        count: 2,
      },
    ],
  },
  {
    tier: "tier2",
    file: "packages/provider-muse/src/server/sdk.ts",
    description: "Brand Muse SDK clientInfo as Tomigarchy",
    replacements: [
      {
        find: '    clientInfo: { name: "t3_code", title: "T3 Code", version: "1" },',
        replace: '    clientInfo: { name: "tomigarchy", title: "Tomigarchy", version: "1" },',
      },
    ],
  },
  {
    tier: "tier2",
    file: "packages/provider-muse/src/server/status.ts",
    description: "Brand Muse disabled status message as Tomigarchy",
    replacements: [
      {
        find: '"Muse Code is disabled in T3 Code settings."',
        replace: '"Muse Code is disabled in Tomigarchy settings."',
      },
    ],
  },
  {
    tier: "tier2",
    file: "packages/provider-opencode/src/server/status.ts",
    description: "Brand OpenCode disabled status messages as Tomigarchy",
    replacements: [
      {
        find: '"OpenCode is disabled in T3 Code settings.',
        replace: '"OpenCode is disabled in Tomigarchy settings.',
        count: 4,
      },
    ],
  },
  {
    tier: "tier2",
    file: "packages/provider-pi/src/server/mcpExtension.ts",
    description: "Brand Pi MCP clientInfo and extension notices as Tomigarchy",
    replacements: [
      {
        find: '          clientInfo: { name: "t3-pi-mcp", version: "1.0.0" },',
        replace: '          clientInfo: { name: "tomigarchy-pi-mcp", version: "1.0.0" },',
      },
      {
        find: "in T3 Code settings; to keep them off without this notice",
        replace: "in Tomigarchy settings; to keep them off without this notice",
      },
      {
        find: '"Set the service tier T3 Code sends with provider requests"',
        replace: '"Set the service tier Tomigarchy sends with provider requests"',
      },
      {
        find: '"Report where Pi compacts, for T3 Code\'s background compaction"',
        replace: '"Report where Pi compacts, for Tomigarchy\'s background compaction"',
      },
      {
        find: '"Hand Pi a compaction T3 Code prepared on a copy of this session"',
        replace: '"Hand Pi a compaction Tomigarchy prepared on a copy of this session"',
      },
      {
        find: "was declined in T3 Code.",
        replace: "was declined in Tomigarchy.",
      },
    ],
  },
  {
    tier: "tier2",
    file: "packages/provider-pi/src/server/status.ts",
    description: "Brand Pi status messages as Tomigarchy",
    replacements: [
      {
        find: '"Pi is disabled in T3 Code settings."',
        replace: '"Pi is disabled in Tomigarchy settings."',
        count: 2,
      },
      {
        find: '"T3 Code could not determine the Pi version. Update Pi, then refresh its status."',
        replace: '"Tomigarchy could not determine the Pi version. Update Pi, then refresh its status."',
      },
      {
        find: '"Pi is available, but T3 Code could not refresh its models and commands. The live session will retry startup."',
        replace:
          '"Pi is available, but Tomigarchy could not refresh its models and commands. The live session will retry startup."',
      },
    ],
  },
  {
    tier: "tier2",
    file: "packages/source-control-github/src/server/githubStackRebase.ts",
    description: "Brand GitHub stack rebase fallback git author as Tomigarchy",
    replacements: [
      {
        find: `    GIT_CONFIG_VALUE_1: "T3 Code",
    GIT_CONFIG_KEY_2: "user.email",
    GIT_CONFIG_VALUE_2: "noreply@t3.codes",`,
        replace: `    GIT_CONFIG_VALUE_1: "Tomigarchy",
    GIT_CONFIG_KEY_2: "user.email",
    GIT_CONFIG_VALUE_2: "tomigarchy@users.noreply.github.com",`,
      },
    ],
  },
];

function countOccurrences(haystack, needle) {
  let count = 0;
  let pos = 0;
  while (true) {
    const idx = haystack.indexOf(needle, pos);
    if (idx === -1) break;
    count += 1;
    pos = idx + needle.length;
  }
  return count;
}

function formatOverlayConflicts(conflicts) {
  const header = `Overlay conflict: ${conflicts.length} Vendor Overlay rule mismatch(es) detected:`;
  const lines = [header];
  for (let index = 0; index < conflicts.length; index += 1) {
    const conflict = conflicts[index];
    lines.push(
      `\n  ${index + 1}. [${conflict.tier}] ${conflict.file} (${conflict.description})`,
      `     ${conflict.message}`,
    );
    if (conflict.anchor !== undefined) {
      const indentedAnchor = conflict.anchor
        .split("\n")
        .map((line) => `       ${line}`)
        .join("\n");
      lines.push("     Anchor:", indentedAnchor);
    }
  }
  return lines.join("\n");
}

function applyExactReplacement(rule, content, find, replace, expectedCount, conflicts) {
  const actualCount = countOccurrences(content, find);
  if (actualCount !== expectedCount) {
    conflicts.push({
      tier: rule.tier,
      file: rule.file,
      description: rule.description,
      kind: "anchor_mismatch",
      expectedCount,
      actualCount,
      anchor: find,
      message: `Expected ${expectedCount} match(es) for anchor, found ${actualCount}.`,
    });
    return content;
  }
  return content.split(find).join(replace);
}

function stageRootPackageJson(targetDir, rule, stagedWrites, conflicts) {
  const pkgPath = path.join(targetDir, rule.file);
  if (!fs.existsSync(pkgPath)) {
    conflicts.push({
      tier: rule.tier,
      file: rule.file,
      description: rule.description,
      kind: "missing_file",
      message: `Target file missing in upstream checkout: ${rule.file}.`,
    });
    return;
  }

  let upstreamPkg;
  try {
    upstreamPkg = JSON.parse(fs.readFileSync(pkgPath, "utf8"));
  } catch (error) {
    conflicts.push({
      tier: rule.tier,
      file: rule.file,
      description: rule.description,
      kind: "structural",
      message: `Failed to parse JSON in ${rule.file}: ${error instanceof Error ? error.message : String(error)}.`,
    });
    return;
  }

  if (!upstreamPkg.packageManager || !upstreamPkg.devDependencies?.["@effect/tsgo"]) {
    conflicts.push({
      tier: rule.tier,
      file: rule.file,
      description: rule.description,
      kind: "structural",
      message:
        "Expected upstream packageManager and @effect/tsgo devDependency in root package.json.",
    });
    return;
  }

  const headlessPkg = {
    name: upstreamPkg.name ?? "@t3tools/monorepo",
    private: true,
    type: "module",
    scripts: {
      "dev:server": "vp run --filter t3 dev",
      start: "vp run --filter t3 start",
      build: "vp run --filter t3 build",
      typecheck: "vp run -r --cache --concurrency-limit 4 typecheck",
      tc: "vp run -r --cache --concurrency-limit 4 typecheck",
      test: "vp run --filter @tomigarchy/companion --filter t3 test",
      clean:
        "rm -rf node_modules apps/*/node_modules packages/*/node_modules ../../companion/node_modules apps/*/dist packages/*/dist .vite-plus apps/*/.vite-plus packages/*/.vite-plus",
    },
    devDependencies: {
      "@effect/tsgo": upstreamPkg.devDependencies["@effect/tsgo"],
      "@types/node": upstreamPkg.devDependencies["@types/node"] ?? "catalog:",
      "vite-plus": upstreamPkg.devDependencies["vite-plus"] ?? "catalog:",
    },
    engines: upstreamPkg.engines ?? { node: ">=24.10" },
    packageManager: upstreamPkg.packageManager,
  };

  stagedWrites.set(rule.file, `${JSON.stringify(headlessPkg, null, 2)}\n`);
}

function stageWorkspaceYaml(targetDir, rule, stagedWrites, conflicts) {
  const wsPath = path.join(targetDir, rule.file);
  if (!fs.existsSync(wsPath)) {
    conflicts.push({
      tier: rule.tier,
      file: rule.file,
      description: rule.description,
      kind: "missing_file",
      message: `Target file missing in upstream checkout: ${rule.file}.`,
    });
    return;
  }
  const content = fs.readFileSync(wsPath, "utf8");
  const packagesAnchor = `packages:
  - apps/*
  - apps/mobile-nitro/Modules/*
  - evals
  - infra/*
  - oxlint-plugin-t3code
  - packages/*
  - scripts
`;
  const updated = applyExactReplacement(
    rule,
    content,
    packagesAnchor,
    "packages:\n  - apps/*\n  - packages/*\n  - ../../companion\n\nallowUnusedPatches: true\n",
    1,
    conflicts,
  );
  stagedWrites.set(rule.file, updated);
}

function stageHeadlessViteConfig(_targetDir, rule, stagedWrites) {
  const content = `import "vite-plus/test/config";
import { defineConfig } from "vite-plus";
import * as NodeURL from "node:url";

const TEST_EXCLUDE = [
  "**/node_modules/**",
  "**/dist/**",
  "**/.{idea,git,cache,output,temp}/**",
];

const TEST_CONFIG_PACKAGES = [
  "apps/server",
  "packages/client-runtime",
  "../../companion",
];

const isRepoRootTestRun = process.cwd() === import.meta.dirname;

export default defineConfig({
  test: {
    environment: "node",
    env: { VP_REMOTE_CACHE: "off", VP_REMOTE_CACHE_URL: "" },
    exclude: TEST_EXCLUDE,
    hookTimeout: 60_000,
    testTimeout: 60_000,
    allowOnly: !process.env.CI,
    retry: 0,
    setupFiles: [
      NodeURL.fileURLToPath(
        new URL("./packages/shared/src/testing/longTempDir.ts", import.meta.url),
      ),
      NodeURL.fileURLToPath(
        new URL("./packages/shared/src/testing/providerEnv.ts", import.meta.url),
      ),
    ],
    ...(isRepoRootTestRun
      ? {
          projects: [
            ...TEST_CONFIG_PACKAGES,
            {
              extends: true,
              test: {
                name: "root",
                exclude: [
                  ...TEST_EXCLUDE,
                  ...TEST_CONFIG_PACKAGES.map((dir) => \`\${dir}/**\`),
                ],
              },
            },
          ],
        }
      : {}),
  },
});
`;
  stagedWrites.set(rule.file, content);
}

const STRUCTURAL_OVERLAY_RULES = [
  {
    tier: "workspace",
    file: "package.json",
    description: "Rewrite root package.json for headless workspace scripts and devDependencies",
    stage: stageRootPackageJson,
  },
  {
    tier: "workspace",
    file: "pnpm-workspace.yaml",
    description: "Replace monorepo packages list with headless scope + ../../companion",
    stage: stageWorkspaceYaml,
  },
  {
    tier: "workspace",
    file: "vite.config.ts",
    description: "Write headless vite.config.ts test workspace configuration",
    stage: stageHeadlessViteConfig,
  },
];

export const STRUCTURAL_OVERLAY_TARGETS = STRUCTURAL_OVERLAY_RULES.map(
  ({ tier, file, description }) => ({ tier, file, description }),
);

export function applyVendorOverlay(targetDir) {
  const conflicts = [];
  const stagedWrites = new Map();
  let appliedCount = 0;

  for (const structuralRule of STRUCTURAL_OVERLAY_RULES) {
    structuralRule.stage(targetDir, structuralRule, stagedWrites, conflicts);
    appliedCount += 1;
  }

  for (const rule of TEXT_OVERLAY_RULES) {
    const absPath = path.join(targetDir, rule.file);
    let content = stagedWrites.get(rule.file);
    if (content === undefined) {
      if (!fs.existsSync(absPath)) {
        conflicts.push({
          tier: rule.tier,
          file: rule.file,
          description: rule.description,
          kind: "missing_file",
          message: `Target file missing in upstream checkout: ${rule.file}.`,
        });
        continue;
      }
      content = fs.readFileSync(absPath, "utf8");
    }

    for (const replacement of rule.replacements) {
      content = applyExactReplacement(
        rule,
        content,
        replacement.find,
        replacement.replace,
        replacement.count ?? 1,
        conflicts,
      );
    }
    stagedWrites.set(rule.file, content);
    appliedCount += 1;
  }

  if (conflicts.length > 0) {
    throw new OverlayConflictError(formatOverlayConflicts(conflicts), conflicts);
  }

  for (const [relPath, content] of stagedWrites.entries()) {
    const absPath = path.join(targetDir, relPath);
    fs.mkdirSync(path.dirname(absPath), { recursive: true });
    fs.writeFileSync(absPath, content, "utf8");
  }

  return { appliedCount };
}
