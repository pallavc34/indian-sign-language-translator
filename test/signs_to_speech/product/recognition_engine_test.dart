import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sign_language_translator/features/signs_to_speech/contracts.dart';
import 'package:sign_language_translator/features/signs_to_speech/data/product_events.dart';
import 'package:sign_language_translator/features/signs_to_speech/recognizer/recognition_engine.dart';

import '../support/support.dart';

final class _Harness {
  _Harness({List<RecognitionResult> results = const <RecognitionResult>[]})
    : source = FakeLandmarkSource(),
      recognizer = FakeRecognizer(results: results) {
    engine = RecognitionEngine(source: source, recognizer: recognizer);
    subscription = engine.events.listen(events.add);
  }

  final FakeLandmarkSource source;
  final FakeRecognizer recognizer;
  late final RecognitionEngine engine;
  late final StreamSubscription<RecognitionEvent> subscription;
  final List<RecognitionEvent> events = <RecognitionEvent>[];

  List<AcceptedRecognition> get accepted =>
      events.whereType<AcceptedRecognition>().toList();

  Future<void> start() async {
    await engine.start();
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

  Future<void> emitFrame(LandmarkFrame frame) async {
    source.emit(frame);
    await pumpEventQueue();
  }

  Future<void> dispose() async {
    await subscription.cancel();
    await engine.dispose();
  }
}

void main() {
  test('an accepted label commits only after the 300 ms dwell', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    await harness.start();

    await harness.emit(0);
    await harness.emit(100000);
    await harness.emit(200000);
    expect(harness.accepted, isEmpty);

    await harness.emit(300000);
    expect(harness.accepted, hasLength(1));
    expect(harness.accepted.single.label, 'A');
    expect(harness.accepted.single.confidence, 0.9);
    expect(harness.accepted.single.modelVersion, 'fake-v1');
  });

  test('holding one label does not append it twice', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    await harness.start();

    for (var frame = 0; frame <= 10; frame++) {
      await harness.emit(frame * 100000);
    }

    expect(harness.accepted, hasLength(1));
  });

  test('rejected classifications are visible and never commit', () async {
    final harness = _Harness(
      results: const <RecognitionResult>[
        RecognitionResult('L', 0.2, false, 'fake-v1'),
        RecognitionResult('L', 0.2, false, 'fake-v1'),
      ],
    );
    addTearDown(harness.dispose);
    await harness.start();

    await harness.emit(0);
    await harness.emit(100000);

    expect(harness.accepted, isEmpty);
    final rejections = harness.events.whereType<RejectedRecognition>().toList();
    expect(rejections, hasLength(2));
    expect(rejections.first.label, 'L');
    expect(rejections.first.reason, RejectedReason.lowConfidence);
  });

  test('a latched label can commit again after release', () async {
    const acceptedL = RecognitionResult('L', 0.95, true, 'fake-v1');
    const rejectedL = RecognitionResult('L', 0.1, false, 'fake-v1');
    final harness = _Harness(
      results: <RecognitionResult>[
        acceptedL,
        acceptedL,
        acceptedL,
        acceptedL, // commit at 300 ms
        acceptedL,
        acceptedL, // held: no second commit
        rejectedL,
        rejectedL, // release interval completes
        acceptedL,
        acceptedL, // second commit at 1.3 s
      ],
    );
    addTearDown(harness.dispose);
    await harness.start();

    for (final timestampUs in <int>[
      0,
      100000,
      200000,
      300000,
      400000,
      500000,
      600000,
      900000,
      1000000,
      1300000,
    ]) {
      await harness.emit(timestampUs);
    }

    expect(harness.accepted.map((event) => event.label), <String>['L', 'L']);
  });

  test(
    'a malformed frame is rejected without invoking the classifier',
    () async {
      final harness = _Harness();
      addTearDown(harness.dispose);
      await harness.start();

      await harness.emitFrame(
        LandmarkFrame(
          values: Float32List(10),
          leftPresent: true,
          rightPresent: false,
          timestampUs: 0,
          extractorVersion: 'test',
        ),
      );

      expect(harness.accepted, isEmpty);
      expect(harness.recognizer.classifyCalls, 0);
      final rejection = harness.events.whereType<RejectedRecognition>().single;
      expect(rejection.reason, RejectedReason.malformedFrame);
    },
  );

  test('hand absence skips classification and reports once', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    await harness.start();

    await harness.emit(0, handPresent: false);
    await harness.emit(100000, handPresent: false);
    await harness.emit(200000, handPresent: false);

    expect(harness.recognizer.classifyCalls, 0);
    final rejections = harness.events.whereType<RejectedRecognition>().toList();
    expect(rejections, hasLength(1));
    expect(rejections.single.reason, RejectedReason.noHand);
  });

  test('a pause after a commit raises a boundary suggestion', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    await harness.start();

    await harness.emit(0);
    await harness.emit(100000);
    await harness.emit(200000);
    await harness.emit(300000);
    expect(harness.accepted, hasLength(1));

    await harness.emit(400000, handPresent: false);
    await harness.emit(1100000, handPresent: false);

    expect(harness.events.whereType<BoundaryEvent>(), hasLength(1));
  });

  test('a model load failure becomes an unavailable state', () async {
    final harness = _Harness();
    harness.recognizer.loadError = const SignsToSpeechUnavailable(
      'model asset missing',
    );
    addTearDown(harness.dispose);

    await harness.start();

    expect(
      harness.engine.status.value.state,
      RecognitionEngineState.unavailable,
    );
    expect(
      harness.engine.status.value.message,
      contains('model asset missing'),
    );
    expect(harness.source.startCalls, 0);
    final errors = harness.events.whereType<RecognitionError>().toList();
    expect(errors, hasLength(1));
    expect(errors.single.fatal, isTrue);
  });

  test('a camera start failure becomes an unavailable state', () async {
    final harness = _Harness();
    harness.source.startError = const SignsToSpeechUnavailable(
      'Camera permission denied',
    );
    addTearDown(harness.dispose);

    await harness.start();

    expect(
      harness.engine.status.value.state,
      RecognitionEngineState.unavailable,
    );
    expect(
      harness.engine.status.value.message,
      contains('Camera permission denied'),
    );
    expect(harness.source.isStarted, isFalse);
    expect(harness.events.whereType<RecognitionError>(), hasLength(1));
  });

  test('a camera stream error becomes an unavailable state', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    await harness.start();

    harness.source.emitError(const SignsToSpeechUnavailable('stream died'));
    await pumpEventQueue();

    expect(
      harness.engine.status.value.state,
      RecognitionEngineState.unavailable,
    );
    expect(harness.engine.status.value.message, contains('stream died'));
    expect(harness.events.whereType<RecognitionError>(), hasLength(1));
  });

  test('stop releases capture and ignores later frames', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    await harness.start();

    for (var frame = 0; frame <= 3; frame++) {
      await harness.emit(frame * 100000);
    }
    expect(harness.accepted, hasLength(1));
    final eventCount = harness.events.length;

    await harness.engine.stop();
    expect(harness.engine.status.value.state, RecognitionEngineState.stopped);
    expect(harness.source.stopCalls, 1);

    await harness.emit(1000000);
    expect(harness.events, hasLength(eventCount));
  });

  test('the classifier never sees an empty window', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    await harness.start();

    await harness.emit(0, handPresent: false);

    expect(harness.recognizer.windows, isEmpty);
  });
}
