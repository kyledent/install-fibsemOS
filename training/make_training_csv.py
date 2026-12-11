#!/usr/bin/env python3
"""
List SEM image / label pairs for Adaptive Milling model training.

Looks under each folder for TIFF images in a folder called SEM with a label
image of the same name in a sibling folder called labels, the layout of the
published training data:

    <session>/<lamella>/.../SEM/img_000.tif
    <session>/<lamella>/.../labels/img_000.tif

and writes the CSV files that AM-model-training reads (one "image,label" pair
per line).

    python make_training_csv.py my_sessions/ -o train.csv
    python make_training_csv.py my_sessions/ -o train.csv --val val.csv
    python make_training_csv.py a/ b/ -o train.csv --val val.csv --val-fraction 0.2

With --val, a share of the lamellae (not single images) goes to the
validation file, so that images of one lamella are never in both. Standard
library only.
"""

import argparse
import csv
import os
import random
import sys
from pathlib import Path

TIFF = (".tif", ".tiff")


def find_pairs(root):
    """(image, label) paths under root, sorted."""
    pairs, unlabelled = [], 0
    for sem_dir in sorted(p for p in Path(root).rglob("SEM") if p.is_dir()):
        labels_dir = sem_dir.parent / "labels"
        for image in sorted(sem_dir.iterdir()):
            if image.suffix.lower() not in TIFF or image.name.startswith("._"):
                continue
            label = labels_dir / image.name
            if label.is_file():
                pairs.append((image, label))
            else:
                unlabelled += 1
    return pairs, unlabelled


def lamella_of(image):
    """The folder that groups one lamella's images: the one holding SEM/."""
    return image.parent.parent


def split(pairs, fraction, seed):
    """(training pairs, validation pairs), split by lamella."""
    groups = sorted({lamella_of(image) for image, _ in pairs})
    rng = random.Random(seed)
    rng.shuffle(groups)
    n_val = round(len(groups) * fraction)
    if fraction > 0 and n_val == 0 and len(groups) > 1:
        n_val = 1
    val_groups = set(groups[:n_val])
    train = [p for p in pairs if lamella_of(p[0]) not in val_groups]
    val = [p for p in pairs if lamella_of(p[0]) in val_groups]
    return train, val


def write_csv(path, pairs, relative):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    base = path.parent.resolve()
    with open(path, "w", newline="") as f:
        out = csv.writer(f)
        out.writerow(["image", "label"])
        for image, label in pairs:
            if relative:
                # AM-model-training resolves relative paths from the CSV's folder.
                out.writerow([os.path.relpath(image.resolve(), base),
                              os.path.relpath(label.resolve(), base)])
            else:
                out.writerow([str(image.resolve()), str(label.resolve())])


def main(argv=None):
    p = argparse.ArgumentParser(description="List image/label pairs for AM-model-training.")
    p.add_argument("folders", nargs="+", type=Path, help="folders to search")
    p.add_argument("-o", "--output", required=True, type=Path, help="training CSV to write")
    p.add_argument("--val", type=Path, help="also write a validation CSV")
    p.add_argument("--val-fraction", type=float, default=0.15,
                   help="share of lamellae for validation (default: 0.15)")
    p.add_argument("--seed", type=int, default=42, help="random seed for the split")
    p.add_argument("--relative", action="store_true",
                   help="write paths relative to the CSV's folder, so the folder can move "
                        "(or be mounted elsewhere) as a whole")
    args = p.parse_args(argv)

    pairs, unlabelled = [], 0
    for folder in args.folders:
        if not folder.is_dir():
            sys.exit(f"No such folder: {folder}")
        found, missing = find_pairs(folder)
        pairs += found
        unlabelled += missing
    if not pairs:
        sys.exit("No image/label pairs found (expected .../SEM/*.tif with .../labels/*.tif).")

    lamellae = len({lamella_of(image) for image, _ in pairs})
    if args.val:
        train, val = split(pairs, args.val_fraction, args.seed)
        write_csv(args.output, train, args.relative)
        write_csv(args.val, val, args.relative)
        print(f"{len(train)} training and {len(val)} validation pairs "
              f"from {lamellae} lamellae -> {args.output}, {args.val}")
    else:
        write_csv(args.output, pairs, args.relative)
        print(f"{len(pairs)} pairs from {lamellae} lamellae -> {args.output}")
    if unlabelled:
        print(f"Skipped {unlabelled} image(s) without a label.")


if __name__ == "__main__":
    main()
