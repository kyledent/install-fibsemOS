# Training on the simulator

fibsemOS ships a simulated microscope (manufacturer `Demo`), and its default
configuration uses it. You can learn fibsemOS and AutoLamella, try protocols or
develop code on any Windows, macOS or Linux computer, with no microscope, no
AutoScript and no network access to an instrument.

The same steps work on every system. CI installs and starts AutoLamella this way
on Windows, macOS (Apple Silicon and Intel) and Linux for each supported
fibsemOS release.

## 1. Install

You need [Miniforge](https://conda-forge.org/download/), which provides
`conda` and `mamba`. The commands below install it if you have neither. Then,
from a copy of this repository (**Code → Download ZIP** on GitHub, or
`git clone`):

**Windows 10/11.** Unblock and extract the ZIP as in the
[README](../README.md#quick-start-fresh-pc-from-the-downloaded-zip), then from
a prompt in the extracted folder:

```
bootstrap.cmd --skip-autoscript --yes
```

`bootstrap.cmd` installs Miniforge first if the PC has none, with no
administrator rights needed.

**macOS and Linux.** In a terminal:

```
curl -L -O "https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-$(uname)-$(uname -m).sh"
bash Miniforge3-$(uname)-$(uname -m).sh      # skip if you have conda or mamba
# open a new terminal, then in the repository folder:
python install.py --skip-autoscript --yes
```

Mac specifics: [macos.md](macos.md). On a managed Linux workstation where you
cannot install software, use the [Apptainer image](containers.md) instead. It
needs no conda and no root, and `--quickstart` works the same way.

Then check the install, on any system:

```
python verify.py --skip-autoscript
```

With `--skip-autoscript` it reports the AutoScript client as missing, with a
warning rather than a failure. That is expected. On Linux it also checks
the system libraries Qt needs to open a window, and names any that are missing.

### Which fibsemOS version

The default is fibsemOS 0.5.3. To train for a particular microscope, use the
release installed there, so that what you learn matches what you will use.
For another release, add `--fibsem-version`, for example
`--fibsem-version 0.6.0` (or `latest`). Install it into its own env with
`--env NAME` if you want to keep both.

## 2. Start AutoLamella on the simulator

On Windows, open the **Miniforge Prompt** from the Start menu and change to
the repository folder first.

```
conda activate fibsem-os
python launch.py --quickstart
```

`fibsem-autolamella-ui --quickstart` does the same, where the PC allows pip's
launchers to run. `--quickstart` connects to the simulator as the window opens.
The **Connection** tab then shows *Microscope Connected — Demo-DemoMicroscope*.
`python launch.py fibsem` starts the general fibsemOS UI instead, and
`python launch.py --list` lists every app.

## 3. First steps

Nothing you do here can harm an instrument: every action goes to the
simulator, which returns generated images.

1. **Create Experiment** (top right), and follow its dialog.
2. **Image** tab: acquire an SEM and a FIB image. They appear in the SEM and
   FIB views.
3. **Movement** tab: move the stage. The stage position shown with the
   image views updates.
4. **Overview** tab: acquire an overview and add lamella positions on it.
5. **Protocol**, **Lamella** and **Workflow** tabs: review the protocol, then
   **Run Workflow**. The workflow runs against the simulator.

For the workflow itself, see the
[fibsemOS documentation](https://github.com/fibsem-os/fibsem-os).

## Where files go, and starting again

| fibsemOS | Config, logs, experiments |
|---|---|
| 0.6 and later | `~/.fibsem` (`%USERPROFILE%\.fibsem` on Windows), or `$FIBSEM_HOME` if set |
| 0.5.x | Inside the installed package (`.../site-packages/fibsem/`) |

To start from a clean state:

```
conda env remove -n fibsem-os        # then re-run install.py
```

For 0.6 and later, also delete the `.fibsem` folder in your home folder.

## Moving on to a real microscope

The same env drives a Thermo Fisher instrument once the AutoScript client is
added. On the Windows support PC, follow the [README](../README.md) from the
start, or add the client to an existing env with `install_autoscript_wheels.py`.
