"""The local command socket keeps using the same MCP session."""
import asyncio
from types import SimpleNamespace

import pytest

from factorio_mcp.controller import Controller, request


class Session:
    def __init__(self):
        self.calls = []

    async def call_tool(self, name, arguments):
        self.calls.append((name, arguments))
        return SimpleNamespace(is_error=name == "bad", content=[SimpleNamespace(text=name)])


async def test_socket_commands_share_session_and_can_stop(tmp_path):
    session = Session()
    controller = Controller(session)
    path = tmp_path / "live.sock"
    server = await asyncio.start_unix_server(controller.handle, path=str(path))
    try:
        follow = await request({"operation": "call", "tool": "follow_player", "arguments": {"distance": 2}}, path)
        shoot = await request({"operation": "call", "tool": "auto_shoot", "arguments": {"enabled": True}}, path)
        assert follow["ok"] and shoot["ok"]
        assert session.calls == [("follow_player", {"distance": 2}), ("auto_shoot", {"enabled": True})]
        bad = await request({"operation": "call", "tool": "bad"}, path)
        assert not bad["ok"]
        status = await request({"operation": "status"}, path)
        assert status["running"] and controller.session is session
        await request({"operation": "stop"}, path)
        assert controller.stopped.is_set()
    finally:
        server.close()
        await server.wait_closed()


async def test_invalid_arguments_never_reach_session():
    session = Session()
    controller = Controller(session)
    for payload in ([], {"operation": "raw_lua"}, {"operation": "call", "tool": "follow_player", "arguments": []}):
        with pytest.raises(ValueError):
            await controller.dispatch(payload)
    assert not session.calls


async def test_monitor_recovers_from_a_failed_check():
    controller = Controller(Session())
    calls = 0

    async def dispatch(payload):
        nonlocal calls
        calls += 1
        if calls == 1:
            raise ConnectionError("temporarily unavailable")
        controller.stopped.set()
        controller.latest = {"ok": True}

    controller.dispatch = dispatch
    # Interrupt the first five-second wait, then exercise the next check.
    task = asyncio.create_task(controller.monitor())
    await asyncio.sleep(0)
    assert controller.latest == {"ok": False, "text": "temporarily unavailable"}
    task.cancel()
    with pytest.raises(asyncio.CancelledError):
        await task
    await controller.monitor()
    assert controller.latest["ok"] and calls == 2


async def test_socket_is_removed_only_after_mcp_child_closes(tmp_path, monkeypatch):
    from contextlib import asynccontextmanager
    from factorio_mcp import controller as C
    from factorio_mcp.game import Config
    path = tmp_path / "live.sock"
    monkeypatch.setattr(C, "SOCKET", path)
    closed = []

    @asynccontextmanager
    async def transport():
        yield (None, None)
        assert path.exists(), "restart must wait until the child releases its binding"
        closed.append("child")

    class Session:
        def __init__(self, read, write):
            pass
        async def __aenter__(self):
            return self
        async def __aexit__(self, *args):
            closed.append("session")
        async def initialize(self):
            pass

    async def client_session(cfg):
        return transport(), Session

    class ReadyController:
        def __init__(self, session):
            self.stopped = asyncio.Event()
            self.stopped.set()
        async def monitor(self):
            pass
        async def handle(self, reader, writer):
            pass

    monkeypatch.setattr(C, "_client_session", client_session)
    monkeypatch.setattr(C, "Controller", ReadyController)
    await C.run(Config())
    assert closed == ["session", "child"]
    assert not path.exists()
