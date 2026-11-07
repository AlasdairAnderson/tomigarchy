# T3 Code provider integrations: harnesses, ownership and subscriptions

Research date: **2026-11-07**. This is source research, not a runtime test or an architecture decision.

## Findings

- **T3 integrates agent harnesses, not just models.** Its environment server drives Codex app-server, Claude Agent SDK, Cursor SDK, OpenCode servers, Pi RPC, Muse's session protocol and ACP agents. These retain different tools, configuration, session formats and permission semantics. T3 supplies the common orchestration and presentation layer. [Driver inventory][drivers], [adapter contract][adapter], [provider constraints][constraints].
- **OpenAI Agents SDK is not T3's common integration point.** The common interface is T3's `ProviderAdapterV2`, reached through instance-specific drivers and a session manager. A model-provider abstraction can help build a new agent; it does not automatically integrate existing agents' histories, live approvals or execution ownership. [Infrastructure][infra], [adapter contract][adapter], [OpenAI model/provider guidance](https://developers.openai.com/api/docs/guides/agents/models).
- **“Bring your work subscription” needs a provider-and-route qualification.** OpenAI documents an explicit ChatGPT plan-sharing route for open-source/local apps. Claude documents both restrictions on third-party authentication intermediation and an unmodified-Claude-Code exception; its SDK overview remains stricter. Neither installed credentials nor a visible model catalog proves our product's permission or an account's entitlement. See the policy section below.
- **Import/resume is not arbitrary live attachment.** T3's Codex integration launches a child app-server and can resume native histories. OpenCode explicitly supports an external server URL. These are different ownership arrangements, not one universal attach protocol. [Codex factory][codex-factory], [importer][importer], [OpenCode server][oc2server].
- **Copy the semantic boundary, not all the machinery.** Tomigarchy needs provider-instance identity, capability-gated commands, independent execution/attention/outcome/freshness state and explicit ownership. ADR-0003's shared Codex owner still needs validation; T3's child-process architecture does not prove it works. [ADR-0003](../adr/0003-shared-codex-owner-with-omarchy-panel.md), [adding a provider][adding].

## Evidence scope and version pin

