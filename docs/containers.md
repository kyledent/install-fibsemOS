# Container images: Apptainer and Docker

fibsemOS, with AutoLamella, can run from a container image instead of a
conda env. The image holds Python, fibsemOS, the Qt and OpenGL libraries the
UI needs and, if you build it with them, the AutoScript client wheels. The
computer running it needs only Apptainer or Docker: no conda, no system Qt
packages.

One recipe builds both kinds of image. `container/setup.sh` and
`container/image_setup.py` do all the work; `fibsem-os.def` (Apptainer) and
`Dockerfile` (Docker) only run them.

```
 Workstation or support PC                      Microscope PC (MPC)
 ┌──────────────────────────────────┐           ┌──────────────────────┐
 │ fibsemOS image                   │           │ xT                   │
 │   Python, fibsemOS, AutoLamella  │ TCP 7520  │ AutoScript server    │
 │   Qt/GL libraries                ├──────────►│                      │
 │   AutoScript client wheels       │           │                      │
 │ ~/.fibsem  (config, logs)        │           │                      │
 └──────────────────────────────────┘           └──────────────────────┘
```

> An image built with `--wheels` contains the AutoScript client, which is
> licensed software. Keep it on your own systems; never push it to a public
> registry. Images built with `--skip-autoscript` contain no Thermo Fisher
> files and run the built-in simulator.

## Which one

| Computer | Use | Tested |
|---|---|---|
| Linux workstation, e.g. RHEL 8 | **Apptainer** (`container/fibsem-os`) | Rocky Linux 8.10 (EPEL Apptainer 1.6), Ubuntu 22.04, and in CI |
| Linux with Docker | Docker (`container/fibsem-os-docker`) | Ubuntu 22.04 |
| Windows 11 | The [native install](../README.md) is simplest. For a container, Apptainer inside WSL2 | Apptainer in WSL2 Ubuntu 24.04: AutoLamella opened through WSLg |
| Windows 11 with Docker | Docker Engine in WSL2 (`container/fibsem-os-docker`), or Docker Desktop (`container\fibsem-os-docker.cmd`) | Not yet |

On Windows 11, any container route needs WSL2. Turning WSL2 on needs
administrator rights once, and managed PCs sometimes block it. Docker Desktop
needs a paid subscription in organisations with more than 250 employees or
$10M revenue. Docker Engine inside WSL, Podman and Apptainer are free. Check
with your IT before choosing a container route; the native install has none of
these constraints.

## Requirements

| | |
|---|---|
| Engine | Apptainer 1.2+ (or SingularityCE 4+), or Docker 23+ |
| smbclient | Only to copy the wheels from the MPC over the network (`--wheels-from-mpc`) |
| Build space | About 5 GB free in `/tmp` (or `APPTAINER_TMPDIR`), or in Docker's storage |
| Internet | To build: Docker Hub (the Python base image), Debian and PyPI. Running needs none |
| Display | An X11 or Wayland desktop, X forwarding, or WSLg on Windows 11 |
| Network | The computer reaches the MPC on TCP 7520 |

### RHEL 8 (or Rocky, Alma) workstation

Apptainer comes from EPEL, and smbclient from the `samba-client` package.
Someone with `sudo` installs them once:

```
sudo dnf install epel-release
sudo dnf install apptainer samba-client git
```

On RHEL itself, EPEL is
`sudo dnf install https://dl.fedoraproject.org/pub/epel/epel-release-latest-8.noarch.rpm`.

After that, building and running need no root. Your account does not need an
`/etc/subuid` entry: without one, Apptainer builds in a root-mapped namespace
with `fakeroot`, which the `apptainer` package installs. The host's own Python
(3.6 on RHEL 8) is not used.

## 1. Get the AutoScript client wheels

Skip this for a simulator-only image (`--skip-autoscript`).

The wheels live on the MPC in
`C:\Program Files\Thermo Scientific AutoScript\PythonPackages` (see
[autoscript-wheels.md](autoscript-wheels.md)). There are two ways to get them:

