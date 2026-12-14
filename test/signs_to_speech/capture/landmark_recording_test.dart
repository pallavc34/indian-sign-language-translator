import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sign_language_translator/features/signs_to_speech/contracts.dart';
import 'package:sign_language_translator/features/signs_to_speech/landmarks/landmark_recorder.dart';
import 'package:sign_language_translator/features/signs_to_speech/landmarks/landmark_recording.dart';
import 'package:sign_language_translator/features/signs_to_speech/landmarks/recorded_landmark_source.dart';

import '../support/support.dart';

void main() {
  List<LandmarkFrame> fixtureFrames({int count = 3}) {
    return syntheticLandmarkSequence(count: count);
  }

  void expectFramesClose(
    List<LandmarkFrame> actual,
    List<LandmarkFrame> expected,
  ) {
    expect(actual.length, expected.length);
    for (var index = 0; index < expected.length; index++) {
      final a = actual[index];
      final b = expected[index];
      expect(a.timestampUs, b.timestampUs);
      expect(a.leftPresent, b.leftPresent);
      expect(a.rightPresent, b.rightPresent);
      expect(a.extractorVersion, b.extractorVersion);
      expect(a.values.length, b.values.length);
      for (var value = 0; value < b.values.length; value++) {
        expect(
          a.values[value],
          closeTo(b.values[value], 1e-5),
          reason: 'frame $index value $value',
        );
      }
    }
  }

  group('LandmarkRecording wire format', () {
    test('round-trips frames within the replay tolerance', () {
      final frames = fixtureFrames();
      final recording = LandmarkRecording(frames: frames);

      final restored = LandmarkRecording.fromJson(recording.toJson());

      expect(restored.schemaVersion, LandmarkFrame.schemaVersion);
      expect(restored.extractorVersion, canonicalExtractorVersion);
      expectFramesClose(restored.frames, frames);
    });

    test('carries no pixels, frames, or user text', () {
      final recording = LandmarkRecording(frames: fixtureFrames(count: 1));
      final decoded = jsonDecode(recording.toJson()) as Map<String, Object?>;

      expect(decoded.keys.toSet(), <String>{
        'format',
        'formatVersion',
        'schemaVersion',
        'extractorVersion',
        'frames',
      });
      final frame =
          (decoded['frames'] as List<Object?>).single as Map<String, Object?>;
      expect(frame.keys.toSet(), <String>{
        'timestampUs',
        'leftPresent',
        'rightPresent',
        'values',
      });
    });

    test('rejects a value list of the wrong length', () {
      const json =
          '{"format":"signs-to-speech-landmarks","formatVersion":1,'
          '"schemaVersion":1,"extractorVersion":"x","frames":['
          '{"timestampUs":0,"leftPresent":true,"rightPresent":false,'
          '"values":[0.0]}]}';

      expect(() => LandmarkRecording.fromJson(json), throwsFormatException);
    });

    test('rejects non-finite values instead of replaying them', () {
      // 1e999 parses to infinity, which is how a corrupt fixture would arrive.
      const json =
          '{"format":"signs-to-speech-landmarks","formatVersion":1,'
          '"schemaVersion":1,"extractorVersion":"x","frames":['
          '{"timestampUs":0,"leftPresent":true,"rightPresent":false,'
          '"values":[1e999]}]}';

      expect(() => LandmarkRecording.fromJson(json), throwsFormatException);
    });

    test('rejects an unknown envelope or schema version', () {
      final recording = LandmarkRecording(frames: fixtureFrames(count: 1));
      final decoded = jsonDecode(recording.toJson()) as Map<String, Object?>;

      final wrongFormat = Map<String, Object?>.of(decoded)
        ..['format'] = 'something-else';
      expect(
        () => LandmarkRecording.fromJson(jsonEncode(wrongFormat)),
        throwsFormatException,
      );

      final wrongSchema = Map<String, Object?>.of(decoded)
        ..['schemaVersion'] = LandmarkFrame.schemaVersion + 1;
      expect(
        () => LandmarkRecording.fromJson(jsonEncode(wrongSchema)),
        throwsFormatException,
      );
    });

    test('refuses to build a recording from mixed extractor builds', () {
      expect(
        () => LandmarkRecording(
          frames: <LandmarkFrame>[
            syntheticLandmarkFrame(),
            syntheticLandmarkFrame(extractorVersion: 'other-v2'),
          ],
        ),
        throwsArgumentError,
      );
    });
  });

  group('LandmarkRecorder', () {
    test('ignores frames until started and stops returning a copy', () {
      final recorder = LandmarkRecorder();
      recorder.add(syntheticLandmarkFrame());
      expect(recorder.frameCount, 0);

      recorder.start();
      final frames = fixtureFrames();
      frames.forEach(recorder.add);
      final recording = recorder.stop();

      expect(recording, isNotNull);
      expect(recording!.length, frames.length);
      expectFramesClose(recording.frames, frames);
      expect(recorder.isRecording, isFalse);

      // Additions after stop are ignored rather than silently extending a
      // recording a caller already read.
      recorder.add(syntheticLandmarkFrame(timestampUs: 999));
      expect(recorder.frameCount, frames.length);
    });

    test('bounds the buffer and counts what it dropped', () {
      final recorder = LandmarkRecorder(maxFrames: 2)..start();

      fixtureFrames().forEach(recorder.add);

      expect(recorder.frameCount, 2);
      expect(recorder.droppedFrames, 1);
      expect(recorder.isFull, isTrue);
      expect(recorder.stop()!.length, 2);
    });

    test('stop before start returns null', () {
      expect(LandmarkRecorder().stop(), isNull);
    });
  });

  group('RecordedLandmarkSource', () {
    test(
      'replays frames unchanged through the LandmarkSource contract',
      () async {
        final frames = fixtureFrames();
        final source = RecordedLandmarkSource(
          LandmarkRecording(frames: frames),
        );
        final received = <LandmarkFrame>[];
        final subscription = source.frames.listen(received.add);

        await source.start();
        await pumpEventQueue();

        expect(received, hasLength(frames.length));
        for (var index = 0; index < frames.length; index++) {
          expect(identical(received[index], frames[index]), isTrue);
        }

        await source.stop();
        await subscription.cancel();
        await source.dispose();
      },
    );

    test('replays again after a stop', () async {
      final frames = fixtureFrames(count: 2);
      final source = RecordedLandmarkSource(LandmarkRecording(frames: frames));
      final received = <LandmarkFrame>[];
      final subscription = source.frames.listen(received.add);

      await source.start();
      await source.stop();
      await source.start();
      await pumpEventQueue();

      expect(received, hasLength(4));
      expect(received[0].timestampUs, frames[0].timestampUs);
      expect(received[2].timestampUs, frames[0].timestampUs);

      await subscription.cancel();
      await source.dispose();
    });

    test('is deterministic: two replays yield the same vectors', () async {
      final recording = LandmarkRecording(frames: fixtureFrames());

      Future<List<LandmarkFrame>> replayOnce() async {
        final source = RecordedLandmarkSource(recording);
        final received = <LandmarkFrame>[];
        final subscription = source.frames.listen(received.add);
        await source.start();
        await pumpEventQueue();
        await source.stop();
        await subscription.cancel();
        await source.dispose();
        return received;
      }

      final first = await replayOnce();
      final second = await replayOnce();

      expectFramesClose(second, first);
    });

    test('reports an empty recording as no frames, not an error', () async {
      final source = RecordedLandmarkSource(
        LandmarkRecording(frames: const <LandmarkFrame>[]),
      );
      final received = <LandmarkFrame>[];
      Object? error;
      final subscription = source.frames.listen(
        received.add,
        onError: (Object e) => error = e,
      );

      await source.start();
      await pumpEventQueue();

      expect(received, isEmpty);
      expect(error, isNull);

      await subscription.cancel();
      await source.dispose();
    });
  });
}
