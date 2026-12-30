# Vendor Overlay and Upstream Refresh Policy for `vendor/t3code`

## Status

**Accepted** — refines [ADR-0004](0004-headless-t3-engine-and-omarchy-companion.md) and [ADR-0005](0005-t3code-engine-orchestration-and-omarchy-companion.md).

## Context

ADR-0004 established that Tomigarchy runs an upstream-tracked headless `t3code` engine while maintaining Tomigarchy's own client identity, OAuth registration, and isolated XDG storage. Subsequent docs and `CONTEXT.md` informally described `vendor/t3code/` as "100% untouched and unpatched," even though it carried essential identity, XDG isolation, and headless workspace wiring edits.

Without a tracked overlay or repeatable sync workflow, `vendor/t3code/` drifted thousands of commits behind upstream `pingdotgg/t3code` `main`, causing Tomigarchy to miss upstream provider and authentication fixes (including native `agy` CLI detection, reliable Google sign-in URL emission, runtime validation, per-instance Antigravity isolation, and `agy usage` quota reads) and prompting temporary companion-side workarounds.

## Decision

1. **Unmodified Orchestration + Tracked Vendor Overlay**:
   - Upstream orchestration, turn execution loops, state projections, and provider runtime behavior inside `vendor/t3code/` MUST remain **100% unmodified** from upstream `pingdotgg/t3code`.
   - Only the explicitly tracked **Vendor Overlay** (`scripts/vendor-overlay/t3code-overlay.mjs`) may be applied on top of upstream files, organized into three strict layers:
     - **Workspace wiring**: headless-only root `package.json` and `vite.config.ts`, inclusion of `../../companion` in `pnpm-workspace.yaml` with `allowUnusedPatches: true`, and removal of the excluded `@t3tools/web` dependency from `apps/server`.
     - **Tier 1 (functional isolation & primary identity)**: `TOMIGARCHY_*` environment variables, isolated `~/.config/tomigarchy`, `~/.local/share/tomigarchy`, `~/.local/state/tomigarchy`, and `~/.cache/tomigarchy` XDG roots (`0700` dirs, `0600` secrets), `tomigarchy://` deep links, and Tomigarchy OAuth, MCP, Codex callback, and Antigravity client identity.
     - **Tier 2 (branding hygiene)**: Tomigarchy branding in startup/auth logs, fallback git author/committer metadata, and secondary provider `clientInfo` headers so `"T3 Code"` strings do not leak into user-visible artifacts.

2. **Strict Upstream Source Policy (Latest Stable Release `v*.*.*`)**:
   - Every vendor refresh pulls strictly from the latest **stable** release tag (`v<major>.<minor>.<patch>`, excluding `-nightly.*` and `-preview.*` prereleases) of upstream `pingdotgg/t3code` (never untagged `main` commits, forks, or ad-hoc cherry-picks).
   - `vendor/t3code/UPSTREAM.json` records the exact pinned release tag (`release`), commit SHA (`commit`), license reference, headless scope, excluded paths, and Vendor Overlay summary.
   - Upstream's default provider policy is preserved (Codex, Claude Code, and Antigravity are all first-class providers; stale Codex-only restriction notes are retired).

3. **Headless-Only Workspace Scope**:
   - Sync copies only `apps/server`, `packages/*`, `scripts/lib`, and required root config/patch/license files.
   - Non-headless upstream apps and tooling (`apps/desktop`, `apps/web`, `apps/mobile`, `apps/mobile-nitro`, `apps/marketing`, `apps/docs`, `evals`, `infra`) are explicitly excluded.

4. **Dev-Only Conflict-Checked Sync Script**:
   - `scripts/sync-vendor-t3code.mjs` (`npm run sync:vendor`) automates the full repository refresh pipeline: resolve the latest stable `v*.*.*` release tag from upstream, shallow-clone that tag, stage the headless scope, apply every declarative Vendor Overlay rule with exact-match verification (failing loudly with a non-zero exit code if any upstream target drifts), write `UPSTREAM.json`, and run `pnpm install` inside `vendor/t3code`.
   - The script is strictly developer/repository-scoped and MUST NEVER touch the host's installed Tomigarchy service, user XDG directories, Quickshell plugin, or `systemctl`.

5. **Default to Upstream Provider Implementations**:
   - Whenever upstream `t3code` owns a provider auth, install, runtime-validation, or quota flow natively (such as Antigravity), Companion delegates to T3's unified RPC contracts rather than maintaining duplicate companion-side workarounds.

## Consequences

- **No silent drift or branding leaks**: Any upstream refactor that touches an isolation or identity anchor fails loudly during `npm run sync:vendor` before mutating `vendor/t3code/`.
- **Fast, repeatable upgrades**: Refreshing `vendor/t3code/` to the latest upstream stable release is a single deterministic command backed by a fixture test.
- **Clear documentation**: `CONTEXT.md` and `UPSTREAM.json` accurately reflect the unmodified-orchestration + tracked Vendor Overlay boundary.
