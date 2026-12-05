"""Local socket front end to one long-lived MCP session and RCON connection."""
from __future__ import annotations

import asyncio
import contextlib
import json
import os
import signal
from pathlib import Path

from .cli import ROOT, _client_session, _content_text
from .game import Config

SOCKET = ROOT / "local-test" / "live.sock"


class Controller:
    def __init__(self, session):
        self.session = session
        self.lock = asyncio.Lock()
        self.stopped = asyncio.Event()
        self.latest = None

    async def dispatch(self, request):
        if not isinstance(request, dict):
            raise ValueError("request must be an object")
        operation = request.get("operation")
        if operation == "status":
            return {"ok": True, "running": True, "latest": self.latest}
        if operation == "stop":
            self.stopped.set()
            return {"ok": True, "text": "Controller stopped; Lua behaviors remain active."}
        if operation != "call":
            raise ValueError("operation must be call, status or stop")
        name, arguments = request.get("tool"), request.get("arguments", {})
        if not isinstance(name, str) or not isinstance(arguments, dict):
            raise ValueError("call needs a tool name and an arguments object")
        async with self.lock:
            result = await self.session.call_tool(name, arguments)
        response = {"ok": not result.is_error, "text": _content_text(result)}
        if name in ("look_around", "status"):
            self.latest = response
        return response

    async def handle(self, reader, writer):
        try:
            line = await asyncio.wait_for(reader.readline(), 5)
            response = await self.dispatch(json.loads(line))
        except Exception as exc:
            response = {"ok": False, "text": str(exc)}
        try:
            writer.write((json.dumps(response) + "\n").encode())
            await writer.drain()
        finally:
            writer.close()
            await writer.wait_closed()

    async def monitor(self):
        while not self.stopped.is_set():
            try:
                await self.dispatch({"operation": "call", "tool": "look_around"})
            except Exception as exc:
                self.latest = {"ok": False, "text": str(exc)}
            try:
                await asyncio.wait_for(self.stopped.wait(), 5)
            except TimeoutError:
                pass


async def request(payload, path=SOCKET):
    reader, writer = await asyncio.open_unix_connection(str(path), limit=4 * 1024 * 1024)
    try:
        writer.write((json.dumps(payload) + "\n").encode())
        await writer.drain()
        return json.loads(await reader.readline())
    finally:
        writer.close()
        await writer.wait_closed()


async def run(cfg):
    if SOCKET.exists():
        try:
            await request({"operation": "status"})
        except (ConnectionRefusedError, FileNotFoundError):
            SOCKET.unlink()
        else:
            raise RuntimeError("Controller already running; use live call or live stop.")
    owns_socket = False
    try:
        transport, session_type = await _client_session(cfg)
        async with transport as (read, write):
            async with session_type(read, write) as session:
                await session.initialize()
                controller = Controller(session)
                loop = asyncio.get_running_loop()
                for sig in (signal.SIGINT, signal.SIGTERM):
                    loop.add_signal_handler(sig, controller.stopped.set)
                SOCKET.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
                server = await asyncio.start_unix_server(controller.handle, path=str(SOCKET), limit=1024 * 1024)
                owns_socket = True
                os.chmod(SOCKET, 0o600)
                monitor = asyncio.create_task(controller.monitor())
                print("Persistent controller ready. Use live call TOOL JSON, live status, or live stop.", flush=True)
                try:
                    await controller.stopped.wait()
                finally:
                    server.close()
                    await server.wait_closed()
                    monitor.cancel()
                    with contextlib.suppress(asyncio.CancelledError):
                        await monitor
    finally:
        if owns_socket:
            SOCKET.unlink(missing_ok=True)


async def main(cfg: Config, args: list[str]) -> int:
    if args == ["run"]:
        await run(cfg)
        return 0
    if args in (["status"], ["stop"]):
        payload = {"operation": args[0]}
    elif len(args) in (2, 3) and args[0] == "call":
        payload = {"operation": "call", "tool": args[1],
                   "arguments": json.loads(args[2]) if len(args) == 3 else {}}
    else:
        raise SystemExit("usage: live run | status | stop | call TOOL [JSON]")
    try:
        response = await request(payload)
    except (ConnectionRefusedError, FileNotFoundError):
        print("No live controller; start it with: python3 local.py live run")
        return 1
    print(json.dumps(response, indent=2) if "text" not in response else response["text"])
    return 0 if response.get("ok") else 1
