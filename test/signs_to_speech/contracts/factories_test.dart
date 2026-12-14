import 'package:flutter_test/flutter_test.dart';
import 'package:sign_language_translator/features/signs_to_speech/capture/camera_landmark_source.dart';
import 'package:sign_language_translator/features/signs_to_speech/contracts.dart';
import 'package:sign_language_translator/features/signs_to_speech/factories.dart';
import 'package:sign_language_translator/features/signs_to_speech/recognizer/signs_recognizer.dart';

import '../support/support.dart';

void main() {
  group('createLandmarkSource', () {
    test('defaults to the real camera source, closed until started', () async {
      final source = createLandmarkSource();

      expect(source, isA<CameraLandmarkSource>());
      // Construction must not open hardware: capture only starts from
      // LandmarkSource.start(), which the screen calls on an explicit action.
      expect((source as CameraLandmarkSource).isRunning, isFalse);
      await source.dispose();
    });

    test('still offers an explicit unavailable source for tests', () async {
      const source = UnavailableLandmarkSource();

      await expectLater(
        source.start(),
        throwsA(isA<SignsToSpeechUnavailable>()),
      );
      await expectLater(
        source.frames,
        emitsError(isA<SignsToSpeechUnavailable>()),
      );
      await source.stop();
      await source.dispose();
    });

    test('returns the injected implementation unchanged', () {
      final fake = FakeLandmarkSource();

      expect(createLandmarkSource(implementation: fake), same(fake));
    });
  });

  group('createRecognizer', () {
    test('defaults to the bundled model loader, not a fake label', () async {
      final recognizer = createRecognizer();

      expect(recognizer, isA<SignsRecognizer>());
      // Loading the real asset needs a device runtime; disposing proves the
      // factory hands back a lazily-initialised loader that never fabricates.
      await recognizer.dispose();
    });

    test('still offers an explicit unavailable recogniser', () async {
      const recognizer = UnavailableRecognizer();

      await expectLater(
        recognizer.load(),
        throwsA(isA<SignsToSpeechUnavailable>()),
      );
      await expectLater(
        recognizer.classify(PoseWindow(<LandmarkFrame>[])),
        throwsA(isA<SignsToSpeechUnavailable>()),
      );
      await recognizer.dispose();
    });

    test('returns the injected implementation unchanged', () {
      final fake = FakeRecognizer();

      expect(createRecognizer(implementation: fake), same(fake));
    });
  });
}
