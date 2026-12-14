import 'dart:async';

import 'package:flutter/foundation.dart';

import '../contracts.dart';
import '../data/product_events.dart';
import 'behaviour.dart';
import 'label_latch.dart';
import 'segmentation.dart';

/// Lifecycle of one camera recognition session.
enum RecognitionEngineState { idle, starting, running, stopped, unavailable }

/// Observable engine state for the camera panel.
final class RecognitionEngineStatus {
  const RecognitionEngineStatus(this.state, {this.message = ''});

  final RecognitionEngineState state;

  /// Why the engine is unavailable or stopped. Empty when there is nothing to
  /// explain.
  final String message;

  bool get isRunning => state == RecognitionEngineState.running;
  bool get isStarting => state == RecognitionEngineState.starting;
  bool get isUnavailable => state == RecognitionEngineState.unavailable;
}

/// Runs one camera session: landmarks in, product events out.
///
/// The engine owns exactly one [LandmarkSource] subscription and one [Recognizer]
/// instance. Camera and model are ports, so this class is headless-testable and
/// never imports a platform plugin. Every asynchronous result is checked against
/// a monotonic generation token before it can emit an event, so results that
/// land after a stop cannot edit the transcript.
final class RecognitionEngine {
  RecognitionEngine({
    required LandmarkSource source,
    required Recognizer recognizer,
    LatchConfig latchConfig = defaultLatchConfig,
    PauseSegmenter? segmenter,
    int windowFrames = signsToSpeechWindowFrames,
  }) : _source = source,
       _recognizer = recognizer,
       _latch = LabelLatch(config: latchConfig),
       _segmenter = segmenter ?? PauseSegmenter(),
       _windowFrames = windowFrames,
       assert(windowFrames > 0, 'windowFrames must be positive');

  final LandmarkSource _source;
  final Recognizer _recognizer;
  final LabelLatch _latch;
  final PauseSegmenter _segmenter;
  final int _windowFrames;

  final StreamController<RecognitionEvent> _events =
      StreamController<RecognitionEvent>.broadcast();

  /// Current session lifecycle. Listeners must not mutate it.
  final ValueNotifier<RecognitionEngineStatus> status =
      ValueNotifier<RecognitionEngineStatus>(
        const RecognitionEngineStatus(RecognitionEngineState.idle),
      );

  /// Most recent classification, including accepted ones still inside their
  /// dwell. Null when nothing has been classified or the hand left the frame.
  final ValueNotifier<RecognitionResult?> liveResult =
      ValueNotifier<RecognitionResult?>(null);

  Stream<RecognitionEvent> get events => _events.stream;

  StreamSubscription<LandmarkFrame>? _frames;
  final List<LandmarkFrame> _window = <LandmarkFrame>[];

  int _generation = 0;
  int _lastTimestampUs = 0;
  bool _active = false;
  bool _starting = false;
  bool _sourceStartRequested = false;
  bool _disposed = false;
  bool _absenceReported = false;
  bool _classifyInFlight = false;
  bool _classifyAgain = false;