- **Over the network, while building.** `build.sh --wheels-from-mpc` copies
  them from the MPC's `C$` share with smbclient into the build folder, and
  deletes them when the build ends. This needs an administrator account on the
  MPC (see [share-access.md](share-access.md)) and SMB (TCP 445) open between
  the two computers.
- **From a copy.** Copy the folder by USB stick, then build with
  `--wheels DIR`.

smbclient asks for the MPC account's password. To build without a prompt,
keep the credentials in a file only you can read, for example
`~/.mpc-credentials` with `chmod 600`:

```
username = Administrator
password = ...
```

and add `--smb-auth ~/.mpc-credentials`. For a domain account, add a line
`domain = DOMAIN`, or give `--mpc-user 'DOMAIN\name'`.

`container/fetch-wheels.sh` does the copy on its own, to check access or to
keep a copy:

```
bash container/fetch-wheels.sh --host 192.168.0.1 --list
bash container/fetch-wheels.sh --host 192.168.0.1 ~/PythonPackages
```

## 2. Build the image

From the repository folder, in a Linux or WSL terminal:

| Command | Builds |
|---|---|
| `bash container/build.sh --wheels-from-mpc 192.168.0.1` | `container/fibsem-os.sif` (Apptainer), copying the wheels from the MPC |
| `bash container/build.sh --wheels ~/PythonPackages --mpc-host 192.168.0.1` | `container/fibsem-os.sif` (Apptainer), from a copy of the wheels |
| `bash container/build.sh --engine docker --wheels ~/PythonPackages --mpc-host 192.168.0.1` | the Docker image `fibsem-os:latest` |
| `bash container/build.sh --skip-autoscript` | a simulator-only image |

A build takes 5 to 10 minutes. The `.sif` file is about 900 MB (550 MB with
`--no-adaptive-milling`); the Docker image is about 2.6 GB unpacked (1.6 GB
without the plugin, whose PyTorch and model add about 1 GB). `--mpc-host`
sets the address the tools default to (with `--wheels-from-mpc`, that MPC);
you can always pass `--host` instead.

| Option | Does |
|---|---|
| `--wheels DIR` | AutoScript client wheels to include |
| `--wheels-from-mpc [HOST]` | copy them from the MPC with smbclient instead |
| `--mpc-user USER` | the MPC administrator account (default `Administrator`) |
| `--smb-auth FILE` | smbclient credentials file, instead of a password prompt |
| `--skip-autoscript` | no AutoScript: the simulator only |
| `--engine docker` | build a Docker image instead of an Apptainer one |
| `--fibsem-version V` | a PyPI release, or `latest` (default **0.5.3**) |
| `--from-source [REF]` | fibsem-os from GitHub at a tag, branch or commit |
| `--extras ui,ml` | add fibsemOS's own ML models (~2 GB more) |
| `--no-adaptive-milling` | leave out the [Adaptive Milling](adaptive-milling.md) plugin, its PyTorch and model |
| `--torch-backend B` | the plugin's PyTorch: `cpu` (default), `cu126`, `cu128` |
| `--skip-model` | leave out the plugin's segmentation model (171 MB) |
| `--constraints FILE` | pin every package, e.g. to a `pip freeze` that worked |
| `--python 3.12` | another Python (default 3.11) |
| `-o FILE` | Apptainer: the `.sif` to write. Docker: also save the image to this `.tar` |
| `-t NAME` | Docker: the image name (default `fibsem-os:latest`) |
| `--force` | Apptainer: overwrite an existing `.sif` |
| `--work-dir DIR` | where the build's big temporary files go (see below) |

Defaults come from `config.json`, as for the Windows scripts.

**Build space.** A build needs about 5 GB of temporary space, and Apptainer
keeps a download cache (a few hundred MB) for the next build. If
`/scratch/$USER` exists, build.sh puts both under `/scratch/$USER/fibsem-os`
(`tmp/`, `cache/`); otherwise they go to `/tmp` and `~/.apptainer`. To use
another folder, give `--work-dir DIR` or set `FIBSEM_OS_WORK_DIR` (for
example in `~/.bashrc`). `APPTAINER_TMPDIR` and `APPTAINER_CACHEDIR`, if you
set them, still win. The finished `.sif` goes where `-o` says (by default
`container/fibsem-os.sif`). The launcher uses the same folder if Apptainer
ever has to unpack the image to run it.

