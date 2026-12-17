"""Tail Bike sharing CRI logs and acknowledge offsets after CloudWatch accepts a batch."""

import hashlib
import json
import os
import socket
import sqlite3
import subprocess
import sys
import tempfile
import time
from datetime import datetime
from pathlib import Path

PODS = Path("/var/log/pods")
MAX_BATCH_BYTES = 512 * 1024
RETENTION_MS = 14 * 24 * 60 * 60 * 1000


def read_batch(log, offset):
    log.seek(offset)
    events = []
    fragments = []
    size = 0
    oldest = None
    cutoff = int(time.time() * 1000) - RETENTION_MS
    for _ in range(1000):
        line = log.readline()
        if not line.endswith(b"\n"):
            break
        try:
            stamp, _, flag, payload = line.rstrip(b"\r\n").split(b" ", 3)
            if flag == b"P":
                fragments.append(payload)
                continue
            payload = b"".join(fragments) + payload
            fragments.clear()
            stamp_ms = int(datetime.fromisoformat(stamp.decode()).timestamp() * 1000)
            message = payload.decode()
            if stamp_ms >= cutoff and isinstance(json.loads(message), dict):
                event_size = len(payload) + 26
                if size + event_size > MAX_BATCH_BYTES or (
                    oldest is not None and abs(stamp_ms - oldest) >= 86_400_000
                ):
                    if events:
                        break
                    raise ValueError("oversized log event")
                events.append({"timestamp": stamp_ms, "message": message})
                oldest = stamp_ms if oldest is None else min(oldest, stamp_ms)
                size += event_size
        except (ValueError, OverflowError) as error:
            print(f"Skipped invalid CRI/JSON record: {type(error).__name__}", flush=True)
            fragments.clear()
        offset = log.tell()
    return sorted(events, key=lambda event: event["timestamp"]), offset


def aws_logs(cli, region, operation, payload):
    # The CLI can reopen this parameter file while resolving file:// references.
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8") as request:
        json.dump(payload, request)
        request.flush()
        # The systemd unit supplies the executable and the shipper selects the operation.
        return subprocess.run(  # noqa: S603
            [cli, "logs", operation, "--region", region, "--cli-input-json", f"file://{request.name}"],
            text=True,
            capture_output=True,
            timeout=45,
            check=False,
        )


def run(cli, region, group):
    stream = f"node/{socket.gethostname()}"
    target = {"logGroupName": group, "logStreamName": stream}
    db = sqlite3.connect(Path(os.environ["STATE_DIRECTORY"]) / "offsets.sqlite")
    db.execute(
        "CREATE TABLE IF NOT EXISTS offsets "
        "(file TEXT PRIMARY KEY, position INTEGER, updated INTEGER)"
    )
    stream_exists = False
    while True:
        with db:
            db.execute("DELETE FROM offsets WHERE updated < ?", (int(time.time()) - RETENTION_MS // 1000,))
        if not stream_exists:
            result = aws_logs(cli, region, "create-log-stream", target)
            if result.returncode and "ResourceAlreadyExistsException" not in result.stderr:
                raise RuntimeError(result.stderr)
            stream_exists = True
        busy = False
        for path in sorted(PODS.glob("bike-sharing_*/app/*.log*")):
            if path.suffix == ".gz":
                continue
            try:
                with path.open("rb") as log:
                    first_line = log.readline()
                    if not first_line.endswith(b"\n"):
                        continue
                    inode = os.fstat(log.fileno())
                    digest = hashlib.sha256(first_line).hexdigest()
                    key = f"{inode.st_dev}:{inode.st_ino}:{digest}"
                    row = db.execute("SELECT position FROM offsets WHERE file = ?", (key,)).fetchone()
                    offset = row[0] if row else 0
                    events, end = read_batch(log, offset)
            except FileNotFoundError:
                continue
            if events:
                result = aws_logs(cli, region, "put-log-events", {**target, "logEvents": events})
                if result.returncode:
                    raise RuntimeError(result.stderr)
                rejected = json.loads(result.stdout or "{}").get("rejectedLogEventsInfo")
                if rejected:
                    print(f"CloudWatch rejected expired or out-of-window events: {rejected}", flush=True)
            if end > offset:
                with db:
                    db.execute(
                        "INSERT OR REPLACE INTO offsets VALUES (?, ?, ?)",
                        (key, end, int(time.time())),
                    )
                busy = True
        if not busy:
            time.sleep(5)


if __name__ == "__main__":
    run(*sys.argv[1:])
