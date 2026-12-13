"""Reuse the SSH server's T3 home and hand it to systemd once its work is idle."""

import json
import os
from pathlib import Path
import signal
import sqlite3
import sys
import time

base = Path.home() / ".t3"
runtime = base / "userdata/server-runtime.json"
idle_since = None
version = None
announced = False

while runtime.exists():
    try:
        state = json.loads(runtime.read_text())
        version = state.get("serverVersion")
        pid = int(state["pid"])
        command = Path(f"/proc/{pid}/cmdline").read_bytes().split(b"\0")
        if b"serve" not in command or str(base).encode() not in command:
            break
        if not announced:
            print(f"Reusing existing T3 server PID {pid}. Waiting for all turns to finish before enabling LAN discovery.", flush=True)
            announced = True
        connection = sqlite3.connect(f"file:{base}/userdata/statev2.sqlite?mode=ro", uri=True)
        try:
            active = connection.execute(
                "SELECT count(*) FROM orchestration_v2_projection_runs "
                "WHERE status NOT IN ('completed', 'failed', 'interrupted', 'cancelled', 'canceled', 'rolled_back')"
            ).fetchone()[0]
        finally:
            connection.close()
        if active:
            idle_since = None
        elif idle_since is None:
            idle_since = time.monotonic()
        elif time.monotonic() - idle_since >= 30:
            print("All turns have been idle for 30 seconds. Starting the same environment under systemd.", flush=True)
            os.kill(pid, signal.SIGTERM)
            for _ in range(100):
                if not Path(f"/proc/{pid}").exists():
                    break
                time.sleep(0.1)
            else:
                raise RuntimeError("Existing T3 server did not stop cleanly")
            break
    except (FileNotFoundError, ProcessLookupError):
        break
    except (sqlite3.Error, ValueError, KeyError) as error:
        # A transient projection or runtime-file change must not interrupt work.
        idle_since = None
        print(f"Waiting for a readable T3 state: {type(error).__name__}", flush=True)
    time.sleep(5)

# Stay on the same nightly as the connected Desktop during the handover.
# A later Desktop SSH update records the next version in server-runtime.json.
executable = base / "runtime/versions" / str(version) / "t3"
if not executable.is_file():
    executable = Path(sys.argv[1])
os.execv(str(executable), [str(executable), "serve", "--mode", "web", "--host", "0.0.0.0",
                         "--port", "3773", "--base-dir", str(base), "--no-browser"])