Most Apptainer installs can build as an ordinary user. In WSL2 such a build
fails with `failed to mount binfmt_misc filesystem`; build as root there
(`wsl -u root`) and `chown` the `.sif` to yourself afterwards.

### Taking a Docker image to another PC

Build on one computer, save the image to a file, and load it on the other.
Copy it only to computers covered by your AutoScript licence:

```
bash container/build.sh --engine docker --wheels ~/PythonPackages -o fibsem-os.tar
docker load -i fibsem-os.tar
```

The second command runs on the other PC, from PowerShell on Windows.

## 3. Run it

Each engine has a launcher that connects the state folder, the display and
the GPU:

| Engine | Launcher |
|---|---|
| Apptainer (Linux, WSL) | `container/fibsem-os` |
| Docker on Linux, or in a WSL terminal | `container/fibsem-os-docker` |
| Docker Desktop, from PowerShell, cmd or a double-click | `container\fibsem-os-docker.cmd` |

All three take the same commands. With the Apptainer one:

| Command | Does |
|---|---|
| `container/fibsem-os verify --check-network` | checks the image, the state folder, Qt's libraries, the imports and TCP 7520 |
| `container/fibsem-os poll` | reads ~60 properties from the microscope without changing anything |
| `container/fibsem-os` | starts AutoLamella |
| `container/fibsem-os --quickstart` | starts AutoLamella and connects straight away |
| `container/fibsem-os fibsem` | starts the fibsemOS UI |
| `container/fibsem-os compat` | reports whether the AutoScript client needs the collections shim |
| `container/fibsem-os launch --list` | lists every fibsemOS command in the image |
| `container/fibsem-os shell` | opens a shell inside the image |

In fibsemOS, connect with manufacturer **Thermo**, your MPC's address and
port **7520**.

`--quickstart` connects with fibsemOS's default configuration, which as
shipped is the **Demo** simulator, so a simulator-only image opens ready to
use. `--quickload` also reopens the most recent experiment. Once you have
made a Thermo configuration your default, `--quickstart` connects to the
microscope instead.

`verify` in an image built with `--skip-autoscript` reports the AutoScript
imports as warnings, not failures.

### Where files go

fibsemOS's config, logs and AutoLamella experiments go to **`~/.fibsem`**
(`%USERPROFILE%\.fibsem` with Docker Desktop), mounted in the image at
`/fibsem-state`. That is the folder fibsemOS 0.6+ uses natively. Set
`FIBSEM_OS_STATE` to use a different folder. Rebuilding or replacing the
image keeps it. With Docker, the settings of napari and Qt are kept there
too, under `home/`.

fibsemOS 0.5.x normally writes these files inside its own package folder.
The image replaces those folders with links into `/fibsem-state`, and on
start copies the config files that fibsemOS ships there, never overwriting
yours.

Inside an Apptainer image you can see your home folder, `/tmp` and the
current folder; a Docker container sees only the state folder. To save data
elsewhere, for example a data disk:

| Engine | Setting |
|---|---|
| Apptainer | `export FIBSEM_OS_APPTAINER_ARGS="--bind /data"` |
| Docker | `export FIBSEM_OS_DOCKER_ARGS="-v /data:/data"` |

### Display and GPU

The UI uses X11, which means XWayland on a Wayland desktop and WSLg on
Windows 11.

- **Apptainer on Linux.** The launcher shares your session's runtime folder
  (`/run/user/<uid>`), which holds the D-Bus session and often the X authority
  file, and any X authority file kept elsewhere. With Intel or AMD graphics,
  Mesa uses the GPU through `/dev/dri`. With NVIDIA drivers (`nvidia-smi`
  present) the launcher adds `--nv`. `FIBSEM_OS_GPU=off` or `=nvidia`
  overrides the choice.
