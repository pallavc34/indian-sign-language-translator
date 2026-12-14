# Signs to Speech — parallel implementation plan

This is the implementation plan for the second mode: point a camera at a
signer, read static fingerspelling, assemble an editable transcript, and speak
it. It is written for four agents with disjoint write ownership. The contracts
below are frozen before implementation; only the integration owner may change
them afterward.

The first mode (speech → 3D signs) remains in [the main phase plan](README.md).

## 1. Product decisions and non-goals

The first release recognises static A–Z and digits 1–9, on-device, in English.
It does not recognise digit `0`, word signs, continuous signing, ISL → English
translation, facial/non-manual grammar, or network services at recognition time.
The existing keyboard remains a one-tap fallback and correction surface.

The output is an ordered label stream and user-editable English rendering; it
is not a claim that ISL grammar is English grammar. The model is trained on one
signer. Accuracy on a new signer is unknown and must never be presented as
general accuracy. Optional first-run calibration is a later mitigation, not a
substitute for signer-disjoint evaluation.

The audited local corpus is `~/Downloads/data` (2026-11-27): 42,000 128×128
JPEGs, 35 classes (A–Z and 1–9), 1,200 contiguous frames per class, and no
`0`. The audit/owner assumption is one signer; this must remain an explicit
model-card limitation. The shipped `images/a.png` … `images/z.png` appear
related to the corpus, but independence is undocumented, so they are smoke
fixtures only. Every evaluation split is contiguous/time-blocked; shuffled
frames are prohibited.

The 2026-11-27 detector spot-check used MediaPipe 1.2.3/Python 3.11.16 on
macOS arm64, RGB originals, IMAGE mode, max two hands, thresholds 0.15, and
indices `0,171,342,513,685,856,1027,1199`. It detected at least one hand in
280/280 samples and two hands in 137/280. Exactly 14 classes were two-hand in
all 8/8 sampled frames: `A D E F G H K M P T W X Y Z`. Six classes were
intermittent, totaling 25 two-hand detections: `B 7, N 6, S 6, R 3, U 2,
V 1`; the remaining 15 classes were 0/8.
These are detector counts, not sign semantics or production parity. The detector
`.task` SHA-256 was
`fbc2a30080c3c557093b5ddfc334698132eb341044ccee322ccf8bcf3607cde1`.
The local JPEG byte sum was 281,946,070. Batch still extraction must use the
same Dart XY extractor as live, or pass an explicit parity gate before training
data is accepted. No licence, README, NOTICE, or other terms file was found
inside the corpus; the permissive status is only a prior owner statement.
Obtain and record provenance and redistribution terms before distributing
derived weights or other artifacts.

## 2. Four-agent ownership and merge rule

Each agent owns the paths in exactly one row. Tests may be added under that
agent's tree, but no agent edits another row's production paths, lockfile, or
frozen contract. The integration owner resolves conflicts.

| Agent | Exclusive write set | End-to-end responsibility |
| --- | --- | --- |
| **A — sensing/platform** | `lib/features/signs_to_speech/capture/`, `landmarks/`; `test/signs_to_speech/capture/` (including fixtures) | Camera stream, orientation/mirror, throttle, hand-landmarker adapter, stable L/R tracking, V1 normalisation, record/replay. A does not edit manifests. |
| **B — data/model** | `tool/recognition/`; `assets/models/` after D seed; `docs/models/` | Corpus audit/ingest, time-blocked splits, Contract 1 extraction, 35-class baseline, augmentation/export/parity/evaluation |
| **C — runtime/product** | `lib/features/signs_to_speech/recognizer/`, `data/`, `ui/`; `lib/screens/SignsToSpeechTranslator.dart` seam; `test/signs_to_speech/product/` | Model loader, reject gate, smoothing/latch, segmentation, dictionary, transcript/TTS, in-memory history, haptics, accessibility, keyboard fallback |
| **D — integration/verification/release** | `lib/features/signs_to_speech/contracts.dart`, `factories.dart`; `test/signs_to_speech/contracts/`, `support/`; `integration_test/signs_to_speech_test.dart`; `.github/workflows/signs-to-speech.yml`; this plan and shared integration files | Lands baseline/stubs, public contracts and fakes, dependencies/platform files, route seam, build/analyze/device gates, privacy/release docs, final merge |

