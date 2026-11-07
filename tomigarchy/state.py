"""Provider-independent state. No credentials or transcript content belong here."""

from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone


def now():
    return datetime.now(timezone.utc).isoformat()


@dataclass
class Thread:
    key: dict
    schemaVersion: int = 1
    coverage: str = "observed"
    freshness: str = "unknown"
    execution: str = "unknown"
    currentTurnId: str | None = None
    lastOutcome: dict | None = None
    attention: list = field(default_factory=list)
    waiting: list = field(default_factory=list)
    observedAt: str | None = None
    capabilities: list = field(default_factory=list)
    integrationError: bool = False


class ThreadStore:
    def __init__(self, environment_id, provider_id, instance_id):
        self.identity = dict(environmentId=environment_id, providerId=provider_id,
                             providerInstanceId=instance_id)
        self.threads = {}
        self.revision = 0

    def thread(self, native_id):
        if native_id not in self.threads:
            self.threads[native_id] = Thread(
                key={**self.identity, "nativeThreadId": native_id})
        return self.threads[native_id]

    def stale(self):
        for thread in self.threads.values():
            thread.freshness = "stale"
        self.revision += 1

    def snapshot(self):
        return [asdict(t) for t in self.threads.values()]
