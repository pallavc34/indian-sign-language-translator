# Speech-to-Signs Pipeline

File: [lib/screens/TranslateScreen.dart](../lib/screens/TranslateScreen.dart)

The **Speech to Signs** screen (`TranslateScreen`) unifies three input mechanisms—live microphone dictation, free-form text entry, and one-tap quick phrases—into a single deterministic fingerspelling playback pipeline driven by `SaniyaStage`.

---

## 1. Input Tokenization (`fingerspellingWords`)

All inputs are normalized before entering the 3D animation queue:

```dart
List<String> fingerspellingWords(String text) =>
    RegExp(r'[a-z]+').allMatches(text.toLowerCase()).map((m) => m[0]!).toList();
```

- **Lowercasing & filtering:** Converts input to lowercase and extracts contiguous ASCII alphabetic runs (`[a-z]+`).
- **Boundary handling:** Spaces, punctuation (`?`, `!`, `.`, `,`), digits, and special characters act implicitly as word boundaries without throwing errors or injecting unknown tokens.
- **Validation:** If `_words.isEmpty` (for example, submitting `"123!"` or whitespace), `_sign()` stops active playback and displays a floating `SnackBar`: `'Enter a word using A–Z'`.

### Quick-Phrase Presets

`TranslateScreen.phrases` provides eight zero-typing test/accessibility triggers rendered as horizontally scrollable `ActionChip` buttons:

`Hello` · `How are you?` · `What is your name?` · `Thank you` · `Welcome` · `Good morning` · `Yes` · `No`

Tapping any chip populates `_text.text` and calls `_sign(phrase)` immediately (enabled only once `_ready == true`).

---

## 2. Speech Recognition State Machine

`TranslateScreen` integrates the `speech_to_text` (`^7.5.0`) plugin using explicit concurrency tokens (`_utterance` and `_playback`) and lifecycle hooks.

```mermaid
stateDiagram-v2
    [*] --> Idle: SaniyaStage ready (_ready = true)
    Idle --> Starting: Tap Microphone (_starting = _capturing = true)
    Starting --> Listening: _speech.initialize() == true
    Starting --> Idle: _speech.initialize() == false / Exception
    Listening --> Listening: Partial recognition updates _text
    Listening --> GraceWait: Tap Stop OR status == notListeningStatus
    Listening --> Signing: result.finalResult == true OR status == doneStatus
    GraceWait --> Signing: Final result arrives or 3s timer expires (non-empty)
    GraceWait --> Idle: 3s timer expires (empty _text)
    Signing --> Idle: onDone(id) OR Stop button OR AppLifecycleState.paused/hidden
```

### Key Reliability Safeguards

| Mechanism | Implementation | Problem Solved |
| --- | --- | --- |
| **Singleton listener reattachment** | Reassigns `_speech.statusListener = _speechStatus` and `_speech.errorListener = onError` before `_speech.initialize(...)` | `SpeechToText` is a plugin singleton; returning to the tab or re-mounting ensures callbacks point to the active state instance |
| **Session generation token (`_utterance`)** | Incremented in `_microphone()`, `_cancelSpeech()`, and `_captureError()` | Prevents late `initialize()` or `onResult` callbacks from an aborted/cancelled mic session from mutating a newer session |
| **3-second end-of-speech timer (`_endOfSpeech`)** | Started by `_waitForFinalResult()` on `notListeningStatus` or manual stop tap | Some Android/iOS recognizers close the audio stream (`notListeningStatus`) up to 1–2 s before delivering the `finalResult` transcript; waiting avoids dropping valid speech |
| **Playback generation token (`_playback`)** | Incremented on every `_sign()` and `_stopPlayback()` call and passed to `SaniyaStage.play(_words, id)` | Ignores late `'letter'` and `'done'` WebView bridge events from superseded playback runs |
| **Lifecycle auto-pause (`WidgetsBindingObserver`)** | Listens to `AppLifecycleState.paused` and `AppLifecycleState.hidden` | Immediately cancels active mic capture (`_speech.cancel()`) and resets Saniya (`_stopPlayback()`) when the user backgrounds the app |
| **Read-only lock during dictation** | `TextField(readOnly: _capturing)` | Prevents user edits from colliding with live partial speech updates |
| **Dictation & cancel-on-error options** | `SpeechListenOptions(listenMode: ListenMode.dictation, cancelOnError: true)` | Configures platform speech recognizers for continuous multi-word phrases with clean error teardown |

---

## 3. UI Controls & Accessibility Layout

`TranslateScreen` arranges the 3D stage and input controls in a vertical `Column` inside `SafeArea(top: false)`:

1. **Stage Region (`Expanded` -> `Stack`):**
   - `Positioned.fill` hosting `SaniyaStage(key: _stage, topInset: 0)`.
   - Top-right `IconButton.filledTonal` (`Icons.stop_circle_outlined`, tooltip `'Stop signing'`) rendered conditionally when `_playing == true`.
   - Hidden test instrumentation widget (`Offstage` with `Key('current-letter')`).
2. **Input Bar (`Padding`):**
   - Pill-shaped `TextField` (`BorderRadius.circular(999)`, transparent fill) with `TextInputAction.go` and a trailing `Icons.play_arrow_rounded` button (`tooltip: 'Sign text'`).
   - Circular `48 × 48` `IconButton.filled` microphone button (`Icons.mic` when idle, `Icons.stop` with `colors.error` fill when `_capturing`). Both text submission and mic trigger remain disabled (`onPressed: null`) until `SaniyaStage` emits `'ready'`.
3. **Quick-Phrase Strip:**
   - Horizontal `SingleChildScrollView` containing outlined `ActionChip` items (`spacing: 8`).

---

## 4. Test Instrumentation Hook (`Key('current-letter')`)

To allow automated on-device integration tests (`integration_test/saniya_test.dart`) to verify **every individual letter callback** from the live WebGL engine—not merely that playback started and ended—`TranslateScreen` maintains an offstage `Text` widget:

```dart
onLetter: (id, word, letter) {
  if (id != _playback || !_playing) return;
  final current = _words[word].toUpperCase();
  setState(
    () => _currentLetter =
        '$word|$current|$letter|${letter + 1}/${current.length}',
  );
},
```

For example, while signing the second word `"hello"` at index `2` (the first `L`), `Key('current-letter')` contains `"1|HELLO|2|3/5"`. Because it is wrapped in `Offstage(offstage: true)`, it incurs zero visual footprint while remaining queryable via `find.byKey(const Key('current-letter'), skipOffstage: false)`.
