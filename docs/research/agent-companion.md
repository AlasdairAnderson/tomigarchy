# An Omarchy agent companion: evidence and feasibility

Research snapshot: **2026-10-30**. Research only; no implementation, issue, PR, or architectural decision is created by this report. “Pets” is the feature interpreted from the original “pest” wording.

## Finding

**A custom Omarchy companion is feasible as a local status UI, with provider-specific adapters.** Start with a read-only companion for explicitly registered local sessions, then add a Codex-powered launch/resume path. Do not promise universal discovery of every desktop, web, terminal, and remote agent conversation, or interchangeable subscription credentials.

There is an especially good fit in current Omarchy upstream: it already has a Quickshell plugin framework and an Agents widget. The latter displays subscription usage and limits; it is not documented as a live, per-thread execution monitor. Build on the plugin framework and keep usage metering separate from execution status. [Omarchy plugin manual](https://github.com/omacom/omarchy/blob/717175d4a8c5a12f6c0fff10dcc3c1c08ef3a0d1/manual/32-shell-plugins.md), [Agents widget](https://github.com/omacom/omarchy/blob/717175d4a8c5a12f6c0fff10dcc3c1c08ef3a0d1/shell/plugins/agents/README.md).

The closest justified product description is **“a desktop companion for the coding agents you run”**, initially with explicit coverage indicators. “Your subscription works with any agent” is not justified. Provider documentation distinguishes native CLI login, third-party applications, OAuth grants, and API billing.

## Evidence, dates, and limits

Sources below were actually fetched during this research, through official documentation or upstream source. Search snippets and third-party summaries were not used as evidence. Documentation describes what was available when fetched; undated pages do not establish a launch date or historical availability. A successful fetch does not verify account entitlement, a working installation, or runtime behavior on this machine.

Repository snapshots used:

- Omarchy’s current repository is `omacom/omarchy`, default branch `quattro`; the fetched tree resolved to `717175d4a8c5a12f6c0fff10dcc3c1c08ef3a0d1`. The old `basecamp/omarchy` identity redirects. [Repository metadata](https://api.github.com/repos/omacom/omarchy), [snapshot](https://github.com/omacom/omarchy/tree/717175d4a8c5a12f6c0fff10dcc3c1c08ef3a0d1).
- T3 Code `main` resolved to `f012fa210dbf464a5ea68fe9071ee377682f8d66`, whose commit timestamp is 2026-10-30T16:01:03Z. Its current architecture must not be inferred from older articles. [Commit](https://github.com/pingdotgg/t3code/commit/f012fa210dbf464a5ea68fe9071ee377682f8d66).
- Local Work Pets package version `0.1.6` is **local integration evidence**, not a public API specification or a verified desktop implementation. Its contracts were read without calling Pets mutation tools.

“Supported” below means a documented surface exists, not that an integration has been built and tested. “Unsupported” includes an explicit exclusion or a route that should not be promised under the cited contract. “Unknown” means the reviewed sources do not establish it. Recommendations are marked **Proposal** or **Inference**.

## What ChatGPT Pets currently does

The official guide documents macOS/Windows floating companions with quick chat and a multi-chat activity tray. The four states are running, needs input, ready with unread activity, and blocked by failure/system error. Priority is input, blocked, ready, running. Custom desktop pets remain local rather than automatically syncing to web. Web pets appear in supported Work chats without the floating overlay/tray. CLI pets track the current session, require supported terminal graphics, and exclude tmux/Zellij; the IDE extension has no pet overlay. [Pets](https://learn.chatgpt.com/docs/pets).

Linux now has an official desktop **preview**, including Arch support. Its guide says native Wayland is experimental, XWayland is used when available, and floating windows, positioning, focus, and shortcuts may be incomplete. The Pets guide specifically documents the floating feature for macOS/Windows; Linux preview availability alone does not establish working Pets parity on Hyprland. Computer Use is not yet supported by that Linux preview. [Linux desktop guide](https://learn.chatgpt.com/docs/linux/linux-app).

Public command documentation includes `codex://threads/<thread-id>` and a Pets install deep link. These are navigation/install entry points, not a documented cross-provider status feed. [Desktop commands](https://learn.chatgpt.com/docs/app/commands).

**Unknown internals:** the reviewed public sources do not establish Pets’ UI framework, renderer, IPC, thread aggregation algorithm beyond its visible priority, persistence schema, or a public third-party subscription to the native activity tray. Do not claim that reproducing the appearance grants access to its underlying conversations. OpenAI explicitly says its third-party plan-usage authorization does not grant existing ChatGPT conversation/context access. [Plan-usage overview](https://developers.openai.com/siwc/token-sharing-open-source).

### Local artwork and lifecycle contract

The installed [create-pet skill](/home/kingbooty/.codex/plugins/cache/openai-curated-remote/work-pets/0.1.6/skills/create-pet/SKILL.md), [sprite contract](/home/kingbooty/.codex/plugins/cache/openai-curated-remote/work-pets/0.1.6/references/sprite-sheet-contract.md), and [lifecycle skill](/home/kingbooty/.codex/plugins/cache/openai-curated-remote/work-pets/0.1.6/skills/pets/SKILL.md) establish the following **for this host integration**:

- Transparent PNG/WebP, at most 20 MiB; 192×208 cells in eight columns. V1 is 1536×1872, nine rows; v2 is 1536×2288, eleven rows.
- Nine animation rows: idle, running-right, running-left, waving, jumping, failed, waiting, running, review. “Running” means focused work; directional running means movement/dragging. V2 adds sixteen clockwise look poses across two rows. Animation names are not an exhaustive execution-state protocol.
- Stable pet IDs survive updates; names and temporary download URLs are not identity. Creation/update requires validation of the exact bytes, upload-session preparation, and readback. Selection is distinct from creation.
- Tool names such as `validate_pet_spritesheet`, `prepare_pet_upload`, `create_pet`, `update_pet`, and `select_pet` describe an authenticated host workflow. Their existence here is not permission to call private endpoints from an Omarchy program.

The public web upload guide currently names the v1 dimensions, while this local creation workflow requires v2 for newly created pets. Treat that as a surface/version difference requiring compatibility checks, not evidence that public web upload accepts v2. [Public Pets guide](https://learn.chatgpt.com/docs/pets).

**Proposal:** use independently owned/licensed artwork and a documented local animation manifest. A simple companion can begin with idle/working/attention/error/stale artwork; neither ChatGPT atlas compatibility nor sixteen gaze directions is necessary to prove the status UI.

## Provider integration and subscription boundaries

### OpenAI / Codex

App-server exposes thread start/read/list/resume, loaded-thread inventory, status changes, turn/item events, and approval requests over bidirectional JSON-RPC. Runtime states include `notLoaded`, `idle`, `systemError`, and `active` with flags such as `waitingOnApproval`. `thread/read` does not resume; `thread/resume` loads/subscribes. Stored-list pagination and source filters matter. WebSocket transport is explicitly experimental/unsupported; prefer a managed local stdio subprocess. [App-server protocol](https://learn.chatgpt.com/docs/app-server).

Codex documents ChatGPT subscription login separately from usage-priced API-key login. Native authentication can be cached in a keyring or `auth.json`, and managed login refreshes tokens. Treat these credentials like passwords and let Codex own them when using native login. A documented native credential-transfer procedure is not blanket permission to make a new product impersonate an existing client. [Authentication](https://learn.chatgpt.com/docs/auth).

There is now also an explicit **Sign in with ChatGPT plan-usage route for open-source, locally hosted apps**. It uses client registration, user consent, a stable per-host identifier, and app-owned credentials; paid/remotely hosted offerings are directed to an interest process. It does not expose existing ChatGPT chats. [Overview](https://developers.openai.com/siwc/token-sharing-open-source).

That route has a specific app-server configuration: provide the authorized OAuth access token to the child, identify the application during initialization, use Responses HTTP, and refresh/restart/resume when renewing the environment-supplied token. A model catalog is not proof of entitlement; a completed inference verifies that particular request. [App-server plan-usage integration](https://developers.openai.com/siwc/token-sharing-open-source/codex-app-server).

The plan-usage preview has narrower API capabilities than a generic API key: streaming/nonstored requests, restricted fields/tools, and no persistent Responses conversation storage. Local app-server history/resume still works. Do not advertise hosted connectors, image generation, native computer use, or API parity through this route. [Preview limitations](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations).

**Inference:** this is the strongest first launch/control adapter. It still needs a version-pinned experiment to establish discovery and live observation of sessions owned by *other* running Codex processes. A thread found on disk, or `notLoaded` in this server, does not prove it is idle everywhere. Do not resume another live session merely to inspect it.

### Anthropic / Claude Code

Hooks provide lifecycle and input/permission notifications; user-prompt, stop/failure, session, and subagent events can feed a local observer. Notification timing is not instantaneous or universal. Stop may be continued by another hook; current Stop payloads can include background tasks and scheduled work. A stop event alone must not mean “the whole project is complete.” [Hooks reference](https://code.claude.com/docs/en/hooks), [notification integration guide](https://code.claude.com/docs/en/hooks-guide).

The Agent SDK supplies streams, sessions, tools, and permission controls. Session IDs support resuming history, while filesystem snapshots are separate. A live SDK host can handle permission/user-input callbacks, whereas an external observer should bring the user back to the owning terminal. [SDK overview](https://code.claude.com/docs/en/agent-sdk/overview), [sessions](https://code.claude.com/docs/en/agent-sdk/sessions), [permissions](https://code.claude.com/docs/en/agent-sdk/permissions).

**The contractual distinction is material.** Native Claude Code supports personal subscription login. Current compliance guidance permits an end user to sign into the unmodified binary on a platform under its stated conditions, including direct user billing and leaving authentication methods intact. It separately prohibits third-party developers from offering their own claude.ai login, collecting/intermediating those credentials, or routing subscription requests for users. SDK guidance directs third-party products to API authentication unless approved. Do not flatten these into either “all wrappers are forbidden” or “any SDK app can use Max.” [Native authentication](https://code.claude.com/docs/en/authentication), [legal and credential rules](https://code.claude.com/docs/en/legal-and-compliance), [SDK restriction](https://code.claude.com/docs/en/agent-sdk/overview).

**Proposal:** initially support observational hooks around user-run, unmodified Claude Code, and terminal focus. An SDK-backed custom agent uses the documented API route or explicit provider approval. Confirm the exact distributed launcher design against the current binary-hosting conditions before marketing subscription support.

### Google / Gemini CLI

The official CLI documents Google sign-in for eligible free/paid accounts, including AI Pro/Ultra; headless mode reuses cached authentication if present. API-key and Vertex routes are separate. [Authentication](https://geminicli.com/docs/get-started/authentication/).

Headless streaming emits JSONL `init`, `message`, `tool_use`, `tool_result`, `error`, and `result`; use the final outcome and exit code rather than treating every warning as fatal. Hooks expose session/agent/tool lifecycle and advisory notifications, but run synchronously and must be fast and schema-correct. [Headless reference](https://geminicli.com/docs/cli/headless/), [hooks](https://geminicli.com/docs/hooks/).

Session list/resume flags offer project-scoped discovery and continuation. Current reference pages disagree on the spelling/stability of ACP flags, so ACP should be gated by an installed-version capability probe, not hardcoded from one page. [Configuration reference](https://geminicli.com/docs/reference/configuration/), [CLI cheatsheet](https://geminicli.com/docs/cli/cli-reference/).

Google explicitly prohibits directly using the services behind Gemini CLI through third-party software with Gemini CLI OAuth. Running/observing the actual CLI is technically different from extracting its token and calling its backing service; the reviewed sources do not grant blanket permission for a commercial custom subscription agent. [Terms and privacy notice](https://geminicli.com/docs/resources/tos-privacy/).

**Proposal:** optional CLI observation/headless experiments after Codex, with no token extraction. Interactive approvals require a separately validated control transport; streamed tool events alone are not an approval-response API.

## Supported / unsupported / unknown matrix

| Capability | Supported evidence | Unsupported / do not promise | Unknown or validation needed |
|---|---|---|---|
| Native ChatGPT companion | Desktop Pets, web/CLI variants | IDE floating overlay; web desktop tray | Linux floating Pets parity on Hyprland |
| Custom artwork | Local host atlas/lifecycle contracts | Private Pets MCP as a public Linux API | Public v2 upload compatibility; built-in artwork reuse rights |
| Omarchy extension | Current QML plugin manifest, lifecycle, UI kinds | Treating third-party facade as a sandbox | Installed Omarchy version and third-party service/panel behavior |
| Codex managed sessions | App-server lifecycle/status/approval protocol | Treating unreadiness or `notLoaded` as idle; production guarantee for experimental WS | Attach/observe every external CLI/app process |
| OpenAI subscription access | Native Codex login; OSS local plan-usage flow | Generic API parity, imported ChatGPT history, unrestricted SaaS use | User/workspace eligibility and successful inference |
| Claude monitoring | Native lifecycle hooks; SDK-controlled streams | Observer silently approving; SDK product freely reusing Max login | Exact launcher compliance and external-session reconciliation |
| Claude subscriptions | User login to unmodified binary under current conditions | Product-owned claude.ai sign-in/token intermediary | Any provider approval specific to this product |
| Gemini monitoring/auth | CLI JSONL, hooks, cached native login, session commands | Third-party direct backing-service calls with CLI OAuth | ACP version/approval behavior and distribution terms |
| T3 integration | Source-defined authenticated RPC and provider adapters | Assuming stable third-party plugin API or vendor auth permission | Supported external read-only client contract/version policy |
| Cross-agent status | Feasible for registered sessions with observable events | Universal coverage of web/mobile/other machines by local process scanning | Provider child-agent correlation and remote registration |

Evidence for each row is in its provider/product section; proposal rows do not assert existing product functionality.

## Status semantics and discovery: proposed contract

Use separate dimensions rather than a single misleading green/red state:

| Dimension | Proposed values | Rule |
|---|---|---|
| Coverage | managed, observed, imported-history | Says what the companion can actually see/control |
| Connection | connected, reconnecting, offline | Describes the adapter, not whether an agent is working |
| Freshness | current, stale, unknown | Preserve last-known state and its observation time |
| Execution | running, waiting-approval, waiting-answer, idle, completed, failed, interrupted | Only change on authoritative provider evidence |
| Attention | pending request IDs, unread completion IDs, acknowledged | UI-owned unread state is separate from provider success |

**Unknown** means no trustworthy current observation exists. **Stale** means a prior observation exists but continuity was lost. Neither means idle or failed. A long tool call can be quiet while running: timeout should assess adapter/transport health, not demand continuous token output. A live PID proves a process exists, not that it is computing. Completion means a turn/run finished; it does not prove tests passed, requirements were met, or all descendants finished.

Proposal for a conservative aggregate: unresolved input first, confirmed failure second, unread completion third, active work fourth, observed idle last; always show a separate stale/unknown count. Keep pending questions independently of execution: a nonblocking question can coexist with ongoing work. Do not clear it just because a turn ended. T3’s provider constraints explicitly handle this case. [T3 provider constraints](https://github.com/pingdotgg/t3code/blob/f012fa210dbf464a5ea68fe9071ee377682f8d66/docs/internals/providers.md).

Persist environment ID, provider instance/account reference, native session/thread ID, parent ID when supplied, workspace path, process generation, last event sequence/ID, observed timestamp, last-known execution state, pending-request identity, and owner launch/focus target. Avoid storing a full prompt just to label a status row.

Discovery/resume rules:

1. Register sessions when launched or when their configured hooks announce them. Record the observing adapter’s scope visibly.
2. Use documented inventories for history; paginate and account for archive/source/project filters. Imported history has unknown live state until reconciled.
3. On reconnect/restart, acquire a fresh snapshot and then reconcile buffered events with deduplication. An adapter epoch prevents delayed events from an old process overwriting a new run.
4. Opening/focusing is distinct from resuming execution. Resume only the selected native ID in its owning workspace/account/environment, with user intent and no duplicate active owner. Never use “latest” across unrelated projects.
5. Parent and child sessions are independent records. Collapse them visually only when an authoritative parent relation exists; terminal ancestry and filenames are heuristics and must be labeled as such.
6. Missing events, killed terminals, deleted history, authentication loss, suspend, and remote outages must retain uncertainty. Expiring a stale row is a retention action, not evidence of successful completion.

## T3 Code: useful architecture, not an authentication exemption

T3’s current architecture keeps provider processes, credentials, Git, and workspaces on the execution server. Clients communicate over authenticated RPC; authorization is also checked per method. Provider differences sit behind adapters. The event log, transactional projections, command receipts, and outbox distinguish committed intent from completed side effects. These are useful patterns for a companion’s reconnect and status model. [Architecture](https://github.com/pingdotgg/t3code/blob/f012fa210dbf464a5ea68fe9071ee377682f8d66/docs/internals/overview.md).

Its current source describes a server wrapping existing agents, with desktop, web, and mobile surfaces. A small status UI should not adopt its entire Git/checkpoint/orchestration stack merely to animate a pet. [README](https://github.com/pingdotgg/t3code/blob/f012fa210dbf464a5ea68fe9071ee377682f8d66/README.md).

Two choices remain open: a thin version-pinned client of an existing T3 environment, or independent adapters with a smaller local contract. The former reuses normalized state but depends on T3’s evolving RPC/authorization model; the latter limits dependencies but duplicates difficult normalization. T3 source implementation is evidence that an integration is technically attempted, not permission from each provider to reuse subscription tokens. Its own account/process isolation constraints are worth following. [Provider constraints](https://github.com/pingdotgg/t3code/blob/f012fa210dbf464a5ea68fe9071ee377682f8d66/docs/internals/providers.md).

T3’s fetched root license is MIT, copyright 2026 T3 Tools Inc.; copied substantial code needs its notice. This does not license provider services, credentials, trademarks, every dependency, or unrelated artwork. [License](https://github.com/pingdotgg/t3code/blob/f012fa210dbf464a5ea68fe9071ee377682f8d66/LICENSE).

## Omarchy packaging and desktop boundaries

Current upstream supports namespaced plugins installed in `~/.config/omarchy/plugins/`, a `manifest.json` schema, QML entry points, and bar-widget/panel/overlay/menu/service/bar kinds. Git-based add/update/remove, validation, and cloning built-ins are documented. A panel is a floating window; plugin lifecycle and configuration are already available. [Plugin manual](https://github.com/omacom/omarchy/blob/717175d4a8c5a12f6c0fff10dcc3c1c08ef3a0d1/manual/32-shell-plugins.md).

Third-party plugins have narrower service/lifecycle facades than built-ins. A plugin should not assume it can read another plugin’s live service or sensitive authentication state. The facade is an API boundary, **not a same-process security sandbox**; plugins execute as the user within the long-lived shell. Keep network/protocol parsing and agent processes in a separate broker so a malformed event does not crash the desktop. [Shell reference](https://github.com/omacom/omarchy/blob/717175d4a8c5a12f6c0fff10dcc3c1c08ef3a0d1/docs/omarchy-shell.md).

**Proposal:** a new namespaced companion plugin with a bar-widget and summoned/persistent panel, plus an independently supervised per-user broker. The broker owns adapters and writes a minimal atomic snapshot or serves a permission-restricted local socket; QML reads only presentation state. Prototype a floating pet before committing to cursor tracking, arbitrary positioning, or input transparency. Test scale, multiple monitors, lock/unlock, suspend, focus, and fullscreen behavior on the target Hyprland build.

Use user configuration and documented lifecycle entry points; do not patch package-owned `/usr/share/omarchy`. Hooks and menu entries are also available for simple lifecycle integration. Older Omarchy 3 advice about Waybar and `.conf` files must not be applied unconditionally to current Quattro’s QML/Lua setup. [Dotfiles and hooks](https://github.com/omacom/omarchy/blob/717175d4a8c5a12f6c0fff10dcc3c1c08ef3a0d1/manual/31-dotfiles.md).

The existing Agents panel’s usage records, periodic refresh, quota meters, and optional cross-device aggregation are adjacent capabilities. They are not a trustworthy clock for active thread state. In particular, do not copy its credential-reading collectors merely to obtain running/idle status. [Agents data contract](https://github.com/omacom/omarchy/blob/717175d4a8c5a12f6c0fff10dcc3c1c08ef3a0d1/shell/plugins/agents/README.md).

## Approval, privacy, artwork, and remote boundaries

**Proposal — approvals:** start with “open owning session” only. Adding inline approvals is a separate control feature: bind each response to environment, provider instance, thread, turn, request ID, operation and scope; show command/path/domain and durable permission changes; reject expired or already-resolved requests. Pet clicks, notifications, animation, unread clearing, or switching accounts must never authorize a tool. Do not enable bypass/YOLO to simplify UI. In Codex specifically, `thread/shellCommand` is a full-access, out-of-sandbox path and must not be used as a convenient generic agent command transport. [App-server approvals and shell command](https://learn.chatgpt.com/docs/app-server), [Claude permission controls](https://code.claude.com/docs/en/agent-sdk/permissions).

**Proposal — privacy:** collect IDs and status metadata by default; titles/project paths can still disclose client names or sensitive work. Provide redacted titles, per-project exclusions, retention/delete controls, no prompt/tool-output logging by default, and no telemetry unless explicitly configured. Never put OAuth tokens in QML, snapshots, URLs, notifications, logs, or a synced folder. Hooks should emit a minimal bounded event through a local helper and return promptly without changing provider decisions. Local observation does not make inference offline; each CLI’s applicable service/privacy terms still apply. [Gemini service/privacy distinctions](https://geminicli.com/docs/resources/tos-privacy/).

**Proposal — asset rights:** commission/create an original character or accept user-supplied assets with explicit redistribution rights. Record author, source, license, attribution and modifications beside the sheet. Do not extract ChatGPT built-ins or treat an install/download mechanism as an artwork license. Root MIT licenses for Omarchy and T3 cover their licensed software, not a blanket grant over provider characters/logos or user uploads. The inspected Pets docs did not establish a redistribution license for built-in pet art. [Omarchy license](https://github.com/omacom/omarchy/blob/717175d4a8c5a12f6c0fff10dcc3c1c08ef3a0d1/LICENSE), [T3 license](https://github.com/pingdotgg/t3code/blob/f012fa210dbf464a5ea68fe9071ee377682f8d66/LICENSE).

**Proposal — remote:** keep execution, filesystem paths, native sessions and credentials on the machine that owns the workspace. A local pet observes a remote broker only after explicit authenticated registration; it cannot infer remote/web/mobile activity from local logs. Use encrypted authenticated transport and read-only scope first; reconnect must mark status stale until reconciled. The browser cannot generally provide native desktop overlay/focus semantics. A remote session ID cannot safely be resumed against a local checkout just because the path string matches. T3’s server-ownership model is a useful reference. [T3 architecture](https://github.com/pingdotgg/t3code/blob/f012fa210dbf464a5ea68fe9071ee377682f8d66/docs/internals/overview.md).

## Phased MVP and exit criteria

These are proposed phases, not implementation commitments or delivery estimates.

| Phase | Concrete deliverable | Exit criteria |
|---|---|---|
| 0: prove the surface | Version audit; plugin panel/bar prototype; original static/animated asset; simulated events | Works on installed Omarchy/Hyprland; disable/remove cleanly; reduced motion; no focus theft; multiple-monitor/scale checks |
| 1: useful observer | Local broker; registered Claude/Gemini hook observation where configured; minimal status list and terminal focus | Demonstrate concurrent sessions, pending input, normal completion, interruption, killed process, sleep and broker restart; no false idle/success; no transcript/token collection |
| 2: Codex managed pilot | Local stdio app-server adapter; explicit launch/read/history/resume; supported native or OSS-plan authentication selected deliberately | Real turn succeeds; sandbox/approval settings preserved; pagination/filter handling; failed/interrupted turns distinguished; reconnect and duplicate-owner protection; account isolation |
| 3: broader integration | Choose T3 read-only bridge versus more direct adapters; optional inline approvals and Gemini control only after capability/legal checks | Versioned adapter contract, request correlation, stale approval rejection, background/subagent cases, provider update compatibility fixtures |
| 4: remote/polish | Authenticated remote broker; optional quick prompt, gaze/drag animations, licensed asset packs | Per-environment state and authorization; transport loss honest; no credential sync; lock/privacy review; no claim of native ChatGPT web-history coverage |

The smallest credible first release is a pleasant **status-and-focus companion**, not a new multi-provider autonomous harness. If the actual user value requires launching tasks immediately, prioritize Phase 2 over adding more observational providers. BYO-subscription launch support should be advertised per provider and authentication route, with API-key modes identified separately.

## Open questions and research gaps

1. Which installed Omarchy release/commit is the target, and does it expose the same current upstream plugin contract? Repository evidence is not an installation test.
2. Is the goal to observe existing terminal/T3 work, to launch new work, or both? Universal passive observation remains unproven.
3. Should an existing T3 server be authoritative? No stable public companion-plugin contract was established; inspect its exact RPC scopes/version negotiation before choosing a bridge.
4. Can one Codex observer reliably reconcile active sessions owned by other processes without resuming them? Test multiple app-server/CLI owners and the installed control-socket behavior explicitly.
5. Which provider/account/workspace grants are available to the user? No login, entitlement check or paid inference was performed.
6. What exact launcher/SDK distribution model fits Anthropic’s current binary-hosting versus custom-product restrictions? Obtain provider clarification if the intended packaging crosses that boundary.
7. Does the installed Gemini release provide a stable interactive approval transport and consistent ACP mode? Current reference inconsistency needs runtime resolution.
8. How much thread metadata may appear on a shared screen, and are remote machines in scope? These affect storage, authentication and UI defaults.
9. Who owns the custom sprite rights, and is ChatGPT sheet interoperability actually useful? Public/local v1/v2 differences need testing before claiming import/export compatibility.
10. Native Pets internals and a general public activity-tray API remain undocumented in the sources reviewed. This report does not reverse-engineer them or claim their absence across all possible private integrations.
