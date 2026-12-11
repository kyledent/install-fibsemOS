"""training/make_training_csv.py: pairing, the per-lamella split, the CSV format."""

import csv
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "training"))
import make_training_csv as m  # noqa: E402


def make_session(root, lamellae=4, images=3, unlabelled=0):
    for lam in range(lamellae):
        sem = root / "session" / f"lamella-{lam}" / "SEM"
        labels = sem.parent / "labels"
        sem.mkdir(parents=True)
        labels.mkdir()
        for i in range(images + unlabelled):
            (sem / f"img_{i:03}.tif").write_bytes(b"x")
            if i < images:
                (labels / f"img_{i:03}.tif").write_bytes(b"y")
        (sem / "._img_000.tif").write_bytes(b"macos")  # AppleDouble junk: ignored
        (sem / "notes.txt").write_text("not an image")


def read(path):
    with open(path, newline="") as f:
        return list(csv.reader(f))


def test_pairs_found_and_unlabelled_counted(tmp_path):
    make_session(tmp_path, lamellae=2, images=2, unlabelled=1)
    pairs, missing = m.find_pairs(tmp_path)
    assert len(pairs) == 4 and missing == 2
    for image, label in pairs:
        assert image.parent.name == "SEM" and label.parent.name == "labels"
        assert image.name == label.name


def test_split_keeps_each_lamella_on_one_side(tmp_path):
    make_session(tmp_path, lamellae=10, images=3)
    pairs, _ = m.find_pairs(tmp_path)
    train, val = m.split(pairs, 0.2, seed=1)
    assert len(train) + len(val) == len(pairs)
    assert {m.lamella_of(i) for i, _ in train}.isdisjoint({m.lamella_of(i) for i, _ in val})
    assert len({m.lamella_of(i) for i, _ in val}) == 2
    assert m.split(pairs, 0.2, seed=1) == (train, val)  # reproducible


def test_small_set_still_gets_a_validation_lamella(tmp_path):
    make_session(tmp_path, lamellae=3, images=1)
    train, val = m.split(m.find_pairs(tmp_path)[0], 0.1, seed=0)
    assert len(val) == 1 and len(train) == 2


def test_csv_files_absolute_and_relative(tmp_path):
    make_session(tmp_path / "data")
    out = tmp_path / "csv"
    m.main([str(tmp_path / "data"), "-o", str(out / "train.csv"), "--val", str(out / "val.csv")])
    rows = read(out / "train.csv")
    assert rows[0] == ["image", "label"]
    assert all(Path(p).is_absolute() and Path(p).is_file() for row in rows[1:] for p in row)

    m.main([str(tmp_path / "data"), "-o", str(out / "rel.csv"), "--relative"])
    rows = read(out / "rel.csv")[1:]
    assert len(rows) == 12
    assert all(not Path(p).is_absolute() and (out / p).resolve().is_file()
               for row in rows for p in row)


def test_no_pairs_is_an_error(tmp_path):
    with pytest.raises(SystemExit):
        m.main([str(tmp_path), "-o", str(tmp_path / "x.csv")])
