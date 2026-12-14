"""Validates and materialises the plan's time-blocked splits.

    python -m tool.recognition.split --input /tmp/signs-v1 \
        --spec docs/phaseplan/signs-to-speech.md

Splits are contiguous per class, as the frozen plan requires (section 6):

    train      0..799
    gap        800..849   (discarded)
    validation 850..999
    gap        1000..1049 (discarded)
    test       1050..1199

Shuffled frames are prohibited: a signer holding one sign for 1,200 consecutive
frames makes random splits leak near-identical neighbours into every split.

Writes ``<input>/split.json`` with row indices and refuses to continue if the
manifest, row count, or ranges disagree.
"""

from __future__ import annotations

import argparse
import json
import os
import sys

import numpy as np

from tool.recognition.extract_mediapipe import FRAMES_PER_CLASS, LABELS

TRAIN = (0, 799)
VAL = (850, 999)
TEST = (1050, 1199)
GAP_1 = (800, 849)
GAP_2 = (1000, 1049)


def load_manifest(input_dir: str) -> dict:
    path = os.path.join(input_dir, "manifest.json")
    if not os.path.exists(path):
        raise SystemExit(f"missing extraction manifest: {path}")
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def load_features(input_dir: str) -> np.ndarray:
    """Reads Python (.npy) or Dart (.f32) extraction output, whichever exists."""
    npy = os.path.join(input_dir, "features.npy")
    if os.path.exists(npy):
        return np.load(npy)
    raw = os.path.join(input_dir, "features.f32")
    if os.path.exists(raw):
        return np.fromfile(raw, dtype="<f4")
    raise SystemExit(f"no features.npy or features.f32 in {input_dir}")


def load_hands(input_dir: str) -> np.ndarray:
    npy = os.path.join(input_dir, "hands.npy")
    if os.path.exists(npy):
        return np.load(npy)
    raw = os.path.join(input_dir, "hands.u8")
    if os.path.exists(raw):
        return np.fromfile(raw, dtype=np.uint8)
    raise SystemExit(f"no hands.npy or hands.u8 in {input_dir}")


def rows_for(label_index: int, frame_range: tuple[int, int], frames: int) -> np.ndarray:
    start, end = frame_range
    offset = label_index * frames
    return np.arange(offset + start, offset + end + 1, dtype=np.int64)


def validate(features: np.ndarray, hands: np.ndarray, manifest: dict) -> None:
    if manifest.get("labels") != LABELS:
        raise SystemExit("manifest label order does not match A-Z, 1-9")
    frames = int(manifest["frames_per_class"])
    if frames != FRAMES_PER_CLASS:
        raise SystemExit(
            f"manifest declares {frames} frames per class, expected {FRAMES_PER_CLASS}"
        )
    expected_rows = len(LABELS) * frames
    if features.size != expected_rows * 88:
        raise SystemExit(
            f"features hold {features.size} values, expected {expected_rows * 88}"
        )
    if hands.size != expected_rows:
        raise SystemExit(f"hands hold {hands.size} values, expected {expected_rows}")


def build_split(manifest: dict) -> dict:
    frames = int(manifest["frames_per_class"])
    train_rows: list[int] = []
    val_rows: list[int] = []
    test_rows: list[int] = []
    for label_index in range(len(LABELS)):
        train_rows.extend(int(r) for r in rows_for(label_index, TRAIN, frames))
        val_rows.extend(int(r) for r in rows_for(label_index, VAL, frames))
        test_rows.extend(int(r) for r in rows_for(label_index, TEST, frames))

    expected_train = len(LABELS) * (TRAIN[1] - TRAIN[0] + 1)
    expected_val = len(LABELS) * (VAL[1] - VAL[0] + 1)
    expected_test = len(LABELS) * (TEST[1] - TEST[0] + 1)
    for name, rows, expected in (
        ("train", train_rows, expected_train),
        ("validation", val_rows, expected_val),
        ("test", test_rows, expected_test),
    ):
        if len(rows) != expected:
            raise SystemExit(f"{name} holds {len(rows)} rows, expected {expected}")

    overlap = set(train_rows) & set(val_rows) | set(train_rows) & set(test_rows)
    if overlap:
        raise SystemExit(f"split overlap: {len(overlap)} rows appear twice")

    return {
        "schema": 1,
        "frames_per_class": frames,
        "rules": {
            "train": list(TRAIN),
            "gap_1": list(GAP_1),
            "validation": list(VAL),
            "gap_2": list(GAP_2),
            "test": list(TEST),
        },
        "counts": {
            "train": len(train_rows),
            "validation": len(val_rows),
            "test": len(test_rows),
            "held_out": len(val_rows) + len(test_rows),
            "inventory": len(LABELS) * frames,
        },
        "rows": {
            "train": train_rows,
            "validation": val_rows,
            "test": test_rows,
        },
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", required=True, help="extraction directory")
    parser.add_argument(
        "--spec",
        default="docs/phaseplan/signs-to-speech.md",
        help="plan document the ranges come from (recorded for traceability)",
    )
    parser.add_argument("--out", default=None, help="defaults to <input>/split.json")
    args = parser.parse_args(argv)

    manifest = load_manifest(args.input)
    features = load_features(args.input)
    hands = load_hands(args.input)
    validate(features, hands, manifest)

    split = build_split(manifest)
    split["spec"] = args.spec
    split["input_manifest"] = {
        "extractor_version": manifest.get("extractor_version"),
        "labels": manifest.get("labels"),
        "frames_per_class": manifest.get("frames_per_class"),
    }

    target = args.out or os.path.join(args.input, "split.json")
    with open(target, "w", encoding="utf-8") as handle:
        json.dump(split, handle)
        handle.write("\n")

    print(
        f"[split] train {split['counts']['train']}, "
        f"validation {split['counts']['validation']}, "
        f"test {split['counts']['test']} -> {target}",
        file=sys.stderr,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
