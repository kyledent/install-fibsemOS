"""CI check: AutoLamella starts on the simulator and keeps running.

Run from the repository root with the fibsemOS env activated:

    python tests/ci_quickstart.py [--seconds 90] [--log ui.log] [--screenshot shot.png]

Starts `launch.py --quickstart`. It passes when the app is still running after
--seconds (the window is up), the output has no Traceback, and the log says
"connected to DemoMicroscope". The same check as the container jobs, which use
GNU timeout; macOS and Windows have none, hence this script. Optionally saves
a screenshot of the desktop shortly before the end.
"""

import argparse
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

CONNECTED = "connected to DemoMicroscope"

# Run with the env's Python, the same Qt the app uses. Whole screen, primary display.
QT_GRAB = """
import sys
from PyQt5.QtWidgets import QApplication
app = QApplication([])
sys.exit(0 if app.primaryScreen().grabWindow(0).save(sys.argv[1]) else 1)
"""


def screenshot(path):
    if sys.platform == "darwin":
        cmd = ["screencapture", "-x", path]
    else:
        cmd = [sys.executable, "-c", QT_GRAB, path]
    try:
        subprocess.run(cmd, timeout=30, check=False,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except (OSError, subprocess.SubprocessError):
        pass
    print(f"screenshot: {path if Path(path).exists() else 'not taken'}")


def start(log):
    cmd = [sys.executable, "launch.py", "--quickstart"]
    if os.name == "nt":
        return subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT,
                                creationflags=subprocess.CREATE_NEW_PROCESS_GROUP)
    return subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT,
                            start_new_session=True)


def stop(proc):
    if os.name == "nt":
        subprocess.run(["taskkill", "/F", "/T", "/PID", str(proc.pid)],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        os.killpg(proc.pid, signal.SIGKILL)
    proc.wait()


def log_dirs():
    """Where fibsemOS writes its log: FIBSEM_HOME / ~/.fibsem (0.6+), or the
    installed package (0.5.x)."""
    dirs = [Path(os.environ.get("FIBSEM_HOME") or Path.home() / ".fibsem")]
    try:
        import importlib.util
        spec = importlib.util.find_spec("fibsem")
        if spec and spec.submodule_search_locations:
            dirs.append(Path(spec.submodule_search_locations[0]) / "log")
    except Exception:  # noqa: BLE001 - diagnostic only
        pass
    return dirs


def connected_in_logs():
    for d in log_dirs():
        for f in (d.rglob("*.log") if d.is_dir() else []):
            try:
                if CONNECTED in f.read_text(encoding="utf-8", errors="replace"):
                    return f
            except OSError:
                continue
    return None


def main():
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--seconds", type=int, default=90)
    p.add_argument("--log", default="ui.log")
    p.add_argument("--screenshot")
    args = p.parse_args()
    # The app's output is in the console's encoding (cp1252 on Windows), read
    # back as UTF-8 with replacements: printing it must not fail on those.
    sys.stdout.reconfigure(errors="replace")

    with open(args.log, "w", encoding="utf-8") as log:
        proc = start(log)
        t0 = time.monotonic()
        shot_time = t0 + max(args.seconds - 30, args.seconds // 2)
        deadline = t0 + args.seconds
        while time.monotonic() < deadline and proc.poll() is None:
            if args.screenshot and time.monotonic() >= shot_time:
                screenshot(args.screenshot)
                args.screenshot = None
            time.sleep(1)
        running = proc.poll() is None
        if running:
            stop(proc)

    output = Path(args.log).read_text(encoding="utf-8", errors="replace")
    print(output)
    checks = {
        f"still running after {args.seconds} s": running,
        "no Traceback": "Traceback" not in output,
        f'"{CONNECTED}" logged': CONNECTED in output or bool(connected_in_logs()),
    }
    for label, ok in checks.items():
        print(f"[{'PASS' if ok else 'FAIL'}] {label}")
    sys.exit(0 if all(checks.values()) else 1)


if __name__ == "__main__":
    main()
