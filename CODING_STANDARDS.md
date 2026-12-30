# Coding Standards

Judgement-call conventions checked during code review. Domain terms and architectural seams live in `CONTEXT.md` and `docs/adr/`; mechanical checks live in `tests/test_omarchy_plugin.sh` and `npm run typecheck`.

## Layer boundaries

- **Keep `companion/` independent of `plugin/`.** The plugin consumes the companion daemon and its snapshot/CLI contracts; avoid invoking `plugin/` scripts or reading plugin-internal assets from `companion/src/`.
- **Keep `vendor/t3code/` unmodified outside the Vendor Overlay.** Route Tomigarchy behaviour through `companion/` and `plugin/` rather than patching upstream orchestration or provider code.

## Plugin QML & smoke tests

- **Test real wiring alongside mocked views.** When adding a `CompanionClientStore` action or `CompanionWidget` forwarding method, cover it with at least one assertion against the real `CompanionWidget` / `CompanionClientStore` components in addition to any mocked-controller smoke test.
- **Keep helper modules focused.** Place avatar manifest, sprite-sheet, and pack-sound logic in `AvatarLoader.js`, provider/model lookup and preference logic in `ProviderHelpers.js`, session state/snapshot/attention/action helpers in `SessionState.js`, and session presentation helpers in `SessionPresentation.js`.
