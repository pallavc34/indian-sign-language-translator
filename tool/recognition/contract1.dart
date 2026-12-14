// Contract 1 feature construction in Dart.
//
// This is the live-app counterpart of tool/recognition/contract1.py. The two
// must produce the same 88 values for the same hands; a training set built with
// one and an app running the other is not a model, it is a coincidence.
// tool/recognition/contract1_vectors.json pins that agreement with synthetic
// landmarks, so the parity check needs neither the private corpus nor a camera.
//
// Contract 1 (docs/phaseplan/signs-to-speech.md, section 3):
//   [left_xy(21x2), right_xy(21x2), left_present, right_present, wrist_dx,
//    wrist_dy]
// Each present hand is translated to its wrist and divided by its own palm
// length; orientation is preserved; wrist_dx/dy are measured before that
// translation because both wrists end up at the origin.

import 'dart:math' as math;
import 'dart:typed_data';

/// Landmarks per hand.
const int contract1LandmarkCount = 21;

/// Values in a Contract 1 vector.
const int contract1ValueCount = 88;

const int leftSlotOffset = 0;
const int rightSlotOffset = contract1LandmarkCount * 2;
const int leftPresentIndex = 84;
const int rightPresentIndex = 85;
const int wristDxIndex = 86;
const int wristDyIndex = 87;

/// A palm shorter than this is degenerate and rejected.
const double minPalmLength = 1e-5;

const int wristIndex = 0;
const int middleMcpIndex = 9;

const String leftHandLabel = 'left';
const String rightHandLabel = 'right';

/// One detected hand, upright and unmirrored, with 21 `x, y` pairs.
final class HandSample {
  const HandSample({
    required this.handedness,
    required this.score,
    required this.xy,
  }) : assert(xy.length == contract1LandmarkCount * 2);

  /// `left` or `right`, as the detector labelled it.
  final String handedness;

  /// Detector handedness score, used only to break a duplicate-label tie.
  final double score;

  /// Flattened landmark XY in image space, wrist first.
  final List<double> xy;
}

/// The feature vector plus the bookkeeping a caller needs for diagnostics.
final class Contract1Sample {
  const Contract1Sample({
    required this.values,
    required this.leftPresent,
    required this.rightPresent,
    required this.rejectedHands,
    required this.reassignedHands,
    required this.duplicateHands,
  });

  final Float32List values;
  final bool leftPresent;
  final bool rightPresent;

  /// Hands dropped because their palm length was degenerate.
  final int rejectedHands;

  /// Detections moved into an unclaimed slot because the detector gave both
  /// hands the same handedness label. See [buildContract1].
  final int reassignedHands;

  /// Detections dropped because both slots were already filled.
  final int duplicateHands;
}

double _palmLength(List<double> xy) {
  final dx = xy[middleMcpIndex * 2] - xy[wristIndex * 2];
  final dy = xy[middleMcpIndex * 2 + 1] - xy[wristIndex * 2 + 1];
  return math.sqrt(dx * dx + dy * dy);
}

