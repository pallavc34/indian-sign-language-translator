# Signs-to-speech recognition tooling

This directory turns the private ISL corpus into an optional local classifier. It is
data/model tooling, not app code: the app only ever sees
`assets/models/signs_to_speech_v1.tflite` through the frozen seam in
`lib/features/signs_to_speech/contracts.dart`.

The classifier is intentionally not part of the public checkout: the corpus
has no recorded licence or redistribution terms. A checkout without the local
`.tflite` remains buildable and reports the signs-to-speech recognizer as
unavailable; keyboard and speech-to-text modes remain usable. Public CI records
model parity and bundle-size gates as **PENDING**, never as a passing accuracy
result.

The corpus (`~/Downloads/data`) is private. Nothing here copies it into git, and
no command in this directory needs it except the extraction step.

## Pipeline

```sh
SIGNS_CORPUS="$HOME/Downloads/data"

# 1. Audit the corpus: 35 classes, 1,200 contiguous frames each, fingerprints.
dart run tool/recognition/scan.dart --root "$SIGNS_CORPUS" --expect-bytes 281946070

# 2. Verify the Dart feature builder against the tracked synthetic fixture.
dart run tool/recognition/check_contract1.dart

# 3. Extract Contract 1 features into a directory outside the repository.
flutter test tool/recognition/extract_test.dart \
    --dart-define=SIGNS_CORPUS="$SIGNS_CORPUS" --dart-define=SIGNS_OUT=/tmp/signs-v1

# 4. Validate the time-blocked splits.
/tmp/saniya-venv/bin/python -m tool.recognition.split --input /tmp/signs-v1

# 5. Train and export float32 TFLite.
/tmp/saniya-venv/bin/python -m tool.recognition.train --input /tmp/signs-v1 \
    --out assets/models/signs_to_speech_v1.tflite

# 6. Regenerate the parity fixture for the new asset.
/tmp/saniya-venv/bin/python -m tool.recognition.make_parity_vectors

# 7. Read the held-out test block exactly once.
/tmp/saniya-venv/bin/python -m tool.recognition.evaluate --input /tmp/signs-v1 \
    --model assets/models/signs_to_speech_v1.tflite \
    --train-report docs/models/signs_to_speech_v1_train.json

# 8. Host parity gate (needs the native-asset build hook).
flutter test tool/recognition/parity_test.dart \
    --dart-define=SIGNS_MODEL=assets/models/signs_to_speech_v1.tflite

# 9. APK model-size gate, after `flutter build apk --debug`.
dart run tool/recognition/check_bundle_size.dart \
    --apk build/app/outputs/flutter-apk/app-debug.apk --max-bytes 12000000
```

## Host limitation recorded honestly

`extract_test.dart` is the preferred extraction path because it runs the same
`hand_detection` plugin as the app. On the machine that produced the local
model, the `dartcv4` native-asset hook cannot build (no full Xcode, no CMake on
`PATH`), so `flutter test` and even `dart run` fail before executing user code.
Extraction therefore used `extract_mediapipe.py`, a Python MediaPipe Tasks
adapter pinned to the same detector bundle (SHA-256 verified) and the same
Contract 1 arithmetic in `contract1.py`. `contract1_vectors.json` pins Python and
Dart to identical feature values.

Consequences, all repeated in `docs/models/model_card.md`:

* the local model was trained from the Python adapter's features;
* `extract_test.dart` has not been executed on this host, so the plugin path is
  pending verification on a host with a complete Apple toolchain;
* live extraction must keep the same coordinate convention. The corpus is
  128×128, so image-normalised and pixel coordinates differ only by a uniform
  factor that per-hand normalisation removes. On a non-square camera frame the
  live extractor must use isotropic units (pixels, or a square-normalised
  frame), or the vector will not match training.

## Files

| File | Role |
| --- | --- |
| `scan.dart` | corpus inventory audit and fingerprint; `--self-test` needs no corpus |
| `corpus_inventory.dart` | shared audit logic (labels, contiguity, byte sums) |
| `contract1.py` / `contract1.dart` | Contract 1 feature arithmetic, one in each language |
| `contract1_vectors.json` | synthetic landmark -> expected vector fixture |
| `check_contract1.dart` | Dart-vs-Python parity gate over that fixture |
| `make_contract1_vectors.py` | regenerates the fixture |
| `extract_test.dart` | Flutter-harness extraction through `hand_detection` |
| `extract_mediapipe.py` | Python adapter used on this host; verifies the task hash |
| `split.py` | contiguous split validation -> `split.json` |
| `train.py` | augmentation, training, threshold calibration, TFLite export |
| `evaluate.py` | one-shot held-out evaluation and read-once guard |
| `diagnose_test_block.py` | post-hoc explanation of a weak class (diagnosis, not tuning) |
| `model_card.py` | renders `docs/models/model_card.md` from the JSON reports |
| `make_parity_vectors.py` | regenerates `parity_vectors.json` from the asset |
| `parity_test.dart` | Dart-runtime parity gate against that fixture |
| `check_bundle_size.dart` | packaged `.tflite` bytes in an APK vs 12 MB budget |

Every Dart file here is analyzer-clean and formatted. The three `--self-test`
paths (`scan.dart`, `check_contract1.dart`, `check_bundle_size.dart`) run on a
bare Dart host and are what CI can execute without the private corpus.

Results for the local v1 model are in `docs/models/model_card.md`. Read the
class `9` and `N` sections before assuming the overall score carries per-class
support.
