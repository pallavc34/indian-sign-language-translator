import 'dart:typed_data';

import 'package:flutter_litert/flutter_litert.dart';

import '../contracts.dart';
import 'sign_logits_model.dart';

/// Loads the frozen v1 classifier from [signsToSpeechModelAsset].
///
/// B ships the licensed asset; until then the load throws
/// [SignsToSpeechUnavailable] and the camera screen shows that state with the
/// keyboard still available. No fallback weights and no fabricated labels exist
/// anywhere on this path.
///
/// The classic `Interpreter` API is used instead of `CompiledModel` because the
/// v1 export is float32 `[1, 88]` logits and the classic path is the one that
/// stays source-compatible across the plugin's native and test surfaces. It
/// must be created on the main isolate, which is where the recogniser runs.
final class TfliteSignLogitsModel implements SignLogitsModel {
  TfliteSignLogitsModel({
    this.assetPath = signsToSpeechModelAsset,
    this.modelVersion = 'signs_to_speech_v1',
  });

  /// Asset path of the classifier. Injected only so the missing-asset path can
  /// be exercised deterministically.
  final String assetPath;

  @override
  final String modelVersion;

  Interpreter? _interpreter;
  Future<void>? _loading;
  bool _disposed = false;

  @override
  Future<void> load() {
    final inFlight = _loading;
    if (inFlight != null) {
      return inFlight;
    }
    if (_interpreter != null) {
      return Future<void>.value();
    }
    final future = _load();
    _loading = future;
    return future;
  }

  Future<void> _load() async {
    Interpreter? interpreter;
    try {
      interpreter = await Interpreter.fromAsset(assetPath);
      _checkInput(interpreter.getInputTensor(0));
      _checkOutput(interpreter.getOutputTensor(0));
      if (_disposed) {
        interpreter.close();
        throw StateError('load() completed after dispose()');
      }
      _interpreter = interpreter;
    } on SignsToSpeechUnavailable {
      interpreter?.close();
      rethrow;
    } catch (error) {
      interpreter?.close();
      throw SignsToSpeechUnavailable(
        'The signs-to-speech model at $assetPath is not available: $error',
      );
    } finally {
      _loading = null;
    }
  }

  void _checkInput(Tensor tensor) {
    final shape = tensor.shape;
    if (tensor.type != TensorType.float32 ||
        shape.length != 2 ||
        shape[0] != 1 ||
        shape[1] != LandmarkFrame.valueCount) {
      throw SignsToSpeechUnavailable(
        'The model input must be float32 [1, ${LandmarkFrame.valueCount}]; '
        'found ${tensor.type} $shape at $assetPath.',
      );
    }
  }

  void _checkOutput(Tensor tensor) {
    final shape = tensor.shape;
    if (tensor.type != TensorType.float32 ||
        shape.length != 2 ||
        shape[0] != 1 ||
        shape[1] != signsToSpeechModelOutputCount) {
      throw SignsToSpeechUnavailable(
        'The model output must be float32 [1, $signsToSpeechModelOutputCount]; '
        'found ${tensor.type} $shape at $assetPath.',
      );
    }
  }

  @override
  Future<Float32List> logits(Float32List input) async {
    if (_disposed) {
      throw StateError('logits() called after dispose()');
    }
    final interpreter = _interpreter;
    if (interpreter == null) {
      throw const SignsToSpeechUnavailable('The classifier is not loaded.');
    }
    if (input.length != LandmarkFrame.valueCount) {
      throw ArgumentError.value(
        input.length,
        'input',
        'must be ${LandmarkFrame.valueCount} float32 values',
      );
    }

    interpreter.getInputTensor(0).asFloat32View()..setAll(0, input);
    interpreter.invoke();
    final output = interpreter.getOutputTensor(0).asFloat32View();
    if (output.length < signsToSpeechModelOutputCount) {
      throw SignsToSpeechUnavailable(
        'The classifier returned ${output.length} logits; expected '
        '$signsToSpeechModelOutputCount.',
      );
    }
    return Float32List.fromList(
      output.sublist(0, signsToSpeechModelOutputCount),
    );
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _interpreter?.close();
    _interpreter = null;
  }
}