Contract1Sample buildContract1(List<HandSample> hands) {
  final values = Float32List(contract1ValueCount);
  HandSample? left;
  HandSample? right;
  final leftovers = <HandSample>[];

  for (final hand in hands) {
    final String? label = hand.handedness == leftHandLabel
        ? leftHandLabel
        : hand.handedness == rightHandLabel
        ? rightHandLabel
        : null;
    if (label == null) {
      leftovers.add(hand);
      continue;
    }
    final current = label == leftHandLabel ? left : right;
    if (current == null) {
      if (label == leftHandLabel) {
        left = hand;
      } else {
        right = hand;
      }
    } else if (hand.score > current.score) {
      leftovers.add(current);
      if (label == leftHandLabel) {
        left = hand;
      } else {
        right = hand;
      }
    } else {
      leftovers.add(hand);
    }
  }

  // MediaPipe labels both hands with the same side on overlapping hands (all
  // of the corpus `P` frames, most of `M` and `S`). One hand always wins its
  // claimed slot; a leftover detection fills the unclaimed slot instead of
  // being discarded, otherwise a two-handed sign loses one hand entirely.
  var reassigned = 0;
  leftovers.sort((a, b) => b.score.compareTo(a.score));
  var leftoverIndex = 0;
  while (leftoverIndex < leftovers.length && (left == null || right == null)) {
    final hand = leftovers[leftoverIndex++];
    if (left == null) {
      left = hand;
    } else {
      right = hand;
    }
    reassigned++;
  }
  final duplicates = leftovers.length - leftoverIndex;

  var rejected = 0;
  final palms = <String, double>{};
  final slots = <String, int>{};
  for (final entry in <(String, HandSample?)>[
    (leftHandLabel, left),
    (rightHandLabel, right),
  ]) {
    final hand = entry.$2;
    if (hand == null) {
      continue;
    }
    final palm = _palmLength(hand.xy);
    if (!palm.isFinite || palm < minPalmLength) {
      rejected++;
      continue;
    }
    palms[entry.$1] = palm;
    final slot = entry.$1 == leftHandLabel ? leftSlotOffset : rightSlotOffset;
    slots[entry.$1] = slot;
    final wristX = hand.xy[wristIndex * 2];
    final wristY = hand.xy[wristIndex * 2 + 1];
    for (var landmark = 0; landmark < contract1LandmarkCount; landmark++) {
      values[slot + landmark * 2] = (hand.xy[landmark * 2] - wristX) / palm;
      values[slot + landmark * 2 + 1] =
          (hand.xy[landmark * 2 + 1] - wristY) / palm;
    }
  }

  final leftPresent = slots.containsKey(leftHandLabel);
  final rightPresent = slots.containsKey(rightHandLabel);
  values[leftPresentIndex] = leftPresent ? 1 : 0;
  values[rightPresentIndex] = rightPresent ? 1 : 0;

  // The masks come from `slots`, so a rejected degenerate hand is already out
  // of them; repeat that here in a form the analyzer can promote because the
  // delta is only defined when both hands survived normalisation.
  final leftHand = left;
  final rightHand = right;
  if (leftPresent && rightPresent && leftHand != null && rightHand != null) {
    final meanPalm = (palms[leftHandLabel]! + palms[rightHandLabel]!) / 2;
    values[wristDxIndex] =
        (rightHand.xy[wristIndex * 2] - leftHand.xy[wristIndex * 2]) / meanPalm;
    values[wristDyIndex] =
        (rightHand.xy[wristIndex * 2 + 1] - leftHand.xy[wristIndex * 2 + 1]) /
        meanPalm;
  }

  return Contract1Sample(
    values: values,
    leftPresent: leftPresent,
    rightPresent: rightPresent,
    rejectedHands: rejected,
    reassignedHands: reassigned,
    duplicateHands: duplicates,
  );
}

/// Mirrors a vector in x and swaps handedness.
///
/// Used by the offline augmentation path only; kept here so the transform has
/// one tested definition instead of being re-derived in every script.
Float32List mirrorAndSwap(Float32List vector) {
  final out = Float32List.fromList(vector);
  Float32List block(int offset) => Float32List.fromList(
    vector.sublist(offset, offset + contract1LandmarkCount * 2),
  );

  void writeMirrored(int offset, Float32List source) {
    for (var landmark = 0; landmark < contract1LandmarkCount; landmark++) {
      out[offset + landmark * 2] = -source[landmark * 2];
      out[offset + landmark * 2 + 1] = source[landmark * 2 + 1];
    }
  }

  writeMirrored(leftSlotOffset, block(rightSlotOffset));
  writeMirrored(rightSlotOffset, block(leftSlotOffset));
  out[leftPresentIndex] = vector[rightPresentIndex];
  out[rightPresentIndex] = vector[leftPresentIndex];
  out[wristDxIndex] = -vector[wristDxIndex];
  out[wristDyIndex] = vector[wristDyIndex];
  return out;
}
