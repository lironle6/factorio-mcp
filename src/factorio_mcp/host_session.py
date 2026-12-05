"""Recognize replacement local hosts without bypassing live controller leases."""
from contextlib import contextmanager
import fcntl
import json
import os
from pathlib import Path


def local_host_identity(host, port, proc=Path("/proc")):
    if host not in ("127.0.0.1", "localhost", "::1"):
        return None
    try:
        sockets = set()
        for protocol in ("tcp", "tcp6"):
            for line in (proc / "net" / protocol).read_text().splitlines()[1:]:
                fields = line.split()
                if fields[3] == "0A" and int(fields[1].rsplit(":", 1)[1], 16) == port:
                    sockets.add("socket:[" + fields[9] + "]")
        matches = []
        for process in proc.iterdir():
            if not process.name.isdigit():
                continue
            try:
                if (process / "exe").resolve(strict=True).name != "factorio":
                    continue
                if not any(os.readlink(fd) in sockets for fd in (process / "fd").iterdir()):
                    continue
                # Start time prevents PID reuse from resembling the same host.
                started = (process / "stat").read_text().rsplit(")", 1)[1].split()[19]
                matches.append(process.name + ":" + started)
            except OSError:
                continue
        if len(matches) == 1:
            return (proc / "sys/kernel/random/boot_id").read_text().strip() + ":" + matches[0]
    except (OSError, ValueError, IndexError):
        pass
    return None


@contextmanager
def host_claim(path, key, identity):
    """Record successful binds; only a different known host permits takeover."""
    if identity is None:
        yield False
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    fd = os.open(path, os.O_RDWR | os.O_CREAT, 0o600)
    with os.fdopen(fd, "r+") as record:
        # Serialize the check and bind so two controllers cannot both take over.
        try:
            fcntl.flock(record, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RuntimeError("Another controller is binding; retry shortly.") from None
        try:
            data = json.load(record)
            if not isinstance(data, dict):
                data = {}
        except ValueError:
            data = {}
        previous = data.get(key)
        yield previous is not None and previous != identity
        data[key] = identity
        record.seek(0)
        json.dump(data, record)
        record.truncate()
        record.flush()
        os.fsync(record.fileno())
