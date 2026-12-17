"""Send fixed-rate requests to the project's self-signed HTTPS ALB."""

import argparse
import ssl
import threading
import time
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime
from http.client import HTTPException, HTTPSConnection
from urllib.parse import urlsplit


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("url", help="Project ALB HTTPS URL, optionally with a path")
    parser.add_argument("--seconds", type=int, default=240, choices=range(1, 301), metavar="1–300")
    parser.add_argument("--rps", type=int, default=350, choices=range(1, 601), metavar="1–600")
    args = parser.parse_args()
    url = urlsplit(args.url)
    if url.scheme != "https" or not url.hostname or url.username or url.password:
        parser.error("Provide a project HTTPS URL without credentials.")

    tls = ssl.create_default_context()
    tls.check_hostname = False
    tls.verify_mode = ssl.CERT_NONE  # The lab ALB uses a self-signed certificate.
    connections = threading.local()
    counts = Counter()
    lock = threading.Lock()
    slots = threading.BoundedSemaphore(64)

    def request():
        try:
            if not hasattr(connections, "http"):
                connections.http = HTTPSConnection(url.hostname, url.port, timeout=5, context=tls)
            conn = connections.http
            conn.request("GET", url.path or "/")
            response = conn.getresponse()
            response.read()
            status = response.status
        except (OSError, HTTPException):
            conn.close()
            status = "connection_error"
        finally:
            slots.release()
        with lock:
            counts[status] += 1

    start = time.monotonic()
    last_report = start
    print(f"{datetime.now(UTC).isoformat()} GET {args.url} at {args.rps} requests/s for {args.seconds}s", flush=True)
    with ThreadPoolExecutor(max_workers=64) as pool:
        for index in range(args.rps * args.seconds):
            scheduled = start + index / args.rps
            now = time.monotonic()
            if scheduled > now:
                time.sleep(scheduled - now)
            if scheduled < now - 0.1 or not slots.acquire(blocking=False):
                with lock:
                    counts["unsent"] += 1
            else:
                pool.submit(request)
            if now - last_report >= 15:
                with lock:
                    print(f"{datetime.now(UTC).isoformat()} t={now - start:.0f}s cumulative={dict(counts)}", flush=True)
                last_report = now
    print(f"{datetime.now(UTC).isoformat()} completed={dict(counts)}", flush=True)


if __name__ == "__main__":
    main()
