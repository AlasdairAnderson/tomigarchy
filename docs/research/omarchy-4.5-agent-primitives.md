# Omarchy 4.5 agent primitives: reassessing the companion

Research date: **2026-11-05**. Source investigation only; no agent execution, inference, live-session attachment, credential inspection, desktop changes or issue mutations.

Review completed **2026-11-07** after recovering this report from an interrupted research run. Rechecked the official 4.5 announcement, release-pinned launcher and usage contract, Herdr's pinned input implementation, installed Codex quota collector source, ADR-0003 and issue 8. The release baseline and conclusions below remain unchanged; local package observations and development-branch comparisons retain their original November 5 observation date.

## Finding

**Keep ADR-0003's shared Codex owner and minimal panel validation. Omarchy 4.5 supplies useful desktop hosting, launch and account-selection infrastructure, but its built-in Agents panel does not supply live thread discovery, replies or approvals.** Its use of Codex app-server is a short-lived account-limits probe, not attachment to the CLI's execution owner. Native-looking terminal monitors are a separate category: Herdr exposes real terminal status/focus/input primitives, while amon is a separate community project. Neither is evidence that Omarchy has implemented our Codex request-correlated control contract. [Released Agents contract][agents], [Codex collector][collector], [Herdr implementation][herdr-actions], [amon][amon]

The largest correction to the earlier research is specificity, not an architectural reversal: panel hosting is now verified in a released tag and matching installed files; account switching requires explicit identity boundaries; and Omarchy's convenience Codex launcher selects automatic approval behavior, making it unsuitable unchanged for the planned explicit-approval demonstration. [Launcher][launch], [account routing][account-exec]

## Evidence baseline and scope

**Evidence** below means inspected primary documentation/source or a stated local read-only observation. **Inference** means our interpretation or recommendation. **Unverified** means neither source inspection nor a runtime demonstration established the claim.

