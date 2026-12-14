import 'dart:typed_data';

import '../contracts.dart';
import 'reject_gate.dart';
import 'sign_logits_model.dart';
import 'softmax.dart';
import 'tflite_sign_logits_model.dart';

/// Averages a held-pose window into the single `[1, 88]` model input.
///
/// Hands are averaged over the frames where they were actually detected, and a
/// missing hand keeps its zero slot with the mask at 0. That matters because
/// the detector occasionally drops a hand for one frame; averaging zeros into a
/// present hand would move it towards the image origin and look like a
/// different sign. The wrist delta is averaged only over frames where both hands
/// were present, matching Contract 1's missing-hand rule.
///
/// [window] must contain canonical frames; the reject gate checks that before
/// inference. The result for an empty window is all zeros.
Float32List averagePoseWindow(PoseWindow window) {
  final frames = window.frames;
  final averaged = Float32List(LandmarkFrame.valueCount);
  if (frames.isEmpty) {
    return averaged;
  }
  for (final frame in frames) {
    assert(
      frame.hasCanonicalShape,
      'averagePoseWindow expects the reject gate to have checked frame shape',
    );
  }

  _averageHand(
    frames,
    averaged,
    coordinateOffset: 0,
    presenceIndex: 84,
    isLeft: true,
  );
  _averageHand(
    frames,
    averaged,
    coordinateOffset: _rightHandOffset,
    presenceIndex: 85,
    isLeft: false,
  );

  var wristDx = 0.0;
  var wristDy = 0.0;
  var bothCount = 0;
  for (final frame in frames) {
    if (!frame.leftPresent || !frame.rightPresent) {
      continue;
    }
    wristDx += frame.values[86];
    wristDy += frame.values[87];
    bothCount++;
  }
  if (bothCount > 0) {
    averaged[86] = wristDx / bothCount;
    averaged[87] = wristDy / bothCount;
  }

  return averaged;
}

/// Offset of the right hand's 21 XY pairs in a Contract 1 vector.
const int _rightHandOffset = 21 * 2;

void _averageHand(
  List<LandmarkFrame> frames,
  Float32List averaged, {
  required int coordinateOffset,
  required int presenceIndex,
  required bool isLeft,
}) {
  var presentFrames = 0;
  for (final frame in frames) {
    final present = isLeft ? frame.leftPresent : frame.rightPresent;
    if (!present) {
      continue;
    }
    for (var index = 0; index < _rightHandOffset; index++) {
      averaged[coordinateOffset + index] +=
          frame.values[coordinateOffset + index];
    }
    presentFrames++;
  }

  if (presentFrames == 0) {
    return;
  }
  for (var index = 0; index < _rightHandOffset; index++) {
    averaged[coordinateOffset + index] /= presentFrames;
  }
  averaged[presenceIndex] = 1;
}

/// [Recognizer] that owns averaging, softmax, argmax, and the reject gate.
///
/// The classifier is injected as [SignLogitsModel] so the runtime logic is
/// testable without a native interpreter while production still has one path.
/// `load()` must succeed before `classify()`, mirroring a real loader: a test
/// that forgets the load step fails instead of silently classifying.
final class SignsRecognizer implements Recognizer {
  SignsRecognizer({
    required SignLogitsModel model,
    this.gate = const RejectionGate(),
  }) : _model = model;

  final SignLogitsModel _model;

  /// Confidence/quality policy. Public so behaviour changes are visible.
  final RejectionGate gate;

  bool _loaded = false;
  bool _disposed = false;

  @override
  Future<void> load() async {
    if (_disposed) {
      throw StateError('load() called after dispose()');
    }
    await _model.load();
    _loaded = true;
  }

  @override
  Future<RecognitionResult> classify(PoseWindow window) async {
    if (_disposed) {
      throw StateError('classify() called after dispose()');
    }
    if (!_loaded) {
      throw StateError('classify() called before load()');
    }

    final qualityProblem = gate.qualityProblem(window);
    if (qualityProblem != null) {
      // A rejected result carries no label; the UI renders the reason instead of
      // showing a letter that is not actually recognised.
      return RecognitionResult('', 0, false, _model.modelVersion);
    }

    final logits = await _model.logits(averagePoseWindow(window));
    if (logits.length != signsToSpeechModelOutputCount) {
      throw SignsToSpeechUnavailable(
        'The classifier returned ${logits.length} logits; expected '
        '$signsToSpeechModelOutputCount.',
      );
    }

    final probabilities = softmaxLogits(logits);
    final index = argmax(probabilities);
    final confidence = probabilities[index];
    return RecognitionResult(
      signsToSpeechLabels[index],
      confidence,
      gate.accepts(confidence),
      _model.modelVersion,
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await _model.dispose();
  }
}

/// Production constructor for the frozen [Recognizer] seam.
///
/// The integration owner wires this into `factories.dart`; the product seam uses
/// it directly while the baseline factory still returns its unavailable stub.
Recognizer createTfliteSignsRecognizer({
  SignLogitsModel? model,
  RejectionGate gate = const RejectionGate(),
}) {
  return SignsRecognizer(model: model ?? TfliteSignLogitsModel(), gate: gate);
}
