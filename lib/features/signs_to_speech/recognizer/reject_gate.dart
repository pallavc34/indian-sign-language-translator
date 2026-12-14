import '../contracts.dart';
import 'behaviour.dart';

/// Why a landmark window could not be classified.
///
/// These are quality reasons checked before inference. Low confidence is the
/// gate's separate `accepts` decision, and an unknown label is caught at the
/// event seam. Rejection is not a 36th model class: the v1 model was trained
/// without non-signing samples, so there is nothing to label "not a sign".
enum RejectionReason {
  /// No frames in the window, so there was nothing to average.
  emptyWindow,

  /// A frame did not carry the Contract 1 88-value shape.
  malformedFrame,

  /// Neither hand was present in any frame of the window.
  noHand,

  /// A present hand carried NaN or infinite values.
  nonFiniteValue,
}

/// Confidence and quality gate applied before a label can reach the latch.
///
/// The gate is deliberately separate from the dwell/latch filter: a noisy but
/// confident frame may pass the gate and still never commit because it does not
/// survive the 300 ms dwell. [version] names the policy so a threshold change is
/// traceable in behaviour notes.
final class RejectionGate {
  const RejectionGate({
    this.minConfidence = signsToSpeechMinConfidence,
    this.version = signsToSpeechGateVersion,
  }) : assert(
         minConfidence >= 0 && minConfidence <= 1,
         'minConfidence must be in [0, 1]',
       );

  /// The softmax threshold below which a label is rejected.
  final double minConfidence;

  /// Identifies this threshold policy.
  final String version;

  /// Quality problems that must be caught before inference or acceptance.
  ///
  /// Returns null when the window is classifiable. The first problem wins so
  /// the UI sees one deterministic reason per window.
  RejectionReason? qualityProblem(PoseWindow window) {
    if (window.frames.isEmpty) {
      return RejectionReason.emptyWindow;
    }

    var handSeen = false;
    for (final frame in window.frames) {
      if (!frame.hasCanonicalShape) {
        return RejectionReason.malformedFrame;
      }
      if (!frame.leftPresent && !frame.rightPresent) {
        continue;
      }
      handSeen = true;
      final values = frame.values;
      for (var index = 0; index < values.length; index++) {
        if (!values[index].isFinite) {
          return RejectionReason.nonFiniteValue;
        }
      }
    }

    if (!handSeen) {
      return RejectionReason.noHand;
    }
    return null;
  }

  /// Whether a confidence clears the threshold.
  bool accepts(double confidence) =>
      confidence.isFinite && confidence >= minConfidence;
}
