import pytest

from factorio_mcp.host_session import host_claim, local_host_identity


def test_new_host_takes_over_once_but_controller_restart_does_not(tmp_path):
    path = tmp_path / "hosts.json"
    with host_claim(path, "companion", "host-A") as takeover:
        assert not takeover
    with host_claim(path, "companion", "host-A") as takeover:
        assert not takeover
    with host_claim(path, "companion", "host-B") as takeover:
        assert takeover
    with host_claim(path, "companion", "host-B") as takeover:
        assert not takeover


def test_failed_bind_does_not_consume_host_change(tmp_path):
    path = tmp_path / "hosts.json"
    with host_claim(path, "companion", "host-A"):
        pass
    with pytest.raises(ValueError):
        with host_claim(path, "companion", "host-B") as takeover:
            assert takeover
            raise ValueError("bind failed")
    with host_claim(path, "companion", "host-B") as takeover:
        assert takeover


def test_concurrent_claim_cannot_steal(tmp_path):
    path = tmp_path / "hosts.json"
    with host_claim(path, "companion", "host-A"):
        with pytest.raises(RuntimeError, match="Another controller"):
            with host_claim(path, "companion", "host-B"):
                pytest.fail("second claim entered")


def test_unknown_or_remote_host_never_takes_over(tmp_path):
    path = tmp_path / "hosts.json"
    with host_claim(path, "companion", None) as takeover:
        assert not takeover
    assert not path.exists()
    assert local_host_identity("192.0.2.1", 27015) is None
