"""Extracts Contract 1 feature vectors for the private ISL corpus.

Run this outside the repository; nothing here writes into git.

    /tmp/saniya-venv/bin/python -m tool.recognition.extract_mediapipe \
        --root "$HOME/Downloads/data" --out /tmp/signs-v1

Why Python and not the app's own Dart extractor: the live extractor belongs to
agent A and the Flutter native-asset hook for dartcv4 cannot build on this host
(no Xcode, no CMake), so a Dart extraction run is not available here. The plan
allows a seeded adapter as long as it uses the same pinned MediaPipe build and
the same preprocessing settings, and as long as its output passes the Contract 1
vectors. This adapter uses MediaPipe Tasks 1.2.3 with the audit's exact
hand_landmarker.task (SHA-256 recorded and verified below), image mode, two
hands, 0.15 thresholds, RGB originals, and tool/recognition/contract1.py for the
feature arithmetic. tool/recognition/extract_test.dart is the Dart-side pipeline
for hosts that can build it; both must agree before a model ships.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
import time
from dataclasses import dataclass
from multiprocessing import Pool
from typing import Iterable

import numpy as np
from PIL import Image, ImageEnhance

from tool.recognition.contract1 import (
    LANDMARK_COUNT,
    VALUE_COUNT,
    Hand,
    contract1_vector,
)

EXTRACTOR_VERSION = "mp-tasks-1.2.3+hand_landmarker-float16-1+conflict-reassign+v2"

# SHA-256 of the MediaPipe hand_landmarker.task used by the 2026-11-27 corpus
# audit. A different bundle is a different extractor and invalidates the model,
# so refuse to silently proceed.
EXPECTED_TASK_SHA256 = (
    "fbc2a30080c3c557093b5ddfc334698132eb341044ccee322ccf8bcf3607cde1"
)

LABELS = [chr(c) for c in range(ord("A"), ord("Z") + 1)] + [str(d) for d in range(1, 10)]

FRAMES_PER_CLASS = 1200
TRAIN_END = 800  # train 0..799
VAL_START, VAL_END = 850, 1000  # validation 850..999
TEST_START = 1050  # test 1050..1199

TWO_HANDS = (0.15, 0.15, 0.15)  # detection, presence, tracking


@dataclass(frozen=True)
class CorpusLayout:
    root: str
    labels: list[str]
    frames_per_class: int
    image_size: tuple[int, int]
    jpeg_count: int
    jpeg_bytes: int


def sha256_file(path: str) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def jpeg_name(frame: int) -> str:
    return f"{frame}.jpg"


def inspect_corpus(root: str, labels: Iterable[str], frames_per_class: int) -> CorpusLayout:
    """Fails loudly unless the corpus matches the audited inventory exactly."""
    problems: list[str] = []
    sizes: set[tuple[int, int]] = set()
    jpeg_count = 0
    jpeg_bytes = 0

    for label in labels:
        directory = os.path.join(root, label)
        if not os.path.isdir(directory):
            problems.append(f"missing class directory: {directory}")
            continue
        entries = sorted(os.listdir(directory))
        expected = {jpeg_name(i) for i in range(frames_per_class)}
        actual = {
            name
            for name in entries
            if name.lower().endswith((".jpg", ".jpeg", ".png"))
        }
        junk = [
            name
            for name in entries
            if name not in expected and name != ".DS_Store"
        ]
        missing = sorted(expected - actual)
        if missing:
            problems.append(f"{label}: missing {len(missing)} frames, first {missing[:3]}")
        unexpected = sorted(actual - expected)
        if unexpected:
            problems.append(f"{label}: {len(unexpected)} unexpected frames, first {unexpected[:3]}")
        if junk:
            problems.append(f"{label}: unexpected entries {junk[:3]}")
        for frame in range(frames_per_class):
            path = os.path.join(directory, jpeg_name(frame))
            if not os.path.exists(path):
                continue
            jpeg_count += 1
            jpeg_bytes += os.path.getsize(path)
            if frame in (0, frames_per_class - 1):
                with Image.open(path) as image:
                    sizes.add(image.size)

    if len(sizes) > 1:
        problems.append(f"inconsistent image sizes: {sorted(sizes)}")
    if problems:
        raise SystemExit(
            "corpus inventory mismatch:\n  " + "\n  ".join(problems[:40])
        )
    (width, height), = sizes
    return CorpusLayout(
        root=root,
        labels=list(labels),
        frames_per_class=frames_per_class,
        image_size=(width, height),
        jpeg_count=jpeg_count,
        jpeg_bytes=jpeg_bytes,
    )


def _create_landmarker(task_path: str):
    from mediapipe.tasks import python as mp_python
    from mediapipe.tasks.python import vision

    options = vision.HandLandmarkerOptions(
        base_options=mp_python.BaseOptions(model_asset_path=task_path),
        running_mode=vision.RunningMode.IMAGE,
        num_hands=2,
        min_hand_detection_confidence=TWO_HANDS[0],
        min_hand_presence_confidence=TWO_HANDS[1],
        min_tracking_confidence=TWO_HANDS[2],
    )
    return vision.HandLandmarker.create_from_options(options)


def _to_hands(result) -> list[Hand]:
    hands: list[Hand] = []
    for index, landmarks in enumerate(result.hand_landmarks):
        handedness = result.handedness[index][0]
        label = "left" if handedness.category_name.lower() == "left" else "right"
        xy = np.array([[lm.x, lm.y] for lm in landmarks], dtype=np.float64)
        if xy.shape != (LANDMARK_COUNT, 2):
            continue
        hands.append(Hand(label=label, score=handedness.score, xy=xy))
    return hands


def _load_photometric(path: str, seed: int) -> np.ndarray:
    """One deterministic brightness/contrast variant of a training frame."""
    rng = np.random.default_rng(seed)
    brightness = float(rng.uniform(0.75, 1.25))
    contrast = float(rng.uniform(0.80, 1.20))
    with Image.open(path) as image:
        rgb = image.convert("RGB")
    rgb = ImageEnhance.Brightness(rgb).enhance(brightness)
    rgb = ImageEnhance.Contrast(rgb).enhance(contrast)
    return np.asarray(rgb)


_WORKER: dict[str, object] = {}


def _init_worker(task_path: str, root: str, frames_per_class: int) -> None:
    _WORKER["landmarker"] = _create_landmarker(task_path)
    _WORKER["root"] = root
    _WORKER["frames"] = frames_per_class


def _detect(landmarker, rgb: np.ndarray) -> list[Hand]:
    import mediapipe as mp

    image = mp.Image(image_format=mp.ImageFormat.SRGB, data=np.ascontiguousarray(rgb))
    result = landmarker.detect(image)
    return _to_hands(result)


def _extract_class(job: tuple[int, str]) -> dict:
    """Extracts the full frame range of one class.

    The training block additionally gets one photometric variant so the model
    sees illumination change without a second full corpus pass. Frames are
    processed in ascending order and never shuffled: ranges stay contiguous.
    """
    class_index, label = job
    landmarker = _WORKER["landmarker"]
    root = str(_WORKER["root"])
    frames = int(_WORKER["frames"])
    directory = os.path.join(root, label)

    features = np.zeros((frames, VALUE_COUNT), dtype=np.float32)
    hands_detected = np.zeros(frames, dtype=np.uint8)
    rejected = np.zeros(frames, dtype=np.uint8)
    reassigned = np.zeros(frames, dtype=np.uint8)
    duplicated = np.zeros(frames, dtype=np.uint8)

    photo = np.zeros((TRAIN_END, VALUE_COUNT), dtype=np.float32)
    photo_hands = np.zeros(TRAIN_END, dtype=np.uint8)

    started = time.time()
    for frame in range(frames):
        path = os.path.join(directory, jpeg_name(frame))
        with Image.open(path) as image:
            rgb = np.asarray(image.convert("RGB"))
        detected = _detect(landmarker, rgb)
        (
            vector,
            left_present,
            right_present,
            rejected_count,
            reassigned_count,
            duplicate_count,
        ) = contract1_vector(detected)
        features[frame] = vector
        hands_detected[frame] = int(left_present) + int(right_present)
        rejected[frame] = rejected_count
        reassigned[frame] = reassigned_count
        duplicated[frame] = duplicate_count

        if frame < TRAIN_END:
            seed = (class_index * frames + frame) * 2654435761 % (2**32)
            photo_rgb = _load_photometric(path, seed)
            photo_detected = _detect(landmarker, photo_rgb)
            photo_vector, photo_left, photo_right, _, _, _ = contract1_vector(photo_detected)
            photo[frame] = photo_vector
            photo_hands[frame] = int(photo_left) + int(photo_right)

    elapsed = time.time() - started
    print(
        f"[extract] {label}: {frames} frames + {TRAIN_END} photometric in "
        f"{elapsed:.1f}s, misses {int((hands_detected == 0).sum())}, "
        f"two-hand {int((hands_detected == 2).sum())}",
        file=sys.stderr,
        flush=True,
    )
    return {
        "class_index": class_index,
        "label": label,
        "features": features,
        "hands": hands_detected,
        "rejected": rejected,
        "reassigned": reassigned,
        "duplicated": duplicated,
        "photo": photo,
        "photo_hands": photo_hands,
        "seconds": elapsed,
    }


def _sha256_array(array: np.ndarray) -> str:
    return hashlib.sha256(np.ascontiguousarray(array).tobytes()).hexdigest()


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True, help="corpus root (outside git)")
    parser.add_argument("--out", required=True, help="output directory (outside git)")
    parser.add_argument("--task", default="/tmp/hand_landmarker.task")
    parser.add_argument("--workers", type=int, default=min(8, (os.cpu_count() or 2) - 1))
    parser.add_argument("--frames-per-class", type=int, default=FRAMES_PER_CLASS)
    parser.add_argument("--no-photometric", action="store_true")
    parser.add_argument(
        "--allow-foreign-task",
        action="store_true",
        help="proceed with a .task whose SHA-256 is not the audited one",
    )
    args = parser.parse_args(argv)

    task_sha = sha256_file(args.task)
    if task_sha != EXPECTED_TASK_SHA256 and not args.allow_foreign_task:
        raise SystemExit(
            "hand_landmarker.task SHA-256 mismatch:\n"
            f"  expected {EXPECTED_TASK_SHA256}\n  actual   {task_sha}\n"
            "A different detector bundle is a different extractor; pass "
            "--allow-foreign-task only for an explicitly versioned experiment."
        )

    layout = inspect_corpus(args.root, LABELS, args.frames_per_class)
    print(
        f"[extract] corpus OK: {len(layout.labels)} classes, "
        f"{layout.jpeg_count} frames, {layout.jpeg_bytes} JPEG bytes",
        file=sys.stderr,
    )

    os.makedirs(args.out, exist_ok=True)
    jobs = list(enumerate(LABELS))
    started = time.time()
    results: dict[int, dict] = {}
    with Pool(
        processes=max(1, args.workers),
        initializer=_init_worker,
        initargs=(args.task, args.root, args.frames_per_class),
    ) as pool:
        for result in pool.imap_unordered(_extract_class, jobs):
            results[result["class_index"]] = result
            print(
                f"[extract] {len(results)}/{len(LABELS)} classes done",
                file=sys.stderr,
                flush=True,
            )
    elapsed = time.time() - started

    frames = args.frames_per_class
    features = np.zeros((len(LABELS), frames, VALUE_COUNT), dtype=np.float32)
    hands = np.zeros((len(LABELS), frames), dtype=np.uint8)
    rejected = np.zeros((len(LABELS), frames), dtype=np.uint8)
    reassigned = np.zeros((len(LABELS), frames), dtype=np.uint8)
    duplicated = np.zeros((len(LABELS), frames), dtype=np.uint8)
    photo = np.zeros((len(LABELS), TRAIN_END, VALUE_COUNT), dtype=np.float32)
    photo_hands = np.zeros((len(LABELS), TRAIN_END), dtype=np.uint8)

    per_class: dict[str, dict] = {}
    for index, label in enumerate(LABELS):
        result = results[index]
        features[index] = result["features"]
        hands[index] = result["hands"]
        rejected[index] = result["rejected"]
        reassigned[index] = result["reassigned"]
        duplicated[index] = result["duplicated"]
        photo[index] = result["photo"]
        photo_hands[index] = result["photo_hands"]
        per_class[label] = {
            "detector_misses": int((result["hands"] == 0).sum()),
            "one_hand": int((result["hands"] == 1).sum()),
            "two_hands": int((result["hands"] == 2).sum()),
            "degenerate_hands": int(result["rejected"].sum()),
            "reassigned_hands": int(result["reassigned"].sum()),
            "duplicate_hands": int(result["duplicated"].sum()),
            "seconds": round(float(result["seconds"]), 1),
        }

    flat_features = features.reshape(-1, VALUE_COUNT)
    flat_hands = hands.reshape(-1)
    np.save(os.path.join(args.out, "features.npy"), flat_features)
    np.save(os.path.join(args.out, "hands.npy"), flat_hands)
    np.save(os.path.join(args.out, "rejected.npy"), rejected.reshape(-1))
    np.save(os.path.join(args.out, "reassigned.npy"), reassigned.reshape(-1))
    np.save(os.path.join(args.out, "duplicated.npy"), duplicated.reshape(-1))
    if not args.no_photometric:
        np.save(os.path.join(args.out, "photometric_features.npy"), photo.reshape(-1, VALUE_COUNT))
        np.save(os.path.join(args.out, "photometric_hands.npy"), photo_hands.reshape(-1))

    manifest = {
        "schema": 1,
        "extractor_version": EXTRACTOR_VERSION,
        "created_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "labels": LABELS,
        "frames_per_class": frames,
        "row_order": "class_index major, frame index minor",
        "split": {
            "train": [0, 799],
            "gap_1": [800, 849],
            "validation": [850, 999],
            "gap_2": [1000, 1049],
            "test": [1050, 1199],
        },
        "model_input_index": {
            "left_xy": [0, 41],
            "right_xy": [42, 83],
            "left_present": 84,
            "right_present": 85,
            "wrist_dx": 86,
            "wrist_dy": 87,
        },
        "detector": {
            "package": "mediapipe 1.2.3 (Tasks HandLandmarker)",
            "task_sha256": task_sha,
            "running_mode": "IMAGE",
            "num_hands": 2,
            "min_detection_confidence": TWO_HANDS[0],
            "min_hand_presence_confidence": TWO_HANDS[1],
            "min_tracking_confidence": TWO_HANDS[2],
            "input": "RGB originals, no resize",
        },
        "corpus": {
            "classes": len(layout.labels),
            "frames": layout.jpeg_count,
            "jpeg_bytes": layout.jpeg_bytes,
            "image_size": list(layout.image_size),
        },
        "outputs": {
            "features": {
                "file": "features.npy",
                "shape": list(flat_features.shape),
                "dtype": str(flat_features.dtype),
                "sha256": _sha256_array(flat_features),
            },
            "hands": {
                "file": "hands.npy",
                "shape": list(flat_hands.shape),
                "dtype": str(flat_hands.dtype),
                "sha256": _sha256_array(flat_hands),
            },
        },
        "photometric": {
            "enabled": not args.no_photometric,
            "applies_to": "train block only (frames 0..799)",
            "view": "brightness U(0.75,1.25), contrast U(0.80,1.20), seeded by (class, frame)",
        },
        "per_class": per_class,
        "totals": {
            "detector_misses": int((hands == 0).sum()),
            "two_hand_frames": int((hands == 2).sum()),
            "one_hand_frames": int((hands == 1).sum()),
            "degenerate_hands": int(rejected.sum()),
            "reassigned_hands": int(reassigned.sum()),
            "duplicate_hands": int(duplicated.sum()),
            "wall_seconds": round(elapsed, 1),
        },
    }
    with open(os.path.join(args.out, "manifest.json"), "w", encoding="utf-8") as handle:
        json.dump(manifest, handle, indent=2, sort_keys=True)
        handle.write("\n")

    print(
        f"[extract] wrote {args.out}: {manifest['totals']}",
        file=sys.stderr,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
