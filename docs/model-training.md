# Training Adaptive Milling models

The [Adaptive Polishing plugin](adaptive-milling.md) decides when to stop
polishing by segmenting SEM images with a model. The recommended model,
`AM_SEM_All_V01.pth`, was trained on Arctis, Helios Hydra and Aquilos data.
If it segments your microscope's lamellae poorly, **refine** it with labelled
images of your own. The authors recommend refining over training from scratch,
because it needs much less data and compute.

This uses the separate
[AM-model-training](https://github.com/rosalindfranklininstitute/AM-model-training)
package (Apache 2.0), on a computer with an NVIDIA GPU. It is not part of the
fibsemOS install, and the microscope support PC does not need it.

## 1. The data

Training uses pairs of TIFFs: an SEM image, and a label image of the same size
in which each pixel holds a class. The classes are 0 background, 1 GIS,
2 lamella, 3 crack and 4 vacuum. Keep each image in a folder called `SEM` and
its label, under the same file name, in a sibling folder called `labels`:

```
my-sessions/
  2026-12-01/lamella-01/SEM/img_000.tif
  2026-12-01/lamella-01/labels/img_000.tif
```

**Your own images.** Turn on *Save segmentations* in the AdaptivePolish
milling stage. Each run then saves its SEM images together with the model's
segmentations. Correct the segmentations by hand (for example with fibsemOS's
labelling tool, `fibsem_label`) and save the results as the labels. The
plugin's `am-segment` command produces first-draft labels for images you
already have.

**The published data.** The [Zenodo record](https://zenodo.org/records/21804785)
(CC BY 4.0) has all 3,186 labelled images behind the published models: 20
session zips, 24.5 GB in total. It also has the exact training and validation
lists for each model, for example `all_train_data.csv` and `all_val_data.csv`.
Those lists expect every session unpacked into a folder called
`AM_SEM_segmentation` next to the CSV files:

```
mkdir am-data && cd am-data
# download the zips you want into zips/, and the CSV files here
mkdir AM_SEM_segmentation
for z in zips/*.zip; do unzip -q "$z" -d AM_SEM_segmentation -x '__MACOSX/*' '*.DS_Store'; done
```

Mixing some published data in with your own helps the refined model keep
working on the other microscopes.

## 2. The CSV files

`training/make_training_csv.py` finds the pairs and writes the CSV files. It
uses only the Python standard library.

```
python training/make_training_csv.py my-sessions/ -o train.csv --val val.csv
```

It holds back 15% of the **lamellae** for validation (`--val-fraction`), so
that images of one lamella never end up in both files. Give several folders
to combine them. Use `--relative` to write paths relative to the CSV, so the
whole folder can be moved or mounted elsewhere. You can also list published
data from its own CSV by giving `-p` more than once (below).

## 3. Install AM-model-training

In a new environment on the GPU computer, with PyTorch built for a CUDA
version that the GPU driver supports (`nvidia-smi` shows that version, top
right):

```
conda create -n am-training python=3.11 git -y
conda activate am-training
python -m pip install torch torchvision --index-url https://download.pytorch.org/whl/cu126
python -m pip install "am-model-training @ git+https://github.com/kyledent/AM-model-training@fix-cli"
```

That installs AM-model-training 0.1.0 with one fix. In the PyPI release,
`am-refine`, `am-train` and `am-infer` stop with an `AttributeError` before
they start: the commands store their options under different names from the
ones they then read. Once a fixed release is on PyPI,
`pip install am-model-training` is enough.

Or build the Apptainer image, which holds all of this plus
`make-training-csv`:

```
apptainer build am-model-training.sif container/am-model-training.def
```

A CUDA build is several GB, so set `APPTAINER_TMPDIR` to a disk with room.
`--build-arg TORCH_BACKEND=cu128` selects another PyTorch build, and
`--build-arg TORCH_BACKEND=cpu` makes a small image for testing.

## 4. Refine a model

```
am-refine -p train.csv -v val.csv -w AM_SEM_All_V01.pth -o runs/refine-01
```

| Option | Meaning |
|---|---|
| `-p FILE` | training pairs; repeat to combine, e.g. `-p train.csv -p am-data/all_train_data.csv` |
| `-v FILE` | validation pairs (otherwise `-s 0.2` of the training pairs) |
| `-w FILE` | the model to start from |
| `-o DIR` | where the refined models go |
| `-e N` | maximum epochs (default 50) |
| `-tb N` | training batch size (default 6). Lower it if the GPU runs out of memory |
| `--gpu N` | which GPU (default 0) |
| `--cpu` | CPU only: very slow at this image size, for checks only |

On a shared machine, set `OMP_NUM_THREADS` (for example to 8) so that PyTorch
does not size itself to every core it can see. The data loader also starts
four worker processes per image in a batch.

With the image:

```
apptainer run --nv \
    --bind /path/to/am-data:/path/to/am-data:ro \
    am-model-training.sif am-refine -p /path/to/am-data/train.csv ...
```

**Time and resources.** The images are 3072 × 2048. At the default batch of
6, plan on a GPU with plenty of memory (tens of GB). A 16 GB card will likely
need a smaller `-tb`. Each epoch reads every image again, so copy the data to
a fast local disk first if it lives on network storage. A full run takes hours
on a GPU.

### How long will it take on my GPU?

`training/benchmark_refine.py` times the same training step on synthetic
images: seconds per step and peak GPU memory for each batch size, repeated to
show the spread. It can also time a refinement with the encoder frozen.

```
python training/benchmark_refine.py -w AM_SEM_All_V01.pth -o bench.json
python training/benchmark_refine.py --frozen-encoder --no-input-grad
```

Multiply the time per step by the number of training images divided by the
batch size to get the time per epoch. Loading the images is not included;
it runs alongside the GPU work.

## 5. Use the refined model

Each run writes to its own `training_<date>_<time>` folder inside the output
folder. It holds a `<run>_epochNNN.pth` for every epoch that improved on
either the training or the validation score (`--save-all` keeps every epoch),
and JSON files with both scores for each epoch. Choose the model by the
validation metrics, not by the latest file: a later epoch may have improved
only on the training data. Copy the chosen model somewhere permanent, then
try it on held-back images with the plugin's `am-segment` command:

```
am-segment -i some-sem-images/ -o check/ -m runs/refine-01/training_.../<run>_epoch042.pth
```

If it looks right, set the AdaptivePolish stage's `model_path` to it.

The authors welcome contributed models and data (see the AM-model-training
README).

## Training from scratch

`am-train` (in 0.1.0, the package function `train()` without a starting model)
begins from an ImageNet-pretrained encoder. It downloads those weights the
first time, so a computer without internet access needs them copied into
PyTorch's cache beforehand. Refining, as above, downloads nothing.
