## Problem Statement

Following the integration of Codex threads, approvals, steering, and auth setup, a two-axis code review identified critical architectural boundaries and user-facing usability issues:

1. In the companion tray, clicking "Use ChatGPT (Managed)" passes an incompatible CLI flag (`--managed` instead of the expected `chatgpt`), causing setup to silently fall back to existing CLI mode and fail to configure ChatGPT mode.
2. When an authentication URL is generated for ChatGPT PKCE login, the returned URL is logged to daemon stdout rather than automatically opened in the user's default browser, forcing manual terminal intervention.
3. Entering tilde-prefixed workspace paths like `~/projects/my-app` into the companion tray fails to resolve to the user's home directory, causing thread launches to fail or target invalid paths.
4. Upstream `t3code` vendor contracts and projection stores were modified directly to attach question payloads to thread shells, violating ADR-0004's requirement that `t3code` remain an unpatched, upstream-tracked engine.
5. Answering user-input questions is conflated with permission approval under the hood, and approval turn-binding fails if the active run ID has already transitioned.
6. Thread launch controls in the companion tray are permanently displayed inline, cluttering the view during routine monitoring.

## Solution

Harden the companion architecture and refine the Omarchy desktop UX:

1. Align CLI argument parsing between the companion panel and daemon so toggling between Codex CLI and ChatGPT login works seamlessly and supports both flag and positional forms.
2. Automatically launch the returned ChatGPT authentication URL using the desktop browser launcher while displaying login progress in the tray.
3. Expand tilde (`~`) and relative paths in the workspace resolution logic before dispatching thread creation.
4. Revert edits to vendored upstream `t3code` files, maintaining an unpatched upstream engine per ADR-0004 and resolving question payloads within the companion adapter layer.
5. Provide a clean, dedicated `answer` command on the companion seam rather than routing user-input responses as fake approval acceptances, and ensure turn-binding properly validates against the pending request's bound turn.
6. Present new thread creation inside a collapsible drawer or toggleable panel in the companion tray to keep the primary monitoring surface clean.

## User Stories

1. As an Omarchy companion user, I want toggling to "Use ChatGPT (Managed)" in the tray to correctly configure managed auth mode, so that I can authenticate with my ChatGPT subscription without manual terminal edits.
2. As an Omarchy companion user, I want clicking "Sign in to ChatGPT" to automatically open the OAuth authorization URL in my default browser, so that I can complete the consent flow without digging through background logs.
3. As an Omarchy companion user, I want to type workspace paths with a tilde prefix (e.g. `~/my-project`) when starting a thread, so that I don't have to look up and type out the full absolute filesystem path.
4. As an Omarchy companion user, I want relative workspace paths to resolve cleanly relative to my home directory or working context, so that invalid nested paths are never created.
5. As an Omarchy companion user, I want the thread launch controls in the companion tray to be collapsible, so that my active thread list and attention cards remain easy to read when I'm not starting a task.
6. As an Omarchy companion user, I want submitting an answer to an agent's question to be handled as a distinct question answer rather than a permission approval, so that the action history accurately reflects the interaction.
7. As an Omarchy companion user, I want permission approvals and question answers to validate against the turn that initiated the request, even if the active run ID has settled, so that valid pending requests are not erroneously rejected.
8. As a developer, I want upstream vendor packages (`t3code`) to remain completely unmodified and tracked cleanly, so that future upstream updates can be merged without conflict.
9. As a developer, I want the companion adapter to retrieve rich question data through clean provider stream mapping without requiring modifications to upstream shell projections, preserving the architectural boundary in ADR-0004.
10. As a developer, I want the companion CLI and daemon socket handlers to share normalized parsing helpers, avoiding duplicated validation logic.
11. As a developer, I want command dispatching to use structured handler maps instead of long switch/if-cascade ladders, making the companion seam easy to extend.
12. As a maintainer, I want automated regression tests at the CLI/socket and Quickshell smoke seams to verify that all auth setup toggles, browser launches, and question responses behave as specified.

## Implementation Decisions

- Align CLI arguments: update `CompanionWidget.qml` to pass `"chatgpt"` and `"cli"` to `auth setup`, matching `cli.ts` expectations, and support both flag formats (`--managed`/`--existing` and positional `chatgpt`/`cli`) in `cli.ts` for robustness.
- Browser launch: when `authStart` succeeds and returns an authorization URL, invoke the desktop opener (`omarchy launch browser <url>` or standard desktop URL opener) while retaining the URL in the daemon response for headless/CLI consumers.
- Path normalization: introduce path expansion for thread workspace arguments that resolves `~` to the user's home directory, resolves relative paths to absolute paths, and verifies directory existence before thread dispatch.
- Upstream vendor seam preservation: revert diffs in `vendor/t3code/apps/server/src/orchestration-v2/ProjectionStore.ts` and `vendor/t3code/packages/contracts/src/orchestrationV2.ts`. Inside `t3EngineAdapter.ts`, resolve pending user-input question details by maintaining a local map of questions received via runtime request events or querying the engine's projection store directly via supported RPC seams.
- Distinct answer command: formalize an explicit `answer` command type across `SubjectCommand`, `cli.ts`, and `CompanionWidget.qml`, keeping `approve` strictly for permission requests.
- Turn identity check fallback: in `approve` and `answer`, validate against `thread.pendingRuntimeRequest.turnId ?? thread.activeRunId ?? thread.latestRunId`.
- Collapsible thread launch UI: wrap the workspace entry and prompt inputs in `CompanionWidget.qml` in an expandable disclosure or drawer toggled by a "New Thread" button.
- Refactor CLI parsing: extract common subject ID and key parsing into a reusable helper.

## Testing Decisions

- User-confirmed seams: Companion CLI/socket contracts, Vitest suite, and Quickshell plugin smoke harness.
- Tests verify external behavior through public contracts: CLI exit codes, socket request/response payloads, published snapshot revisions, and Quickshell component lifecycle.
- Modules tested: `companion` engine adapter, CLI dispatcher, companion aggregator, and `CompanionWidget.qml`.
- Prior art: `companion/test/codex-threads-and-auth.test.ts`, `companion/test/companion-resilience-and-privacy.test.ts`, `tests/test_omarchy_plugin.sh`.

## Out of Scope

- Adding non-Codex providers (Claude, ACP, OpenCode) — tracked in subsequent milestones.
- Scraping ChatGPT web sessions or building custom browser webviews.
- Building a full graphical file tree picker inside Quickshell.

## Further Notes

- Grounded in ADR-0001, ADR-0004, and the findings of the two-axis code review conducted on 2026-11-09.
