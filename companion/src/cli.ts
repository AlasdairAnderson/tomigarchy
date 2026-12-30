import * as FS from "node:fs";

import { parseAvatarGenerateCliArgs } from "./avatarBuilder.ts";
import { deleteUserAvatarPack, discoverAvatarPacks } from "./avatarPack.ts";
import {
  parseAuthCliArgs,
  parseCliSocketCommand,
  parseProviderCliArgs,
  parseScratchCleanupCliArgs,
  type ParsedAuthCliCommand,
  type ParsedCliCommand,
  type ParsedProviderCliCommand,
} from "./commandRegistry.ts";
import { createCompanion, parseSubjectIdToKey } from "./companion.ts";
import { createDaemonSocketServer, sendSocketCommand } from "./daemonProtocol.ts";
import { detectDeveloperTools } from "./developerTools.ts";
import {
  isValidDirectory,
  resolveAndValidateWorkspaceDirectory,
  resolveXdgPaths,
} from "./paths.ts";

export {
  isValidDirectory,
  parseAuthCliArgs,
  parseProviderCliArgs,
  parseScratchCleanupCliArgs,
  parseSubjectIdToKey,
  resolveAndValidateWorkspaceDirectory,
  type ParsedAuthCliCommand,
  type ParsedCliCommand,
  type ParsedProviderCliCommand,
};

export function requireCliSubjectId(arg: string | undefined, usage: string): string {
  if (!arg) {
    console.error(usage);
    process.exit(1);
  }
  if (!parseSubjectIdToKey(arg)) {
    console.error(`Invalid subject ID format: "${arg}".\n${usage}`);
    process.exit(1);
  }
  return arg;
}

export async function executeSocketCommand(
  socketPath: string,
  payload: Record<string, unknown>,
): Promise<void> {
  try {
    const resp = await sendSocketCommand(socketPath, payload);
    console.log(JSON.stringify(resp, null, 2));
  } catch (e: any) {
    console.error(`Error communicating with companion daemon: ${e.message}`);
    process.exit(1);
  }
}

export async function runDaemon(): Promise<void> {
  const paths = resolveXdgPaths();
  FS.mkdirSync(paths.configDir, { recursive: true, mode: 0o700 });
  FS.mkdirSync(paths.stateDir, { recursive: true, mode: 0o700 });
  FS.mkdirSync(paths.runtimeDir, { recursive: true, mode: 0o700 });

  let runtime: any;
  let companion: any;
  try {
    const { startCompanionRuntime } = await import("./t3EngineAdapter.ts");
    runtime = await startCompanionRuntime({
      companionOptions: {
        stateFile: paths.statePath,
        snapshotFile: paths.snapshotPath,
        settingsFile: paths.companionSettingsPath,
        scratchWorkspaceDir: paths.scratchWorkspaceDir,
      },
    });
    companion = runtime.companion;
  } catch (err: any) {
    console.warn(
      `[tomigarchy-companion] Managed engine startup deferred (${err?.message}); running standalone aggregator.`,
    );
    companion = createCompanion({
      stateFile: paths.statePath,
      snapshotFile: paths.snapshotPath,
      settingsFile: paths.companionSettingsPath,
      scratchWorkspaceDir: paths.scratchWorkspaceDir,
    });
  }

  // Clean up existing dead socket
  try {
    if (FS.existsSync(paths.socketPath)) {
      FS.unlinkSync(paths.socketPath);
    }
  } catch {
    /* ignore */
  }

  const server = createDaemonSocketServer(companion);

  server.listen(paths.socketPath, () => {
    try {
      FS.chmodSync(paths.socketPath, 0o600);
    } catch {
      /* ignore */
    }
    console.log(`[tomigarchy-companion] Daemon listening on ${paths.socketPath}`);
    console.log(`[tomigarchy-companion] Presentation snapshot: ${paths.snapshotPath}`);
  });

  const cleanup = async () => {
    console.log("[tomigarchy-companion] Shutting down...");
    server.close();
    try {
      if (FS.existsSync(paths.socketPath)) {
        FS.unlinkSync(paths.socketPath);
      }
    } catch {
      /* ignore */
    }
    if (runtime) {
      await runtime.dispose();
    } else {
      await companion.dispose();
    }
    process.exit(0);
  };

  process.on("SIGINT", cleanup);
  process.on("SIGTERM", cleanup);
}

