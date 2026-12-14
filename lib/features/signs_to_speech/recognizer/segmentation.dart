import 'behaviour.dart';

/// Suggests a word boundary after a real pause, without inserting anything.
///
/// The transcript is only ever changed by an explicit SPACE action. This class
/// just reports "the hand has been away for long enough after a committed sign",
/// and the UI may offer that as a one-tap suggestion. It intentionally has no
/// access to the transcript: there is no path from a pause to silent editing.
final class PauseSegmenter {
  PauseSegmenter({
    this.pause = signsToSpeechPauseBoundary,
    this.version = signsToSpeechSegmenterVersion,
  }) : assert(pause > Duration.zero, 'pause must be positive');

  /// Hand-absence duration that counts as a boundary pause.
  final Duration pause;

  /// Identifies this rule set in behaviour notes.
  final String version;

  bool _hasCommittedSincePause = false;
  bool _suggestedForThisPause = false;
  int? _absenceSinceUs;

  /// Registers that a sign committed; a boundary can now be suggested.
  void onCommit() {
    _hasCommittedSincePause = true;
    _suggestedForThisPause = false;
    _absenceSinceUs = null;
  }

  /// Records one frame's hand presence.
  ///
  /// Returns true exactly once per qualifying pause. The caller still has to
  /// decide whether the suggestion is useful (for example, not when the
  /// transcript is empty or already ends with a space).
  bool observe({required bool handPresent, required int timestampUs}) {
    if (handPresent) {
      _absenceSinceUs = null;
      return false;
    }

    _absenceSinceUs ??= timestampUs;
    if (_suggestedForThisPause || !_hasCommittedSincePause) {
      return false;
    }
    if (timestampUs - _absenceSinceUs! < pause.inMicroseconds) {
      return false;
    }

    _suggestedForThisPause = true;
    // A boundary belongs after a sign; require another commit before offering
    // another suggestion for a later pause.
    _hasCommittedSincePause = false;
    return true;
  }

  /// Clears segmenter state, e.g. when the camera stops.
  void reset() {
    _hasCommittedSincePause = false;
    _suggestedForThisPause = false;
    _absenceSinceUs = null;
  }
}
