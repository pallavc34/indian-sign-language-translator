"""Explains a weak class on the held-out block without touching the threshold.

    python -m tool.recognition.diagnose_test_block --input /tmp/signs-v1 \
        --class 9 --model assets/models/signs_to_speech_v1.tflite

This is post-hoc diagnosis, not model selection. It exists because "class 9
scored 18%" is not actionable; "the detector flipped the hand into the other slot
and the pose rolled 38 degrees, which is outside the augmentation range" is. The
script reports facts from the extracted features and, if a model is given, the
predictions per 50-frame bin. Re-tuning after reading this file would still be
test-informed; the model card treats the held-out read as consumed.
"""

from __future__ import annotations

import argparse
import sys

import numpy as np

from tool.recognition.extract_mediapipe import LABELS
from tool.recognition.split import load_features, load_hands, load_manifest

LEFT_PRESENT = 84
RIGHT_PRESENT = 85
LEFT_BLOCK = slice(0, 42)
RIGHT_BLOCK = slice(42, 84)


def _best_rotation(source: np.ndarray, target: np.ndarray) -> tuple[float, int]:
    """Best-fit in-plane rotation (degrees) mapping one mean shape onto another."""
    best = (float("inf"), 0)
    for degrees in range(-180, 181, 2):
        radians = np.deg2rad(degrees)
        cos, sin = np.cos(radians), np.sin(radians)
        rotation = np.array([[cos, -sin], [sin, cos]])
        error = float(np.abs(source @ rotation.T - target).mean())
        if error < best[0]:
            best = (error, degrees)
    return best


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", required=True)
    parser.add_argument("--class", dest="label", default="9")
    parser.add_argument("--model", default=None)
    parser.add_argument("--bin", type=int, default=50)
    args = parser.parse_args(argv)

    load_manifest(args.input)
    features = load_features(args.input).reshape(-1, 88)

    if args.label not in LABELS:
        raise SystemExit(f"unknown class {args.label}")
    class_index = LABELS.index(args.label)
    frames_per_class = features.shape[0] // len(LABELS)
    block = features[
        class_index * frames_per_class : (class_index + 1) * frames_per_class
    ]

    print(f"class {args.label}: {frames_per_class} frames")
    for start in range(0, frames_per_class, args.bin):
        stop = min(start + args.bin, frames_per_class)
        window = block[start:stop]
        print(
            f"  {start:4d}-{stop - 1:4d}: left {int(window[:, LEFT_PRESENT].sum()):3d} "
            f"right {int(window[:, RIGHT_PRESENT].sum()):3d}"
        )

    train_mean = block[0:800][:, LEFT_BLOCK].reshape(-1, 21, 2).mean(axis=0)
    for name, span, mask_index in (
        ("left-slot", LEFT_BLOCK, LEFT_PRESENT),
        ("right-slot", RIGHT_BLOCK, RIGHT_PRESENT),
    ):
        rows = block[:, mask_index] > 0.5
        if not rows.any():
            continue
        mean = block[rows][:, span].reshape(-1, 21, 2).mean(axis=0)
        # Both slots are compared against the training left-slot mean: the
        # question here is whether the pose changed, not which slot it sits in.
        error, degrees = _best_rotation(mean, train_mean)
        print(
            f"  {name}: {int(rows.sum())} frames, best-fit rotation vs train mean "
            f"{degrees} degrees (mean abs error {error:.2f})"
        )

    if args.model:
        import tensorflow as tf

        interpreter = tf.lite.Interpreter(model_path=args.model)
        interpreter.allocate_tensors()
        input_detail = interpreter.get_input_details()[0]
        output_detail = interpreter.get_output_details()[0]
        print("predictions per bin:")
        for start in range(0, frames_per_class, args.bin):
            stop = min(start + args.bin, frames_per_class)
            predicted = []
            for row in block[start:stop]:
                interpreter.set_tensor(
                    input_detail["index"], row.astype(np.float32).reshape(1, 88)
                )
                interpreter.invoke()
                logits = interpreter.get_tensor(output_detail["index"])[0]
                predicted.append(int(np.argmax(logits)))
            values, counts = np.unique(predicted, return_counts=True)
            summary = {LABELS[v]: int(c) for v, c in zip(values, counts)}
            print(f"  {start:4d}-{stop - 1:4d}: {summary}")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