  /// Loads the classifier, subscribes to landmarks, then starts the source.
  ///
  /// A load or start failure is surfaced as an unavailable status and an error
  /// event; it never throws to the widget that called it, because the camera
  /// screen must survive a missing model or denied permission and keep the
  /// keyboard usable.
  Future<void> start() async {
    if (_disposed) {
      throw StateError('start() called after dispose()');
    }
    if (_active || _starting) {
      return;
    }
    _starting = true;
    final generation = ++_generation;
    _absenceReported = false;
    _window.clear();
    _latch.reset();
    _segmenter.reset();
    liveResult.value = null;
    _setStatus(const RecognitionEngineStatus(RecognitionEngineState.starting));

    try {
      await _recognizer.load();
    } catch (error) {
      if (_disposed || generation != _generation) {
        return;
      }
      _starting = false;
      final message = 'The classifier could not be loaded. ${_describe(error)}';
      _setStatus(
        RecognitionEngineStatus(
          RecognitionEngineState.unavailable,
          message: message,
        ),
      );
      _emit(RecognitionError(timestampUs: 0, message: message, fatal: true));
      return;
    }

    if (_disposed || generation != _generation) {
      _starting = false;
      return;
    }

    _active = true;
    _frames = _source.frames.listen(
      _onFrame,
      onError: _onStreamError,
      onDone: _onStreamDone,
    );

    _sourceStartRequested = true;
    try {
      await _source.start();
    } catch (error) {
      _starting = false;
      if (_disposed || generation != _generation) {
        // stop() won the race; the unavailable status would be stale.
        await _shutdownStream();
        return;
      }
      final message = 'The camera could not start. ${_describe(error)}';
      _setStatus(
        RecognitionEngineStatus(
          RecognitionEngineState.unavailable,
          message: message,
        ),
      );
      _emit(RecognitionError(timestampUs: 0, message: message, fatal: true));
      await _shutdownStream();
      return;
    }

    if (_disposed || generation != _generation) {
      // stop() won the race; release the source the start just acquired.
      _starting = false;
      await _sourceStopIfRequested();
      return;
    }

    _starting = false;
    _setStatus(const RecognitionEngineStatus(RecognitionEngineState.running));
  }

  /// Stops capture and clears every smoothing buffer.
  ///
  /// Safe to call when idle. Does not dispose the ports; [dispose] does that.
  Future<void> stop() async {
    if (_disposed) {
      return;
    }
    _starting = false;
    await _shutdownStream();
    liveResult.value = null;
    _setStatus(const RecognitionEngineStatus(RecognitionEngineState.stopped));
  }

