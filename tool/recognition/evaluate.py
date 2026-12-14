"""Evaluates the exported model on the held-out test block, exactly once.

    python -m tool.recognition.evaluate --input /tmp/signs-v1 \
        --model assets/models/signs_to_speech_v1.tflite \
        --train-report docs/models/signs_to_speech_v1_train.json

The threshold is read from the training report and never re-tuned here: the
plan freezes the threshold on validation before the test block is touched
(section 6). This script refuses to run twice against the same report file
unless `--force` is passed, and a forced re-read leaves a visible note. That is
the only honest way to keep "read once" meaningful.

Reported denominators are the plan's: 42,000 images in the inventory and 5,250
held-out images, including detector misses and rejections.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import time

import numpy as np

from tool.recognition.extract_mediapipe import FRAMES_PER_CLASS, LABELS
from tool.recognition.split import load_features, load_hands, load_manifest

TEST = (1050, 1199)
TRAIN = (0, 799)
VAL = (850, 999)
WINDOW = 9
WINDOW_STRIDE = 5


def _rows_for(frame_range: tuple[int, int]) -> np.ndarray:
    start, end = frame_range
    return np.concatenate(
        [
            np.arange(index * FRAMES_PER_CLASS + start, index * FRAMES_PER_CLASS + end + 1)
            for index in range(len(LABELS))
        ]
    )


def _softmax(logits: np.ndarray) -> np.ndarray:
    shifted = logits - logits.max(axis=1, keepdims=True)
    exp = np.exp(shifted)
    return exp / exp.sum(axis=1, keepdims=True)


def _interpret_all(interpreter, features: np.ndarray) -> np.ndarray:
    input_detail = interpreter.get_input_details()[0]
    output_detail = interpreter.get_output_details()[0]
    logits = np.zeros((len(features), len(LABELS)), dtype=np.float32)
    for index, row in enumerate(features):
        interpreter.set_tensor(input_detail["index"], row.astype(np.float32).reshape(1, 88))
        interpreter.invoke()
        logits[index] = interpreter.get_tensor(output_detail["index"])[0]
    return logits


def _confusion(predictions: np.ndarray, labels: np.ndarray) -> list[list[int]]:
    matrix = np.zeros((len(LABELS), len(LABELS)), dtype=np.int64)
    for predicted, actual in zip(predictions, labels):
        matrix[actual, predicted] += 1
    return matrix.tolist()


def _window_metrics(features: np.ndarray, hands: np.ndarray) -> dict:
    """Simulates the runtime's averaged held-pose window.

    A dwell window is the mean of consecutive Contract 1 vectors, which is what
    contracts.dart allows the recogniser to build. This is a measurement, not
    C's implementation: it exists so the model is not only validated on single
    frames that no user will ever produce.
    """
    per_class = features.reshape(len(LABELS), -1, 88)
    hands_per_class = hands.reshape(len(LABELS), -1)
    windows = []
    window_labels = []
    for class_index in range(len(LABELS)):
        block = per_class[class_index, TEST[0] : TEST[1] + 1]
        block_hands = hands_per_class[class_index, TEST[0] : TEST[1] + 1]
        for start in range(0, len(block) - WINDOW + 1, WINDOW_STRIDE):
            stop = start + WINDOW
            if block_hands[start:stop].sum() == 0:
                continue
            windows.append(block[start:stop].mean(axis=0))
            window_labels.append(class_index)
    windows = np.asarray(windows, dtype=np.float32)
    window_labels = np.asarray(window_labels)
    return {"features": windows, "labels": window_labels}


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", required=True, help="extraction directory")
    parser.add_argument("--model", required=True, help=".tflite asset")
    parser.add_argument("--train-report", required=True, help="training report JSON")
    parser.add_argument(
        "--report", default="docs/models/signs_to_speech_v1_evaluation.json"
    )
    parser.add_argument("--force", action="store_true", help="re-read the test block")
    parser.add_argument("--reason", default="", help="why a forced re-read happened")
    args = parser.parse_args(argv)

    if os.path.exists(args.report) and not args.force:
        with open(args.report, encoding="utf-8") as handle:
            existing = json.load(handle)
        if existing.get("test_read"):
            raise SystemExit(
                f"{args.report} already records a test-block read. The plan allows "
                "one read after threshold freeze; pass --force --reason '...' only "
                "if the previous run was invalid."
            )

    with open(args.train_report, encoding="utf-8") as handle:
        train_report = json.load(handle)
    threshold = float(train_report["threshold"]["threshold"])

    manifest = load_manifest(args.input)
    features = load_features(args.input).reshape(-1, 88).astype(np.float32)
    hands = load_hands(args.input)
    if features.shape[0] != len(LABELS) * FRAMES_PER_CLASS:
        raise SystemExit(f"unexpected feature rows: {features.shape[0]}")

    # Validation rows are used only to assert the threshold was frozen; the test
    # rows are the measurement.
    if train_report["threshold"].get("reached_target") is False:
        print(
            "[evaluate] warning: validation never reached the target accepted "
            "accuracy; the threshold is the best available and the report says so",
            file=sys.stderr,
        )

    test_rows = _rows_for(TEST)
    test_labels = np.repeat(np.arange(len(LABELS)), TEST[1] - TEST[0] + 1)
    test_x = features[test_rows]
    test_hands = hands[test_rows]

    import tensorflow as tf

    interpreter = tf.lite.Interpreter(model_path=args.model)
    interpreter.allocate_tensors()
    started = time.perf_counter()
    logits = _interpret_all(interpreter, test_x)
    inference_seconds = time.perf_counter() - started

    probs = _softmax(logits)
    confidence = probs.max(axis=1)
    predicted = probs.argmax(axis=1)
    detected = test_hands > 0
    accepted = detected & (confidence >= threshold)
    correct = predicted == test_labels

    total = len(test_labels)
    per_class = []
    for class_index, label in enumerate(LABELS):
        mask = test_labels == class_index
        class_detected = mask & detected
        class_accepted = mask & accepted
        per_class.append(
            {
                "label": label,
                "frames": int(mask.sum()),
                "detector_misses": int((mask & ~detected).sum()),
                "two_hand_frames": int((test_hands[mask] == 2).sum()),
                "detected": int(class_detected.sum()),
                "accepted": int(class_accepted.sum()),
                "correct_accepted": int((mask & accepted & correct).sum()),
                "recall_end_to_end": round(
                    float((mask & accepted & correct).sum() / mask.sum()), 4
                ),
                "recall_detected": round(
                    float((class_detected & correct).sum() / max(1, class_detected.sum())), 4
                ),
                "recall_accepted": round(
                    float((class_accepted & correct).sum() / max(1, class_accepted.sum())), 4
                ),
            }
        )

    # Runtime-like averaged windows.
    windows = _window_metrics(features, hands)
    window_logits = _interpret_all(interpreter, windows["features"])
    window_probs = _softmax(window_logits)
    window_predicted = window_probs.argmax(axis=1)
    window_confidence = window_probs.max(axis=1)
    window_accepted = window_confidence >= threshold
    window_correct = window_predicted == windows["labels"]

    latency = []
    for row in test_x[:300]:
        payload = row.astype(np.float32).reshape(1, 88)
        input_detail = interpreter.get_input_details()[0]
        started_at = time.perf_counter()
        interpreter.set_tensor(input_detail["index"], payload)
        interpreter.invoke()
        _ = interpreter.get_tensor(interpreter.get_output_details()[0]["index"])
        latency.append((time.perf_counter() - started_at) * 1000.0)
    latency_array = np.array(latency)

    confusion_detected = _confusion(predicted[detected], test_labels[detected])
    confusion_accepted = _confusion(predicted[accepted], test_labels[accepted])

    report = {
        "schema": 1,
        "model": args.model,
        "model_sha256": train_report.get("model_sha256"),
        "test_read": True,
        "test_read_at_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "forced_reread": bool(args.force),
        "forced_reason": args.reason,
        "threshold_frozen": threshold,
        "threshold_source": args.train_report,
        "split": {
            "train": list(TRAIN),
            "validation": list(VAL),
            "test": list(TEST),
            "inventory_denominator": len(LABELS) * FRAMES_PER_CLASS,
            "held_out_denominator": total,
        },
        "denominators": {
            "inventory_images": len(LABELS) * FRAMES_PER_CLASS,
            "held_out_images": int(total),
            "detected_images": int(detected.sum()),
            "accepted_images": int(accepted.sum()),
            "detector_misses": int((~detected).sum()),
        },
        "headline": {
            "coverage": round(float(accepted.mean()), 4),
            "detector_coverage": round(float(detected.mean()), 4),
            "accuracy_all_held_out": round(float(correct.mean()), 4),
            "accuracy_detected": round(
                float(correct[detected].mean()) if detected.any() else 0.0, 4
            ),
            "accuracy_accepted": round(
                float(correct[accepted].mean()) if accepted.any() else 0.0, 4
            ),
            "correct_accepted": int((accepted & correct).sum()),
            "accepted_wrong": int((accepted & ~correct).sum()),
        },
        "window": {
            "frames_per_window": WINDOW,
            "stride": WINDOW_STRIDE,
            "windows": int(len(windows["labels"])),
            "coverage": round(float(window_accepted.mean()), 4),
            "accuracy_all_windows": round(float(window_correct.mean()), 4),
            "accuracy_accepted": round(
                float(window_correct[window_accepted].mean())
                if window_accepted.any()
                else 0.0,
                4,
            ),
        },
        "per_class": per_class,
        "confusion_detected": confusion_detected,
        "confusion_accepted": confusion_accepted,
        "latency_ms_host": {
            "p50": round(float(np.percentile(latency_array, 50)), 3),
            "p95": round(float(np.percentile(latency_array, 95)), 3),
            "note": "host interpreter on macOS arm64, not a device measurement",
        },
        "not_measured": {
            "false_accepted_events_per_minute": (
                "no separately labelled non-signing video is available, so the "
                "false-accept rate is unmeasured; confidence rejection is not "
                "evidence of a negative-class detector"
            ),
            "signer_disjoint_accuracy": (
                "the corpus has one signer; no signer-disjoint score exists"
            ),
            "device_latency": "no Android/iOS device was available to this agent",
        },
        "host_inference_seconds": round(inference_seconds, 2),
    }

    os.makedirs(os.path.dirname(os.path.abspath(args.report)), exist_ok=True)
    with open(args.report, "w", encoding="utf-8") as handle:
        json.dump(report, handle, indent=2)
        handle.write("\n")

    print(
        f"[evaluate] held-out {total}: coverage {report['headline']['coverage']}, "
        f"accepted accuracy {report['headline']['accuracy_accepted']}, "
        f"all-frame accuracy {report['headline']['accuracy_all_held_out']}, "
        f"detector misses {report['denominators']['detector_misses']}, "
        f"windows {report['window']['windows']} acc "
        f"{report['window']['accuracy_accepted']} -> {args.report}",
        file=sys.stderr,
    )
    for entry in per_class:
        print(
            f"  {entry['label']:>2}: accepted {entry['accepted']}/150, "
            f"end-to-end recall {entry['recall_end_to_end']}, "
            f"misses {entry['detector_misses']}",
            file=sys.stderr,
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