- **Docker on Linux.** The container runs as you, on the host network, with
  the X socket, your X authority file and `/dev/dri`. For NVIDIA, set
  `FIBSEM_OS_GPU=nvidia`, which needs the NVIDIA Container Toolkit.
- **Apptainer in WSL2.** WSLg's display settings are already set in the WSL
  terminal, so the launcher works unchanged.
- **Docker in WSL2.** The launcher mounts WSLg into the container. With Docker
  Engine in the distro, it also passes the GPU through `/dev/dxg`, where Mesa's
  d3d12 driver uses the Windows GPU driver.
- **Docker Desktop.** The launchers use Docker Desktop's own view of WSLg.
  Rendering is in software unless you set `FIBSEM_OS_GPU=wsl`.

Wherever rendering fails, `LIBGL_ALWAYS_SOFTWARE=1` forces software OpenGL
(llvmpipe), which is enough for AutoLamella.

### Without a launcher

Bind the state folder yourself:

```
mkdir -p ~/.fibsem/home
apptainer run --bind ~/.fibsem:/fibsem-state --env FIBSEM_HOME=/fibsem-state container/fibsem-os.sif
docker run --rm -it --user "$(id -u):$(id -g)" -e HOME=/fibsem-state/home -v ~/.fibsem:/fibsem-state fibsem-os:latest verify
```

Both take the same commands as the launchers (`verify`, `poll`, `compat`,
`launch`, `shell`, or AutoLamella's own options). A Docker container without
a display can still run `verify` and `poll`.

## Updating

Rebuild with the new options, e.g. `--fibsem-version 0.6.0` or new wheels
after an AutoScript upgrade. Keep the previous image until the new one has
passed `verify` and `poll`: write a new `.sif` with `-o`, or tag the Docker
image with `-t fibsem-os:new` and run it with `FIBSEM_OS_IMAGE=fibsem-os:new`.

## Troubleshooting

**`/fibsem-state is not writable`.** The image was started without the state
folder. Use a launcher, or bind a host folder to `/fibsem-state` yourself.

**`could not connect to display` / `xcb` plugin errors.** No display is
available. Run from a desktop session, use `ssh -X`, or on Windows check that
WSLg works (`wsl --update`). `verify` lists any library Qt's X11 plugin cannot
find.

**OpenGL errors, a black canvas, or a crash when napari opens.** Try software
rendering: `LIBGL_ALWAYS_SOFTWARE=1 container/fibsem-os`. Over `ssh -X` this is
usually needed.

**`--wheels-from-mpc` fails.** The message says why: wrong password, an
account that is not an administrator on the MPC, no `C$` share, or SMB
(TCP 445) blocked. [share-access.md](share-access.md) covers each, including
asking for a read-only share of just the wheel folder; set it as
`wheel_share_template` in `config.json` and build.sh uses it. Otherwise copy
the folder by USB stick and use `--wheels`.

**Build fails at `Creating SIF file` with `proot error: ... no execution
permission`.** Without `fakeroot` or an `/etc/subuid` entry, Apptainer builds
through proot, which runs a helper from `/tmp`; some workstations mount
`/tmp` `noexec`. build.sh uses the work folder (above) or another folder
that allows it; to choose one yourself, `export PROOT_TMP_DIR=DIR` (create
it first) and build again with `--force`.

**Apptainer build fails with `fakeroot`, `user namespace` or `binfmt_misc`
errors.** Your Apptainer install does not allow unprivileged builds. Ask IT to
enable them (an `/etc/subuid` entry for you), build with `sudo` (`wsl -u root`
in WSL2), or build on another machine and copy the `.sif` file.

**Build fails pulling `python:3.11-slim-bookworm`.** No access to Docker Hub,
or its rate limit was hit. Retry later, or log in (`docker login`, or
`apptainer registry login docker://docker.io`).

**Version gate, collections error, detector SKIPs.** These are the same as on
Windows; see [troubleshooting.md](troubleshooting.md).
