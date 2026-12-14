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
* **Local asset (not committed):** `assets/models/signs_to_speech_v1.tflite`,
  89,600 bytes, SHA-256
  `b55e1c8a6208ba095207fc81c6d57422f1d95ece1937d38904d9d5571450c92b`.
  Public checkouts build without it and expose the explicit unavailable
  recognizer state; no model-accuracy claim is made in that build.

The model is deliberately tiny (an 88 -> 128 -> 64 -> 35 MLP, ~22k parameters).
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

The local model features come from `tool/recognition/extract_mediapipe.py`:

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
| train | 0-799 | 28,000 | training + augmentation |
| gap 1 | 800-849 | 1,750 | discarded |
| validation | 850-999 | 5,250 | threshold calibration |
| gap 2 | 1000-1049 | 1,750 | discarded |
| test | 1050-1199 | 5250 | read once, after threshold freeze |

Detector misses in those rows: 22 train, 0 validation.
Missing detections are not filled or synthesised; they are counted in the
held-out denominators below.

Only the train block received augmentation: mirror + handedness swap (0.5),
handedness swap without mirroring (0.10), in-plane rotation +-15 degrees,
uniform scale 0.90-1.12, joint jitter sigma 0.012, finger-chain dropout 0.06,
one-hand dropout on two-hand frames 0.06, and one photometric variant per
training row (brightness 0.75-1.25, contrast 0.80-1.20).

## Training and threshold

* TensorFlow 2.21.0, seed 20261127, Adam 1e-3, batch 256,
  label order as above, 23 epochs before early stopping
  (8.5s on CPU), best validation accuracy on detected frames
  99.98%.
* Input standardisation is folded into the first dense layer, so the exported
  graph takes raw Contract 1 features. The fold was verified against the Keras
  model: max absolute logit difference 1.2e-04.
* **Confidence threshold: 0.900.** Calibrated on validation only, before
  the test block was read. Rule: keep at least 95% of validation
  frames, then take the strictest threshold that does; capped at
  0.90 because validation frames share the signer with training. At
  the chosen threshold, validation coverage is 98.19% and accepted
  accuracy is 99.98%. The uncapped optimum was
  0.985; the cap is deliberate, not an accident.
* A threshold tuned to "lowest value reaching 99% accepted accuracy" would have
  landed at 0.05, i.e. no gate at all. That is why the rule
  above targets coverage instead.

## Held-out evaluation (test block, read once)

Read at 2026-11-27T17:41:55Z UTC, threshold frozen at 0.900. Denominators are
the plan's: 42,000 images in the inventory and 5,250 held-out images, including
detector misses and rejections.

| Metric | Value |
| --- | --- |
| Held-out images | 5,250 |
| Detector coverage (>=1 hand) | 99.81% (5,240 images) |
| Detector misses | 10 |
| Accepted (coverage) | 97.16% (5,101 images) |
| Accepted accuracy | 98.69% (5,034 correct, 67 wrong) |
| Accuracy over all 5,250 frames (miss/reject = wrong) | 97.37% |
| Accuracy over detected frames (argmax, threshold ignored) | 97.56% |
| Averaged 9-frame windows, accepted accuracy | 99.00% |
| Windows | 1,015 (stride 5) |

Per-class results. `end-to-end` counts only frames the gate accepted and the
model labelled correctly; `detected` is argmax accuracy among frames with a
hand; `accepted` is accuracy among frames the gate accepted.

| Label | Frames | Misses | Accepted | End-to-end recall | Detected | Accepted |
| --- | --- | --- | --- | --- | --- | --- |
| `A` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `B` | 150 | 0 | 149 | 99.33 | 100.00 | 100.00 |
| `C` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `D` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `E` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `F` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `G` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `H` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `I` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `J` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `K` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `L` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `M` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `N` | 150 | 0 | 88 | 58.67 | 100.00 | 100.00 |
| `O` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `P` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `Q` | 150 | 9 | 138 | 92.00 | 99.29 | 100.00 |
| `R` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `S` | 150 | 1 | 135 | 89.33 | 96.64 | 99.26 |
| `T` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `U` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `V` | 150 | 0 | 149 | 99.33 | 100.00 | 100.00 |
| `W` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `X` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `Y` | 150 | 0 | 149 | 99.33 | 100.00 | 100.00 |
| `Z` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `1` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `2` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `3` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `4` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `5` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `6` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `7` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `8` | 150 | 0 | 150 | 100.00 | 100.00 | 100.00 |
| `9` | 150 | 0 | 93 | 18.00 | 18.67 | 29.03 |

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
python -m tool.recognition.diagnose_test_block --input /tmp/signs-v1 --class 9     --model assets/models/signs_to_speech_v1.tflite
```

### Confusion that matters

The accepted-frame confusion matrix is in
`signs_to_speech_v1_evaluation.json` (`confusion_accepted`), alongside
`confusion_detected`. The failures are concentrated, not spread out:

* `9`: end-to-end recall 18.00%, 93 accepted, 0 detector misses; accepted-frame confusions - S: 66.
* `N`: end-to-end recall 58.67%, 88 accepted, 0 detector misses; accepted-frame confusions - none.
* `S`: end-to-end recall 89.33%, 135 accepted, 1 detector misses; accepted-frame confusions - F: 1.
* `Q`: end-to-end recall 92.00%, 138 accepted, 9 detector misses; accepted-frame confusions - none.

`N` is not confused; it is rejected. All 88 frames the gate accepted were labelled correctly, and 62 frames fell below the confidence threshold. For the product that means the sign is unreadable at this threshold rather than spoken wrongly, which is the safer failure mode, but the coverage loss is real and concentrated in an occlusion-prone class.

### Size and latency

* Classifier asset: **89,600 bytes** (0.090 MB).
* Plan budget: <= 12 MB for all model assets. The `hand_detection` package
  bundles four model files totalling 8,372,536 bytes (measured in the resolved
  pub cache); plus this classifier that is 8.46 MB. The APK delta
  for the native OpenCV/LiteRT libraries is **not** measured here - this host
  has no Android SDK, so no APK was built.
* Host interpreter latency: p50 0.002 ms, p95 0.003 ms for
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

**Redistribution is not cleared.** The `.tflite` is retained only on the local
training host and ignored by Git so integration can proceed locally. Do not
publish a release build containing it, or distribute any weight set, until
provenance and redistribution terms are recorded. A `NOTICE` is required
before any distribution.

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
