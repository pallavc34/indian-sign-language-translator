import 'package:flutter_test/flutter_test.dart';
import 'package:sign_language_translator/features/signs_to_speech/contracts.dart';
import 'package:sign_language_translator/features/signs_to_speech/data/dictionary.dart';
import 'package:sign_language_translator/features/signs_to_speech/data/product_events.dart';
import 'package:sign_language_translator/features/signs_to_speech/data/transcript_controller.dart';
import 'package:sign_language_translator/features/signs_to_speech/recognizer/recognition_engine.dart';

import '../support/support.dart';

final class _ProductHarness {
  _ProductHarness({
    List<RecognitionResult> results = const <RecognitionResult>[],
    bool ttsAvailable = true,
    ConservativeDictionary dictionary = const ConservativeDictionary(),
  }) {
    source = FakeLandmarkSource();
    recognizer = FakeRecognizer(results: results);
    tts = FakeTts(available: ttsAvailable);
    controller = SignsToSpeechController(
      engine: RecognitionEngine(source: source, recognizer: recognizer),
      tts: tts,
      dictionary: dictionary,
      haptic: () async => haptics.add('commit'),
      clock: () => DateTime.utc(2026, 11, 27, 12),
    );
    addTearDown(controller.dispose);
  }

  late final FakeLandmarkSource source;
  late final FakeRecognizer recognizer;
  late final FakeTts tts;
  late final SignsToSpeechController controller;
  final List<String> haptics = <String>[];

  Future<void> startCamera() async {
    await controller.startCamera();
    await pumpEventQueue();
  }

  Future<void> emit(int timestampUs, {bool handPresent = true}) async {
    source.emit(
      syntheticLandmarkFrame(
        timestampUs: timestampUs,
        leftPresent: handPresent,
        rightPresent: handPresent,
      ),
    );
    await pumpEventQueue();
  }
}

List<RecognitionResult> accepted(String label, int count) {
  return List<RecognitionResult>.generate(
    count,
    (_) => RecognitionResult(label, 0.95, true, 'fake-v1'),
  );
}

