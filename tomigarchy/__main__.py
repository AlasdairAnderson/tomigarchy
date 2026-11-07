import argparse
import json
import socket

from .bridge import default_directory, default_instance, read_status, run


def main():
    parser = argparse.ArgumentParser(description="Read-only Codex harness status bridge")
    parser.add_argument("--state-dir", default=default_directory())
    parser.add_argument("--environment", default=socket.gethostname())
    parser.add_argument("--instance", default=default_instance())
    sub = parser.add_subparsers(dest="action", required=True)
    bridge = sub.add_parser("bridge", help="Relay an app-server stdio command")
    bridge.add_argument("command", nargs=argparse.REMAINDER)
    sub.add_parser("status", help="Print snapshots, applying liveness expiry")
    args = parser.parse_args()
    if args.action == "status":
        print(json.dumps(read_status(args.state_dir), indent=2))
        return 0
    command = args.command
    if command[:1] == ["--"]:
        command = command[1:]
    if not command:
        command = ["codex", "app-server", "--stdio"]
    return run(command, args.state_dir, args.environment, args.instance)


if __name__ == "__main__":
    raise SystemExit(main())
