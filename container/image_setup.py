#!/usr/bin/env python3
"""
Install fibsemOS into the image. Run by fibsem-os.def's %post, in
/opt/fibsem-os, with what build.sh staged there:

    build.json        the build.sh options (null = take config.json's)
    tools/            this repository's scripts, plus config.json if you have one
    shim/             the collections shim
    wheels/           AutoScript client wheels (may be empty)
    constraints.txt   optional pip constraints

Not meant to be run on a workstation.
"""

import json
import shutil
import subprocess
import sys
import sysconfig
from datetime import datetime, timezone
from importlib import util
from pathlib import Path

HERE = Path.cwd()
sys.path.insert(0, str(HERE / "tools"))
import _common as c  # noqa: E402

STATE_DIR = Path("/fibsem-state")
MODEL_DIR = HERE / "models"
SEED_DIR = HERE / "state-seed"
# fibsemOS 0.5.x folders it writes into, relative to the fibsem package, and
# where each lives under the state folder. 0.6+ writes to FIBSEM_HOME instead.
RELOCATE = (
    ("config", "config", True),                       # (package path, state path, seed it)
    ("log", "log", False),
    ("applications/autolamella/log", "autolamella/log", False),
)


def pip(*args):
    subprocess.run([sys.executable, "-m", "pip", "install", "--no-cache-dir", *args],
                   check=True)


def fibsem_spec(opts, cfg):
    extras = opts.get("extras") or cfg["fibsem_extras"]
    ref = opts.get("from_source")
    if ref is True:
        ref = cfg["source_ref"]
    if ref:
        repo = cfg["source_repo"]
        if not repo.startswith("https://github.com/"):
            sys.exit(f"--from-source in the image needs a GitHub repository, not {repo}")
        archive = repo.removesuffix(".git") + f"/archive/{ref}.tar.gz"
        return f"fibsem[{extras}] @ {archive}"
    version = opts.get("fibsem_version") or cfg["fibsem_version"]
    if version.lower() == "latest":
        return f"fibsem[{extras}]"
    return f"fibsem[{extras}]=={version}"


def install_fibsem(opts, cfg):
    spec = fibsem_spec(opts, cfg)
    c.header(f"pip install {spec}")
    constraints = HERE / "constraints.txt"
    if constraints.exists() and constraints.stat().st_size:
        pip("-c", str(constraints), spec)
    else:
        pip(spec)


def adaptive_milling_options(opts, cfg):
    """(install it, version, torch backend, download the model)."""
    am = cfg["adaptive_milling"]
    install = opts.get("adaptive_milling")
    install = am["install"] if install is None else install
    return (bool(install), opts.get("adaptive_milling_version") or am["version"],
            opts.get("torch_backend") or am["torch_backend"],
            not opts.get("skip_model"))


def install_adaptive_milling(opts, cfg):
    """PyTorch, the Adaptive Milling plugin and its segmentation model.
    Returns the model's path, or None."""
    install, version, backend, model = adaptive_milling_options(opts, cfg)
    if not install:
        c.warn("Building without Adaptive Milling (--no-adaptive-milling).")
        return None
    spec = c.adaptive_milling_spec(version)
    c.header(f"pip install {spec} (PyTorch: {backend})")
    constraints = HERE / "constraints.txt"
    pin = ["-c", str(constraints)] if constraints.exists() and constraints.stat().st_size else []
    index = c.torch_index(backend)
    pip(*pin, *c.torch_requirements(), *(["--index-url", index] if index else []))
    pip(*pin, spec)
    if not model:
        c.warn("Model not included (--skip-model).")
        return None
    am = cfg["adaptive_milling"]
    path = c.download_model(am["model_url"], am["model_md5"], MODEL_DIR)
    if path is None:
        sys.exit("Could not download the Adaptive Milling model; see above, "
                 "or build with --skip-model.")
    path.chmod(0o644)
    return path


def install_shim():
    target = Path(sysconfig.get_paths()["purelib"]) / "sitecustomize.py"
    shutil.copy2(HERE / "shim" / "sitecustomize.py", target)
    c.ok(f"collections shim -> {target}")


