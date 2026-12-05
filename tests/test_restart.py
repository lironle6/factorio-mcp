import pytest

from factorio_mcp import restart as R
from factorio_mcp.game import Config


def test_disable_cloud_preserves_other_settings(tmp_path):
    config = tmp_path / "config.ini"
    config.write_text("[other]\n; enable-blueprint-storage-cloud-sync=true\nother-setting=true\n")
    R.disable_blueprint_cloud_sync(config)
    assert config.read_text() == "[other]\nenable-blueprint-storage-cloud-sync=false\nother-setting=true\n"


async def test_failed_save_never_closes_game_or_stops_controller(monkeypatch):
    monkeypatch.setattr(R, "game_window", lambda: ("0x123", 123))
    async def fail(cfg):
        raise RuntimeError("save not confirmed")
    async def forbidden(*args, **kwargs):
        pytest.fail("must not stop controller after save failure")
    monkeypatch.setattr(R, "save_game", fail)
    monkeypatch.setattr(R, "request", forbidden)
    with pytest.raises(RuntimeError, match="save not confirmed"):
        await R.restart(Config(), disable_cloud=True)
