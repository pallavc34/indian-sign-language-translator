import 'dart:async';

import 'package:flutter/foundation.dart';

import '../contracts.dart';
import '../landmarks/contract_one_features.dart';
import '../landmarks/hand_observation.dart';
import '../landmarks/hand_slot_resolver.dart';
import '../landmarks/landmark_extractor.dart';
import '../landmarks/media_pipe_landmark_extractor.dart';
import 'camera_frame_source.dart';
import 'captured_frame.dart';
import 'frame_source.dart';

/// The camera-backed [LandmarkSource]: frames in, Contract 1 vectors out.
///
/// Three responsibilities live here, and each has a failure mode the product
/// would otherwise inherit:
/// * **Single-slot gating.** At most one frame is in flight. Frames that arrive
///   while inference is running are dropped, never queued: queueing adds
///   latency without adding information, which is exactly the drift the plan's
///   "drop frames while one is in flight" rule prevents.
/// * **Session tokens.** Every asynchronous result is compared against the
///   session it started in, so a frame that finishes after a stop, a mode
///   switch, or a route pop cannot mutate current state. Results from the
///   previous session are discarded silently, which is correct: nobody is
///   looking at them any more.
/// * **Contract assembly.** Resolved slots go through the shared
///   [HandSlotResolver] and [ContractOneFeatureBuilder], so every frame carries
///   the frozen 88-value layout with honest presence masks.
///
/// Capture starts only in [start], which the screen calls from an explicit
/// action.
final class CameraLandmarkSource implements LandmarkSource {
  CameraLandmarkSource({
    FrameSource? frameSource,
    LandmarkExtractor? extractor,
    ContractOneFeatureBuilder featureBuilder =
        const ContractOneFeatureBuilder(),
  }) : _frameSource = frameSource ?? CameraFrameSource(),
       _extractor = extractor ?? MediaPipeHandLandmarkExtractor(),
       _featureBuilder = featureBuilder;

  final FrameSource _frameSource;
  final LandmarkExtractor _extractor;
  final ContractOneFeatureBuilder _featureBuilder;

  final StreamController<LandmarkFrame> _frames =
      StreamController<LandmarkFrame>.broadcast();

  /// Last resolved extraction, for the preview overlay. Null while stopped or
  /// before the first frame. This is deliberately not the recognition path: the
  /// overlay is display only.
  final ValueNotifier<HandExtraction?> _overlay =
      ValueNotifier<HandExtraction?>(null);

  final HandSlotResolver _resolver = HandSlotResolver();

  StreamSubscription<CapturedFrame>? _subscription;
  int _session = 0;
  bool _running = false;
  bool _inFlight = false;
  bool _errorReported = false;
  bool _disposed = false;

  @override
  Stream<LandmarkFrame> get frames => _frames.stream;

  /// Preview state for the camera screen, or null while the camera is closed.
  ValueListenable<CameraPreviewSpec?> get preview => _frameSource.preview;

  /// Latest resolved hands for the overlay painter.
  ValueListenable<HandExtraction?> get overlay => _overlay;

  bool get isRunning => _running;

  @override
  Future<void> start() async {
    if (_disposed) {
      throw StateError('start() called after dispose()');
    }
    if (_running) return;

    final session = ++_session;
    _running = true;
    _errorReported = false;
    _resolver.reset();
    await _extractor.resetTracking();
    if (session != _session) return;

    // Subscribe before starting the source: the frame stream does not replay,
    // and the camera can deliver its first frame before start() returns.
    _subscription = _frameSource.frames.listen(
      _onCapturedFrame,
      onError: _onSourceError,
    );

    try {
      await _frameSource.start();
    } catch (error) {
      if (session != _session) rethrow;
      _running = false;
      _cancelSubscription(_subscription);
      _subscription = null;
      // The camera may have half-opened before failing. Release it so a retry
      // does not hit a busy device, and keep the original error: the product
      // needs to know it was permission or hardware, not cleanup.
      try {
        await _frameSource.stop();
      } catch (_) {
        // The open failed; the release is best-effort.
      }
      rethrow;
    }
  }

