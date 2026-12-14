# Indian Sign Language Translator

[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-FFDD00?style=flat&logo=buymeacoffee&logoColor=000)](https://buymeacoffee.com/pallavc34)
[![Android build](https://github.com/pallavc34/indian-sign-language-translator/actions/workflows/android-build.yml/badge.svg?branch=main&event=push)](https://github.com/pallavc34/indian-sign-language-translator/actions/workflows/android-build.yml)
[![Signs-to-Speech gates](https://github.com/pallavc34/indian-sign-language-translator/actions/workflows/signs-to-speech.yml/badge.svg?branch=main)](https://github.com/pallavc34/indian-sign-language-translator/actions/workflows/signs-to-speech.yml)
[![Flutter](https://img.shields.io/badge/Flutter-3.50.1%2B-0367AB?logo=flutter&logoColor=white)](pubspec.yaml)
[![Android](https://img.shields.io/badge/Android-Supported-168346?logo=android&logoColor=white)](android/)
[![iOS](https://img.shields.io/badge/iOS-15.0%2B-222222?logo=apple&logoColor=white)](ios/)
[![BSD 3-Clause License](https://img.shields.io/github/license/pallavc34/indian-sign-language-translator)](LICENSE)

**Indian Sign Language Translator** is an open-source bidirectional **Indian Sign Language (ISL)** accessibility app built with **Flutter** for **Android** and **iOS**. Speak, type, or tap a phrase and **Saniya**, an interactive **3D signing avatar** powered by **Three.js** and **WebGL 2**, procedurally fingerspells each English word in Indian Sign Language; switch modes to compose messages on a **27-tile ISL alphabet keyboard** and hear them spoken aloud through on-device **text-to-speech (TTS)**.

[Get it on Google Play](https://play.google.com/store/apps/details?id=com.andrdoc.signlanguage) · [Watch Saniya Fingerspell HELLO](docs/phaseplan/hello-simulator.mp4) · [Explore Technical Documentation](docs/README.md) · [Alphabet Review Sheet](docs/phaseplan/alphabet-review.jpg) · [Report an issue](https://github.com/pallavc34/indian-sign-language-translator/issues)

> **Release Note:** Documentation and code features below describe the source tree in this repository. Google Play is the official distribution channel; availability of `2.3.0+9` follows Google’s review process.

> **Production scope:** The current Play production experience is the keyboard-first
> Signs-to-Speech flow. Camera recognition is an opt-in source-tree feature under
> active validation; this repository does not claim that the Play listing already
> ships camera recognition or general signer accuracy.

---

## Quick Technical Summary

| Specification | Details |
| --- | --- |
| **Application Name** | Indian Sign Language Translator (`sign_language_translator` `v2.3.0+9`) |
| **Supported Platforms** | Android (`com.andrdoc.signlanguage`) and iOS `15.0+` (`com.andrdoc.signLanguageTranslator`) |
| **Core Stack** | Flutter `>=3.50.1`, Dart `^3.14.0`, Material 3, `webview_flutter`, `speech_to_text`, `flutter_tts` |
| **3D Avatar & Renderer** | `ISL_Avatar_Likeness.glb` (18.93 MB glTF 2.0) rendered via bundled Three.js `0.180.0` (`esbuild`) in WebGL 2 |
| **Animation Architecture** | 100% procedural runtime quaternion spring solver (46 bones, 35 facial blendshapes, zero baked clips) |
| **Pose Generation Pipeline** | MediaPipe Tasks `HandLandmarker` + SciPy least-squares hand fitting + 2-bone analytical arm IK |
| **Sign Vocabulary** | Two-handed Indian Sign Language (ISL) fingerspelling for English letters **A–Z** plus a relaxed welcome pose |
| **Offline Availability** | Typed fingerspelling, quick phrases, and the ISL alphabet keyboard work offline; live microphone STT and TTS use device speech services |
| **License** | [BSD 3-Clause License](LICENSE) (with bundled [Three.js MIT notice](assets/saniya/THREE-LICENSE.txt)) |

The camera model is deliberately narrower than “ISL translation”: it is a
single-signer development model for static A–Z and digits 1–9, with no digit 0,
word-sign translation, continuous signing, or signer-disjoint accuracy claim.
See the [camera mode plan](docs/phaseplan/signs-to-speech.md) and [model card](docs/models/model_card.md).

---

## Key Features

### 1. Speech & Text to Indian Sign Language (3D Avatar Saniya)

In **Speech to Signs** mode, users can speak into the microphone, type words into the pill-shaped input bar, or select from eight built-in quick phrases (*Hello*, *How are you?*, *What is your name?*, *Thank you*, *Welcome*, *Good morning*, *Yes*, *No*).

- **Continuous Word-by-Word Fingerspelling:** Extracts alphabetic words (`[a-z]+`) from speech transcripts or text and fingerspells every letter sequentially—for example, `"hello"` animates **H–E–L–L–O** before smoothly returning Saniya to her relaxed welcome pose.
- **On-Device Dictation Lifecycle:** Integrates `speech_to_text` in dictation mode with partial transcript previews, automatic playback on final results, a 3-second end-of-speech grace timer, and automatic pause/teardown on app backgrounding.
- **Natural Repeated-Letter Articulation:** Consecutive duplicate letters (such as `L–L` in `HELLO`) execute a brief mid-pose release (`release:<letter>`) so fingers visibly uncurl and re-form rather than appearing frozen.

### 2. Indian Sign Language Alphabet Keyboard & Text-to-Speech

Toggle the custom **ModeSwitch** at the top of the screen to open **Signs to Speech** mode (kept live in an `IndexedStack` so switching back never reloads the 3D WebGL scene).

- **27-Tile Handshape Keyboard:** Displays Indian Sign Language **A–Z** handshape reference cards alongside a **SPACE** key to compose full words and sentences.
- **Instant Editing & Voice Synthesis:** Includes **Clear**, **Backspace**, and a **Speak** action powered by `flutter_tts` to read composed messages aloud.
- **Long-Press Zoom Inspection:** Long-press any **A–Z** handshape tile to inspect an enlarged reference view (`ZoomScreen`) for easier learning and verification.

---

## How the 3D Procedural Avatar Works

Unlike video-clip sign players that store large video libraries or static animations, **Indian Sign Language Translator** generates live, lifelike signing motion directly on the mobile GPU:

```
Voice / Text / Quick Phrase
        │
        ▼
  TranslateScreen (Dart) ──▶ SaniyaStage (512 KiB Base64 GLB stream + Android Hybrid Composition)
                                     │
                                     ▼
                           assets/saniya/viewer.js (Three.js Orthographic WebGL 2 + ACES Filmic)
                            ├── tool/saniya/engine.js  (46-bone quaternion springs, idle waves, blink/gaze, morphs)
                            ├── tool/saniya/skin.js    (GLSL dermal gamma/warmth re-toning + 2K unsharp mask)
                            └── tool/saniya/poses.json (27 poses fitted from images/a–z.png via MediaPipe + SciPy IK)
```

1. **Chunked Local Asset Transport:** `SaniyaStage` streams the 18.93 MB `ISL_Avatar_Likeness.glb` model into the local WebView in bounded **512 KiB Base64 chunks** over `runJavaScript`, avoiding platform `file://` origin restrictions across iOS `WKWebView` and Android WebView.
2. **Real-Time Quaternion Spring Kinematics:** Every joint—clavicles, shoulders, elbows, wrists, and individual phalanges—follows a critically damped/underdamped quaternion spring with proximal-to-distal cascade delays (`0.01 s` clavicle to `0.10 s` fingertips) and frame-rate-independent `dt` sub-stepping.
3. **Lifelike Idle & Facial Layer:** Continuous breathing waves, slow pelvic weight shifts, head drift, hand-monitoring gaze saccades, blinks (including occasional double-blinks), and brow/smile accents ensure Saniya never freezes between words.
4. **Offline Pose Fitting Pipeline:** Poses in `tool/saniya/poses.json` are generated reproducibly by `tool/saniya/build_poses.py` from MediaPipe 3D hand landmarks (`detect_hands.py`) blended with manual occlusion fallbacks (`hand_landmarks_mix.json`) and solved via 2-bone analytical arm inverse kinematics with 65% forearm pronation sharing.

---

## Repository Structure & Technical Documentation

Deep-dive engineering documentation for every subsystem is maintained in [`docs/`](docs/README.md):

| Path | Purpose | Documentation |
| --- | --- | --- |
| [`docs/README.md`](docs/README.md) | Architecture overview and full technical documentation index | [Documentation Hub](docs/README.md) |
| [`lib/`](lib/) | Flutter UI shell, `TranslateScreen`, `SignsToSpeechTranslator`, `SaniyaStage`, Firebase bootstrap | [System Architecture](docs/architecture.md) · [Speech-to-Signs](docs/speech-to-signs.md) · [Signs-to-Speech](docs/signs-to-speech.md) |
| [`assets/saniya/`](assets/saniya/) & [`avatar/likeness/`](avatar/likeness/) | Bundled Three.js viewer (`viewer.js`), `welcome.webp`, and rigged `ISL_Avatar_Likeness.glb` | [3D Avatar & WebView Bridge](docs/3d-avatar-and-webview-bridge.md) |
| [`tool/saniya/`](tool/saniya/) | Procedural spring engine (`engine.js`), GLSL skin shader (`skin.js`), MediaPipe/SciPy pose builder, deterministic previewer | [Procedural Animation Engine](docs/procedural-animation-engine.md) · [Pose Fitting & IK Pipeline](docs/pose-fitting-pipeline.md) |
| [`images/`](images/) | 26 ISL alphabet handshape photos (`a.png`–`z.png`), digit assets (`zero.png`–`nine.png`), and app graphics | [Visual Assets & Keyboard](docs/signs-to-speech.md) |
| [`test/`](test/), [`integration_test/`](integration_test/), [`.github/`](.github/) | Widget tests, headless JS tests, on-device integration test, Android CI workflow | [Build, Testing & CI/CD](docs/build-testing-ci.md) |
| [`docs/phaseplan/`](docs/phaseplan/README.md) | Original 5-phase implementation log, known pose limitations, simulator recording, alphabet comparison | [Phase Plan & Review](docs/phaseplan/README.md) |
| [`training-data/`](training-data/README.md) | Consent-first contribution guide for future isolated whole-word sign clips; no raw data is committed by default | [Training-data contribution guide](training-data/README.md) |

### Screenshots

Real Android screenshots from the device-validation pass are documented under
[`docs/screenshots/`](docs/screenshots/). They show the Speech to Signs surface,
typed playback, replay/stop, and the keyboard fallback on an Android 15 API 35
arm64 emulator using the historical debug build 2.1.1+9; no camera or microphone permission was
granted during capture. These are product-surface captures, not camera-model
accuracy evidence.

<p align="center">
  <a href="docs/screenshots/speech-to-signs-ready.png"><img src="docs/screenshots/speech-to-signs-ready.png" width="18%" alt="Saniya ready in Speech to Signs"></a>
  <a href="docs/screenshots/speech-to-signs-typed-hello.png"><img src="docs/screenshots/speech-to-signs-typed-hello.png" width="18%" alt="Typed English playback with Saniya"></a>
  <a href="docs/screenshots/speech-to-signs-playback.png"><img src="docs/screenshots/speech-to-signs-playback.png" width="18%" alt="Saniya playback with stop control"></a>
  <a href="docs/screenshots/signs-to-speech-keyboard.png"><img src="docs/screenshots/signs-to-speech-keyboard.png" width="18%" alt="ISL alphabet keyboard fallback"></a>
  <a href="docs/screenshots/signs-to-speech-zoom-a.png"><img src="docs/screenshots/signs-to-speech-zoom-a.png" width="18%" alt="Zoomed A handshape reference"></a>
</p>

## Research context

The original project is described in the authors' paper **“Two Way Sign Language
Translator”**, by Shubham Mishra, Pallav Chaudhari, Mehul Vartak, and Tanzeem
Syed, *International Journal for Scientific Research and Development*, volume 7,
issue 8, pp. 451–454 (2019). The journal's article page provides the verified
metadata and PDF: [article record](https://ijsrd.com/Article.php?manuscript=IJSRDV7I80455) ·
[PDF](https://ijsrd.com/articles/IJSRDV7I80455.pdf).

That paper is historical project context, not evidence for the current camera
model's accuracy. The current model card and test reports are the authority for
the source tree. The supplied local image corpus has no licence or terms file;
the project owner's prior statement that it is permissive is not sufficient
provenance for redistribution. Do not publish corpus images or derived weights
until provenance and redistribution terms are recorded.

---

## Build and Run on Android or iOS

### Prerequisites

- **Flutter `3.50.1` or newer** with **Dart `3.14`** or newer
- **Android:** Android SDK (`platform 36`, `build-tools 36.0.0`, `ndk 28.2.13676358` in CI) and a JDK compatible with the Gradle wrapper (Java 21 target / Temurin 25 in CI)
- **iOS:** macOS with Xcode and CocoaPods (`IPHONEOS_DEPLOYMENT_TARGET = 15.0`)
- **Device / Simulator:** WebGL 2 support required for the 3D avatar

```sh
git clone https://github.com/pallavc34/indian-sign-language-translator.git
cd indian-sign-language-translator
flutter doctor
flutter pub get
```

### Firebase & Signing Notes

- **Android Debug Builds:** Work immediately with Android debug signing and no Firebase setup (`android/app/build.gradle` skips Google Services & Crashlytics plugins unless `google-services.json` is present). To enable Firebase and Crashlytics, register `com.andrdoc.signlanguage` in your Firebase project and place `google-services.json` in `android/app/`. Release builds also expect a gitignored `android/key.properties`.
- **iOS Builds:** Open `ios/Runner.xcworkspace` and configure your signing team and bundle identifier for physical devices. Optionally add `GoogleService-Info.plist` to enable Firebase; otherwise the app boots gracefully with crash reporting disabled.

```sh
flutter devices
flutter run -d DEVICE_ID
```

The Android CI build is a debug artifact, not a signed Play release. For a
camera-mode check, use a physical Android device with camera permission and a
bundled offline English voice where available; the keyboard path remains the
fallback when camera or speech services are unavailable.

Grant microphone and speech recognition permissions when prompted to test live voice capture. If a simulator lacks a speech recognition service, test with typed input or the quick-phrase chips.

### Verification & Rebuilding the 3D Viewer

Continuous integration ([`.github/workflows/android-build.yml`](.github/workflows/android-build.yml)) runs static analysis, widget tests, and an `android-arm64` debug APK build on every push to `main` and every pull request.

```sh
# Dart static analysis & unit/widget tests (no device required)
flutter analyze
flutter test test

# Headless procedural animation checks (frame-rate independence & duplicate-letter release)
node tool/saniya/engine_test.mjs

# End-to-end simulator/device integration test (verifies every letter of "Hello hello!")
flutter test integration_test/saniya_test.dart -d DEVICE_ID
```

If you modify JavaScript, GLSL shaders, or `poses.json` under `tool/saniya/`, rebuild the bundled viewer asset (`assets/saniya/viewer.js`):

```sh
cd tool/saniya
npm ci
npm run build
```

---

## Frequently Asked Questions (FAQ)

### What does Indian Sign Language Translator do?
Indian Sign Language Translator is a free, open-source Flutter mobile app that translates spoken or typed English words into two-handed Indian Sign Language (ISL) fingerspelling performed by a 3D avatar named Saniya, and converts tapped ISL alphabet handshape cards back into spoken English audio.

### Does Indian Sign Language Translator work offline?
Typed-text fingerspelling, quick-phrase signing, and the 27-tile ISL alphabet keyboard work fully offline because the 3D glTF avatar (`ISL_Avatar_Likeness.glb`), pose library, Three.js viewer bundle, and handshape reference images are embedded inside the app. Live microphone speech-to-text and text-to-speech playback rely on the host device's OS speech engines.

### Does the app support full ISL grammar or A–Z fingerspelling?
The current version implements **Indian Sign Language fingerspelling for the English alphabet (A–Z)**. Non-alphabetic punctuation and whitespace act as word boundaries between fingerspelled words.

### How does Saniya animate signs without pre-recorded animation clips?
The bundled glTF model contains zero baked animation clips. Instead, `tool/saniya/engine.js` drives 46 skeletal joints through a critically damped/underdamped quaternion spring solver with shoulder-to-fingertip cascade delays, combined with continuous breathing, head drift, gaze saccades, blinking, and facial morph targets.

### Are there any known sign pose limitations?
Yes. As documented in [`docs/phaseplan/README.md`](docs/phaseplan/README.md), letters **R** and **T** involve self-occluded fingers in reference photography that landmark estimation cannot fully observe, so they are flagged for future signer-reviewed refinement.

---

## Contributing

Contributions are welcome! Fork the repository, create a focused feature branch
(for example `feat/word-sign-hello` or `fix/android-permission-copy`), verify
changes on Android or iOS, and open a pull request against `main` using the
[pull request template](.github/pull_request_template.md). Feature PRs should include:

1. **Feature name** — included in both the PR title and the feature name section.
2. **Feature description** — summary of changes, motivation, and verification steps.
3. **Mobile screenshot** — at least one screenshot demonstrating the feature on **Android or iOS**.

For whole-word signing contributions, read [`training-data/README.md`](training-data/README.md)
before recording anything. A contribution must include documented consent,
licence terms, anonymization, capture metadata, and quality checks. Raw videos,
faces, names, locations, and unreviewed derived landmarks do not belong in a
pull request. Start with an issue describing the proposed sign and data plan;
maintainers will confirm the format before any upload.

[Open Pull Request Template](.github/pull_request_template.md) · [Report a Bug or Request a Feature](https://github.com/pallavc34/indian-sign-language-translator/issues)

---

## Support the Project

[![Buy Me a Coffee](https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png)](https://buymeacoffee.com/pallavc34)

---

## License

Project source code and documentation are released under the [BSD 3-Clause License](LICENSE). Third-party libraries and assets retain their respective licenses; the bundled WebGL viewer includes [Three.js](https://threejs.org/) (`0.180.0`) under its original MIT license and its [license notice](assets/saniya/THREE-LICENSE.txt).
