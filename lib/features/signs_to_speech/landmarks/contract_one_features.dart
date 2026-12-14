import 'dart:math' as math;
import 'dart:typed_data';

import '../contracts.dart';
import 'hand_observation.dart';

/// Smallest palm length a present hand may have, in normalised image units.
///
/// A shorter wrist -> middle-MCP distance is a collapsed detection (the model
/// folded the hand onto itself). Dividing by it would turn millimetre landmark
/// noise into the model input, so the hand is rejected instead of normalised.
const double minimumPalmLength = 1e-5;

/// Version stamped on every frame this builder produces.
///
/// Bump it when the feature definition, landmark ordering, or normalisation
/// changes: a parity failure can then be attributed to a specific builder
/// instead of guessed at.
const String contractOneExtractorVersion =
    'mediapipe-hand-21-v1/contract1-isotropic';

/// Builds the frozen Contract 1 vector from two resolved hand observations.
///
/// Rules, all of them from the plan rather than convenience:
/// * Coordinates are upright, unmirrored image XY after capture orientation
///   normalisation. This builder does no mirroring: a front-camera preview is
///   mirrored for display only, and mirroring here would flip handedness twice.
/// * The two axes use a **single** scale (pixels / long side), not one scale per
///   axis. Hand observations arrive as `x / width, y / height`, which stretches
///   a non-square frame; the classifier was trained on square 128x128 frames
///   where that stretch does not exist, so feeding it a 16:9 frame with per-axis
///   normalisation would move every feature. Rescaling here keeps the pixels
///   isotropic for the model and leaves the preview's per-axis mapping alone.
/// * Each present hand has its own wrist subtracted and is divided by its own
///   palm length, so the wrist lands at `(0, 0)` and the hand's scale is gone.
/// * Hands are **not** rotated into a common direction. Orientation is part of
///   the sign, so preserving it is the point.
/// * Both hands present: `wrist_delta = (right_wrist - left_wrist) /
///   mean(palm_left, palm_right)`, computed from the pre-normalisation wrists
///   because per-hand normalisation zeroes both of them. Otherwise `(0, 0)`.
/// * A missing hand is 42 zeros with `present = 0`. A degenerate or non-finite
///   present hand is treated as missing, never emitted with a zero palm length.
///
/// The builder is pure and allocation-only: the same observations always
/// produce the same bytes, which is what replay determinism rests on.
final class ContractOneFeatureBuilder {
  const ContractOneFeatureBuilder({
    this.extractorVersion = contractOneExtractorVersion,
  });

  final String extractorVersion;

  /// Builds one frame. [left] and [right] are the resolved slots, so their
  /// handedness is already settled; anything the resolver dropped is passed as
  /// null and becomes an absent slot.
  LandmarkFrame build({
    required int timestampUs,
    HandObservation? left,
    HandObservation? right,
  }) {
    final values = Float32List(LandmarkFrame.valueCount);

    final leftHand = _writeHand(values, 0, left);
    final rightHand = _writeHand(values, handLandmarkCount * 2, right);

    final leftPresent = leftHand != null;
    final rightPresent = rightHand != null;

    // Layout: two 42-value hands, then the two masks, then the wrist delta.
    const int leftPresentIndex = handLandmarkCount * 4;
    values[leftPresentIndex] = leftPresent ? 1 : 0;
    values[leftPresentIndex + 1] = rightPresent ? 1 : 0;

    if (leftHand != null && rightHand != null) {
      // Both wrists are at the origin after per-hand normalisation, so the
      // inter-hand delta has to come from these pre-normalisation values. The
      // mean palm length keeps it in the same scale-invariant unit as the
      // hand vectors.
      final meanPalm = (leftHand.palmLength + rightHand.palmLength) / 2;
      final wristDx = (rightHand.wristX - leftHand.wristX) / meanPalm;
      final wristDy = (rightHand.wristY - leftHand.wristY) / meanPalm;
      // A delta that overflows float32 would poison the vector; zero is the
      // documented "no inter-hand information" value.
      if (wristDx.isFinite && wristDy.isFinite) {
        values[leftPresentIndex + 2] = wristDx;
        values[leftPresentIndex + 3] = wristDy;
      }
    }

    return LandmarkFrame(
      values: values,
      leftPresent: leftPresent,
      rightPresent: rightPresent,
      timestampUs: timestampUs,
      extractorVersion: extractorVersion,
    );
  }

  /// Writes one hand into [out] at [offset] and returns where its palm sits, or
  /// returns null (leaving the slot at its zero initial state) when the
  /// detection cannot be normalised honestly.
  _NormalisedHand? _writeHand(
    Float32List out,
    int offset,
    HandObservation? hand,
  ) {
    if (hand == null) return null;
    if (!hand.hasCanonicalShape) return null;

    final coordinates = hand.coordinates;
    for (final value in coordinates) {
      if (!value.isFinite) return null;
    }

    // Rescale both axes into one square unit so a non-square frame is not
    // stretched. With no known size the observations are already in whatever
    // unit the caller chose, and the scale stays 1.
    final longSide = math.max(hand.imageWidth, hand.imageHeight);
    final scaleX = longSide > 0 ? hand.imageWidth / longSide : 1.0;
    final scaleY = longSide > 0 ? hand.imageHeight / longSide : 1.0;
    double x(int landmark) => hand.x(landmark) * scaleX;
    double y(int landmark) => hand.y(landmark) * scaleY;

    final wristX = x(wristLandmarkIndex);
    final wristY = y(wristLandmarkIndex);
    final palmDx = x(middleMcpLandmarkIndex) - wristX;
    final palmDy = y(middleMcpLandmarkIndex) - wristY;
    final palmLength = math.sqrt(palmDx * palmDx + palmDy * palmDy);
    if (!palmLength.isFinite || palmLength < minimumPalmLength) return null;

    final divisor = math.max(palmLength, minimumPalmLength);
    for (var landmark = 0; landmark < handLandmarkCount; landmark++) {
      out[offset + landmark * 2] = (x(landmark) - wristX) / divisor;
      out[offset + landmark * 2 + 1] = (y(landmark) - wristY) / divisor;
    }

    // The float32 narrowing above can overflow even when every input was
    // finite, and Contract 1 promises no NaN/Inf. Zero the slot rather than
    // emit a vector the classifier cannot read.
    for (var index = offset; index < offset + handLandmarkCount * 2; index++) {
      if (!out[index].isFinite) {
        out.fillRange(offset, offset + handLandmarkCount * 2, 0);
        return null;
      }
    }
    return _NormalisedHand(
      wristX: wristX,
      wristY: wristY,
      palmLength: palmLength,
    );
  }
}

/// Where a normalised hand's palm sits, in the same isotropic unit as the
/// values written into the frame. Only the wrist delta needs it.
final class _NormalisedHand {
  const _NormalisedHand({
    required this.wristX,
    required this.wristY,
    required this.palmLength,
  });

  final double wristX;
  final double wristY;
  final double palmLength;
}
