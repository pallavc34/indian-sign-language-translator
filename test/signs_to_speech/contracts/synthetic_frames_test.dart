import 'package:flutter_test/flutter_test.dart';
import 'package:sign_language_translator/features/signs_to_speech/contracts.dart';

import '../support/support.dart';

void main() {
  group('canonical sample', () {
    test('pins the documented left hand layout', () {
      final values = canonicalSyntheticValues();

      expect(values, hasLength(LandmarkFrame.valueCount));
      // Wrist at the origin, middle-MCP one palm length up.
      expect(values[0], 0.0);
      expect(values[1], 0.0);
      expect(values[9 * 2], 0.0);
      expect(values[9 * 2 + 1], -1.0);
      // Thumb tip and little-finger tip from the template.
      expect(values[4 * 2], -1.0);
      expect(values[4 * 2 + 1], -0.875);
      expect(values[20 * 2], 0.5);
      expect(values[20 * 2 + 1], -1.25);
    });

    test('pins the mirrored right hand, masks, and wrist delta', () {
      final values = canonicalSyntheticValues();
      const offset = syntheticRightHandOffset;

      expect(values[offset], 0.0);
      expect(values[offset + 1], 0.0);
      expect(values[offset + 9 * 2], 0.0);
      expect(values[offset + 9 * 2 + 1], -1.0);
      expect(values[offset + 20 * 2], -0.5);
      expect(values[offset + 20 * 2 + 1], -1.25);

      expect(values[syntheticLeftPresentIndex], 1.0);
      expect(values[syntheticRightPresentIndex], 1.0);
      expect(values[syntheticWristDxIndex], canonicalWristDx);
      expect(values[syntheticWristDyIndex], canonicalWristDy);
    });

    test('is exact in float32 and finite', () {
      final values = canonicalSyntheticValues();

      expect(values.every((value) => value.isFinite), isTrue);
      // Every coordinate is a multiple of 1/16, so float32 conversion cannot
      // round and host/device parity is byte-identical.
      for (final value in values) {
        expect(value * 16, (value * 16).roundToDouble(), reason: '$value');
      }
    });

    test('is deterministic across calls', () {
      expect(
        canonicalSyntheticValues(),
        orderedEquals(canonicalSyntheticValues()),
      );
    });

    test('builds the canonical frame', () {
      final frame = canonicalSyntheticFrame();

      expect(frame.hasCanonicalShape, isTrue);
      expect(frame.leftPresent, isTrue);
      expect(frame.rightPresent, isTrue);
      expect(frame.timestampUs, 0);
      expect(frame.extractorVersion, canonicalExtractorVersion);
    });
  });

  group('presence variants', () {
    test('left-only zeroes the right block and the wrist delta', () {
      final values = syntheticLandmarkValues(
        rightPresent: false,
        wristDx: 0.75,
        wristDy: 0.75,
      );

      for (var i = syntheticRightHandOffset; i < 84; i++) {
        expect(values[i], 0.0, reason: 'value $i');
      }
      expect(values[syntheticLeftPresentIndex], 1.0);
      expect(values[syntheticRightPresentIndex], 0.0);
      expect(values[syntheticWristDxIndex], 0.0);
      expect(values[syntheticWristDyIndex], 0.0);
    });

    test('right-only zeroes the left block', () {
      final values = syntheticLandmarkValues(leftPresent: false);

      for (var i = 0; i < syntheticRightHandOffset; i++) {
        expect(values[i], 0.0, reason: 'value $i');
      }
      expect(values[syntheticLeftPresentIndex], 0.0);
      expect(values[syntheticRightPresentIndex], 1.0);
    });

    test('no hands yields an all-zero vector', () {
      final values = syntheticLandmarkValues(
        leftPresent: false,
        rightPresent: false,
      );

      expect(values, everyElement(0.0));
      expect(values, hasLength(LandmarkFrame.valueCount));
    });
  });

  test('mirrorRight false keeps both hands in the same x direction', () {
    final mirrored = syntheticLandmarkValues();
    final unmirrored = syntheticLandmarkValues(mirrorRight: false);

    expect(unmirrored[syntheticRightHandOffset + 20 * 2], mirrored[20 * 2]);
    expect(mirrored[syntheticRightHandOffset + 20 * 2], -mirrored[20 * 2]);
  });

  test('sequence timestamps step at the 15 fps floor', () {
    final frames = syntheticLandmarkSequence(count: 3);

    expect(frames, hasLength(3));
    expect(frames.map((frame) => frame.timestampUs), <int>[0, 66667, 133334]);
    expect(
      frames.every(
        (frame) => frame.extractorVersion == canonicalExtractorVersion,
      ),
      isTrue,
    );
  });

  test('sequence supports an empty result and a custom timestamp origin', () {
    expect(syntheticLandmarkSequence(count: 0), isEmpty);

    final frames = syntheticLandmarkSequence(
      count: 2,
      startTimestampUs: 1000,
      stepUs: 250000,
    );
    expect(frames.first.timestampUs, 1000);
    expect(frames.last.timestampUs, 251000);
  });
}