void main() {
  test(
    'an accepted sign appends to the transcript and fires haptics once',
    () async {
      final harness = _ProductHarness(results: accepted('A', 4));
      await harness.startCamera();

      for (var frame = 0; frame <= 3; frame++) {
        await harness.emit(frame * 100000);
      }

      expect(harness.controller.text, 'A');
      expect(harness.haptics, <String>['commit']);
    },
  );

  test('a rejected classification is visible and never appended', () async {
    final harness = _ProductHarness(
      results: const <RecognitionResult>[
        RecognitionResult('L', 0.2, false, 'fake-v1'),
      ],
    );
    await harness.startCamera();
    await harness.emit(0);

    expect(harness.controller.text, isEmpty);
    expect(harness.controller.lastRejected, isNotNull);
    expect(
      harness.controller.lastRejected!.reason,
      RejectedReason.lowConfidence,
    );
    expect(harness.controller.liveResult?.accepted, isFalse);
    expect(harness.haptics, isEmpty);
  });

  test('an absent hand is visible and never appended', () async {
    final harness = _ProductHarness();
    await harness.startCamera();
    await harness.emit(0, handPresent: false);

    expect(harness.controller.text, isEmpty);
    expect(harness.controller.lastRejected!.reason, RejectedReason.noHand);
  });

  test('a pause suggests a boundary but never inserts a space', () async {
    final harness = _ProductHarness(results: accepted('A', 4));
    await harness.startCamera();

    for (var frame = 0; frame <= 3; frame++) {
      await harness.emit(frame * 100000);
    }
    expect(harness.controller.text, 'A');

    await harness.emit(400000, handPresent: false);
    await harness.emit(1100000, handPresent: false);

    expect(harness.controller.boundarySuggested, isTrue);
    expect(harness.controller.text, 'A'); // no implicit space

    harness.controller.addSpace();
    expect(harness.controller.text, 'A ');
    expect(harness.controller.boundarySuggested, isFalse);
  });

  test('space is explicit and cannot double up', () {
    final harness = _ProductHarness();
    harness.controller.addCharacter('h');
    harness.controller.addCharacter('i');
    harness.controller.addSpace();
    harness.controller.addSpace();

    expect(harness.controller.text, 'hi ');
  });

  test('dictionary correction is visible and only applied on accept', () {
    final harness = _ProductHarness();

    harness.controller.setText('HELL');
    final suggestion = harness.controller.correctionSuggestion;
    expect(suggestion, isNotNull);
    expect(suggestion!.replacement, 'HELLO');
    expect(harness.controller.text, 'HELL'); // never auto-rewritten

    harness.controller.acceptCorrection();
    expect(harness.controller.text, 'HELLO');
    expect(harness.controller.correctionSuggestion, isNull);
  });

  test('a dismissed correction stays dismissed until the text changes', () {
    final harness = _ProductHarness();

    harness.controller.setText('HELL');
    harness.controller.dismissCorrection();
    expect(harness.controller.correctionSuggestion, isNull);
    expect(harness.controller.text, 'HELL');

    harness.controller.setText('HELLO');
    expect(harness.controller.correctionSuggestion, isNull);
  });

  test('an ambiguous completion shows no suggestion', () {
    const ambiguous = ConservativeDictionary(words: <String>['HELLO', 'HELP']);
    final harness = _ProductHarness(dictionary: ambiguous);

    harness.controller.setText('HEL');

    expect(harness.controller.correctionSuggestion, isNull);
  });

  test(
    'speech without an offline English voice is reported, not claimed',
    () async {
      final harness = _ProductHarness(ttsAvailable: false);
      harness.controller.setText('HELLO');

      final outcome = await harness.controller.speak();

      expect(outcome, SpeechOutcome.voiceUnavailable);
      expect(harness.tts.spoken, isEmpty);
      expect(
        harness.controller.speechNotice,
        contains('offline English voice'),
      );
      expect(harness.controller.hasSpoken, isFalse);
    },
  );

  test(
    'speak and re-speak use the injected TTS and record one history entry',
    () async {
      final harness = _ProductHarness();
      harness.controller.setText('HELLO');

      expect(await harness.controller.speak(), SpeechOutcome.spoken);
      expect(harness.tts.spoken, <String>['HELLO']);
      expect(harness.controller.hasSpoken, isTrue);
      expect(harness.controller.history, hasLength(1));
      expect(harness.controller.history.single.spoken, isTrue);
      expect(
        harness.controller.history.single.recordedAt,
        DateTime.utc(2026, 11, 27, 12),
      );

      expect(await harness.controller.speak(), SpeechOutcome.spoken);
      expect(harness.tts.spoken, <String>['HELLO', 'HELLO']);
      // Re-speaking the same text does not duplicate history.
      expect(harness.controller.history, hasLength(1));
    },
  );

  test('clear keeps a recoverable in-memory history entry', () async {
    final harness = _ProductHarness();
    harness.controller.setText('HELLO');
    await harness.controller.speak();

    harness.controller.clear();

    expect(harness.controller.text, isEmpty);
    expect(harness.controller.history, hasLength(2));
    expect(harness.controller.history.first.spoken, isFalse);
    expect(harness.controller.history.first.text, 'HELLO');

    harness.controller.restoreHistory(harness.controller.history.last);
    expect(harness.controller.text, 'HELLO');

    harness.controller.clearHistory();
    expect(harness.controller.history, isEmpty);
  });

  test('editing supports typing, backspace, and replacement', () {
    final harness = _ProductHarness();

    harness.controller.addCharacter('h');
    harness.controller.addCharacter('i');
    expect(harness.controller.text, 'hi');

    harness.controller.backspace();
    expect(harness.controller.text, 'h');

    harness.controller.setText('xyz');
    harness.controller.backspace();
    expect(harness.controller.text, 'xy');

    harness.controller.clear();
    expect(harness.controller.text, isEmpty);
  });

  test('camera status follows explicit start and stop', () async {
    final harness = _ProductHarness();
    expect(harness.controller.cameraActive, isFalse);

    await harness.startCamera();
    expect(harness.controller.cameraActive, isTrue);
    expect(
      harness.controller.engineStatus.state,
      RecognitionEngineState.running,
    );

    await harness.controller.stopCamera();
    expect(harness.controller.cameraActive, isFalse);
    expect(
      harness.controller.engineStatus.state,
      RecognitionEngineState.stopped,
    );
    expect(harness.source.stopCalls, 1);
  });
}