def install_autoscript(opts):
    wheel_dir = HERE / "wheels"
    if opts.get("skip_autoscript"):
        c.warn("Building without the AutoScript client (--skip-autoscript).")
        return
    wheels, missing = c.collect_wheels(wheel_dir, opts.get("optional_wheels", True))
    if missing:
        sys.exit(f"Required AutoScript wheel(s) missing: {', '.join(missing)}")
    c.header("AutoScript client")
    for wheel in wheels:
        c.info(wheel.name)
    pip(*c.WHEEL_RUNTIME_DEPS)  # imported by the client, not declared by its wheels
    pip("--no-deps", *[str(w) for w in wheels])


def relocate_state():
    """Point fibsemOS 0.5.x's writable package folders at /fibsem-state."""
    # Writable by anyone, so a container started without a state folder bound
    # (and as any user) still runs; what it writes is then lost with it.
    STATE_DIR.mkdir(exist_ok=True)
    STATE_DIR.chmod(0o1777)
    if util.find_spec("fibsem.paths"):
        c.info("This fibsemOS keeps its state in FIBSEM_HOME; nothing to redirect.")
        return False
    package = Path(util.find_spec("fibsem").submodule_search_locations[0])
    for rel, state_rel, seed in RELOCATE:
        src = package / rel
        if src.is_symlink():
            continue
        if src.exists():
            if seed:
                dest = SEED_DIR / state_rel
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.move(str(src), str(dest))
            else:
                shutil.rmtree(src)
        src.parent.mkdir(parents=True, exist_ok=True)
        src.symlink_to(STATE_DIR / state_rel, target_is_directory=True)
        c.ok(f"{rel} -> {STATE_DIR / state_rel}")
    # Runtime hook: copies the shipped config into the state folder when
    # missing (fibsem_os_state.py). A .pth "import" line runs at start-up.
    purelib = Path(sysconfig.get_paths()["purelib"])
    shutil.copy2(HERE / "tools" / "fibsem_os_state.py", purelib / "fibsem_os_state.py")
    (purelib / "fibsem_os_state.pth").write_text(
        "import fibsem_os_state; fibsem_os_state.at_startup()\n", encoding="utf-8")
    return True


def installed_version(dist):
    from importlib.metadata import PackageNotFoundError, version
    try:
        return version(dist)
    except PackageNotFoundError:
        return None


def main():
    opts = json.loads((HERE / "build.json").read_text(encoding="utf-8"))
    config_file = HERE / "tools" / "config.json"
    if opts.get("mpc_host"):
        c.save_host(opts["mpc_host"], config_file)
    cfg = c.load_config(config_file)

    install_fibsem(opts, cfg)
    model = install_adaptive_milling(opts, cfg)
    install_shim()
    install_autoscript(opts)
    shutil.rmtree(HERE / "wheels", ignore_errors=True)

    c.header("fibsemOS status")
    status = subprocess.run([sys.executable, "-c", c.STATUS_SNIPPET])
    if status.returncode:
        sys.exit("fibsemOS does not import; see above.")
    if adaptive_milling_options(opts, cfg)[0]:
        c.header("Adaptive Milling status")
        if subprocess.run([sys.executable, "-c", c.ADAPTIVE_MILLING_SNIPPET]).returncode:
            sys.exit("Adaptive Milling does not load; see above.")
    if not opts.get("skip_autoscript"):
        client = subprocess.run([sys.executable, "-c",
                                 "import autoscript_sdb_microscope_client"])
        if client.returncode:
            sys.exit("The AutoScript client was installed but does not import; see above.")

    c.header("State folder")
    relocated = relocate_state()

    info = {
        "built": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "python": sys.version.split()[0],
        "fibsem": installed_version("fibsem"),
        "fibsem_spec": fibsem_spec(opts, cfg),
        "autoscript_client": installed_version("autoscript_sdb_microscope_client"),
        "adaptive_milling": installed_version("adaptive-milling"),
        "torch": installed_version("torch"),
        "am_model": str(model) if model else None,
        "mpc_host": cfg["mpc"]["host"],
        "state_redirected": relocated,
    }
    (HERE / "image.json").write_text(json.dumps(info, indent=2) + "\n", encoding="utf-8")
    c.header("Image")
    for key, value in info.items():
        print(f"  {key:<18}{value}")


if __name__ == "__main__":
    main()
