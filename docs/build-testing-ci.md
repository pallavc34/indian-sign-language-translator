# Build, Testing & CI/CD

Files:
- [pubspec.yaml](../pubspec.yaml)
- [test/widget_test.dart](../test/widget_test.dart)
- [test/switch_test.dart](../test/switch_test.dart)
- [integration_test/saniya_test.dart](../integration_test/saniya_test.dart)
- [integration_test/signs_to_speech_test.dart](../integration_test/signs_to_speech_test.dart)
- [tool/saniya/engine_test.mjs](../tool/saniya/engine_test.mjs)
- [.github/workflows/android-build.yml](../.github/workflows/android-build.yml)
- [.github/workflows/signs-to-speech.yml](../.github/workflows/signs-to-speech.yml)
- [.github/pull_request_template.md](../.github/pull_request_template.md)

---

## 1. Toolchain & Dependency Matrix

| Layer | Requirement / Version | Source |
| --- | --- | --- |
| **Flutter SDK** | `>=3.50.1` (`stable` channel in CI) | `pubspec.yaml`, `.github/workflows/android-build.yml` |
| **Dart SDK** | `^3.14.0` | `pubspec.yaml` |
| **Java / JDK** | Temurin Java `25` (compiling to `JavaVersion.VERSION_21` / `JVM_21`) | `android-build.yml`, `android/app/build.gradle` |
| **Android SDK / NDK** | `platforms;android-36`, `build-tools;36.0.0`, `ndk;28.2.13676358` | `.github/workflows/android-build.yml` |
| **Android Gradle / Kotlin** | AGP `9.5.2`, Kotlin `2.4.21` (`android.builtInKotlin=false`, `android.newDsl=false`) | `android/settings.gradle`, `android/gradle.properties` |
| **iOS Toolchain** | macOS, Xcode, CocoaPods, `IPHONEOS_DEPLOYMENT_TARGET = 15.0` | `ios/Runner.xcodeproj/project.pbxproj` |
| **3D Viewer Bundle** | Node.js, `three@0.180.0`, `esbuild@0.25.12` | `tool/saniya/package.json` |
| **Pose Generation (Optional)** | Python 3, `numpy`, `scipy`, `mediapipe`, `pillow` | `tool/saniya/build_poses.py`, `detect_hands.py` |

### Key Dart Package Dependencies (`pubspec.yaml`)

- **UI & Icons:** `material_ui: ^1.11.1`, `google_fonts: ^9.0.0`, `fluentui_system_icons: ^1.1.273`, `font_awesome_flutter: ^11.0.0`, `cupertino_icons: ^2.0.0`
- **Speech & Audio:** `speech_to_text: ^7.5.0`, `flutter_tts: ^4.2.5`, `fluttertoast: ^10.0.3`
- **3D Stage & Links:** `webview_flutter: ^4.14.1`, `webview_flutter_android: ^4.14.1`, `url_launcher: ^6.3.3`
- **Telemetry (Optional at Runtime):** `firebase_core: ^5.2.0`, `firebase_crashlytics: ^6.1.0`, `firebase_analytics: ^13.1.0`

---

## 2. Credentials, Signing & Gitignored Files

Open-source clones intentionally omit signing keys and Firebase project configs (all listed in `.gitignore`):

| Gitignored File | Purpose | Local Behavior When Absent |
| --- | --- | --- |
| `android/app/google-services.json` | Android Firebase / Crashlytics config | Gradle skips `google-services` & `crashlytics` plugins cleanly (`android/app/build.gradle`); `main.dart` catches `FirebaseException` |
| `ios/Runner/GoogleService-Info.plist` | iOS Firebase / Crashlytics config | App launches normally; `main.dart` logs `Crash reporting unavailable` |
| `android/key.properties` (`*.jks`, `*.keystore`) | Release APK/AAB signing config | Debug builds succeed using Android's debug keystore; release builds require supplying your own `key.properties` |
| `ios/ExportOptions.manual.plist` | Manual iOS IPA export configuration | Simulator and local development builds work via Xcode signing team selection |

---

## 3. Automated Test Suites

### A. Static Analysis & Widget Tests (No Device Required)

1. **`flutter analyze --no-pub`** — Enforces zero analyzer warnings/errors across `lib/`, `test/`, and `integration_test/`.
2. **`test/widget_test.dart`** — Mounts `SignsToSpeechTranslator`, verifies the empty prompt (`'Tap signs to build words...'`), taps the `images/a.png` tile, verifies `'a'` renders, taps the `'Backspace'` tooltip icon, and asserts the empty prompt returns.
3. **`test/switch_test.dart`** — Mounts `MainScaffold` at `1080×2400` (`2.75` DPR), asserts `TranslateScreen` (`'Say or type a word'`) is active initially, taps `ModeSwitch` to switch to `SignsToSpeechTranslator` (`'Tap signs to build words...'`), and toggles back. (Note: Inside widget tests without a registered `WebViewPlatform`, `SaniyaStage` gracefully enters its `_failure` fallback and preserves UI testability.)

### B. Headless Animation Engine Verification

```sh
node tool/saniya/engine_test.mjs
```

Runs two automated invariants in Node.js without WebGL:
- **Wall-clock time invariance:** Verifies `"hello hello"` completes in `~6.55 s` at 60 fps, `~6.93 s` at 15 fps, and `~7.20 s` at 10 fps.
- **Repeated-letter distal articulation:** Asserts that `index_03_r` approaches the `release:l` quaternion within `< 0.12 rad` between the consecutive `L`s in `"hello"` (`0.000 rad`).

### C. End-to-End Mobile Integration Test (`integration_test/saniya_test.dart`)

Requires a booted Android emulator, iOS simulator (with WebGL 2 support), or physical device:

