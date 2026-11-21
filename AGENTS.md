## Agent skills

### Issue tracker

Issues and specs live in GitHub Issues for `AlasdairAnderson/tomigarchy`.
See `docs/agents/issue-tracker.md`.

### Triage labels

Use the five default triage labels.
See `docs/agents/triage-labels.md`.

### Domain docs

Single-context layout: root `CONTEXT.md` and `docs/adr/`.
See `docs/agents/domain.md`.

### Verification

All runtime, UI, and end-to-end verification MUST run inside the **Verification Sandbox** (`scripts/sandbox/tomigarchy-sandbox.sh`), never against the host Wayland display, live companion daemon, or host provider credentials.
See `docs/agents/verification.md`.