Agent D alone owns `pubspec.yaml`, `pubspec.lock`, `android/app/build.gradle`,
`android/app/src/main/AndroidManifest.xml`, `ios/Podfile`,
`ios/Runner/Info.plist`, Xcode project settings, `lib/main.dart`, and
`lib/screens/MainScaffold.dart`. No other agent edits these files. D lands a
compilable baseline (dependencies, contracts, stubs, factories, and route seam)
before fan-out, regenerates the lockfile once, and runs both platform builds.
D keeps `assets/models/.keep` in the public checkout so a build without local
weights still has a valid asset directory;
B becomes the sole owner of that directory after fan-out and replaces the
the sentinel must never be treated as a model or accuracy result. B may replace
it only with real licensed artifacts after provenance is recorded. D must not
add fake model weights. The
existing workflow remains a regression anchor.

The merge order is baseline and contracts → four independent branches →
contract tests → one integration branch → physical-device validation. Agents
can work end-to-end against fakes and recorded fixtures in parallel; one short
integration gate is unavoidable because camera, model, UI, and platform build
cannot be merged independently.

The current keyboard is exactly `lib/screens/SignsToSpeechTranslator.dart`:
private `theText`, `FlutterTts`, 26 image tiles plus SPACE, and `ZoomScreen`
long-press navigation. C preserves it and extracts a shared transcript seam;
the existing widget and switch tests remain at `test/widget_test.dart` and
`test/switch_test.dart`. `lib/screens/MainScaffold.dart:95-100` mounts both
modes in an `IndexedStack`; index 1 is inactive at app startup. Camera capture
starts only after an explicit action, never merely because its widget is
mounted, and stops/releases on mode switch, route pop, app pause/hidden,
permission denial, and dispose. Every asynchronous result checks a monotonic
session/generation token before UI/transcript mutation, discarding stale
offscreen results.

## 3. Frozen contracts

D lands `lib/features/signs_to_speech/contracts.dart` and
`factories.dart` before fan-out. Minimum ports are:

```dart
final class LandmarkFrame {
  static const schemaVersion = 1;
  const LandmarkFrame({required this.values, required this.leftPresent,
    required this.rightPresent, required this.timestampUs,
    required this.extractorVersion});
  final Float32List values; // exactly 88, ordering below
  final bool leftPresent, rightPresent; final int timestampUs;
  final String extractorVersion;
}
abstract interface class LandmarkSource {
  Stream<LandmarkFrame> get frames; Future<void> start(); Future<void> stop();
  Future<void> dispose();
}
final class PoseWindow { const PoseWindow(this.frames); final List<LandmarkFrame> frames; }
final class RecognitionResult {
  const RecognitionResult(this.label, this.confidence, this.accepted, this.modelVersion);
  final String label; final double confidence; final bool accepted;
  final String modelVersion;
}
abstract interface class Recognizer {
  Future<void> load(); Future<RecognitionResult> classify(PoseWindow window);
  Future<void> dispose();
}
```

`factories.dart` exposes public `createLandmarkSource(...)` and
`createRecognizer(...)`, each accepting optional injected implementations.
`PixelFormat`, `CapturedFrame`, `FrameSource`, and `LandmarkExtractor` are
A-private implementation details: native camera conversion, tracking, and
extraction stay in the exact stable paths
`lib/features/signs_to_speech/capture/` and
`lib/features/signs_to_speech/landmarks/`. C's production seam is the
timestamped `Stream<LandmarkFrame>` in
`lib/features/signs_to_speech/recognizer/`, not `CameraImage`. D wires the
real A preview/capture source to C only after the merge. D supplies
deterministic `FakeLandmarkSource`, `FakeRecognizer`, and `FakeTts`; optional
unavailable states are represented at the source/recognizer seam and no fake
model weights are added.

### Contract 1 — canonical feature tensor

The extractor emits a versioned `LandmarkFrame` whose model vector is exactly
88 float32 values: `[left_xy(21×2), right_xy(21×2), left_present,
right_present, wrist_dx, wrist_dy]`. Coordinates are flattened in landmark
index order 0..20; labels are always A–Z followed by `1`..`9`. Timestamps and
extractor version travel beside the vector. There is no front/behind or
detector-confidence field in V1.

