import { completionGate } from "/home/kingbooty/.local/share/agent-workflow/verification/1.2.3+d46ac5787935c51d2e143874aa182f5cd554b900/completion.mjs";
import { writeFileSync } from "node:fs";
const gate = await completionGate({
  action: "report",
  records: "/tmp/tomigarchy-verify-56-jPUrvO/records",
  review: null,
}, {
  requirements() {
    throw new Error("No requirements-owner-maintained verification profile/governance or repository CI adapter was found. Final candidate has uncommitted fixes; no exact committed-candidate plan/review record can be resolved.");
  }
});
writeFileSync("/tmp/tomigarchy-verify-56-jPUrvO/completion-gate.json", JSON.stringify(gate, null, 2) + "\n");
writeFileSync("/tmp/tomigarchy-verify-56-jPUrvO/completion-gate.md", gate.human);
console.log(JSON.stringify({verdict:gate.result.verdict,allowed:gate.allowed,reason:gate.reason,gaps:gate.result.gaps}));
