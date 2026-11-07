import json
import os
from pathlib import Path
import select
import signal
import subprocess
import sys
import tempfile
import time
import unittest

from tomigarchy.bridge import Frames, Publisher, read_status
from tomigarchy.codex import CodexAdapter
from tomigarchy.state import ThreadStore


class StateTests(unittest.TestCase):
    def setUp(self):
        self.store = ThreadStore("local", "codex", "personal")
        self.adapter = CodexAdapter(self.store)

    def event(self, method, **params):
        return self.adapter.observe(dict(method=method, params=dict(threadId="thread", **params)))

    def turn(self, method, turn_id, status="inProgress"):
        return self.event(method, turn=dict(id=turn_id, status=status))

    def test_turn_outcome_attention_and_next_turn_are_independent(self):
        self.turn("turn/started", "a")
        self.adapter.observe(dict(id=12, method="item/tool/requestUserInput",
                                  params=dict(threadId="thread", turnId="a",
                                              questions=[{"title": "private prompt"}])))
        self.turn("turn/completed", "a", "completed")
        self.turn("turn/started", "b")
        t = self.store.thread("thread")
        self.assertEqual(t.execution, "running")
        self.assertTrue(t.lastOutcome["unread"])
        self.assertEqual(t.attention, [dict(requestId=12, kind="answer", turnId="a")])
        self.event("serverRequest/resolved", requestId=12)
        self.assertEqual(t.attention, [])
        self.assertNotIn("private prompt", json.dumps(self.store.snapshot()))

    def test_duplicate_and_delayed_completion_cannot_finish_new_turn(self):
        self.turn("turn/started", "a")
        self.turn("turn/started", "b")
        self.assertFalse(self.turn("turn/completed", "a", "completed"))
        self.assertEqual(self.store.thread("thread").execution, "running")
        self.turn("turn/completed", "b", "interrupted")
        self.assertFalse(self.turn("turn/completed", "b", "completed"))
        self.assertFalse(self.turn("turn/started", "b"))
        self.assertEqual(self.store.thread("thread").lastOutcome["result"], "interrupted")

    def test_disconnect_preserves_running_and_pending_approval(self):
        self.turn("turn/started", "a")
        self.adapter.observe(dict(id="approval", method="item/commandExecution/requestApproval",
                                  params=dict(threadId="thread", turnId="a", command="secret")))
        self.store.stale()
        t = self.store.thread("thread")
        self.assertEqual((t.execution, t.freshness), ("running", "stale"))
        self.assertEqual(t.attention[0]["kind"], "approval")
        self.assertNotIn("secret", json.dumps(self.store.snapshot()))

    def test_waiting_flags_do_not_invent_request_ids(self):
        self.event("thread/status/changed", status=dict(type="active", activeFlags=["waitingOnApproval"]))
        t = self.store.thread("thread")
        self.assertEqual(t.waiting, ["waitingOnApproval"])
        self.assertEqual(t.attention, [])

    def test_unloaded_and_system_errors_do_not_claim_success(self):
        self.turn("turn/started", "a")
        self.event("thread/status/changed", status=dict(type="notLoaded"))
        t = self.store.thread("thread")
        self.assertEqual((t.freshness, t.execution), ("stale", "running"))
        self.event("thread/status/changed", status=dict(type="systemError"))
        self.assertTrue(t.integrationError)
        self.assertIsNone(t.lastOutcome)
        self.assertEqual(t.execution, "unknown")

    def test_failure_is_authoritative_only_at_turn_completion(self):
        self.turn("turn/started", "a")
        self.event("error", error={"message": "recoverable private error"})
        self.assertEqual(self.store.thread("thread").execution, "running")
        self.turn("turn/completed", "a", "failed")
        self.assertEqual(self.store.thread("thread").lastOutcome["result"], "failed")

    def test_provider_and_instance_ids_are_part_of_identity(self):
        self.turn("turn/started", "a")
        other = ThreadStore("local", "future-agent", "work")
        self.assertNotEqual(self.store.thread("thread").key, other.thread("thread").key)

    def test_unrelated_payloads_are_ignored_and_deleted_threads_removed(self):
        for m in [None, [], {}, dict(method="item/agentMessage/delta", params=dict(threadId="x", delta="secret"))]:
            self.assertFalse(self.adapter.observe(m))
        self.assertEqual(self.store.snapshot(), [])
        self.turn("turn/started", "a")
        self.event("thread/deleted")
        self.assertEqual(self.store.snapshot(), [])


