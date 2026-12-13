#!/usr/bin/env python3
"""Install T3's self-updating launch agent using the Mac's existing history."""

import datetime
import json
import os
from pathlib import Path
import platform
import shutil
import signal
import sqlite3
import subprocess
import sys
import time


def atomic_write(path, content):
    temporary = path.with_name(path.name + ".service-setup.tmp")
    temporary.write_text(content)
    temporary.chmod(0o600)
    temporary.replace(path)


def desktop_server_pid(runtime):
    if not runtime.exists():
        return None
    pid = int(json.loads(runtime.read_text())["pid"])
    command = subprocess.run(["ps", "-p", str(pid), "-o", "command="],
                             capture_output=True, text=True).stdout
    return pid if "/Applications/T3 Code" in command else None


def wait_for_idle(database):
    announced = False
    while database.exists():
        with sqlite3.connect(database.as_uri() + "?mode=ro", uri=True) as connection:
            active = connection.execute(
                "SELECT count(*) FROM orchestration_v2_projection_runs WHERE status "
                "NOT IN ('completed', 'failed', 'interrupted', 'cancelled', 'canceled', 'rolled_back')"
            ).fetchone()[0]
        if not active:
            return
        if not announced:
            print("Waiting for active Mac turns to finish before closing Desktop.", flush=True)
            announced = True
        time.sleep(5)


def main():
    if platform.system() != "Darwin" or os.getuid() == 0:
        raise SystemExit("Run this as the logged-in Mac user.")
    os.umask(0o077)
    base = Path.home() / ".t3"
    userdata = base / "userdata"
    cli = Path.home() / ".local/bin/t3"
    action = sys.argv[1] if len(sys.argv) > 1 else "status"
    if action in ("status", "restart"):
        subprocess.run([str(cli), "service", action, "--base-dir", str(base)], check=True)
        return
    if action != "install":
        raise SystemExit("Usage: t3-mac-service.py [install|status|restart]")

    settings_path = userdata / "desktop-settings.json"
    env_path = base / "service.env"
    backup = base / "backups" / ("service-settings-" + datetime.datetime.now().strftime("%Y%m%dT%H%M%S"))
    backup.mkdir(parents=True, mode=0o700)
    for source in (settings_path, env_path):
        if source.exists():
            shutil.copy2(source, backup / source.name)
    if cli.exists():
        shutil.copy2(cli, backup / "t3-launcher")

    # Download the standalone CLI before stopping Desktop. This also removes
    # the command's dependency on the installed Electron app bundle.
    subprocess.run([str(cli), "install"], check=True)

    pid = desktop_server_pid(userdata / "server-runtime.json")
    if pid is not None:
        wait_for_idle(userdata / "statev2.sqlite")
        result = subprocess.run(["osascript", "-e", 'tell application "T3 Code (Nightly)" to quit'],
                                capture_output=True, text=True)
        if result.returncode:
            parent = subprocess.check_output(["ps", "-p", str(pid), "-o", "ppid="], text=True).strip()
            command = subprocess.check_output(["ps", "-p", parent, "-o", "command="], text=True)
            if "/Applications/T3 Code (Nightly).app/Contents/MacOS/" not in command:
                raise SystemExit("Could not identify the Desktop owner to stop it.")
            os.kill(int(parent), signal.SIGTERM)
        for _ in range(100):
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                break
            time.sleep(0.2)
        else:
            raise SystemExit("Desktop's server is still running. No second server was started.")

    # Keep Desktop available as an optional remote client without another owner.
    settings = json.loads(settings_path.read_text()) if settings_path.exists() else {}
    settings["localEnvironmentEnabled"] = False
    atomic_write(settings_path, json.dumps(settings, indent=2) + "\n")

    desired = {"T3CODE_HOST": "0.0.0.0", "T3CODE_PORT": "3773", "T3CODE_LAN": "true"}
    original = env_path.read_text() if env_path.exists() else ""
    lines = [line for line in original.splitlines() if line.partition("=")[0].strip() not in desired]
    lines.extend(key + "=" + value for key, value in desired.items())
    updated = "\n".join(lines) + "\n"
    atomic_write(env_path, updated)
    subprocess.run([str(cli), "service", "install", "--base-dir", str(base)], check=True)
    print("Mac T3 is managed by its launch agent. Desktop can stay closed.")
    print("Previous settings saved in " + str(backup))


if __name__ == "__main__":
    main()
