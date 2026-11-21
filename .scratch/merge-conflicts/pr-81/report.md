# PR #81 base-branch conflict resolution

Branch confirmed: `t3/8969fb9f`, clean and matching PR head `3aad565c96b768736f47c9d195179e87165b3649` before starting. Merge target: `origin/main` at `44a6abe`. Existing repository history uses merge commits; no rebase or force push is needed.

Resolved twelve conflicting files. Kept the asymmetric tab shell, shared subject metadata/actions, detach sizing, token bindings and live quota/status subscription from #65. Integrated main's active-chat filtering, keyboard cycling, transcript pagination, draft synchronization, steering/queue/stop support, extended avatar animations and multi-account instance mutation/default selection. The existing detail presenter now hosts main's transcript interface inside the tab shell.

Provider integration retains opaque instance identity and both CLI flag spellings. Missing driver identity is resolved at the daemon boundary. Setup edits preserve existing disabled state and account metadata; the old main regression expecting setup to force `enabled: true` was updated to reflect the reviewed #65 contract. Main's explicit mutation operation can still enable an instance. Logout clears its pending auth flow.

Both complete UI regression fixtures are retained and run independently. In live smoke, the history fixture's seeded fallback phase now ignores live ingestion and dispatch; otherwise the real daemon overwrites its synthetic subjects during keyboard assertions. Its fixture-backed CLI/pagination/reload path remains exercised by the plugin check. Earlier live engine/socket/history/prompt/answer checks remain real.

Validation:

- Workspace typecheck passed; final companion typecheck passed.
- All 76 companion tests and 14 Python tests passed.
- Both UI regression fixtures passed, including native Qt keyboard focus, retained drafts, history pagination, navigation, provider alerts and detach sizing.
- Packaging/service lifecycle checks passed in the full run.
- Initial full run reached live smoke and failed on the seeded/live snapshot race. Preserved in `tests.log`; subsequent live-smoke results are recorded separately.
- No vendor changes, unmerged index entries or conflict markers. Diff whitespace check against main passes for companion/plugin/tests. Historical scratch artifacts imported unchanged from main contain pre-existing whitespace; these were left intact.

Logs stay local and are excluded from the merge commit.

Final affected checks: `npm run test:smoke` PASS (including real daemon shutdown/socket cleanup) and `npm run test:plugin` PASS on the final fixture implementation. Intermediate fallback attempts failed because QML methods cannot be reassigned at runtime; the final fixture uses a declared subclass, preserving those failed logs rather than hiding them. Final companion typecheck PASS. All applicable check groups have passed; the initial monolithic run's live-smoke failure is retained above.
