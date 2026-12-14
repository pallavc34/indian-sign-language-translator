import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sign_language_translator/features/signs_to_speech/landmarks/contract_one_features.dart';
import 'package:sign_language_translator/features/signs_to_speech/landmarks/hand_observation.dart';

import 'hand_fixtures.dart';

void main() {
  const builder = ContractOneFeatureBuilder();
  const int rightOffset = handLandmarkCount * 2;
  const int leftPresentIndex = handLandmarkCount * 4;
  const int rightPresentIndex = leftPresentIndex + 1;
  const int wristDxIndex = leftPresentIndex + 2;
  const int wristDyIndex = leftPresentIndex + 3;

  void expectValuesClose(
    Float32List actual,
    Float32List expected, {
    double tolerance = 1e-5,
    String reason = '',
  }) {
    expect(actual.length, expected.length, reason: reason);
    for (var index = 0; index < expected.length; index++) {
      expect(
        actual[index],
        closeTo(expected[index], tolerance),
        reason: '$reason (values[$index])',
      );
    }
  }

  group('Contract 1 normalisation', () {
    test('puts each present wrist at the origin and keeps the palm at 1', () {
      final frame = builder.build(
        timestampUs: 7,
        left: handFixtureObservation(),
      );

      expect(frame.hasCanonicalShape, isTrue);
      expect(frame.leftPresent, isTrue);
      expect(frame.rightPresent, isFalse);
      expect(frame.timestampUs, 7);
      expect(frame.values[0], closeTo(0, 1e-6));
      expect(frame.values[1], closeTo(0, 1e-6));

      // Landmarks are index-ordered x, y pairs; the palm anchor must survive as
      // its template position because the palm length is exactly 1.
      for (var index = 0; index < handLandmarkCount; index++) {
        expect(
          frame.values[index * 2],
          closeTo(handFixtureTemplate[index][0], 1e-6),
        );
        expect(
          frame.values[index * 2 + 1],
          closeTo(handFixtureTemplate[index][1], 1e-6),
        );
      }
    });

    test('is invariant to the scale of the hand', () {
      final small = builder.build(
        timestampUs: 0,
        left: handFixtureObservation(scale: 0.05),
      );
      final large = builder.build(
        timestampUs: 0,
        left: handFixtureObservation(scale: 6.5),
      );

      expectValuesClose(large.values, small.values);
    });

    test(
      'is invariant to translation, and translation cancels in the delta',
      () {
        final atOrigin = builder.build(
          timestampUs: 0,
          left: handFixtureObservation(),
          right: handFixtureObservation(
            side: HandSide.right,
            translateX: 0.6,
            translateY: 0.2,
          ),
        );
        final far = builder.build(
          timestampUs: 0,
          left: handFixtureObservation(translateX: -12.5, translateY: 4),
          right: handFixtureObservation(
            side: HandSide.right,
            translateX: 0.6 - 12.5,
            translateY: 0.2 + 4,
          ),
        );

        expectValuesClose(far.values, atOrigin.values);
        expect(far.values[wristDxIndex], closeTo(0.6, 1e-6));
        expect(far.values[wristDyIndex], closeTo(0.2, 1e-6));
      },
    );

    test('preserves orientation instead of rotating hands into a frame', () {
      final upright = builder.build(
        timestampUs: 0,
        left: handFixtureObservation(),
      );
      final rotated = builder.build(
        timestampUs: 0,
        left: handFixtureObservation(quarterTurns: 1),
      );

      // Middle MCP is (0, -1) upright. A 90 degree clockwise rotation must put
      // it at (1, 0): a canonicalising extractor would have folded it back.
      expect(upright.values[18], closeTo(0, 1e-6));
      expect(upright.values[19], closeTo(-1, 1e-6));
      expect(rotated.values[18], closeTo(1, 1e-6));
      expect(rotated.values[19], closeTo(0, 1e-6));

      // The wrist stays at the origin under rotation, as it must.
      expect(rotated.values[0], closeTo(0, 1e-6));
      expect(rotated.values[1], closeTo(0, 1e-6));
    });

    test('does not mirror hands; handedness slots carry the pixel layout', () {
      final plain = builder.build(
        timestampUs: 0,
        left: handFixtureObservation(),
      );
      final mirrored = builder.build(
        timestampUs: 0,
        left: handFixtureObservation(mirrorX: true),
      );

      expect(mirrored.values[2], closeTo(0.5, 1e-6));
      expect(plain.values[2], closeTo(-0.5, 1e-6));
    });
  });

  group('Contract 1 wrist delta', () {
    test('divides the inter-wrist vector by the mean palm length', () {
      final frame = builder.build(
        timestampUs: 0,
        left: handFixtureObservation(translateX: 0.2, translateY: 0.5),
        right: handFixtureObservation(
          side: HandSide.right,
          translateX: 0.7,
          translateY: 0.75,
        ),
      );

      // Both palms are 1, so the mean is 1 and the delta is the raw distance.
      expect(frame.values[wristDxIndex], closeTo(0.5, 1e-6));
      expect(frame.values[wristDyIndex], closeTo(0.25, 1e-6));
    });

    test('is scale invariant because the palms grow with the hands', () {
      final frame = builder.build(
        timestampUs: 0,
        left: handFixtureObservation(scale: 2, translateX: 0.4),
        right: handFixtureObservation(
          side: HandSide.right,
          scale: 2,
          translateX: 1.4,
        ),
      );

      // Wrists are 1.0 apart and each palm is 2, so the mean palm is 2 and the
      // normalised delta is 0.5, the same as the unscaled case.
      expect(frame.values[wristDxIndex], closeTo(0.5, 1e-6));
      expect(frame.values[wristDyIndex], closeTo(0, 1e-6));
    });

    test('is zero when only one hand is present', () {
      final frame = builder.build(
        timestampUs: 0,
        right: handFixtureObservation(side: HandSide.right, translateX: 0.4),
      );

      expect(frame.leftPresent, isFalse);
      expect(frame.rightPresent, isTrue);
      expect(frame.values[wristDxIndex], 0);
      expect(frame.values[wristDyIndex], 0);
    });
  });

  group('Contract 1 missing and degenerate policy', () {
    test('a missing hand is zeros with present = 0', () {
      final frame = builder.build(
        timestampUs: 0,
        left: handFixtureObservation(),
      );

      for (
        var index = rightOffset;
        index < rightOffset + handLandmarkCount * 2;
        index++
      ) {
        expect(frame.values[index], 0, reason: 'right slot value $index');
      }
      expect(frame.values[leftPresentIndex], 1);
      expect(frame.values[rightPresentIndex], 0);
    });

    test('a collapsed palm is rejected, not divided by a zero length', () {
      // Wrist and middle MCP in the same place: palm length 0.
      final collapsed = handFixtureCoordinates();
      collapsed[18] = 0;
      collapsed[19] = 0;
      final frame = builder.build(
        timestampUs: 0,
        left: HandObservation(
          side: HandSide.left,
          coordinates: collapsed,
          score: 0.9,
          imageWidth: 640,
          imageHeight: 640,
        ),
        right: handFixtureObservation(side: HandSide.right, translateX: 0.5),
      );

      expect(frame.leftPresent, isFalse);
      expect(frame.rightPresent, isTrue);
      for (var index = 0; index < rightOffset; index++) {
        expect(frame.values[index], 0, reason: 'left slot value $index');
      }
      // A rejected hand does not contribute to the inter-hand delta either.
      expect(frame.values[wristDxIndex], 0);
      expect(frame.values[wristDyIndex], 0);
    });

    test('a tiny but non-zero palm is also rejected', () {
      final frame = builder.build(
        timestampUs: 0,
        left: handFixtureObservation(scale: minimumPalmLength / 10),
      );

      expect(frame.leftPresent, isFalse);
      for (var index = 0; index < rightOffset; index++) {
        expect(frame.values[index], 0);
      }
    });

    test('a non-finite coordinate rejects the whole hand', () {
      final coordinates = handFixtureCoordinates();
      coordinates[10] = double.nan;
      final frame = builder.build(
        timestampUs: 0,
        left: HandObservation(
          side: HandSide.left,
          coordinates: coordinates,
          score: 0.9,
          imageWidth: 640,
          imageHeight: 640,
        ),
      );

      expect(frame.leftPresent, isFalse);
      for (final value in frame.values) {
        expect(value.isFinite, isTrue);
      }
    });

    test('presence masks are exactly 0 or 1', () {
      final frame = builder.build(
        timestampUs: 0,
        left: handFixtureObservation(),
        right: handFixtureObservation(side: HandSide.right, translateX: 0.5),
      );

      expect(frame.values[leftPresentIndex], 1.0);
      expect(frame.values[rightPresentIndex], 1.0);
      expect(frame.leftPresent, isTrue);
      expect(frame.rightPresent, isTrue);
    });

    test('stamps the versioned extractor id', () {
      final frame = builder.build(timestampUs: 0);

      expect(frame.extractorVersion, contractOneExtractorVersion);
      expect(
        builder.build(timestampUs: 0).extractorVersion,
        contractOneExtractorVersion,
      );
    });
  });

  group('Contract 1 determinism', () {
    test('the same observations produce byte-identical vectors', () {
      final left = handFixtureObservation(translateX: 0.1, scale: 1.25);
      final right = handFixtureObservation(
        side: HandSide.right,
        translateX: 0.9,
        quarterTurns: 2,
      );

      final first = builder.build(timestampUs: 42, left: left, right: right);
      final second = builder.build(timestampUs: 42, left: left, right: right);

      expectValuesClose(second.values, first.values, tolerance: 0);
    });
  });
}
