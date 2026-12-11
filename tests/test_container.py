"""The Python parts of the container images: build-time spec, run-time state hook."""

import sys
from pathlib import Path

import pytest

import _common as c

CONTAINER_DIR = Path(__file__).resolve().parents[1] / "container"
sys.path.insert(0, str(CONTAINER_DIR))

import fibsem_os_state  # noqa: E402
import image_setup  # noqa: E402


# ---- image_setup.fibsem_spec -----------------------------------------------------
@pytest.fixture
def cfg():
    return c.load_config(Path("/nonexistent/config.json"))


def test_spec_defaults_to_config(cfg):
    assert image_setup.fibsem_spec({}, cfg) == "fibsem[ui]==0.5.3"


def test_spec_version_and_extras(cfg):
    opts = {"fibsem_version": "0.6.0rc1", "extras": "ui,ml"}
    assert image_setup.fibsem_spec(opts, cfg) == "fibsem[ui,ml]==0.6.0rc1"


def test_spec_latest_is_unpinned(cfg):
    assert image_setup.fibsem_spec({"fibsem_version": "latest"}, cfg) == "fibsem[ui]"


def test_spec_from_source_ref(cfg):
    spec = image_setup.fibsem_spec({"from_source": "v0.6.0rc1"}, cfg)
    assert spec == ("fibsem[ui] @ "
                    "https://github.com/fibsem-os/fibsem-os/archive/v0.6.0rc1.tar.gz")


def test_spec_from_source_default_ref(cfg):
    spec = image_setup.fibsem_spec({"from_source": True}, cfg)
    assert spec.endswith("/fibsem-os/archive/main.tar.gz")


def test_spec_from_source_needs_github(cfg):
    cfg["source_repo"] = "https://gitlab.example.org/x/fibsem.git"
    with pytest.raises(SystemExit):
        image_setup.fibsem_spec({"from_source": True}, cfg)


# ---- fibsem_os_state.at_startup --------------------------------------------------
@pytest.fixture
def state(tmp_path, monkeypatch):
    seed = tmp_path / "seed"
    (seed / "config" / "fm").mkdir(parents=True)
    (seed / "config" / "microscope-configuration.yaml").write_text("shipped")
    (seed / "config" / "fm" / "channels.yaml").write_text("shipped")
    target = tmp_path / "state"
    target.mkdir()
    monkeypatch.setattr(fibsem_os_state, "SEED_DIR", seed)
    monkeypatch.setattr(fibsem_os_state, "STATE_DIR", target)
    return target


def test_startup_seeds_config_and_log_folders(state):
    fibsem_os_state.at_startup()
    assert (state / "config" / "microscope-configuration.yaml").read_text() == "shipped"
    assert (state / "config" / "fm" / "channels.yaml").exists()
    assert (state / "log").is_dir()
    assert (state / "autolamella" / "log").is_dir()


def test_startup_never_overwrites_user_files(state):
    (state / "config").mkdir()
    (state / "config" / "microscope-configuration.yaml").write_text("mine")
    fibsem_os_state.at_startup()
    assert (state / "config" / "microscope-configuration.yaml").read_text() == "mine"


def test_startup_without_state_folder_only_warns(tmp_path, monkeypatch, capsys):
    monkeypatch.setattr(fibsem_os_state, "STATE_DIR", tmp_path / "not-bound")
    monkeypatch.delenv("FIBSEM_OS_QUIET_STATE", raising=False)
    fibsem_os_state.at_startup()
    assert "/fibsem-state" in capsys.readouterr().err


# ---- image_setup.adaptive_milling_options ----------------------------------------
def test_adaptive_milling_on_by_default(cfg):
    assert image_setup.adaptive_milling_options({}, cfg) == (True, "0.4.2", "cpu", True)


def test_adaptive_milling_build_options(cfg):
    opts = {"adaptive_milling": False, "adaptive_milling_version": "latest",
            "torch_backend": "cu126", "skip_model": True}
    assert image_setup.adaptive_milling_options(opts, cfg) == (False, "latest", "cu126", False)
