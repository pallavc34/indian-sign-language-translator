import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sign_language_translator/features/signs_to_speech/contracts.dart';
import 'package:sign_language_translator/features/signs_to_speech/landmarks/contract_one_features.dart';
import 'package:sign_language_translator/features/signs_to_speech/landmarks/hand_observation.dart';

/// A 21-landmark hand in processed-image **pixels**.
///
/// Pixels are the only place where the frame's aspect ratio is not yet baked in,
/// so every case below starts here and is normalised into whichever frame it is
/// pretending to come from. The shape is a plain open hand: any non-degenerate
/// hand would do, because the assertion is about scale, not about a sign.
List<List<double>> _handPixels({double originX = 320, double originY = 300}) {
  // Wrist at the origin of the hand, middle MCP 100 px above it, fingers spread.
  const List<List<double>> shape = <List<double>>[
    <double>[0, 0], // 0 wrist
    <double>[-40, -20], // 1 thumb CMC
    <double>[-70, -40], // 2 thumb MCP
    <double>[-85, -65], // 3 thumb IP
    <double>[-95, -85], // 4 thumb tip
    <double>[-25, -70], // 5 index MCP
    <double>[-30, -110], // 6 index PIP
    <double>[-32, -135], // 7 index DIP
    <double>[-33, -150], // 8 index tip
    <double>[0, -100], // 9 middle MCP (palm anchor)
    <double>[0, -140], // 10 middle PIP
    <double>[0, -165], // 11 middle DIP
    <double>[0, -180], // 12 middle tip
    <double>[25, -95], // 13 ring MCP
    <double>[30, -135], // 14 ring PIP
    <double>[32, -160], // 15 ring DIP
    <double>[33, -175], // 16 ring tip
    <double>[48, -85], // 17 pinky MCP
    <double>[58, -120], // 18 pinky PIP
    <double>[62, -140], // 19 pinky DIP
    <double>[64, -155], // 20 pinky tip
  ];
  return <List<double>>[
    for (final point in shape) <double>[point[0] + originX, point[1] + originY],
  ];
}

/// A hand observation exactly as the camera extractor reports it: `x / width`
/// and `y / height` of the processed frame.
HandObservation _observationFromPixels(
  List<List<double>> pixels, {
  required int imageWidth,
  required int imageHeight,
  HandSide side = HandSide.left,
}) {
  final coordinates = Float32List(handLandmarkCount * 2);
  for (var index = 0; index < handLandmarkCount; index++) {
    coordinates[index * 2] = pixels[index][0] / imageWidth;
    coordinates[index * 2 + 1] = pixels[index][1] / imageHeight;
  }
  return HandObservation(
    side: side,
    coordinates: coordinates,
    score: 0.9,
    imageWidth: imageWidth,
    imageHeight: imageHeight,
  );
}

void main() {
  const builder = ContractOneFeatureBuilder();

  group('Contract 1 isotropy', () {
    test('the same hand gives the same vector on square and 4:3 frames', () {
      final pixels = _handPixels();
      final square = builder.build(
        timestampUs: 0,
        left: _observationFromPixels(pixels, imageWidth: 128, imageHeight: 128),
      );
      final fourThree = builder.build(
        timestampUs: 0,
        left: _observationFromPixels(pixels, imageWidth: 640, imageHeight: 480),
      );
      final wide = builder.build(
        timestampUs: 0,
        left: _observationFromPixels(
          pixels,
          imageWidth: 1280,
          imageHeight: 720,
        ),
      );

      for (final frame in <LandmarkFrame>[fourThree, wide]) {
        expect(frame.leftPresent, isTrue);
        for (var index = 0; index < 42; index++) {
          expect(
            frame.values[index],
            closeTo(square.values[index], 1e-5),
            reason: 'value $index is not isotropic',
          );
        }
      }
    });

    test('the wrist delta is isotropic too', () {
      final leftPixels = _handPixels(originX: 200, originY: 320);
      final rightPixels = _handPixels(originX: 430, originY: 300);
      PoseWindow windowOf(int width, int height) {
        return PoseWindow(<LandmarkFrame>[
          builder.build(
            timestampUs: 0,
            left: _observationFromPixels(
              leftPixels,
              imageWidth: width,
              imageHeight: height,
            ),
            right: _observationFromPixels(
              rightPixels,
              imageWidth: width,
              imageHeight: height,
              side: HandSide.right,
            ),
          ),
        ]);
      }

      final square = windowOf(128, 128).frames.single;
      final wide = windowOf(1280, 720).frames.single;

      expect(wide.values[86], closeTo(square.values[86], 1e-5));
      expect(wide.values[87], closeTo(square.values[87], 1e-5));
    });

    test('per-axis normalisation would have moved the vector', () {
      // Guards the test itself: if the builder simply ignored the image size,
      // the two frames above would only agree for a hand whose palm is exactly
      // axis-aligned. Reproduce the per-axis arithmetic and show the difference
      // this test is meant to catch.
      final pixels = _handPixels();
      final observation = _observationFromPixels(
        pixels,
        imageWidth: 640,
        imageHeight: 480,
      );
      final wristX = observation.x(0);
      final wristY = observation.y(0);
      final palmDx = observation.x(9) - wristX;
      final palmDy = observation.y(9) - wristY;
      final palm = math.sqrt(palmDx * palmDx + palmDy * palmDy);
      // The thumb tip is off the palm axis, so its x survives the per-axis
      // arithmetic with the frame's height/width stretch still in it.
      final perAxisThumbTipX = (observation.x(4) - wristX) / palm;

      final frame = builder.build(timestampUs: 0, left: observation);
      // Landmark 4 is index 4, x sits at offset 4 * 2.
      expect(
        (frame.values[8] - perAxisThumbTipX).abs(),
        greaterThan(1e-3),
        reason: 'a per-axis vector would differ here; the builder must not',
      );
    });

    test('an unknown frame size falls back to the coordinates as given', () {
      final frame = builder.build(
        timestampUs: 0,
        left: HandObservation(
          side: HandSide.left,
          coordinates: Float32List.fromList(<double>[
            for (final pair in _handPixels()) ...<double>[
              pair[0] / 100,
              pair[1] / 100,
            ],
          ]),
          score: 0.9,
          imageWidth: 0,
          imageHeight: 0,
        ),
      );

      // Wrist at the origin, middle MCP one unit away: the palm is 1 and every
      // coordinate is a plain ratio, so no stretch is invented from a size we
      // do not know.
      expect(frame.leftPresent, isTrue);
      expect(frame.values[0], 0);
      expect(frame.values[1], 0);
      expect(frame.values[18], closeTo(0, 1e-6));
      expect(frame.values[19], closeTo(-1, 1e-6));
    });
  });
}
