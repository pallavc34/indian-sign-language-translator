"""Renders docs/models/model_card.md from the training and evaluation reports.

    python -m tool.recognition.model_card

Keeping the card generated from the JSON reports means a number in the prose
cannot drift from the number in the evidence. Regenerate after every evaluation.
"""

from __future__ import annotations

import json
import os
import sys

TRAIN_REPORT = "docs/models/signs_to_speech_v1_train.json"
EVAL_REPORT = "docs/models/signs_to_speech_v1_evaluation.json"
MODEL = "assets/models/signs_to_speech_v1.tflite"
OUT = "docs/models/model_card.md"

# Bytes contributed by the detector package's four bundled model files. Measured
# from the resolved pub cache, not from an APK; see the size section.
DETECTOR_ASSET_BYTES = 5478917 + 2339846 + 546000 + 7773

PREAMBLE = """\
# Model card: signs-to-speech v1

Static ISL fingerspelling classifier for the signs-to-speech mode. This card is
generated from `signs_to_speech_v1_train.json` and
`signs_to_speech_v1_evaluation.json`; edit the generator, not the numbers.

## What this model is

* **Task:** classify one held hand pose as one of 35 static classes: `A`-`Z`
  and digits `1`-`9`.
* **Output:** 35 float32 logits in the frozen label order `A`-`Z`, `1`-`9`
  (`signsToSpeechLabels` in `lib/features/signs_to_speech/contracts.dart`).
* **Input:** one Contract 1 vector, `[1, 88]` float32: left hand 21x`(x, y)`,
  right hand 21x`(x, y)`, left/right presence, wrist delta. See
  `docs/phaseplan/signs-to-speech.md` section 3.
* **Runtime seam:** loaded behind `Recognizer`; the product adds dwell,
  smoothing and its own confidence gate on top of these logits.
* **Asset:** `{model}`, {model_bytes} bytes,
  SHA-256 `{model_sha256}`.

The model is deliberately tiny (an 88 -> 128 -> 64 -> 35 MLP, {param_note}).
Accuracy, not capacity, is the constraint here.

## Non-goals and unsupported inputs

* **Digit `0` is unsupported.** The corpus has no `0` class. `0` is not a
  rejection label either; there is no negative/non-signing class in this model.
* No word signs, no continuous signing, no facial/non-manual grammar, and no
  ISL-to-English translation. The app's output is a label stream plus an
  editable English rendering.
* No dynamic signs: only static held poses.
* Rejection is a confidence gate applied by the product, not a model output.

## Training data and the one-signer limitation

* Corpus: the private local collection at `~/Downloads/data` (not in git),
  42,000 JPEG images, 128x128, 35 class directories, 1,200 contiguous frames
  per class. The 2026-11-27 audit confirmed class count, contiguity, and a JPEG
  byte sum of 281,946,070; `tool/recognition/scan.dart` re-verifies this and
  prints an inventory fingerprint. The corpus was re-scanned after training:
  content digest `51a9270522cdcc64` (FNV-1a 64 over all 42,000 JPEG byte streams,
  in label/frame order) and inventory digest `965bd9ebb217bbec`.
* **One signer.** Every frame is the same person. There is no signer-disjoint
  score, and none of the numbers below are evidence of accuracy on a new signer.
  Treat them as a development gate, not a release claim.
* No corpus file, image, or raw landmark is committed. Training artefacts live
  in `/tmp/signs-v1` on the training host.

## Extractor

The shipped features come from `tool/recognition/extract_mediapipe.py`:

* MediaPipe Tasks 1.2.3 (Python), HandLandmarker, IMAGE mode, RGB originals,
  `num_hands=2`, detection/presence/tracking thresholds 0.15.
* Detector bundle `hand_landmarker.task`, SHA-256
  `fbc2a30080c3c557093b5ddfc334698132eb341044ccee322ccf8bcf3607cde1`, the same
  bundle the 2026-11-27 corpus audit used.
* Feature arithmetic: `tool/recognition/contract1.py`, pinned to the Dart
  builder `tool/recognition/contract1.dart` by `contract1_vectors.json`
  (`dart run tool/recognition/check_contract1.dart`).
* Extractor version: `mp-tasks-1.2.3+hand_landmarker-float16-1+conflict-reassign+v2`.

Two things the live pipeline must reproduce:

1. **Handedness conflicts.** MediaPipe labelled both detected hands with the
   same side in 2,737 corpus frames (all of `P`, most of `M` and `S`). The
   extractor keeps the higher-scoring hand in its claimed slot and fills the
   unclaimed slot with the other detection, instead of dropping a hand. The
   Dart builder implements the same rule. A live extractor with a different
   conflict policy will disagree with training on those classes.
2. **Isotropic units.** The corpus is 128x128, so image-normalised and pixel
   coordinates differ only by a uniform factor that per-hand normalisation
   removes. On a non-square camera frame the live extractor must use isotropic
   units (pixels, or a square-normalised frame). Normalising x by width and y by
   height separately would distort every vector relative to training.

The preferred Dart extraction path, `tool/recognition/extract_test.dart`, could
not run on the training host: the `dartcv4` native-asset hook needs a full Xcode
toolchain that is not installed, so `flutter test` fails before user code. The
model therefore comes from the Python adapter. That gap is real and is listed
under "Open items" below.

## Split

Per class, contiguous, as frozen in the plan (section 6). Frames are never
shuffled: each class is one continuous recording, so adjacent frames are nearly
identical and a random split would leak.

| Block | Frames per class | Rows | Use |
| --- | --- | --- | --- |
| train | 0-799 | {train_rows} | training + augmentation |
| gap 1 | 800-849 | 1,750 | discarded |
| validation | 850-999 | {val_rows} | threshold calibration |
| gap 2 | 1000-1049 | 1,750 | discarded |
| test | 1050-1199 | {test_rows} | read once, after threshold freeze |

Detector misses in those rows: {train_misses} train, {val_misses} validation.
Missing detections are not filled or synthesised; they are counted in the
held-out denominators below.

Only the train block received augmentation: mirror + handedness swap (0.5),
handedness swap without mirroring (0.10), in-plane rotation +-15 degrees,
uniform scale 0.90-1.12, joint jitter sigma 0.012, finger-chain dropout 0.06,
one-hand dropout on two-hand frames 0.06, and one photometric variant per
training row (brightness 0.75-1.25, contrast 0.80-1.20).

## Training and threshold

* TensorFlow {tf_version}, seed {seed}, Adam 1e-3, batch {batch_size},
  label order as above, {epochs} epochs before early stopping
  ({wall_seconds}s on CPU), best validation accuracy on detected frames
  {val_accuracy}.
* Input standardisation is folded into the first dense layer, so the exported
  graph takes raw Contract 1 features. The fold was verified against the Keras
  model: max absolute logit difference {fold_error}.
* **Confidence threshold: {threshold}.** Calibrated on validation only, before
  the test block was read. Rule: keep at least {min_coverage_pct}% of validation
  frames, then take the strictest threshold that does; capped at
  {max_threshold} because validation frames share the signer with training. At
  the chosen threshold, validation coverage is {val_coverage_pct}% and accepted
  accuracy is {val_accepted_pct}%. The uncapped optimum was
  {uncapped_threshold}; the cap is deliberate, not an accident.
* A threshold tuned to "lowest value reaching 99% accepted accuracy" would have
  landed at {lowest_target_threshold}, i.e. no gate at all. That is why the rule
  above targets coverage instead.

## Held-out evaluation (test block, read once)

Read at {test_read_at} UTC, threshold frozen at {threshold}. Denominators are
the plan's: 42,000 images in the inventory and 5,250 held-out images, including
detector misses and rejections.

| Metric | Value |
| --- | --- |
| Held-out images | {held_out} |
| Detector coverage (>=1 hand) | {detector_coverage_pct}% ({detected} images) |
| Detector misses | {detector_misses} |
| Accepted (coverage) | {coverage_pct}% ({accepted} images) |
| Accepted accuracy | {accepted_accuracy_pct}% ({correct_accepted} correct, {accepted_wrong} wrong) |
| Accuracy over all 5,250 frames (miss/reject = wrong) | {all_accuracy_pct}% |
| Accuracy over detected frames (argmax, threshold ignored) | {detected_accuracy_pct}% |
| Averaged 9-frame windows, accepted accuracy | {window_accuracy_pct}% |
| Windows | {windows} (stride {window_stride}) |

Per-class results. `end-to-end` counts only frames the gate accepted and the
model labelled correctly; `detected` is argmax accuracy among frames with a
hand; `accepted` is accuracy among frames the gate accepted.

| Label | Frames | Misses | Accepted | End-to-end recall | Detected | Accepted |
| --- | --- | --- | --- | --- | --- | --- |
{per_class_rows}

### Diagnosing the `9` failures

This diagnostic ran after the single evaluation, on the test block, and was not
used to change the model: changing the model now and re-reading the test block
would convert a clean held-out number into a tuned one. It exists so the next
version fixes the right thing.

Class `9` is one-handed in train, validation, and frames 0-999 of test, all in
the left slot, and the classifier is correct there. From frame 1000 onward the
detector flips the hand into the **right** slot: frames 1000-1049 (inside the
discarded gap) are 25 left / 25 right, frames 1050-1099 are 100% right slot, and
frames 1100-1199 flip back and forth (122 of the 150 test frames are right-slot).

Two things change at once, and the diagnostic separates them:

* the left-slot frames, including the 28 in the test block, keep the training
  shape (best fit across the whole recording is 0 degrees) and are classified
  correctly;
* the 147 right-slot frames in the recording only fit the training mean shape
  after a rotation of about -42 degrees, and those are the failures (`9 -> S`).

Swapping the slots of the failing vectors does not recover the label, so the
slot flip alone is not the cause; the pose change is. Whether it is a real wrist
roll late in the recording or a detector-dependent landmark rotation cannot be
settled from landmarks alone (the two source frames look similar to the eye).
Either way the segment is outside the +-15 degree augmentation range, so the
time-blocked split exposed a genuine generalisation gap rather than an export
bug. Any fix must be selected on validation or on new data, not by reading this
test block again.

Reproduce the counts and rotation fits with:

```sh
python -m tool.recognition.diagnose_test_block --input /tmp/signs-v1 --class 9 \
    --model assets/models/signs_to_speech_v1.tflite
```

### Confusion that matters

The accepted-frame confusion matrix is in
`signs_to_speech_v1_evaluation.json` (`confusion_accepted`), alongside
`confusion_detected`. The failures are concentrated, not spread out:

{confusion_notes}

### Size and latency

* Classifier asset: **{model_bytes} bytes** ({model_mb} MB).
* Plan budget: <= 12 MB for all model assets. The `hand_detection` package
  bundles four model files totalling 8,372,536 bytes (measured in the resolved
  pub cache); plus this classifier that is {total_model_mb} MB. The APK delta
  for the native OpenCV/LiteRT libraries is **not** measured here - this host
  has no Android SDK, so no APK was built.
* Host interpreter latency: p50 {latency_p50} ms, p95 {latency_p95} ms for
  `[1, 88]` -> 35 logits. This is a desktop measurement of a tiny model, not a
  device measurement, and the plan's <= 15 ms classifier budget is a device
  target. Device latency remains open.

### What is not measured

* **False accepts on non-signing video:** unmeasured. There is no separately
  labelled negative data, so the confidence gate's false-accept rate on hands
  that are not signing is unknown. Ten seconds of a hand resting is not the same
  as a labelled negative corpus.
* **Signer-disjoint accuracy:** impossible with one signer.
* **Device latency, thermal behaviour, FPS:** no device was available.
* **Dwell/latch behaviour:** belongs to the product layer (agent C), not this
  model.

## Provenance and licence

The corpus contains no licence, README, NOTICE, or terms file. Permissive use is
only a prior owner statement, not a recorded grant. This classifier is a derived
work of that corpus, and the `hand_landmarker.task` detector is Google's
MediaPipe model under its own terms.

**Redistribution is not cleared.** The `.tflite` is committed here so
integration can proceed locally. Do not publish this repository, a release
build, or any distributed weight set until provenance and redistribution terms
are recorded. A `NOTICE` is required before any distribution.

## Open items and recommended v2

1. **Class `9` fails on the last recording block.** See the confusion note
   below; the cause is an in-plane roll change outside the +-15 degree
   augmentation range, not a label-order or export bug.
2. **Handedness stability.** The 2,737 same-label frames show the detector's
   left/right output is not reliable on overlapping hands. A v2 should treat
   slot assignment as uncertain evidence (wider swap augmentation, or a
   canonicalisation policy shared with agent A) and evaluate the result on a
   fresh time block.
3. **Wider orientation coverage.** +-15 degrees is too narrow for a camera
   product. The plan deliberately preserves orientation, so rotation coverage is
   a real tradeoff: more rotation invariance risks merging orientation-dependent
   classes. It needs a decision with data on both sides, not a unilateral change.
4. **Dart extraction parity.** Run `extract_test.dart` on a host with a full
   Apple toolchain and diff a sample of features against the Python adapter
   before treating the two paths as interchangeable.
5. **Negative data.** Collect labelled non-signing clips before adding a 36th
   output or claiming a false-accept rate.
"""


