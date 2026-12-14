import 'dart:async';
import 'dart:typed_data';

/// The 35 labels the v1 classifier emits, in model output order: A–Z followed
/// by `1`..`9`. Digit `0` is deliberately absent because the corpus has no `0`
/// class; adding a 36th label later requires negative data and a new model
/// card, not just a longer list.
const List<String> signsToSpeechLabels = <String>[
  'A',
  'B',
  'C',
  'D',
  'E',
  'F',
  'G',
  'H',
  'I',
  'J',
  'K',
  'L',
  'M',
  'N',
  'O',
  'P',
  'Q',
  'R',
  'S',
  'T',
  'U',
  'V',
  'W',
  'X',
  'Y',
  'Z',
  '1',
  '2',
  '3',
  '4',
  '5',
  '6',
  '7',
  '8',
  '9',
];

/// Number of logits the v1 model returns for one frame window.
const int signsToSpeechModelOutputCount = 35;

/// The v1 classifier asset. A replacement model is a new file plus a new
/// [RecognitionResult.modelVersion]; it must not silently overwrite this path.
const String signsToSpeechModelAsset =
    'assets/models/signs_to_speech_v1.tflite';

/// One normalised landmark sample, i.e. the Contract 1 payload.
///
/// [values] holds exactly [valueCount] float32 values in this order:
///
/// ```
/// [left_xy(21x2), right_xy(21x2), left_present, right_present,
///  wrist_dx, wrist_dy]
/// ```
///
/// * `values[0..41]`  left hand, flattened `x, y` pairs for landmarks 0..20.
/// * `values[42..83]` right hand, same layout.
/// * `values[84]`     `left_present` as 0 or 1.
/// * `values[85]`     `right_present` as 0 or 1.
/// * `values[86]`     `wrist_dx`, image-space: `(right_wrist_x - left_wrist_x)`
///                    divided by the mean palm length; 0 when a hand is absent.
/// * `values[87]`     `wrist_dy`, the same for `y`.
///
/// Coordinates are upright and unmirrored after capture orientation
/// normalisation. Each present hand has its own wrist subtracted and is divided
/// by its own palm length (wrist -> middle-MCP, clamped to `>= 1e-5`), so every
/// present hand's wrist lands at `(0, 0)` and only the wrist delta carries
/// inter-hand distance. Orientation is preserved rather than rotated into a
/// common frame. Missing hands are all zeros with their mask at 0. A degenerate
/// present hand is rejected before it reaches this frame; [values] therefore
/// never contains NaN/Inf.
///
/// The wrist delta is computed from the pre-normalisation wrist positions,
/// because per-hand normalisation zeroes both wrists. It is still expressed in
/// the normalised palm-length unit, so the delta is scale invariant.
///
/// [schemaVersion] is the shape contract, [extractorVersion] the code that
/// produced the sample, and [timestampUs] the capture timestamp. Keep all three:
/// a parity failure can then be attributed to a schema or extractor change
/// rather than guessed.
final class LandmarkFrame {
  static const int schemaVersion = 1;

  /// The only accepted length of [values].
  static const int valueCount = 88;

  const LandmarkFrame({
    required this.values,
    required this.leftPresent,
    required this.rightPresent,
    required this.timestampUs,
    required this.extractorVersion,
  });

  /// Exactly [valueCount] float32 values, ordered as documented above.
  final Float32List values;

  /// Whether the left hand was detected and normalised into [values].
  final bool leftPresent;

  /// Whether the right hand was detected and normalised into [values].
  final bool rightPresent;

  /// Capture time in microseconds. Dwell and re-arm decisions are timestamp
  /// based so processing latency cannot stretch the 300 ms/250 ms windows.
  final int timestampUs;

  /// Identifies the extractor and preprocessing build that produced [values].
  final String extractorVersion;

  /// Whether [values] has the Contract 1 length. A false answer is a bug in the
  /// producer, not a frame that consumers should try to repair.
  bool get hasCanonicalShape => values.length == valueCount;
}

/// A single averaged held-pose input to the classifier.
///
/// The recogniser owns averaging; the window only carries frames in capture
/// order. An empty window is legal at the seam and must be classified as a
/// rejection rather than fabricated into a label.
final class PoseWindow {
  const PoseWindow(this.frames);

  final List<LandmarkFrame> frames;
}

/// The classifier's answer for one [PoseWindow].
///
/// [accepted] is false for quality/confidence rejection. Rejection is not a
/// 36th label: it must never be appended to the transcript.
final class RecognitionResult {
  const RecognitionResult(
    this.label,
    this.confidence,
    this.accepted,
    this.modelVersion,
  );

  /// One of [signsToSpeechLabels]. Only meaningful when [accepted] is true.
  final String label;

  /// Confidence in `[0, 1]` for [label].
  final double confidence;

  /// Whether the reject gate let this result through.
  final bool accepted;

  /// Model card version, so a transcript can be attributed to a model build.
  final String modelVersion;
}

/// Continuous source of normalised landmark frames.
///
/// A owns the camera-backed implementation. Consumers must treat [start] as the
/// only way to begin capture, call [stop] when the mode leaves the screen, and
/// call [dispose] exactly once. Camera hardware is optional: [start] can throw
/// [SignsToSpeechUnavailable] and the product must keep working through the
/// keyboard.
abstract interface class LandmarkSource {
  /// Frames in capture order. Subscribe before [start] so no frame is missed.
  Stream<LandmarkFrame> get frames;

  Future<void> start();

  Future<void> stop();

  Future<void> dispose();
}

/// The static 35-class classifier behind the frozen seam.
///
/// Implementations load `[1, 88]` float32 input and return 35 logits; the
/// implementation interprets logits and applies the reject gate. Keep platform
/// and camera imports out of this interface: C's runtime must stay testable
/// without a device.
abstract interface class Recognizer {
  Future<void> load();

  Future<RecognitionResult> classify(PoseWindow window);

  Future<void> dispose();
}

/// Speech output, injected so transcript tests never touch a device.
///
/// [isAvailable] reports whether an installed English voice can speak offline.
/// The product checks it before [speak]; when false it shows the download hint
/// instead of claiming speech succeeded.
abstract interface class Tts {
  Future<bool> isAvailable();

  Future<void> speak(String text);

  Future<void> stop();

  Future<void> dispose();
}

/// Raised when a capability this build does not ship is requested.
///
/// The baseline seams throw this instead of returning placeholder data: a
/// fabricated frame or label would be indistinguishable from a real one.
final class SignsToSpeechUnavailable implements Exception {
  const SignsToSpeechUnavailable(this.reason);

  final String reason;

  @override
  String toString() => 'SignsToSpeechUnavailable: $reason';
}
