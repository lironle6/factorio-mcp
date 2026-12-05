"""Save the current local hosted game, restart it, and refresh its controller."""
from __future__ import annotations

import asyncio
import os
import re
import subprocess
import sys
import time
import zipfile
from datetime import datetime
from pathlib import Path

from .cli import ROOT
from .controller import SOCKET, request
from .rcon import RconClient, RconError

FACTORIO = Path.home() / ".factorio"
CONFIG = FACTORIO / "config" / "config.ini"


def game_window():
    result = subprocess.run(["wmctrl", "-lp"], check=True, capture_output=True, text=True)
    for line in result.stdout.splitlines():
        parts = line.split(None, 4)
        if len(parts) < 5:
            continue
        pid = int(parts[2])
        try:
            executable = Path(f"/proc/{pid}/exe").resolve(strict=True)
        except OSError:
            continue
        if executable.name == "factorio":
            return parts[0], pid
    raise RuntimeError("No running Factorio window; nothing was restarted.")


def disable_blueprint_cloud_sync(path=CONFIG):
    text = path.read_text()
    text, count = re.subn(r"^[ \t]*;?[ \t]*enable-blueprint-storage-cloud-sync=.*$",
                         "enable-blueprint-storage-cloud-sync=false", text, flags=re.MULTILINE)
    if count != 1:
        raise RuntimeError("Unexpected blueprint-sync config; no config changes written.")
    path.write_text(text)


async def save_game(cfg, *, name=None):
    name = name or "companion-play-" + datetime.now().strftime("%Y%m%d-%H%M%S-%f")
    target = FACTORIO / "saves" / (name + ".zip")
    previous_mtime = target.stat().st_mtime_ns if target.exists() else None
    rcon = RconClient(cfg.host, cfg.port, cfg.password, 5)
    try:
        await rcon.exec("/server-save " + name)
        deadline = time.monotonic() + 30
        while time.monotonic() < deadline:
            if (target.exists() and target.stat().st_mtime_ns != previous_mtime
                    and zipfile.is_zipfile(target)):
                print("Saved: " + str(target), flush=True)
                return target
            await asyncio.sleep(0.2)
        raise RuntimeError("Save completion not confirmed; Factorio was left running.")
    finally:
        rcon.close()


async def wait_closed(pid):
    deadline = time.monotonic() + 20
    while time.monotonic() < deadline:
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return
        await asyncio.sleep(0.2)
    raise RuntimeError("Factorio has not closed; no configuration was changed.")


async def wait_host(cfg):
    deadline = time.monotonic() + 120
    while time.monotonic() < deadline:
        rcon = RconClient(cfg.host, cfg.port, cfg.password, 1)
        try:
            reply = await rcon.exec("/version")
            if reply.strip():
                return
        except RconError:
            pass
        finally:
            rcon.close()
        await asyncio.sleep(0.5)
    raise RuntimeError("Factorio did not reopen RCON within 120 seconds; the timestamped save is intact.")


async def refresh_controller():
    log_path = ROOT / "local-test" / "live.log"
    fd = os.open(log_path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    with os.fdopen(fd, "ab") as log:
        subprocess.Popen([sys.executable, "-u", "-m", "factorio_mcp", "live", "run"],
                         cwd=ROOT, stdin=subprocess.DEVNULL, stdout=log, stderr=log, start_new_session=True)
    deadline = time.monotonic() + 90
    while time.monotonic() < deadline:
        try:
            status = await request({"operation": "status"})
            if (status.get("latest") or {}).get("ok"):
                return
        except (ConnectionRefusedError, FileNotFoundError):
            pass
        await asyncio.sleep(0.2)
    raise RuntimeError("Game restarted, but controller readiness was not confirmed; see local-test/live.log.")


async def restart(cfg, *, disable_cloud=False):
    window, pid = game_window()
    # Do not close the game or stop its controller unless a complete save exists.
    saved = await save_game(cfg)
    controller_running = False
    try:
        status = await request({"operation": "status"})
        controller_running = bool(status.get("running"))
    except (ConnectionRefusedError, FileNotFoundError):
        pass
    if controller_running:
        await request({"operation": "stop"})
        deadline = time.monotonic() + 10
        while SOCKET.exists() and time.monotonic() < deadline:
            await asyncio.sleep(0.1)
        if SOCKET.exists():
            raise RuntimeError("Controller did not stop; Factorio was left running.")
        # Replace the confirmed snapshot after unbinding so no stale lease is restored.
        saved = await save_game(cfg, name=saved.stem)
    subprocess.run(["wmctrl", "-ic", window], check=True)
    await wait_closed(pid)
    if disable_cloud:
        disable_blueprint_cloud_sync()
        print("Blueprint cloud sync disabled; local blueprint storage retained.", flush=True)
    subprocess.run(["steam", "-applaunch", "427520", "--host", str(saved), "--bind", "127.0.0.1:34197"], check=True)
    print("Restarting the saved game...", flush=True)
    await wait_host(cfg)
    if controller_running:
        await refresh_controller()
    print("Ready: saved game hosted again" + (", persistent controller connected." if controller_running else "."), flush=True)
    return 0
