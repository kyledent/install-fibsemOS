#!/usr/bin/env python3
"""
Check a fibsemOS install: the env, the shim, the imports, the AutoScript
driver, and (optionally) that the microscope PC answers on the AutoScript port.

    python verify.py
    python verify.py --check-network
    python verify.py --env my-env --host 192.168.0.1

Runs from any prompt. Without --env it checks the activated env, or the one
named in config.json. Inside the Apptainer image it checks the image's own
Python (--this-python) and also the state folder and Qt's X11 libraries.
"""

import argparse
import json
import os
import socket
import subprocess
import sys
import sysconfig
from pathlib import Path

import _common as c

IN_IMAGE = bool(os.environ.get("FIBSEM_OS_CONTAINER"))
IMAGE_INFO = Path("/opt/fibsem-os/image.json")

# Linux only: are the libraries Qt's X11 platform plugin links against present?
QT_XCB_SNIPPET = r"""
import glob, importlib.util, os, subprocess, sys
for mod in ("PySide6", "PyQt6", "PyQt5"):
    spec = importlib.util.find_spec(mod)
    if not (spec and spec.submodule_search_locations):
        continue
    plugins = glob.glob(os.path.join(spec.submodule_search_locations[0], "**",
                                     "platforms", "libqxcb.so"), recursive=True)
    if not plugins:
        continue
    out = subprocess.run(["ldd", plugins[0]], capture_output=True, text=True).stdout
    missing = sorted({l.split()[0] for l in out.splitlines() if "not found" in l})
    print(mod + (": missing " + " ".join(missing) if missing else ""))
    sys.exit(1 if missing else 0)
print("no Qt binding")
"""

results = {"pass": 0, "fail": 0, "warn": 0}


def record(passed, label, optional=False):
    if passed:
        c.ok(label); results["pass"] += 1
    elif optional:
        c.warn(label); results["warn"] += 1
    else:
        c.err(label); results["fail"] += 1


class Target:
    """Runs Python in the env being checked: a conda env, or this interpreter."""

    def __init__(self, args):
        self.this_python = args.this_python
        self.env = args.env
        self.conda = None if self.this_python else c.require_conda()

    def python(self, argv, capture=False):
        if self.this_python:
            return subprocess.run([sys.executable] + argv, capture_output=capture,
                                  text=True)
        return c.conda_run(self.conda, self.env, ["python"] + argv, check=False,
                           capture=capture)

    def site_packages(self):
        if self.this_python:
            return Path(sysconfig.get_paths()["purelib"])
        return c.env_site_packages(self.conda, self.env)

    def can_import(self, module):
        return self.python(["-c", f"import {module}"], capture=True).returncode == 0


def check_state_folder():
    """In the image: can fibsemOS write its config and logs?"""
    state = Path(os.environ.get("FIBSEM_HOME") or Path.home() / ".fibsem")
    writable = state.is_dir() and os.access(state, os.W_OK)
    record(writable, f"state folder {state} writable")
    if not writable:
        c.info("Start the image with container/fibsem-os (Apptainer) or "
               "container/fibsem-os-docker (Docker), which bind ~/.fibsem there.")


def check_adaptive_milling(target, cfg, image):
    """The Adaptive Polishing plugin: does it load, and is its model there?"""
    if not target.can_import("adaptive_milling"):
        record(False, "Adaptive Milling not installed (install.py adds it unless "
                      "--no-adaptive-milling)", optional=True)
        return
    r = target.python(["-c", c.ADAPTIVE_MILLING_SNIPPET], capture=True)
    print((r.stdout or "").rstrip() or (r.stderr or "").rstrip())
    record(r.returncode == 0, "Adaptive Milling loads, with its milling strategy")
    am = cfg["adaptive_milling"]
    model = Path(image["am_model"]) if image.get("am_model") else \
        c.MODEL_DIR / c.model_filename(am["model_url"])
    record(model.is_file(), f"segmentation model {model}", optional=True)
    if not model.is_file():
        c.info(f"Download it from {am['model_url']}, or re-run install.py.")


def main():
    cfg = c.load_config()
    default_env = c.active_env() or cfg["env_name"]
    p = argparse.ArgumentParser(description="Check a fibsemOS install.")
    p.add_argument("--env", default=default_env, help=f"default: {default_env}")
    p.add_argument("--this-python", action="store_true", default=IN_IMAGE,
                   help="check the Python running this script instead of a conda env "
                        "(the default inside the Apptainer image)")
    p.add_argument("--host", default=cfg["mpc"]["host"])
    p.add_argument("--port", type=int, default=cfg["mpc"]["port"])
    p.add_argument("--check-network", action="store_true",
                   help="also open a TCP connection to the microscope PC")
    p.add_argument("--skip-autoscript", action="store_true",
                   help="do not require the AutoScript client (simulator-only installs)")
    args = p.parse_args()

    image = {}
    if IN_IMAGE and IMAGE_INFO.exists():
        image = json.loads(IMAGE_INFO.read_text(encoding="utf-8"))
    if image and not image.get("autoscript_client"):
        args.skip_autoscript = True  # built with --skip-autoscript: nothing to find

    target = Target(args)
    c.header("verify")
    if args.this_python:
        c.info(f"{'interpreter':<17}: {sys.executable}")
        for key, value in image.items():
            c.info(f"{key:<17}: {value}")
    else:
        c.info(f"conda/mamba : {target.conda}")
        c.info(f"env         : {args.env}")
        c.require_env(target.conda, args.env)
        record(True, f"env '{args.env}' exists")

    c.header("Shim")
    try:
        shim = target.site_packages() / "sitecustomize.py"
        record(shim.exists(), "sitecustomize.py in site-packages", optional=True)
    except Exception as e:  # noqa: BLE001 - diagnostic only
        record(False, f"could not locate site-packages ({e})", optional=True)

    if IN_IMAGE:
        c.header("State folder")
        check_state_folder()

    c.header("Imports")
    record(target.can_import("fibsem"), "import fibsem")
    record(target.can_import("fibsem.applications.autolamella"),
           "import fibsem.applications.autolamella")
    for module in c.REQUIRED_WHEELS:
        record(target.can_import(module), f"import {module}",
               optional=args.skip_autoscript)

    if sys.platform.startswith("linux"):
        c.header("Qt (X11)")
        r = target.python(["-c", QT_XCB_SNIPPET], capture=True)
        detail = (r.stdout or r.stderr).strip().splitlines()
        record(r.returncode == 0, "Qt X11 plugin libraries: "
               + (detail[-1] if detail else f"exit code {r.returncode}"))

    c.header("fibsemOS status")
    target.python(["-c", c.STATUS_SNIPPET])

    c.header("Adaptive Milling")
    check_adaptive_milling(target, cfg, image)

    if args.check_network:
        c.header("Network")
        try:
            socket.create_connection((args.host, args.port), timeout=3).close()
            reachable = True
        except OSError:
            reachable = False
        record(reachable, f"TCP {args.host}:{args.port}")
        if not reachable:
            c.info("Is the MPC on, AutoScript's server running, and the port open "
                   "in its firewall?")

    c.header("Summary")
    print(f"  passed {results['pass']}   failed {results['fail']}   warnings {results['warn']}")
    if results["fail"]:
        c.err("Verification failed.")
        sys.exit(1)
    c.ok("Verification passed.")


if __name__ == "__main__":
    main()