```sh
flutter test integration_test/saniya_test.dart -d DEVICE_ID
```

How the integration test guarantees deterministic end-to-end coverage:
1. Intercepts `MethodChannel('plugin.csdcorp.com/speech_to_text')` at the Flutter/platform boundary while leaving the **real WebView, GLB chunk loader, Three.js renderer, procedural engine, and speech result decoder active**.
2. Waits up to 60 seconds for Saniya's GLB to finish loading and enable the `'Microphone'` button.
3. Taps `'Microphone'`, injects partial transcript `'hel'` (`resultType: 0`) and asserts playback has **not** started yet.
4. Injects final transcript `'Hello hello!'` (`resultType: 2`) and waits for `'Stop signing'` to appear.
5. Polls the offstage `Key('current-letter')` widget to assert all 10 sequential callbacks arrive in exact order (`0|HELLO|0|1/5` through `1|HELLO|4|5/5`), verifying that neither word nor consecutive `'L'` is skipped.
6. Waits for playback completion, taps the `'Hello'` quick-phrase chip to test replay, taps `'Stop signing'`, verifies clean return to rest, and checks `tester.takeException()` is `null`.

---

## 4. Continuous Integration & Contribution Workflow

### GitHub Actions (`.github/workflows/android-build.yml`)

Triggered on every `push` to `main`, every `pull_request`, and manual `workflow_dispatch` (with `permissions: contents: read` and `persist-credentials: false`):

1. Checks out source (`actions/checkout` pinned by SHA).
2. Configures Temurin Java `25` and Flutter `3.50.1` (`stable`).
3. Installs Android SDK `platforms;android-36`, `build-tools;36.0.0`, and `ndk;28.2.13676358`.
4. Runs `flutter pub get`.
5. Runs `flutter analyze --no-pub`.
6. Runs `flutter test --no-pub test`.
7. Builds `flutter build apk --debug --no-pub --target-platform android-arm64`.

### Signs-to-Speech Gates (`.github/workflows/signs-to-speech.yml`)

Runs the host pass from `docs/phaseplan/signs-to-speech.md` §6 on the same triggers as the Android build: `flutter pub get`, a `dart format --set-exit-if-changed` check over `lib/features/signs_to_speech`, `test/signs_to_speech`, and the signs integration test, `flutter analyze --no-pub`, the unit/widget suites (`test/signs_to_speech`, `test/widget_test.dart`, `test/switch_test.dart`), a debug arm64 APK, and the 12 MB bundle-size gate.

Two rules keep the workflow honest on public runners:

1. **No private corpus.** The corpus path arrives only through a `workflow_dispatch` input or a `SIGNS_CORPUS` repository variable. Without it, the scan/extract/train/evaluate lane is reported as **PENDING** in the job summary and never as a pass. Absent corpus never fails the job.
2. **No model substitute.** The public checkout deliberately contains no
   classifier weights because corpus provenance and redistribution terms are
   not cleared. When a locally supplied `assets/models/signs_to_speech_v1.tflite`
   is present, parity and the 12 MB bundle-size gate run; otherwise both are
   recorded as **PENDING**. Missing weights never count as accuracy or parity.

The workflow also asserts the frozen platform floors (`minSdk = 24`, `platform :ios, '15.0'`, `IPHONEOS_DEPLOYMENT_TARGET = 15.0`, and the `dartcv4` iOS deployment-target hook) and refuses a tree that tracks the private corpus.

#### Native-build prerequisite for host tests

`hand_detection` pulls in `dartcv4`, whose native-assets hook compiles OpenCV
through CMake at the start of **every** `flutter test` or `dart run`, including
runs that never call OpenCV. A host therefore needs a CMake and Ninja the hook
can find, plus a full Xcode (the generator is Xcode on macOS, and the bundled
`ios.toolchain.cmake` requires an Xcode SDK even for a macOS build). CI satisfies
this on `ubuntu-latest`; the Android SDK is not needed for the host test lane.

On a machine without that toolchain the hook fails before any test runs
(`Failed to find cmake version: latest`, or `get_filename_component called with
incorrect number of arguments` from `ios.toolchain.cmake`). `dartcv4` documents a
`skip_build` user-define for exactly this case: it bypasses the native build for
unit-test runs that never touch native code. Use it as a temporary local edit and
revert it — the release `pubspec.yaml` must keep the real build so the OpenCV and
LiteRT libraries are compiled into the app:

```yaml
hooks:
  user_defines:
    dartcv4:
      skip_build: true
      ios:
        deployment_target: '15.0'
```

With it applied, the host gates were measured on this tree: 171/171 tests in
`test/signs_to_speech test/widget_test.dart test/switch_test.dart`, the 17-case
classifier parity gate, and `dart run tool/recognition/check_contract1.dart`
(8 fixture cases). The parity test drives inference through the same calls the
app uses — write the input tensor view, `invoke()`, read the output view —
because `flutter_litert` 4.2.0's `run()` convenience path writes nothing back in
this environment.

Camera permissions, rotation, FPS, TalkBack/VoiceOver, and the IPA size delta are device-lane checks, not CI. The signs integration test is a fake-sensing transport test: it drives the production screen with `FakeLandmarkSource`, `FakeRecognizer`, and `FakeTts`, so it runs on an emulator without camera hardware and needs neither the corpus nor a real model:

```sh
flutter test integration_test/signs_to_speech_test.dart -d DEVICE_ID
```

### Pull Request Requirements (`.github/pull_request_template.md`)

All PRs targeting `main` use `.github/pull_request_template.md` and require:
1. **Feature name** (also reflected in the PR title)
2. **Feature description** (what changed, why it helps, and reviewer testing steps)
3. **Mobile screenshot** (showing the working change on Android or iOS, noting which platform was used)
