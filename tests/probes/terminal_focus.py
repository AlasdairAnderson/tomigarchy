#!/usr/bin/env python3
"""Live CLI/daemon acceptance probe for the installed Lua Hyprland desktop.

Run from any directory: python3 tests/probes/terminal_focus.py --output PATH
Requires a connected Hyprland session, node, foot and default-server tmux.
Only uniquely named fixture sessions/windows are closed. No config is changed.
The output directory must be new: failed attempts are never overwritten.
"""
import argparse
from contextlib import ExitStack
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import tempfile
import time
import uuid

REPO = Path(__file__).resolve().parents[2]
CLI = REPO / "bin/tomigarchy-companion"


def command(*args, env=None):
    return subprocess.check_output(args, env=env, text=True, stderr=subprocess.STDOUT, timeout=15).strip()


def wait_for(read, timeout=20):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        value = read()
        if value:
            return value
        time.sleep(0.15)
    raise TimeoutError("Fixture condition did not become true")


def stop_processes(processes):
    for proc in reversed(processes):
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=15)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait(timeout=5)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    results = {"candidate": command("git", "-C", str(REPO), "rev-parse", "HEAD"),
               "diff": command("git", "-C", str(REPO), "diff", "HEAD", "--", "companion", "tests/probes"),
               "startedAt": time.time(), "steps": [], "passed": False}

    def record(name, data):
        results["steps"].append({"name": name, "at": time.time(), "data": data})
        (output / "probe.json").write_text(json.dumps(results, indent=2) + "\n")

    hypr = lambda *args: command("hyprctl", *args)
    read_hypr = lambda name: json.loads(hypr(name, "-j"))
    focus = lambda address: hypr("dispatch", 'hl.dsp.focus({ window = "address:' + address + '" })')
    original = None
    processes = []
    daemon = None
    session = "tomigarchy-focus-" + uuid.uuid4().hex[:12]
    app = session
    phase = "fixture-setup"
    log = (output / "processes.log").open("w")
    cleanup = {}
    try:
        record("versions", {name: command(*argv) for name, argv in {
            "hyprland": ["hyprctl", "version"], "tmux": ["tmux", "-V"],
            "foot": ["foot", "--version"], "node": ["node", "--version"]}.items()})
        monitors = read_hypr("monitors")
        record("desktop-preflight", [{"name": m["name"], "dpmsStatus": m["dpmsStatus"], "blockedBy": m.get("solitaryBlockedBy", [])} for m in monitors])
        if not monitors or any(not m["dpmsStatus"] or "LOCK" in m.get("solitaryBlockedBy", []) for m in monitors):
            raise RuntimeError("Desktop must be unlocked and awake; unlock it and retry with a new output directory")
        original = read_hypr("activewindow").get("address")
        with tempfile.TemporaryDirectory(dir="/tmp", prefix="t-") as runtime, tempfile.TemporaryDirectory(prefix="tomigarchy-focus-") as state, ExitStack() as fixtures:
            # Stop processes before temporary HOME/XDG directories are removed,
            # including when a product assertion fails midway through the probe.
            fixtures.callback(stop_processes, processes)
            root = Path(state)
            (root / "home").mkdir(mode=0o700)
            (Path(runtime) / "hypr").symlink_to(Path(os.environ["XDG_RUNTIME_DIR"]) / "hypr")
            env = dict(os.environ, HOME=str(root / "home"), XDG_RUNTIME_DIR=runtime,
                       XDG_CONFIG_HOME=str(root / "config"), XDG_STATE_HOME=str(root / "state"),
                       XDG_DATA_HOME=str(root / "data"), XDG_CACHE_HOME=str(root / "cache"))
            env.pop("TMUX", None)
            # Transparent executable-boundary logging; this never fakes success.
            wrappers = root / "bin"
            wrappers.mkdir()
            boundary = output / "native.jsonl"
            for name in ["hyprctl", "tmux"]:
                executable = shutil.which(name)
                wrapper = wrappers / name
                wrapper.write_text(
                    "#!/usr/bin/python3\nimport json,subprocess,sys\n"
                    "from pathlib import Path\n"
                    f"r=subprocess.run([{executable!r},*sys.argv[1:]],capture_output=True)\n"
                    f"with Path({str(boundary)!r}).open('a') as f:\n"
                    f" f.write(json.dumps({{'file':{name!r},'args':sys.argv[1:],'exit':r.returncode,'stderr':r.stderr.decode()}})+'\\n')\n"
                    "sys.stdout.buffer.write(r.stdout);sys.stderr.buffer.write(r.stderr);sys.exit(r.returncode)\n")
                wrapper.chmod(0o755)
            env["PATH"] = str(wrappers) + os.pathsep + env["PATH"]
            command("hyprctl", "version", env=env)  # Short runtime path connection preflight.
            sock = Path(runtime) / "tomigarchy/companion.sock"

            def start_daemon():
                proc = subprocess.Popen(["node", str(CLI), "daemon"], env=env, cwd=root / "home", stdout=log, stderr=log)
                processes.append(proc)
                wait_for(lambda: sock.exists(), 45)
                return proc

            def request(payload):
                with socket.socket(socket.AF_UNIX) as client:
                    client.settimeout(10)
                    client.connect(str(sock))
                    client.sendall((json.dumps(payload) + "\n").encode())
                    with client.makefile() as stream:
                        return json.loads(stream.readline())

            def subjects():
                return request({"command": "getSnapshot"})["snapshot"]["subjects"]

            def cli(*argv):
                result = subprocess.run(["node", str(CLI), *argv], env=env, text=True, capture_output=True, timeout=15)
                return {"exit": result.returncode, "response": json.loads(result.stdout)}

            def stop(proc):
                if proc.poll() is None:
                    proc.terminate()
                    try:
                        proc.wait(timeout=15)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait(timeout=5)

            def window(suffix):
                return next((w for w in read_hypr("clients") if w.get("class") == app + suffix), None)

            def launch(suffix, *argv):
                proc = subprocess.Popen(["foot", "--config=/dev/null", "--app-id=" + app + suffix, *argv], stdout=log, stderr=log)
                processes.append(proc)
                return wait_for(lambda: window(suffix))

            daemon = start_daemon()
            target = launch("-target", "tmux", "new-session", "-s", session)
            target_process = processes[-1]
            wait_for(lambda: subprocess.run(["tmux", "has-session", "-t", session], capture_output=True).returncode == 0)
            # Target lives in a different tmux window, with a different selected pane.
            command("tmux", "set-option", "-t", session, "destroy-unattached", "off")
            first = command("tmux", "display-message", "-p", "-t", session + ":", "#{pane_id}")
            target_pane = command("tmux", "new-window", "-d", "-t", session + ":", "-P", "-F", "#{pane_id}")
            other_pane = command("tmux", "split-window", "-h", "-t", target_pane, "-P", "-F", "#{pane_id}")
            command("tmux", "select-pane", "-t", other_pane)
            command("tmux", "select-window", "-t", first)
            distractor = launch("-other", "sleep", "600")
            workspace = "name:" + app
            hypr("dispatch", 'hl.dsp.window.move({ window = "address:' + target["address"] + '", workspace = "' + workspace + '", follow = false })')
            target = wait_for(lambda: (w if (w := window("-target")) and w["workspace"]["name"] == app else None))

            def pane_state():
                return command("tmux", "display-message", "-p", "-t", session + ":", "#{window_id}:#{pane_id}")

            def reset_focus():
                command("tmux", "select-pane", "-t", other_pane)
                command("tmux", "select-window", "-t", first)
                response = focus(distractor["address"])
                record("fixture-focus-control", {"response": response, "expected": distractor["address"], "actual": read_hypr("activewindow").get("address"), "workspace": read_hypr("activeworkspace")["name"]})
                wait_for(lambda: read_hypr("activewindow").get("address") == distractor["address"])
                before = {"window": read_hypr("activewindow")["address"], "workspace": read_hypr("activeworkspace")["name"], "tmux": pane_state()}
                assert before["window"] != target["address"] and before["workspace"] != target["workspace"]["name"]
                assert before["tmux"].split(":")[1] != target_pane
                return before

            observation = {"sessionId": "target", "providerId": "codex", "execution": "running", "attention": True,
                           "windowAddress": target["address"], "tmuxPane": target_pane}
            assert cli("observe", json.dumps(observation))["exit"] == 0
            subject_id = subjects()[0]["id"]
            assert subjects()[0]["capabilities"] == ["focus"]
            before = reset_focus()
            phase = "product-assertions"
            unchanged = subjects()
            result = cli("focus", subject_id)
            after = {"window": read_hypr("activewindow").get("address"), "workspace": read_hypr("activeworkspace")["name"], "tmux": pane_state()}
            record("window-workspace-and-pane", {"before": before, "result": result, "after": after, "expected": {"window": target["address"], "workspace": target["workspace"]["name"], "pane": target_pane}})
            assert result["exit"] == 0 and result["response"]["ok"]
            assert after["window"] == target["address"] and after["workspace"] == target["workspace"]["name"]
            assert after["tmux"].split(":")[1] == target_pane and subjects() == unchanged
            # The plain-terminal route must not even invoke tmux.
            plain = dict(observation)
            plain.pop("tmuxPane")
            assert cli("observe", json.dumps(plain))["exit"] == 0
            before = reset_focus()
            boundary_start = len(boundary.read_text().splitlines())
            result = cli("focus", subject_id)
            calls = [json.loads(line) for line in boundary.read_text().splitlines()[boundary_start:]]
            record("window-only", {"before": before, "result": result, "window": read_hypr("activewindow").get("address"), "calls": calls})
            assert result["exit"] == 0 and result["response"]["ok"]
            assert read_hypr("activewindow").get("address") == target["address"]
            assert not any(call["file"] == "tmux" for call in calls)
            # A real missing pane produces a real native failure.
            command("tmux", "kill-pane", "-t", target_pane)
            assert cli("observe", json.dumps(observation))["exit"] == 0
            unchanged = subjects()
            result = cli("focus", subject_id)
            record("missing-pane", result)
            assert result["exit"] != 0 and not result["response"]["ok"] and subjects() == unchanged
            # Restore a valid target, allow its actual lease to expire, then focus.
            plain["tmuxPane"] = first
            assert cli("observe", json.dumps(plain))["exit"] == 0
            wait_for(lambda: subjects()[0]["freshness"] == "stale", 36)
            unchanged = subjects()
            focus(distractor["address"])
            result = cli("focus", subject_id)
            record("stale-focus", {"result": result, "subject": subjects()[0]})
            assert result["exit"] == 0 and result["response"]["ok"] and subjects() == unchanged
            denied = request({"command": "approve", "subjectId": subject_id, "turnId": "x", "requestId": "terminal-attention", "decision": "accept"})
            record("approval-rejected", denied)
            assert not denied["ok"]
            stop(daemon)
            wait_for(lambda: not sock.exists())
            daemon = start_daemon()
            restored = subjects()[0]
            result = cli("focus", subject_id)
            record("restart-without-authority", {"subject": restored, "result": result})
            assert restored["freshness"] == "stale" and restored["capabilities"] == []
            assert result["exit"] != 0 and not result["response"]["ok"]
            assert cli("observe", json.dumps(plain))["exit"] == 0
            result = cli("focus", subject_id)
            record("renewed-registration", result)
            assert result["exit"] == 0 and result["response"]["ok"]
            # Close only our terminal process; keep tmux alive for independent
            # proof that failed window preflight cannot change pane selection.
            target_process.terminate()
            target_process.wait(timeout=10)
            wait_for(lambda: window("-target") is None)
            command("tmux", "select-window", "-t", other_pane)
            before_pane = pane_state()
            unchanged = subjects()
            boundary_start = len(boundary.read_text().splitlines())
            result = cli("focus", subject_id)
            calls = [json.loads(line) for line in boundary.read_text().splitlines()[boundary_start:]]
            record("closed-window", {"result": result, "beforePane": before_pane, "afterPane": pane_state(), "calls": calls})
            assert result["exit"] != 0 and not result["response"]["ok"]
            assert pane_state() == before_pane and subjects() == unchanged
            assert not any(call["file"] == "tmux" for call in calls)
            assert cli("observe", json.dumps({"sessionId": "target", "event": "exit"}))["exit"] == 0
            assert subjects() == []
            results["passed"] = True
            stop(daemon)
            cleanup["socketRemoved"] = not sock.exists()
    except Exception as error:
        record("error", {"phase": phase, "type": type(error).__name__, "message": str(error)})
        raise
    finally:
        # Each cleanup attempt runs even if another native connection is lost.
        cleanup_errors = []

        def clean(name, action):
            try:
                cleanup[name] = action()
            except Exception as error:
                cleanup_errors.append({"action": name, "error": str(error)})

        clean("sessionKillExit", lambda: subprocess.run(["tmux", "kill-session", "-t", session], capture_output=True, timeout=10).returncode)
        clean("processShutdown", lambda: stop_processes(processes))
        if original:
            clean("focusRestoreExit", lambda: subprocess.run(["hyprctl", "dispatch", 'hl.dsp.focus({ window = "address:' + original + '" })'], capture_output=True, timeout=10).returncode)
            clean("originalFocusRestored", lambda: read_hypr("activewindow").get("address") == original)
        cleanup["processesStopped"] = all(p.poll() is not None for p in processes)
        clean("sessionRemoved", lambda: subprocess.run(["tmux", "has-session", "-t", session], capture_output=True, timeout=10).returncode != 0)
        clean("fixtureWindowsRemoved", lambda: not any(w.get("class") in {app + "-target", app + "-other"} for w in read_hypr("clients")))
        if "sock" in locals():
            cleanup["socketRemoved"] = not sock.exists()
        cleanup["temporaryDirectoriesRemoved"] = all(not Path(path).exists() for path in [locals().get("runtime", ""), locals().get("state", "")] if path)
        cleanup["errors"] = cleanup_errors
        results["passed"] = results["passed"] and not cleanup_errors and all(cleanup.get(key, False) for key in ["processesStopped", "sessionRemoved", "fixtureWindowsRemoved", "temporaryDirectoriesRemoved", "socketRemoved"])
        log.close()
        record("cleanup", cleanup)
    if not results["passed"]:
        raise RuntimeError(f"Probe or cleanup failed; see {output / 'probe.json'}")
    print(f"PASS: {output / 'probe.json'}")


if __name__ == "__main__":
    main()
