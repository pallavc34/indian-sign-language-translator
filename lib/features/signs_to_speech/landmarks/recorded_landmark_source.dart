import 'dart:async';

import '../contracts.dart';
import 'landmark_recording.dart';

/// Replays a [LandmarkRecording] through the normal [LandmarkSource] contract.
///
/// Replay exists so the recognition path can be exercised without a camera, and
/// so a fixture can prove it reproduces the same features. Frames are emitted
/// unchanged: the recorder stored the Contract 1 vectors, so replay cannot drift
/// from what was captured.
///
/// Two pacing modes:
/// * default (`realTime: false`): every frame is emitted in [start], in order,
///   with no timers. Deterministic for tests and for comparing replay output
///   against the fixture.
/// * `realTime: true`: frames are spaced by their recorded timestamp deltas, so
///   a human can watch a recorded sequence drive the UI. This uses wall-clock
///   timers and is therefore not the deterministic path.
final class RecordedLandmarkSource implements LandmarkSource {
  RecordedLandmarkSource(
    this.recording, {
    this.realTime = false,
    this.loop = false,
  });

  RecordedLandmarkSource.fromJson(
    String json, {
    bool realTime = false,
    bool loop = false,
  }) : this(LandmarkRecording.fromJson(json), realTime: realTime, loop: loop);

  final LandmarkRecording recording;

  /// Space frames by their recorded timestamps instead of emitting them at once.
  final bool realTime;

  /// Restart from the first frame after the last one.
  final bool loop;

  final StreamController<LandmarkFrame> _frames =
      StreamController<LandmarkFrame>.broadcast();

  Timer? _timer;
  int _session = 0;
  bool _running = false;
  bool _disposed = false;

  @override
  Stream<LandmarkFrame> get frames => _frames.stream;

  bool get isRunning => _running;

  @override
  Future<void> start() async {
    if (_disposed) {
      throw StateError('start() called after dispose()');
    }
    if (_running) return;
    _running = true;
    final session = ++_session;

    if (recording.isEmpty) return;

    if (!realTime) {
      for (final frame in recording.frames) {
        if (session != _session || _frames.isClosed) return;
        _frames.add(frame);
      }
      return;
    }
    _pump(0, session);
  }

  @override
  Future<void> stop() async {
    _session++;
    _running = false;
    _timer?.cancel();
    _timer = null;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stop();
    await _frames.close();
  }

  void _pump(int index, int session) {
    if (!_running || session != _session || _frames.isClosed) return;
    _frames.add(recording.frames[index]);

    final next = index + 1;
    if (next >= recording.frames.length) {
      if (!loop) {
        _running = false;
        return;
      }
      final restart =
          recording.frames.first.timestampUs -
          recording.frames[index].timestampUs;
      _timer = Timer(
        Duration(microseconds: restart > 0 ? restart : 0),
        () => _pump(0, session),
      );
      return;
    }

    final delta =
        recording.frames[next].timestampUs -
        recording.frames[index].timestampUs;
    _timer = Timer(
      Duration(microseconds: delta > 0 ? delta : 0),
      () => _pump(next, session),
    );
  }
}
