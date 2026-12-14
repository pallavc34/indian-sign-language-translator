import 'package:flutter_test/flutter_test.dart';
import 'package:sign_language_translator/features/signs_to_speech/contracts.dart';

import '../support/support.dart';

void main() {
  group('FakeLandmarkSource', () {
    test('delivers preloaded frames synchronously on start', () async {
      final frame = canonicalSyntheticFrame();
      final source = FakeLandmarkSource(frames: <LandmarkFrame>[frame]);
      final received = <LandmarkFrame>[];
      source.frames.listen(received.add);

      await source.start();

      expect(received, hasLength(1));
      expect(received.single, same(frame));
      expect(source.isStarted, isTrue);
      expect(source.startCalls, 1);
      expect(source.pendingFrames, isEmpty);

      await source.stop();
      expect(source.stopCalls, 1);
      expect(source.isStarted, isFalse);

      await source.dispose();
      expect(source.disposeCalls, 1);
      expect(source.isDisposed, isTrue);
    });

    test('emit reaches a listener before the call returns', () async {
      final source = FakeLandmarkSource();
      final received = <LandmarkFrame>[];
      source.frames.listen(received.add);

      await source.start();
      source.emit(syntheticLandmarkFrame(timestampUs: 7));

      expect(received, hasLength(1));
      expect(received.single.timestampUs, 7);
    });

    test('reports start failures without starting', () async {
      const failure = SignsToSpeechUnavailable('permission denied');
      final source = FakeLandmarkSource(startError: failure);

      await expectLater(source.start(), throwsA(same(failure)));
      expect(source.isStarted, isFalse);
    });

    test('forwards stream errors', () async {
      final source = FakeLandmarkSource();
      final errors = <Object>[];
      source.frames.listen((_) {}, onError: errors.add);
      await source.start();

      final failure = StateError('camera lost');
      source.emitError(failure, StackTrace.current);

      expect(errors, <Object>[failure]);
    });

    test('rejects use after dispose', () async {
      final source = FakeLandmarkSource();
      await source.dispose();

      expect(() => source.emit(canonicalSyntheticFrame()), throwsStateError);
      await expectLater(source.start(), throwsStateError);
      await expectLater(source.stop(), throwsStateError);

      await source.dispose();
      expect(source.disposeCalls, 2);
    });
  });

  group('FakeRecognizer', () {
    test('requires load before classify', () async {
      final recognizer = FakeRecognizer();

      await expectLater(
        recognizer.classify(PoseWindow(<LandmarkFrame>[])),
        throwsStateError,
      );
      expect(recognizer.classifyCalls, 1);
      expect(recognizer.windows, isEmpty);
    });

    test('returns queued results in order, then the default', () async {
      const first = RecognitionResult('H', 0.91, true, 'v1-test');
      const second = RecognitionResult('E', 0.55, false, 'v1-test');
      final recognizer = FakeRecognizer(
        results: <RecognitionResult>[first, second],
      );
      final window = PoseWindow(<LandmarkFrame>[canonicalSyntheticFrame()]);

      await recognizer.load();
      expect(recognizer.loadCalls, 1);
      expect(recognizer.isLoaded, isTrue);

      expect(await recognizer.classify(window), same(first));
      expect(await recognizer.classify(window), same(second));
      expect(await recognizer.classify(window), same(fakeDefaultRecognition));

      expect(recognizer.classifyCalls, 3);
      expect(recognizer.windows, hasLength(3));
      expect(recognizer.windows.first, same(window));
      expect(recognizer.queuedResults, isEmpty);
    });

    test('surfaces load and classify failures', () async {
      final loadFailure = StateError('missing asset');
      final loadFake = FakeRecognizer(loadError: loadFailure);
      await expectLater(loadFake.load(), throwsA(same(loadFailure)));
      expect(loadFake.isLoaded, isFalse);

      final classifyFailure = StateError('bad tensor');
      final classifyFake = FakeRecognizer(classifyError: classifyFailure);
      await classifyFake.load();
      final window = PoseWindow(<LandmarkFrame>[]);
      await expectLater(
        classifyFake.classify(window),
        throwsA(same(classifyFailure)),
      );
      // The window is still recorded so tests can inspect the offending input.
      expect(classifyFake.windows.single, same(window));
    });

    test('dispose is recorded and blocks later use', () async {
      final recognizer = FakeRecognizer();
      await recognizer.load();

      await recognizer.dispose();
      await recognizer.dispose();

      expect(recognizer.disposeCalls, 2);
      expect(recognizer.isDisposed, isTrue);
      await expectLater(recognizer.load(), throwsStateError);
      await expectLater(
        recognizer.classify(PoseWindow(<LandmarkFrame>[])),
        throwsStateError,
      );
    });
  });

  group('FakeTts', () {
    test('records speak, stop, and dispose order', () async {
      final tts = FakeTts();

      expect(await tts.isAvailable(), isTrue);
      await tts.speak('hello');
      await tts.speak('world');
      await tts.stop();
      await tts.dispose();

      expect(tts.availabilityChecks, 1);
      expect(tts.spoken, <String>['hello', 'world']);
      expect(tts.speakCalls, 2);
      expect(tts.stopCalls, 1);
      expect(tts.commands, <String>[
        'speak:hello',
        'speak:world',
        'stop',
        'dispose',
      ]);
    });

    test(
      'refuses to speak when no offline English voice is available',
      () async {
        final tts = FakeTts(available: false);

        expect(await tts.isAvailable(), isFalse);
        await expectLater(tts.speak('hello'), throwsStateError);
        expect(tts.spoken, isEmpty);
      },
    );

    test('surfaces engine failures without recording speech', () async {
      final tts = FakeTts(speakError: StateError('engine busy'));

      await expectLater(tts.speak('hello'), throwsStateError);
      expect(tts.spoken, isEmpty);
      expect(tts.commands, isEmpty);
    });

    test('dispose is idempotent but counts every call', () async {
      final tts = FakeTts();
      await tts.dispose();
      await tts.dispose();

      expect(tts.disposeCalls, 2);
      expect(tts.commands, <String>['dispose']);
      await expectLater(tts.speak('hello'), throwsStateError);
    });
  });
}
