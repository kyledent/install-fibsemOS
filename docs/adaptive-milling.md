# Adaptive Milling (Adaptive Polishing)

[Adaptive Milling](https://github.com/rosalindfranklininstitute/adaptive_milling)
is a set of fibsemOS plugins from the Rosalind Franklin Institute. Its main
part, **Adaptive Polishing**, is a milling strategy. During polishing it
segments SEM images of the lamella with a machine-learning model, and it stops
thinning when the lamella shows signs that it is about to collapse. The
result is thinner lamellae of more consistent thickness than fixed,
pre-calibrated polishing gives.

> Glen, T., Fish, T. M., Ho, E. M. L., et al. *Adaptive Milling: imaging
> feedback-driven automated fabrication of consistently thin cryo-lamellae.*
> bioRxiv (2026). https://doi.org/10.64898/2026.09.20.752565

install-fibsemOS installs it by default, along with the recommended
segmentation model.

## What gets installed

| | |
|---|---|
| Plugin | `adaptive-milling` 0.4.2 from PyPI. It adds the **AdaptivePolish** milling strategy and an asymmetric fiducial pattern to fibsemOS, and the `am-segment` command |
| PyTorch | The CPU build by default. That is enough for the plugin, which segments one SEM image at a time. On Windows it stays below 2.9, as the plugin requires |
| Model | `AM_SEM_All_V01.pth` (171 MB, from [Zenodo](https://doi.org/10.5281/zenodo.21804785)), checked against its published MD5 |

The model is saved here:

| Install | Model |
|---|---|
| `install.py` | `~/.fibsem/models/AM_SEM_All_V01.pth` (`%USERPROFILE%\.fibsem\models\...` on Windows) |
| Apptainer or Docker image | `/opt/fibsem-os/models/AM_SEM_All_V01.pth`, inside the image |

`verify.py` (or `container/fibsem-os verify`) checks that the plugin imports,
that fibsemOS has loaded its strategy, and that the model is present.

## Options

| `install.py` | `container/build.sh` | Does |
|---|---|---|
| `--no-adaptive-milling` | `--no-adaptive-milling` | leaves out the plugin and PyTorch (about 1 GB less) |
| `--adaptive-milling-version V` | `--adaptive-milling-version V` | another release, or `latest` |
| `--torch-backend cu126` | `--torch-backend cu126` | PyTorch with CUDA 12.6 (also `cu128`, or `pypi`), for an NVIDIA GPU |
| `--skip-model` | `--skip-model` | do not download the model |

The defaults live in `config.json` under `adaptive_milling` (see
`config.example.json`). To use another of the published models, for example
one trained only on Aquilos 2 or Arctis data, set `model_url` and `model_md5`
there. The [Zenodo record](https://zenodo.org/records/21804785) lists every
model with its checksum.

If the model download fails, for example because there is no internet access,
the install still finishes. Copy the file into the folder above yourself.

## Using it

Follow the plugin's
[user guide](https://github.com/rosalindfranklininstitute/adaptive_milling/blob/main/USERGUIDE.md).
In short:

- The model was trained on SEM images taken with a scan rotation of 180°, so
  turn scan rotation on.
- In AutoLamella, load a protocol and add an **AdaptivePolish** milling stage,
  or start from one of the user guide's example protocols.
- Set its `model_path` to the model file listed above. The protocol stores
  this path, so set it once per protocol.
- The user guide recommends a 40 µm SEM field of view for the stage's imaging.

To train or fine-tune a model on your own images, use the separate
[AM-model-training](https://github.com/rosalindfranklininstitute/AM-model-training)
package.

## Licences

- **The plugin:** Apache 2.0 with the **Commons Clause**. You may use, change
  and share it freely, but you may not sell it, or a product or service whose
  value comes substantially from it. install-fibsemOS does not include its
  code; your installer downloads it from PyPI.
- **The models and training data:** CC BY 4.0. Cite the paper above when you
  publish work that used them.
- **Images:** an Apptainer or Docker image built with the plugin contains
  both, as well as AutoScript if you added it. Share images only on these
  terms.