  /// Releases the source, the recogniser, and the event stream.
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _generation++;
    await _shutdownStream();
    try {
      await _recognizer.dispose();
    } catch (error) {
      debugPrint('SignsToSpeech: recognizer dispose failed: $error');
    }
    try {
      await _source.dispose();
    } catch (error) {
      debugPrint('SignsToSpeech: landmark source dispose failed: $error');
    }
    if (!_events.isClosed) {
      await _events.close();
    }
  }

  void _onFrame(LandmarkFrame frame) {
    if (!_active || _disposed) {
      return;
    }

    final timestampUs = frame.timestampUs;
    _lastTimestampUs = timestampUs;
    final hasHand = frame.leftPresent || frame.rightPresent;
    final usablePose = hasHand && frame.hasCanonicalShape;

    if (_segmenter.observe(handPresent: usablePose, timestampUs: timestampUs)) {
      _emit(BoundaryEvent(timestampUs: timestampUs));
    }

    if (!usablePose) {
      _window.clear();
      if (!_absenceReported) {
        _absenceReported = true;
        _emit(
          RejectedRecognition(
            timestampUs: timestampUs,
            label: '',
            confidence: 0,
            reason: hasHand
                ? RejectedReason.malformedFrame
                : RejectedReason.noHand,
          ),
        );
        liveResult.value = null;
      }
      _observeWeak(timestampUs);
      return;
    }

    _absenceReported = false;
    _window.add(frame);
    while (_window.length > _windowFrames) {
      _window.removeAt(0);
    }
    _classifyLatest();
  }

  void _classifyLatest() {
    if (_classifyInFlight) {
      _classifyAgain = true;
      return;
    }
    _classifyInFlight = true;
    unawaited(_classifyLoop());
  }

  Future<void> _classifyLoop() async {
    final generation = _generation;
    try {
      do {
        _classifyAgain = false;
        final frames = List<LandmarkFrame>.of(_window);
        if (frames.isEmpty) {
          break;
        }
        final latest = frames.last;
        final result = await _recognizer.classify(PoseWindow(frames));
        if (_disposed || generation != _generation || !_active) {
          return;
        }
        if (_window.isEmpty) {
          // The hand left while inference was running; applying the stale
          // result would commit a label after the release path started.
          continue;
        }
        _handleResult(result, latest.timestampUs);
      } while (_classifyAgain && _window.isNotEmpty);
    } catch (error) {
      if (_disposed || generation != _generation) {
        return;
      }
      final message =
          'Recognition stopped after an inference error. ${_describe(error)}';
      _emit(
        RecognitionError(
          timestampUs: _lastTimestampUs,
          message: message,
          fatal: true,
        ),
      );
      _setStatus(
        RecognitionEngineStatus(
          RecognitionEngineState.unavailable,
          message: message,
        ),
      );
      unawaited(_shutdownStream());
    } finally {
      _classifyInFlight = false;
      if (_classifyAgain && _active && !_disposed) {
        _classifyLatest();
      }
    }
  }

  void _handleResult(RecognitionResult result, int timestampUs) {
    _lastTimestampUs = timestampUs;
    final knownLabel = signsToSpeechLabels.contains(result.label);
    final accepted = result.accepted && knownLabel;
    liveResult.value = RecognitionResult(
      result.label,
      result.confidence,
      accepted,
      result.modelVersion,
    );

    if (!accepted) {
      _emit(
        RejectedRecognition(
          timestampUs: timestampUs,
          label: result.label,
          confidence: knownLabel ? result.confidence : 0,
          reason: knownLabel
              ? RejectedReason.lowConfidence
              : RejectedReason.unknownLabel,
        ),
      );
      _observeWeak(timestampUs);
      return;
    }

    final commit = _latch.observe(
      label: result.label,
      confidence: result.confidence,
      accepted: true,
      handPresent: true,
      timestampUs: timestampUs,
      modelVersion: result.modelVersion,
    );
    if (commit == null) {
      // Above threshold but inside the dwell, or a latched label still held.
      // Neither appends, and neither is a rejection.
      return;
    }

    _segmenter.onCommit();
    _emit(
      AcceptedRecognition(
        timestampUs: commit.timestampUs,
        label: commit.label,
        confidence: commit.confidence,
        modelVersion: commit.modelVersion,
      ),
    );
  }

  void _observeWeak(int timestampUs) {
    _latch.observe(
      label: '',
      confidence: 0,
      accepted: false,
      handPresent: false,
      timestampUs: timestampUs,
      modelVersion: '',
    );
  }

  void _onStreamError(Object error, StackTrace stackTrace) {
    if (_disposed) {
      return;
    }
    final message = 'The camera stream failed. ${_describe(error)}';
    _emit(
      RecognitionError(
        timestampUs: _lastTimestampUs,
        message: message,
        fatal: true,
      ),
    );
    _setStatus(
      RecognitionEngineStatus(
        RecognitionEngineState.unavailable,
        message: message,
      ),
    );
    unawaited(_shutdownStream());
  }

  void _onStreamDone() {
    if (_disposed || !_active) {
      return;
    }
    final message = 'The camera stream ended unexpectedly.';
    _emit(
      RecognitionError(
        timestampUs: _lastTimestampUs,
        message: message,
        fatal: true,
      ),
    );
    _setStatus(
      RecognitionEngineStatus(
        RecognitionEngineState.unavailable,
        message: message,
      ),
    );
    unawaited(_shutdownStream());
  }

  /// Cancels the frame subscription and releases capture.
  ///
  /// Increments the generation so an in-flight classification result is
  /// discarded rather than appended after the user left the screen.
  Future<void> _shutdownStream() async {
    _active = false;
    _generation++;
    _classifyAgain = false;
    _absenceReported = false;
    _window.clear();
    _latch.reset();
    _segmenter.reset();

    final frames = _frames;
    _frames = null;
    await frames?.cancel();
    await _sourceStopIfRequested();
  }

  Future<void> _sourceStopIfRequested() async {
    if (!_sourceStartRequested) {
      return;
    }
    _sourceStartRequested = false;
    try {
      await _source.stop();
    } catch (error) {
      debugPrint('SignsToSpeech: landmark source stop failed: $error');
    }
  }

  void _setStatus(RecognitionEngineStatus next) {
    if (_disposed) {
      return;
    }
    status.value = next;
  }

  void _emit(RecognitionEvent event) {
    if (_disposed || _events.isClosed) {
      return;
    }
    _events.add(event);
  }

  String _describe(Object error) {
    if (error is SignsToSpeechUnavailable) {
      return error.reason;
    }
    final description = error.toString();
    return description.startsWith('Exception: ')
        ? description.substring('Exception: '.length)
        : description;
  }
}
