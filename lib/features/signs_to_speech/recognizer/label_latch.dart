import '../contracts.dart';
import 'behaviour.dart';

/// Tuning for the dwell/latch filter.
///
/// The defaults come from the plan's section 4 and are part of the runtime
/// behaviour, not the model. Tests and future calibration can inject shorter
/// windows, but production always reads [defaultLatchConfig].
final class LatchConfig {
  const LatchConfig({
    this.dwell = signsToSpeechDwell,
    this.release = signsToSpeechRelease,
    this.version = signsToSpeechBehaviourVersion,
  });

  /// How long a label must stay accepted before it commits.
  final Duration dwell;

  /// How long the latched label must stay rejected/absent before it releases.
  final Duration release;

  /// Identifies this rule set in behaviour notes.
  final String version;

  int get dwellUs => dwell.inMicroseconds;
  int get releaseUs => release.inMicroseconds;
}

/// The production dwell/latch values.
const LatchConfig defaultLatchConfig = LatchConfig();

/// One committed sign, emitted by [LabelLatch] at most once per hold.
final class LabelCommit {
  const LabelCommit({
    required this.label,
    required this.confidence,
    required this.timestampUs,
    required this.modelVersion,
  });

  final String label;
  final double confidence;

  /// Capture timestamp of the frame that completed the dwell.
  final int timestampUs;

  final String modelVersion;
}

/// Turns a stream of accepted/rejected observations into at most one commit per
/// hold.
///
/// The rules, and the reason each exists:
/// * a label must stay accepted for [LatchConfig.dwell] (timestamp based, so
///   processing jitter cannot stretch it) before it commits;
/// * after committing, the label latches, so a long "L" appends exactly one L;
/// * the latch releases after [LatchConfig.release] of rejection or hand
///   absence, so releasing and holding L again appends a second L;
/// * a different accepted label re-arms on its own dwell even while the previous
///   label is latched, so signing L then A is not blocked by L's latch;
/// * a short dropout shorter than [LatchConfig.release] does not re-commit the
///   latched label, which is what stops detector flicker from doubling letters.
///
/// Rejected observations never commit, and the caller must never append a
/// [RecognitionResult] that did not produce a [LabelCommit].
final class LabelLatch {
  LabelLatch({this.config = defaultLatchConfig});

  /// Dwell/release values in force for this instance.
  final LatchConfig config;

  String? _candidateLabel;
  int? _candidateSinceUs;
  String? _latchedLabel;
  int? _releaseSinceUs;

  /// The label currently latched after a commit, if any.
  String? get latchedLabel => _latchedLabel;

  /// The label currently accumulating dwell, if any.
  String? get candidateLabel => _candidateLabel;

  /// Records one observation and returns a commit when the dwell completed.
  ///
  /// [accepted] should already include the gate's confidence decision;
  /// [handPresent] is whether any hand was in the frame. Rejected or absent
  /// observations are what start the release timer.
  LabelCommit? observe({
    required String label,
    required double confidence,
    required bool accepted,
    required bool handPresent,
    required int timestampUs,
    required String modelVersion,
  }) {
    _expireRelease(timestampUs);

    final strong = accepted && handPresent && label.isNotEmpty;
    if (!strong) {
      _candidateLabel = null;
      _candidateSinceUs = null;
      if (_latchedLabel != null) {
        _releaseSinceUs ??= timestampUs;
      }
      return null;
    }

    // Any accepted frame ends a release interval that was in progress.
    _releaseSinceUs = null;

    if (label == _latchedLabel) {
      // Holding a committed sign must not append it again. Drop any pending
      // candidate so a different label has to start its own dwell.
      _candidateLabel = null;
      _candidateSinceUs = null;
      return null;
    }

    if (label == _candidateLabel) {
      if (timestampUs - _candidateSinceUs! >= config.dwellUs) {
        return _commit(label, confidence, timestampUs, modelVersion);
      }
      return null;
    }

    _candidateLabel = label;
    _candidateSinceUs = timestampUs;
    if (config.dwellUs == 0) {
      return _commit(label, confidence, timestampUs, modelVersion);
    }
    return null;
  }

  LabelCommit _commit(
    String label,
    double confidence,
    int timestampUs,
    String modelVersion,
  ) {
    _latchedLabel = label;
    _candidateLabel = null;
    _candidateSinceUs = null;
    _releaseSinceUs = null;
    return LabelCommit(
      label: label,
      confidence: confidence,
      timestampUs: timestampUs,
      modelVersion: modelVersion,
    );
  }

  /// Releases the latch once the quiet interval has elapsed.
  ///
  /// This is evaluated on the next observation rather than by a timer: a gap
  /// with no frames still counts, so one rejected frame followed 400 ms later by
  /// the same label must start a fresh dwell instead of being treated as a
  /// continued hold.
  void _expireRelease(int timestampUs) {
    final releaseSinceUs = _releaseSinceUs;
    if (_latchedLabel == null || releaseSinceUs == null) {
      return;
    }
    if (timestampUs - releaseSinceUs >= config.releaseUs) {
      _latchedLabel = null;
      _releaseSinceUs = null;
    }
  }

  /// Clears all state, e.g. when the camera stops.
  void reset() {
    _candidateLabel = null;
    _candidateSinceUs = null;
    _latchedLabel = null;
    _releaseSinceUs = null;
  }
}

/// Convenience adapter that feeds a [RecognitionResult] to [LabelLatch].
LabelCommit? observeRecognition(
  LabelLatch latch, {
  required RecognitionResult result,
  required bool handPresent,
  required int timestampUs,
}) {
  return latch.observe(
    label: result.label,
    confidence: result.confidence,
    accepted: result.accepted,
    handPresent: handPresent,
    timestampUs: timestampUs,
    modelVersion: result.modelVersion,
  );
}
