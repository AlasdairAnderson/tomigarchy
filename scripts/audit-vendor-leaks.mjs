#!/usr/bin/env node
/**
 * Post-overlay leak audit CLI for vendor/t3code (ADR-0009, Spec #218 / Issue #220).
 *
 * Scans the target vendored T3 Code Engine tree for unallowlisted `.t3` XDG
 * paths, user-visible `T3 Code` branding strings, and `t3://` / `t3code://`
 * deep-link references. Exits 0 on clean pass, 1 on any unallowlisted finding.
 */
import * as path from "node:path";
import { fileURLToPath } from "node:url";

import { assertNoVendorLeaks } from "./vendor-overlay/leak-audit.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "..");

function parseArgs(argv) {
  const args = {
    target: path.join(REPO_ROOT, "vendor", "t3code"),
  };
  for (let i = 0; i < argv.length; i += 1) {
    const flag = argv[i];
    if (flag === "--target") {
      if (!argv[i + 1]) {
        throw new Error("Missing value for --target");
      }
      args.target = path.resolve(argv[++i]);
    } else if (flag === "--help" || flag === "-h") {
      console.log(`Usage: node scripts/audit-vendor-leaks.mjs [options]

Options:
  --target <dir>   Target vendor directory to scan (default: vendor/t3code)
  -h, --help       Show this help message
`);
      process.exit(0);
    } else {
      throw new Error(`Unknown argument: ${flag}`);
    }
  }
  return args;
}

try {
  const args = parseArgs(process.argv.slice(2));
  const { scannedFileCount } = assertNoVendorLeaks(args.target);
  console.log(
    `[audit-vendor] Vendor leak audit passed cleanly (${scannedFileCount} files scanned in ${args.target}).`,
  );
} catch (error) {
  console.error(`[audit-vendor] ERROR: ${error instanceof Error ? error.message : String(error)}`);
  process.exit(1);
}
