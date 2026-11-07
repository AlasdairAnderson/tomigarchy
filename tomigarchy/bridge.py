"""Byte-preserving stdio relay with a bounded, read-only JSONL observer."""

import hashlib
import json
import os
from pathlib import Path
import selectors
import signal
import subprocess
import sys
import tempfile
import time
import uuid

from .codex import CodexAdapter
from .state import ThreadStore


class BridgeStopped(Exception):
    pass


class Frames:
    """Oversized frames are skipped by the observer, never by the relay."""
    def __init__(self, consume, on_gap, limit=2 * 1024 * 1024):
        self.consume, self.on_gap, self.limit = consume, on_gap, limit
        self.buffer = bytearray()
        self.skipping = False

    def feed(self, chunk):
        for part in chunk.splitlines(keepends=True):
            end = part.endswith(b"\n")
            if not self.skipping:
                if len(self.buffer) + len(part) > self.limit:
                    self.buffer.clear()
                    self.skipping = True
                    self.on_gap()
                else:
                    self.buffer.extend(part)
            if end:
                if not self.skipping:
                    try:
                        self.consume(json.loads(self.buffer))
                    except (ValueError, UnicodeError, TypeError, AttributeError):
                        self.on_gap()
                self.buffer.clear()
                self.skipping = False


class Publisher:
    def __init__(self, directory, store):
        self.directory, self.store = Path(directory), store
        self.directory.mkdir(mode=0o700, parents=True, exist_ok=True)
        self.epoch = uuid.uuid4().hex
        self.path = self.directory / (self.epoch + ".json")
        self.sequence = 0
        self.healthy = True

    def publish(self, connected):
        self.sequence += 1
        snapshot = dict(schemaVersion=1, epoch=self.epoch, sequence=self.sequence,
                        revision=self.store.revision, connected=connected,
                        observationHealthy=self.healthy,
                        expiresAt=time.time() + 10 if connected else 0,
                        scope="this-app-server-connection", threads=self.store.snapshot())
        fd, name = tempfile.mkstemp(dir=self.directory, prefix=".snapshot-")
        try:
            with os.fdopen(fd, "w") as f:
                json.dump(snapshot, f)
            os.replace(name, self.path)
        finally:
            if os.path.exists(name):
                os.unlink(name)


def run(command, directory, environment_id, instance_id):
    store = ThreadStore(environment_id, "codex", instance_id)
    adapter = CodexAdapter(store)
    publisher = Publisher(directory, store)
    publisher.publish(True)
    child = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                             start_new_session=True)
    # Once observation is incomplete, stay stale until the bridge is restarted.
    def gap():
        publisher.healthy = False
        store.stale()

    def observe(message):
        adapter.observe(message)
        if not publisher.healthy:
            store.stale()

    frames = Frames(observe, gap)
    previous_handlers = {}
    def stop(signum, _frame):
        raise BridgeStopped(signum)

    for signum in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        previous_handlers[signum] = signal.signal(signum, stop)
    observer_enabled = True
    last_publish = time.monotonic()
    last_revision = store.revision
    client_in, client_out = sys.stdin.fileno(), sys.stdout.fileno()
    server_in, server_out = child.stdin.fileno(), child.stdout.fileno()
    blocking = {fd: os.get_blocking(fd) for fd in
                (client_in, client_out, server_in, server_out)}
    for fd in blocking:
        os.set_blocking(fd, False)
    to_server, to_client = bytearray(), bytearray()
    client_eof = server_eof = False
    shutdown_deadline = None
    try:
        with selectors.DefaultSelector() as selector:
            while True:
                if shutdown_deadline is not None and time.monotonic() >= shutdown_deadline:
                    return 1
                if client_eof and not to_server and not child.stdin.closed:
                    child.stdin.close()
                if server_eof and not to_client:
                    break
                # Independent, bounded buffers avoid deadlocking a bidirectional
                # protocol when both peers write more than a pipe can hold.
                wanted = {
                    client_in: (not client_eof and not server_eof and len(to_server) < 1048576,
                                selectors.EVENT_READ, "client-read"),
                    server_out: (not server_eof and len(to_client) < 1048576,
                                 selectors.EVENT_READ, "server-read"),
                    server_in: (bool(to_server) and not child.stdin.closed and not server_eof,
                                selectors.EVENT_WRITE, "server-write"),
                    client_out: (bool(to_client), selectors.EVENT_WRITE, "client-write"),
                }
                registered = selector.get_map()
                for fd, (enabled, events, label) in wanted.items():
                    if enabled and fd not in registered:
                        selector.register(fd, events, label)
                    elif not enabled and fd in registered:
                        selector.unregister(fd)
                for key, _ in selector.select(timeout=0.25):
                    try:
                        if key.data.endswith("write"):
                            pending = to_server if key.data == "server-write" else to_client
                            written = os.write(key.fd, pending)
                            del pending[:written]
                        else:
                            chunk = os.read(key.fd, 65536)
                            if key.data == "client-read":
                                if chunk:
                                    to_server.extend(chunk)
                                else:
                                    client_eof = True
                                    shutdown_deadline = time.monotonic() + 5
                            elif chunk:
                                to_client.extend(chunk)
                                if observer_enabled:
                                    frames.feed(chunk)
                            else:
                                server_eof = True
                    except BlockingIOError:
                        continue
                if observer_enabled and (store.revision != last_revision or
                                         time.monotonic() - last_publish >= 2):
                    try:
                        publisher.publish(True)
                        last_publish, last_revision = time.monotonic(), store.revision
                    except OSError:
                        observer_enabled = False
                        print("tomigarchy: status publishing failed; protocol relay continues",
                              file=sys.stderr)
        return child.wait(timeout=5)
    except BridgeStopped as error:
        return 128 + error.args[0]
    except BrokenPipeError:
        return 1
    except subprocess.TimeoutExpired:
        return 1
    finally:
        for fd in (client_in, client_out):
            os.set_blocking(fd, blocking[fd])
        # No agent subprocess should outlive the owning harness connection.
        if child.poll() is None:
            os.killpg(child.pid, signal.SIGTERM)
            try:
                child.wait(timeout=5)
            except subprocess.TimeoutExpired:
                os.killpg(child.pid, signal.SIGKILL)
                child.wait()
        store.stale()
        try:
            publisher.publish(False)
        except OSError:
            pass  # Previously published leases expire even after abrupt failure.
        for signum, handler in previous_handlers.items():
            signal.signal(signum, handler)
        child.stdout.close()
        if not child.stdin.closed:
            child.stdin.close()


def default_directory():
    root = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state"))
    return root / "tomigarchy" / "observations"


def default_instance():
    # Identify configuration scope without exposing the path or reading credentials.
    home = Path(os.environ.get("CODEX_HOME", Path.home() / ".codex")).resolve()
    return hashlib.sha256(os.fsencode(home)).hexdigest()[:16]


def read_status(directory):
    observations = []
    for path in sorted(Path(directory).glob("*.json")):
        value = json.loads(path.read_text())
        if not value["connected"] or value["expiresAt"] <= time.time():
            value["connected"] = False
            for thread in value["threads"]:
                thread["freshness"] = "stale"
        observations.append(value)
    return dict(schemaVersion=1, observations=observations)