class FramingTests(unittest.TestCase):
    def test_fragmented_and_oversized_json_recovers_with_gap(self):
        received, gaps = [], []
        frames = Frames(received.append, lambda: gaps.append(True), limit=20)
        frames.feed(b'{"a":')
        frames.feed(b'1}\n' + b'x' * 30)
        frames.feed(b'xx\n{"b":2}\n')
        self.assertEqual(received, [{"a": 1}, {"b": 2}])
        self.assertEqual(len(gaps), 1)

    def test_invalid_json_marks_gap(self):
        gaps = []
        Frames(lambda _: None, lambda: gaps.append(True)).feed(b'not-json\n')
        self.assertTrue(gaps)


class SnapshotTests(unittest.TestCase):
    def test_private_atomic_snapshot_and_expired_liveness(self):
        with tempfile.TemporaryDirectory() as root:
            directory = Path(root) / "observations"
            store = ThreadStore("local", "codex", "personal")
            t = store.thread("x")
            t.execution, t.freshness = "running", "current"
            publisher = Publisher(directory, store)
            publisher.publish(True)
            self.assertEqual(directory.stat().st_mode & 0o777, 0o700)
            self.assertEqual(publisher.path.stat().st_mode & 0o777, 0o600)
            value = json.loads(publisher.path.read_text())
            value["expiresAt"] = time.time() - 1
            publisher.path.write_text(json.dumps(value))
            observation = read_status(directory)["observations"][0]
            self.assertFalse(observation["connected"])
            self.assertEqual(observation["threads"][0]["freshness"], "stale")
            self.assertEqual(observation["threads"][0]["execution"], "running")
            self.assertEqual(list(directory.glob(".snapshot-*")), [])


class RelayTests(unittest.TestCase):
    def test_large_simultaneous_writes_do_not_deadlock_or_change_bytes(self):
        script = '''
import sys
sys.stdout.buffer.write(b'x' * (3 * 1024 * 1024) + b'\\n')
sys.stdout.buffer.flush()
sys.stdout.buffer.write(sys.stdin.buffer.read())
sys.stdout.buffer.flush()
'''
        with tempfile.TemporaryDirectory() as root:
            wire = b'y' * (2 * 1024 * 1024) + b'\n'
            result = subprocess.run([sys.executable, "-m", "tomigarchy", "--state-dir", root,
                                     "bridge", "--", sys.executable, "-c", script],
                                    input=wire, capture_output=True, timeout=15)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout, b'x' * (3 * 1024 * 1024) + b'\n' + wire)
            self.assertFalse(read_status(root)["observations"][0]["observationHealthy"])

    def test_protocol_forwarding_and_shutdown_snapshot(self):
        # A host request including sensitive content must reach the server intact;
        # its reply/requests must reach the host intact, with no bridge stdout logs.
        script = '''
import json, sys
for line in sys.stdin.buffer:
    sys.stdout.buffer.write(line)
    sys.stdout.buffer.write(b'{"method":"turn/started","params":{"threadId":"t","turn":{"id":"a","status":"inProgress"}}}\\n')
    sys.stdout.buffer.flush()
'''
        with tempfile.TemporaryDirectory() as root:
            wire = b'{ "id": 7, "method":"initialize", "params":{"token":"do-not-store"}}\n'
            result = subprocess.run([sys.executable, "-m", "tomigarchy", "--state-dir", root,
                                     "bridge", "--", sys.executable, "-c", script],
                                    input=wire, capture_output=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(result.stdout.startswith(wire))
            self.assertEqual(len(result.stdout.splitlines()), 2)
            data = read_status(root)["observations"][0]
            self.assertFalse(data["connected"])
            self.assertEqual(data["threads"][0]["execution"], "running")
            self.assertEqual(data["threads"][0]["freshness"], "stale")
            self.assertNotIn("do-not-store", json.dumps(data))

    def test_signal_terminates_child_and_marks_stale(self):
        script = 'import os,time; print(os.getpid(), flush=True); time.sleep(60)'
        with tempfile.TemporaryDirectory() as root:
            p = subprocess.Popen([sys.executable, "-m", "tomigarchy", "--state-dir", root,
                                  "bridge", "--", sys.executable, "-c", script],
                                 stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            try:
                ready, _, _ = select.select([p.stdout], [], [], 5)
                self.assertTrue(ready)
                child_pid = int(p.stdout.readline())
                p.send_signal(signal.SIGTERM)
                p.communicate(timeout=10)
                self.assertEqual(p.returncode, 143)
                with self.assertRaises(ProcessLookupError):
                    os.kill(child_pid, 0)
                self.assertFalse(read_status(root)["observations"][0]["connected"])
            finally:
                if p.poll() is None:
                    p.kill()
                    p.communicate()


if __name__ == "__main__":
    unittest.main()
