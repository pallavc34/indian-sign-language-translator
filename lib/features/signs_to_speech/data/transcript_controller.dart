import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../contracts.dart';
import '../recognizer/recognition_engine.dart';
import 'dictionary.dart';
import 'product_events.dart';

/// Result of a speak request, so the UI can show the right message.
enum SpeechOutcome {
  /// The transcript was spoken through an installed offline English voice.
  spoken,

  /// There was nothing to speak.
  emptyTranscript,

  /// No installed offline English voice passed the readiness check.
  voiceUnavailable,

  /// A voice existed but speaking failed.
  failed,

  /// A speak request was already running.
  alreadySpeaking,
}

/// One entry in the in-memory session history.
///
/// History lives only in this object: there is no disk persistence, no
/// analytics, and no landmark or frame data. It disappears with the session.
final class TranscriptHistoryEntry {
  const TranscriptHistoryEntry({
    required this.text,
    required this.spoken,
    required this.recordedAt,
  });

  final String text;

  /// Whether this text was actually handed to the speech engine.
  final bool spoken;

  final DateTime recordedAt;
}

/// Haptics fired when a sign commits. Injected so tests stay deterministic.
typedef CommitHaptic = Future<void> Function();

Future<void> _defaultCommitHaptic() => HapticFeedback.selectionClick();

/// Plain-language message shown when speech cannot be guaranteed offline.
const String offlineVoiceHint =
    'No offline English voice is installed. Download an English offline voice '
    'in your device settings, or use the keyboard.';

/// Owns the editable transcript and everything the user can do to it.
///
/// Recognition events only ever append an [AcceptedRecognition]. Rejected
/// frames become visible status, boundary suggestions stay suggestions, and
/// dictionary corrections require [acceptCorrection]. Nothing here persists to
/// disk and nothing here sends transcript text anywhere except the injected
/// [Tts] port.
final class SignsToSpeechController extends ChangeNotifier {
  SignsToSpeechController({
    required RecognitionEngine engine,
    required Tts tts,
    ConservativeDictionary dictionary = const ConservativeDictionary(),
    CommitHaptic haptic = _defaultCommitHaptic,
    DateTime Function()? clock,
  }) : _engine = engine,
       _tts = tts,
       _dictionary = dictionary,
       _haptic = haptic,
       _clock = clock ?? DateTime.now {
    _subscription = _engine.events.listen(_onRecognitionEvent);
    _engine.status.addListener(_onEngineStatusChanged);
    _engine.liveResult.addListener(_onLiveResultChanged);
  }

  static const int maxHistoryEntries = 20;

  final RecognitionEngine _engine;
  final Tts _tts;
  final ConservativeDictionary _dictionary;
  final CommitHaptic _haptic;
  final DateTime Function() _clock;

  late final StreamSubscription<RecognitionEvent> _subscription;
  final List<TranscriptHistoryEntry> _history = <TranscriptHistoryEntry>[];

  String _text = '';
  CorrectionSuggestion? _suggestion;
  String? _dismissedSuggestionKey;
  bool _boundarySuggested = false;
  RejectedRecognition? _lastRejected;
  String? _lastError;
  String? _speechNotice;
  bool _speaking = false;
  bool _hasSpoken = false;

  /// The editable transcript, exactly as it will be spoken.
  String get text => _text;

  /// The transcript, or a placeholder-friendly empty string.
  bool get hasText => _text.trim().isNotEmpty;

  /// A visible correction the user may accept; never applied automatically.
  CorrectionSuggestion? get correctionSuggestion => _suggestion;

  /// A pause after a committed sign; adding a space still needs a tap.
  bool get boundarySuggested => _boundarySuggested;

  /// Latest rejected classification, rendered as visible "uncertain" status.
  RejectedRecognition? get lastRejected => _lastRejected;

  /// Fatal runtime message (model, camera, or inference failure).
  String? get lastError => _lastError;

  /// Speech readiness/failure hint. Never a success claim.
  String? get speechNotice => _speechNotice;

  bool get speaking => _speaking;
  bool get hasSpoken => _hasSpoken;

  /// In-memory session history, newest first.
  List<TranscriptHistoryEntry> get history =>
      List<TranscriptHistoryEntry>.unmodifiable(_history);

  RecognitionEngineStatus get engineStatus => _engine.status.value;
  RecognitionResult? get liveResult => _engine.liveResult.value;

  bool get cameraActive {
    final state = engineStatus.state;
    return state == RecognitionEngineState.running ||
        state == RecognitionEngineState.starting;
  }

  // --- Transcript editing -------------------------------------------------

  /// Appends one character from the on-screen keyboard.
  ///
  /// The keyboard keeps its historical lowercase rendering; camera labels are
  /// appended as the uppercase labels the model emits.
  void addCharacter(String character) {
    if (character.isEmpty) {
      return;
    }
    _text += character;
    _boundarySuggested = false;
    _refreshSuggestion();
    notifyListeners();
  }

  /// Appends an explicit space from a UI action. Never called by segmentation.
  void addSpace() {
    if (_text.isNotEmpty && !_text.endsWith(' ')) {
      _text += ' ';
    }
    _boundarySuggested = false;
    _refreshSuggestion();
    notifyListeners();
  }

  void backspace() {
    if (_text.isEmpty) {
      return;
    }
    _text = _text.substring(0, _text.length - 1);
    _boundarySuggested = false;
    _refreshSuggestion();
    notifyListeners();
  }

  /// Replaces the transcript from the editable field.
  void setText(String value) {
    if (value == _text) {
      return;
    }
    _text = value;
    _boundarySuggested = false;
    _refreshSuggestion();
    notifyListeners();
  }

