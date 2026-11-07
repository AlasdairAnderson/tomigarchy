"""Opt-in real app-server check: ephemeral thread, no model turn or inference."""

import json
from pathlib import Path
import selectors
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from tomigarchy.bridge import read_status


def main():
    with tempfile.TemporaryDirectory(prefix="tomigarchy-smoke-") as root:
        process = subprocess.Popen(
            [sys.executable, "-m", "tomigarchy", "--state-dir", root,
             "bridge", "--", "codex", "app-server", "--stdio"],
            cwd=Path(__file__).resolve().parents[1],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            bufsize=0)
        buffer = bytearray()
        def send(value):
            process.stdin.write((json.dumps(value) + "\n").encode())
            process.stdin.flush()

        def receive(predicate):
            deadline = time.monotonic() + 30
            with selectors.DefaultSelector() as selector:
                selector.register(process.stdout, selectors.EVENT_READ)
                while time.monotonic() < deadline:
                    while b"\n" in buffer:
                        line, _, tail = buffer.partition(b"\n")
                        buffer[:] = tail
                        value = json.loads(line)
                        if predicate(value):
                            return value
                    if selector.select(timeout=0.25):
                        chunk = process.stdout.read(65536)
                        if not chunk:
                            raise RuntimeError("app-server disconnected")
                        buffer.extend(chunk)
            raise TimeoutError("app-server response deadline exceeded")

        try:
            send(dict(id=1, method="initialize", params=dict(
                clientInfo=dict(name="tomigarchy_smoke", version="0.1.0"))))
            response = receive(lambda v: v.get("id") == 1)
            if "error" in response:
                raise RuntimeError("Codex initialize rejected")
            send(dict(method="initialized"))
            send(dict(id=2, method="thread/start", params=dict(ephemeral=True)))
            response = receive(lambda v: v.get("id") == 2)
            if "error" in response:
                raise RuntimeError("Codex ephemeral thread/start rejected")
            # Response and lifecycle notification may arrive in either order.
            if not any(o["threads"] for o in read_status(root)["observations"]):
                receive(lambda v: v.get("method") == "thread/started")
            # Closing input gives app-server time to flush, then bridge marks stale.
            process.stdin.close()
            process.stdin = None
            process.communicate(timeout=10)
            observations = read_status(root)["observations"]
            threads = [t for o in observations for t in o["threads"]]
            if not threads or threads[0]["key"]["nativeThreadId"] != response["result"]["thread"]["id"]:
                raise RuntimeError("thread snapshot missing or mismatched")
            if process.returncode != 0:
                raise RuntimeError("bridge/app-server exited unsuccessfully")
            print("PASS: real Codex initialized; ephemeral thread observed; shutdown stale; no inference started")
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.communicate(timeout=10)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.communicate()


if __name__ == "__main__":
    main()
