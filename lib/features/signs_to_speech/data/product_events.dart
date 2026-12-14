/// Product events the camera mode emits, as frozen by Contract 3.
///
/// The UI never infers labels from pixels: it consumes these events and edits
/// transcript text. [AcceptedRecognition] is the only event that appends a
/// letter, and it is emitted once per dwell completion by the runtime.
sealed class RecognitionEvent {
  const RecognitionEvent({required this.timestampUs});

  /// Capture timestamp of the frame behind this event.
  final int timestampUs;
}

/// A sign completed its dwell and may be appended to the transcript.
final class AcceptedRecognition extends RecognitionEvent {
  const AcceptedRecognition({
    required super.timestampUs,
    required this.label,
    required this.confidence,
    required this.modelVersion,
  });

  /// One of [signsToSpeechLabels].
  final String label;

  /// Softmax confidence for [label], in `[0, 1]`.
  final double confidence;

  /// Model card version that produced the label.
  final String modelVersion;
}

/// Why a frame did not produce an accepted label.
enum RejectedReason {
  /// No hand was in the frame.
  noHand,

  /// The frame did not carry the Contract 1 shape.
  malformedFrame,

  /// A present hand carried NaN or infinite values.
  nonFiniteValue,

  /// The best label was below the confidence threshold.
  lowConfidence,

  /// The classifier returned a label outside the frozen list.
  unknownLabel,
}

/// Visible feedback that a classification was rejected.
///
/// Rejection is a gate, not a sign: this event must never append to the
/// transcript. The UI shows [hint] (and the candidate confidence) so the user
/// can adjust instead of silently losing input.
final class RejectedRecognition extends RecognitionEvent {
  const RejectedRecognition({
    required super.timestampUs,
    required this.label,
    required this.confidence,
    required this.reason,
  });

  /// The candidate label when one exists, otherwise an empty string.
  final String label;

  /// Confidence for [label], or 0 when there was no classifiable pose.
  final double confidence;

  final RejectedReason reason;
}

/// A pause after a committed sign; the user may add a space explicitly.
final class BoundaryEvent extends RecognitionEvent {
  const BoundaryEvent({required super.timestampUs});
}

/// A runtime failure (model load, camera start, stream error).
///
/// [fatal] means the camera session cannot continue until the user restarts it.
final class RecognitionError extends RecognitionEvent {
  const RecognitionError({
    required super.timestampUs,
    required this.message,
    this.fatal = false,
  });

  /// Plain-language explanation safe to show in the UI. It never contains
  /// transcript, frames, or landmarks.
  final String message;

  final bool fatal;
}

/// Plain-language status for a rejected classification.
///
/// The UI shows this text instead of appending anything: rejection is feedback,
/// not a label.
String rejectedReasonMessage(RejectedReason reason) {
  return switch (reason) {
    RejectedReason.noHand => 'No hand in view.',
    RejectedReason.malformedFrame => 'Landmark data is malformed.',
    RejectedReason.nonFiniteValue => 'Landmark data is not finite.',
    RejectedReason.lowConfidence => 'Hold the sign steady.',
    RejectedReason.unknownLabel => 'The model returned an unknown label.',
  };
}
