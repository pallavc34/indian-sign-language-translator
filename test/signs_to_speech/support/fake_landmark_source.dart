import 'dart:async';

import 'package:sign_language_translator/features/signs_to_speech/contracts.dart';

/// Deterministic [LandmarkSource] for tests and for wiring UI against fakes.
///
/// The controller is a synchronous broadcast: calling [emit] delivers to the
/// listener before the call returns, so a widget test can `emit` then `pump`
/// without waiting on timers or microtask ordering. Subscribe to [frames] before
/// [start] if frames preloaded through the constructor must be delivered.
final class FakeLandmarkSource implements LandmarkSource {
  FakeLandmarkSource({
    List<LandmarkFrame> frames = const <LandmarkFrame>[],
    this.startError,
  }) : _pending = List<LandmarkFrame>.of(frames);

  final StreamController<LandmarkFrame> _controller =
      StreamController<LandmarkFrame>.broadcast(sync: true);

  final List<LandmarkFrame> _pending;

  /// When set, [start] throws this instead of starting, so callers can exercise
  /// the permission-denied and unavailable paths without a camera.
  Object? startError;

  int startCalls = 0;
  int stopCalls = 0;
  int disposeCalls = 0;

  bool _started = false;
  bool _disposed = false;

  bool get isStarted => _started;
  bool get isDisposed => _disposed;
  bool get hasListener => _controller.hasListener;

  /// Frames still waiting for the next [start].
  List<LandmarkFrame> get pendingFrames =>
      List<LandmarkFrame>.unmodifiable(_pending);

  @override
  Stream<LandmarkFrame> get frames => _controller.stream;

  @override
  Future<void> start() async {
    startCalls++;
    if (_disposed) {
      throw StateError('start() called after dispose()');
    }
    if (startError != null) {
      throw startError!;
    }
    _started = true;
    for (final frame in _pending) {
      _controller.add(frame);
    }
    _pending.clear();
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    if (_disposed) {
      throw StateError('stop() called after dispose()');
    }
    _started = false;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    if (_disposed) {
      return;
    }
    _disposed = true;
    _started = false;
    _pending.clear();
    await _controller.close();
  }

  /// Pushes one frame. Frames emitted after [dispose] are a test bug.
  void emit(LandmarkFrame frame) {
    if (_disposed) {
      throw StateError('emit() called after dispose()');
    }
    _controller.add(frame);
  }

  /// Pushes frames in order.
  void emitAll(Iterable<LandmarkFrame> frames) {
    for (final frame in frames) {
      emit(frame);
    }
  }

  /// Pushes a stream error, mirroring a failed camera session.
  void emitError(Object error, [StackTrace? stackTrace]) {
    if (_disposed) {
      throw StateError('emitError() called after dispose()');
    }
    _controller.addError(error, stackTrace);
  }
}