const CLI_HELP_TEXT = `Tomigarchy CLI

Commands:
  serve, daemon                           Run the Tomigarchy daemon in the foreground
  acknowledge <subjectId>                 Acknowledge an unread outcome for a watched chat
  start [--same-as-last|--blank|--workspace=DIR] [--prompt=TEXT] [--provider=ID] [--instance=ID] [--runtime-mode=MODE] [--model=MODEL] [--thinking=LEVEL] Start a new managed session
  prompt <subjectId> <message>            Send a prompt, steer, or queued follow-up to a managed chat
  stop <subjectId>                        Stop an active run on a running chat
  approve <subjectId> <reqId> <turnId>    Submit an approval decision (accept|acceptForSession|decline|cancel)
  answer <subjectId> <reqId> <turnId> <answer> [--question-id=ID] Answer a user question
  resume <subjectId> [message]            Resume an imported historical chat
  fork <subjectId> [--instance=ID] [--provider=ID] [--title=TEXT] Fork a chat to another account
  handoff <subjectId> <prompt> --instance=ID [--provider=ID] [--model=SLUG] [--thinking=LEVEL] Continue an unavailable session on a ready account
  promote <subjectId> [--name=TEXT] [--destination=DIR] Turn a Scratch session into a project
  scratch-cleanup <get|set|run> [--retention=never|7|30|60|90] [--delete-non-empty=true|false] Configure or run archived Scratch folder cleanup
  workspace <subjectId>                   Resolve the verified workspace directory for a chat
  historical [--query=TEXT] [--limit=N]   Search recent historical chats by title or workspace
  new-thread-context [--query=TEXT]       Fetch last launch config, scratch workspace, and recent historical chats
  provider list                           Show configured provider instances and status
  provider create|upsert <id> --provider=DRIVER [--label=NAME] [--env=K=V] Create or update a provider instance
  provider remove <id>                    Remove a provider instance
  provider default [<id>|--clear]         Get, set, or clear preferred default provider instance
  history <subjectId> [--cursor=C]        Query bounded thread conversation history
  detail <subjectId> [--item-id=ID] [--request-id=ID] [--turn-id=ID] Fetch full redacted inspection detail in memory
  open-artifact <subjectId> <relPath>     Open a real workspace artifact via the desktop default opener
  open-diff <subjectId>                   Launch the configured external diff command in the thread workspace
  detect-tools                            Detect installed local developer tools and system defaults
  auth status                             Show provider and authentication status
  auth setup <cli|chatgpt|--managed|--existing> [--provider=codex] [--instance=ID] Configure Codex auth mode
  auth login [--provider=ID] [--instance=ID]  Start provider OAuth sign-in flow
  auth cancel [--provider=ID] [--instance=ID] Cancel an in-progress provider auth flow
  auth logout [--provider=ID] [--instance=ID] Log out a provider instance
  snapshot                                Print the current public presentation snapshot
  avatars                                 List available bundled and user avatar packs
  avatars generate --prompt=TEXT [opts]   Provision Avatar Studio and start a Tomigarchy Builder chat
  avatars delete <pack-id>                Delete a custom user avatar pack
`;

export async function runCli(args: string[]): Promise<void> {
  if (args[0] === "companion") {
    return runCli(args.slice(1));
  }

  const command = args[0] || "help";
  const paths = resolveXdgPaths();

  switch (command) {
    case "daemon":
    case "serve": {
      await runDaemon();
      return;
    }

    case "detect-tools": {
      const detected = detectDeveloperTools();
      console.log(JSON.stringify(detected, null, 2));
      return;
    }

    case "snapshot": {
      if (!FS.existsSync(paths.snapshotPath)) {
        console.error(`Snapshot file not found at ${paths.snapshotPath}`);
        process.exit(1);
      }
      const raw = FS.readFileSync(paths.snapshotPath, "utf8");
      console.log(raw);
      return;
    }

    case "avatars": {
      if (args[1] === "generate") {
        const parsed = parseAvatarGenerateCliArgs(args.slice(2));
        if (!parsed.ok) {
          console.error(parsed.error);
          process.exit(1);
        }
        await executeSocketCommand(paths.socketPath, parsed.payload);
        return;
      }
      if (args[1] === "delete") {
        const packId = args[2];
        if (!packId) {
          console.error("Usage: tomigarchy companion avatars delete <pack-id>");
          process.exit(1);
        }
        const res = deleteUserAvatarPack(packId, paths.userAvatarsDir, paths.bundledAvatarsDir);
        console.log(JSON.stringify(res, null, 2));
        if (!res.deleted) {
          process.exit(1);
        }
        return;
      }
      const packs = discoverAvatarPacks(paths.userAvatarsDir, paths.bundledAvatarsDir);
      console.log(JSON.stringify(packs, null, 2));
      return;
    }

    case "help": {
      console.log(CLI_HELP_TEXT);
      return;
    }

    default: {
      const parsed = parseCliSocketCommand(command, args.slice(1));
      if (!parsed) {
        console.log(CLI_HELP_TEXT);
        return;
      }
      if (!parsed.ok) {
        console.error(parsed.usage);
        process.exit(1);
      }
      await executeSocketCommand(paths.socketPath, parsed.payload);
      return;
    }
  }
}
