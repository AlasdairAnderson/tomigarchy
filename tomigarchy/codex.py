"""Codex app-server v2 observations, separate from transport and presentation."""

from .state import now


REQUESTS = {
    "item/commandExecution/requestApproval": "approval",
    "item/fileChange/requestApproval": "approval",
    "item/permissions/requestApproval": "approval",
    "item/tool/requestUserInput": "answer",
    "mcpServer/elicitation/request": "answer",
}


class CodexAdapter:
    def __init__(self, store):
        self.store = store
        self.finished = set()

    def observe(self, message):
        """Consume server messages only. Return whether presentation changed."""
        if not isinstance(message, dict):
            return False
        method = message.get("method")
        p = message.get("params")
        if not isinstance(p, dict):
            return False
        if method == "thread/started":
            native = p.get("thread", {})
            if not isinstance(native, dict) or not isinstance(native.get("id"), str):
                return False
            t = self.store.thread(native["id"])
            self._status(t, native.get("status", {}))
        else:
            native_id = p.get("threadId")
            if not isinstance(native_id, str):
                return False
            # Only supported events create records; token deltas/errors are not state.
            supported = {"thread/status/changed", "thread/closed", "thread/deleted",
                         "turn/started", "turn/completed", "serverRequest/resolved"}
            if method not in supported and method not in REQUESTS:
                return False
            t = self.store.thread(native_id)
            if method == "thread/deleted":
                del self.store.threads[native_id]
            elif method == "thread/status/changed":
                self._status(t, p.get("status", {}))
            elif method == "thread/closed":
                t.freshness = "stale"
            elif method in {"turn/started", "turn/completed"}:
                turn = p.get("turn", {})
                if not isinstance(turn, dict) or not isinstance(turn.get("id"), str):
                    return False
                turn_id = turn["id"]
                token = (native_id, turn_id)
                if token in self.finished:
                    return False
                if method == "turn/started":
                    t.currentTurnId = turn_id
                    t.execution = "running"
                else:
                    if t.currentTurnId not in {None, turn_id}:
                        return False
                    result = turn.get("status")
                    if result not in {"completed", "failed", "interrupted"}:
                        return False
                    self.finished.add(token)
                    t.lastOutcome = dict(turnId=turn_id, result=result, unread=True)
                    t.currentTurnId = None
                    t.execution = "idle"
                t.freshness = "current"
            elif method in REQUESTS:
                request_id = message.get("id")
                if type(request_id) not in {str, int}:
                    return False
                turn_id = p.get("turnId")
                if isinstance(turn_id, str) and (native_id, turn_id) in self.finished:
                    return False
                if not any(r["requestId"] == request_id for r in t.attention):
                    request = dict(requestId=request_id, kind=REQUESTS[method])
                    if isinstance(turn_id, str):
                        request["turnId"] = turn_id
                    t.attention.append(request)
                t.freshness = "current"
            elif method == "serverRequest/resolved":
                request_id = p.get("requestId")
                t.attention = [r for r in t.attention if r["requestId"] != request_id]
        t.observedAt = now()
        self.store.revision += 1
        return True

    @staticmethod
    def _status(t, status):
        if not isinstance(status, dict):
            status = {}
        kind = status.get("type")
        t.integrationError = kind == "systemError"
        t.waiting = [flag for flag in status.get("activeFlags", [])
                     if flag in {"waitingOnApproval", "waitingOnUserInput"}]
        if kind == "notLoaded":
            t.freshness = "stale"
        else:
            t.execution = {"active": "running", "idle": "idle"}.get(kind, "unknown")
            t.freshness = "current" if kind in {"active", "idle", "systemError"} else "unknown"