JSON is the fixture wire format and a compact binary equivalent is the device
format; both have explicit schema/version fields. Coordinates use upright,
unmirrored image XY axes after capture orientation normalization. For each
present hand, subtract its wrist and divide by its own palm length
(wrist→middle-MCP, clamped to `>=1e-5`). Do not rotate hands into a common
direction: orientation is preserved. If both hands are present, emit
`(right_wrist - left_wrist) / mean(palm_length_left, palm_length_right)` for
the wrist delta only; otherwise emit `(0,0)`. Missing slots
are zero with `present=0`; the mask stays stable throughout a dwell. A
degenerate present hand is rejected. Replay must reproduce features within
tolerance `1e-5` for identical inputs; tests cover orientation, scale, translation, slot identity, and
missing/degenerate policy.

**V1 safety rule:** candidate detector crop conversion must not mix image-pixel
XY units with landmark-model depth units. V1 deliberately excludes raw `z`;
any depth experiment is separately versioned and cannot train the V1 model.

### Contract 2 — model/runtime seam

The initial model is a static 35-class classifier (A–Z + 1–9). Rejection is a
separate confidence/quality gate, not an invented corpus class: there are no
negative/non-signing samples. A future 36th output requires negative data and a
model-card update. Input is one averaged held-pose window; output is
`{label, confidence, accepted, modelVersion}`.

The exact initial asset is `assets/models/signs_to_speech_v1.tflite`. Its loader
accepts float32 `[1,88]` and returns float32 `[1,35]` logits in the label order
above. `Recognizer` is a pure Dart interface with a fake in D's baseline seam.
C must not import camera/platform plugins. The model card records classes,
split, signer count, extractor version, threshold calibration, size, latency,
licence, and unsupported `0`. A future int8 asset is a new version with parity
vectors and an explicit loader contract.

### Contract 3 — product events

The UI consumes `RecognitionEvent`s (`accepted`, `rejected`, `boundary`,
`error`) and emits editable transcript text. It never infers labels from pixels.
Record/replay, correction, speak, clear, and history actions are deterministic
commands. Camera/model calls are injectable so D runs headless without camera,
GPU, microphone, or network.

## 4. Runtime behavior, speech, and budgets

Process at least 15 frames/second. A label must remain above threshold for a
300 ms timestamp dwell before commit. A label latches after commit; a different
stable label may rearm after its own dwell, while the same label requires
confidence below threshold (or hand absence) for 250 ms. Thus a long `L`
commits once; release; then holding `L` again commits a second `L`. Uncertain/rejected
status is visible and never appended. A pause may offer a `BoundaryEvent`, but
SPACE is an explicit UI action; no invisible pause inserts spaces.
Dictionary correction is a visible suggestion only when unambiguous and must
be user-accepted. Editing and re-speak always remain available.

`flutter_tts` is used only after checking for an installed English voice and
offline capability. If unavailable, show “download an English offline voice or
use keyboard”; never claim offline speech succeeded. Transcript, frames,
landmarks, and history never enter analytics or Crashlytics. Session replay
buffers are ephemeral and contain no raw frames; history is in-memory by
default, has no disk persistence, and is cleared with the session. Persistence
needs a later privacy decision.

Targets are ≤12 MB all model assets, ≤25 ms landmark p95, ≤15 ms classifier
p95, and ≤400 ms p95 from held-onset through committed text, including the
300 ms dwell. Native detector size is an APK/IPA delta, not a package-cache
number. Initial implementation values are 300 ms stable-label dwell and
250 ms release/re-arm absence or below-threshold interval; both remain
versioned behavior independent of a model release.

## 5. Dependency and platform decision

