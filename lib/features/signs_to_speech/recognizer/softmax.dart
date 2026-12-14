import 'dart:math' as math;
import 'dart:typed_data';

/// Numerically stable softmax over raw logits.
///
/// The classifier is exported with logits, so the runtime owns this conversion.
/// Non-finite logits yield all-zero probabilities, which the reject gate then
/// rejects instead of letting a NaN reach the transcript.
Float32List softmaxLogits(Float32List logits) {
  if (logits.isEmpty) {
    return Float32List(0);
  }

  var maxLogit = logits.first;
  for (final value in logits) {
    if (!value.isFinite) {
      return Float32List(logits.length);
    }
    if (value > maxLogit) {
      maxLogit = value;
    }
  }

  final probabilities = Float32List(logits.length);
  var sum = 0.0;
  for (var index = 0; index < logits.length; index++) {
    final exponent = math.exp(logits[index] - maxLogit);
    probabilities[index] = exponent;
    sum += exponent;
  }

  if (!sum.isFinite || sum <= 0) {
    return Float32List(logits.length);
  }
  for (var index = 0; index < probabilities.length; index++) {
    probabilities[index] /= sum;
  }
  return probabilities;
}

/// Index of the largest value.
///
/// Ties resolve to the earliest index so the same logits produce the same label
/// on every device, even when floating-point rounding differs at the boundary.
int argmax(Float32List values) {
  if (values.isEmpty) {
    throw ArgumentError.value(values, 'values', 'must not be empty');
  }
  var bestIndex = 0;
  for (var index = 1; index < values.length; index++) {
    if (values[index] > values[bestIndex]) {
      bestIndex = index;
    }
  }
  return bestIndex;
}