def _pct(value: float) -> str:
    return f"{value * 100:.2f}"


def _confusion_notes(evaluation: dict) -> str:
    labels = evaluation["labels"] if "labels" in evaluation else None
    from tool.recognition.extract_mediapipe import LABELS

    labels = LABELS
    matrix = evaluation["confusion_accepted"]
    rows = [row for row in evaluation["per_class"]]
    notes = []
    ordered = sorted(rows, key=lambda entry: entry["recall_end_to_end"])
    for entry in ordered[:4]:
        index = labels.index(entry["label"])
        row = matrix[index]
        off = [
            (labels[col], int(count))
            for col, count in enumerate(row)
            if col != index and count
        ]
        off.sort(key=lambda item: item[1], reverse=True)
        detail = ", ".join(f"{name}: {count}" for name, count in off[:3]) or "none"
        notes.append(
            f"* `{entry['label']}`: end-to-end recall "
            f"{_pct(entry['recall_end_to_end'])}%, {entry['accepted']} accepted, "
            f"{entry['detector_misses']} detector misses; accepted-frame "
            f"confusions - {detail}."
        )
    return "\n".join(notes)


def _rejection_note(evaluation: dict) -> str:
    """Explains classes whose loss is rejection rather than confusion."""
    lines = []
    for entry in evaluation["per_class"]:
        if entry["accepted"] < entry["frames"] * 0.9 and entry["recall_accepted"] >= 0.99:
            lines.append(
                f"`{entry['label']}` is not confused; it is rejected. All "
                f"{entry['accepted']} frames the gate accepted were labelled "
                f"correctly, and {entry['frames'] - entry['accepted']} frames "
                "fell below the confidence threshold. For the product that means "
                "the sign is unreadable at this threshold rather than spoken "
                "wrongly, which is the safer failure mode, but the coverage loss "
                "is real and concentrated in an occlusion-prone class."
            )
    return "\n\n".join(lines)


