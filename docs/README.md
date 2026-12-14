# Indian Sign Language Translator — Technical Documentation

> **System Scope:** Cross-platform Flutter mobile application (`Android` & `iOS`) providing bidirectional English ↔ Indian Sign Language (ISL) alphabet fingerspelling via **Speech to Signs** (on-device STT + real-time 3D WebGL 2 avatar *Saniya*) and **Signs to Speech** (27-tile ISL alphabet keyboard + on-device TTS).

This directory contains the deep-dive technical reference for every subsystem in **Indian Sign Language Translator** (`sign_language_translator`, `v2.3.0+9`).

---

## Documentation Map

| Document | Subsystem | Primary Source Files |
| --- | --- | --- |
| [System Architecture & Platform Setup](architecture.md) | App bootstrap, Firebase Crashlytics/Analytics, Material 3 theming, navigation shell, Android/iOS build config, legacy modules | `lib/main.dart`, `lib/constants.dart`, `lib/screens/MainScaffold.dart`, `lib/widgets/ModeSwitch.dart`, `android/`, `ios/` |
| [Speech-to-Signs Pipeline](speech-to-signs.md) | `SpeechToText` session lifecycle, utterance generation guards, text tokenization, quick phrases, playback state hooks | `lib/screens/TranslateScreen.dart` |
| [3D Avatar & Flutter–WebView Bridge](3d-avatar-and-webview-bridge.md) | GLTF/GLB asset schema, chunked Base64 streaming, `SaniyaBridge` RPC protocol, Hybrid Composition, lighting, ACES Filmic & GLSL skin shader | `lib/widgets/SaniyaStage.dart`, `tool/saniya/viewer.js`, `tool/saniya/skin.js`, `avatar/likeness/ISL_Avatar_Likeness.glb` |
| [Procedural Animation Engine](procedural-animation-engine.md) | Critically damped/underdamped quaternion spring solver, bone stiffness/delay cascade, step scheduler, idle motion & facial morph targets | `tool/saniya/engine.js`, `tool/saniya/engine_test.mjs` |
| [Offline Pose Fitting & IK Pipeline](pose-fitting-pipeline.md) | MediaPipe Tasks 3D landmark extraction, hybrid depth scaling, palm alignment, digit fitting, analytical 2-bone arm IK, reproducible asset bundling | `tool/saniya/detect_hands.py`, `tool/saniya/build_poses.py`, `tool/saniya/preview.js`, `tool/saniya/hand_landmarks*.json`, `tool/saniya/poses.json` |
| [Signs-to-Speech Keyboard & Visual Assets](signs-to-speech.md) | Interactive 27-tile ISL image keyboard, composition buffer, `FlutterTts` synthesis, zoom modal, bundled `images/` catalog | `lib/screens/SignsToSpeechTranslator.dart`, `lib/screens/ZoomScreen.dart`, `images/` |
| [Build, Testing & CI/CD](build-testing-ci.md) | Toolchain versions, Firebase & keystore configuration, widget/headless/integration test suites, GitHub Actions pipeline | `pubspec.yaml`, `test/`, `integration_test/saniya_test.dart`, `.github/workflows/android-build.yml` |
| [Saniya Implementation Phase Plan](phaseplan/README.md) | Historical 5-phase engineering notes, known pose limitations, simulator demo video, and alphabet comparison sheet | `docs/phaseplan/README.md`, `docs/phaseplan/alphabet-review.jpg`, `docs/phaseplan/hello-simulator.mp4` |

---

## High-Level Runtime Architecture

```mermaid
flowchart TB
    User["User (Voice, Text, or Touch)"] --> MainScaffold["MainScaffold (IndexedStack + ModeSwitch)"]

    MainScaffold -->|"Index 0: Speech to Signs"| TranslateScreen["TranslateScreen"]
    MainScaffold -->|"Index 1: Signs to Speech"| SignsToSpeech["SignsToSpeechTranslator"]

    TranslateScreen -->|"Microphone Audio"| STT["speech_to_text Plugin (OS Recognizer)"]
    STT -->|"Final Transcript"| Tokenizer["fingerspellingWords() [a-z]+"]
    TranslateScreen -->|"Typed Input / Quick Phrases"| Tokenizer

    Tokenizer -->|"List<String> words, playbackId"| SaniyaStage["SaniyaStage (WebViewController)"]
    SaniyaStage -->|"512 KiB Base64 Chunks (runJavaScript)"| ViewerJS["assets/saniya/viewer.js (Three.js + WebGL 2)"]
    SaniyaStage <-->|"SaniyaBridge JS Channel (boot, ready, letter, done, error)"| ViewerJS
    ViewerJS --> EngineJS["Procedural Engine (tool/saniya/engine.js)"]
    ViewerJS --> SkinShader["GLSL Dermal Shader (tool/saniya/skin.js)"]
    EngineJS -->|"46 Bone Quaternions + 35 Morph Targets"| GLB["ISL_Avatar_Likeness.glb (18.93 MB)"]

    SignsToSpeech -->|"27-Tile Grid (A–Z + SPACE)"| TextBuffer["Message Composition Buffer"]
    SignsToSpeech -->|"Long Press"| ZoomScreen["ZoomScreen (Full-Width Preview)"]
    TextBuffer -->|"Speak Button"| TTS["flutter_tts Plugin (OS Speech Engine)"]
```

---

## Core Technical Characteristics at a Glance

| Aspect | Specification |
| --- | --- |
| **Application Package** | `sign_language_translator` (`v2.3.0+9`), Flutter `>=3.50.1`, Dart `^3.14.0` |
| **Android Identifiers** | Package `com.andrdoc.signlanguage`, Java 21 / Kotlin JVM 21, AGP `9.5.2`, `RECORD_AUDIO` + `INTERNET` |
| **iOS Identifiers** | Bundle ID `com.andrdoc.signLanguageTranslator`, minimum deployment target `iOS 15.0` |
| **3D Rendering Stack** | `webview_flutter` (`4.14.1`) + `Three.js` (`0.180.0`) bundled via `esbuild` (`0.25.12`) |
| **Avatar Geometry & Rig** | `avatar/likeness/ISL_Avatar_Likeness.glb` (18,929,632 bytes; 74 nodes, 17 meshes, 1 skin, 35 facial blendshapes, 0 baked clips) |
| **Animation Paradigm** | 100% procedural at 60 Hz+ with frame-rate-independent `dt` integration and per-bone quaternion springs |
| **Sign Vocabulary** | Two-handed Indian Sign Language fingerspelling for English letters **A–Z** plus a relaxed **welcome** pose |
| **Offline Capability** | Typed/quick-phrase 3D fingerspelling and the 27-tile ISL keyboard operate fully offline using bundled local assets; live mic STT and TTS depend on device speech services |
| **License** | BSD 3-Clause License (`LICENSE`); bundled Three.js runtime under its original MIT license (`assets/saniya/THREE-LICENSE.txt`) |
