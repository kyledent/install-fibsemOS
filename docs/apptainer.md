# Linux workstation: the Apptainer image

On a Linux workstation, fibsemOS can run from a single
[Apptainer](https://apptainer.org) image file. The image holds Python,
fibsemOS with AutoLamella, the Qt and OpenGL libraries the UI needs, and the
AutoScript client. The workstation needs only Apptainer: no conda, no system
Qt packages and no root. That suits managed machines such as RHEL 8, where
the system Python is too old and installing packages needs IT.

```
 Linux workstation                              Microscope PC (MPC)
 ┌──────────────────────────────────┐           ┌──────────────────────┐
 │ fibsem-os.sif                    │           │ xT                   │
 │   Python, fibsemOS, AutoLamella  │ TCP 7520  │ AutoScript server    │
 │   Qt/GL libraries                ├──────────►│                      │
 │   AutoScript client wheels       │           │                      │
 │ ~/.fibsem  (config, logs)        │           │                      │
 └──────────────────────────────────┘           └──────────────────────┘
```

The image uses the workstation's network, display and home folder directly,
so there is nothing to forward or publish.

> An image built with `--wheels` contains the AutoScript client, which is
> licensed software. Keep it on your own systems; do not push it to a public
> registry. Images built with `--skip-autoscript` contain no Thermo Fisher
> files.

## Requirements

| | |
|---|---|
| Apptainer | 1.2 or newer, or SingularityCE 4+. `apptainer --version` |
| Build space | About 5 GB free in `/tmp`, or set `APPTAINER_TMPDIR` |
| Internet | To build: Docker Hub (the Python base image), Debian and PyPI. Running needs none |
| Display | An X11 or Wayland desktop session, or X forwarding |
| Network | The workstation reaches the MPC on TCP 7520 |

Most Apptainer installs can build as an ordinary user. If yours cannot, build
on another Linux machine and copy the `.sif` file across; it runs anywhere
with Apptainer.

## 1. Get the AutoScript client wheels

The wheels live on the MPC in
`C:\Program Files\Thermo Scientific AutoScript\PythonPackages` (see
[autoscript-wheels.md](autoscript-wheels.md)). Copy that folder to the
workstation by USB stick, or fetch the wheels over the network into an empty
folder. Running `smbclient` needs an administrator account on the MPC:

```
mkdir ~/PythonPackages
cd ~/PythonPackages
smbclient '//192.168.0.1/C$' -U administrator -c 'cd "Program Files/Thermo Scientific AutoScript/PythonPackages"; prompt off; mget *.whl'
```

Replace `192.168.0.1` and `administrator` with your MPC's address and account.

## 2. Build the image

From the repository folder:

```
bash apptainer/build.sh --wheels ~/PythonPackages --mpc-host 192.168.0.1
```

This writes `apptainer/fibsem-os.sif`, about 550 MB, in 5 to 10 minutes.
`--mpc-host` sets the address the tools default to; you can always pass
`--host` instead.

| Option | Does |
|---|---|
| `--wheels DIR` | AutoScript client wheels to include |
| `--skip-autoscript` | no AutoScript: the simulator only |
| `--fibsem-version V` | a PyPI release, or `latest` (default **0.5.3**) |
| `--from-source [REF]` | fibsem-os from GitHub at a tag, branch or commit |
| `--extras ui,ml` | add the ML models (PyTorch, ~2 GB more) |
| `--constraints FILE` | pin every package, e.g. to a `pip freeze` that worked |
| `--python 3.12` | another Python (default 3.11) |
| `-o FILE`, `--force` | output file, and overwrite it |

Defaults come from `config.json`, as for the Windows scripts.

## 3. Run it

`apptainer/fibsem-os` starts the image with the state folder, display and
GPU set up. Link it into your `PATH` if you like:
`ln -s "$PWD/apptainer/fibsem-os" ~/bin/`.

| Command | Does |
|---|---|
| `apptainer/fibsem-os verify --check-network` | checks the image, the state folder, Qt's libraries, the imports and TCP 7520 |
| `apptainer/fibsem-os poll` | reads ~60 properties from the microscope without changing anything |
| `apptainer/fibsem-os` | starts AutoLamella |
| `apptainer/fibsem-os fibsem` | starts the fibsemOS UI |
| `apptainer/fibsem-os compat` | reports whether the AutoScript client needs the collections shim |
| `apptainer/fibsem-os launch --list` | lists every fibsemOS command in the image |
| `apptainer/fibsem-os shell` | opens a shell inside the image |

In fibsemOS, connect with manufacturer **Thermo**, your MPC's address and
port **7520**.

### Where files go

The image itself is read-only. fibsemOS's config, logs and AutoLamella
experiments go to **`~/.fibsem`** on the workstation, which is mounted in the
image at `/fibsem-state`. That is the folder fibsemOS 0.6+ uses natively.
Set `FIBSEM_OS_STATE=/somewhere/else` to use a different folder. Rebuilding
or replacing the image keeps it.

fibsemOS 0.5.x normally writes these files inside its own package folder.
The image replaces those folders with links into `/fibsem-state`, and on
start copies the config files that fibsemOS ships there, never overwriting
yours.

Inside the image you can see your home folder, `/tmp` and the current
folder. To save data elsewhere, for example a data disk:

```
export FIBSEM_OS_APPTAINER_ARGS="--bind /data"
apptainer/fibsem-os
```

### Display and GPU

The UI uses X11, which on a Wayland desktop means XWayland. The wrapper
shares your session's runtime folder (`/run/user/<uid>`), which holds the
D-Bus session and often the X authority file, and any X authority file kept
elsewhere.

OpenGL runs on the GPU when it can. With Intel or AMD graphics, the image's
Mesa drivers use it through `/dev/dri`. On a machine with NVIDIA drivers
(`nvidia-smi` present) the wrapper adds `--nv`, which brings in the host's
NVIDIA OpenGL libraries. `FIBSEM_OS_GPU=off` or `=nvidia` overrides that
choice. `LIBGL_ALWAYS_SOFTWARE=1` forces software rendering (llvmpipe).

### Without the wrapper

Plain Apptainer works too, provided you bind the state folder:

```
mkdir -p ~/.fibsem
apptainer run --bind ~/.fibsem:/fibsem-state --env FIBSEM_HOME=/fibsem-state apptainer/fibsem-os.sif
```

`run` accepts the same commands as the wrapper (`verify`, `poll`, `compat`,
`launch`, `fibsem`), and `apptainer exec ... fibsem-verify` and so on also
work.

## Updating

Rebuild with the new options, e.g. `--fibsem-version 0.6.0` or new wheels
after an AutoScript upgrade, then add `--force` or choose a new `-o` file. Keep
the previous `.sif` until the new one has passed `verify` and `poll`.

## Troubleshooting

**`/fibsem-state is not writable`.** The image was started without the state
folder. Use `apptainer/fibsem-os`, or add
`--bind ~/.fibsem:/fibsem-state` yourself.

**`could not connect to display` / `xcb` plugin errors.** No display is
available. Run from a desktop session, or use `ssh -X`. `verify` lists any
library Qt's X11 plugin cannot find.

**OpenGL errors, a black canvas, or a crash when napari opens.** Try software
rendering: `LIBGL_ALWAYS_SOFTWARE=1 apptainer/fibsem-os`. Over `ssh -X` this
is usually needed.

**Build fails with `fakeroot` or `user namespace` errors.** Your Apptainer
install does not allow unprivileged builds. Ask IT to enable them (an
`/etc/subuid` entry for you), build with `sudo`, or build on another machine
and copy the `.sif` file.

**Build fails pulling `python:3.11-slim-bookworm`.** No access to Docker
Hub, or its rate limit was hit. Retry later, or log in with
`apptainer registry login docker://docker.io`.

**Version gate, collections error, detector SKIPs.** These are the same as on
Windows; see [troubleshooting.md](troubleshooting.md).