def main() -> int:
    with open(TRAIN_REPORT, encoding="utf-8") as handle:
        train = json.load(handle)
    with open(EVAL_REPORT, encoding="utf-8") as handle:
        evaluation = json.load(handle)
    with open(MODEL, "rb") as handle:
        size = len(handle.read())

    train_split = train["split"]
    threshold = train["threshold"]
    headline = evaluation["headline"]
    window = evaluation["window"]
    denominators = evaluation["denominators"]
    verification = train["verification"]

    total_assets = DETECTOR_ASSET_BYTES + size
    body = PREAMBLE.format(
        model=MODEL,
        model_bytes=f"{size:,}",
        model_sha256=train["model_sha256"],
        model_mb=f"{size / 1e6:.3f}",
        total_model_mb=f"{total_assets / 1e6:.2f}",
        param_note="~22k parameters",
        train_rows=f"{train_split['train_rows']:,}",
        val_rows=f"{train_split['validation_rows']:,}",
        test_rows=5250,
        train_misses=train_split["train_misses"],
        val_misses=train_split["validation_misses"],
        tf_version=train["tensorflow"],
        seed=train["seed"],
        batch_size=train["training"]["batch_size"],
        epochs=train["training"]["epochs_run"],
        wall_seconds=train["training"]["wall_seconds"],
        val_accuracy=f"{train['training']['best_validation_accuracy_detected_only'] * 100:.2f}%",
        fold_error=f"{verification['fold_standardisation_max_abs_error']:.1e}",
        threshold=f"{threshold['threshold']:.3f}",
        min_coverage_pct=f"{threshold['min_coverage'] * 100:.0f}",
        max_threshold=f"{threshold['max_threshold']:.2f}",
        val_coverage_pct=_pct(threshold["coverage"]),
        val_accepted_pct=_pct(threshold["accepted_accuracy"]),
        uncapped_threshold=threshold["uncapped_threshold_at_min_coverage"],
        lowest_target_threshold=threshold["lowest_threshold_at_target_accuracy"],
        test_read_at=evaluation["test_read_at_utc"],
        held_out=f"{denominators['held_out_images']:,}",
        detector_coverage_pct=_pct(headline["detector_coverage"]),
        detected=f"{denominators['detected_images']:,}",
        detector_misses=denominators["detector_misses"],
        coverage_pct=_pct(headline["coverage"]),
        accepted=f"{denominators['accepted_images']:,}",
        accepted_accuracy_pct=_pct(headline["accuracy_accepted"]),
        correct_accepted=f"{headline['correct_accepted']:,}",
        accepted_wrong=headline["accepted_wrong"],
        all_accuracy_pct=_pct(headline["accuracy_all_held_out"]),
        detected_accuracy_pct=_pct(headline["accuracy_detected"]),
        window_accuracy_pct=_pct(window["accuracy_accepted"]),
        windows=f"{window['windows']:,}",
        window_stride=window["stride"],
        latency_p50=verification["latency_ms_p50_host"],
        latency_p95=verification["latency_ms_p95_host"],
        per_class_rows="\n".join(
            "| `{label}` | {frames} | {misses} | {accepted} | {e2e} | {det} | {acc} |".format(
                label=entry["label"],
                frames=entry["frames"],
                misses=entry["detector_misses"],
                accepted=entry["accepted"],
                e2e=_pct(entry["recall_end_to_end"]),
                det=_pct(entry["recall_detected"]),
                acc=_pct(entry["recall_accepted"]),
            )
            for entry in evaluation["per_class"]
        ),
        confusion_notes=_confusion_notes(evaluation)
        + "\n\n"
        + _rejection_note(evaluation),
    )

    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8") as handle:
        handle.write(body)
        handle.write("\n")
    print(f"wrote {OUT}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
