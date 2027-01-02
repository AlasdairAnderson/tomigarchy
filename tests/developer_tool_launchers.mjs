// Run inside test_omarchy_plugin.sh's sandbox. Intercept setsid so the real
// shortcut scripts run synchronously without starting a desktop application.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { runInNewContext } from "node:vm";
import { DEVELOPER_TOOL_CATALOG } from "../companion/src/developerTools.ts";

const workspaceDir = process.argv[2];
const listHelpersSource = readFileSync(new URL("../plugin/ListHelpers.js", import.meta.url), "utf8");
const ListHelpers = runInNewContext(
  listHelpersSource.replace(/^\.(pragma|import) .*$/gm, "") + "\n({ isList, toList })",
);
const source = readFileSync(new URL("../plugin/WorkspaceLauncher.js", import.meta.url), "utf8");
const build = runInNewContext(
  source.replace(/^\.(pragma|import) .*$/gm, "") + "\nbuildWorkspaceShortcutCommand",
  { ListHelpers },
);
const log = join(workspaceDir, "launch");
const terminalOverride = join(workspaceDir, "terminal");
writeFileSync(join(workspaceDir, "setsid"), `#!/bin/bash
shift # -f
if [[ "$1" == bash && "$2" == -c ]]; then exec "$@"; fi
printf '%s\\0' "$PWD" "$@" > "$LOG"
`, { mode: 0o755 });
writeFileSync(terminalOverride, `#!/bin/bash
printf '%s\\0' "$PWD" terminal "$@" > "$LOG"
`, { mode: 0o755 });

function launch(overrideCmd) {
  const [bin, ...args] = build("open_diff", { workspaceDir, terminalOverride, overrideCmd });
  writeFileSync(log, "");
  execFileSync(bin, args, { env: { PATH: workspaceDir + ":/usr/bin:/bin", LOG: log } });
  return readFileSync(log, "utf8").split("\0").slice(0, -1);
}

for (const tool of DEVELOPER_TOOL_CATALOG.diffCommand) {
  for (const binary of tool.binaries) {
    const preset = tool.commandForBinary?.(binary) ?? binary;
    for (const command of [preset, "/usr/bin/" + binary + "\t--all"]) {
      const prefix = tool.tui ? ["terminal", "-e"] : [];
      assert.deepEqual(launch(command), [workspaceDir, ...prefix, "bash", "-lc", command]);
    }
  }
}
assert.deepEqual(launch(["tig", "folder one"]), [workspaceDir, "tig", "folder one"]);
console.log("Diff launch arguments match the Companion catalog and preserve direct arrays.");