  @override
  Future<void> stop() async {
    if (!_running && _subscription == null) return;
    // Invalidate the session first: anything still running must not emit.
    _session++;
    _running = false;
    _inFlight = false;

    final subscription = _subscription;
    _subscription = null;
    _cancelSubscription(subscription);
    try {
      await _frameSource.stop();
    } finally {
      // Tracking state belongs to the capture session. Carrying it into the
      // next one would reuse a region of interest from a different hand
      // position.
      await _extractor.resetTracking();
      if (!_disposed) _overlay.value = null;
      _resolver.reset();
    }
  }

  /// Cancels a frame subscription without waiting for it to finish.
  ///
  /// This is deliberate, not laziness. [stop] sets `_running` and bumps the
  /// session before cancelling, so [onFrame] already drops anything the
  /// subscription still delivers; the await therefore buys no ordering, and it
  /// stalls teardown when the stream's cancel future completes off the current
  /// zone (a test binding's fake async never resumes it, and an uncancellable
  /// stream would keep the camera open on device). Cancel errors are dropped
  /// for the same reason: a stream that cannot cancel is not a reason to keep
  /// the sensor busy.
  void _cancelSubscription(StreamSubscription<CapturedFrame>? subscription) {
    if (subscription == null) return;
    unawaited(subscription.cancel().catchError((Object _) {}));
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    try {
      await stop();
    } finally {
      // Release in dependency order, and keep going if stopping failed: the
      // camera handle and the inference isolate are the resources the OS cares
      // about, and leaving them open because one teardown step threw is worse
      // than a noisy debug log.
      try {
        await _frameSource.dispose();
      } finally {
        await _extractor.dispose();
        _overlay.dispose();
        await _frames.close();
      }
    }
  }

  void _onCapturedFrame(CapturedFrame frame) {
    if (!_running || _inFlight) return;
    _inFlight = true;
    final session = _session;
    final future = _processFrame(frame, session);
    // `_processFrame` reports its own failures, so this completion handler only
    // owns the gate. Only the current session may clear it: a stale task
    // finishing after a restart must not let two sessions run concurrently.
    unawaited(
      future.whenComplete(() {
        if (_session == session) _inFlight = false;
      }),
    );
  }

  Future<void> _processFrame(CapturedFrame frame, int session) async {
    try {
      final extraction = await _extractor.extract(frame);
      if (session != _session) return;

      final resolved = _resolver.resolve(
        extraction.hands,
        imageWidth: extraction.imageWidth,
        imageHeight: extraction.imageHeight,
      );
      if (session != _session) return;

      // A frame whose layout could not be decoded has nothing to draw, so the
      // overlay must clear instead of freezing on the previous hands.
      _overlay.value = resolved.hasSize ? resolved : null;

      HandObservation? left;
      HandObservation? right;
      for (final hand in resolved.hands) {
        if (hand.side == HandSide.left) {
          left = hand;
        } else {
          right = hand;
        }
      }

      final frameOut = _featureBuilder.build(
        timestampUs: frame.timestampUs,
        left: left,
        right: right,
      );
      if (session != _session || _frames.isClosed) return;
      _frames.add(frameOut);
    } catch (error, stackTrace) {
      if (session != _session) return;
      _reportError(error, stackTrace);
    }
  }

  void _onSourceError(Object error, StackTrace stackTrace) {
    // A camera-stream error ends the session's usefulness: the preview texture
    // may still be up, but no new frames can arrive until restart.
    if (!_running) return;
    _reportError(error, stackTrace);
  }

  void _reportError(Object error, StackTrace stackTrace) {
    if (_errorReported || _frames.isClosed) return;
    _errorReported = true;
    // One error per session: a per-frame failure at 30 fps would otherwise
    // flood the consumer with the same cause.
    _frames.addError(error, stackTrace);
  }
}
