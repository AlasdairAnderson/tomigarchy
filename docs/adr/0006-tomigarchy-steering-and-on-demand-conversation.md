# Tomigarchy steers and shows conversations itself, without the T3 Code app

## Status

**Accepted**: amends [ADR-0005](0005-t3code-engine-orchestration-and-omarchy-companion.md). Settled in the [interaction model grilling](https://github.com/AlasdairAnderson/tomigarchy/issues/47).

ADR-0005 limited Tomigarchy to a compact attention surface. The plugin read only `snapshot.json`, where every label is a single redacted line, and the capability set was closed at six. The interaction model now requires Tomigarchy to work without the T3 Code app installed. Users must be able to chat with several watched threads, stop them, and inspect approvals in full. We amend ADR-0005 in three ways:

1. **`stop` joins the capability set.** It maps to the engine's thread stop, which also stops delegated tasks. The engine, not Tomigarchy, guarantees that the workspace is left in a safe state.
2. **Conversation content is fetched on demand and kept in memory.** This covers messages, full commands and diffs. The plugin asks the Tomigarchy daemon for it when needed, holds it in memory only, and never writes it to disk. `snapshot.json` keeps its single-line, redacted rule and remains the only source for status. The plugin no longer consumes it exclusively.
3. **No dependency on the T3 Code app.** The engine ships with Tomigarchy, and the T3 Code app is never assumed or linked to. For deeper inspection, artifacts open in the desktop's default app for their file type, and diffs open in a diff command the user configures. Both work on the real workspace files, so nothing new is written to disk.

## Considered Options

- **Deep links into the T3 Code app.** Rejected because the user may not have it installed.
- **Putting conversation text into the snapshot.** Rejected because the snapshot is written to disk and its single-line redaction is a privacy invariant.
- **An embedded diff viewer only.** Rejected in favour of the user's own tools; Tomigarchy keeps a basic in-app view.
- **Restarting the running turn from Tomigarchy.** Not offered. Steer and queued follow-up cover it, without throwing work away.
