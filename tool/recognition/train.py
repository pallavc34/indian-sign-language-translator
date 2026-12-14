"""Trains the 35-class static classifier and exports float32 TFLite.

    python -m tool.recognition.train --input /tmp/signs-v1 \
        --out assets/models/signs_to_speech_v1.tflite

Split policy is the frozen plan's (docs/phaseplan/signs-to-speech.md, section 6):
per class, train 0..799, validation 850..999, test 1050..1199. This script never
loads the test block. The test block is read exactly once, by evaluate.py, after
the confidence threshold written here is frozen.

Augmentation is train-only:
  * mirror + handedness swap (exact Contract 1 transform)
  * in-plane rotation and uniform scale
  * per-joint gaussian jitter
  * finger-chain dropout (occlusion proxy)
  * photometric variants, which are separate extracted rows for blurred
    illumination, not synthetic landmark noise

The exported model takes raw Contract 1 features `[1, 88]` and returns 35 logits
in A-Z then 1-9 order. Input standardisation is folded into the first dense
layer, so the loader contract in contracts.dart stays exactly `[1, 88]` raw.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
import time

import numpy as np

from tool.recognition.extract_mediapipe import FRAMES_PER_CLASS, LABELS
from tool.recognition.split import load_features, load_hands, load_manifest

TRAIN = (0, 799)
VAL = (850, 999)

HAND_COUNT = 2
LANDMARKS = 21
LEFT_SLICE = slice(0, 42)
RIGHT_SLICE = slice(42, 84)
LEFT_PRESENT = 84
RIGHT_PRESENT = 85
WRIST_DX = 86
WRIST_DY = 87

# Finger chains excluding the wrist. Dropping a chain is a cheap occlusion
# model: the shape information there is simply unavailable, exactly as it is
# when one finger is hidden behind the palm.
FINGER_CHAINS = (
    tuple(range(1, 5)),
    tuple(range(5, 9)),
    tuple(range(9, 13)),
    tuple(range(13, 17)),
    tuple(range(17, 21)),
)


def _sha256(path: str) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _array_sha256(array: np.ndarray) -> str:
    return hashlib.sha256(np.ascontiguousarray(array).tobytes()).hexdigest()


def _rows_for(frame_range: tuple[int, int]) -> np.ndarray:
    start, end = frame_range
    return np.concatenate(
        [
            np.arange(index * FRAMES_PER_CLASS + start, index * FRAMES_PER_CLASS + end + 1)
            for index in range(len(LABELS))
        ]
    )


def _mirror_swap(batch: np.ndarray) -> np.ndarray:
    """Vectorised Contract 1 mirror: swap hands, negate x, swap masks, negate dx."""
    out = batch.copy()
    left = batch[:, LEFT_SLICE].copy()
    right = batch[:, RIGHT_SLICE].copy()
    left[:, 0::2] = -left[:, 0::2]
    right[:, 0::2] = -right[:, 0::2]
    out[:, LEFT_SLICE] = right
    out[:, RIGHT_SLICE] = left
    out[:, LEFT_PRESENT] = batch[:, RIGHT_PRESENT]
    out[:, RIGHT_PRESENT] = batch[:, LEFT_PRESENT]
    out[:, WRIST_DX] = -batch[:, WRIST_DX]
    out[:, WRIST_DY] = batch[:, WRIST_DY]
    return out


def _handedness_swap(batch: np.ndarray) -> np.ndarray:
    """Swaps slots without mirroring, i.e. a detector handedness flip."""
    out = batch.copy()
    out[:, LEFT_SLICE] = batch[:, RIGHT_SLICE]
    out[:, RIGHT_SLICE] = batch[:, LEFT_SLICE]
    out[:, LEFT_PRESENT] = batch[:, RIGHT_PRESENT]
    out[:, RIGHT_PRESENT] = batch[:, LEFT_PRESENT]
    out[:, WRIST_DX] = -batch[:, WRIST_DX]
    out[:, WRIST_DY] = batch[:, WRIST_DY]
    return out


def augment(batch: np.ndarray, rng: np.random.Generator) -> np.ndarray:
    """Geometric and occlusion augmentation for training rows only."""
    count = batch.shape[0]
    out = batch.copy()

    mirrored = rng.random(count) < 0.5
    if mirrored.any():
        out[mirrored] = _mirror_swap(out[mirrored])

    # MediaPipe's handedness flips on overlapping hands. Mirroring covers a
    # flip only when the geometry is mirrored too, so slot-swap without mirror
    # is a separate transform: it teaches that the slot label is not evidence.
    swapped = rng.random(count) < 0.10
    if swapped.any():
        out[swapped] = _handedness_swap(out[swapped])

    hands = np.empty((count, HAND_COUNT, LANDMARKS, 2), dtype=np.float32)
    for slot, span in enumerate((LEFT_SLICE, RIGHT_SLICE)):
        hands[:, slot] = out[:, span].reshape(count, LANDMARKS, 2)

    present = np.stack(
        [out[:, LEFT_PRESENT], out[:, RIGHT_PRESENT]], axis=1
    ) > 0.5

    angle = rng.uniform(-np.deg2rad(15.0), np.deg2rad(15.0), count).astype(np.float32)
    scale = rng.uniform(0.90, 1.12, count).astype(np.float32)
    cos, sin = np.cos(angle), np.sin(angle)

    x = hands[..., 0]
    y = hands[..., 1]
    rotated_x = scale[:, None, None] * (cos[:, None, None] * x - sin[:, None, None] * y)
    rotated_y = scale[:, None, None] * (sin[:, None, None] * x + cos[:, None, None] * y)
    # Orientation is preserved by Contract 1, so a rotation is a real camera
    # roll, not a no-op. Only present hands are transformed; absent slots stay
    # all zero so the mask remains honest.
    mask_xy = present[:, :, None]
    mask_landmark = present[:, :, None, None]
    hands[..., 0] = np.where(mask_xy, rotated_x, 0.0)
    hands[..., 1] = np.where(mask_xy, rotated_y, 0.0)

    # The wrist delta is expressed in mean-palm units, so it follows the same
    # rotation and scale as the hands.
    dx = out[:, WRIST_DX]
    dy = out[:, WRIST_DY]
    both = present[:, 0] & present[:, 1]
    new_dx = np.where(both, scale * (cos * dx - sin * dy), 0.0)
    new_dy = np.where(both, scale * (sin * dx + cos * dy), 0.0)

    # Joint jitter, applied only where a hand exists.
    jitter = rng.normal(0.0, 0.012, size=(count, HAND_COUNT, LANDMARKS, 2)).astype(
        np.float32
    )
    hands += np.where(mask_landmark, jitter, 0.0)

    # Finger-chain dropout: zero the chain and keep the wrist at the origin.
    drop_probability = 0.06
    for chain in FINGER_CHAINS:
        dropped = (rng.random((count, HAND_COUNT)) < drop_probability)[:, :, None, None]
        chain_mask = np.zeros((1, 1, LANDMARKS), dtype=bool)
        chain_mask[0, 0, list(chain)] = True
        hands = np.where(dropped & chain_mask[:, :, :, None], 0.0, hands)

    # Hand dropout: one hand of a two-handed sample disappears, as it does when
    # a hand leaves frame or the detector loses it. Applied only to two-hand
    # frames so a class label never survives with an all-zero input.
    drop_hand = (rng.random(count) < 0.06) & present[:, 0] & present[:, 1]
    drop_left = rng.random(count) < 0.5
    for index in np.nonzero(drop_hand)[0]:
        slot = 0 if drop_left[index] else 1
        hands[index, slot] = 0.0
        present[index, slot] = False
    still_both = present[:, 0] & present[:, 1]
    new_dx = np.where(still_both, new_dx, 0.0)
    new_dy = np.where(still_both, new_dy, 0.0)

    for slot, span in enumerate((LEFT_SLICE, RIGHT_SLICE)):
        out[:, span] = hands[:, slot].reshape(count, LANDMARKS * 2)
    out[:, WRIST_DX] = new_dx
    out[:, WRIST_DY] = new_dy
    out[:, LEFT_PRESENT] = present[:, 0].astype(np.float32)
    out[:, RIGHT_PRESENT] = present[:, 1].astype(np.float32)
    return out.astype(np.float32)


def _softmax(logits: np.ndarray) -> np.ndarray:
    shifted = logits - logits.max(axis=1, keepdims=True)
    exp = np.exp(shifted)
    return exp / exp.sum(axis=1, keepdims=True)


def calibrate_threshold(
    logits: np.ndarray,
    labels: np.ndarray,
    min_coverage: float = 0.95,
    target_accuracy: float = 0.99,
    max_threshold: float = 0.90,
) -> dict:
    """Picks the strictest confidence threshold that keeps 95% coverage.

    The corpus has no negative samples, so a threshold cannot be tuned for a
    false-accept rate. Tuning it to "smallest value that reaches 99% accepted
    accuracy" would collapse to almost zero on a strong model and filter
    nothing at runtime. Instead the gate is calibrated as: keep at least
    `min_coverage` of signing frames, and raise the threshold as high as that
    allows.

    The result is capped at `max_threshold` because validation frames come from
    the same signer as training. An uncapped optimum can sit at 0.999 simply
    because that signer is easy, which would reject almost everything from a new
    hand. Both the capped choice and the uncapped optimum are reported so the
    cap is visible rather than silently tuned away.
    """
    probs = _softmax(logits)
    confidence = probs.max(axis=1)
    predictions = probs.argmax(axis=1)
    correct = predictions == labels

    rows = []
    for threshold in np.arange(0.05, 0.995, 0.005):
        accepted = confidence >= threshold
        coverage = float(accepted.mean())
        if coverage == 0.0:
            continue
        rows.append(
            {
                "threshold": round(float(threshold), 3),
                "coverage": round(coverage, 4),
                "accepted_accuracy": round(float(correct[accepted].mean()), 4),
            }
        )

    viable = [row for row in rows if row["coverage"] >= min_coverage]
    uncapped = max(viable, key=lambda row: row["threshold"]) if viable else None
    capped_rows = (
        [row for row in viable if row["threshold"] <= max_threshold] if viable else []
    )
    if capped_rows:
        chosen = max(capped_rows, key=lambda row: row["threshold"])
        coverage_target_met = True
    elif viable:
        # Every viable threshold was above the cap, so use the cap itself and
        # let the report show that coverage is whatever it is there.
        chosen = dict(uncapped) if uncapped else rows[0]
        chosen["threshold"] = max_threshold
        accepted = confidence >= max_threshold
        chosen["coverage"] = round(float(accepted.mean()), 4)
        chosen["accepted_accuracy"] = round(float(correct[accepted].mean()), 4)
        coverage_target_met = chosen["coverage"] >= min_coverage
    else:
        chosen = min(rows, key=lambda row: row["threshold"]) if rows else {
            "threshold": 0.5,
            "coverage": 0.0,
            "accepted_accuracy": 0.0,
        }
        coverage_target_met = False

    reaching_target = [
        row for row in rows if row["accepted_accuracy"] >= target_accuracy
    ]
    chosen = dict(chosen)
    chosen.update(
        {
            "min_coverage": min_coverage,
            "max_threshold": max_threshold,
            "uncapped_threshold_at_min_coverage": (
                uncapped["threshold"] if uncapped else None
            ),
            "coverage_target_met": coverage_target_met,
            "target_accepted_accuracy": target_accuracy,
            "reached_target_accuracy": chosen["accepted_accuracy"] >= target_accuracy,
            "lowest_threshold_at_target_accuracy": (
                reaching_target[0]["threshold"] if reaching_target else None
            ),
            "raw_accuracy_detected": round(float(correct.mean()), 4),
        }
    )
    return chosen


def build_model(
    keras,
    standardization: tuple[np.ndarray, np.ndarray] | None = None,
    weights: list[np.ndarray] | None = None,
):
    """88 -> 128 -> 64 -> 35. Small enough that size is not the gate.

    Standardisation is folded into the first dense layer so the exported graph
    accepts raw Contract 1 features. The fold must happen after `weights` are
    loaded; folding freshly initialised weights and then overwriting them would
    silently export a model that disagrees with the one just validated.
    """
    mean, std = standardization if standardization is not None else (
        np.zeros(88, dtype=np.float32),
        np.ones(88, dtype=np.float32),
    )
    inputs = keras.Input(shape=(88,), batch_size=1, name="features")
    # Folded standardisation keeps the external contract `[1, 88]` raw features.
    first = keras.layers.Dense(128, activation="relu", name="dense_1")(inputs)
    second = keras.layers.Dense(64, activation="relu", name="dense_2")(first)
    logits = keras.layers.Dense(len(LABELS), name="logits")(second)
    model = keras.Model(inputs=inputs, outputs=logits)
    if weights is not None:
        model.set_weights(weights)
    if standardization is not None:
        first_layer = model.get_layer("dense_1").get_weights()
        kernel = first_layer[0] / std[:, None]
        bias = first_layer[1] - (mean / std) @ first_layer[0]
        model.get_layer("dense_1").set_weights(
            [kernel.astype(np.float32), bias.astype(np.float32)]
        )
    return model


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", required=True, help="extraction directory")
    parser.add_argument("--out", required=True, help="output .tflite path")
    parser.add_argument("--epochs", type=int, default=60)
    parser.add_argument("--batch-size", type=int, default=256)
    parser.add_argument("--seed", type=int, default=20261127)
    parser.add_argument("--report", default="docs/models/signs_to_speech_v1_train.json")
    parser.add_argument("--max-threshold", type=float, default=0.90)
    parser.add_argument("--no-photometric", action="store_true")
    args = parser.parse_args(argv)

    manifest = load_manifest(args.input)
    features = load_features(args.input).reshape(-1, 88).astype(np.float32)
    hands = load_hands(args.input)
    if features.shape[0] != len(LABELS) * FRAMES_PER_CLASS:
        raise SystemExit(f"unexpected feature rows: {features.shape[0]}")

    # The test block is deliberately not loaded here.
    train_rows = _rows_for(TRAIN)
    val_rows = _rows_for(VAL)
    train_labels = np.repeat(np.arange(len(LABELS)), TRAIN[1] - TRAIN[0] + 1)
    val_labels = np.repeat(np.arange(len(LABELS)), VAL[1] - VAL[0] + 1)

    train_x = features[train_rows]
    val_x = features[val_rows]
    train_hands = hands[train_rows]
    val_hands = hands[val_rows]
    train_keep = train_hands > 0
    val_keep = val_hands > 0

    photo_x = None
    photo_labels = None
    photo_path = os.path.join(args.input, "photometric_features.npy")
    if not args.no_photometric and os.path.exists(photo_path):
        photo_raw = np.load(photo_path).reshape(-1, 88).astype(np.float32)
        photo_hands = np.load(os.path.join(args.input, "photometric_hands.npy"))
        expected_photo_rows = len(LABELS) * (TRAIN[1] - TRAIN[0] + 1)
        if photo_raw.shape[0] == expected_photo_rows:
            photo_labels_all = np.repeat(
                np.arange(len(LABELS)), TRAIN[1] - TRAIN[0] + 1
            )
            keep = photo_hands > 0
            photo_x = photo_raw[keep]
            photo_labels = photo_labels_all[keep]
        else:
            print(
                f"[train] ignoring photometric rows: {photo_raw.shape[0]} != "
                f"{expected_photo_rows}",
                file=sys.stderr,
            )

    print(
        f"[train] train {int(train_keep.sum())} detected + "
        f"{0 if photo_x is None else photo_x.shape[0]} photometric, "
        f"validation {int(val_keep.sum())} detected, "
        f"train misses {int((~train_keep).sum())}, "
        f"validation misses {int((~val_keep).sum())}",
        file=sys.stderr,
    )

    base_x = train_x[train_keep]
    base_y = train_labels[train_keep]
    if photo_x is not None:
        train_x_all = np.concatenate([base_x, photo_x])
        train_y_all = np.concatenate([base_y, photo_labels])
    else:
        train_x_all = base_x
        train_y_all = base_y
    val_x_kept = val_x[val_keep]
    val_y_kept = val_labels[val_keep]

    mean = train_x_all.mean(axis=0)
    std = train_x_all.std(axis=0)
    std[std < 1e-6] = 1.0

    import tensorflow as tf  # imported late so --help works without TF

    tf.keras.utils.set_random_seed(args.seed)
    rng = np.random.default_rng(args.seed)
    model = build_model(tf.keras)
    model.compile(
        optimizer=tf.keras.optimizers.Adam(1e-3),
        loss=tf.keras.losses.SparseCategoricalCrossentropy(from_logits=True),
        metrics=["accuracy"],
    )

    best_val = -1.0
    best_weights = None
    patience = 8
    stale = 0
    history: list[dict] = []
    epochs = args.epochs
    started = time.time()

    for epoch in range(epochs):
        augmented = augment(train_x_all, rng)
        # Standardise inside training only; the exported graph folds it away.
        normalised = (augmented - mean) / std
        order = rng.permutation(len(normalised))
        model.fit(
            normalised[order],
            train_y_all[order],
            batch_size=args.batch_size,
            epochs=1,
            verbose=0,
        )
        val_logits = model.predict(
            (val_x_kept - mean) / std, batch_size=512, verbose=0
        )
        val_accuracy = float(
            (_softmax(val_logits).argmax(axis=1) == val_y_kept).mean()
        )
        history.append({"epoch": epoch + 1, "val_accuracy": round(val_accuracy, 4)})
        print(
            f"[train] epoch {epoch + 1}: val accuracy {val_accuracy:.4f} "
            f"({time.time() - started:.0f}s)",
            file=sys.stderr,
            flush=True,
        )
        if val_accuracy > best_val:
            best_val = val_accuracy
            best_weights = [w.copy() for w in model.get_weights()]
            stale = 0
        else:
            stale += 1
            if stale >= patience:
                print(f"[train] early stop at epoch {epoch + 1}", file=sys.stderr)
                break

    if best_weights is None:
        raise SystemExit("training produced no weights")
    model.set_weights(best_weights)

    val_logits = model.predict((val_x_kept - mean) / std, batch_size=512, verbose=0)
    threshold = calibrate_threshold(
        val_logits, val_y_kept, max_threshold=args.max_threshold
    )

    # Export: identical architecture with standardisation folded in.
    export_model = build_model(tf.keras, standardization=(mean, std), weights=best_weights)
    float_logits = np.asarray(model.predict((val_x_kept - mean) / std, batch_size=512, verbose=0))
    folded_logits = np.asarray(export_model.predict(val_x_kept, batch_size=512, verbose=0))
    fold_error = float(np.abs(float_logits - folded_logits).max())

    converter = tf.lite.TFLiteConverter.from_keras_model(export_model)
    converter.optimizations = []
    tflite_bytes = converter.convert()
    os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
    with open(args.out, "wb") as handle:
        handle.write(tflite_bytes)

    # Verify the artefact, not the intent: shape and agreement with Keras.
    interpreter = tf.lite.Interpreter(model_content=tflite_bytes)
    interpreter.allocate_tensors()
    input_detail = interpreter.get_input_details()[0]
    output_detail = interpreter.get_output_details()[0]
    sample = val_x_kept[: min(256, len(val_x_kept))]
    tflite_logits = np.zeros((len(sample), len(LABELS)), dtype=np.float32)
    for index, row in enumerate(sample):
        interpreter.set_tensor(input_detail["index"], row.astype(np.float32).reshape(1, 88))
        interpreter.invoke()
        tflite_logits[index] = interpreter.get_tensor(output_detail["index"])[0]
    tflite_vs_keras = float(np.abs(tflite_logits - folded_logits[: len(sample)]).max())

    latency = []
    for row in sample:
        payload = row.astype(np.float32).reshape(1, 88)
        started_at = time.perf_counter()
        interpreter.set_tensor(input_detail["index"], payload)
        interpreter.invoke()
        _ = interpreter.get_tensor(output_detail["index"])
        latency.append((time.perf_counter() - started_at) * 1000.0)
    latency_array = np.array(latency)

    model_size = os.path.getsize(args.out)
    report = {
        "schema": 1,
        "model": args.out,
        "model_sha256": _sha256(args.out),
        "model_bytes": model_size,
        "labels": LABELS,
        "input": {
            "shape": [int(v) for v in input_detail["shape"]],
            "dtype": str(np.dtype(input_detail["dtype"]).name),
        },
        "output": {
            "shape": [int(v) for v in output_detail["shape"]],
            "dtype": str(np.dtype(output_detail["dtype"]).name),
        },
        "tensorflow": tf.__version__,
        "seed": args.seed,
        "split": {
            "rules": {
                "train": list(TRAIN),
                "gap_1": [800, 849],
                "validation": list(VAL),
                "gap_2": [1000, 1049],
                "test": [1050, 1199],
            },
            "train_rows": int(len(train_rows)),
            "train_detected": int(train_keep.sum()),
            "train_photometric_rows": 0 if photo_x is None else int(photo_x.shape[0]),
            "validation_rows": int(len(val_rows)),
            "validation_detected": int(val_keep.sum()),
            "train_misses": int((~train_keep).sum()),
            "validation_misses": int((~val_keep).sum()),
            "test_read": False,
        },
        "augmentation": {
            "mirror_handedness_swap": 0.5,
            "handedness_swap_without_mirror": 0.10,
            "rotation_degrees": [-15, 15],
            "scale": [0.90, 1.12],
            "joint_jitter_sigma": 0.012,
            "finger_chain_dropout": 0.06,
            "hand_dropout_two_hand_frames": 0.06,
            "photometric_variants": 0 if photo_x is None else int(photo_x.shape[0]),
        },
        "training": {
            "epochs_requested": args.epochs,
            "epochs_run": len(history),
            "batch_size": args.batch_size,
            "best_validation_accuracy_detected_only": round(best_val, 4),
            "history": history,
            "wall_seconds": round(time.time() - started, 1),
        },
        "threshold": threshold,
        "verification": {
            "fold_standardisation_max_abs_error": fold_error,
            "tflite_vs_keras_max_abs_error": tflite_vs_keras,
            "keras_accuracy": round(float(
                (_softmax(folded_logits).argmax(axis=1) == val_y_kept).mean()
            ), 4),
            "latency_ms_p50_host": round(float(np.percentile(latency_array, 50)), 3),
            "latency_ms_p95_host": round(float(np.percentile(latency_array, 95)), 3),
        },
        "training_input_sha256": _array_sha256(train_x_all),
    }

    report_path = args.report
    os.makedirs(os.path.dirname(os.path.abspath(report_path)), exist_ok=True)
    with open(report_path, "w", encoding="utf-8") as handle:
        json.dump(report, handle, indent=2)
        handle.write("\n")

    print(
        f"[train] wrote {args.out} ({model_size} bytes), "
        f"val acc {best_val:.4f} on detected frames, "
        f"threshold {threshold['threshold']} "
        f"(coverage {threshold['coverage']}, accepted acc "
        f"{threshold['accepted_accuracy']}), "
        f"tflite-vs-keras max err {tflite_vs_keras:.2e}",
        file=sys.stderr,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
