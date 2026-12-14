import 'dart:typed_data';

import 'package:sign_language_translator/features/signs_to_speech/contracts.dart';

/// Landmarks per hand in a Contract 1 vector.
const int syntheticLandmarkCount = 21;

/// Index where the right hand's flattened XY pairs start.
const int syntheticRightHandOffset = syntheticLandmarkCount * 2;

const int syntheticLeftPresentIndex = 84;
const int syntheticRightPresentIndex = 85;
const int syntheticWristDxIndex = 86;
const int syntheticWristDyIndex = 87;

/// Wrist separation carried by the canonical sample. It is an image-space
/// value, as Contract 1 specifies; per-hand normalisation puts both wrists at
/// the origin, so only this delta records where the hands were relative to each
/// other.
const double canonicalWristDx = 0.5;
const double canonicalWristDy = 0.25;

/// Extractor version stamped on synthetic frames so replay output is never
/// mistaken for a real extractor build.
const String canonicalExtractorVersion = 'synthetic-v1';

/// Canonical v1 hand template: 21 `(x, y)` pairs, wrist first.
///
/// Every value is a multiple of `1/16`, so all of them are exact in binary
/// floating point and a [Float32List] conversion never rounds. That makes the
/// vector byte-identical on host and device, which is what a parity fixture
/// needs.
const List<double> _leftHandTemplate = <double>[
  // 0 wrist
  0.0, 0.0,
  // 1..4 thumb chain
  -0.5, -0.25,
  -0.75, -0.5,
  -0.875, -0.75,
  -1.0, -0.875,
  // 5..8 index finger
  -0.25, -0.75,
  -0.25, -1.125,
  -0.25, -1.375,
  -0.25, -1.5,
  // 9..12 middle finger; 9 is the middle-MCP used as palm length
  0.0, -1.0,
  0.0, -1.375,
  0.0, -1.625,
  0.0, -1.75,
  // 13..16 ring finger
  0.25, -0.9375,
  0.25, -1.3125,
  0.25, -1.5625,
  0.25, -1.6875,
  // 17..20 little finger
  0.5, -0.8125,
  0.5, -1.0,
  0.5, -1.1875,
  0.5, -1.25,
];

/// Builds an 88-float Contract 1 vector from the canonical template.
///
/// Presence flags are written as 0/1 and the wrist delta as `(0, 0)` whenever
/// either hand is missing, matching the missing-hand policy. Passing
/// [mirrorRight] false makes both hands share the same x coordinates; it exists
/// so handedness bugs can be reproduced on purpose.
///
/// The canonical sample is the default call:
/// * both hands present, right hand mirrored in x;
/// * left wrist `(0, 0)`, left middle-MCP `(0, -1)`, so palm length is 1;
/// * right wrist `(0, 0)`, right middle-MCP `(0, -1)`;
/// * `values[84] == 1`, `values[85] == 1`;
/// * `values[86] == 0.5`, `values[87] == 0.25`;
/// * every other value comes from [_leftHandTemplate].
///
/// Parity and feature-order tests should start from [canonicalSyntheticValues]
/// rather than rebuilding this layout.
Float32List syntheticLandmarkValues({
  bool leftPresent = true,
  bool rightPresent = true,
  bool mirrorRight = true,
  double wristDx = canonicalWristDx,
  double wristDy = canonicalWristDy,
}) {
  final values = Float32List(LandmarkFrame.valueCount);

  if (leftPresent) {
    for (var i = 0; i < _leftHandTemplate.length; i++) {
      values[i] = _leftHandTemplate[i];
    }
  }

  if (rightPresent) {
    for (var landmark = 0; landmark < syntheticLandmarkCount; landmark++) {
      final templateIndex = landmark * 2;
      final x = _leftHandTemplate[templateIndex];
      final y = _leftHandTemplate[templateIndex + 1];
      values[syntheticRightHandOffset + templateIndex] = mirrorRight ? -x : x;
      values[syntheticRightHandOffset + templateIndex + 1] = y;
    }
  }

  values[syntheticLeftPresentIndex] = leftPresent ? 1 : 0;
  values[syntheticRightPresentIndex] = rightPresent ? 1 : 0;

  final bothPresent = leftPresent && rightPresent;
  values[syntheticWristDxIndex] = bothPresent ? wristDx : 0;
  values[syntheticWristDyIndex] = bothPresent ? wristDy : 0;

  return values;
}

/// Builds a [LandmarkFrame] around [syntheticLandmarkValues].
LandmarkFrame syntheticLandmarkFrame({
  bool leftPresent = true,
  bool rightPresent = true,
  bool mirrorRight = true,
  double wristDx = canonicalWristDx,
  double wristDy = canonicalWristDy,
  int timestampUs = 0,
  String extractorVersion = canonicalExtractorVersion,
}) {
  return LandmarkFrame(
    values: syntheticLandmarkValues(
      leftPresent: leftPresent,
      rightPresent: rightPresent,
      mirrorRight: mirrorRight,
      wristDx: wristDx,
      wristDy: wristDy,
    ),
    leftPresent: leftPresent,
    rightPresent: rightPresent,
    timestampUs: timestampUs,
    extractorVersion: extractorVersion,
  );
}

/// The canonical sample, pinned so parity tests have one source of truth.
Float32List canonicalSyntheticValues() => syntheticLandmarkValues();

/// The canonical sample as a frame.
LandmarkFrame canonicalSyntheticFrame() => syntheticLandmarkFrame();

/// A frame sequence with evenly spaced timestamps.
///
/// The default step is 66,667 µs (15 fps), the floor the plan requires, so
/// dwell and segmentation tests can build realistic windows without a clock.
List<LandmarkFrame> syntheticLandmarkSequence({
  required int count,
  int startTimestampUs = 0,
  int stepUs = 66667,
  bool leftPresent = true,
  bool rightPresent = true,
  String extractorVersion = canonicalExtractorVersion,
}) {
  assert(count >= 0, 'count must not be negative');
  return List<LandmarkFrame>.generate(count, (index) {
    return syntheticLandmarkFrame(
      leftPresent: leftPresent,
      rightPresent: rightPresent,
      timestampUs: startTimestampUs + index * stepUs,
      extractorVersion: extractorVersion,
    );
  });
}
