import 'package:sign_language_translator/features/signs_to_speech/contracts.dart';

/// The result returned once the queued results run out.
///
/// The label is deliberately an accepted `A`: a fake that rejects everything
/// would hide transcript-append bugs, while a fake that accepts everything is
/// obvious in the model version. Queued results take precedence when a test
/// needs rejection, other labels, or a specific version.
const RecognitionResult fakeDefaultRecognition = RecognitionResult(
  'A',
  0.9,
  true,
  'fake-v1',
);

/// Deterministic [Recognizer] with a scripted result queue.
///
/// Classification is asynchronous only because the port is; there is no timer
/// and no platform channel, so results are observed in the same order calls were
/// made. [classify] requires [load] first, like a real loader, so tests that
/// forget the load step fail instead of passing accidentally.
final class FakeRecognizer implements Recognizer {
  FakeRecognizer({
    List<RecognitionResult> results = const <RecognitionResult>[],
    this.defaultResult = fakeDefaultRecognition,
    this.loadError,
    this.classifyError,
  }) : _results = List<RecognitionResult>.of(results);

  final List<RecognitionResult> _results;

  /// Result returned for a call with an empty queue.
  final RecognitionResult defaultResult;

  /// When set, [load] throws this.
  Object? loadError;

  /// When set, [classify] throws this after recording the window.
  Object? classifyError;

  /// Windows passed to [classify], in call order.
  final List<PoseWindow> windows = <PoseWindow>[];

  int loadCalls = 0;
  int classifyCalls = 0;
  int disposeCalls = 0;

  bool _loaded = false;
  bool _disposed = false;

  bool get isLoaded => _loaded;
  bool get isDisposed => _disposed;

  /// Results that have not been returned yet.
  List<RecognitionResult> get queuedResults =>
      List<RecognitionResult>.unmodifiable(_results);

  @override
  Future<void> load() async {
    loadCalls++;
    if (_disposed) {
      throw StateError('load() called after dispose()');
    }
    if (loadError != null) {
      throw loadError!;
    }
    _loaded = true;
  }

  @override
  Future<RecognitionResult> classify(PoseWindow window) async {
    classifyCalls++;
    if (_disposed) {
      throw StateError('classify() called after dispose()');
    }
    if (!_loaded) {
      throw StateError('classify() called before load()');
    }
    windows.add(window);
    if (classifyError != null) {
      throw classifyError!;
    }
    if (_results.isNotEmpty) {
      return _results.removeAt(0);
    }
    return defaultResult;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    _disposed = true;
  }
}