The connected GitHub tool resolved official `pingdotgg/t3code` main to **`25bf84ab07f53f141c20239c63e383823a9d5ea0`**, committed **2026-11-07 17:19:49 UTC**. [Commit](https://github.com/pingdotgg/t3code/commit/25bf84ab07f53f141c20239c63e383823a9d5ea0). A GitHub source archive of that exact SHA was then inspected outside this repository. All T3 reference links below are immutable links to this pin.

The earlier [session-ownership report](t3-code-session-ownership.md) pins **`8b74a69019e3d0f5be62dc118c526669002fc195`**, dated November 1. It supplied navigation, not current evidence: the relevant current registry, adapters, runtime/auth implementations and documentation were read again. This is not an exhaustive diff between those commits. The earlier report's closing ADR-0002 description is now historical: local ADR-0003 supersedes that integration direction.

**Installed behavior is unknown.** This research did not identify the installed T3 build, query live provider sessions, read credential files, run inference, install software or change configuration. Source dependency declarations are not proof of installed native binary versions. First-party web documentation was retrieved on November 7 and is mutable, unlike the source pin. “Evidence” below means inspected source/docs; “inference” means an architectural interpretation; “unknown” means unverified. Only this report was added to the workspace; existing untracked files were preserved.

## The actual integration architecture

### Registry, driver, adapter and manager

**Evidence:** `builtInDrivers.ts` registers eleven drivers: **Codex, Claude, Cursor, Grok, fx, OpenCode, Antigravity, Kiro, Pi, Muse and ACP Registry**. A driver describes an integration; an instance supplies its configuration, environment and account lifecycle. `ProviderInstanceRegistry` validates settings, resolves referenced secrets and calls `driver.create` in a scoped lifetime. Unreadable secrets make an instance unavailable rather than silently falling back to ambient credentials. `ProviderRegistry` aggregates status/catalog snapshots and refreshes per-instance sources. [Inventory][drivers], [instance construction][instances], [status registry][registry].

A driver returns the orchestration adapter alongside discovery/status, optional authentication, maintenance and text-generation facilities. A native agent being usable for chat does not mean it supports T3's title/commit-message helpers. The adapter declares capabilities and opens a session runtime implementing thread creation/resume, start, steer, interrupt, request responses and supported history operations. `ProviderSessionManager` owns live runtime scopes, event pumping, attached T3 thread identities, MCP reservations and release/recovery. It selects adapters by **instance**, not model name. [Driver contract][driver-contract], [adapter operations][adapter-ops], [session open][sessions].

**Important distinction:** Codex advertises multiple provider threads per session; orchestration derives a shared session ID from the instance. Claude advertises one provider thread per session. “One agent process per T3 thread” is therefore not a general rule. Sharing a T3 runtime is also not evidence of sharing ownership with an unrelated CLI. [Session identity][session-id], [Codex capabilities][codex-caps], [Claude capabilities][claude-caps].

### Conceptual flow

```mermaid
flowchart TD
    UI[Web / desktop / mobile UI] --> CR[Shared client runtime]
    CR <-->|Authenticated RPC; commands and subscriptions| WS[Environment server]
    WS --> OR[Orchestrator: intent, receipts and outbox]
    OR --> EW[Effect worker]
    IR[Instance registry: settings, account and driver] --> PM[Provider session manager]
    EW --> PM
    PM --> AD[Provider-specific adapter]
    AD --> CO[Codex child app-server: stdio RPC]
    AD --> CL[Claude SDK: owned Claude Code process]
    AD --> OC[OpenCode: HTTP and event stream]
    AD --> AC[ACP child agents: stdio RPC]
    AD --> OT[Cursor SDK / Pi RPC / Muse SDK]
    AD -->|Normalized events| IN[Event ingestor]
    IN --> DB[Committed projections and event stream]
    OR --> DB
    DB -->|Snapshot or sequenced replay| CR
    AU[Provider-specific sign-in and credential owner] --> AD
```

This diagram describes the source boundaries, not an additional runtime service proposal. [Architecture][overview], [adapter infrastructure][infra], [session manager][sessions].

**Evidence, request to result:** the client builds an environment-addressed orchestration command; `ws.ts` routes `dispatchCommand` through startup admission and message intake. Orchestration records intent, command receipts and outbox effects transactionally. The effect worker performs the external work; the session manager obtains/reuses a runtime; the adapter translates commands into native operations. A committed command receipt means accepted intent, not successful inference. [Client dispatch][client-command], [RPC handler][ws], [architecture][overview].

Native output becomes normalized provider-session, provider-thread, provider-turn, execution-node, subagent, message, turn-item, runtime-request and terminal events. The event ingestor updates domain projections; committed events feed clients. High-volume command-output deltas take a separate live-output path so they cannot delay durable lifecycle events. T3 derives UI execution state from this richer model, rather than treating every provider's status string as interchangeable. [Event schema][adapter], [event pump][pump], [ingestor][ingestor], [client execution state][client-state].

### Attention, steering, cancellation and reconnect

| Operation | Confirmed behavior and practical limit |
| --- | --- |
| Approvals and blocking questions | Adapters retain native pending callbacks/IDs and normalize an attention request. A response is persisted, then `RuntimeRequestService` requires a matching live provider session before invoking the adapter. A stale saved request is not authority to answer a new process. [Response service][requests], [Codex adapter][codex], [Claude adapter][claude]. |
| Async questions | Codex can emit a question as an agent-message notification. T3 persists a message-response capability; answering becomes a normal user message, not a reply to an outstanding RPC. Such a question can outlive the turn. [Provider constraints][constraints], [orchestrator][orchestrator]. |
| Steering | Native capabilities differ. Codex uses `turn/steer` with expected turn identity. Claude streams input through SDK `query`; its capability flags warn that active steering interrupts tools. fx's documented steering stops the turn and prompts again in the same session. Do not advertise these as identical semantics. [Codex steering][codex-steer], [Claude capabilities][claude-caps], [fx guide][fxdoc]. |
| Cancellation | Codex uses `turn/interrupt`; Claude uses SDK interruption and owned-process cleanup; ACP sends session cancellation. Cancellation races with startup, background work and terminal delivery, so a stop request is not itself proof of stopped execution. T3 even defines a stop-timeout error for unconfirmed termination. [Codex adapter][codex], [Claude query runner][claude-query], [ACP runtime][acpruntime], [adapter error contract][adapter]. |
| UI disconnect/reconnect | Server execution is independent of the renderer. Shared client-runtime reconnects with sequenced replay or a replacement snapshot. Replay is bounded and pruned history requires snapshots; cached state is not fresh observation. [Connection runtime][connection], [thread stream][threadstream], [architecture][overview]. |
| Provider/server restart | Native callback maps and T3 durable history are different lifetimes. Codex and Claude report `pendingRequestsSurviveRestart: false`. Recovery retires interrupted execution and expires/cancels live requests; eligible persisted questions can become message-mode requests. A later continuation is not preservation of the previous live channel. [Capabilities][codex-caps], [Claude capabilities][claude-caps], [recovery][recovery]. |

## Provider comparison at the source pin

The rows describe **T3's selected route**, not everything each upstream product supports. “Existing” means an installed executable/configuration is reused to create a T3-controlled runtime; it does not mean an existing interactive process is attached. Native authentication remains on the environment host unless a row explicitly identifies T3 custody.

| Driver | Transport/runtime and execution owner | Setup, authentication and credential custody | Limits relevant to Tomigarchy |
| --- | --- | --- | --- |
| **Codex** | `effect-codex-app-server`, newline-delimited JSON RPC over child stdin/stdout. T3 spawns `codex app-server`; one instance runtime can serve several T3 threads. | Existing executable and CLI login/config, with binary/home/shadow-home/launch overrides; or separately managed installation and ChatGPT-sharing auth owned by T3. | Existing CLI auth and managed OAuth are distinct. No external endpoint attachment path was found in the traced factory/settings. Native start/resume/steer/interrupt; live approvals die with their connection. [Factory][codex-factory], [driver][codexdriver], [guide][codexdoc]. |
| **Claude** | `@anthropic-ai/claude-agent-sdk` `query()` with streaming input/output and custom `spawnClaudeCodeProcess` over child stdio; T3 controls the Claude Code child and cleanup. Server declares SDK `^0.3.316`. | Uses the installed Claude executable and native login/config; `CLAUDE_CONFIG_DIR` isolates configuration/history. Instance environment can supply API credentials or supported endpoint/cloud configuration. No T3-managed ChatGPT-style Claude token-sharing path is established here. | Harness tools, hooks, MCP and session behavior carry over under SDK options; not arbitrary live terminal attach. One thread per runtime; model/runtime-mode capabilities differ. Technical reuse does not settle Claude subscription policy. [Query runner][claude-query], [driver][claudedriver], [guide][claudedoc], [dependency][serverpackage]. |
| **OpenCode** | Version-selecting driver. 1.x uses `@opencode-ai/sdk`, HTTP API/event streaming and locally owned per-thread chat servers; helper work can share an instance helper. 2.x uses `@opencode/client/effect` with HTTP and SSE, one server per instance. | Existing install/auth; local server launch or explicit external `serverUrl` plus password. Model-provider credentials belong to OpenCode/configured environment; the server password authenticates T3 to OpenCode, not OpenCode to the model service. | External servers remain externally owned. MCP isolation and project-wide approval grants require special handling. Minimums documented as 1.14.19 or 2.0.18; T3 does not automatically migrate 1.x to 2.x. [Constraints][constraints], [guide][ocdoc], [2.x client][oc2client], [server][oc2server], [dependencies][ocpackage]. |
| **ACP Registry** | Generic `provider-acp`/`effect-acp` adapter, stdio NDJSON JSON-RPC to a launched agent. Negotiates ACP v2 preview or v1. | Managed registry distribution (binary or versioned npm/uv package), executable override, or explicit local command. Browser/terminal authentication stays in the agent's store; environment API keys are another route. | Protocol capabilities govern session list/import, modes, permissions and output. Registry inclusion does not confer subscription rights or account isolation. No portable native subagent-lineage guarantee. [ACP guide][acpdoc], [adapter][acp], [runtime][acpruntime]. |
| **Grok** | Dedicated flavor over ACP; launches `grok agent stdio` with native permission flags. | Existing Grok install, native account login or `XAI_API_KEY`; native credential custody. | Probes intentionally avoid authenticating or opening sessions. Native Auto/Supervised/Full access differ from other drivers. [Launch][grok], [status/auth detection][grokstatus]. |
| **fx** | ACP flavor; launches installed `fx acp`. | Native host `fx login`; instances share that login. Backend selection stays in `fx provider`, including Codex/Grok/gateway choices. | Supervised and Auto only; no app-owned text generation. Steering restarts the turn; child permission forwarding has documented limitations. [Launch][fx], [guide][fxdoc]. |
| **Antigravity** | ACP flavor driving Google's ACP executable/helper. T3 owns launched runtimes; installer leases protect running versions. | Managed install or manual binary; per-instance native profiles. Google account, Gemini Enterprise, Gemini API key, or Agent Platform/Vertex route. Native process owns OAuth exchange/storage; T3 stores configured API-key secrets and isolates ambient Google credentials. | T3 deliberately separates this profile from ordinary IDE/CLI login; no conversation rollback. Generic current Google `agy acp` docs are not proof that T3's separate runtime shares that login. [Guide][agdoc], [profile source][agprofile], [constraints][constraints]. |
| **Kiro** | ACP flavor; `kiro-cli acp --agent-engine=v3 --auth-method=cli`. T3 launches it; CLI owns tokens. | Existing CLI/login or `KIRO_API_KEY` in instance environment. | Requires V3 engine; native configuration/approval IDs and workspace-wide grants matter. [Launch][kiro], [guide][kirodoc]. |
| **Pi** | Separate Pi process in RPC mode, JSON messages over stdio; native extensions/session files remain Pi-owned. | Existing `pi` install, `/login` or provider API-key/configuration. T3 injects a namespaced MCP bridge. | Native resume/fork/rollback; trusted extensions can execute outside tool hooks, so permission UI is not an OS sandbox. Backend subscription eligibility remains backend-specific. [Adapter][pi], [guide][pidoc]. |
| **Muse** | `@muse-code/sdk` `spawnMspConnection` starts `muse serve`; versioned session protocol through owned child connection. | Existing install and native login. T3 strips inherited `META_API_KEY`; an explicitly configured instance key takes precedence. | No in-app install/login; host login shared across instances unless keys separate them. No conversation rewind. [SDK host][muse], [guide][musedoc]. |
| **Cursor** | `@cursor/sdk` 1.2.0, `Agent.create/resume` with `local` options; SDK-run local agent lifecycle, not attachment to an IDE process. | T3 browser login uses `Cursor.auth.login`, mints a key and saves it in a per-instance credential store; explicit `CURSOR_API_KEY` also supported. | No interactive approval-response API in this adapter, and no native conversation rollback/fork. This is not reuse of the IDE's cached login. [SDK runner][cursor], [options/capabilities][cursoradapter], [auth][cursorauth], [credential store][cursorstore], [dependency][cursorpackage]. |

The comparable unit is the **agent provider plus instance and integration route**, not “OpenAI model” versus “Anthropic model.” For example, OpenCode or Antigravity may offer models from several labs while retaining their own harness and account boundaries. [Provider constraints][constraints], [Antigravity guide][agdoc].

## OpenAI: managed ChatGPT sign-in versus existing Codex auth

### What T3 actually implements

**Existing mode:** the configured executable, effective native home and CLI authentication remain the integration path. Shadow homes can separate authentication while sharing compatible configuration/history. Running `codex login` does not change an already managed T3 ChatGPT connection. [Codex guide][codexdoc], [home layout][codexhome], [driver][codexdriver].

**Managed mode, traced sequence:**

1. Provider settings/onboarding call the environment's provider-auth service for the chosen instance and initiating auth session. The Codex auth implementation generates state, nonce and PKCE, uses dynamic registration for a new account, and requests identity/refresh/resource scopes plus `chatgpt.tokens.use.direct`.
2. OpenAI's browser flow returns a code and issued client registration. T3 validates the callback, exchanges the code, verifies the ID token and nonce, checks bearer/scopes, and persists an account-bound session. Identity-only success without sharing permission is not ready inference access.
3. `CodexManagedRuntime` acquires the managed executable and chooses the managed home/profile. It replaces effective launch settings with `openai_token_sharing`, targeting `https://api.openai.com/v1` using Responses and HTTP rather than Responses WebSockets.
4. A private token broker and `__managed-chatgpt-token` helper supply renewable access tokens. Refresh is serialized and child access is bound to the intended environment/profile. Ambient `ACCESS_TOKEN`, `OPENAI_API_KEY`, `OPENAI_BASE_URL` and launch-argument overrides are removed. This is more elaborate than copying the docs' one-time `ACCESS_TOKEN` example.
5. Remote sign-in can finish through a local primary handoff. The primary uses ephemeral storage; only the destination persists and refreshes the transferred session, avoiding competing refresh-token rotation.

Sources: [Auth routing][authservice], [OAuth implementation][chatgptauth], [managed runtime][managed], [token broker][tokenbroker], [handoff][handoff].

**Custody:** T3 owns managed access/refresh/ID tokens and registration metadata through `ProviderCredentialStore`. Its server secret-store implementation writes files under the server's secrets directory, using mode `0700` for the directory, `0600` for files and atomic replacement. This implementation does not itself establish encryption at rest or OS-keychain storage. Existing native-login routes have their native storage rules; explicit environment secrets may additionally use T3 secret-provider references. The renderer is not the agent credential owner. [Credential binding][credstore], [file store][secretstore], [instance secrets][instances], [ownership][overview]. These are source observations; no actual secret file was opened.

### First-party entitlement and integration boundary

**Confirmed:** OpenAI now documents ChatGPT plan usage for open-source and locally hosted apps, with explicit user consent and a stable host identity. Paid or remotely hosted app offerings are directed to an interest form. Issued registrations are bound to user/workspace; plan sharing does not expose ChatGPT conversation history. This provides a concrete candidate route for a qualifying Tomigarchy deployment, not blanket eligibility for every distribution. [Official overview](https://developers.openai.com/siwc/token-sharing-open-source).

The official registration flow uses dynamic registration, PKCE and issued client IDs, without a client secret or partner API key for this route. The app must validate identity and sharing permissions. [Registration](https://developers.openai.com/siwc/token-sharing-open-source/sign-in).

OpenAI explicitly documents driving Codex app-server with an authorized sharing access token. A returned model catalog is not an entitlement check: a successfully completed inference turn verifies that request's model access. [App-server integration](https://developers.openai.com/siwc/token-sharing-open-source/codex-app-server).

The preview is restricted: streamed, nonstored Responses requests; no persistent HTTP response continuation; several unsupported fields and hosted tools. Token refresh remains the client's responsibility. T3 also disables native multi-agent flags in its managed runtime, and its user guide says Fast/Ultrafast are unavailable on that connection. These are route-specific limits; they should not be generalized to all Codex use. [Official limitations](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations), [managed launch][managed], [T3 guide][codexdoc].

Existing CLI authentication is separate: official Codex docs distinguish ChatGPT, API-key and enterprise access-token routes. API-key use follows Platform billing; enterprise automation tokens require relevant workspace permission and are not general-purpose API credentials. Native auth can use files or a credential store, and admins can enforce workspace/login restrictions. [Official authentication](https://learn.chatgpt.com/docs/auth).

**Unknown:** this user's workspace policies, enabled model access, Tomigarchy's deployment classification and actual successful inference. None was tested. A transport integration must not turn those unknowns into a promise of arbitrary work-plan reuse.

## Claude and other providers: technical login is not the whole policy

### Claude: preserve both the restriction and the documented exception

**Confirmed, current first-party guidance:** Anthropic's Agent SDK overview says third-party products must use API-key authentication unless previously approved to offer Claude login/rate limits. It describes the SDK as operating Claude Code's agent loop and tools, not a bare Messages API wrapper. [SDK overview](https://code.claude.com/docs/en/agent-sdk/overview).

The legal/compliance page prohibits collecting, storing or intermediating Claude account tokens and offering a developer's own Claude login route. It also expressly permits an end user to sign into an **unmodified Claude Code binary**, including on a platform hosting it under the stated commercial conditions. Those conditions include preserving built-in authentication methods and having users pay/authenticate under their own agreements rather than the platform reselling or intermediating usage. [Legal/compliance](https://code.claude.com/docs/en/legal-and-compliance).

Separately, the October 7 help update says signed-in Agent SDK and `claude -p` usage still draw from subscription limits; API-key usage can draw from monthly API credits for eligible linked plans. Its June update also says third-party app usage continues against subscription limits. That describes usage accounting, not an unconditional product-integration license. [Plan usage](https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-claude-plan).

**Inference:** “Claude subscriptions never work outside the CLI” is too broad; “the SDK can see a login, therefore our app can offer subscription login” is also unjustified. A future Tomigarchy route should leave native sign-in and credentials with the unmodified binary, document its exact hosting/SDK arrangement, and obtain provider clarification where the SDK overview and legal carve-out leave that arrangement ambiguous. This report does not establish T3's private approvals or declare T3 compliant/noncompliant. T3's implementation proves technical operation only. [T3 Claude route][claude-query], [native config reuse][claudedoc].

### Other first-party checks

| Provider/route | Confirmed first-party information | What remains unproven |
| --- | --- | --- |
| Cursor SDK | User/service-account API keys and browser-minted keys are documented; user keys bill to the user's plan and service-account keys to the team. SDK runs use the same request pools/pricing rules as IDE/cloud runs. SDK does not auto-discover IDE credentials. [Cursor SDK](https://cursor.com/docs/sdk/typescript). | Particular team's access and spend policy; T3 adapter capability parity with newest SDK docs. |
| OpenCode | `/connect` configures provider credentials; official docs separately describe ChatGPT and OpenCode subscriptions. [Providers](https://opencode.ai/docs/providers). | OpenCode's support list is not another model vendor's permission grant. Check each backend's own route and terms. |
| ACP | Authentication is negotiated through advertised methods. It standardizes interaction, not subscription entitlements. [ACP authentication](https://agentclientprotocol.com/protocol/v1/authentication). | Each registry agent's license, account isolation, billing and third-party integration permission. |
| Grok | First-party docs support ACP use in other apps and browser login or `XAI_API_KEY`. [Grok Build](https://docs.x.ai/build/overview). | Every consumer/enterprise plan's current eligibility and any app-specific commercial arrangement. |
| Kiro | Native login and headless API keys are documented; keys on eligible paid plans consume subscription credits. Organization policy can restrict device login. [Authentication](https://kiro.dev/docs/getting-started/authentication/). | An arbitrary work account's enabled features and actual V3 behavior with the installed build. |
| Antigravity | Official ACP docs advertise Google, Gemini Enterprise, API-key and Agent Platform authentication. [ACP](https://antigravity.google/docs/ide/extensions/acp). | T3's separately profiled runtime versus current unified upstream login behavior; actual account/model eligibility. |
| Muse | Native browser sign-in/API keys and `muse serve`/SDK integration are documented; billing docs distinguish usage billing and subscription options. [Muse](https://dev.meta.ai/docs/muse-code), [authentication/billing](https://dev.meta.ai/docs/muse-code/auth). | Which particular subscription/account can use the SDK route under its agreement. |
| Pi / fx | First-party docs describe programmable harnesses; Pi explicitly documents separate-process RPC and provider connections. [Pi docs](https://pi.dev/docs/latest), [fx](https://fx.sh/). | Neither harness can confer a model vendor's subscription rights. Backend policy and credentials remain separate validation. |

## Import, resume and live attach are different operations

**Evidence:** the current Codex scanner discovers stored rollout history. Import writes a native-thread identity/resume cursor and a provider-thread record with `providerSessionId: null`. Resuming subsequently binds the conversation to a T3 runtime. The historical record's projected idle value is not authoritative observation that an independent CLI has stopped. The importer’s ownership guard concerns T3 records, not every process on the machine. [Scanner][scanner], [importer][importer], [Codex adapter][codex].

ACP registry import is conditional on advertised session-list/import support. Pi uses native session files; Claude SDK can resume/fork native conversations. Those facilities preserve context but do not prove access to another live owner's callbacks. Provider switching can instead use a portable handoff summary, which is neither native resume nor full state migration. [ACP guide][acpdoc], [Pi guide][pidoc], [Claude adapter][claude], [provider design][adding].

**Exception to an overly broad ownership claim:** OpenCode accepts a configured external server URL and uses its native API/events; T3 need not own that server process. This still does not imply a universal attach-to-any-agent mechanism or guaranteed safe concurrent writers. [OpenCode guide][ocdoc], [server connection][oc2server].

For Tomigarchy, imported histories are **historical threads** until current observation is established. An independently started thread becomes **observed** only through a verified event/owner interface. A companion-started thread can be owned by a shared daemon; launch origin and execution ownership remain separate, as ADR-0003 requires. This is an **inference/application** of the source to [CONTEXT.md](../../CONTEXT.md), not a new ADR.

## Should OpenAI Agents SDK be the common integration point?

**For T3-style integration, no.** The inspected driver registry, infrastructure and adapters do not route their work through `@openai/agents`. OpenAI's SDK supports model-provider adapters and a configurable agent runtime; that is useful for creating our own agent across model APIs. It does not by itself normalize existing Codex/Claude/Pi sessions, expose their approval callbacks, preserve their native tools or grant subscription access. [T3 infrastructure][infra], [adapter contract][adapter], [OpenAI model/provider docs](https://developers.openai.com/api/docs/guides/agents/models).

**Inference:** choose a common **companion contract above native harnesses**, with separate adapters below it. OpenAI Agents SDK could later implement one additional Tomigarchy-owned agent provider, if the product needs one. It would not replace the adapters for existing user agents. ACP is closer to a common client-to-agent protocol for participating harnesses, but T3's dedicated flavors and capability fallbacks demonstrate the remaining differences. [Provider extension guidance][adding], [ACP guide][acpdoc].

## What Tomigarchy should copy, and what remains hard

**Recommendation, consistent with ADR-0001 and ADR-0003:** retain the small broker/presentation separation and implement Codex first. Copy these design principles from T3 rather than importing its whole orchestration engine:

1. Address commands by environment, provider instance, native thread and current request/turn identity. Separate account configuration from driver type.
2. Keep native protocols, process ownership, auth, discovery and reconciliation in adapters. Let the panel consume provider-independent snapshots and capability-gated actions.
3. Treat execution, attention, unread outcome and freshness independently. Preserve async questions and background work without claiming the user's task is finished.
4. Make retries idempotent, reject stale decisions, and replace stale client state after gaps. Durable native history is not durable live control.
5. Preserve provider permission semantics and native option IDs; disabling a UI control is not enforcing an agent sandbox.
6. Keep authentication with the selected supported route. Default to existing native auth for the shared-owner Codex experiment; a managed sign-in feature introduces separate token custody, refresh and deployment-policy work.

Basis: [provider boundaries][constraints], [adapter contract][adapter], [transaction/replay design][overview], [ADR-0001](../adr/0001-provider-independent-thread-state.md), [ADR-0003](../adr/0003-shared-codex-owner-with-omarchy-panel.md).

**Complexity remains:** owner discovery and admission; exact native-version compatibility; account/workspace isolation; startup/cancel races; pending approvals after reconnect; late subagent results; provider-initiated continuation; history versus current observation; environment-local tools and filesystem authority; secure refresh/revocation; remote OAuth callbacks; model entitlement versus catalog; and replay/projection evolution. T3's implementation explicitly handles many of these, so “one SDK integration” is not an accurate effort estimate. [Provider implementation traps][adding], [recovery][recovery], [managed authentication][chatgptauth].

Copying T3's child-owned Codex launch as the production design would **conflict with ADR-0003's requirement** to follow and control independently started threads through the same shared owner. That change would need an explicit ADR reconsideration; this report makes none.

## Concrete next validation

**First, a separate authorized runtime experiment:** pin the actual Codex binary and shared-daemon version, then use the existing ADR-0003 panel proof with one CLI and one companion connected to the same owner. Start one thread from each, warm-join while a turn runs, send a reply, answer one permission request, attempt competing/stale responses, disconnect/reconnect the panel, and restart the owner. Record native IDs, current capabilities and freshness without storing tokens. Success means both launch origins are observable/control-capable through the verified owner, and lost ownership removes control. A second-process history resume must not substitute for attachment.

**Then validate authentication independently:** document the intended deployment (local open-source, paid, self-hosted or hosted), workspace administrator constraints and exact provider route. If managed OpenAI sharing is desired, use Tomigarchy's own client identity and consent flow; verify one successful inference, token renewal, revocation and account switching in a test account. Do not reuse T3's registration or another harness's extracted tokens. For Claude, settle the intended unmodified-binary/SDK arrangement against the current first-party restrictions before promising subscription support.

**Finally, exercise the seam with one contrasting future provider:** replay real normalized lifecycle/attention traces and test unsupported capabilities. Choose an ACP or Claude route only after policy and ownership are settled. T3's guidance recommends real-provider replay fixtures because hand-written mock frames miss protocol behavior. [Test guidance][adding]. No runtime experiment, credentials access or policy approval occurred during this report.

## Version-pinned source references

Every reference below uses the November 7 commit above. File-level links are intentional where a claim spans multiple methods; narrower links identify key entry points.

[drivers]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/provider/builtInDrivers.ts
[adapter]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/provider-core/src/server/ProviderAdapter.ts
[adapter-ops]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/provider-core/src/server/ProviderAdapter.ts#L628-L713
[driver-contract]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/provider-core/src/server/driver.ts
[constraints]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/docs/internals/providers.md
[adding]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/docs/internals/adding-a-provider.md
[overview]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/docs/internals/overview.md
[infra]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/provider/ProviderOrchestrationAdapterInfrastructure.ts
[instances]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/provider/ProviderInstanceRegistry.ts#L226-L285
[registry]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/provider/ProviderRegistry.ts
[sessions]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/orchestration-v2/ProviderSessionManager.ts#L2159-L2255
[session-id]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/orchestration-v2/Orchestrator.ts#L1198-L1217
[client-command]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/client-runtime/src/operations/commands.ts#L270-L280
[ws]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/ws.ts#L2043-L2078
[pump]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/orchestration-v2/ProviderSessionManager.ts#L1960-L2088
[ingestor]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/orchestration-v2/ProviderEventIngestor.ts
[client-state]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/client-runtime/src/state/threadExecution.ts
[requests]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/orchestration-v2/RuntimeRequestService.ts#L77-L134
[connection]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/docs/internals/connection-runtime.md
[threadstream]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/orchestration-v2/ThreadStream.ts
[recovery]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/orchestration-v2/ProviderRuntimeRecoveryService.ts
[orchestrator]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/orchestration-v2/Orchestrator.ts
[codex]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/orchestration-v2/Adapters/CodexAdapterV2.ts
[codex-factory]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/orchestration-v2/Adapters/CodexAdapterV2.ts#L1570-L1636
[codex-caps]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/orchestration-v2/Adapters/CodexAdapterV2.ts#L240-L270
[codex-steer]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/orchestration-v2/Adapters/CodexAdapterV2.ts#L7260-L7320
[codexdriver]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/provider/Drivers/CodexDriver.ts
[codexdoc]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/docs/user/providers-codex.md
[codexhome]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/provider/Drivers/CodexHomeLayout.ts
[claude]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/orchestration-v2/Adapters/ClaudeAdapterV2.ts
[claude-caps]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/orchestration-v2/Adapters/ClaudeAdapterV2.ts#L398-L433
[claude-query]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/orchestration-v2/Adapters/ClaudeAdapterV2.ts#L1148-L1598
[claudedriver]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/provider/Drivers/ClaudeDriver.ts
[claudedoc]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/docs/user/providers-claude.md
[serverpackage]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/package.json
[ocdoc]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/docs/user/providers-opencode.md
[oc2server]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/provider-opencode/src/server/v2/OpenCode2Server.ts
[oc2client]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/provider-opencode/src/server/v2/OpenCode2Client.ts
[ocpackage]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/provider-opencode/package.json
[acpdoc]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/docs/user/providers-acp.md
[acp]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/provider-acp/src/server/adapter.ts
[acpruntime]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/provider-acp/src/server/AcpSessionRuntime.ts
[grok]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/provider-grok/src/server/acpSupport.ts
[grokstatus]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/provider-grok/src/server/status.ts
[fx]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/provider-fx/src/server/acpSupport.ts
[fxdoc]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/docs/user/providers-fx.md
[agdoc]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/docs/user/providers-antigravity.md
[agprofile]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/provider/antigravityAuthSupport.ts
[kiro]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/provider-kiro/src/server/acpSupport.ts
[kirodoc]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/docs/user/providers-kiro.md
[pi]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/provider-pi/src/server/adapter.ts
[pidoc]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/docs/user/providers-pi.md
[muse]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/provider-muse/src/server/sdk.ts
[musedoc]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/docs/user/providers-muse.md
[cursor]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/provider-cursor/src/server/CursorAgentSdk.ts
[cursoradapter]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/provider-cursor/src/server/adapter.ts
[cursorauth]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/provider-cursor/src/server/auth.ts
[cursorstore]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/provider-cursor/src/server/credentialStore.ts
[cursorpackage]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/packages/provider-cursor/package.json
[authservice]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/provider/ProviderAuthService.ts
[chatgptauth]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/provider/CodexChatGptAuth.ts
[managed]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/provider/CodexManagedRuntime.ts
[tokenbroker]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/provider/CodexManagedTokenBroker.ts
[handoff]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/provider/CodexChatGptHandoff.ts
[credstore]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/provider/ProviderCredentialStore.ts
[secretstore]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/auth/ServerSecretStore.ts
[scanner]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/project/AgentSessionScanner.ts
[importer]: https://github.com/pingdotgg/t3code/blob/25bf84ab07f53f141c20239c63e383823a9d5ea0/apps/server/src/project/AgentSessionImporter.ts
