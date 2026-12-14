import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sign_language_translator/features/signs_to_speech/capture/camera_landmark_source.dart';
import 'package:sign_language_translator/features/signs_to_speech/capture/captured_frame.dart';
import 'package:sign_language_translator/features/signs_to_speech/contracts.dart';
import 'package:sign_language_translator/features/signs_to_speech/landmarks/hand_observation.dart';

import 'capture_fakes.dart';
import 'hand_fixtures.dart';

void main() {
  CapturedFrame capturedFrame({int timestampUs = 0}) {
    return CapturedFrame(
      width: 640,
      height: 480,
      planes: const <FramePlane>[],
      format: PixelFormat.yuv420,
      rotation: null,
      isFrontCamera: true,
      timestampUs: timestampUs,
    );
  }

  HandExtraction leftHandExtraction() {
    return HandExtraction(
      hands: <HandObservation>[handFixtureObservation()],
      imageWidth: 640,
      imageHeight: 480,
    );
  }

  group('CameraLandmarkSource', () {
    late FakeFrameSource frameSource;
    late FakeExtractor extractor;
    late CameraLandmarkSource source;

    setUp(() {
      frameSource = FakeFrameSource();
      extractor = FakeExtractor();
      source = CameraLandmarkSource(
        frameSource: frameSource,
        extractor: extractor,
      );
    });

    tearDown(() async {
      await source.dispose();
      await frameSource.close();
    });

    test('turns one extraction into one Contract 1 frame', () async {
      extractor.outcomes.add(leftHandExtraction());
      final received = <LandmarkFrame>[];
      final subscription = source.frames.listen(received.add);

      await source.start();
      frameSource.emit(capturedFrame(timestampUs: 1234));
      await pumpEventQueue();

      expect(received, hasLength(1));
      final frame = received.single;
      expect(frame.hasCanonicalShape, isTrue);
      expect(frame.timestampUs, 1234);
      expect(frame.leftPresent, isTrue);
      expect(frame.rightPresent, isFalse);
      expect(frame.values[0], closeTo(0, 1e-6));
      expect(frame.values[84], 1);
      expect(frame.values[85], 0);
      expect(
        source.overlay.value?.hands.single.side,
        HandSide.left,
        reason: 'the overlay is fed from the same resolved extraction',
      );

      await subscription.cancel();
    });

    test('drops frames while one is in flight instead of queueing', () async {
      extractor.gate = Completer<void>();
      final received = <LandmarkFrame>[];
      final subscription = source.frames.listen(received.add);

      await source.start();
      frameSource.emit(capturedFrame(timestampUs: 1));
      frameSource.emit(capturedFrame(timestampUs: 2));
      frameSource.emit(capturedFrame(timestampUs: 3));
      await pumpEventQueue();

      expect(
        extractor.frames,
        hasLength(1),
        reason: 'frames 2 and 3 arrived while 1 was still in flight',
      );

      extractor.gate!.complete();
      await pumpEventQueue();
      expect(received, hasLength(1));

      frameSource.emit(capturedFrame(timestampUs: 4));
      await pumpEventQueue();
      expect(extractor.frames, hasLength(2));
      expect(received, hasLength(2));

      await subscription.cancel();
    });

    test('discards an extraction that finishes after stop', () async {
      extractor.gate = Completer<void>();
      final received = <LandmarkFrame>[];
      final subscription = source.frames.listen(received.add);

      await source.start();
      frameSource.emit(capturedFrame(timestampUs: 1));
      await pumpEventQueue();

      await source.stop();
      expect(source.isRunning, isFalse);
      expect(source.overlay.value, isNull);

      extractor.gate!.complete();
      await pumpEventQueue();

      expect(
        received,
        isEmpty,
        reason: 'a stale session must not mutate state',
      );
      await subscription.cancel();
    });

    test('ignores frames that arrive while stopped', () async {
      await source.start();
      await source.stop();

      frameSource.emit(capturedFrame());
      await pumpEventQueue();

      expect(extractor.frames, isEmpty);
    });

    test(
      'subscribes before starting the camera so no first frame is lost',
      () async {
        extractor.outcomes.add(leftHandExtraction());
        frameSource.onStart = () => frameSource.emit(capturedFrame());
        final received = <LandmarkFrame>[];
        final subscription = source.frames.listen(received.add);

        await source.start();
        await pumpEventQueue();

        expect(extractor.frames, hasLength(1));
        expect(received, hasLength(1));

        await subscription.cancel();
      },
    );

    test('propagates an unavailable camera and releases the source', () async {
      frameSource.startError = const SignsToSpeechUnavailable(
        'Camera permission was denied.',
      );

      await expectLater(
        source.start(),
        throwsA(isA<SignsToSpeechUnavailable>()),
      );

      expect(source.isRunning, isFalse);
      expect(
        frameSource.stopCalls,
        1,
        reason: 'a half-open camera is released',
      );
    });

    test('reports the first extraction failure once and keeps going', () async {
      extractor.outcomes.add(StateError('detector exploded'));
      extractor.outcomes.add(leftHandExtraction());
      final errors = <Object>[];
      final received = <LandmarkFrame>[];
      final subscription = source.frames.listen(
        received.add,
        onError: errors.add,
      );

      await source.start();
      frameSource.emit(capturedFrame(timestampUs: 1));
      await pumpEventQueue();
      frameSource.emit(capturedFrame(timestampUs: 2));
      await pumpEventQueue();

      expect(errors, hasLength(1), reason: 'one report per session');
      expect(
        received,
        hasLength(1),
        reason: 'the session survives one bad frame',
      );

      await subscription.cancel();
    });

    test('a stale session result cannot leak into the next session', () async {
      extractor.gate = Completer<void>();
      final received = <LandmarkFrame>[];
      final subscription = source.frames.listen(received.add);

      await source.start();
      frameSource.emit(capturedFrame(timestampUs: 1));
      await pumpEventQueue();

      await source.stop();
      await source.start();

      // The frame from the previous session finishes only now.
      extractor.gate!.complete();
      await pumpEventQueue();
      expect(received, isEmpty);

      // The new session still works and its frames are not blocked by the stale
      // task's gate.
      extractor.outcomes.add(leftHandExtraction());
      frameSource.emit(capturedFrame(timestampUs: 2));
      await pumpEventQueue();
      expect(received, hasLength(1));
      expect(received.single.timestampUs, 2);

      await subscription.cancel();
    });

    test('resolves both slots by handedness before normalising', () async {
      extractor.outcomes.add(
        HandExtraction(
          hands: <HandObservation>[
            // Detector order deliberately reversed.
            handFixtureObservation(side: HandSide.right, translateX: 0.8),
            handFixtureObservation(side: HandSide.left, translateX: 0.2),
          ],
          imageWidth: 640,
          imageHeight: 480,
        ),
      );
      final received = <LandmarkFrame>[];
      final subscription = source.frames.listen(received.add);

      await source.start();
      frameSource.emit(capturedFrame());
      await pumpEventQueue();

      final frame = received.single;
      expect(frame.leftPresent, isTrue);
      expect(frame.rightPresent, isTrue);
      // (0.8 - 0.2) / mean palm (1) — the wrists, not the detection order.
      expect(frame.values[86], closeTo(0.6, 1e-6));
      expect(frame.values[84], 1);
      expect(frame.values[85], 1);

      await subscription.cancel();
    });

    test('clears tracking on start and stop', () async {
      await source.start();
      await source.stop();

      expect(extractor.resetTrackingCalls, 2);
    });

    test(
      'dispose closes the stream and releases the camera and detector',
      () async {
        final subscription = source.frames.listen((_) {});
        var done = false;
        final doneSubscription = source.frames.listen(
          null,
          onDone: () => done = true,
        );

        await source.dispose();
        await pumpEventQueue();

        expect(done, isTrue);
        expect(frameSource.disposeCalls, 1);
        expect(extractor.disposeCalls, 1);

        await subscription.cancel();
        await doneSubscription.cancel();
      },
    );
  });
}
