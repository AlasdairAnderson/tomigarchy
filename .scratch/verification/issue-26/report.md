# Verification Report: Issue #26 Companion Hardening

- **Issue**: [#26: Harden companion tray UX, auth URL launch, unpatched upstream engine seam, and dedicated question answering](https://github.com/AlasdairAnderson/tomigarchy/issues/26)
- **Branch**: `integrate/issue-26-companion-hardening`
- **Base**: `62cb47b` (origin/main)
- **Verification Timestamp**: 2026-11-09T19:31:00Z
- **Verdict**: **VERIFIED**

---

## 1. Acceptance Matrix

| ID / Source | Observable Expected Result | Scenario / Inputs | Method | Evidence | Status |
| --- | --- | --- | --- | --- | --- |
| AC-1 (Auth Mode Alignment) | CLI auth setup flags support both `--managed`/`--existing` and `chatgpt`/`cli`, aligning QML companion tray and CLI daemon without type mismatch. | `omarchy companion auth setup chatgpt` & `auth setup cli` / `--managed` / `--existing` | Vitest + Typecheck | `codex-threads-and-auth.test.ts` (suite passes) | **PASS** |
| AC-2 (Auth URL Desktop Launch) | ChatGPT sign-in automatically launches authorization URL in desktop browser via `omarchy launch browser <url>` (fallback `xdg-open`), keeping URL in response. | `auth setup chatgpt` returning URL from daemon | Vitest + Unit tests (`launchDesktopBrowser`) | `companion/src/t3EngineAdapter.ts#L135-L150` | **PASS** |
| AC-3 (Workspace Tilde Expansion) | Workspace paths expanding `~` to `$HOME` and resolving relative paths cleanly before thread creation. | Path starting with `~/` or `~` | Vitest Unit test (`resolveWorkspacePath`) | `codex-threads-and-auth.test.ts` ("expands tilde and relative paths") | **PASS** |
| AC-4 (ADR-0004 Unpatched Seam) | `vendor/t3code` upstream seam remains 100% clean and unmodified. Questions extracted via `orchestration.getThreadProjection`. | Projection fetch on thread update / snapshot ingestion | Git diff verification + Vitest integration | `git diff 4ad2320 vendor/` is empty; `ProjectionStore.ts` & `orchestrationV2.ts` restored | **PASS** |
| AC-5 (Dedicated Answer Command) | Dedicated `answer` command across `SubjectCommand`, `cli.ts`, and `CompanionWidget.qml`, validating turn identity against `(pendingRuntimeRequest?.turnId ?? activeRunId ?? latestRunId)`. | `companion.dispatch({ type: "answer", ... })` and CLI `omarchy companion answer` | Vitest + CLI parser tests | `codex-threads-and-auth.test.ts` ("supports turnId fallback") | **PASS** |
| AC-6 (Collapsible New Thread Drawer) | In `CompanionWidget.qml`, new thread creation UI is enclosed in a collapsible drawer toggled by "+ New" / "Hide" button, defaulting collapsed. | Quickshell plugin load & layout check | `./tests/test_omarchy_plugin.sh` smoke test | Quickshell smoke pass (repeatable load/unload cycle verified) | **PASS** |
| AC-7 (Zero Credential Leakage) | No credentials, tokens, or authorization secrets exposed in public snapshots or QML tray. | Inspection of snapshot JSON serialization | Vitest test ("Strict privacy guarantee: no tokens, secrets...") | `snapshot.engine.providers` contains only public status metadata | **PASS** |

---

## 2. Test Execution & Evidence

### 2.1 TypeScript Typecheck
- **Command**: `pnpm --dir vendor/t3code --filter @tomigarchy/companion run typecheck`
- **Exit Code**: 0
- **Output**: Clean zero-error compilation with `strictNullChecks` and `exactOptionalPropertyTypes: true`.

### 2.2 Vitest Unit and Integration Suite
- **Command**: `pnpm --dir vendor/t3code --filter @tomigarchy/companion run test`
- **Exit Code**: 0
- **Results**: 7 test files passed, 37/37 tests passed.
  - `test/t3-engine-integration.test.ts` (2 passed)
  - `test/engine-identity-and-xdg.test.ts` (3 passed)
  - `test/companion-resilience-and-privacy.test.ts` (6 passed)
  - `test/codex-threads-and-auth.test.ts` (12 passed)
  - `test/snapshot-persistence.test.ts` (3 passed)
  - `test/avatar-pack.test.ts` (8 passed)
  - `test/companion-aggregator.test.ts` (3 passed)

### 2.3 Quickshell Native Plugin Smoke Test
- **Command**: `./tests/test_omarchy_plugin.sh`
- **Exit Code**: 0
- **Results**: Repeatable load, instantiation, and destruction cycle verified without errors.

### 2.4 ADR-0004 Vendor Seam Integrity
- **Command**: `git diff 4ad2320 vendor/`
- **Exit Code**: 0 (0 lines of diff). Upstream vendor codebase is completely unmodified.

---

## 3. Verdict & Next Step
All acceptance criteria are satisfied with direct empirical runtime evidence. The codebase is verified and ready for commit and PR integration.
