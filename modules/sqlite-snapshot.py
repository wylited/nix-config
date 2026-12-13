"""Take online SQLite backups, including WAL, for the encrypted Borg jobs."""

import os
from pathlib import Path
import shutil
import sqlite3
import sys
import tempfile
import time


def backup_database(source, destination):
    deadline = time.monotonic() + 120

    def progress(status, remaining, total):
        if time.monotonic() > deadline:
            raise TimeoutError(f"SQLite backup timed out for {source.name}")

    with sqlite3.connect(source.as_uri() + "?mode=ro", uri=True) as source_db:
        with sqlite3.connect(destination) as target_db:
            source_db.backup(target_db, pages=256, progress=progress)
    destination.chmod(0o600)


def snapshot_tree(source, destination):
    if not source.is_dir():
        raise FileNotFoundError(source)
    stage = Path(tempfile.mkdtemp(prefix=destination.name + ".", dir=destination.parent))
    try:
        for entry in source.rglob("*"):
            target = stage / entry.relative_to(source)
            if entry.is_symlink():
                raise ValueError(f"Unexpected symlink in snapshot source: {entry}")
            if entry.is_dir():
                target.mkdir(mode=0o700, parents=True, exist_ok=True)
                continue
            if entry.name.endswith(("-wal", "-shm", "-journal")):
                continue
            target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
            with entry.open("rb") as handle:
                is_sqlite = handle.read(16) == b"SQLite format 3\0"
            if is_sqlite:
                backup_database(entry, target)
            else:
                shutil.copy2(entry, target)
        previous = destination.with_name(destination.name + ".previous")
        if previous.exists():
            shutil.rmtree(previous)
        if destination.exists():
            destination.rename(previous)
        stage.rename(destination)
    finally:
        if stage.exists():
            shutil.rmtree(stage)


def main():
    os.umask(0o077)
    mode, source_name, destination_name = sys.argv[1:]
    source, destination = Path(source_name).absolute(), Path(destination_name).absolute()
    destination.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    if mode == "tree":
        snapshot_tree(source, destination)
    elif mode == "file":
        temporary = destination.with_name(destination.name + ".tmp")
        temporary.unlink(missing_ok=True)
        try:
            backup_database(source, temporary)
            temporary.replace(destination)
        finally:
            temporary.unlink(missing_ok=True)
    else:
        raise ValueError("Expected file or tree")


if __name__ == "__main__":
    main()
