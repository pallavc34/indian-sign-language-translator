import '../contracts.dart';
import 'landmark_recording.dart';

/// Collects Contract 1 frames for a debugging fixture.
///
/// The buffer is bounded because it is a debug tool, not session storage: an
/// unbounded buffer on a device that signs for ten minutes would hold tens of
/// megabytes of floats. Overflow drops the newest frames and is counted, so a
/// truncated recording is visible instead of looking complete.
///
/// Nothing here persists or uploads. Frames hold landmarks only, never pixels.
///
/// The recorder does not attach itself to anything: wire it to a running source
/// with `source.frames.listen(recorder.add)`, and stop subscribing to stop
/// recording. Keeping it passive means the capture path never grows a debug
/// branch that could run in production.
final class LandmarkRecorder {
  LandmarkRecorder({this.maxFrames = 900});

  /// At 15 fps this is about a minute of landmarks.
  final int maxFrames;

  final List<LandmarkFrame> _frames = <LandmarkFrame>[];
  bool _recording = false;
  int _dropped = 0;

  bool get isRecording => _recording;
  int get frameCount => _frames.length;

  /// Frames discarded because the buffer was full.
  int get droppedFrames => _dropped;

  bool get isFull => _frames.length >= maxFrames;

  void start() {
    _frames.clear();
    _dropped = 0;
    _recording = true;
  }

  /// Records one frame, or ignores it when not recording.
  void add(LandmarkFrame frame) {
    if (!_recording) return;
    if (_frames.length >= maxFrames) {
      _dropped++;
      return;
    }
    _frames.add(frame);
  }

  /// Stops recording and returns what was captured. Returns null when recording
  /// was never started, which keeps an accidental stop from clearing state.
  LandmarkRecording? stop() {
    if (!_recording) return null;
    _recording = false;
    return LandmarkRecording(frames: List<LandmarkFrame>.of(_frames));
  }

  void clear() {
    _frames.clear();
    _dropped = 0;
    _recording = false;
  }
}