  /// Clears the transcript and keeps a recoverable history entry.
  void clear() {
    if (_text.isNotEmpty) {
      _recordHistory(spoken: false);
    }
    _text = '';
    _suggestion = null;
    _dismissedSuggestionKey = null;
    _boundarySuggested = false;
    _lastRejected = null;
    notifyListeners();
  }

  // --- Dictionary correction ---------------------------------------------

  /// Applies the currently visible suggestion; a no-op when there is none.
  void acceptCorrection() {
    final suggestion = _suggestion;
    if (suggestion == null) {
      return;
    }
    if (suggestion.start < 0 ||
        suggestion.end > _text.length ||
        suggestion.end <= suggestion.start) {
      _suggestion = null;
      notifyListeners();
      return;
    }
    _text = _text.replaceRange(
      suggestion.start,
      suggestion.end,
      suggestion.replacement,
    );
    _suggestion = null;
    _dismissedSuggestionKey = null;
    _refreshSuggestion();
    notifyListeners();
  }

  /// Hides the current suggestion until the transcript changes.
  void dismissCorrection() {
    final suggestion = _suggestion;
    if (suggestion == null) {
      return;
    }
    _dismissedSuggestionKey = suggestion.key;
    _suggestion = null;
    notifyListeners();
  }

  // --- Speech -------------------------------------------------------------

  /// Speaks the transcript through the injected [Tts] port.
  ///
  /// The availability probe runs before every attempt. A false answer leaves the
  /// text untouched and sets [speechNotice] to the explicit download hint; no
  /// success is ever claimed without the check.
  Future<SpeechOutcome> speak() async {
    if (_speaking) {
      return SpeechOutcome.alreadySpeaking;
    }
    if (_text.trim().isEmpty) {
      return SpeechOutcome.emptyTranscript;
    }

    var available = false;
    try {
      available = await _tts.isAvailable();
    } catch (error) {
      debugPrint('SignsToSpeech: TTS availability threw: $error');
    }

    if (!available) {
      _speechNotice = offlineVoiceHint;
      notifyListeners();
      return SpeechOutcome.voiceUnavailable;
    }

    _speechNotice = null;
    _speaking = true;
    notifyListeners();
    try {
      await _tts.speak(_text);
      _hasSpoken = true;
      _recordHistory(spoken: true);
      return SpeechOutcome.spoken;
    } catch (error) {
      debugPrint('SignsToSpeech: TTS speak failed: $error');
      _speechNotice = offlineVoiceHint;
      return SpeechOutcome.failed;
    } finally {
      _speaking = false;
      notifyListeners();
    }
  }

  /// Stops in-progress speech, keeping the transcript.
  Future<void> stopSpeaking() async {
    try {
      await _tts.stop();
    } catch (error) {
      debugPrint('SignsToSpeech: TTS stop failed: $error');
    }
    _speaking = false;
    notifyListeners();
  }

  // --- Session history ----------------------------------------------------

  /// Loads a history entry back into the transcript for editing or re-speaking.
  void restoreHistory(TranscriptHistoryEntry entry) {
    _text = entry.text;
    _boundarySuggested = false;
    _refreshSuggestion();
    notifyListeners();
  }

  void clearHistory() {
    _history.clear();
    notifyListeners();
  }

  // --- Camera session -----------------------------------------------------

  /// Explicit user action that starts capture. Never called on mount.
  Future<void> startCamera() async {
    _lastError = null;
    _lastRejected = null;
    _boundarySuggested = false;
    notifyListeners();
    await _engine.start();
    if (engineStatus.isUnavailable) {
      _lastError = engineStatus.message;
    }
    notifyListeners();
  }

  /// Stops capture and drops any live recognition status.
  Future<void> stopCamera() async {
    await _engine.stop();
    _lastRejected = null;
    _boundarySuggested = false;
    notifyListeners();
  }

  // --- Recognition events -------------------------------------------------

  void _onRecognitionEvent(RecognitionEvent event) {
    switch (event) {
      case AcceptedRecognition():
        _text += event.label;
        _lastRejected = null;
        _boundarySuggested = false;
        _refreshSuggestion();
        unawaited(_haptic());
      case RejectedRecognition():
        _lastRejected = event;
      case BoundaryEvent():
        if (_text.trim().isNotEmpty && !_text.endsWith(' ')) {
          _boundarySuggested = true;
        }
      case RecognitionError():
        _lastError = event.message;
        if (event.fatal) {
          _boundarySuggested = false;
        }
    }
    notifyListeners();
  }

  void _onEngineStatusChanged() {
    if (engineStatus.isUnavailable && engineStatus.message.isNotEmpty) {
      _lastError = engineStatus.message;
    }
    notifyListeners();
  }

  void _onLiveResultChanged() {
    notifyListeners();
  }

  void _refreshSuggestion() {
    final next = _dictionary.suggestionFor(_text);
    if (next == null) {
      _suggestion = null;
      _dismissedSuggestionKey = null;
      return;
    }
    if (_dismissedSuggestionKey == next.key) {
      _suggestion = null;
      return;
    }
    _suggestion = next;
  }

  void _recordHistory({required bool spoken}) {
    if (_text.trim().isEmpty) {
      return;
    }
    if (_history.isNotEmpty &&
        _history.first.text == _text &&
        _history.first.spoken == spoken) {
      return;
    }
    _history.insert(
      0,
      TranscriptHistoryEntry(text: _text, spoken: spoken, recordedAt: _clock()),
    );
    while (_history.length > maxHistoryEntries) {
      _history.removeLast();
    }
  }

  @override
  void dispose() {
    _engine.status.removeListener(_onEngineStatusChanged);
    _engine.liveResult.removeListener(_onLiveResultChanged);
    unawaited(_subscription.cancel());
    unawaited(_tts.dispose());
    unawaited(_engine.dispose());
    super.dispose();
  }
}
