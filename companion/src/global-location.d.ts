// Minimal ambient declaration for @t3tools/client-runtime's browser-environment check
// (`typeof globalThis.location === "undefined" || globalThis.location.protocol !== "https:"`)
// without pulling the full DOM lib into Node-only companion/server typechecks.
declare global {
  var location: { readonly protocol: string } | undefined;
}
export {};
