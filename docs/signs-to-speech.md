# Signs-to-Speech Keyboard & Visual Assets

Files:
- [lib/screens/SignsToSpeechTranslator.dart](../lib/screens/SignsToSpeechTranslator.dart)
- [lib/screens/ZoomScreen.dart](../lib/screens/ZoomScreen.dart)
- `images/` (40 bundled PNG, JPG, and GIF assets)

The **Signs to Speech** screen (`SignsToSpeechTranslator`) provides an interactive Indian Sign Language alphabet keyboard that lets users compose English text from handshape illustrations and read it aloud via on-device Text-to-Speech.

---

## 1. Architecture & Interaction Flow

```mermaid
flowchart TB
    Grid["3-Column GridView (27 Tiles: A–Z + SPACE)"] -->|"Tap A–Z"| AddChar["_addChar(letter)"]
    Grid -->|"Tap SPACE"| AddSpace["_addChar(' ')"]
    Grid -->|"Long Press A–Z"| Zoom["Navigator.push -> ZoomScreen(imageName)"]
    AddChar --> Buffer["State String: theText"]
    AddSpace --> Buffer
    Controls["Action Bar: Clear / Backspace / Speak"] -->|"Clear"| Clear["_clear() -> ''"]
    Controls -->|"Backspace"| Backspace["_backspace() -> substring(0, len - 1)"]
    Controls -->|"Speak"| EmptyCheck{"theText.trim().isEmpty?"}
    EmptyCheck -->|Yes| Toast["Fluttertoast: 'Please enter some text'"]
    EmptyCheck -->|No| TTS["FlutterTts.speak(theText)"]
```

---

## 2. UI Implementation Details

### Message Composition Card

- Outlined container (`BorderRadius.circular(22)`, transparent fill, `colors.outlineVariant` border) displaying `theText` at `24 px` `FontWeight.w500`, falling back to `"Tap signs to build words..."` in `colors.onSurfaceVariant` when empty.
- Inline action row aligned right:
  - **Clear Text** (`FluentIcons.delete_24_regular`, tooltip `'Clear Text'`)
  - **Backspace** (`FluentIcons.backspace_24_regular`, tooltip `'Backspace'`)
  - **Speak** (`FilledButton.icon` with `FluentIcons.speaker_2_24_regular`) invoking `flutterTts.speak(theText)` via `flutter_tts` (`^4.2.5`).
- Empty submission displays a `Fluttertoast` (`^10.0.3`) message: `'Please enter some text'`.

### 27-Tile ISL Alphabet Grid

- Built with `GridView.builder` (`crossAxisCount: 3`, `crossAxisSpacing: 12.0`, `mainAxisSpacing: 12.0`, `childAspectRatio: 1.0`, `itemCount: 27`).
- **Indices `0..25`:** Lowercase `a`–`z` mapped to `images/<letter>.png` (`String.fromCharCode(97 + index)`), enclosed in a rounded `16 px` outlined card (`Material` + `InkWell`) with a `black54` uppercase badge (`A`–`Z`) in the bottom-right corner.
- **Index `26`:** Dedicated `"SPACE"` tile appending `" "` to `theText`.
- **Long-Press Enlargement (`ZoomScreen`):** Long-pressing any `A`–`Z` tile pushes `ZoomScreen(imageName: 'images/$letter.png')`, rendering the handshape asset at full viewport width (`BoxFit.fitWidth`) inside a translucent dark backdrop (`Color(0x33000000)`).

---

## 3. Bundled `images/` Asset Inventory (40 Files)

Declared in `pubspec.yaml` under `flutter.assets` (`- images/`):

| Category | Files | Usage in Codebase |
| --- | --- | --- |
| **Alphabet Handshapes (26)** | `images/a.png` through `images/z.png` | `SignsToSpeechTranslator` keyboard tiles, `ZoomScreen`, `detect_hands.py` & `build_poses.py` source references, `preview.js` comparison sheet, legacy `TranslationDisplayScreen` |
| **Digit Handshapes (10)** | `images/zero.png` through `images/nine.png` | Bundled reference assets in `images/` (currently not exposed in `SignsToSpeechTranslator` or `TranslateScreen`) |
| **App & Legacy UI Graphics (4)** | `images/splash.png`, `images/mic.jpg`, `images/space.jpg`, `images/spinningwheel.gif` | `splash.png` used in `SplashScreen.dart` and Android/iOS launcher/splash resources; `spinningwheel.gif` used as fallback in legacy `TranslationDisplayScreen.dart`; `mic.jpg` & `space.jpg` retained in `images/` |
