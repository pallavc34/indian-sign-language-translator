import 'dart:math' as math;
import 'dart:typed_data';

import 'package:sign_language_translator/features/signs_to_speech/landmarks/hand_observation.dart';

/// A 21-point hand with palm length exactly 1.
///
/// The wrist is `(0, 0)` and the middle MCP is `(0, -1)`, so after Contract 1
/// normalisation every coordinate below should reappear unchanged. Values are
/// copied from the repository's canonical synthetic fixture shape so a failure
/// here and a failure in a parity fixture point at the same definition.
const List<List<double>> handFixtureTemplate = <List<double>>[
  <double>[0.0, 0.0], // 0 wrist
  <double>[-0.5, -0.25], // 1 thumb CMC
  <double>[-0.75, -0.5], // 2 thumb MCP
  <double>[-0.875, -0.75], // 3 thumb IP
  <double>[-1.0, -0.875], // 4 thumb tip
  <double>[-0.25, -0.75], // 5 index MCP
  <double>[-0.25, -1.125], // 6 index PIP
  <double>[-0.25, -1.375], // 7 index DIP
  <double>[-0.25, -1.5], // 8 index tip
  <double>[0.0, -1.0], // 9 middle MCP (palm length anchor)
  <double>[0.0, -1.375], // 10 middle PIP
  <double>[0.0, -1.625], // 11 middle DIP
  <double>[0.0, -1.75], // 12 middle tip
  <double>[0.25, -0.9375], // 13 ring MCP
  <double>[0.25, -1.3125], // 14 ring PIP
  <double>[0.25, -1.5625], // 15 ring DIP
  <double>[0.25, -1.6875], // 16 ring tip
  <double>[0.5, -0.8125], // 17 pinky MCP
  <double>[0.5, -1.0], // 18 pinky PIP
  <double>[0.5, -1.1875], // 19 pinky DIP
  <double>[0.5, -1.25], // 20 pinky tip
];

/// Builds coordinates for [handFixtureTemplate] transformed in the same order a
/// capture would see them: scale, mirror, rotate, then translate.
///
/// [quarterTurns] rotates clockwise around the wrist, which is what a camera
/// rotation correction does to a hand. Rotation is applied after mirroring so a
/// test can tell the two apart.
Float32List handFixtureCoordinates({
  double scale = 1,
  double translateX = 0,
  double translateY = 0,
  bool mirrorX = false,
  int quarterTurns = 0,
}) {
  final turns = quarterTurns % 4;
  final coordinates = Float32List(handLandmarkCount * 2);
  for (var index = 0; index < handLandmarkCount; index++) {
    var x = handFixtureTemplate[index][0] * scale;
    final y0 = handFixtureTemplate[index][1] * scale;
    if (mirrorX) x = -x;
    var y = y0;
    for (var turn = 0; turn < turns; turn++) {
      final rotatedX = -y;
      y = x;
      x = rotatedX;
    }
    coordinates[index * 2] = x + translateX;
    coordinates[index * 2 + 1] = y + translateY;
  }
  return coordinates;
}

/// Builds a hand observation around [handFixtureCoordinates].
///
/// The coordinates are template units, not `x / width, y / height`, so the
/// declared image is square by default. A square hull is the honest declaration
/// here: symmetric units are what per-axis and isotropic normalisation have in
/// common, and a non-square hull of template-unit coordinates would claim a
/// stretch the caller never applied. `contract_isotropy_test.dart` covers the
/// per-axis-normalised case with real pixel geometry.
HandObservation handFixtureObservation({
  HandSide side = HandSide.left,
  double scale = 1,
  double translateX = 0,
  double translateY = 0,
  bool mirrorX = false,
  int quarterTurns = 0,
  double score = 0.9,
  int imageWidth = 640,
  int imageHeight = 640,
}) {
  return HandObservation(
    side: side,
    coordinates: handFixtureCoordinates(
      scale: scale,
      translateX: translateX,
      translateY: translateY,
      mirrorX: mirrorX,
      quarterTurns: quarterTurns,
    ),
    score: score,
    imageWidth: imageWidth,
    imageHeight: imageHeight,
  );
}

/// Palm length encoded in [handFixtureTemplate]: wrist to middle MCP.
const double handFixturePalmLength = 1.0;

/// Euclidean distance between landmark [from] and [to] in [hand].
double landmarkDistance(HandObservation hand, int from, int to) {
  final dx = hand.x(to) - hand.x(from);
  final dy = hand.y(to) - hand.y(from);
  return math.sqrt(dx * dx + dy * dy);
}