Candidates are [`hand_detection` 4.3.2](https://pub.dev/packages/hand_detection),
[`camera` 0.12.2](https://pub.dev/packages/camera), and
[`flutter_litert` 4.2.0](https://pub.dev/packages/flutter_litert), with the
existing `flutter_tts`. Publisher documentation describes separate still/live
inputs, a built-in worker and tracking, `rotationForFrame`, cover-fit support,
preview mirroring only, and `resetTracking` between independent inputs. Verify
these APIs against resolved packages before committing; these versions are
candidates, not proof that the app already contains them. A local
`flutter pub add --dry-run` resolved all three and reported 17 dependency
changes, including `dartcv4 2.3.3`, `opencv_dart 2.3.3`, CameraX, and
AVFoundation; it did not modify the workspace.

The sensing spike compares the convenience path with direct LiteRT and measures
detector assets/native size. The four declared detector/package asset files sum
to 8,372,536 bytes before the classifier and other app assets; verify that sum
from the resolved cache rather than treating it as release size. LiteRT must be
initialised on the main isolate. If the budget fails, retain a 35-class
prototype and quality/confidence rejection, and document the fallback; never
invent a negative class. CompiledModel is float32-I/O only; use classic
Interpreter for int8 I/O if that is the selected export path.

Android must declare camera permission and iOS `NSCameraUsageDescription`;
microphone permission is unrelated to this mode. Check Android min SDK and iOS
15 target against generated Gradle/Xcode settings. The iOS native path may need
the documented `dartcv4.ios.deployment_target: '15.0'` hook. Test permission
denial, rotation, front-camera mirror, lifecycle, and disposal. CameraX may
merge permissions, but optional camera hardware must not remove the keyboard.

## 6. Parallel work packages

### A — sensing/platform

Implement preview/overlay, adapter, tracking, normalisation, throttle,
record/stop/playback, and lifecycle. Preview may be mirrored for the user;
handedness/features must not be mirrored twice. Independent still inputs call
`resetTracking`. Deliver Contract 1 fixtures plus two-hand detection, FPS,
stability, native-size, and Android/iOS permission reports.

### B — data/model

Scan the local corpus without committing it; fail if counts or contiguous
ordering differ. Extract with Contract 1, using exact ranges per class: train
`0..799`, gap `800..849`, validation `850..999`, gap `1000..1049`, test
`1050..1199`. Only train receives geometric/photometric, joint-jitter/dropout,
and mirror+handedness augmentation. Validation selects the threshold; test is
read once after threshold freeze. Report the all-image inventory denominator
42,000 and the held-out image denominator 5,250 (including
detector/rejection misses),
detector misses, per-class recall, coverage, and false *accepted* events/minute
on separately labelled non-signing video. Start with deterministic 35-class
float32 export, host/Dart parity vectors, model card, and size/p95 latency.
A ≥95% score is a single-signer development gate, not release evidence;
synthetic rig renders are optional, not signer-disjoint evidence.

To keep private, expensive extraction from blocking others, first run parity on
committed fixtures, then locally:

```sh
SIGNS_CORPUS="$HOME/Downloads/data"
dart run tool/recognition/scan.dart --root "$SIGNS_CORPUS" --expect-classes 35 --frames 1200
flutter test tool/recognition/extract_test.dart --dart-define=SIGNS_CORPUS="$SIGNS_CORPUS" --dart-define=SIGNS_OUT=/tmp/signs-v1
python -m tool.recognition.split --input /tmp/signs-v1 --spec docs/phaseplan/signs-to-speech.md
python -m tool.recognition.train --input /tmp/signs-v1 --out assets/models/signs_to_speech_v1.tflite
flutter test tool/recognition/evaluate_test.dart --dart-define=SIGNS_CORPUS="$SIGNS_CORPUS" --dart-define=SIGNS_MODEL=assets/models/signs_to_speech_v1.tflite
```

Until A lands, B seeds an extraction adapter that uses the same pinned
MediaPipe/LiteRT package and preprocessing settings as the planned A runtime;
the adapter may launch locally without waiting for A. Its output must pass
the same Contract 1 parity vectors before any model is releasable. These
commands are pending until B implements them. Public CI runs them only
when `SIGNS_CORPUS` is supplied; absent corpus is skipped/pending, never pass.
Host accuracy or package scores alone are not release evidence.

### C — runtime/product

Build first against fakes and recorded Contract 1 fixtures. Implement held-shape
smoothing, threshold, pause/confidence segmentation, conservative dictionary
correction only when unambiguous, editable transcript, `flutter_tts`, correction
and re-speak, session history, haptics, screen-reader labels, privacy copy, and
keyboard fallback. Optional first-run calibration is feature-flagged until the
baseline is reliable; it is local-only and never uploads landmarks. Rejected or
uncertain letters are visible, and the UI says camera support is A–Z/1–9 only.

### D — integration/verification/release

Bootstrap only the shared contract, factories, example frames, deterministic
`FakeLandmarkSource`/`FakeRecognizer`/`FakeTts`, and optional unavailable
states before A–C production code. A owns native camera conversion and
extraction privately; C consumes only the landmark source. Cover
normalisation invariance, tracking masks, decoder determinism,
segmentation, dictionary ambiguity, history, accessibility, and parity. Golden
tests use shipped photos only as smoke fixtures; headless tests never require
the corpus. The signs workflow runs analyze, unit/widget tests, optional host
model tests (only when corpus is supplied), model size/parity gates, and debug
Android build. Public CI must not fail because `~/Downloads/data` is absent.

A separate manual/device lane covers FPS, permissions, airplane mode, record →
recognise → speak, TalkBack/VoiceOver, memory, cold start, thermal behavior,
and iOS build/signing. Existing widget/switch and Saniya integration tests stay
as regression anchors.

The one CI/integration pass is:

```sh
flutter pub get
dart format --output=none --set-exit-if-changed lib/features/signs_to_speech test/signs_to_speech
flutter analyze
flutter test test/signs_to_speech test/widget_test.dart test/switch_test.dart
flutter test tool/recognition/parity_test.dart --dart-define=SIGNS_MODEL=assets/models/signs_to_speech_v1.tflite
flutter build apk --debug --target-platform android-arm64
dart run tool/recognition/check_bundle_size.dart --apk build/app/outputs/flutter-apk/app-debug.apk --max-bytes 12000000
```

Host commands are pass/fail once implemented and must not require the private
corpus. Extraction/train/evaluate are pending when the private corpus is
absent. Bundle-size and parity checks run whenever a real local model is
present; otherwise CI records them as pending. A sentinel is not a pass. First build the debug APK for the target
ABI, then inspect every extracted `.tflite` byte, including package-provided
models, before accepting the size gate:

```sh
flutter build apk --debug --target-platform android-arm64
dart run tool/recognition/check_bundle_size.dart --apk build/app/outputs/flutter-apk/app-debug.apk --max-bytes 12000000
```

Device commands are separate from host checks. Run Android on one API 24+
mid-range phone and iOS on one iPhone running iOS 15+; on macOS the iOS build
is no-codesign:

```sh
flutter test integration_test/signs_to_speech_test.dart -d "$ANDROID_DEVICE_ID"
flutter build ios --debug --no-codesign
flutter test integration_test/signs_to_speech_test.dart -d "$IOS_DEVICE_ID"
```

APK/IPA size, FPS, thermal behavior, permissions, TalkBack/VoiceOver,
airplane mode, and p95 held-onset→commit latency require these device lanes.
Emulator camera output is not evidence.

## 7. Integration gates and acceptance

1. **Baseline:** current tests and build pass before dependency changes.
2. **Contracts:** schema versions, fixtures, fake seam, and parity vectors merge.
3. **Sensing:** Android/iOS preview and permission smoke tests pass; replay is
   deterministic.
4. **Model:** all 35 classes appear in time-blocked output; model card and
   measured size are present, or the fallback is documented.
5. **Product:** recorded `HELLO HOW ARE YOU` yields three editable words;
   rejected labels are visible; correction and re-speak work offline.
6. **Release:** physical Android/iOS checks pass for denial, rotation,
   interruption/retry, airplane mode, accessibility, and keyboard fallback;
   CI claims match the model card.

Calibration, synthetic data, and history do not block the sensing/model spike;
they are staged product work. Fake seams, replay, correction, privacy
disclosure, and an honest 35-class baseline do block a release.

## 8. Risks and explicit deferrals

* **One signer:** no signer-disjoint score is possible. Test other hands
  qualitatively, disclose the limitation, and consider volunteers later.
* **No negatives:** use quality/confidence rejection now; collect and label
  negatives before a 36th “not signing” output.
* **Occlusion:** N/S/U and merged hands may be unreliable. Preserve masks,
  expose confidence, and document per-class behavior.
* **Package/native drift:** pin, measure, and keep direct-LiteRT fallback behind
  the same contracts.
* **Corpus privacy/licence:** the local corpus never enters git/public CI. Ship
  derived models only when licence permits, with `NOTICE` and model card.
  Transcript, frames, and landmarks must not enter analytics or Crashlytics.
* **CI hardware:** emulators are not camera evidence; device checks are manual
  or a separately provisioned lane, while all other tests remain headless.

## 9. Definition of done

The camera can be denied without breaking the keyboard; the recognizer runs
offline through the injected seam; A–Z/1–9 are distinct from unsupported `0`;
transcript editing, repeatable speech, history, and accessibility work;
model/runtime parity and target-device budgets are reported; and documentation
states the single-signer limitation. The pass state is one integrated build,
model card, and truthful release claim set. Pending are private-corpus
extraction/evaluation, licence provenance, and physical Android/iOS checks
until their evidence is captured.
