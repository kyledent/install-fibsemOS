# fibsemOS on macOS (simulator only)

fibsemOS ships a simulated microscope (manufacturer `Demo`), and its default
configuration uses it. On a Mac you can run fibsemOS and AutoLamella against
that simulator to learn the software, try a protocol or develop code, with no
microscope and no AutoScript.

Driving a real instrument from a Mac is not covered here. This repository's
AutoScript steps (copying the client from the microscope PC's share, the
collections shim) are written and tested for a Windows support PC only.

This page has the Mac-specific details. For what to do once it is running,
see [training.md](training.md).

Both Apple Silicon and Intel Macs work. Every dependency has a native wheel
for both, so nothing is compiled and nothing runs under Rosetta.

## Install

1. Install Miniforge, if you have no conda or mamba yet:

   ```
   curl -L -O "https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-$(uname)-$(uname -m).sh"
   bash Miniforge3-$(uname)-$(uname -m).sh
   ```

   Accept the defaults, then open a new terminal.

2. From a copy of this repository:

   ```
   python install.py --skip-autoscript --yes
   python verify.py --skip-autoscript
   ```

   This creates the conda env `fibsem-os` with fibsemOS 0.5.3 and its UI. For
   the current release, add `--fibsem-version 0.6.0`. Its UI no longer needs
   napari, so it installs about half as many packages.

   Without this repository, the same thing by hand:

   ```
   mamba create -n fibsem-os -c conda-forge python=3.11 pip -y
   mamba activate fibsem-os
   pip install "fibsem[ui]==0.5.3"
   ```

## Start AutoLamella on the simulator

```
mamba activate fibsem-os
fibsem-autolamella-ui --quickstart
```

`--quickstart` connects to the simulator as the window opens. The log line
`Microscope client connected to DemoMicroscope` confirms it. Other apps:
`python launch.py --list`.

## Where files go

- fibsemOS 0.6 and later: configuration, logs and experiments in `~/.fibsem`
  (or `$FIBSEM_HOME`).
- fibsemOS 0.5.x: inside the installed package, in the env's
  `lib/python3.11/site-packages/fibsem/`. That works in a user-owned env.
  Remove the env and they go with it.

## Docker

There is no reason to use the Docker image on a Mac: the native install is
simpler and renders through the Mac's own OpenGL. `container/fibsem-os-docker`
stops on macOS for this reason.

## Uninstall

```
mamba env remove -n fibsem-os
rm -rf ~/.fibsem      # 0.6 and later
```