Read the root `AGENTS.md`, `CONTEXT.md`, README, all three ADRs, every file in `docs/agents/`, and all three existing research reports. Read GitHub issues **6, 7, 8, 9, 10, 11, 12 and 13**, including comments, using the repository-prescribed `gh` CLI. Issue 6 is closed with a decision; 7–13 are open. Its resolution and the detailed spec, rather than the original status-only research proposal, define the current requirement. [Decision #6][i6], [spec #7][i7]

Primary-source discovery was cross-checked with web browsing, including the official release announcement. Source files, trees, tag objects and comparisons were fetched through the connected GitHub tools. No source or docs were inferred from search-result absence alone.

### Pins and release boundary

- **R — released Omarchy `v4.5.0`:** annotated tag object `97e664bd971fa5a8691d89440d3738143499c438`, resolving to commit **`ac2690cd7be4f47e4a255f5e2e78d904d436b068`**. GitHub lists publication on November 5. This is the baseline for every Omarchy source reference below unless marked U. [Release][release], [tag object][tag], [official announcement][news]
- **U — default development branch `quattro`:** **`6194f4606c585da8b839b87df9120b7d796afedf`**, commit timestamp 2026-11-05T05:02:13Z. There is no `main` ref at lookup. “Later main” therefore means newer development-tree content, not a literal branch named main. The GitHub comparison reports **diverged**, not a simple descendant release history; cherry-picked/backported equivalents cannot be classified by commit date alone. File/tree comparisons establish the exclusions below. [U commit][upstream], [comparison][compare]
- **Local:** `~/.local/share/omarchy` resolves to `/usr/share/omarchy`, a packaged tree without Git metadata. `pacman -Q` reports `omarchy 4.5.0-3`, `quickshell 0.3.2.r7.g2b4501a-1`, `hyprland 0.56.2-4`, and `herdr 0.9.1-2`. Git blob hashes of eight installed files exactly match R: Agents `Main.qml`, `Panel.qml`, `Agent.qml`, `collectors.py`; `omarchy-agent-usage-codex`, `omarchy-agent`, `omarchy-agent-account-state`; and `default/hypr/qconsole.lua`. This is file/version evidence, not proof the running shell has loaded them. The package does not contain `manual/32-shell-plugins.md`; that manual was read upstream.
- **Herdr:** separately versioned release `v0.9.1`, tag object `8544776216a8d28088db59a5344ea21ee2d05d2b`, commit **`065ef9d6a531c49fb8bee7e818ef837065b21ee9`**. Installed package version matches, but its binary was not exercised. [Herdr tag][herdr-tag]
- **amon:** separate `mme/amon` repository, HEAD inspected at **`f02127fc5e18d3b46e9bb947efdcea8e83945d0f`**, dated October 13. Not an Omarchy release component and not installed as an `amon` pacman package here. This does not rule out an unmanaged installation. [amon][amon]

**U-only examples, not 4.5.0 promises:** `bin/omarchy-agent-integrate-herdr` installs Herdr status/session-restore integrations after mise installs agents; that file is absent from R. U's Quake console invokes `omarchy-agent --pick --prefer-local`, whereas R invokes `omarchy-agent`. U also adds a local-model status/list feed to the Agents service. Its model-runtime status is not a Codex thread feed. The Codex usage collector, common collectors module, record watcher and plugin manual have identical blob hashes in R and U; the Agents Main/Panel files differ. [U Herdr installer][u-herdr], [U console][u-console], [U Agents service][u-main]

## Exact released primitives and limits

### 1. Subscription/usage observation

**Evidence:** `omarchy.agents` is a schema-v1, on-demand **bar-widget** plugin whose entry point is `Panel.qml`; it constructs a keyboard popup internally. It is not a generic per-thread broker service. The manifest lists 23 provider collectors. Its IPC exposes open/close/show/hide/toggle/refresh. Panel actions include launch, starter prompts, sign-in, account use/rename and autoswitch configuration. No thread-addressed reply or approval action occurs in this interface. [Manifest][manifest], [panel IPC][panel-ipc]

`omarchy-agent-usage-update` executes collectors, validates their JSON, and atomically replaces `$XDG_STATE_HOME/omarchy/agents/usage/<id>.json` (default under `~/.local/state`). `Agent.qml` watches each file and reloads after changes; the service also reloads after update runs to recover missed file watches. Discovery is of **usage records/providers**, not active agent processes or loaded native threads. The updater can also refresh account metadata and autoswitch the account used for new sessions; it is not a passive read-only probe to execute casually. [Updater][update], [watcher][watcher], [service][main]

The published schema contains provider ID/name, update time, readiness, plan, usage/auth status text, limits and their freshness, optional account rows, balance, and aggregate prompt/session/token/model statistics. It contains no native thread/turn/request ID, execution-owner incarnation, pending operation, or terminal focus handle. `ready` means the provider is in use/has displayable data; it does not mean a turn is done. [Collector contract][contract]

**Evidence:** the Codex collector scans rollout usage (including shared collector support for compressed rollouts), pi/omp and OpenCode records. For quota information it spawns:

```text
codex -s read-only -a on-request app-server
```

It uses child stdin/stdout, sends `initialize` / `initialized`, requests `account/rateLimits/read`, optionally `account/read`, then terminates the child. Per-account probes use their account homes. It does not call `thread/loaded/list`, warm-join a selected CLI thread, or connect to the shared control socket. [Collector, particularly lines 540–677][collector]

**Inference:** neither the word “session” in usage totals nor the app-server subprocess establishes live discovery/control. Reusing this collector would add history and authentication access without solving issue 8.

### 2. Launch, focus and the Quake console

**Evidence:** `omarchy agent` launches the configured agent; `--inline` executes it in the current terminal. `omarchy agent prompt` supplies an initial prompt to a new launch. The ordinary launcher uses a shared window class `org.omarchy.agent`, not a per-thread handle. For Codex it explicitly constructs `codex --approve-for-me`. The AI manual describes these convenience launches and aliases as auto-approving/unattended routes. This is distinct from typing an explicitly configured native Codex command. [Launcher][launch], [AI manual][ai]

The released Quake console is Hyprland's `special:qconsole` workspace, opened by Super+Grave and seeded with the default agent when first created empty. It preserves a terminal surface when hidden and sizes to the monitor. It does not discover all agent threads, identify which native thread a terminal currently shows, or provide a request protocol. [Console][console]

**Inference:** reuse shell presentation/layout concepts; do not equate “bring back a console” with “focus this exact thread.” Shared app-id or workspace identity is insufficient when several sessions share a terminal or account. Do not use the default launcher/aliases to manufacture an approval proof: preserve the explicit native sandbox and approval policy required by issues 7 and 11.

### 3. Account selection is not shared execution ownership

**Evidence:** Omarchy account homes separate credentials while sharing selected history/settings/skills through links. Codex's shared directories include sessions, archived sessions, prompts, skills, rules and plugins; shared files include config, AGENTS, history and hooks. The account-home helper and mise wrapper select/pin `CODEX_HOME`; explicit homes take precedence. The active account is the default for **new** sessions; running sessions retain their selection. [Account implementation][accounts], [home helper][account-home], [wrapper][account-exec], [AI manual][ai]

**Inference:** a common history tree does not establish a common daemon or account. A usage record's currently active account is not authority to label an existing thread. The prior Codex investigation places the control socket beneath the effective Codex home: preserve that distinction when Omarchy points launches at alternate homes. Pin the selected provider instance and owner independently of changing account labels or autoswitch. Keep multiple-account switching outside the proof, as issue 7 already specifies. [Prior Codex transport evidence](codex-live-session-control.md#local-shared-server-and-proxy)

### 4. Freshness and privacy

**Evidence:** the released widget defaults to a 900-second collection interval; near an account-switch threshold it checks at up to 180-second intervals, and transport failures can request a 30-second retry. Opening the panel requests limits refresh. Collectors can reuse a scan for 20 seconds (900 in limits-only mode) and a probe for 15 seconds. `limitsStale` and `limitsFetchedAt` describe quota evidence; reset windows may be rendered as zero after reset. These rules are useful for quotas, not execution leases. [Manifest][manifest], [service][main], [contract][contract]

Usage collection reads transcript/history material and, for some providers, credential files or authenticated endpoints. The Codex collector reads identity information from authentication storage to key caches and lets its spawned native process do account RPC. We inspected source only and ran none of those collectors. Optional sync exports aggregate usage with device identity and dates; its `providerSnapshot` omits account limits and credentials. It is not a remote live-status bus. [Collector][collector], [sync projection][sync], [contract][contract]

**Inference:** retain our stricter ID/status-only general snapshots. Do not ingest usage records as thread snapshots, copy quota reset logic into execution state, scrape terminal contents for generic status, or adopt credential-reading collectors merely to animate a companion. Necessary approval details should remain transient and selected-request-specific. Plugin isolation is not a security sandbox.

### 5. Panel hosting and character

**Evidence:** released Omarchy documents user plugins at `~/.config/omarchy/plugins/`, namespaced IDs outside reserved `omarchy.*`, manifest schema 1, and bar-widget/panel/overlay/menu/service/bar kinds. Panel entry points provide `open(payloadJson)` and `close()`; shell IPC supplies summon/hide/toggle/call and lifecycle operations. Third-party facades allow own-service/lifecycle access, not a general entitlement to another plugin's live service. Plugins share the long-running Quickshell process and user privileges. [Plugin manual][plugins], [shell interface][shell]

**Inference:** issue 8's separate broker and small user-owned panel are directly compatible with released infrastructure. A new namespaced panel is simpler than converting the account dashboard or relying on its internal QML objects. Shell IPC is UI lifecycle, not agent RPC. Keep protocol parsing and agent ownership outside QML; disabling the panel must not stop independent work.

**Unverified:** this research did not load a plugin, measure focus/input behavior, or validate a floating pet across displays, scaling, lock or fullscreen. Existing theme/style and window primitives help presentation; they supply neither character artwork nor an animation-to-thread-state contract. Artwork remains deferred under issue 7. The visible robot icon is not a product requirement to reproduce.

## Terminal monitors: valuable, but a different authority

**Evidence — Herdr:** the separately versioned runtime owns terminals. Its API implements agent list/get/focus/start, terminal read, prompt and key-input primitives. `AgentInfo` identifies terminal/workspace/tab/pane, status, focus, revision and state-change sequence, with optional agent-session reference. Subscription types include `pane.agent_detected` and `pane.agent_status_changed`. Those are useful discovery and focus handles **within the contacted Herdr runtime**, not an OS-wide Codex loaded-thread inventory. [Herdr schema][herdr-schema], [events][herdr-events], [handlers][herdr-actions]

The prompt handler resolves the target's foreground agent, rejects a blocked agent as requiring interactive input, encodes text and Enter, and queues terminal submission with a 300 ms delay. That is genuine input functionality, but it carries no Codex `expectedTurnId` or native approval-request response. Read returns terminal content. Hook authority can replace screen detection; the explain handler reports when that occurs. Omarchy R includes Herdr layout helpers using pane split/run and a persistent-terminal launcher; this does not make every native CLI launch Herdr-owned. [Prompt implementation][herdr-actions], [Omarchy layout helpers][herdr-layout]

**Inference:** do not claim “Herdr cannot send prompts”; it can. Do not claim terminal input satisfies our shared-Codex-owner proof either. Mapping blocked/working/idle to separate execution, attention and outcomes loses information. Screen or hook detection cannot manufacture a request identity or prove whose competing approval won. A Herdr pane can optionally provide a validated focus target later; it should not replace the broker command channel.

**Evidence — amon:** its pinned README describes a separate PTY/shadow-terminal monitor and per-user daemon, a newline-delimited JSON subscriber protocol on `$XDG_RUNTIME_DIR/amon/amond.sock`, workspace/window focus and Herdr/luvus discovery. Coverage depends on wrapping or supported runtime registration; no-terminal jobs are excluded. Its setup installs hooks/aliases/desktop integration. It is not shipped in the inspected Omarchy tag. **Inference:** an optional observational adapter candidate, not evidence that the released Agents widget gained native request-correlated replies/approvals. No amon setup, daemon or subscription was run. [Pinned amon README][amon]

## Assumption verdicts

| Previous assumption | Verdict against this evidence |
| --- | --- |
| Status/focus requires a completely custom desktop stack | **Narrow.** Released plugin/console primitives and separately versioned terminal monitors reduce desktop work. Exact per-thread status/focus still needs a validated mapping. |
| The built-in Agents widget is usage metering rather than per-thread execution | **Retain.** More providers, accounts and UI actions do not change its data contract. |
| Independently started threads need explicit coverage/discovery | **Retain.** Usage scans are history; Herdr/amon coverage is runtime/wrapper-scoped; issue 8 needs the selected Codex owner's loaded inventory. |
| Shared Codex owner is the control authority | **Retain.** No Omarchy primitive substitutes for it; account-home and terminal ownership are separate identities. |
| Replies and approvals are distinct, capability-gated operations | **Retain and sharpen.** Terminal prompt/key input is not native request response; Omarchy's convenience launcher also alters approval behavior. |
| A minimal Omarchy panel is feasible | **Strengthened by released and installed source.** Actual shell load/failure/focus behavior still needs demonstration. |
| Freshness needs independent connection/epoch/expiry handling | **Retain.** File watches, quota timestamps and terminal revisions are not Codex continuity or durable request replay. |
| Identity requires environment/provider instance/thread plus owner lifecycle | **Strengthened.** Account homes share history; labels, active-account selection and pane IDs are insufficient. |
| Minimize private data and keep parsing out of shell | **Retain.** Native collectors/terminal readers access more content than our status contract needs; third-party plugins are unsandboxed. |
| Character work follows proof of the integration | **Retain.** No newly verified primitive eliminates the shared-owner/reply/approval uncertainty. |

These are **research verdicts**, not amendments to decisions or acceptance criteria.

## ADR and issue impacts

- **ADR-0001:** preserve independent execution, attention, outcome, coverage and freshness. If adding terminal observation later, represent its limited evidence and focus capability explicitly; do not reinterpret a monitor's blocked flag as a correlated approval. Account/provider/window identities need translation at the adapter boundary. [ADR-0001](../adr/0001-provider-independent-thread-state.md)
- **ADR-0002:** remains superseded for the expanded requirement. Omarchy's stdio quota probe does not rehabilitate the old read-only tee as a shared-owner control implementation. Preserve the experiment and its files. [ADR-0002](../adr/0002-codex-first-stdio-observation.md)
- **ADR-0003:** remains the appropriate candidate, still unvalidated. Choosing terminal-key injection or a monitor daemon as the execution/control authority would explicitly contradict its selected route and require reconsideration; this report recommends no such change. [ADR-0003](../adr/0003-shared-codex-owner-with-omarchy-panel.md)

| Issue | Concrete research impact; no ticket changed |
| --- | --- |
| [#6][i6] integration decision | Retain closed decision. Omarchy does not remove its owner, reply, approval or recovery proof obligations. |
| [#7][i7] full spec | Add these release/installed pins to future evidence. Distinguish usage dashboard, terminal runtime and shared Codex owner; avoid automatic-approval launch conveniences. Keep Codex-only scope. |
| [#8][i8] join/observe panel | Still the first executable slice. Reuse released user-plugin lifecycle; inventory/warm-join through the separate broker. Do not substitute usage JSON, Herdr list or a new stdio probe. |
| [#9][i9] create thread | Native shared-owner creation remains required. `omarchy agent prompt` starts a terminal agent and does not prove the correct owner or return the required native identity. |
| [#10][i10] reply | Test native input/steer and expected-turn checks. Herdr terminal submission is different evidence and cannot replace this acceptance criterion. |
| [#11][i11] answer/approve | No released Omarchy request/decision primitive was found. Preserve exact request correlation, operation/scope context, explicit choices and competing-response tests. Ensure setup does not select `--approve-for-me`. |
| [#12][i12] reconnect | Quota fallback, file reload and terminal persistence do not establish broker rejoin or owner-restart semantics. Preserve old-handle invalidation and ambiguous-submission rules. |
| [#13][i13] complete proof | Keep real panel/native-CLI acceptance and failure criteria. Package hashes and source inspection are supporting evidence, not a passing demonstration. |

## Recommended smallest next validation

**Proposal:** execute the existing **issue 8 slice**, with a brief hosting/identity preflight inside it, rather than a new monitor implementation or artwork prototype.

1. Record actual Codex CLI **and daemon** versions/capabilities, effective test account/home, and explicit owner endpoint separately from Omarchy's package version. Use one controlled owner and disposable workspace; do not inspect or operate unrelated live work. Avoid convenience commands that auto-approve, install integrations, refresh usage or switch accounts.
2. Load a minimal namespaced panel from the documented user extension location, with a separate broker and normalized fixture state. Show connection health, selection, execution, attention and freshness; verify malformed/disconnected fixture input leaves the shell alive and state stale. This is part of the functional slice, not a replacement mock-only deliverable.
3. In the same real panel, demonstrate an independently started native CLI thread joined through the **same** owner's actual transport/handshake and loaded-thread inventory. Record owner/thread correlation without transcripts. Reject embedded/no-daemon or inaccessible owners. Closing the panel/broker must leave the CLI intact.
4. Stop and record the exact incompatibility if warm joining fails. If it passes, continue the already scoped #9–#11 slices to prove both launch paths, a reply and explicit approve/deny, then #12/#13 recovery/acceptance. The required live reply/approval proof will need controlled real turns; an initialization-only or no-inference check cannot establish it.

No part of that validation was executed here. This research neither authorizes unattended approval nor relaxes the existing scope.

## Remaining gaps

- No running shell/plugin, Codex daemon, terminal monitor or user session was queried. No claim of current live coverage, entitlement, correct attachment, race handling or UI stability.
- The prior Codex reports pin CLI 0.165.0 and specific source revisions; this task did not revalidate the current Codex protocol/release. Their source-backed candidate remains distinct from a deployed capability.
- Installed package versions and eight matching files do not prove every installed file equals the tag or every configured interface is active.
- Herdr runtime hooks/detection, amon coverage and their connection-loss behavior were not exercised. Neither optional monitor has been audited here as a complete adapter; do not promise durable replay or request authority from their status streams.
- The absence of a thread-control API is bounded to the inspected released Omarchy tree, contracts and relevant implementation. It is not a claim about private interfaces or every community plugin.
- Account-home switching versus an already-running shared Codex daemon still needs explicit runtime validation. Shared history is especially poor evidence for account/owner attribution.

Only this report was added to the repository. Existing untracked files were preserved; no ADR, issue, configuration, code, branch or PR was changed.

[release]: https://github.com/omacom/omarchy/releases/tag/v4.5.0
[tag]: https://api.github.com/repos/omacom/omarchy/git/tags/97e664bd971fa5a8691d89440d3738143499c438
[news]: https://omarchy.org/news/2026/11/omarchy-4-5/
[upstream]: https://github.com/omacom/omarchy/commit/6194f4606c585da8b839b87df9120b7d796afedf
[compare]: https://github.com/omacom/omarchy/compare/ac2690cd7be4f47e4a255f5e2e78d904d436b068...6194f4606c585da8b839b87df9120b7d796afedf
[agents]: https://github.com/omacom/omarchy/blob/ac2690cd7be4f47e4a255f5e2e78d904d436b068/shell/plugins/agents/README.md
[manifest]: https://github.com/omacom/omarchy/blob/ac2690cd7be4f47e4a255f5e2e78d904d436b068/shell/plugins/agents/manifest.json
[panel-ipc]: https://github.com/omacom/omarchy/blob/ac2690cd7be4f47e4a255f5e2e78d904d436b068/shell/plugins/agents/Panel.qml#L959-L988
[main]: https://github.com/omacom/omarchy/blob/ac2690cd7be4f47e4a255f5e2e78d904d436b068/shell/plugins/agents/Main.qml
[watcher]: https://github.com/omacom/omarchy/blob/ac2690cd7be4f47e4a255f5e2e78d904d436b068/shell/plugins/agents/Agent.qml
[update]: https://github.com/omacom/omarchy/blob/ac2690cd7be4f47e4a255f5e2e78d904d436b068/bin/omarchy-agent-usage-update
[contract]: https://github.com/omacom/omarchy/blob/ac2690cd7be4f47e4a255f5e2e78d904d436b068/docs/agent-usage-collectors.md
[collector]: https://github.com/omacom/omarchy/blob/ac2690cd7be4f47e4a255f5e2e78d904d436b068/bin/omarchy-agent-usage-codex
[sync]: https://github.com/omacom/omarchy/blob/ac2690cd7be4f47e4a255f5e2e78d904d436b068/shell/plugins/agents/Main.qml#L756-L793
[launch]: https://github.com/omacom/omarchy/blob/ac2690cd7be4f47e4a255f5e2e78d904d436b068/bin/omarchy-agent
[console]: https://github.com/omacom/omarchy/blob/ac2690cd7be4f47e4a255f5e2e78d904d436b068/default/hypr/qconsole.lua
[accounts]: https://github.com/omacom/omarchy/blob/ac2690cd7be4f47e4a255f5e2e78d904d436b068/bin/omarchy-agent-account-state
[account-home]: https://github.com/omacom/omarchy/blob/ac2690cd7be4f47e4a255f5e2e78d904d436b068/bin/omarchy-agent-account-home
[account-exec]: https://github.com/omacom/omarchy/blob/ac2690cd7be4f47e4a255f5e2e78d904d436b068/bin/omarchy-agent-account-exec
[ai]: https://github.com/omacom/omarchy/blob/ac2690cd7be4f47e4a255f5e2e78d904d436b068/manual/17-ai.md
[plugins]: https://github.com/omacom/omarchy/blob/ac2690cd7be4f47e4a255f5e2e78d904d436b068/manual/32-shell-plugins.md
[shell]: https://github.com/omacom/omarchy/blob/ac2690cd7be4f47e4a255f5e2e78d904d436b068/docs/omarchy-shell.md
[u-herdr]: https://github.com/omacom/omarchy/blob/6194f4606c585da8b839b87df9120b7d796afedf/bin/omarchy-agent-integrate-herdr
[u-console]: https://github.com/omacom/omarchy/blob/6194f4606c585da8b839b87df9120b7d796afedf/default/hypr/qconsole.lua
[u-main]: https://github.com/omacom/omarchy/blob/6194f4606c585da8b839b87df9120b7d796afedf/shell/plugins/agents/Main.qml
[herdr-tag]: https://api.github.com/repos/herdrdev/herdr/git/tags/8544776216a8d28088db59a5344ea21ee2d05d2b
[herdr-schema]: https://github.com/herdrdev/herdr/blob/065ef9d6a531c49fb8bee7e818ef837065b21ee9/src/api/schema/agents.rs
[herdr-events]: https://github.com/herdrdev/herdr/blob/065ef9d6a531c49fb8bee7e818ef837065b21ee9/src/api/schema/events.rs
[herdr-actions]: https://github.com/herdrdev/herdr/blob/065ef9d6a531c49fb8bee7e818ef837065b21ee9/src/app/api/agents.rs
[herdr-layout]: https://github.com/omacom/omarchy/blob/ac2690cd7be4f47e4a255f5e2e78d904d436b068/default/bash/fns/herdr
[amon]: https://github.com/mme/amon/blob/f02127fc5e18d3b46e9bb947efdcea8e83945d0f/README.md
[i6]: https://github.com/AlasdairAnderson/tomigarchy/issues/6
[i7]: https://github.com/AlasdairAnderson/tomigarchy/issues/7
[i8]: https://github.com/AlasdairAnderson/tomigarchy/issues/8
[i9]: https://github.com/AlasdairAnderson/tomigarchy/issues/9
[i10]: https://github.com/AlasdairAnderson/tomigarchy/issues/10
[i11]: https://github.com/AlasdairAnderson/tomigarchy/issues/11
[i12]: https://github.com/AlasdairAnderson/tomigarchy/issues/12
[i13]: https://github.com/AlasdairAnderson/tomigarchy/issues/13

