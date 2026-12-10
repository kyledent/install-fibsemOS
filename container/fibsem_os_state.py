"""Start-up hook for fibsemOS 0.5.x in the Apptainer image.

fibsemOS 0.5.x reads and writes its config, logs and experiments inside its
own package folder. The image is read-only, so image_setup.py replaced those
folders with links into /fibsem-state, which the launchers (container/fibsem-os
for Apptainer, container/fibsem-os-docker for Docker) bind to a folder on the
host (~/.fibsem by default).

At each Python start-up this copies the config files fibsemOS ships into
/fibsem-state/config when they are not there yet (never overwriting yours)
and creates the log folders. It never raises: a problem here must not stop
Python starting.
"""

import os
import shutil
import sys
from pathlib import Path

STATE_DIR = Path("/fibsem-state")
SEED_DIR = Path("/opt/fibsem-os/state-seed")
FOLDERS = ("config", "log", "autolamella/log")

_HINT = ("fibsemOS: /fibsem-state is not writable, so fibsemOS cannot save its "
         "config or logs. Start the image with container/fibsem-os (Apptainer) or "
         "container/fibsem-os-docker (Docker), or bind a host folder to "
         "/fibsem-state yourself.")


def _seed():
    for folder in FOLDERS:
        (STATE_DIR / folder).mkdir(parents=True, exist_ok=True)
    for src in SEED_DIR.rglob("*"):
        dest = STATE_DIR / src.relative_to(SEED_DIR)
        if src.is_dir():
            dest.mkdir(parents=True, exist_ok=True)
        elif not dest.exists():
            shutil.copy2(src, dest)


def at_startup():
    try:
        if not STATE_DIR.is_dir() or not os.access(STATE_DIR, os.W_OK):
            if not os.environ.get("FIBSEM_OS_QUIET_STATE"):
                print(_HINT, file=sys.stderr)
            return
        _seed()
    except Exception as e:  # noqa: BLE001 - must never break start-up
        print(f"fibsemOS: could not prepare /fibsem-state: {e}", file=sys.stderr)
