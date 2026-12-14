import 'hand_observation.dart';

/// Assigns detector output to the contract's fixed left/right slots.
///
/// Slot identity is the detector's handedness label, never detection order, so
/// a frame that reports the hands in the other order cannot swap left and
/// right. A hand that disappears for a frame simply makes its slot absent; when
/// it comes back it lands in the same slot because its label decides where it
/// goes.
///
/// The one genuine ambiguity is two detections claiming the same handedness,
/// which happens when the hands overlap or cross. The claim nearer the last
/// known wrist for that slot keeps it and the other detection is dropped:
/// relabelling it would invent a hand the detector never reported, and emitting
/// two observations into one slot has no representation in Contract 1. The
/// dropped hand shows up as an absent slot for that frame, which the product
/// surface already has to handle.
final class HandSlotResolver {
  final Map<HandSide, ({double x, double y})> _lastWrist =
      <HandSide, ({double x, double y})>{};

  /// Forgets inter-frame continuity. Call between independent inputs so a stale
  /// wrist position cannot break a tie in a new session.
  void reset() => _lastWrist.clear();

  /// Maps [hands] onto at most one left and one right observation.
  ///
  /// The returned extraction keeps the input's image size, so the overlay still
  /// knows how to map coordinates when every hand is dropped.
  HandExtraction resolve(
    List<HandObservation> hands, {
    required int imageWidth,
    required int imageHeight,
  }) {
    final left = <HandObservation>[];
    final right = <HandObservation>[];
    for (final hand in hands) {
      (hand.side == HandSide.left ? left : right).add(hand);
    }

    final resolvedLeft = _pick(HandSide.left, left);
    final resolvedRight = _pick(HandSide.right, right);

    _remember(HandSide.left, resolvedLeft);
    _remember(HandSide.right, resolvedRight);

    return HandExtraction(
      hands: <HandObservation>[
        if (resolvedLeft != null) resolvedLeft,
        if (resolvedRight != null) resolvedRight,
      ],
      imageWidth: imageWidth,
      imageHeight: imageHeight,
    );
  }

  HandObservation? _pick(HandSide side, List<HandObservation> candidates) {
    if (candidates.isEmpty) return null;
    if (candidates.length == 1) return candidates.single;

    final anchor = _lastWrist[side];
    final sorted = List<HandObservation>.of(candidates)
      ..sort((a, b) {
        if (anchor != null) {
          final distance = _distanceTo(
            a,
            anchor,
          ).compareTo(_distanceTo(b, anchor));
          if (distance != 0) return distance;
        }
        // Highest score first, then landmark 0's x as a last deterministic
        // tie-break, so the same frame always resolves the same way.
        final score = b.score.compareTo(a.score);
        if (score != 0) return score;
        return a.wristX.compareTo(b.wristX);
      });
    return sorted.first;
  }

  double _distanceTo(HandObservation hand, ({double x, double y}) anchor) {
    final dx = hand.wristX - anchor.x;
    final dy = hand.wristY - anchor.y;
    return dx * dx + dy * dy;
  }

  void _remember(HandSide side, HandObservation? hand) {
    if (hand == null) {
      // Keep the previous wrist rather than clearing it: a one-frame dropout is
      // exactly the moment duplicate hands are most likely, and the old
      // position is still the best guess for which detection is which.
      return;
    }
    _lastWrist[side] = (x: hand.wristX, y: hand.wristY);
  }
}
