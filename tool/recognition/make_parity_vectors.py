"""Emits the committed TFLite parity fixture.

    python -m tool.recognition.make_parity_vectors

Inputs are Contract 1 vectors: the synthetic cases already committed in
contract1_vectors.json (so no private corpus data is needed) plus deterministic
edge and pseudo-random vectors. Expected outputs come from the exported model's
own interpreter, so the Dart test in parity_test.dart is checking that the
shipped asset produces the same numbers on device as on the host.

Regenerate this file whenever the model changes; the parity test compares the
asset's SHA-256 with the one recorded here, so a stale fixture fails rather than
silently drifting.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os

import numpy as np

from tool.recognition.extract_mediapipe import LABELS

# Same graph, different float32 accumulation order and delegate kernels. The
# tolerance is tight enough to catch a re-export or label-order mistake and wide
# enough not to fail on the last bit.
TOLERANCE = 2e-4
SEED = 20261127
RANDOM_VECTORS = 6


def _sha256(path: str) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _contract_fixture_vectors(fixture_path: str) -> list[tuple[str, np.ndarray]]:
    with open(fixture_path, encoding="utf-8") as handle:
        fixture = json.load(handle)
    vectors = []
    for case in fixture["cases"]:
        name = f"contract1/{case['name']}"
        vectors.append((name, np.asarray(case["expected"]["values"], dtype=np.float32)))
    return vectors


def _random_vectors() -> list[tuple[str, np.ndarray]]:
    """Plausible-but-made-up vectors: one or two random hands, Contract 1 rules."""
    rng = np.random.default_rng(SEED)
    vectors = []
    for index in range(RANDOM_VECTORS):
        vector = np.zeros(88, dtype=np.float32)
        hand_count = 1 if index % 3 == 0 else 2
        palms = []
        wrists = []
        for slot in range(hand_count):
            # Palm length is the wrist -> middle-MCP distance; keep it clearly
            # above the degenerate threshold.
            palm = float(rng.uniform(0.12, 0.45))
            root = rng.uniform(-0.2, 0.2, size=(21, 2)).astype(np.float64)
            root[0] = rng.uniform(-0.5, 0.5, size=2)
            root[9] = root[0] + np.array([0.0, -palm])
            offset = 0 if slot == 0 else 42
            vector[offset : offset + 42] = (root - root[0]).reshape(-1).astype(np.float32)
            palms.append(palm)
            wrists.append(root[0])
        if hand_count == 2:
            vector[84] = 1.0
            vector[85] = 1.0
            delta = (wrists[1] - wrists[0]) / (sum(palms) / 2)
            vector[86] = delta[0]
            vector[87] = delta[1]
        elif index % 2 == 0:
            vector[84] = 1.0
        else:
            vector[85] = 1.0
        vectors.append((f"random/{index}", vector))
    return vectors


def _edge_vectors() -> list[tuple[str, np.ndarray]]:
    zeros = np.zeros(88, dtype=np.float32)
    single = zeros.copy()
    single[0:42] = np.linspace(-2.0, 2.0, 42, dtype=np.float32)
    single[84] = 1.0
    wide = single.copy()
    wide[42:84] = np.linspace(2.0, -2.0, 42, dtype=np.float32)
    wide[85] = 1.0
    wide[86] = 3.5
    wide[87] = -1.25
    return [
        ("edge/all-zeros", zeros),
        ("edge/left-only", single),
        ("edge/two-hands-wide", wide),
    ]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model", default="assets/models/signs_to_speech_v1.tflite")
    parser.add_argument("--out", default="tool/recognition/parity_vectors.json")
    parser.add_argument("--contract-fixture", default="tool/recognition/contract1_vectors.json")
    args = parser.parse_args(argv)

    import tensorflow as tf

    interpreter = tf.lite.Interpreter(model_path=args.model)
    interpreter.allocate_tensors()
    input_detail = interpreter.get_input_details()[0]
    output_detail = interpreter.get_output_details()[0]

    cases = (
        _contract_fixture_vectors(args.contract_fixture)
        + _edge_vectors()
        + _random_vectors()
    )

    outputs = []
    for name, vector in cases:
        interpreter.set_tensor(input_detail["index"], vector.reshape(1, 88))
        interpreter.invoke()
        logits = interpreter.get_tensor(output_detail["index"])[0].astype(np.float32)
        outputs.append(
            {
                "name": name,
                "input": [round(float(value), 7) for value in vector],
                "expected_logits": [round(float(value), 6) for value in logits],
                "expected_argmax": int(np.argmax(logits)),
                "expected_label": LABELS[int(np.argmax(logits))],
            }
        )

    # Run every case twice: a fixture is only useful if the asset is
    # deterministic. The second pass also catches XNNPACK workspace reuse bugs.
    for case, original in zip(cases, outputs):
        interpreter.set_tensor(input_detail["index"], case[1].reshape(1, 88))
        interpreter.invoke()
        logits = interpreter.get_tensor(output_detail["index"])[0]
        delta = float(np.abs(logits - np.asarray(original["expected_logits"], dtype=np.float32)).max())
        if delta > TOLERANCE:
            raise SystemExit(f"non-deterministic output for {case[0]}: {delta}")

    payload = {
        "schema": 1,
        "note": (
            "Generated by tool/recognition/make_parity_vectors.py from the "
            "exported model and synthetic Contract 1 inputs. No corpus data."
        ),
        "model": args.model,
        "model_sha256": _sha256(args.model),
        "model_bytes": os.path.getsize(args.model),
        "input": {
            "shape": [int(v) for v in input_detail["shape"]],
            "dtype": str(np.dtype(input_detail["dtype"]).name),
        },
        "output": {
            "shape": [int(v) for v in output_detail["shape"]],
            "dtype": str(np.dtype(output_detail["dtype"]).name),
        },
        "labels": LABELS,
        "tolerance": TOLERANCE,
        "cases": outputs,
    }

    os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
    with open(args.out, "w", encoding="utf-8") as handle:
        json.dump(payload, handle, indent=2)
        handle.write("\n")
    print(
        f"wrote {args.out}: {len(outputs)} cases, model {payload['model_bytes']} bytes, "
        f"sha256 {payload['model_sha256'][:16]}..."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
